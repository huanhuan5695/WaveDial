import Foundation

enum Mode: String, CaseIterable, Codable {
    case wfm = "WFM", am = "AM", nfm = "NFM", usb = "USB", lsb = "LSB"
    var index: Int32 { Int32(Self.allCases.firstIndex(of: self)!) }
    var widths: [Int] {
        switch self {
        case .wfm: return [180000, 150000, 200000]
        case .am: return [6000, 4500, 9000, 12000]
        case .nfm: return [12500, 8000, 16000, 25000]
        case .usb, .lsb: return [2400, 1800, 3000]
        }
    }
    var scanStep: Int {
        switch self { case .wfm: return 100000; case .nfm: return 12500; default: return 5000 }
    }
}
enum FrontEnd: String, CaseIterable, Codable {
    case up = "内置上变频 +28.8 MHz", direct = "Q 路直采", driver = "由驱动处理"
}
enum Band: String, CaseIterable, Identifiable, Codable {
    case fm = "FM", mw = "中波", sw = "短波", vhf = "VHF", uhf = "UHF", free = "自由"
    var id: String { rawValue }
    var title: String {
        switch self { case .fm: return "调频广播";case .mw: return "中波广播";case .sw: return "短波广播"
        case .vhf: return "甚高频";case .uhf: return "特高频";case .free: return "自由调谐" }
    }
    var range: ClosedRange<Int> {
        switch self {
        case .fm: return 87_000_000...108_000_000
        case .mw: return 531_000...1_602_000
        case .sw: return 3_000_000...30_000_000
        case .vhf: return 30_000_000...300_000_000
        case .uhf: return 300_000_000...1_766_000_000
        case .free: return 500_000...1_766_000_000
        }
    }
    var initial: Tuning {
        switch self {
        case .fm: return Tuning(98_100_000,.wfm,100000)
        case .mw: return Tuning(999_000,.am,9000,9000)
        case .sw: return Tuning(9_550_000,.am,5000)
        case .vhf: return Tuning(145_500_000,.nfm,12500)
        case .uhf: return Tuning(433_500_000,.nfm,12500)
        case .free: return Tuning(7_100_000,.lsb,100)
        }
    }
    var divisor: Int { self == .mw ? 1000 : 1000000 }
    var unit: String { self == .mw ? "kHz" : "MHz" }
    func format(_ hz: Int) -> String {
        let rest = String(format: "%0*d", self == .mw ? 3 : 6, hz % divisor)
        let digits = String(rest.reversed().drop(while: { $0 == "0" }).reversed())
        return String(hz/divisor) + (digits.isEmpty ? "" : "." + digits)
    }
    func parse(_ value: String) -> Int? {
        let text = value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        let d = text.hasSuffix("mhz") ? 1e6 : text.hasSuffix("khz") ? 1e3 : text.hasSuffix("hz") ? 1 : Double(divisor)
        let number = text.replacingOccurrences(of:"[mk]?hz$",with:"",options:.regularExpression).trimmingCharacters(in:.whitespaces)
        guard let n = Double(number), n.isFinite, (Double(range.lowerBound)...Double(range.upperBound)).contains(n*d) else { return nil }
        return Int((n*d).rounded())
    }
}
struct Tuning: Codable, Equatable {
    var hz: Int
    var mode: Mode
    var step: Int
    var width: Int
    init(_ hz:Int,_ mode:Mode,_ step:Int,_ width:Int?=nil) {
        self.hz=hz;self.mode=mode;self.step=step;self.width=width ?? mode.widths[0]
    }
    static let steps = [10,100,500,1000,5000,6250,8333,9000,10000,12500,25000,50000,100000,200000,1000000]
    static func units(_ hz: Int) -> String {
        hz < 1000 ? "\(hz) Hz" : hz >= 1000000 ? "\(Band.fm.format(hz)) MHz" : "\(Band.mw.format(hz)) kHz"
    }
}
struct Preferences: Codable {
    var band = Band.fm
    var memory = [String:Tuning]()
    var frontEnd = FrontEnd.up
    var gain = -1
    var ppm = 0
    var volume: Float = 0.25
    var squelch: Float = -120
    var threshold = 10
    var deEmphasis = 50
    var limits = [String:[Int]]()
    // Optional so preferences saved before 1.1 keep all their original fields.
    var preciseScan:Bool?
    var autoCorrect:Bool?
    var deepScan:Bool?
    var forceMono:Bool?
    var synchronousAM:Bool?
    var amBroadcast:Bool {current.mode == .am && (band == .sw || band == .mw)}
    var verifyAM:Bool {precise && amBroadcast}
    var integrateMW:Bool {verifyAM && band == .mw}
    var amSync:Bool {
        get{synchronousAM ?? true}
        set{synchronousAM=newValue}
    }
    var noiseReduction:Bool?
    var stationCity:String?
    var receiverSite:Site?
    var keepJournal:Bool?
    var schedule:[Programme]?
    var city:String{get{stationCity ?? ""}set{stationCity=newValue}}
    var kind:ScanKind {
        get{deepScan==true ? .deep:precise ? .precise:.quick}
        set{deepScan=newValue == .deep;preciseScan=newValue != .quick}
    }
    var precise:Bool {
        get{preciseScan ?? true}
        set{preciseScan=newValue;if !newValue{deepScan=false}}
    }
    var afc:Bool {
        get{autoCorrect ?? true}
        set{autoCorrect=newValue}
    }
    var verifyBroadcast:Bool {precise && band == .fm && current.mode == .wfm}
    var current: Tuning {
        get { memory[band.id] ?? band.initial }
        set { memory[band.id] = newValue }
    }
    var scanRange: ClosedRange<Int> {
        guard let v=limits[band.id],v.count==2,band.range.contains(v[0]),band.range.contains(v[1]),v[1]>v[0] else {return band.range}
        return v[0]...v[1]
    }
    var scanStep: Int {
        if band == .mw && current.mode == .am {return 9000}
        if band == .fm && current.mode == .wfm {return 100000}
        if band == .vhf && current.mode == .am && current.step==25000 {return 25000}
        if band == .sw && current.mode == .am {return 5000}
        return max(min(current.step,current.mode.scanStep),max(1000,current.width/4))
    }
    var streamShift: Int {
        let hz=current.hz
        return hz>1_765_400_000 || (hz<28_800_000 && hz>=28_200_000) ? -1 : 1
    }
    var center: Int { current.hz + 600000*streamShift }
}
struct RadioError: LocalizedError {
    let text: String
    init(_ message:String){ text=message }
    var errorDescription: String? {text}
}

