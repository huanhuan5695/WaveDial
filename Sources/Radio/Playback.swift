import AVFoundation
import Foundation

// The render block and USB worker both retain the same DSP until they have stopped.
final class DSP: @unchecked Sendable {
    let ptr:OpaquePointer
    init?(_ prefs:Preferences) {
        guard let handle=rx_create(prefs.current.mode.index,Int32(prefs.current.width),Int32(prefs.streamShift),Int32(prefs.deEmphasis)) else{return nil}
        ptr=handle;rx_squelch(ptr,prefs.squelch)
        rx_broadcast(ptr,prefs.forceMono==true ? 1:0,prefs.noiseReduction==false ? 0:1)
        if prefs.amBroadcast && prefs.amSync {rx_enable_am_sync(ptr)}
        if prefs.afc && prefs.current.mode == .wfm {rx_enable_afc(ptr,0)}
    }
    deinit{rx_free(ptr)}
}

final class Job: @unchecked Sendable {
    let dsp:DSP?
    private let lock=NSLock()
    private var stopped=false
    private var skipRequested=false
    func skipSignal(){lock.lock();skipRequested=true;lock.unlock()}
    func consumeSkip()->Bool{lock.lock();defer{lock.unlock()};let s=skipRequested;skipRequested=false;return s}
    init(_ dsp:DSP?=nil){self.dsp=dsp}
    func cancel(){
        lock.lock();stopped=true;lock.unlock()
        if let dsp {rx_stop(dsp.ptr)}
    }
    var cancelled:Bool{lock.lock();defer{lock.unlock()};return stopped}
}

@MainActor final class Speaker {
    private let engine=AVAudioEngine()
    private var source:AVAudioSourceNode?
    func start(_ dsp:DSP,volume:Float)throws {
        guard let fmt=AVAudioFormat(standardFormatWithSampleRate:Double(RX_AUDIO),channels:2) else {throw RadioError("无法设置音频格式。")}
        let node=AVAudioSourceNode(format:fmt){_,_,count,list in
            let buffers=UnsafeMutableAudioBufferListPointer(list)
            guard buffers.count==2,let l=buffers[0].mData,let r=buffers[1].mData else{return kAudio_ParamError}
            rx_stereo_output(dsp.ptr,l.assumingMemoryBound(to:Float.self),r.assumingMemoryBound(to:Float.self),count)
            return noErr
        }
        source=node
        engine.attach(node)
        engine.connect(node,to:engine.mainMixerNode,format:fmt)
        engine.mainMixerNode.outputVolume=volume
        engine.prepare()
        try engine.start()
    }
    func setVolume(_ v:Float){engine.mainMixerNode.outputVolume=v}
    func stop(){
        guard let source else{return}
        engine.stop()
        engine.disconnectNodeOutput(source);engine.detach(source)
        self.source=nil
    }
}

@MainActor final class Monitor:ObservableObject {
    @Published var levels=[Float]()
    @Published var history=[[Float]]()
    @Published var db:Float = -120
    @Published var correction=0
    @Published var status=RXStatus()
    @Published var ps=""
    @Published var text=""
    private(set) var best:Float = -160
    private(set) var reference:Float?
    func resetReference(){reference=db;best=db}
    func clear(){
        levels=[];history=[];db = -120;correction=0
        status=RXStatus();ps="";text="";best = -160;reference=nil
    }
    func update(_ dsp:DSP,historyEnabled:Bool){
        var line=[Float](repeating:0,count:Int(RX_PLOT))
        db=rx_snapshot(dsp.ptr,&line)
        var v=RXStatus()
        rx_status(dsp.ptr,&v)
        best=max(best,db)
        if reference==nil && db > -120 {reference=db}
        status=v
        let station=withUnsafeBytes(of:&v.name){String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}.trimmingCharacters(in:.whitespaces)
        let lineText=withUnsafeBytes(of:&v.text){String(decoding:$0.prefix(while:{$0 != 0}),as:UTF8.self)}.trimmingCharacters(in:.whitespaces)
        if ps != station{ps=station}
        if text != lineText{text=lineText}
        let hz=Int(rx_correction(dsp.ptr))
        if correction != hz {correction=hz}
        if historyEnabled {
            levels=line
            if history.count>=60{history.removeFirst()}
            history.append(line)
        }
    }
}

