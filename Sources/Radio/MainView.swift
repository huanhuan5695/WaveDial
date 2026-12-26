import SwiftUI

struct MainView:View{
    @ObservedObject var radio:Radio
    @State private var settings=false
    @State private var expanded=false
    @State private var confirmScan=false
    @State private var editing:Station?
    @State private var removing:Station?
    @State private var detail:Station?
    @Environment(\.openWindow) private var openWindow
    @FocusState private var searching:Bool
    private var center:some View{
        GeometryReader{g in
            if g.size.width>=705{
                HStack(spacing:0){
                    tuner.frame(width:g.size.width*0.535)
                    Color(0x89919c).frame(width:1)
                    library
                }
            }else{
                ScrollView{
                    VStack(spacing:0){
                        tuner.frame(height:392)
                        library.frame(height:max(325,g.size.height-392))
                    }
                }
            }
        }
    }
    var body:some View{
        VStack(spacing:0){
            header
            center
            if radio.showSpectrum {SpectrumView(radio:radio,monitor:radio.monitor).frame(height:158)}
            if expanded { playback }
            transport
        }
        .frame(minWidth:450,minHeight:512+(radio.showSpectrum ? 158:0)+(expanded ? 48:0))
        .foregroundStyle(ink).preferredColorScheme(.light)
        .sheet(item:$editing){StationEditor(radio:radio,station:$0)}
        .sheet(isPresented:$settings){SettingsView(radio:radio,config:radio.prefs)}
        .alert("搜台期间会暂停收听",isPresented:$confirmScan){
            Button("取消",role:.cancel){}
            Button("开始搜台"){radio.scan()}
        }message:{Text("完成或取消后将返回原来的频率。")}
        .alert("收音机",isPresented:Binding(get:{radio.error != nil},set:{if !$0{radio.error=nil}})){
            Button("好"){radio.error=nil}
        }message:{Text(radio.error ?? "")}
        .alert("从台库移除电台？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),presenting:removing){s in
            Button("取消",role:.cancel){}
            Button("移除",role:.destructive){radio.remove(s)}
        }message:{s in Text(s.name.isEmpty ? radio.band.format(s.hz)+" "+radio.band.unit:s.name)}
        .alert("接收详情",isPresented:Binding(get:{detail != nil},set:{if !$0{detail=nil}}),presenting:detail){s in
            Button("好",role:.cancel){}
        }message:{s in
            Text("\(radio.band.format(s.hz)) \(radio.band.unit) · \(s.modulation)\n"+(s.report?.summary ?? "没有精细检测数据，请切换到精细搜台。"))
        }
    }
    private var header:some View{
        ZStack{
            ChromeBar()
            Text("收音机").font(.system(size:21,weight:.bold)).foregroundStyle(.white).shadow(color:.black.opacity(0.45),radius:0.5,y:-1)
            HStack{
                Button{settings=true}label:{Label("设置",systemImage:"gearshape.fill")}.buttonStyle(Key()).disabled(radio.busy)
                Button{openWindow(id:"explore")}label:{Label("探索",systemImage:"safari.fill")}.buttonStyle(Key()).help("智能守听、飞机雷达、活动热力图与收听工具")
                Spacer()
                Button{openWindow(id:"mini")}label:{Image(systemName:"macwindow")}.buttonStyle(Key()).help("迷你播放器")
                Button{
                    if radio.busy {radio.cancelScan()}
                    else if radio.listening && !radio.unsaved {confirmScan=true}
                    else{radio.scan()}
                }label:{
                    Label(radio.live.map{"停止"+$0.rawValue} ?? (radio.busy ? "取消搜索":radio.unsaved ? "重新保存":radio.prefs.kind.rawValue+"搜台"),systemImage:radio.busy ? "xmark.circle.fill":"magnifyingglass")
                }.buttonStyle(Key(kind:radio.busy ? .stop:.primary))
            }.padding(.horizontal,13)
        }.frame(height:52)
    }
    private var tuner:some View{
        VStack(spacing:12){
            Segments(labels:Band.allCases.map(\.rawValue),selection:radio.band.id){s in
                if let b=Band(rawValue:s){radio.select(b)}
            }
            LCD(radio:radio).frame(minHeight:144,maxHeight:260)
            HStack(spacing:12){
                Button{radio.setHz(radio.tune.hz-radio.tune.step,debounce:true)}label:{Image(systemName:"minus").frame(width:20)}
                    .keyboardShortcut(.leftArrow,modifiers:searching ? .option:[]).help("向下微调")
                DialSlider(fraction:Binding(get:{
                    let range=radio.band.range
                    return Double(radio.tune.hz-range.lowerBound)/Double(range.upperBound-range.lowerBound)
                },set:{v in
                    let range=radio.band.range,step=radio.tune.step
                    let n=Double(range.upperBound-range.lowerBound)*v/Double(step)
                    radio.setHz(v>=1 ? range.upperBound:range.lowerBound+Int(n.rounded())*step,debounce:true)
                }),label:"频率")
                Button{radio.setHz(radio.tune.hz+radio.tune.step,debounce:true)}label:{Image(systemName:"plus").frame(width:20)}
                    .keyboardShortcut(.rightArrow,modifiers:searching ? .option:[]).help("向上微调")
            }.buttonStyle(Key(kind:.silver))
            Instruments(radio:radio,monitor:radio.monitor)
            HStack{
                Label(radio.tune.hz<28_800_000 ? "低频路径待核对":radio.device,systemImage:"antenna.radiowaves.left.and.right")
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                Text("步进 "+Tuning.units(radio.tune.step))
            }.font(.system(size:12,weight:.medium)).foregroundStyle(ink).shadow(color:.white,radius:0,y:1)
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity).background(BrushedMetal()).disabled(radio.busy)
    }
    private var library:some View{
        let rows=radio.rows,band=radio.band,range=radio.prefs.scanRange
        return VStack(spacing:10){
            HStack(alignment:.lastTextBaseline){
                Text(band.id+" 台库（\(rows.count)）").font(.system(size:16,weight:.bold))
                Spacer()
                Text(band.format(range.lowerBound)+"–"+band.format(range.upperBound)+" "+band.unit).font(.system(size:12,weight:.semibold))
            }.foregroundStyle(slate).shadow(color:.white,radius:0,y:1)
            Segments(labels:StationFilter.allCases.map(\.rawValue),selection:radio.filter.rawValue,height:28){s in
                radio.filter=StationFilter(rawValue:s) ?? .all
            }
            HStack(spacing:6){
                Image(systemName:"magnifyingglass").foregroundStyle(slate)
                TextField("搜索台名、频率或模式",text:$radio.search).textFieldStyle(.plain).focused($searching)
                    .onExitCommand{radio.search="";searching=false}
                if !radio.search.isEmpty{Button{radio.search=""}label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
                Button{searching=true}label:{Color.clear.frame(width:0,height:0)}.buttonStyle(.plain).keyboardShortcut("f",modifiers:.command).accessibilityLabel("搜索台库")
            }.padding(.horizontal,9).frame(height:27).background(.white,in:Capsule()).overlay(Capsule().strokeBorder(Color(0x95a2b2)))
            Group{
                if rows.isEmpty {
                    VStack(spacing:10){
                        Image(systemName: radio.filter == .favorites ? "star":"antenna.radiowaves.left.and.right").font(.system(size:30,weight:.medium)).foregroundStyle(Color(0x6e89a5))
                        Text(!radio.search.isEmpty ? "没有匹配的电台":radio.busy ? "正在查找电台":radio.filter == .favorites ? "还没有收藏":radio.filter == .candidates ? "暂无待确认信号":"还没有电台").font(.headline)
                        Text(!radio.search.isEmpty ? "换个关键词或清除搜索":radio.filter == .favorites ? "点击星标收藏当前频率":radio.filter == .candidates ? "精细或深度搜台中需要复核的信号会列在这里":"点击右上角搜台或手动调谐").font(.system(size:12)).foregroundStyle(slate)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    ScrollViewReader{proxy in
                        ScrollView{
                            LazyVStack(spacing:0){
                                ForEach(rows){s in
                                    row(s).id(s.key)
                                    Divider()
                                }
                            }
                        }.onChange(of:radio.currentKey){_,key in proxy.scrollTo(key)}
                        .onAppear{proxy.scrollTo(radio.currentKey,anchor:.top)}
                    }
                }
            }.background(Color.white).clipShape(RoundedRectangle(cornerRadius:10))
             .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color(0x929dab)))
             .shadow(color:.white.opacity(0.7),radius:0,y:1).disabled(radio.busy)
            VStack(spacing:4){
                Text(radio.notice).font(.system(size:12,weight:.medium)).foregroundStyle(slate).lineLimit(2).multilineTextAlignment(.center)
                if let progress=radio.progress{ProgressView(value:progress).progressViewStyle(.linear)}
            }.frame(minHeight:24)
        }.padding(16).frame(maxWidth:.infinity,maxHeight:.infinity).background(Stripes())
    }
    private func row(_ s:Station)->some View{
        let active=s.key==radio.currentKey
        let title=s.title(radio.prefs.city)
        let label=radio.band.format(s.hz)+" "+radio.band.unit
        return HStack(spacing:3){
            Button{radio.jump(s)}label:{
                HStack(spacing:6){
                    StationBadge(station:s,city:radio.prefs.city)
                    VStack(alignment:.leading,spacing:2){
                        Text(title.isEmpty ? label:title).font(.system(size:15,weight:.semibold)).lineLimit(1)
                        if !title.isEmpty {Text(label+" · "+s.origin(radio.prefs.city)).font(.caption).lineLimit(1).foregroundStyle(slate)}
                    }
                    Spacer(minLength:2)
                    VStack(alignment:.trailing,spacing:3){
                        Text(s.modulation+" · "+Tuning.units(s.width)).font(.system(size:11))
                        if !s.heard && s.lastSeen != nil {Text("此前收到").font(.caption2)}
                        else if let report=s.report {
                            HStack(spacing:4){
                                if report.am != nil || report.mw != nil{Text(report.candidate ? "载波":"调制").font(.system(size:10,weight:.semibold))}
                                if report.pilot==true{Text("导频").font(.system(size:10,weight:.semibold))}
                                Circle().fill(report.quality>=65 ? Color(0x35865a):report.candidate ? Color(0xbe6435):Color(0xb98b23)).frame(width:7,height:7)
                                Text("\(report.grade) \(report.quality)").font(.caption.weight(.medium)).monospacedDigit()
                            }.help(report.summary)
                        }
                        else if let db=s.score {Text(String(format:"未评级 · %.0f dB",db)).font(.caption2)}
                    }.foregroundStyle(slate)
                    if active{Image(systemName:radio.playing ? "speaker.wave.2.fill":"checkmark").foregroundStyle(Color(0x195fba))}
                }.frame(minHeight:50).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Menu{
                Button("接收详情"){detail=s}
                Button(s.favorite ? "取消收藏":"收藏"){radio.edit{var item=s;item.favorite.toggle();try radio.library.save(item)}}
                Button("编辑台名、台标与位置"){editing=s}
                Button("从台库移除",role:.destructive){removing=s}
            }label:{Image(systemName:"ellipsis.circle")}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("电台操作")
        }.padding(.horizontal,10).background(active ? Color(0xe3effd):.white)
        .foregroundStyle(active ? Color(0x235895):ink)
    }
    private var transport:some View{
        HStack(spacing:9){
            Button{radio.skip(-1)}label:{Image(systemName:"backward.end.fill")}.disabled(radio.rows.isEmpty || radio.busy).help("上一台")
            Button{
                if radio.listening{radio.stop()}else{radio.play()}
            }label:{Image(systemName:radio.listening ? "stop.fill":"play.fill").frame(width:21)}
                .buttonStyle(Key(kind:.primary)).disabled(radio.busy).keyboardShortcut(.space,modifiers:searching ? .option:[]).help(radio.listening ? "停止":"播放")
            Button{radio.skip(1)}label:{Image(systemName:"forward.end.fill")}.disabled(radio.rows.isEmpty || radio.busy).help("下一台")
            Spacer()
            Button{radio.toggleFavorite()}label:{Image(systemName:radio.selected?.favorite==true ? "star.fill":"star")}
                .disabled(radio.busy).help("收藏当前频率")
            Button{radio.showSpectrum.toggle()}label:{Label("频谱",systemImage:"waveform")}.buttonStyle(Key(kind:radio.showSpectrum ? .primary:.normal))
            Button{expanded.toggle()}label:{Image(systemName:expanded ? "chevron.down":"speaker.wave.2.fill")}.help("音量和睡眠定时")
        }.buttonStyle(Key()).padding(.horizontal,13).frame(height:53).background(ChromeBar())
    }
    private var playback:some View{
        HStack{
            Image(systemName:"speaker.fill")
            DialSlider(fraction:Binding(get:{Double(radio.prefs.volume)},set:{radio.volume(Float($0))}),label:"音量")
            Text("\(Int(radio.prefs.volume*100))%").monospacedDigit().frame(width:40)
            Divider().frame(height:24)
            Picker("睡眠",selection:Binding(get:{radio.sleepMinutes},set:radio.setSleep)){
                Text("关闭").tag(0)
                ForEach([15,30,60,90,120],id:\.self){Text("\($0) 分钟").tag($0)}
            }.fixedSize()
        }.padding(.horizontal,16).frame(height:48).background(BrushedMetal())
    }
}