final class Dongle {
    let ptr: OpaquePointer
    let name: String
    let prefs: Preferences
    private var direct=false
    init(_ prefs:Preferences) throws {
        var dev: OpaquePointer?
        guard rtlsdr_get_device_count()>0 else {throw RadioError("未检测到 RTL-SDR，请插好接收器后重试。")}
        let rc=rtlsdr_open(&dev,0)
        guard rc==0,let dev else {throw RadioError("接收器无法打开（\(rc)）。请关闭其他占用设备的程序后重试。")}
        ptr=dev;self.prefs=prefs
        let tuner=Int(rtlsdr_get_tuner_type(dev).rawValue)
        name=[1:"E4000",2:"FC0012",3:"FC0013",4:"FC2580",5:"R820T 系列",6:"R828D"][tuner] ?? "RTL-SDR"
        guard rtlsdr_set_sample_rate(dev,UInt32(RX_RATE))==0 else {throw RadioError("设置采样率失败。")}
        if prefs.ppm != 0,rtlsdr_set_freq_correction(dev,Int32(prefs.ppm))<0 {throw RadioError("频率校正失败。")}
        try applyGain()
    }
    deinit { rtlsdr_close(ptr) }
    private func applyGain() throws {
        let manual=prefs.gain>=0
        guard rtlsdr_set_tuner_gain_mode(ptr,manual ? 1:0)==0 else {throw RadioError("无法配置接收器增益。")}
        if manual {
            let count=Int(rtlsdr_get_tuner_gains(ptr,nil))
            guard count>0 && count<1024 else {throw RadioError("调谐器未提供可用增益。")}
            var gains=[Int32](repeating:0,count:count)
            guard rtlsdr_get_tuner_gains(ptr,&gains)>0,let g=gains.min(by:{abs(Int($0)-prefs.gain)<abs(Int($1)-prefs.gain)}),
                  rtlsdr_set_tuner_gain(ptr,g)==0 else {throw RadioError("手动增益设置失败，请改用自动。")}
        }
    }
    func tune(center:Int,low:Bool) throws {
        let useDirect=low && prefs.frontEnd == .direct
        if direct != useDirect {
            guard rtlsdr_set_direct_sampling(ptr,useDirect ? 2:0)==0 else {throw RadioError("无法切换直采模式。")}
            direct=useDirect
            if !direct {try applyGain()}
        }
        let hardware=center+(low && prefs.frontEnd == .up ? 28_800_000:0)
        guard hardware>0,rtlsdr_set_center_freq(ptr,UInt32(hardware))==0,
              rtlsdr_reset_buffer(ptr)==0 else {
            throw RadioError("调谐失败（\(Band.fm.format(center)) MHz）。请检查接收范围和低频设置。")
        }
    }
    func spectrum(_ center:Int, low:Bool) throws -> [Float] {
        try tune(center:center,low:low)
        var db=[Float](repeating:0,count:Int(RX_FFT))
        let rc=rx_scan(ptr,&db)
        guard rc==0 else {throw RadioError("采样中断（\(rc)），请检查 USB 连接。")}
        return db
    }
    func verifyAM(hz:Int) throws -> AMProbe {
        var p=prefs
        p.current.hz=hz
        try tune(center:p.center,low:hz<28_800_000)
        var result=AMProbe()
        let rc=rx_verify_am(ptr,Int32(p.current.width),Int32(p.streamShift),p.kind == .deep ? 1:0,&result)
        guard rc==0 else{throw RadioError("AM 复测中断（\(rc)），原台库未改动。")}
        return result
    }
    func verifyFM(hz:Int) throws -> FMProbe {
        var p=prefs
        p.current.hz=hz
        try tune(center:p.center,low:hz<28_800_000)
        var result=FMProbe()
        let rc=rx_verify_fm(ptr,Int32(p.current.width),Int32(p.streamShift),&result)
        guard rc==0 else{throw RadioError("复测中断（\(rc)），原台库未改动。")}
        return result
    }
}

