import SwiftUI
import MapKit
import Charts

private func duration(_ seconds:Double)->String{
    let t=max(0,Int(seconds))
    if t<60{return "\(t) 秒"}
    if t<3600{return "\(t/60) 分 \(t%60) 秒"}
    return "\(t/3600) 小时 \(t/60%60) 分"
}
struct Explorer:View {
    @ObservedObject var radio:Radio
    @State var page="智能守听"
    var body:some View{
        VStack(spacing:0){
            HStack{
                Image(systemName:"safari.fill");Text("无线电探索").font(.headline)
                Spacer()
                Text(radio.live == nil ? radio.frequency+" · "+radio.tune.mode.rawValue:radio.notice).font(.system(.body,design:.monospaced).bold()).lineLimit(1)
                if let live=radio.live {
                    Button("停止"+live.rawValue){radio.finishLive()}.buttonStyle(Key(kind:.stop,compact:true))
                }else{
                    Button{if radio.listening{radio.stop()}else{radio.play()}}label:{Image(systemName:radio.listening ? "stop.fill":"play.fill")}.buttonStyle(Key(kind:.primary,compact:true)).disabled(radio.busy)
                }
            }.foregroundStyle(.white).padding(12).background(ChromeBar())
            VStack(spacing:12){
                Segments(labels:["智能守听","飞机雷达","活动热图","收听日志","天线助手","信号历史","探索地图","短波节目表"],selection:page,height:32){page=$0}
                if let warning=radio.journalWarning{Text(warning).foregroundStyle(.red)}
                if let error=radio.error{Text(error).foregroundStyle(.red)}
                Group{
                    switch page{
                    case "智能守听":PatrolPanel(radio:radio,field:radio.field)
                    case "飞机雷达":RadarPanel(radio:radio,field:radio.field)
                    case "活动热图":HeatPanel(radio:radio,field:radio.field)
                    case "天线助手":Antenna(radio:radio,monitor:radio.monitor)
                    case "信号历史":HistoryView(radio:radio)
                    case "探索地图":ExplorerMap(radio:radio).id(radio.currentKey)
                    case "短波节目表":ScheduleView(radio:radio)
                    default:Journal(radio:radio)
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }.padding(15).background(Stripes())
        }.frame(minWidth:700,minHeight:535).preferredColorScheme(.light).foregroundStyle(ink)
    }
}
private struct Stat:View{
    let title:String
    let value:String
    init(_ title:String,_ value:String){self.title=title;self.value=value}
    var body:some View{
        VStack(spacing:5){
            Text(title).font(.caption.bold()).foregroundStyle(slate)
            Text(value).font(.system(size:19,weight:.semibold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
        }.frame(maxWidth:.infinity).padding(.vertical,11)
        .background(vertical([0xffffff,0xe2e8ef]),in:RoundedRectangle(cornerRadius:8))
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color(0x9da9ba))).shadow(color:.white,radius:0,y:1)
    }
}
private struct Journal:View {
    @ObservedObject var radio:Radio
    @State private var records=[Listening]()
    @State private var period=7
    @State private var confirm=false
    @State private var message=""
    private func refresh(){
        do{records=try radio.library.journal();message=""}catch{message=error.localizedDescription}
    }
    var body:some View{
        let entries=records.filter{period==0 || $0.started >= Date().addingTimeInterval(-Double(period)*86400)}
        let total=entries.reduce(0){$0+$1.seconds}
        let groups=Dictionary(grouping:entries,by:{$0.key})
        let top=groups.values.max{a,b in a.reduce(0){$0+$1.seconds}<b.reduce(0){$0+$1.seconds}}?.first
        VStack(spacing:12){
            HStack{
                Picker("范围",selection:$period){
                    Text("7 天").tag(7);Text("30 天").tag(30);Text("365 天").tag(365);Text("全部").tag(0)
                }.pickerStyle(.segmented).frame(width:300)
                Spacer()
                Button("清除记录…"){confirm=true}.disabled(records.isEmpty)
            }
            HStack{
                Stat("累计收听",duration(total));Stat("收听频点","\(groups.count) 个")
                Stat("最常收听",top.map{$0.title.isEmpty ? $0.band.format($0.tune.hz)+" "+$0.band.unit:$0.title} ?? "—")
            }
            if !message.isEmpty{Text(message).foregroundStyle(.red)}
            if entries.isEmpty{
                ContentUnavailableView("暂无收听记录",systemImage:"clock.arrow.circlepath",description:Text(radio.prefs.keepJournal==false ? "日志已在设置中关闭":"开始播放后，收听时长和最佳电平会保存在本机。"))
            }else{
                if total>0{
                    HStack{
                        ForEach(Band.allCases,id:\.self){b in
                            let part=entries.filter{$0.band==b}.reduce(0){$0+$1.seconds}
                            if part>0{Text(b.id+" "+String(format:"%.0f%%",100*part/total))}
                        }
                    }.font(.caption.bold()).foregroundStyle(slate)
                }
                ScrollView{
                    LazyVStack(spacing:0){
                        ForEach(entries){log in
                            HStack{
                                VStack(alignment:.leading,spacing:4){
                                    Text((log.title.isEmpty ? log.band.id:log.title)+" · "+log.band.format(log.tune.hz)+" "+log.band.unit).bold().lineLimit(1)
                                    Text(log.started.formatted(date:.abbreviated,time:.standard)).foregroundStyle(slate).font(.caption)
                                }
                                Spacer()
                                Text(duration(log.seconds)).monospacedDigit()
                                Text(String(format:"峰值 %.1f dBFS",log.peak)).font(.caption).frame(width:110,alignment:.trailing)
                                Button{radio.tuneTo(log.band,log.tune)}label:{Image(systemName:"play.fill")}.buttonStyle(Key(kind:.silver,compact:true)).disabled(radio.busy).help("返回该频率")
                            }.padding(10)
                            Divider()
                        }
                    }
                }.background(.white,in:RoundedRectangle(cornerRadius:9))
            }
            Text("日志和信号历史仅保存在本机，不录制音频。可在设置中关闭。").font(.caption).foregroundStyle(slate)
        }.onAppear{refresh()}.onChange(of:radio.session?.seconds){_,_ in refresh()}
        .alert("清除所有收听日志和信号历史？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("清除",role:.destructive){do{try radio.clearLog();refresh()}catch{message=error.localizedDescription}}
        }message:{Text("台库和收藏将保留。继续收听会产生新记录。")}
    }
}
private struct Antenna:View{
    @ObservedObject var radio:Radio
    @ObservedObject var monitor:Monitor
    var body:some View{
        let db=monitor.db,base=monitor.reference ?? db
        let ready=radio.playing && monitor.reference != nil
        VStack(spacing:15){
            HStack(spacing:22){
                SignalNeedle(db:db).frame(width:230,height:128)
                VStack(alignment:.leading,spacing:10){
                    Text(radio.title.isEmpty ? radio.frequency:radio.title).font(.title2.bold())
                    Text(ready ? String(format:"%.1f dBFS",db):"等待接收").font(.system(size:34,weight:.semibold,design:.rounded)).monospacedDigit()
                    Button("以当前摆位为基准"){monitor.resetReference()}.buttonStyle(Key(kind:.silver)).disabled(!ready)
                }.frame(maxWidth:.infinity)
            }.padding(20).background(BrushedMetal()).clipShape(RoundedRectangle(cornerRadius:12))
            HStack{
                Stat("本次最佳",ready ? String(format:"%.1f dBFS",monitor.best):"—")
                Stat("相对基准",ready ? String(format:"%+.1f dB",db-base):"—")
                Stat("带外平均 · 每频点",ready ? String(format:"%.1f dBFS",monitor.status.noise):"—")
            }
            Text("选定一个电台并保持频率与增益不变。设好基准后缓慢移动天线，比较信号变化和带外噪声。自动增益可能影响结果。")
                .font(.callout).foregroundStyle(slate).fixedSize(horizontal:false,vertical:true)
            if !monitor.ps.isEmpty{Text("RDS · "+monitor.ps+"   "+monitor.text).lineLimit(2)}
        }
    }
}
private struct HistoryView:View{
    @ObservedObject var radio:Radio
    @State private var samples=[Reading]()
    @State private var hours=24
    @State private var message=""
    @State private var now=Date()
    private func load(){
        now=Date()
        do{samples=try radio.library.signal(radio.currentKey);message=""}catch{message=error.localizedDescription}
    }
    var body:some View{
        let from=now.addingTimeInterval(-Double(hours)*3600)
        let visible=samples.filter{$0.time>=from}
        VStack(spacing:13){
            HStack{
                Text(radio.frequency+" · "+radio.tune.mode.rawValue).bold()
                Spacer()
                Picker("显示",selection:$hours){
                    Text("1 小时").tag(1);Text("6 小时").tag(6);Text("24 小时").tag(24)
                }.pickerStyle(.segmented).frame(width:260)
            }
            if !message.isEmpty{Text(message).foregroundStyle(.red)}
            if visible.isEmpty{
                ContentUnavailableView("暂无信号样本",systemImage:"chart.xyaxis.line",description:Text(radio.prefs.keepJournal==false ? "记录功能已关闭":"收听时每 15 秒采样一次。切回有记录的频率可查看历史。"))
            }else{
                HStack{
                    Stat("最高电平",String(format:"%.1f dBFS",visible.map(\.db).max() ?? -120))
                    Stat("最低电平",String(format:"%.1f dBFS",visible.map(\.db).min() ?? -120))
                    Stat("采样点","\(visible.count)")
                }
                Chart(visible){item in
                    PointMark(x:.value("时间",item.time),y:.value("信号",item.db)).foregroundStyle(Color(0x265f9c)).symbolSize(9)
                    PointMark(x:.value("时间",item.time),y:.value("带外",item.noise)).foregroundStyle(Color(0xb6782e)).symbolSize(7)
                }.chartXScale(domain:from...now).chartYScale(domain:Float(-140)...Float(0))
                .chartXAxis{AxisMarks(values:.automatic(desiredCount:6)){_ in AxisGridLine();AxisValueLabel(format:.dateTime.hour().minute())}}
                .padding(15).background(.white,in:RoundedRectangle(cornerRadius:10))
            }
            Text("蓝色为通道电平，棕色为带外每频点平均电平（dBFS）。未收听期间不补点。").font(.caption).foregroundStyle(slate)
        }.onAppear{load()}.onChange(of:radio.currentKey){_,_ in load()}
        .onChange(of:radio.session?.seconds){_,_ in load()}
        .onReceive(Timer.publish(every:60,on:.main,in:.common).autoconnect()){_ in load()}
    }
}

private extension Site{
    var coordinate:CLLocationCoordinate2D{CLLocationCoordinate2D(latitude:lat,longitude:lon)}
}
private struct ExplorerMap:View{
    @ObservedObject var radio:Radio
    @State private var lat=""
    @State private var lon=""
    @State private var warning=""
    @State private var editing:Station?
    @State private var position:MapCameraPosition = .automatic
    @State private var online=false
    private var candidate:Programme?{
        guard radio.band == .sw,radio.tune.mode == .am else{return nil}
        return Programme.table.first{$0.khz*1000==radio.tune.hz && $0.site != nil}
    }
    var body:some View{
        let home=radio.prefs.receiverSite,site=radio.selected?.transmitter ?? candidate?.site
        let known=radio.selected?.transmitter != nil
        let name=known ? "已标记的发射地":"WWV 参考台址"
        VStack(spacing:10){
            HStack{
                Text("接收位置").bold()
                TextField("纬度",text:$lat).frame(width:91)
                TextField("经度",text:$lon).frame(width:91)
                Button("标记"){
                    guard let s=Site(lat,lon) else{warning="请填写有效的十进制经纬度";return}
                    radio.setSite(s);warning="";position = .automatic
                }
                Button("清除"){radio.setSite(nil);lat="";lon="";warning="";position = .automatic}
                Spacer()
                Button("标记发射地…"){editing=radio.target}
            }.textFieldStyle(.roundedBorder)
            if !warning.isEmpty{Text(warning).foregroundStyle(.red)}
            HStack{
                Picker("底图",selection:$online){
                    Text("离线世界地图").tag(false);Text("Apple 地图").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width:222)
                Spacer()
                Text(online ? "在线底图，可缩放查看":"点击地图填入粗略坐标，再点“标记”保存").font(.caption)
            }
            if online{
                Map(position:$position){
                if let home{Marker("接收位置",systemImage:"antenna.radiowaves.left.and.right",coordinate:home.coordinate).tint(.blue)}
                if let site{Marker(name,systemImage:"radio",coordinate:site.coordinate).tint(.orange)}
                if let home,let site{
                    MapPolyline(MKGeodesicPolyline(coordinates:[home.coordinate,site.coordinate],count:2)).stroke(Color.blue,lineWidth:2)
                }
                }.mapControls{MapZoomStepper();MapCompass()}.clipShape(RoundedRectangle(cornerRadius:10))
            }else{
                WorldChart(home:home,site:site,label:name){s in
                    lat=String(format:"%.3f",s.lat);lon=String(format:"%.3f",s.lon)
                }.clipShape(RoundedRectangle(cornerRadius:10))
            }
            HStack{
                if let home,let site{
                    let vector=home.route(to:site)
                    Text(String(format:"约 %.1f 公里 · 初始方位 %.0f°",vector.km,vector.bearing)).bold()
                    Spacer()
                }
                if known{Text("发射位置取自你的标记")}
                else if let url=candidate?.source.flatMap(URL.init(string:)){Link("WWV 参考台址 · 同频信号可能来自其他台",destination:url)}
                else{Text("请填入接收位置并标记已确认的发射台，或从短波表选择 WWV 参考频点。")}
            }.font(.callout)
            Text("默认离线，不读取系统定位。切换到 Apple 地图时加载在线底图。方位以正北为 0°，顺时针计算。").font(.caption).foregroundStyle(slate)
        }.onAppear{if let s=home{lat=String(s.lat);lon=String(s.lon)}}
        .sheet(item:$editing,onDismiss:{position = .automatic}){s in StationEditor(radio:radio,station:s)}
    }
}
private struct ScheduleView:View {
    @ObservedObject var radio:Radio
    @State private var utc=false
    @State private var liveOnly=false
    @State private var search=""
    @State private var adding=false
    @State private var removing:Programme?
    @State private var now=Date()
    private var minute:Int{Int(now.timeIntervalSince1970/60)%1440}
    private func live(_ p:Programme)->Bool{p.inSeason && p.onAir(minute)}
    private var rows:[Programme]{
        let all=Programme.table+(radio.prefs.schedule ?? [])
        return all.filter{(!liveOnly || live($0)) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || String($0.khz).contains(search))}
            .sorted{a,b in
                if live(a) != live(b){return live(a)}
                let ta=(a.start-minute+1440)%1440,tb=(b.start-minute+1440)%1440
                return ta==tb ? a.khz<b.khz:ta<tb
            }
    }
    var body:some View{
        let offset=utc ? 0:TimeZone.current.secondsFromGMT(for:now)/60
        VStack(spacing:10){
            HStack{
                Text(Programme.clock(minute+offset)).monospacedDigit().bold()
                Picker("时区",selection:$utc){Text("本地").tag(false);Text("UTC").tag(true)}.labelsHidden().pickerStyle(.segmented).frame(width:108)
                TextField("语言、台名或 kHz",text:$search).textFieldStyle(.roundedBorder)
                Toggle("仅看当前时段",isOn:$liveOnly)
                Button("添加…"){adding=true}
            }
            ScrollView{
                LazyVStack(spacing:0){
                    if rows.isEmpty{Text("当前条件下没有节目").padding()}
                    ForEach(rows){item in
                        HStack(spacing:10){
                            Circle().fill(live(item) ? Color(0x368958):Color(0xb2bbc4)).frame(width:8,height:8)
                            VStack(alignment:.leading,spacing:3){
                                Text(item.title).bold().lineLimit(1)
                                Text(!item.inSeason ? "季表已过期":live(item) ? "在表定时段内":"每日").foregroundStyle(slate).font(.caption)
                            }
                            Spacer()
                            Text(item.slot(offset:offset)).monospacedDigit()
                            Text("\(String(item.khz)) kHz").frame(width:84,alignment:.trailing).bold()
                            if let source=item.source,let url=URL(string:source){
                                Link(destination:url){Image(systemName:"info.circle")}.help("查看原始频率表")
                            }else{Button{removing=item}label:{Image(systemName:"trash")}.buttonStyle(.plain)}
                            Button("调谐"){radio.tuneTo(.sw,Tuning(item.khz*1000,.am,5000))}.buttonStyle(Key(kind:.silver,compact:true)).disabled(radio.busy)
                        }.padding(10);Divider()
                    }
                }
            }.background(.white,in:RoundedRectangle(cornerRadius:9))
            Text("KBS 2026 冬季频率表选录及 NIST 授时台。绿色仅表示在表定时段内，未确认接收。请先核对低频路径和天线。").font(.caption).foregroundStyle(slate)
        }.onReceive(Timer.publish(every:10,on:.main,in:.common).autoconnect()){now=$0}
        .sheet(isPresented:$adding){AddProgramme(radio:radio)}
        .alert("删除自定义节目？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){item in
            Button("取消",role:.cancel){}
            Button("删除",role:.destructive){radio.prefs.schedule?.removeAll{$0.id==item.id}}
        }
    }
}
private struct AddProgramme:View{
    @ObservedObject var radio:Radio
    @Environment(\.dismiss) private var dismiss
    @State private var name=""
    @State private var khz=""
    @State private var start="00:00"
    @State private var end="24:00"
    @State private var warning=""
    private func time(_ s:String)->Int?{
        let parts=s.split(separator:":",omittingEmptySubsequences:false)
        guard parts.count==2,let h=Int(parts[0]),let m=Int(parts[1]),(0...23).contains(h),(0...59).contains(m) else{return nil}
        return h*60+m
    }
    private func add(){
        let title=String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(60))
        guard !title.isEmpty,let hz=Int(khz),(3000...30000).contains(hz),let a=time(start),let b=end=="24:00" ? 1440:time(end),a != b else{
            warning="请填写名称、3000 至 30000 kHz 和有效的 UTC 时段。";return
        }
        let p=Programme(title:title,khz:hz,start:a,end:b)
        let old=radio.prefs.schedule ?? []
        guard !(Programme.table+old).contains(where:{$0.id==p.id}) else{warning="已存在同一条目";return}
        radio.prefs.schedule=old+[p];dismiss()
    }
    var body:some View{
        VStack(spacing:13){
            Text("添加每日短波节目").font(.headline)
            Form{
                TextField("名称",text:$name)
                TextField("频率 kHz",text:$khz)
                TextField("开始 UTC",text:$start)
                TextField("结束 UTC",text:$end)
                Text("使用 24 小时制，可跨午夜。").font(.caption)
            }
            if !warning.isEmpty{Text(warning).foregroundStyle(.red)}
            HStack{Button("取消"){dismiss()};Spacer();Button("添加"){add()}.keyboardShortcut(.defaultAction)}
        }.padding(20).frame(width:380)
    }
}

