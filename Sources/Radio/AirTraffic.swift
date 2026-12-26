import Foundation

// DF17 field positions are one-based, as in The 1090 MHz Riddle (Sun, ch. 4–7).
struct AirMessage {
    let bytes:[UInt8]
    init?(_ data:[UInt8]) {
        guard data.count==14,data[0]>>3==17,rx_adsb_crc(data)==0 else{return nil}
        bytes=data
    }
    func field(_ first:Int,_ width:Int)->Int{
        var n=0
        for bit in (first-1)..<(first-1+width){n=n*2+Int((bytes[bit/8]>>(7-bit%8))&1)}
        return n
    }
    var address:Int{field(9,24)}
    var type:Int{field(33,5)}
    var callsign:String? {
        guard (1...4).contains(type) else{return nil}
        let chars=(0..<8).map{i->UInt8 in
            let n=field(41+i*6,6)
            if (1...26).contains(n){return UInt8(64+n)}
            return (48...57).contains(n) ? UInt8(n):32
        }
        let name=String(decoding:chars,as:UTF8.self).trimmingCharacters(in:.whitespaces)
        return name.isEmpty ? nil:name
    }
    var velocity:(knots:Double,course:Double?)? {
        let sub=field(38,3)
        guard type==19,sub==1 || sub==2 else{return nil}
        let east=field(47,10),north=field(58,10)
        guard east>0,north>0 else{return nil}
        let x=Double(east-1)*(field(46,1)==1 ? -1:1)
        let y=Double(north-1)*(field(57,1)==1 ? -1:1)
        let speed=hypot(x,y)*(sub==1 ? 1:4)
        let angle=(atan2(x,y)*180/Double.pi+360).truncatingRemainder(dividingBy:360)
        return (speed,speed>0 ? angle:nil)
    }
    var airborne:Bool{(9...18).contains(type) || (20...22).contains(type)}
    var altitudeFeet:Int? {
        guard airborne else{return nil}
        let a=field(41,12)
        if type>=20{return Int((Double(a)/0.3048).rounded())}
        guard a != 0 else{return nil}
        if a&16 != 0{return ((a>>5)*16+(a&15))*25-1000}
        // Non-Q barometric altitude uses Gillham's interleaved Gray code.
        func gray(_ bits:[Int])->Int {
            var n=0,bit=0
            for k in bits{bit ^= (a>>k)&1;n=n*2+bit}
            return n
        }
        let coarse=gray([2,0,10,8,6,5,3,1])
        var fine=gray([11,9,7])
        guard fine != 0 && fine != 5 && fine != 6 else{return nil}
        if fine==7{fine=5}
        if coarse%2==1{fine=6-fine}
        return 500*coarse+100*fine-1300
    }
}

struct CPRPoint {
    let time:Date,lat:Double,lon:Double
    let gnss:Bool
    init(_ m:AirMessage,_ time:Date){
        self.time=time;lat=Double(m.field(55,17))/131072;lon=Double(m.field(72,17))/131072;gnss=m.type>=20
    }
    static func zones(_ lat:Double)->Int{
        if abs(lat)>=87{return abs(lat)==87 ? 2:1}
        let c=cos(lat*Double.pi/180)
        let theta=acos(max(-1,min(1,1-(1-cos(Double.pi/30))/(c*c))))
        return min(59,Int(floor(2*Double.pi/theta)))
    }
    static func global(even:Self,odd:Self)->Site? {
        guard abs(even.time.timeIntervalSince(odd.time))<=10,even.gnss==odd.gnss else{return nil}
        func mod(_ x:Int,_ n:Int)->Double{Double((x%n+n)%n)}
        let j=Int(floor(59*even.lat-60*odd.lat+0.5))
        func latitude(_ f:Self,_ n:Int)->Double{
            let v=360/Double(n)*(mod(j,n)+f.lat)
            return v>=270 ? v-360:v
        }
        let a=latitude(even,60),b=latitude(odd,59)
        guard abs(a)<=90,abs(b)<=90,zones(a)==zones(b) else{return nil}
        let nl=zones(a),recentOdd=odd.time>even.time
        let m=Int(floor(even.lon*Double(nl-1)-odd.lon*Double(nl)+0.5))
        let ni=max(1,nl-(recentOdd ? 1:0))
        let lon=360/Double(ni)*(mod(m,ni)+(recentOdd ? odd.lon:even.lon))
        return Site(recentOdd ? b:a,lon>=180 ? lon-360:lon)
    }
}

