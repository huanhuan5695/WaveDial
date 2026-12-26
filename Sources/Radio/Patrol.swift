import Foundation

enum VoiceBand:String,CaseIterable,Codable {
    case air="航空",two="业余 2 米",seventy="业余 70 厘米"
    var start:Int{switch self{case .air:return 118000000;case .two:return 144000000;case .seventy:return 430000000}}
    var end:Int{switch self{case .air:return 136975000;case .two:return 145987500;case .seventy:return 439987500}}
    var step:Int{self == .air ? 25000:12500}
    var band:Band{self == .seventy ? .uhf:.vhf}
    var mode:Mode{self == .air ? .am:.nfm}
    var width:Int{self == .air ? 9000:12500}
    var count:Int{(end-start)/step+1}
    var title:String{band.format(start)+" – "+band.format(end)+" MHz"}
    var frequency:Int{switch self{case .air:return start;case .two:return 145500000;case .seventy:return 433500000}}
    func configured(_ input:Preferences,hz:Int?=nil)->Preferences{
        var p=input
        p.band=band
        p.current=Tuning(hz ?? frequency,mode,step,width)
        p.limits[band.id]=[start,end]
        return p
    }
    var windows:[Range<Int>]{
        let block=1600000/step
        return stride(from:0,to:count,by:block).map{$0..<min(count,$0+block)}
    }
    func center(_ indexes:Range<Int>,pass:Int)->Int{
        // The centre stays between channels. Shift by whole channels on
        // alternate passes so receiver-fixed spurs move on the RF grid.
        start+((indexes.lowerBound+indexes.upperBound)/2+(pass%2==0 ? -2:2))*step+step/2
    }
    func hz(_ index:Int)->Int{start+index*step}
    func contrast(_ db:[Float],center:Int,hz:Int)->Float{
        let bin=Int(RX_FFT)/2+Int((Double(hz-center)*Double(RX_FFT)/Double(RX_RATE)).rounded())
        let reach=self == .air ? 32:19,inner=self == .air ? 14:12
        guard bin>=reach,bin+reach<db.count else{return -120}
        var edges=Array(db[(bin-reach)...(bin-inner)])
        edges+=db[(bin+inner)...(bin+reach)]
        edges.sort()
        let floor=edges[edges.count/2]
        let radius=self == .air ? 6:10
        let channel=db[(bin-radius)...(bin+radius)]
        let peak=channel.max() ?? floor
        // NFM speech can spread power over several bins. Use only the
        // centre portion of a channel, avoiding adjacent transmissions.
        if mode == .nfm{return max(peak-floor,channel.sorted()[15]-floor+3)}
        return peak-floor
    }
}

