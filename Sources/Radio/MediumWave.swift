import Foundation

// Only scalar evidence is carried into the library. Previous records have no trace.
struct MWTrace: Codable, Equatable {
    let matches:Int, passes:Int
    let offset:Float, margin:Float
    var confirmedMargin:Float?
    var description:String {
        let scan=String(format:"中波载波 %d/%d 次一致 · 偏移 %+.1f Hz",matches,passes,offset)
        guard let confirmedMargin else{return scan}
        return scan+String(format:"\n相对局部底噪，初扫 %.1f dB · 复测 %.1f dB",margin,confirmedMargin)
    }
}

struct MWCheck {
    let peak:MWPeak
    let am:AMProbe
}

extension Dongle {
    func sampleMW(center:Int,first:Int,count:Int)throws->[MWPeak] {
        try tune(center:center,low:true)
        var peaks=[MWPeak](repeating:MWPeak(),count:count)
        let rc=rx_capture_mw(ptr,prefs.kind == .deep ? 1:0,Int32(center),Int32(first),Int32(count),&peaks,0,nil)
        guard rc==0 else{throw RadioError("中波采样中断（\(rc)），原台库未改动。")}
        return peaks
    }
    func verifyMW(hz:Int)throws->MWCheck {
        // Independent retune. Use one new sample for both the long carrier
        // measurement and the usual short-window AM sideband checks.
        let center=hz+600000
        try tune(center:center,low:true)
        var peak=MWPeak(),am=AMProbe()
        let rc=rx_capture_mw(ptr,prefs.kind == .deep ? 1:0,Int32(center),Int32(hz),1,&peak,Int32(prefs.current.width),&am)
        guard rc==0 else{throw RadioError("中波复测中断（\(rc)），原台库未改动。")}
        return MWCheck(peak:peak,am:am)
    }
}

extension Scanner {
    private var mwThreshold:Float {Float(prefs.threshold)-(prefs.kind == .deep ? 2:0)}
    private var mwTolerance:Float {prefs.kind == .deep ? 8:15}

    // One peak per independent tuning. A moving spur cannot win votes by
    // merely falling anywhere inside the same 1.5 kHz search interval.
    func mwTrace(_ readings:[MWPeak],passes:Int)->MWTrace? {
        let needed=prefs.kind == .deep ? 3:2
        let peaks=readings.filter{
            $0.offset.isFinite && abs($0.offset)<=750 && $0.prominence.isFinite && $0.prominence>=mwThreshold
        }.sorted{$0.offset<$1.offset}
        guard peaks.count>=needed else{return nil}
        var best:MWTrace?
        for i in 0...(peaks.count-needed) {
            let group=peaks[i...].prefix{$0.offset-peaks[i].offset<=mwTolerance}
            guard group.count>=needed else{continue}
            let score=group.map(\.prominence).sorted(by:>)[needed-1]
            if let b=best,b.matches>group.count || (b.matches==group.count && b.margin>=score){continue}
            let mid=i+group.count/2
            let offset=(peaks[mid].offset+peaks[i+(group.count-1)/2].offset)/2
            best=MWTrace(matches:group.count,passes:passes,offset:offset,margin:score)
        }
        return best
    }

    func sweepMW(cancelled:()->Bool,progress:(ScanProgress)->Void,
                 sample:(Int,Int,Int)throws->[MWPeak]) throws ->[Hit] {
        guard let window=plan.first else{return []}
        let first=(window.range.lowerBound+8999)/9000*9000
        guard first<=window.range.upperBound else{throw RadioError("范围内没有中波频道，请扩大范围或选择全段。")}
        let count=(window.range.upperBound-first)/9000+1
        let total=window.centers.count
        var channels=[[MWPeak]](repeating:[],count:count)
        progress(.integrating(0,total,count))
        for (i,center) in window.centers.enumerated(){
            if cancelled(){throw CancellationError()}
            let peaks=try sample(center,first,count)
            if cancelled(){throw CancellationError()}
            guard peaks.count==count else{throw RadioError("中波频谱不完整，原台库未改动。")}
            for k in channels.indices{channels[k].append(peaks[k])}
            progress(.integrating(i+1,total,count))
        }
        return channels.indices.compactMap { k in
            guard let trace=mwTrace(channels[k],passes:total) else{return nil}
            return Hit(hz:first+k*9000,score:trace.margin,mw:trace)
        }
    }

    func inspectMW(_ hit:Hit,_ check:MWCheck)->Hit? {
        let peak=check.peak
        guard var trace=hit.mw,peak.offset.isFinite,peak.prominence.isFinite,
              abs(peak.offset)<=750,abs(peak.offset-trace.offset)<=mwTolerance,
              peak.prominence>=max(7,mwThreshold-2) else{return nil}
        trace.confirmedMargin=peak.prominence
        var result=hit
        result.mw=trace
        // Do not attribute modulation from a different nearby carrier to this one.
        if abs(check.am.offset-trace.offset)<=22,var checked=Reception.inspectAM(result,check.am){
            checked.report?.mw=trace
            return checked
        }
        // A very weak carrier may survive long integration but not a 43 ms
        // AM window. Keep it explicitly unconfirmed, never as detected speech.
        result.report=Reception(quality:20,offsetHz:Int(peak.offset.rounded()),mw:trace,detectedAt:Date())
        return result
    }
}