struct Hit {
    var hz:Int
    var score:Float
    var report:Reception?
    var mw:MWTrace?
}

struct AMReport:Codable,Equatable{
    let stable:Int,modulated:Int,windows:Int
    let prominence:Float,coherence:Float
    var description:String{
        let lock="载波稳定 \(stable)/\(windows) 段，检测到双边带调制 \(modulated) 段"
        return lock+String(format:"\n载波高出局部底噪 %.1f dB · 边带相关度 %.2f",prominence,coherence)
    }
}
struct Reception: Codable,Equatable {
    var quality:Int
    var offsetHz:Int?
    var scatterHz:Int?
    var jitterHz:Int?
    var pilot:Bool?
    var am:AMReport?
    var mw:MWTrace?
    var detectedAt:Date
    var candidate:Bool {quality<45}
    var grade:String {
        switch quality {case 85...:return "优秀";case 65...:return "良好";case 45...:return "一般";default:return "待确认"}
    }
    var summary:String {
        var info=["接收评级 \(grade) · \(quality)/100"]
        if let mw {info.append(mw.description)}
        if let am,let offsetHz{
            info += [am.description,"载波偏移 \(offsetHz) Hz",candidate ? "调制证据不足，可能是静默、干扰或弱信号。":"检测到 AM 调制，仍需试听确认。"]
        }else if mw != nil {
            info.append("长时间观察到稳定载波，短时调制证据不足，请试听确认。")
        }else if let pilot,let offsetHz,let scatterHz,let jitterHz {
            info += [pilot ? "19 kHz 导频稳定":"未检出稳定导频",
                     "实测偏移 \(offsetHz) Hz，波动 \(scatterHz) Hz",
                     "鉴频抖动 \(jitterHz) Hz"]
        }else{info.append("基于局部频谱与重复检测，未确认节目类型")}
        info.append(detectedAt.formatted(date:.abbreviated,time:.standard))
        return info.joined(separator:"\n")
    }
    // These are relative reception grades, not calibrated RF power or audio SNR.
    static func inspectAM(_ hit:Hit,_ m:AMProbe)->Hit? {
        guard m.offset.isFinite,m.prominence.isFinite,m.modulation.isFinite,m.coherence.isFinite,
              abs(m.offset)<=750,m.prominence>=12,m.windows>=4,m.windows<=8,
              m.stable>=m.windows/2,m.stable<=m.windows,m.modulated>=0,m.modulated<=m.stable else{return nil}
        let stable=Float(m.stable)/Float(m.windows)
        let fraction=Float(m.modulated)/Float(m.stable)
        let signal=min(30,max(0,m.prominence-12))
        let modulated=m.modulated>=2 && fraction>=0.375 && m.coherence>0.10
        let score=15+20*stable+signal+25*fraction+10*max(0,m.coherence)
        let quality=modulated ? min(100,max(45,Int(score.rounded()))):min(40,Int(10+stable*12+signal/2))
        let info=AMReport(stable:Int(m.stable),modulated:Int(m.modulated),windows:Int(m.windows),
                          prominence:m.prominence,coherence:m.coherence)
        var h=hit
        h.report=Reception(quality:quality,offsetHz:Int(m.offset.rounded()),am:info,detectedAt:Date())
        return h
    }
    static func inspect(_ hit:Hit,_ m:FMProbe)->Hit? {
        let pilot=m.pilotBlocks>=3
        guard m.offset.isFinite,m.scatter.isFinite,m.deviation.isFinite,m.jitter.isFinite,
              abs(m.offset)<35000, m.jitter<115000, m.deviation<54000 else{return nil}
        let strength=min(34,max(0,(hit.score-6)*1.55))
        let quiet=min(34,max(0,(65000-m.jitter)/1700))
        let centered=min(14,max(0,(18000-abs(m.offset))/1100))
        let stable=min(12,max(0,(13500-m.scatter)/950))
        var quality=Int((strength+quiet+centered+stable).rounded())+(pilot ? 9:0)
        // An unmodulated carrier can be very strong. Keep it out of the main list.
        if (!pilot && m.deviation<550) || abs(m.offset)>12000 || m.scatter>14500 ||
            (m.jitter>55000 && !pilot) {quality=min(quality,40)}
        if m.jitter>85000 && !pilot {return nil}
        var result=hit
        result.report=Reception(quality:min(100,quality),offsetHz:Int(m.offset.rounded()),
                                scatterHz:Int(m.scatter.rounded()),jitterHz:Int(m.jitter.rounded()),
                                pilot:pilot,detectedAt:Date())
        return result
    }
}