struct PatrolOptions {
    var band=VoiceBand.air
    var threshold:Float=12
    var delay:Double=2
    var muted=false
    var maxHold:Double=45
}
enum LiveMode:String{case patrol="守听",radar="雷达"}
struct HoldGate {
    var lastSignal:Double
    let started:Double
    init(now:Double){lastSignal=now;started=now}
    mutating func advance(score:Float,now:Double,options:PatrolOptions)->Bool{
        if score>=options.threshold-3{lastSignal=now}
        return now-lastSignal<options.delay && (options.maxHold==0 || now-started<options.maxHold)
    }
}
enum PatrolEvent {
    case measured(Int,[Float],Int)
    case listening(Int,Float,DSP?)
    case released
}
protocol PatrolSource {
    var prefs:Preferences{get}
    func spectrum(_ center:Int,low:Bool)throws->[Float]
    func readBlock(_ data:inout [UInt8])throws
}
extension Dongle:PatrolSource {}
struct Patrol {
    let options:PatrolOptions
    func run(_ dev:PatrolSource,cancelled:()->Bool,skip:()->Bool,event:(PatrolEvent)->Void)throws{
        let band=options.band
        var ignored=[Int:Double](),pass=0
        var iq=[UInt8](repeating:0,count:65536)
        var db=[Float](repeating:0,count:Int(RX_FFT))
        func clock()->Double{ProcessInfo.processInfo.systemUptime}
        while !cancelled(){
            for window in band.windows{
                if cancelled(){return}
                let center=band.center(window,pass:pass)
                let spectrum=try dev.spectrum(center,low:false)
                if cancelled(){return}
                let scores=window.map{band.contrast(spectrum,center:center,hz:band.hz($0))}
                event(.measured(window.lowerBound,scores,pass+1))
                let now=clock()
                let candidates=window.filter{i in
                    scores[i-window.lowerBound]>=options.threshold && (ignored[i] ?? 0)<=now
                }.sorted{scores[$0-window.lowerBound]>scores[$1-window.lowerBound]}
                for index in candidates.prefix(3){
                    if cancelled(){return}
                    let hz=band.hz(index)
                    var p=band.configured(dev.prefs,hz:hz)
                    p.squelch = -120
                    let second=try dev.spectrum(p.center,low:false)
                    let confirmed=band.contrast(second,center:p.center,hz:hz)
                    guard confirmed>=options.threshold-1 else{ignored[index]=clock()+3;continue}
                    if cancelled(){return}
                    let dsp=options.muted ? nil:DSP(p)
                    if !options.muted && dsp==nil{throw RadioError("无法初始化守听音频。")}
                    _=skip()
                    var gate=HoldGate(now:clock()),blocks=0
                    event(.listening(hz,confirmed,dsp))
                    while !cancelled() && !skip(){
                        try dev.readBlock(&iq)
                        if blocks%6==0{
                            rx_spectrum(iq,4,&db)
                            let score=band.contrast(db,center:p.center,hz:hz)
                            let present=score>=options.threshold-3
                            if let dsp{rx_squelch(dsp.ptr,present ? -120:10)}
                            if blocks%24==0{event(.measured(index,[score],pass+1))}
                            if !gate.advance(score:score,now:clock(),options:options){break}
                        }
                        if let dsp{rx_process(dsp.ptr,iq,UInt32(iq.count))}
                        blocks+=1
                    }
                    event(.released)
                    ignored[index]=clock()+10
                    break
                }
            }
            pass+=1
        }
    }
}

// Separate counts distinguish unsampled cells from monitored silence.
struct ActivityHour:Codable {
    let band:VoiceBand,hour:Int
    var seen:[Int],active:[Int]
    init(_ band:VoiceBand,hour:Int){
        self.band=band;self.hour=hour
        seen=Array(repeating:0,count:band.count);active=seen
    }
    static func stamp(_ date:Date)->Int{Int(date.timeIntervalSince1970/3600)}
    var id:String{"\(hour)-\(band.rawValue)"}
    mutating func add(start:Int,scores:[Float],threshold:Float){
        guard start>=0,start+scores.count<=seen.count else{return}
        for (j,score) in scores.enumerated(){
            seen[start+j]+=1
            if score>=threshold{active[start+j]+=1}
        }
    }
}
struct HeatLine:Identifiable {
    let id:Int
    var values:[Float]
    var active=0,seen=0
    var occupancy:Double{Double(active)/Double(max(1,seen))}
    static func rows(_ data:[ActivityHour],band:VoiceBand,now:Date)->[Self]{
        let hour=ActivityHour.stamp(now)
        var rows=[Int:Self]()
        for entry in data where entry.band==band && (hour-23...hour).contains(entry.hour){
            guard entry.seen.count==band.count,entry.active.count==band.count else{continue}
            for i in entry.seen.indices where entry.seen[i]>0{
                let hz=band.hz(i)
                var item=rows[hz] ?? Self(id:hz,values:Array(repeating:-1,count:24))
                item.values[entry.hour-hour+23]=Float(entry.active[i])/Float(entry.seen[i])
                item.seen+=entry.seen[i];item.active+=entry.active[i];rows[hz]=item
            }
        }
        return rows.values.sorted{$0.occupancy==$1.occupancy ? $0.id<$1.id:$0.occupancy>$1.occupancy}
    }
}