enum StationFilter:String,CaseIterable {case recent="本次",all="全部",favorites="收藏",candidates="待确认"}
@MainActor final class Radio:ObservableObject {
    static let prefKey="radio.preferences.v1"
    private let queue=DispatchQueue(label:"radio.usb",qos:.userInitiated)
    private var active:Job?
    private var timer:Timer?
    private var connectionTimer:Timer?
    private var connected:Bool?
    private var probing=false
    private var pending:DispatchWorkItem?
    private let speaker=Speaker()
    let monitor=Monitor()
    let field=FieldMonitor()
    @Published private(set) var live:LiveMode?
    let library:Library
    @Published var prefs:Preferences {
        didSet{if let data=try? JSONEncoder().encode(prefs){UserDefaults.standard.set(data,forKey:Self.prefKey)}}
    }
    @Published var filter=StationFilter.all
    @Published var search=""
    @Published var sleepMinutes=0
    @Published var session:Listening?
    @Published var journalWarning:String?
    private var sleeper:Task<Void,Never>?
    private var checkpoint=Date.distantPast
    private var lastID=""
    private var lastTick=Date()
    private var currentLog:Listening?
    var target:Station{selected ?? Station(band:band,tuning:tune)}
    var title:String{
        let s=target
        if s.name.isEmpty && !monitor.ps.isEmpty{return monitor.ps}
        return s.title(prefs.city)
    }
    var frequency:String{band.format(tune.hz)+" "+band.unit}
    func setSleep(_ minutes:Int){
        sleeper?.cancel();sleepMinutes=minutes
        guard minutes>0 else{return}
        sleeper=Task{[weak self] in
            do{try await Task.sleep(for:.seconds(minutes*60))}catch{return}
            self?.stop();self?.sleepMinutes=0
        }
    }
    func tuneTo(_ band:Band,_ channel:Tuning){
        guard !busy else{return}
        search="";filter = .all
        var p=prefs;p.band=band;p.current=channel;prefs=p
        play()
    }
    func setSite(_ site:Site?){prefs.receiverSite=site}
    func clearLog() throws{
        try library.clearJournal();currentLog=nil;session=nil;checkpoint = .distantPast
    }
    private func journalTick(_ now:Date){
        if !monitor.ps.isEmpty && lastID != monitor.ps{
            lastID=monitor.ps
            if var s=selected,s.rds != lastID{
                s.rds=lastID
                edit{try library.save(s)}
            }else{objectWillChange.send()}
        }
        guard prefs.keepJournal != false else{return}
        if currentLog==nil{
            currentLog=Listening(key:currentKey,band:band,tune:tune,title:title,started:now)
            lastTick=now;checkpoint = .distantPast
        }
        guard var log=currentLog else{return}
        log.seconds+=min(2,max(0,now.timeIntervalSince(lastTick)));lastTick=now
        log.peak=max(log.peak,monitor.db);currentLog=log
        if now.timeIntervalSince(checkpoint)>=15 {
            checkpoint=now;log.title=title;currentLog=log;session=log
            do{
                try library.record(log)
                try library.sample(Reading(time:now,db:monitor.db,noise:monitor.status.noise),key:log.key)
                journalWarning=nil
            }catch{journalWarning="收听记录写入失败 · "+error.localizedDescription}
        }
    }
    private func endLog(){
        if var log=currentLog{
            log.seconds+=min(2,max(0,Date().timeIntervalSince(lastTick)))
            do{try library.record(log)}catch{journalWarning=error.localizedDescription}
        }
        currentLog=nil;session=nil;lastID=""
    }
    @Published var device="检测接收器…"
    @Published var progress:Double?
    @Published var notice="选择波段，点击自动搜台"
    @Published var error:String?
    @Published var playing=false
    @Published var starting=false
    @Published var showSpectrum=false
    @Published var unsaved=false
    private var retryBatch:([Hit],Preferences)?
    var busy:Bool{progress != nil || live != nil}
    var listening:Bool{playing || starting}
    var band:Band{prefs.band}
    var tune:Tuning{prefs.current}
    var currentKey:String{Station.id(band,tune)}
    var inBand:[Station]{library.all.filter{$0.bandID==band.id}}
    var selected:Station?{inBand.first{$0.key==currentKey}}
    var rows:[Station]{
        let q=search.trimmingCharacters(in:.whitespaces)
        let entries=q.isEmpty ? inBand:inBand.filter{
            $0.title(prefs.city).localizedCaseInsensitiveContains(q) ||
            band.format($0.hz).contains(q) || $0.modulation.localizedCaseInsensitiveContains(q)
        }
        switch filter{
        case .favorites:return entries.filter{$0.favorite}
        case .recent,.candidates:
            let keys=library.lastKeys(band) ?? []
            let candidates=filter == .candidates
            return entries.filter{keys.contains($0.key) && ($0.report?.candidate ?? false)==candidates}
        case .all:return entries.filter{$0.heard || $0.lastSeen==nil}+entries.filter{!$0.heard && $0.lastSeen != nil}
        }
    }
    init(library:Library){
        self.library=library
        let saved=UserDefaults.standard.data(forKey:Self.prefKey).flatMap{try? JSONDecoder().decode(Preferences.self,from:$0)}
        var initial=saved ?? Preferences()
        if saved == nil,let first=library.all.filter({$0.bandID==Band.fm.id && $0.heard && $0.report?.candidate != true}).max(by:{($0.score ?? 0)<($1.score ?? 0)}) {
            initial.current=first.tuning
        }
        prefs=initial
        do{field.hours=try library.activity()}catch{journalWarning="无法读取活动热力图。"}
        if !prefs.band.range.contains(prefs.current.hz) || prefs.current.step<=0 || !prefs.current.mode.widths.contains(prefs.current.width) {prefs.current=prefs.band.initial}
        if !inBand.isEmpty {notice="已载入 \(inBand.count) 个电台，点击即可收听"}
        probe()
        connectionTimer=Timer.scheduledTimer(withTimeInterval:3,repeats:true){[weak self] timer in
            MainActor.assumeIsolated {
                guard let self else{timer.invalidate();return}
                self.probe()
            }
        }
    }
    func probe(){
        guard !busy && !listening && !probing else{return}
        probing=true
        queue.async { [weak self] in
            let count=rtlsdr_get_device_count()
            DispatchQueue.main.async{[weak self] in
                guard let self else{return}
                self.probing=false
                guard !self.busy,!self.listening,self.connected != (count>0) else{return}
                let wasAbsent=self.connected==false
                self.connected=count>0
                self.device=count>0 ? "RTL-SDR 已连接":"未连接接收器"
                if count==0 {self.notice="连接 USB 接收器后可直接播放或搜台"}
                else if wasAbsent {self.notice="已重新连接，可以播放或搜台"}
            }
        }
    }
    private func interrupt(){
        if live != nil{endFieldSession()}
        endLog()
        pending?.cancel();pending=nil
        active?.cancel();active=nil
        timer?.invalidate();timer=nil
        speaker.stop();monitor.clear();playing=false;starting=false
    }
    func stop(){
        interrupt();progress=nil;notice="已停止"
    }
    func play(afterScan:String?=nil){
        guard !busy else{return}
        interrupt()
        let config=prefs
        guard let dsp=DSP(config) else {error="无法初始化接收引擎。";return}
        let job=Job(dsp);active=job
        starting=true;notice="正在调谐…"
        queue.async { [weak self] in
            guard !job.cancelled else{return}
            do{
                let radio=try Dongle(config)
                if job.cancelled{return}
                try radio.tune(center:config.center,low:config.current.hz<28_800_000)
                let name=radio.name
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.active===job else{return}
                    self.device=name;self.connected=true
                    self.beginOutput(job:job,dsp:dsp,afterScan:afterScan)
                }
                let rc=withExtendedLifetime((radio,dsp)){rx_play(dsp.ptr,radio.ptr)}
                guard !job.cancelled else{return}
                switch Int(rc) {
                case RX_NO_BUFFER, RX_WORKER_ERROR:
                    throw RadioError("无法启动接收引擎（\(rc)），请稍后重试。")
                case RX_SHORT_READ:
                    throw RadioError("接收器返回的数据不完整，请检查 USB 连接后重新播放。")
                default:
                    throw RadioError("USB 数据流中断（\(rc)），请检查接收器后重新播放。")
                }
            }catch{
                DispatchQueue.main.async{[weak self] in self?.fail(job,error)}
            }
        }
    }
    private func beginOutput(job:Job,dsp:DSP,afterScan:String?){
        let start=Date()
        timer=Timer.scheduledTimer(withTimeInterval:0.085,repeats:true){[weak self] _ in
            MainActor.assumeIsolated {
                guard let self,self.active===job else{return}
                if self.starting {
                    if rx_frames(dsp.ptr)<3072 {
                        if Date().timeIntervalSince(start)>4 { self.fail(job,RadioError("等待采样超时，请重新连接接收器。")) }
                        return
                    }
                    do {try self.speaker.start(dsp,volume:self.prefs.volume)}catch{self.fail(job,error);return}
                    self.starting=false;self.playing=true
                    self.notice=afterScan ?? "正在收听 · \(self.band.format(self.tune.hz)) \(self.band.unit)"
                }
                self.monitor.update(dsp,historyEnabled:self.showSpectrum)
                self.journalTick(Date())
            }
        }
    }
    private func fail(_ job:Job,_ failure:Error){
        guard active===job else{return}
        interrupt();progress=nil;device="接收未就绪";connected=nil
        notice="接收中断，台库已保留";error=failure.localizedDescription
    }
    func configure(_ config:Preferences,debounce:Bool=false){
        guard !busy else{return}
        let resume=listening,changedBand=band != config.band
        if resume {interrupt()}
        prefs=config
        if changedBand {filter = .all;search=""}
        if resume {
            if debounce {
                starting=true
                let item=DispatchWorkItem{[weak self] in self?.play()}
                pending=item;DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:item)
            }else{play()}
        }else{notice="已调至 \(band.format(tune.hz)) \(band.unit) · 点击播放"}
    }
    func select(_ band:Band){var p=prefs;p.band=band;configure(p)}
    func setHz(_ hz:Int,debounce:Bool=false){
        let range=band.range
        var config=prefs
        config.current.hz=min(range.upperBound,max(range.lowerBound,hz))
        if config.current.hz != tune.hz {configure(config,debounce:debounce)}
    }
    func enter(_ text:String){
        if let hz=band.parse(text){setHz(hz)}
        else {error="请输入 \(band.format(band.range.lowerBound)) 至 \(band.format(band.range.upperBound)) \(band.unit) 的频率。"}
    }
    func volume(_ v:Float){prefs.volume=v;if playing || live == .patrol{speaker.setVolume(v)}}
    func jump(_ s:Station){
        guard !busy else{return}
        guard let b=Band(rawValue:s.bandID) else{return}
        if b != band {filter = .all;search=""}
        prefs.band=b;prefs.current=s.tuning;play()
    }
    func skip(_ direction:Int){
        let items=rows
        guard !items.isEmpty else{return}
        if let i=items.firstIndex(where:{$0.key==currentKey}){jump(items[(i+items.count+direction)%items.count])}
        else if direction>0{jump(items.first{$0.hz>tune.hz} ?? items[0])}
        else{jump(items.last{$0.hz<tune.hz} ?? items[items.count-1])}
    }
    func edit(_ body:() throws -> Void){
        do{try body();objectWillChange.send()}catch{self.error="未能保存台库。\(error.localizedDescription)"}
    }
    func toggleFavorite(){edit{try library.favorite(prefs)}}
    func rename(_ station:Station,_ name:String){
        edit{var s=station;s.name=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(64));try library.save(s)}
    }
    func remove(_ station:Station){edit{try library.delete(station)}}
    private var resume=false
    func cancelScan(){
        guard busy else{return}
        if live != nil{finishLive();return}
        active?.cancel();active=nil;progress=nil
        notice="已取消，原台库未改动"
        if resume {play(afterScan:notice)}
    }
    func scan(){
        guard !busy else{return}
        if unsaved {retrySave();return}
        search="";resume=listening;interrupt()
        let config=prefs,job=Job()
        active=job;progress=0;notice="正在打开接收器…"
        queue.async { [weak self] in
            guard !job.cancelled else{return}
            do{
                let radio=try Dongle(config)
                let hits=try Scanner(prefs:config).run(device:radio,cancelled:{job.cancelled}) { state in
                    DispatchQueue.main.async{[weak self] in
                        guard let self,self.active===job else{return}
                        self.progress=state.fraction
                        self.notice="\(Int(state.fraction*100))% · "+state.label(config.band)
                    }
                }
                let name=radio.name
                DispatchQueue.main.async{[weak self] in
                    guard let self,self.active===job else{return}
                    self.active=nil;self.progress=nil;self.device=name;self.connected=true
                    self.retryBatch=(hits,config);self.retrySave()
                    if self.resume {self.play(afterScan:self.notice)}
                }
            }catch {
                DispatchQueue.main.async{[weak self] in self?.fail(job,error)}
            }
        }
    }
    func retrySave(){
        guard let (hits,config)=retryBatch else{return}
        do{
            let n=try library.merge(hits,prefs:config)
            retryBatch=nil;unsaved=false
            let pending=hits.filter{$0.report?.candidate==true}.count
            if config.band==band {filter=hits.isEmpty ? .all:pending==hits.count ? .candidates:.recent}
            let empty=config.integrateMW
                ? (config.kind == .deep ? "中波未检出稳定载波，旧台已保留。请调整天线位置。":"中波未检出稳定载波，旧台已保留。可试深度搜台。")
                : "未发现电台，旧台已保留。请检查天线和门限。"
            notice=hits.isEmpty ? empty:
                config.verifyAM && pending==hits.count ? "检测到 \(pending) 个载波，调制待确认，旧台已保留。":
                "收录 \(hits.count-pending) 台 · 待确认 \(pending) · 新增 \(n)"
        }catch{unsaved=true;self.error="写入失败，本次结果仍在内存。请点击重新保存。\(error.localizedDescription)"}
    }
}