// Plate carrée overview. Source: Natural Earth, 1:110m Land, public domain.
// The receiver position is entered locally, never read from Core Location.
struct WorldChart:View {
    let home:Site?
    let site:Site?
    let label:String
    let choose:(Site)->Void
    static let outlines:[[[Double]]]={
        guard let path=Bundle.main.url(forResource:"Land",withExtension:"json"),
              let data=try? Data(contentsOf:path) else{return []}
        return (try? JSONDecoder().decode([[[Double]]].self,from:data)) ?? []
    }()
    var body:some View{
        GeometryReader{g in
            Canvas{ctx,size in
                let w=size.width,h=size.height
                func point(_ lon:Double,_ lat:Double)->CGPoint{CGPoint(x:(lon+180)/360*w,y:(90-lat)/180*h)}
                var land=Path()
                for ring in Self.outlines{
                    for (i,v) in ring.enumerated(){
                        if i==0{land.move(to:point(v[0],v[1]))}else{land.addLine(to:point(v[0],v[1]))}
                    }
                    land.closeSubpath()
                }
                ctx.fill(land,with:.color(Color(0xc6d5b3)),style:FillStyle(eoFill:true))
                ctx.stroke(land,with:.color(Color(0x829b8d)),lineWidth:0.65)
                for n in 1..<12{
                    let x=CGFloat(n)*w/12
                    ctx.fill(Path(CGRect(x:x,y:0,width:0.6,height:h)),with:.color(.white.opacity(0.28)))
                }
                for n in 1..<6{
                    let y=CGFloat(n)*h/6
                    ctx.fill(Path(CGRect(x:0,y:y,width:w,height:0.6)),with:.color(.white.opacity(0.28)))
                }
                if let home,let site{
                    let travel=home.route(to:site),r=Double.pi/180
                    let a=home.lat*r,theta=travel.bearing*r
                    var path=Path(),last=point(home.lon,home.lat)
                    path.move(to:last)
                    for i in 1...100{
                        let d=Double(i)/100*travel.km/6371
                        let b=asin(min(1,max(-1,sin(a)*cos(d)+cos(a)*sin(d)*cos(theta))))
                        let lon=home.lon+atan2(sin(theta)*sin(d)*cos(a),cos(d)-sin(a)*sin(b))/r
                        let p=point((lon+540).truncatingRemainder(dividingBy:360)-180,b/r)
                        if abs(p.x-last.x)>w/2{path.move(to:p)}else{path.addLine(to:p)}
                        last=p
                    }
                    ctx.stroke(path,with:.color(Color(0xffe0a6)),style:StrokeStyle(lineWidth:2,dash:[5,3]))
                }
                func pin(_ coord:Site,_ label:String,_ color:Color,_ above:Bool){
                    let pt=point(coord.lon,coord.lat)
                    let mark=Path(ellipseIn:CGRect(x:pt.x-5,y:pt.y-5,width:10,height:10))
                    ctx.fill(mark,with:.color(color));ctx.stroke(mark,with:.color(.white),lineWidth:2)
                    let x=max(54,min(w-54,pt.x)),y=max(12,min(h-12,pt.y+(above ? -18:18)))
                    ctx.fill(Path(roundedRect:CGRect(x:x-47,y:y-10,width:94,height:20),cornerRadius:6),with:.color(Color(0x173045).opacity(0.88)))
                    ctx.draw(Text(label).font(.system(size:10,weight:.bold)).foregroundColor(.white),at:CGPoint(x:x,y:y))
                }
                if let home{pin(home,"接收位置",Color(0x1569c6),false)}
                if let site{pin(site,label,Color(0xdb632f),true)}
                ctx.draw(Text("NATURAL EARTH  ·  1:110M").font(.system(size:9,weight:.bold,design:.monospaced)).foregroundColor(.white),at:CGPoint(x:10,y:h-9),anchor:.leading)
            }.background(vertical([0x2f526a,0x5f869f,0x2c516a]))
            .contentShape(Rectangle()).onTapGesture{p in
                choose(Site(90-p.y/g.size.height*180,p.x/g.size.width*360-180))
            }
        }
    }
}
