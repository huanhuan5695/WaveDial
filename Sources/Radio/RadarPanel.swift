import SwiftUI
import MapKit

private extension Aircraft {
    var heightText:String{altitude.map{"\($0) ft"} ?? "— ft"}
    var speedText:String{knots.map{"\(Int($0.rounded())) kt"} ?? "— kt"}
    var trackText:String{course.map{String(format:"%03d°",Int($0.rounded())%360)} ?? "—°"}
}
private extension Site {
    var mapPoint:CLLocationCoordinate2D{CLLocationCoordinate2D(latitude:lat,longitude:lon)}
}

// Local equirectangular overview, north up. With no marked receiver the
// origin is an aircraft position, never a guess at the user's location.
private struct Scope:View {
    let planes:[Aircraft]
    let origin:Site?
    let home:Site?
    let radius:Double
    @Binding var selected:Int?
    var body:some View {
        GeometryReader{g in
            let w=g.size.width,h=g.size.height
            let scale=min(w,h)*0.45/radius
            let mid=CGPoint(x:w/2,y:h/2)
            let center=origin ?? Site(0,0)
            let longitudeScale=max(0.05,cos(center.lat*Double.pi/180))
            func point(_ lat:Double,_ lon:Double)->CGPoint{
                let delta=(lon-center.lon+540).truncatingRemainder(dividingBy:360)-180
                return CGPoint(x:mid.x+delta*longitudeScale*scale*111.195,y:mid.y-(lat-center.lat)*scale*111.195)
            }
            return ZStack(alignment:.topLeading){
                Canvas{ctx,size in
                    if origin != nil {
                        var land=Path()
                        for ring in WorldChart.outlines{
                            var previous:CGPoint?
                            for coord in ring {
                                let pt=point(coord[1],coord[0])
                                if let previous,abs(previous.x-pt.x)<180*longitudeScale*scale*111.195{land.addLine(to:pt)}
                                else{land.move(to:pt)}
                                previous=pt
                            }
                        }
                        ctx.fill(land,with:.color(Color(0x23443f)),style:FillStyle(eoFill:true))
                        ctx.stroke(land,with:.color(Color(0x588577)),lineWidth:1)
                    }
                    var grid=Path()
                    for n in 1...4{
                        let r=radius*scale*Double(n)/4
                        grid.addEllipse(in:CGRect(x:mid.x-r,y:mid.y-r,width:2*r,height:2*r))
                    }
                    grid.move(to:CGPoint(x:0,y:mid.y));grid.addLine(to:CGPoint(x:w,y:mid.y))
                    grid.move(to:CGPoint(x:mid.x,y:0));grid.addLine(to:CGPoint(x:mid.x,y:h))
                    ctx.stroke(grid,with:.color(Color(0x70b5a5).opacity(0.45)),lineWidth:0.7)
                    for a in planes where a.position != nil{
                        var path=Path()
                        for (i,s) in a.trail.enumerated(){
                            let p=point(s.lat,s.lon)
                            if i==0{path.move(to:p)}else{path.addLine(to:p)}
                        }
                        ctx.stroke(path,with:.color(Color(0x75dfba)),lineWidth:1.4)
                    }
                    if let home{
                        let p=point(home.lat,home.lon)
                        ctx.fill(Path(ellipseIn:CGRect(x:p.x-4,y:p.y-4,width:8,height:8)),with:.color(.cyan))
                    }
                }
                ForEach(planes){a in
                    if let site=a.position{
                        let pt=point(site.lat,site.lon)
                        Button{selected=a.id}label:{
                            VStack(spacing:2){
                                Image(systemName:a.course==nil ? "circle.fill":"airplane")
                                    .font(.system(size:a.course==nil ? 10:19)).rotationEffect(.degrees((a.course ?? 90)-90))
                                Text(a.label).font(.system(size:10,weight:.semibold,design:.monospaced))
                                    .padding(.horizontal,4).padding(.vertical,2).background(.black.opacity(0.58),in:RoundedRectangle(cornerRadius:4))
                            }.foregroundStyle(a.id==selected ? Color(0xffce6e):Color(0x8bf4c8))
                        }.buttonStyle(.plain).position(x:pt.x,y:pt.y+9)
                    }
                }
                HStack{
                    Text("N ↑")
                    Spacer()
                    Text("半径 \(Int(radius)) km")
                }.font(.system(size:11,weight:.bold,design:.monospaced)).foregroundStyle(Color(0xa0d7cd)).padding(10)
                if !planes.contains(where:{$0.position != nil}){
                    Text(planes.isEmpty ? "等待 ADS-B 信号":"等待配对的位置报文")
                        .font(.callout.bold()).foregroundStyle(Color(0xc0eddf))
                        .padding(9).background(Color(0x0e272f).opacity(0.92),in:RoundedRectangle(cornerRadius:7))
                        .position(mid)
                }
            }.frame(width:w,height:h).background(vertical([0x10252e,0x183734,0x10262e])).clipped()
        }.clipShape(RoundedRectangle(cornerRadius:9))
          .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color(0x344c5c),lineWidth:2))
    }
}