@MainActor final class FieldMonitor:ObservableObject {
    @Published var options=PatrolOptions()
    @Published var aircraft=[Aircraft]()
    @Published var frames=0
    @Published var runningSince:Date?
    @Published var held:Int?
    @Published var recent=[Int]()
    @Published var signal:Float=0
    @Published var pass=0
    @Published var fraction=0.0
    @Published var observations=0
    @Published var lastHeatUpdate=Date.distantPast
    var hours=[ActivityHour]()
    var lastWrite=Date.distantPast
    var dirty=Set<String>()
    func begin(){
        runningSince=Date();pass=0;held=nil;fraction=0;observations=0
        recent=[];signal=0;frames=0;aircraft=[]
    }
    func sample(_ start:Int,_ scores:[Float],pass:Int,at now:Date){
        let band=options.band,hour=ActivityHour.stamp(now)
        if self.pass != pass{self.pass=pass}
        let end=start+scores.count
        if scores.count>1{fraction=Double(end)/Double(band.count)}
        else if let value=scores.first{signal=value}
        observations+=scores.count
        if !hours.contains(where:{$0.hour==hour && $0.band==band}){
            hours.removeAll{$0.hour<hour-23}
            hours.append(ActivityHour(band,hour:hour))
        }
        if let i=hours.firstIndex(where:{$0.hour==hour && $0.band==band}){
            hours[i].add(start:start,scores:scores,threshold:options.threshold)
            dirty.insert(hours[i].id)
        }
        if now.timeIntervalSince(lastHeatUpdate)>1{lastHeatUpdate=now}
    }
}