enum ScanProgress{
    case sweeping(Double,Int,Int)
    case integrating(Int,Int,Int)
    case verifying(Int,Int,Int)
    var fraction:Double{
        switch self{
        case .sweeping(let fraction,_,_):return fraction
        case .integrating(let done,let total,_):return 0.4*(Double(done)/Double(max(1,total)))
        case .verifying(let done,let total,_):return 0.4+0.6*Double(done)/Double(max(1,total))
        }
    }
    func label(_ band:Band)->String{
        switch self{
        case .sweeping(_,let hz,let count):return "扫描 \(band.format(hz)) \(band.unit) · \(count) 个信号"
        case .integrating(let done,let total,let count):return "中波积累 \(done)/\(total) · \(count) 个频点"
        case .verifying(let done,let total,let hz):return "复测 \(band.format(hz)) \(band.unit) · \(done)/\(total)"
        }
    }
}
struct ScanWindow {
    let low:Bool
    let range:ClosedRange<Int>
    let centers:[Int]
}
struct Scanner {
    let prefs:Preferences
    var plan:[ScanWindow] {
        var result=[ScanWindow]()
        let range=prefs.scanRange
        if prefs.integrateMW {
            // Even a narrow custom range fits the same wideband captures.
            // Keep DC between channels, with distinct receiver-relative offsets.
            let centers=[984200,1130200,1174800,968500,1039200,1094100]
            return [ScanWindow(low:true,range:range,centers:Array(centers.prefix(prefs.kind == .deep ? 6:3)))]
        }
        var left=range.lowerBound
        while left<=range.upperBound {
            let low=left<28_800_000
            let limit=min(range.upperBound,low ? 28_799_999:1_766_000_000)
            let right=min(limit,left+1_799_999)
            let middle=(left+right+1)/2
            let cap=low ? 28_799_999:1_766_000_000
            let bottom=low ? 500_000:28_800_000
            let offsets:[Int]
            if prefs.kind == .deep {offsets=[-98000,75000,-48000,110000,-75000,46000]}
            else if prefs.verifyAM {offsets=[-82300,63700,108300]}
            else if prefs.current.mode == .wfm {offsets=[-65000,65000,110000]}
            else{offsets=[-65000,65000]}
            let centers=offsets.map{min(cap,max(bottom,middle+$0))}
            result.append(ScanWindow(low:low,range:left...right,centers:centers))
            left=right+1
        }
        return result
    }
    // Compare occupied bandwidth to the surrounding spectral floor. A single narrow spur
    // must not be mistaken for a wide FM broadcast. Use only the interior of each FFT.
    func measure(_ db:[Float],center:Int,range:ClosedRange<Int>) -> [Hit] {
        let step=prefs.scanStep,mode=prefs.current.mode
        let threshold=Float(prefs.threshold)-(prefs.kind == .deep ? 2:0)
        guard db.count==Int(RX_FFT) else{return []}
        let grid=(prefs.band == .mw || prefs.band == .fm || prefs.band == .sw) ? 0:prefs.scanRange.lowerBound
        let start=grid+((range.lowerBound-grid+step-1)/step)*step
        let hzPerBin=Double(RX_RATE)/Double(RX_FFT)
        let floorBins=Array(db[600..<(db.count-600)]).sorted()
        let noise=floorBins[floorBins.count/5]
        var hits=[Hit]()
        let wfm=mode == .wfm
        let half = wfm ? 65000:min(prefs.current.width/2, step/2)
        let width=max(2,Int(Double(half)/hzPerBin))
        for hz in stride(from:start,through:range.upperBound,by:step) {
            let bin=db.count/2+Int((Double(hz-center)/hzPerBin).rounded())
            let radius=max(width,wfm ? 85:mode == .am ? 40:0)
            if bin-radius<0 || bin+radius>=db.count {continue}
            let patch=db[(bin-width)...(bin+width)]
            var score:Float
            if wfm {
                let sorted=patch.sorted()
                let broad=sorted[sorted.count*3/4]-noise
                let peak=sorted[sorted.count-3]-noise
                let core=db[(bin-85)...(bin+85)].max() ?? noise
                score=min(broad+3,peak-3)+(core-noise>23 ? 2:0)
            } else if mode == .am {
                let carrier=db[(bin-2)...(bin+2)].max() ?? noise
                if prefs.verifyAM {
                    // Local flanks exclude the wanted carrier and most audio.
                    // A median tolerates a strong adjacent station on one side.
                    let near=Array(db[(bin-40)...(bin-10)])+db[(bin+10)...(bin+40)]
                    let floor=near.sorted()[near.count/2]
                    score=carrier-floor
                }else{
                    let local=db[(bin-40)...(bin+40)].sorted()[25]
                    score=min(carrier-noise,carrier-local+2)
                }
            } else {
                let peak=patch.max() ?? noise
                let avg=patch.reduce(0,+)/Float(patch.count)
                score=min(peak-noise,avg-noise+7)
            }
            if score<threshold{continue}
            if prefs.precise && !wfm && !prefs.verifyAM {
                // Compare against both shoulders. A wide noise plateau must not
                // produce a whole run of adjacent "stations" on a narrow grid.
                let span=max(12,width*3)
                let guardBins=width+max(3,width/3)
                var sides=Array(db[max(0,bin-guardBins-span)..<max(0,bin-guardBins)])
                sides += db[min(db.count,bin+guardBins)..<min(db.count,bin+guardBins+span)]
                guard !sides.isEmpty else{continue}
                sides.sort()
                let floor=sides[sides.count/2]
                let contrast=(patch.max() ?? floor)-floor
                score=min(score,contrast+1.5)
            }
            if score>=threshold {hits.append(Hit(hz:hz,score:score))}
        }
        return hits
    }
    func merge(_ hits:[Hit]) -> [Hit] {
        let separation=prefs.current.mode == .wfm ? 180_000 : min(prefs.scanStep,prefs.current.width)
        var kept=[Hit]()
        var occupied=[Int:Int]()
        for h in hits.sorted(by:{$0.score==$1.score ? $0.hz<$1.hz:$0.score>$1.score}) {
            let slot=h.hz/separation
            if ((slot-1)...(slot+1)).contains(where:{key in
                if let neighbor=occupied[key]{return abs(neighbor-h.hz)<separation}
                return false
            }){continue}
            kept.append(h);occupied[slot]=h.hz
        }
        return kept.sorted{$0.hz<$1.hz}
    }
    func accumulated(_ readings:[Int:[Float]])->[Hit]{
        let votes=prefs.kind == .deep ? 3:2
        return readings.compactMap{hz,scores in
            guard scores.count>=votes else{return nil}
            return Hit(hz:hz,score:scores.sorted(by:>)[votes-1])
        }
    }
    func sweep(device:Dongle,cancelled:()->Bool,progress:(ScanProgress)->Void) throws -> [Hit] {
        if prefs.integrateMW {
            return try sweepMW(cancelled:cancelled,progress:progress,sample:device.sampleMW)
        }
        let windows=plan
        var hits=[Hit]()
        var lastUpdate=Date.distantPast
        for (n,win) in windows.enumerated() {
            var observations=[Int:[Float]]()
            for center in win.centers {
                if cancelled(){throw CancellationError()}
                let p=try device.spectrum(center,low:win.low)
                let candidates=measure(p,center:center,range:win.range)
                for h in candidates {observations[h.hz,default:[]].append(h.score)}
            }
            hits += accumulated(observations)
            if Date().timeIntervalSince(lastUpdate)>0.15 || n==windows.count-1 {
                let share=(prefs.verifyBroadcast || prefs.verifyAM) ? 0.4:1.0
                progress(.sweeping(share*Double(n+1)/Double(windows.count),win.range.upperBound,merge(hits).count))
                lastUpdate=Date()
            }
        }
        if cancelled(){throw CancellationError()}
        return merge(hits)
    }
    func refine(_ hits:[Hit],cancelled:()->Bool,progress:(ScanProgress)->Void,
                verifyAM:((Int)throws->AMProbe)?=nil,verifyMW:((Int)throws->MWCheck)?=nil,
                verify:(Int)throws->FMProbe)throws->[Hit] {
        guard !cancelled() else{throw CancellationError()}
        guard prefs.precise else{return hits}
        if prefs.verifyAM{
            var result=[Hit]()
            for (i,hit) in hits.enumerated(){
                if cancelled(){throw CancellationError()}
                progress(.verifying(i,hits.count,hit.hz))
                let checked:Hit?
                if prefs.integrateMW {
                    guard let verifyMW else{throw RadioError("中波复测器未就绪，原台库未改动。")}
                    checked=inspectMW(hit,try verifyMW(hit.hz))
                }else{
                    guard let verifyAM else{throw RadioError("AM 复测器未就绪，原台库未改动。")}
                    checked=Reception.inspectAM(hit,try verifyAM(hit.hz))
                }
                if cancelled(){throw CancellationError()}
                if let checked {result.append(checked)}
            }
            if let last=hits.last{progress(.verifying(hits.count,hits.count,last.hz))}
            return result
        }
        if !prefs.verifyBroadcast {
            return hits.map { hit in
                var h=hit
                let quality=Int(min(100,max(0,(hit.score-5)*3.5+24)))
                h.report=Reception(quality:quality,detectedAt:Date())
                return h
            }
        }
        var result=[Hit]()
        for (i,h) in hits.enumerated(){
            if cancelled(){throw CancellationError()}
            progress(.verifying(i,hits.count,h.hz))
            let rounds=prefs.kind == .deep ? 3:1
            var passes=[Hit]()
            for _ in 0..<rounds{
                if cancelled(){throw CancellationError()}
                let measurement=try verify(h.hz)
                if cancelled(){throw CancellationError()}
                if let inspected=Reception.inspect(h,measurement){passes.append(inspected)}
            }
            if passes.count>rounds/2 {
                passes.sort{($0.report?.quality ?? 0)<($1.report?.quality ?? 0)}
                result.append(passes[(passes.count-1)/2])
            }
        }
        if let last=hits.last{progress(.verifying(hits.count,hits.count,last.hz))}
        return result
    }
    func run(device:Dongle,cancelled:()->Bool,progress:(ScanProgress)->Void)throws->[Hit]{
        let hits=try sweep(device:device,cancelled:cancelled,progress:progress)
        return try refine(hits,cancelled:cancelled,progress:progress,verifyAM:device.verifyAM,verifyMW:device.verifyMW,verify:device.verifyFM)
    }
}