struct RadarPanel:View{
    @ObservedObject var radio:Radio
    @ObservedObject var field:FieldMonitor
    @State private var selected:Int?
    @State private var online=false
    @State private var zoom:Double=0
    @State private var camera:MapCameraPosition = .automatic
    @State private var anchor:Site?
    private var list:[Aircraft]{field.aircraft.sorted{$0.label==$1.label ? $0.id<$1.id:$0.label<$1.label}}
    private var focus:Aircraft?{list.first{$0.id==selected}}
    private var home:Site?{radio.prefs.receiverSite}
    private var origin:Site?{focus?.position ?? home ?? anchor ?? list.compactMap(\.position).first}
    private var span:Double{
        if zoom>0{return zoom}
        guard let origin else{return 150}
        let far=list.compactMap{$0.position}.map{origin.route(to:$0).km}.max() ?? 0
        return max(50,min(1500,ceil(far/25)*25+25))
    }
    private func choose(_ plane:Aircraft){
        selected=plane.id
        if let site=plane.position{
            camera = .region(MKCoordinateRegion(center:site.mapPoint,latitudinalMeters:150000,longitudinalMeters:150000))
        }
    }
    private var map:some View {
        Map(position:$camera){
            if let home{Marker("接收位置",systemImage:"antenna.radiowaves.left.and.right",coordinate:home.mapPoint)}
            ForEach(list){plane in
                if let location=plane.position{
                    if plane.trail.count>1{MapPolyline(coordinates:plane.trail.map(\.mapPoint)).stroke(Color.blue,lineWidth:2)}
                    Annotation(plane.label,coordinate:location.mapPoint){
                        Button{choose(plane)}label:{
                            Image(systemName:plane.course==nil ? "circle.fill":"airplane.circle.fill")
                                .font(.title).foregroundStyle(selected==plane.id ? Color.orange:Color.blue)
                                .rotationEffect(.degrees((plane.course ?? 90)-90))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.mapControls{MapZoomStepper();MapCompass()}.clipShape(RoundedRectangle(cornerRadius:9))
    }
    private var targets:some View{
        VStack(spacing:0){
            HStack{
                Text("附近飞机").bold();Spacer()
                Text("\(list.filter{$0.position != nil}.count) / \(list.count) 已定位").font(.caption)
            }.padding(.horizontal,10).frame(height:32).background(Color(0xdbe5ef))
            if list.isEmpty{
                VStack(spacing:10){
                    Image(systemName:"airplane").font(.largeTitle)
                    Text(radio.live == .radar ? "正在接收报文":"雷达待机").bold()
                    Text("有些飞机只收到部分信息。缺少位置时只列在这里。").multilineTextAlignment(.center).font(.caption)
                }.padding(15).foregroundStyle(slate).frame(maxHeight:.infinity)
            }else{
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach(list){a in
                            Button{choose(a)}label:{
                                VStack(alignment:.leading,spacing:5){
                                    HStack{
                                        Image(systemName:a.position==nil ? "dot.radiowaves.left.and.right":"airplane")
                                        Text(a.label).bold();Spacer();Text(a.trackText)
                                    }
                                    HStack{Text(a.heightText);Spacer();Text(a.speedText)}.font(.caption)
                                    if let pos=a.position{
                                        Text(String(format:"%.4f, %.4f",pos.lat,pos.lon)).font(.caption2)
                                    }else{Text("等待定位").font(.caption2)}
                                }.monospacedDigit().padding(9).frame(maxWidth:.infinity,alignment:.leading)
                                .foregroundStyle(a.id==selected ? Color.white:ink)
                                .background(a.id==selected ? Color(0x3469aa):Color.clear).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                    }
                }
            }
        }.frame(width:209).background(Color.white.opacity(0.9)).clipShape(RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color(0x91a0ad)))
    }
    var body:some View{
        let running=radio.live == .radar
        VStack(spacing:10){
            HStack{
                Button(running ? "停止雷达":"启动雷达"){if running{radio.finishLive()}else{radio.beginLive(.radar)}}
                    .buttonStyle(Key(kind:running ? .stop:.primary)).disabled(radio.busy && !running)
                Text("1090 MHz · \(field.frames) 条有效报文").bold().monospacedDigit()
                Spacer()
                Picker("底图",selection:$online){
                    Text("离线雷达").tag(false);Text("Apple 地图").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:180)
                if !online{
                    Picker("范围",selection:$zoom){
                        Text("自动").tag(0.0)
                        ForEach([25,50,100,200,400],id:\.self){Text("\($0) km").tag(Double($0))}
                    }.labelsHidden().frame(width:91)
                }
                Button("全览"){selected=nil;camera = .automatic;zoom=0;anchor=nil}
            }
            HStack(spacing:10){
                if online{map}else{Scope(planes:list,origin:origin,home:home,radius:span,selected:$selected)}
                targets
            }
            HStack{
                if let a=focus{
                    Text("ICAO "+a.hex+" · \(a.messages) 条").bold()
                    if let p=a.position,let home{Text(String(format:"距接收点 %.1f km",home.route(to:p).km))}
                    Spacer()
                    Text("最后接收");Text(a.last,style:.time)
                }else{
                    Text(online ? "Apple 地图使用在线底图。":home==nil ? "未标记接收点，离线雷达以首个定位目标为中心。":"离线雷达以标记的接收位置为中心。")
                    Spacer();Text("高度 ft · 地速 kt")
                }
            }.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
            Text("接收时暂停原台。位置超过 30 秒隐藏，60 秒无报文移除。航迹仅在内存中保留，仅供观察，不用于导航。")
                .font(.caption).foregroundStyle(slate)
        }.onChange(of:field.frames){_,_ in
            if anchor==nil{anchor=list.compactMap(\.position).first}
            if selected != nil && focus==nil{selected=nil}
        }.onChange(of:radio.live){_,_ in anchor=nil;selected=nil;camera = .automatic}
    }
}