struct Aircraft:Identifiable {
    let id:Int
    var last:Date
    var name=""
    var messages=0
    var position:Site?
    var positionTime:Date?
    var altitude:Int?
    var knots:Double?
    var course:Double?
    var velocityTime:Date?
    var altitudeTime:Date?
    var trail=[Site]()
    var even:CPRPoint?,odd:CPRPoint?
    var hex:String{String(format:"%06X",id)}
    var label:String{name.isEmpty ? hex:name}
    mutating func update(_ m:AirMessage,at now:Date){
        last=now;messages+=1
        if let value=m.callsign{name=value}
        if let v=m.velocity{knots=v.knots;course=v.course;velocityTime=now}
        guard m.airborne else{return}
        if let feet=m.altitudeFeet{altitude=feet;altitudeTime=now}
        let point=CPRPoint(m,now)
        if m.field(54,1)==1{odd=point}else{even=point}
        guard let even,let odd,let new=CPRPoint.global(even:even,odd:odd) else{return}
        if let old=position,let time=positionTime,old.route(to:new).km>3+max(0,now.timeIntervalSince(time))*0.55{return}
        position=new;positionTime=now
        if trail.last != new{trail.append(new);if trail.count>80{trail.removeFirst()}}
    }
    mutating func expire(_ now:Date) {
        if now.timeIntervalSince(positionTime ?? .distantPast)>30{position=nil;trail=[]}
        if now.timeIntervalSince(velocityTime ?? .distantPast)>30{knots=nil;course=nil}
        if now.timeIntervalSince(altitudeTime ?? .distantPast)>30{altitude=nil}
    }
}
struct AirTraffic {
    private(set) var aircraft=[Int:Aircraft]()
    private(set) var frames=0
    mutating func add(_ message:AirMessage,at time:Date){
        let id=message.address
        guard id>0,id<0xffffff else{return}
        frames+=1
        aircraft[id,default:Aircraft(id:id,last:time)].update(message,at:time)
    }
    mutating func snapshot(at now:Date)->[Aircraft]{
        aircraft=aircraft.filter{now.timeIntervalSince($0.value.last)<60}
        for id in Array(aircraft.keys){aircraft[id]?.expire(now)}
        return aircraft.values.sorted{$0.last==$1.last ? $0.id<$1.id:$0.last>$1.last}
    }
}

// Keep one frame minus a sample between USB blocks so a split preamble or
// payload is decoded once. Only valid decoded fields leave the USB queue.
struct AirDecoder {
    private var tail=[UInt8]()
    mutating func ingest(_ block:[UInt8],at time:Date,into traffic:inout AirTraffic)throws {
        guard block.count%2==0 else{throw RadioError("飞机雷达采样不完整。")}
        var data=tail
        data.append(contentsOf:block)
        tail=Array(data.suffix(478))
        let capacity=max(1,data.count/480)
        var out=[UInt8](repeating:0,count:capacity*14)
        let n=rx_adsb_frames(data,Int32(data.count),&out,Int32(capacity))
        guard n>=0 else{throw RadioError("无法处理飞机雷达采样。")}
        for i in 0..<Int(n){
            if let msg=AirMessage(Array(out[i*14..<(i+1)*14])){traffic.add(msg,at:time)}
        }
    }
}

extension Dongle {
    func readBlock(_ data:inout [UInt8])throws{
        let count=Int32(data.count)
        var n:Int32=0
        let rc=rtlsdr_read_sync(ptr,&data,count,&n)
        guard rc==0,n==count else{throw RadioError("USB 采样中断（\(rc)），请检查接收器。")}
    }
    func receiveAircraft(cancelled:()->Bool,update:([Aircraft],Int)->Void)throws{
        guard rtlsdr_set_sample_rate(ptr,2_000_000)==0 else{throw RadioError("无法设置 ADS-B 采样率。")}
        try tune(center:1_090_000_000,low:false)
        var iq=[UInt8](repeating:0,count:65536)
        var decoder=AirDecoder(),traffic=AirTraffic(),last=Date.distantPast
        try readBlock(&iq)
        while !cancelled(){
            try readBlock(&iq)
            let now=Date()
            try decoder.ingest(iq,at:now,into:&traffic)
            if now.timeIntervalSince(last)>=0.5{
                let list=traffic.snapshot(at:now)
                update(list,traffic.frames);last=now
            }
        }
    }
}
