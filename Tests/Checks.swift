import Foundation
import AVFoundation

@main struct Checks {
    @MainActor static func main(){
        do {try check()} catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
    @MainActor static func check() throws {
        if CommandLine.arguments.contains("--output-check"){
            // No USB receiver, and the ring stays empty. Check the default Core Audio route.
            let speaker=Speaker()
            for _ in 0..<2{
                guard let dsp=DSP(Preferences()) else{throw RadioError("DSP initialization failed")}
                try speaker.start(dsp,volume:0)
                RunLoop.main.run(until:Date().addingTimeInterval(0.3))
                speaker.stop()
            }
            print("PASS AVAudioEngine start, silent output, stop and restart")
            return
        }
        if CommandLine.arguments.contains("--usb-soak") {
            let n=try counter(98_100_000,seconds:60)
            print("Counter, frames",n,"in 60 seconds")
            guard n>2_820_000 && n<2_930_000 else{throw RadioError("Sustained throughput low")}
            return
        }
        if CommandLine.arguments.contains("--usb-counter") {
            let n=try counter(98_100_000,seconds:3)
            print("Counter, frames",n,"in 3 seconds")
            guard n>130000 && n<155000 else{throw RadioError("Unexpected counter throughput")}
            return
        }
        if CommandLine.arguments.contains("--usb-cycles") {
            for i in 0..<40 {
                let n=try counter(88_000_000+i*500_000,seconds:[0.045,0.075,0.12,0.18][i%4])
                guard n>0 else{throw RadioError("No samples on cycle \(i+1)")}
                if i%10==9 {print("PASS",i+1,"counter-mode tune, read, stop and close cycles")}
            }
            return
        }
        if CommandLine.arguments.contains("--scan"){
            try hardware()
            return
        }
        if CommandLine.arguments.contains("--field-usb"){
            try fieldUSB()
            return
        }
        try fieldTests()
        try precisionTests()
        try version25()
        try amTests()
        try mediumWaveTests()
        var prefs=Preferences()
        for band in Band.allCases {
            prefs.band=band
            let t=prefs.current
            precondition(band.parse(band.format(t.hz))==t.hz)
            precondition(band.parse("nan")==nil && band.parse("0")==nil)
            let windows=Scanner(prefs:prefs).plan
            precondition(windows.first!.range.lowerBound==band.range.lowerBound && windows.last!.range.upperBound==band.range.upperBound)
            for (a,b) in zip(windows,windows.dropFirst()) {precondition(a.range.upperBound+1==b.range.lowerBound)}
        }
        prefs.band = .fm
        precondition(Band.fm.parse("98100 kHz")==98100000)
        let scan=Scanner(prefs:prefs)
        var spectrum=[Float](repeating:-85,count:Int(RX_FFT))
        for j in 3890...4300 {spectrum[j] = -53}
        spectrum[5100] = -20
        let hits=scan.merge(scan.measure(spectrum,center:98100000,range:97200000...99000000))
        precondition(hits.count==1 && hits[0].hz==98100000)
        let file=URL(fileURLWithPath:".build/test-\(UUID().uuidString).sqlite")
        defer{try? FileManager.default.removeItem(at:file)}
        do{
            let store=try Library(url:file)
            let count=try store.merge(hits+hits,prefs:prefs)
            precondition(count==1)
            try store.favorite(prefs)
            var s=store.all[0];s.name="已改名";try store.save(s)
            let n=try store.merge(hits,prefs:prefs)
            precondition(n==0 && store.all.count==1)
        }
        let reopened=try Library(url:file)
        precondition(reopened.all[0].favorite && reopened.all[0].name=="已改名" && reopened.lastKeys(.fm)?.count==1)
        try reopened.merge([],prefs:prefs)
        precondition(reopened.all.count==1 && !reopened.all[0].heard && reopened.lastKeys(.fm)?.count==0)
        try reopened.delete(reopened.all[0]);precondition(reopened.all.isEmpty)
        for mode in Mode.allCases {
            prefs.current=Tuning(98100000,mode,100000)
            let dsp=DSP(prefs)!
            let samples=[UInt8](repeating:128,count:65536)
            var values=[Float](repeating:0,count:512)
            for _ in 0..<10 {rx_process(dsp.ptr,samples,UInt32(samples.count))}
            precondition(rx_frames(dsp.ptr)==6553)
            rx_output(dsp.ptr,&values,512)
            precondition(values.allSatisfy{$0.isFinite && abs($0)<=1})
        }
        print("PASS frequency, band coverage, FFT scoring, dedup, favorite, rename, disk reopen, empty scan, DSP rate & buffer bounds")
    }
    static func counter(_ hz:Int,seconds:Double)throws -> UInt64 {
        var p=Preferences()
        p.current.hz=hz
        let dev=try Dongle(p)
        try dev.tune(center:p.center,low:false)
        guard rtlsdr_set_testmode(dev.ptr,1)==0 else {throw RadioError("Test counter unavailable")}
        defer{rtlsdr_set_testmode(dev.ptr,0)}
        guard rtlsdr_reset_buffer(dev.ptr)==0 else{throw RadioError("Counter reset failed")}
        let dsp=DSP(p)!
        let group=DispatchGroup()
        let job=Job(dsp)
        DispatchQueue.global().async(group:group){
            let start=ProcessInfo.processInfo.systemUptime
            var samples=[Float](repeating:0,count:960)
            var right=samples
            while ProcessInfo.processInfo.systemUptime-start<seconds {
                rx_stereo_output(dsp.ptr,&samples,&right,960)
                precondition(right.allSatisfy{$0.isFinite && abs($0)<=1})
                precondition(samples.allSatisfy{$0.isFinite && abs($0)<=1})
                Thread.sleep(forTimeInterval:0.009)
            }
            job.cancel()
        }
        let rc=rx_play(dsp.ptr,dev.ptr)
        group.wait()
        guard rc==0 else{throw RadioError("Counter stream interrupted (\(rc))")}
        return rx_frames(dsp.ptr)
    }
    static func hardware()throws{
        var p=Preferences()
        p.precise = !CommandLine.arguments.contains("--quick")
        if CommandLine.arguments.contains("--deep"){p.kind = .deep}
        if let i=CommandLine.arguments.firstIndex(of:"--threshold"){p.threshold=Int(CommandLine.arguments[i+1]) ?? 10}
        if let i=CommandLine.arguments.firstIndex(of:"--gain"){p.gain=Int(CommandLine.arguments[i+1]) ?? -1}
        if CommandLine.arguments.contains("--mw"){p.band = .mw}
        if CommandLine.arguments.contains("--sw"){p.band = .sw}
        if CommandLine.arguments.contains("--direct"){p.frontEnd = .direct}
        if p.band == .sw && CommandLine.arguments.contains("--broadcast-bands"){p.limits[p.band.id]=[5_900_000,12_100_000]}
        let dev=try Dongle(p)
        print("Tuner:",dev.name,"Band:",p.band.id,"gain:",p.gain)
        let scanner=Scanner(prefs:p)
        let start=Date()
        var hits=try scanner.sweep(device:dev,cancelled:{false}) { _ in }
        if CommandLine.arguments.contains("--stable"){
            var observations=[Int:[Hit]]()
            for h in hits {observations[h.hz,default:[]].append(h)}
            for _ in 0..<2{
                let batch=try scanner.sweep(device:dev,cancelled:{false}) { _ in }
                for h in batch {observations[h.hz,default:[]].append(h)}
            }
            hits=scanner.merge(observations.compactMap{hz,values in
                guard values.count>=2 else{return nil}
                return values.sorted{$0.score>$1.score}[1]
            })
        }
        print("Sweep",hits.count,"elapsed",Date().timeIntervalSince(start))
        if p.integrateMW {
            for h in hits {print("MW",h.hz,h.mw?.description ?? "")}
        }
        if CommandLine.arguments.contains("--compare") && p.verifyBroadcast{
            print("MHz  score  DC  spread  modulation  jitter  pilot  margin  windows  quality")
            var accepted=0,pending=0
            for h in hits {
                let f=try dev.verifyFM(hz:h.hz)
                let report=Reception.inspect(h,f)?.report
                if let report{if report.candidate{pending+=1}else{accepted+=1}}
                print(p.band.format(h.hz),String(format:"%5.1f %6.0f %6.0f %6.0f %6.0f %5.0f %5.1f %d",h.score,f.offset,f.scatter,f.deviation,f.jitter,f.pilot,f.pilotMargin,f.pilotBlocks),report?.quality ?? -1)
            }
            print("Accepted",accepted,"pending",pending,"rejected",hits.count-accepted-pending)
            return
        }
        hits=try scanner.refine(hits,cancelled:{false},progress:{_ in},verifyAM:dev.verifyAM,verifyMW:dev.verifyMW,verify:dev.verifyFM)
        print("Found",hits.count,"elapsed",Date().timeIntervalSince(start))
        if p.verifyAM{
            print("AM modulated",hits.filter{$0.report?.candidate==false}.count,"pending",hits.filter{$0.report?.candidate==true}.count)
            for h in hits.prefix(24){
                if let m=h.report?.am {print(h.hz,m.stable,m.modulated,m.windows,m.prominence,m.coherence)}
                if let trace=h.report?.mw{print(h.hz,trace.description)}
            }
        }
        for hit in hits.prefix(50) {print(p.band.format(hit.hz),String(format:"%.1f dB",hit.score))}
        if CommandLine.arguments.contains("--detail"){
            for win in scanner.plan.prefix(12) {
                let c=win.centers[0],db=try dev.spectrum(c,low:win.low)
                let ranked=Array(db[600..<7592]).sorted()
                print(c, "floor - p90 - max",ranked[1398],ranked[6292],ranked.last!)
            }
        }
        if CommandLine.arguments.contains("--save") && !hits.isEmpty {
            let store=try Library()
            let n=try store.merge(hits,prefs:p)
            print("Added",n,"saved",store.all.count)
            let reopened=try Library()
            precondition(reopened.lastKeys(p.band)?.count==hits.count)
            print("Reopened",reopened.all.count,"rows",try Library.defaultURL().path)
        }
    }
}

extension Checks {
    // RF-only fixtures. No programme audio, device or output session is involved.
    static func carrier(_ offset:Int,_ pilot:Bool,shift:Int=1) -> [UInt8] {
        var bytes=[UInt8](repeating:0,count:524288)
        let rate=Double(RX_RATE)
        for i in 0..<(bytes.count/2) {
            let t=2*Double.pi*Double(i)/rate
            let phase=Double(offset-shift*600000)*t+(pilot ? 6000/19000.0*sin(19000*t):0)
            bytes[2*i]=UInt8((127.5+84*cos(phase)).rounded())
            bytes[2*i+1]=UInt8((127.5+84*sin(phase)).rounded())
        }
        return bytes
    }
    static func probe(_ bytes:[UInt8],_ shift:Int=1) -> FMProbe {
        var m=FMProbe()
        precondition(rx_measure_fm(bytes,Int32(bytes.count),180000,Int32(shift),&m)==0)
        return m
    }
    static func precisionTests()throws{
        let a=carrier(3100,true),b=carrier(-4300,true,shift:-1)
        let ma=probe(a),mb=probe(b,-1)
        print("RF probe",ma.offset,ma.pilot,ma.pilotBlocks,mb.offset,mb.pilotBlocks)
        precondition(abs(ma.offset-3100)<25 && abs(mb.offset+4300)<25)
        precondition(ma.pilotBlocks==4 && mb.pilotBlocks==4)
        let noPilot=probe(carrier(0,false))
        precondition(noPilot.pilotBlocks==0)
        let hit=Hit(hz:98100000,score:29)
        let strong=Reception.inspect(hit,ma)!
        precondition(strong.report!.quality>=85 && strong.report!.pilot==true)
        precondition(Reception.inspect(hit,noPilot)?.report?.candidate==true)
        var mono=noPilot;mono.deviation=10500;mono.scatter=600;mono.jitter=9600
        precondition(Reception.inspect(hit,mono)?.report?.candidate==false)
        var off=mono;off.offset=48000
        precondition(Reception.inspect(hit,off)==nil)
        var noisy=mono;noisy.jitter=98000
        precondition(Reception.inspect(hit,noisy)==nil)
        var p=Preferences()
        let dsp=DSP(p)!
        let base=carrier(3100,false)
        for _ in 0..<22 {rx_process(dsp.ptr,base,Int32(base.count).magnitude)}
        let corrected=rx_correction(dsp.ptr)
        print("AFC +3100 Hz ->",corrected)
        precondition(abs(corrected-3100)<300)
        p.afc=false
        let fixed=DSP(p)!
        for _ in 0..<8 {rx_process(fixed.ptr,base,UInt32(base.count))}
        precondition(rx_correction(fixed.ptr)==0)
        var cancel=false
        do{
            _=try Scanner(prefs:p).refine([hit,hit],cancelled:{cancel},progress:{_ in}){_ in cancel=true;return ma}
            preconditionFailure("cancel ignored")
        }catch is CancellationError{}
        p.precise=false
        let quick=try Scanner(prefs:p).refine([hit],cancelled:{false},progress:{_ in}){_ in fatalError()}
        precondition(quick.first?.report==nil)
        let old=try JSONEncoder().encode(Preferences())
        let decoded=try JSONDecoder().decode(Preferences.self,from:old)
        precondition(decoded.precise && decoded.afc)
        let store=try Library(memory:true)
        try store.merge([hit],prefs:p)
        try store.favorite(p)
        p.precise=true
        let n=try store.merge([strong],prefs:p)
        precondition(n==0 && store.all[0].favorite && store.all[0].report==strong.report)
        p.band = .uhf
        var db=[Float](repeating:-80,count:Int(RX_FFT))
        for i in 3650...4500{db[i] = -45}
        let range=433490000...433510000
        let narrow=Scanner(prefs:p).measure(db,center:433500000,range:range)
        p.precise=false
        let oldNarrow=Scanner(prefs:p).measure(db,center:433500000,range:range)
        precondition(narrow.isEmpty && !oldNarrow.isEmpty)
        if FileManager.default.fileExists(atPath:".build/v1.0/before.sqlite") {
            let temp=URL(fileURLWithPath:".build/upgrade-\(UUID().uuidString).sqlite")
            try FileManager.default.copyItem(at:URL(fileURLWithPath:".build/v1.0/before.sqlite"),to:temp)
            defer{try? FileManager.default.removeItem(at:temp)}
            let upgraded=try Library(url:temp)
            let saved=upgraded.all.map{$0.id},favorites=upgraded.all.filter{$0.favorite}.map{$0.id}
            try upgraded.merge([strong],prefs:Preferences())
            let reopened=try Library(url:temp)
            precondition(Set(saved).isSubset(of:Set(reopened.all.map{$0.id})))
            precondition(favorites==reopened.all.filter{$0.favorite}.map{$0.id})
            precondition(reopened.all.first{$0.key==Station.id(.fm,Preferences().current)}?.report?.quality==strong.report?.quality)
            print("PASS upgrade on copy",saved.count,"rows",favorites.count,"favorites")
        }
        print("PASS pilot, mono, noise, offset, AFC, cancellation, quick mode, adjacent noise rejection")
    }
}

extension Checks{
    static func version25()throws{
        var p=Preferences()
        p.kind = .deep
        let scanner=Scanner(prefs:p)
        precondition(scanner.plan.allSatisfy{$0.centers.count==6})
        let picks=scanner.accumulated([98100000:[13,14,12,10],94200000:[25,25]])
        precondition(picks.count==1 && picks[0].score==12)
        var attempts=0
        let hits=try scanner.refine(picks,cancelled:{false},progress:{_ in}){_ in
            attempts+=1
            var probe=FMProbe();probe.deviation=6000;probe.jitter=4000
            if attempts==2{probe.offset=75000}
            return probe
        }
        precondition(attempts==3 && hits.count==1)
        p.kind = .quick;precondition(!p.precise && p.kind == .quick)
        p.kind = .precise;precondition(p.precise && p.kind == .precise)
        var s=Station(band:.fm,tuning:Tuning(103900000,.wfm,100000))
        precondition(s.title("北京")=="北京交通广播" && s.title("上海").isEmpty)
        s.rds="RADIO 25";precondition(s.title("北京")=="RADIO 25")
        s.name="手动";s.artwork=Data([1,2]);s.transmitter=Site(40,115)
        precondition(s.title("北京")=="手动")
        let point=Site(0,0).route(to:Site(0,1))
        precondition(abs(point.km-111.195)<0.01 && point.bearing==90)
        precondition(Site("nan","0")==nil && Site("91","110")==nil)
        let wrap=Programme(title:"测试",khz:6110,start:1380,end:30)
        precondition(wrap.onAir(0) && wrap.onAir(1400) && !wrap.onAir(30) && !wrap.onAir(300))
        precondition(wrap.slot(offset:480)=="07:00–08:30")
        precondition(Programme.table.allSatisfy{Band.sw.range.contains($0.khz*1000) && $0.source != nil})
        precondition(Set(Programme.table.map(\.id)).count==Programme.table.count)
        let folder=URL(fileURLWithPath:".build")
        let old=folder.appending(path:"v1.1.1/current.sqlite")
        let new=folder.appending(path:"v25-\(UUID().uuidString).sqlite")
        defer{try? FileManager.default.removeItem(at:new)}
        if FileManager.default.fileExists(atPath:old.path){try FileManager.default.copyItem(at:old,to:new)}
        let lib=try Library(url:new)
        let before=lib.all.map(\.key),favorites=lib.all.filter(\.favorite).map(\.key)
        if let original=lib.all.first(where:{$0.key==s.key}){s.favorite=original.favorite}
        try lib.save(s)
        var log=Listening(key:s.key,band:.fm,tune:s.tuning,title:s.name)
        try lib.record(log);log.seconds=52;try lib.record(log)
        try lib.sample(Reading(db:-48,noise:-93),key:s.key)
        let reloaded=try Library(url:new)
        let stored=try reloaded.journal(),values=try reloaded.signal(s.key),empty=try reloaded.signal("unused")
        precondition(stored.first?.seconds==52 && stored.filter{$0.id==log.id}.count==1)
        precondition(values.last?.db == -48 && empty.isEmpty)
        precondition(Set(before).isSubset(of:Set(reloaded.all.map(\.key))))
        precondition(favorites==reloaded.all.filter(\.favorite).map(\.key))
        precondition(reloaded.all.first(where:{$0.key==s.key})?.artwork==s.artwork)
        try reloaded.clearJournal()
        let after=try reloaded.journal(),history=try reloaded.signal(s.key)
        precondition(after.isEmpty && history.isEmpty && reloaded.all.count==lib.all.count)
        print("PASS v2.5 upgrade on copy",before.count,"stations",favorites.count,"favorites, deep votes, schedule, site, station priority, logs, history, clear")
    }
}

extension Checks{
    static func amTests()throws{
        var p=Preferences();p.band = .sw;p.kind = .deep
        let hz=9570000,range=9565000...9575000,center=hz+600000
        var db=[Float](repeating:-85,count:Int(RX_FFT))
        db[2048] = -76
        func sweep(_ cfg:Preferences)->[Hit]{
            Scanner(prefs:cfg).measure(db,center:center,range:range)
        }
        var other=p;other.kind = .precise
        precondition(sweep(other).isEmpty && Scanner(prefs:other).plan[0].centers.count==3)
        let hits=sweep(p)
        precondition(hits.count==1 && hits.first?.hz==hz && hits.first?.score==9)
        let scanner=Scanner(prefs:p)
        precondition(scanner.accumulated([hz:[9,9]]).isEmpty)
        precondition(scanner.accumulated([hz:[9,9,9]]).count==1)
        db[2048] = -77;precondition(sweep(p).count==1)
        db[2048] = -77.2;precondition(sweep(p).isEmpty)
        for k in 1990...2100{db[k] = -61}
        precondition(sweep(p).isEmpty)
        precondition(scanner.measure(db,center:hz-1199500,range:hz...hz).isEmpty)
        var am=AMProbe()
        am.stable=7;am.modulated=5;am.windows=8;am.prominence=22;am.offset=320;am.coherence=0.36
        func refine(_ probe:AMProbe)throws->[Hit]{
            try scanner.refine(hits,cancelled:{false},progress:{_ in},verifyAM:{_ in probe},verify:{_ in fatalError()})
        }
        let passed=try refine(am)
        precondition(passed.first?.report?.candidate==false && passed.first?.report?.am?.stable==7)
        let original=passed[0].report!
        let data=try JSONEncoder().encode(original)
        let restored=try JSONDecoder().decode(Reception.self,from:data)
        precondition(restored==original && original.summary.contains("载波"))
        am.modulated=0;am.coherence=0
        let silent=try refine(am)
        precondition(silent.first?.report?.candidate==true)
        am.stable=2
        let rejected=try refine(am);precondition(rejected.isEmpty)
        var cancel=false
        do{
            _=try scanner.refine(hits,cancelled:{cancel},progress:{_ in},verifyAM:{_ in cancel=true;return am},verify:{_ in fatalError()})
            preconditionFailure("cancel ignored")
        }catch is CancellationError{}
        other.kind = .quick
        let swift=try Scanner(prefs:other).refine(hits,cancelled:{false},progress:{_ in},verify:{_ in fatalError()})
        precondition(swift.first?.report==nil)
        precondition(p.amSync && p.verifyAM)
        p.band = .mw;precondition(p.verifyAM)
        p.band = .vhf;precondition(!p.verifyAM)
        p.band = .sw;p.current.mode = .usb;precondition(!p.verifyAM)
        print("PASS AM deep 9/8 dB accepted, <8 dB rejected, local plateau, AM votes, evidence, cancellation and report round-trip")
    }
}

extension Checks {
    static func mediumWaveTests() throws {
        var p=Preferences()
        p.band = .mw
        let scan=Scanner(prefs:p)
        func peak(_ delta:Float,_ db:Float=17)->MWPeak{
            MWPeak(offset:delta,prominence:db)
        }
        let unstable=[peak(0),peak(-70),peak(55)]
        precondition(scan.mwTrace(unstable,passes:3)==nil)
        precondition(scan.mwTrace([peak(.nan),peak(0),peak(2,.infinity)],passes:3)==nil)
        precondition(scan.mwTrace([peak(-751),peak(-753)],passes:3)==nil)
        precondition(scan.mwTrace([peak(5,9),peak(5,14)],passes:3)==nil)
        var passes=0,progress=[Double]()
        let found=try scan.sweepMW(cancelled:{false},progress:{progress.append($0.fraction)}){center,first,count in
            precondition(count==120 && first==531000 && center==scan.plan[0].centers[passes])
            var peaks=[MWPeak](repeating:peak(0,2),count:count)
            peaks[0]=peak(-110+Float(passes))
            peaks[52]=unstable[passes]
            peaks[119]=peak(180-Float(passes))
            passes+=1
            return peaks
        }
        precondition(found.map(\.hz)==[531000,1602000] && passes==3 && progress==progress.sorted())
        precondition(progress.first==0 && progress.last==0.4)
        let weak=MWCheck(peak:peak(-113,14),am:AMProbe())
        let silent=scan.inspectMW(found[0],weak)!
        precondition(silent.report?.candidate==true && silent.report?.mw?.matches==3 && silent.report?.am==nil)
        precondition(scan.inspectMW(found[0],MWCheck(peak:peak(-113,3),am:AMProbe()))==nil)
        precondition(scan.inspectMW(found[0],MWCheck(peak:peak(29),am:AMProbe()))==nil)
        var am=AMProbe()
        am.windows=4;am.stable=4;am.modulated=3;am.offset=180;am.coherence=0.48;am.prominence=27
        let strong=MWCheck(peak:peak(179),am:am)
        let wrong=scan.inspectMW(found[0],MWCheck(peak:peak(-111),am:am))
        precondition(wrong?.report?.candidate==true)
        let checked=try scan.refine(found,cancelled:{false},progress:{_ in},
            verifyAM:{_ in fatalError()},verifyMW:{$0==531000 ? weak:strong},verify:{_ in fatalError()})
        precondition(checked.count==2 && checked[1].report?.candidate==false)
        precondition(checked[1].report?.mw?.confirmedMargin==17 && checked[1].report?.summary.contains("中波载波")==true)
        let url=URL(fileURLWithPath:".build/test-mw-\(UUID().uuidString).sqlite")
        defer{try? FileManager.default.removeItem(at:url)}
        do{
            let library=try Library(url:url)
            try library.merge(checked,prefs:p)
            p.current.hz=531000;try library.favorite(p)
        }
        let reopened=try Library(url:url)
        precondition(reopened.all.map(\.report)==checked.map(\.report))
        precondition(reopened.all[0].favorite && reopened.all[0].tuning.hz==531000 && reopened.lastKeys(.mw)?.count==2)
        var cancel=false
        do{
            _=try scan.sweepMW(cancelled:{cancel},progress:{_ in}){_,_,n in
                cancel=true;return Array(repeating:peak(0),count:n)
            }
            preconditionFailure("MW cancellation missed")
        }catch is CancellationError{}
        cancel=false
        do{
            _=try scan.refine(found,cancelled:{cancel},progress:{_ in},verifyMW:{_ in cancel=true;return weak},verify:{_ in fatalError()})
            preconditionFailure("MW retune cancellation missed")
        }catch is CancellationError{}
        p.kind = .deep
        p.limits[p.band.id]=[993001,1007000]
        let deep=Scanner(prefs:p)
        precondition(deep.plan.first?.centers.count==6)
        precondition(deep.mwTrace([peak(15),peak(19)],passes:6)==nil)
        precondition(deep.mwTrace([peak(0),peak(7),peak(14)],passes:6)==nil)
        precondition(deep.mwTrace([peak(0,8),peak(1,7.99),peak(0,9)],passes:6)==nil)
        let custom=try deep.sweepMW(cancelled:{false},progress:{_ in}){_,first,count in
            precondition(first==999000 && count==1)
            return [peak(41,8)]
        }
        precondition(custom.count==1 && custom.first?.mw?.matches==6)
        p.limits[p.band.id]=[1000000,1006000]
        do{
            _=try Scanner(prefs:p).sweepMW(cancelled:{false},progress:{_ in}){_,_,_ in fatalError()}
            preconditionFailure("range without a channel")
        }catch is RadioError{}
        p.kind = .quick;precondition(!p.integrateMW)
        p.kind = .precise;p.current.mode = .usb;precondition(!p.integrateMW)
        p.band = .sw;precondition(!p.integrateMW && p.verifyAM)
        print("PASS MW 120 channels, repeatable offsets, wandering spurs, retune, weak candidates, AM confirmation, cancel, custom ranges, SQLite reopen and favorites")
    }
}