extension Radio {
    func useVoiceBand(_ band:VoiceBand,hz:Int?=nil,playNow:Bool=false){
        guard !busy else{return}
        let config=band.configured(prefs,hz:hz)
        configure(config)
        search="";filter = .all
        if playNow && !listening{play()}
    }
    private func persistHeat(){
        guard prefs.keepJournal != false,!field.dirty.isEmpty else{return}
        do{
            for entry in field.hours where field.dirty.contains(entry.id){try library.saveActivity(entry)}
            field.dirty.removeAll()
        }catch{journalWarning="热力图写入失败，当前数据仍在内存。"}
        field.lastWrite=Date()
    }
    func clearHeat(){
        do{
            try library.clearActivity()
            field.hours=[];field.dirty=[];field.lastHeatUpdate=Date()
        }catch{self.error=error.localizedDescription}
    }
    private func endFieldSession(){
        if live == .patrol{
            persistHeat()
            if prefs.keepJournal==false{field.hours=(try? library.activity()) ?? [];field.dirty=[]}
            field.lastHeatUpdate=Date()
        }
        field.held=nil;field.runningSince=nil;field.aircraft=[];field.frames=0;live=nil
    }
    func finishLive(tune hz:Int?=nil,band:VoiceBand?=nil){
        guard live != nil else{return}
        let restart=resume
        interrupt()
        notice="已停止探索"
        if let hz{useVoiceBand(band ?? field.options.band,hz:hz,playNow:true)}
        else if restart{play()}
    }
    func skipLive(){if live == .patrol,field.held != nil{active?.skipSignal()}}
    private func handlePatrol(_ event:PatrolEvent,job:Job){
        guard active===job else{return}
        switch event{
        case .measured(let index,let scores,let pass):
            let now=Date()
            field.sample(index,scores,pass:pass,at:now)
            if now.timeIntervalSince(field.lastWrite)>10{persistHeat()}
        case .listening(let hz,let score,let dsp):
            field.held=hz;field.signal=score
            field.recent.removeAll{$0==hz}
            field.recent=Array(([hz]+field.recent).prefix(12))
            let label=Band.vhf.format(hz)+" MHz"
            notice="守听 · "+label+(dsp==nil ? " · 静音":"")
            if let dsp{
                do{try speaker.start(dsp,volume:prefs.volume)}
                catch{fail(job,error)}
            }
        case .released:
            speaker.stop();field.held=nil;notice=field.options.band.rawValue+" · 循环守听中"
        }
    }
    func beginLive(_ mode:LiveMode){
        guard !busy else{return}
        resume=listening
        interrupt()
        live=mode;field.begin()
        let job=Job(),config=prefs,options=field.options
        active=job;error=nil
        notice=mode == .radar ? "飞机雷达 · 1090 MHz · 静音接收":options.band.rawValue+" · 循环守听中"
        queue.async{[weak self] in
            guard !job.cancelled else{return}
            do{
                let dev=try Dongle(config)
                guard !job.cancelled else{return}
                switch mode{
                case .radar:
                    try dev.receiveAircraft(cancelled:{job.cancelled}){planes,count in
                        DispatchQueue.main.async{[weak self] in
                            guard let self,self.active===job else{return}
                            self.field.aircraft=planes;self.field.frames=count
                            let status="飞机雷达 · 1090 MHz · \(planes.count) 架"
                            if self.notice != status{self.notice=status}
                        }
                    }
                case .patrol:
                    try Patrol(options:options).run(dev,cancelled:{job.cancelled},skip:job.consumeSkip){event in
                        DispatchQueue.main.async{[weak self] in self?.handlePatrol(event,job:job)}
                    }
                }
            }catch{
                DispatchQueue.main.async{[weak self] in self?.fail(job,error)}
            }
        }
    }
}
