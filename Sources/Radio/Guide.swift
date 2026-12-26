import Foundation

enum ScanKind:String,Codable,CaseIterable {case quick="快速",precise="精细",deep="深度"}
struct CityStation {
    let city:String,hz:Int,name:String,icon:String,source:String
    init(_ city:String,_ tenth:Int,_ name:String,_ icon:String,_ source:String){
        self.city=city;hz=tenth*100000;self.name=name;self.icon=icon;self.source=source
    }
    static let bj="https://zjfw.beijing.gov.cn/page/lmhy/deal/deal_detail?id=20222&xmbh=ZJ2026BJ1021847"
    static let sh="https://www.smg.cn/live/"
    static let gz="https://www.gz.gov.cn/attachment/7/7665/7665783/9865640.pdf"
    static let stations=[
        CityStation("北京",876,"北京文艺广播","theatermasks.fill",bj),
        CityStation("北京",945,"北京新闻广播","newspaper.fill",bj),
        CityStation("北京",974,"北京音乐广播","music.note","https://www.cnr.cn/advertising/sjgbdt/200812/t20081229_505190314.html"),
        CityStation("北京",1025,"北京城市广播 · 副中心之声","building.2.fill",bj),
        CityStation("北京",1039,"北京交通广播","car.fill",bj),
        CityStation("上海",934,"上海人民广播电台","newspaper.fill","https://www.shanghai.gov.cn/nw4411/20260202/d2286cc069f64b26bfae4a73384d104d.html"),
        CityStation("上海",1017,"动感 101","music.note",sh),
        CityStation("上海",1037,"经典金曲广播","music.note",sh),
        CityStation("上海",1057,"上海交通广播","car.fill",sh),
        CityStation("广州",962,"广州新闻资讯广播","newspaper.fill",gz),
        CityStation("广州",1027,"广州金曲音乐广播","music.note",gz),
        CityStation("广州",1061,"广州经济交通广播","car.fill",gz)
    ]
    static let cities=Array(Set(stations.map(\.city))).sorted()
}
struct Site:Codable,Equatable {
    var lat:Double,lon:Double
    var valid:Bool{(-90...90).contains(lat) && (-180...180).contains(lon)}
    init(_ lat:Double,_ lon:Double){self.lat=lat;self.lon=lon}
    init?(_ a:String,_ b:String){
        guard let x=Double(a),let y=Double(b) else{return nil}
        self.init(x,y)
        guard valid else{return nil}
    }
    func route(to other:Site)->(km:Double,bearing:Double){
        let k=Double.pi/180, a=lat*k,b=other.lat*k,d=(other.lon-lon)*k
        let h=pow(sin((b-a)/2),2)+cos(a)*cos(b)*pow(sin(d/2),2)
        let theta=atan2(sin(d)*cos(b),cos(a)*sin(b)-sin(a)*cos(b)*cos(d))
        return (12742*asin(sqrt(min(1,max(0,h)))),(theta/k+360).truncatingRemainder(dividingBy:360))
    }
}
struct Programme:Identifiable,Codable {
    var title:String,khz:Int,start:Int,end:Int
    var id:String{"\(title)|\(khz)|\(start)|\(end)"}
    var source:String?
    var site:Site?
    static let kbs="https://world.kbs.co.kr/service/common/images/about/frequency_261025.pdf"
    static let nist="https://www.nist.gov/pml/time-and-frequency-division/time-distribution/radio-station-wwv"
    var inSeason:Bool{
        guard source==Self.kbs else{return true}
        let now=Date().timeIntervalSince1970
        return now>=1792886400 && now<1806192000
    }
    // The schedule is stored as UTC minutes. All-day services end at 1440.
    func onAir(_ minute:Int)->Bool{
        end>start ? (start..<end).contains(minute) : minute>=start || minute<end
    }
    static func clock(_ minute:Int)->String{
        let x=(minute%1440+1440)%1440
        return String(format:"%02d:%02d",x/60,x%60)
    }
    func slot(offset:Int)->String{
        if start==0 && end==1440{return "全天"}
        let a=Self.clock(start+offset),b=Self.clock(end+offset)
        return a+"–"+b+(b<a ? " 次日":"")
    }
    static let table:[Programme]={
        let data:[(String,Int,Int,Int)]=[
            ("中文",6095,660,780),("中文",7215,1380,1440),("中文",9770,690,750),
            ("英语",9580,60,120),("英语",9580,300,360),("英语",9770,480,630),
            ("英语",11795,600,660),("英语",9570,780,840),("英语",9630,840,960),
            ("英语",9640,960,1020),("英语",9515,900,1020),("英语",11810,1320,1380),
            ("日语",11810,60,180),("日语",6155,480,600),("韩语",9570,480,600),
            ("韩语",9870,420,480),("韩语",11795,720,780),("韩语",7275,960,1020),
            ("俄语",9645,780,840),("越南语",9770,630,660),("越南语",9640,930,960)]
        var rows=data.map{Programme(title:"KBS 世界广播 · "+$0.0,khz:$0.1,start:$0.2,end:$0.3,source:kbs)}
        for (f,lat,lon) in [(5000,42.1,24.9),(10000,47.8,25.1),(15000,45.0,24.5),(20000,53.1,28.5)] {
            let location=Site(40+40.0/60+lat/3600,-105-2.0/60-lon/3600)
            rows.append(Programme(title:"WWV · 标准时间与频率",khz:f,start:0,end:1440,source:nist,site:location))
        }
        return rows
    }()
}
struct Listening:Codable,Identifiable{
    var id=UUID().uuidString
    var key:String,band:Band,tune:Tuning,title:String
    var started=Date(),seconds:Double=0
    var peak:Float = -160
}
struct Reading:Identifiable,Codable{
    var id=UUID().uuidString
    var time=Date()
    var db:Float,noise:Float
}
extension Station {
    func match(_ city:String)->CityStation?{
        guard !city.isEmpty,bandID==Band.fm.id,modulation=="WFM" else{return nil}
        return CityStation.stations.first{$0.hz==hz && $0.city==city}
    }
    func title(_ city:String)->String{
        if !name.isEmpty{return name}
        if let rds,!rds.isEmpty{return rds}
        return match(city)?.name ?? ""
    }
    func origin(_ city:String)->String{
        if !name.isEmpty{return "手动"}
        if let rds,!rds.isEmpty{return "RDS"}
        return match(city)==nil ? "":city+"·推测"
    }
}
