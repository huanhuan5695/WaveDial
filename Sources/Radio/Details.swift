import SwiftUI

struct SettingsView:View{
    @Environment(\.dismiss) var dismiss
    @ObservedObject var radio:Radio
    @State var config:Preferences
    @State private var lower=""
    @State private var upper=""
    @State private var message=""
    private var band:Band{config.band}
    private func setRange(_ range:ClosedRange<Int>){
        lower=band.format(range.lowerBound);upper=band.format(range.upperBound)
    }
    private func apply(){
        guard let a=band.parse(lower),let b=band.parse(upper),a<b else{
            message="请在 \(band.format(band.range.lowerBound))–\(band.format(band.range.upperBound)) \(band.unit) 内设置递增的范围。";return
        }
        config.limits[band.id]=[a,b]
        config.schedule=radio.prefs.schedule
        config.receiverSite=radio.prefs.receiverSite
        config.volume=radio.prefs.volume
        radio.configure(config)
        dismiss()
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Button("取消"){dismiss()}.keyboardShortcut(.cancelAction).buttonStyle(Key())
                Spacer();Text(band.id+" 调谐设置").font(.headline).foregroundStyle(.white)
                Spacer();Button("完成"){apply()}.keyboardShortcut(.defaultAction).buttonStyle(Key(kind:.primary))
            }.padding(12).background(ChromeBar())
            Form{
                Section("频道"){
                    Picker("解调模式",selection:$config.current.mode){
                        ForEach(Mode.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }.onChange(of:config.current.mode){_,m in config.current.width=m.widths[0]}
                    Picker("通道带宽",selection:$config.current.width){
                        ForEach(config.current.mode.widths,id:\.self){Text(Tuning.units($0)).tag($0)}
                    }
                    Picker("调谐步进",selection:$config.current.step){
                        ForEach(Tuning.steps,id:\.self){Text(Tuning.units($0)).tag($0)}
                    }
                    if config.amBroadcast{
                        Toggle("同步检波 · 自动跟踪 AM 载波",isOn:$config.amSync)
                        Text("锁定时减轻弱信号的高频杂音。失锁时自动退回包络检波，不改变台库频率。").font(.caption).foregroundStyle(.secondary)
                    }
                    if config.current.mode == .wfm{
                        Picker("调频去加重",selection:$config.deEmphasis){Text("50 µs").tag(50);Text("75 µs").tag(75)}
                        Picker("FM 声道",selection:Binding(get:{config.forceMono ?? false},set:{config.forceMono=$0})){
                            Text("自动立体声").tag(false);Text("强制单声道").tag(true)
                        }.pickerStyle(.segmented)
                        Toggle("智能降噪 · 随鉴频噪声调整",isOn:Binding(get:{config.noiseReduction ?? true},set:{config.noiseReduction=$0}))
                        Toggle("自动纠频 AFC（±8 kHz）",isOn:$config.afc)
                    }
                }
                Section("自动搜台"){
                    Picker("搜台方式",selection:$config.kind){
                        ForEach(ScanKind.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }.pickerStyle(.segmented)
                    if config.integrateMW{
                        Text(config.kind == .deep ? "中波弱信号积累 · 六次长采样，门限降低 2 dB。至少三次载波频偏一致才复测。":"中波弱信号积累 · 换三个调谐中心，至少两次载波频偏一致才复测。")
                            .font(.caption)
                    }else if config.kind == .deep{
                        Text("每个窗口测六次，门限降低 2 dB，至少三次达标。耗时较长。").font(.caption)
                    }
                    Text(config.verifyAM ? "复测每个候选的载波与双边带调制。只有载波或信号过弱时放入“待确认”。":config.verifyBroadcast ? "逐台检查频偏、鉴频噪声和 19 kHz 导频。弱信号归入“待确认”，单声道也可收录。":config.precise ? "结合邻近频谱和信号强度评分。评级无法确认是否有可听节目。":"按原有的频谱检测和复测规则快速搜台，不评级。")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack{
                        TextField("从",text:$lower).textFieldStyle(.roundedBorder)
                        TextField("至",text:$upper).textFieldStyle(.roundedBorder)
                        Text(band.unit)
                        Button("全段"){setRange(band.range)}
                    }
                    if band == .sw{
                        HStack{
                            ForEach([49,41,31,25,19],id:\.self){m in
                                Button("\(m) 米"){
                                    let ranges=[49:5900...6200,41:7200...7450,31:9400...9900,25:11600...12100,19:15100...15800]
                                    if let v=ranges[m]{setRange(v.lowerBound*1000...v.upperBound*1000)}
                                }
                            }
                        }
                    }
                    Picker("检测门限",selection:$config.threshold){
                        Text("灵敏 · 7 dB").tag(7);Text("标准 · 10 dB").tag(10);Text("严格 · 15 dB").tag(15);Text("仅强台 · 20 dB").tag(20)
                    }
                    Text("只搜索当前模式。较低的门限可发现更多弱信号，也可能误报。").font(.caption).foregroundStyle(.secondary)
                }
                Section("电台与隐私"){
                    Picker("城市台名参考",selection:$config.city){
                        Text("关闭").tag("")
                        ForEach(CityStation.cities,id:\.self){Text($0).tag($0)}
                    }
                    Text("仅匹配部分 FM 频率。手动名称优先，其次为 RDS。城市匹配只作为推测。").font(.caption)
                    Toggle("在本机保存日志、信号历史和活动热力图",isOn:Binding(get:{config.keepJournal ?? true},set:{config.keepJournal=$0}))
                    Text("日志和信号历史可在收听日志中清除。守听只按小时保存频点统计，可在活动热图中单独清除。").font(.caption)
                }
                Section("接收器"){
                    Picker("射频增益",selection:$config.gain){
                        Text("自动").tag(-1)
                        ForEach([0,77,144,207,280,328,386,421,480,496],id:\.self){Text(String(format:"%.1f dB",Double($0)/10)).tag($0)}
                    }
                    Picker("静噪门限",selection:$config.squelch){
                        Text("关闭").tag(Float(-120))
                        ForEach([-85,-75,-65,-55,-45,-35,-25],id:\.self){Text("\($0) dBFS").tag(Float($0))}
                    }
                    Stepper("频率校正 \(config.ppm) ppm",value:$config.ppm,in:-100...100)
                    Picker("低于 28.8 MHz",selection:$config.frontEnd){
                        ForEach(FrontEnd.allCases,id:\.self){Text($0.rawValue).tag($0)}
                    }
                    Text("低频接收方式需与板型匹配。默认使用 28.8 MHz 上变频，若驱动已换算频率，请选“由驱动处理”。本应用不打开天线供电。").font(.caption).foregroundStyle(.secondary)
                }
                if !message.isEmpty{Text(message).foregroundStyle(.red)}
            }.formStyle(.grouped).scrollContentBackground(.hidden).background(Stripes())
        }.frame(width:466,height:614).preferredColorScheme(.light)
          .onAppear{setRange(config.scanRange)}
    }
}
struct SpectrumView:View{
    @ObservedObject var radio:Radio
    @ObservedObject var monitor:Monitor
    init(radio:Radio,monitor:Monitor){self.radio=radio;self.monitor=monitor}
    var body:some View{
        GeometryReader{g in
            let center=radio.prefs.center
            let span=Int(RX_RATE)
            let lower=center-span/2
            let data=monitor.levels,history=monitor.history
            Canvas{ctx,size in
                let w=size.width,h=size.height,baseline=h*0.47
                let bins=max(1,data.count)
                let dx=w/CGFloat(bins)
                for i in 0...8{
                    let x=w*CGFloat(i)/8
                    ctx.fill(Path(CGRect(x:x,y:0,width:1,height:h)),with:.color(.white.opacity(0.13)))
                    if i>0 && i<8 && (w>550 || i%2==0){
                        let label=Text(Band.fm.format(lower+span*i/8)).font(.system(size:10,design:.monospaced)).foregroundColor(Color(0xbad6dc))
                        ctx.draw(label,at:CGPoint(x:x,y:baseline+10))
                    }
                }
                guard !data.isEmpty else{
                    ctx.draw(Text("播放时显示实时频谱和瀑布图").foregroundColor(.white),at:CGPoint(x:w/2,y:baseline/2));return
                }
                var trace=Path()
                for (i,v) in data.enumerated(){
                    let y=CGFloat(min(1,max(0,(-v-15)/90)))*baseline
                    let point=CGPoint(x:CGFloat(i)*dx,y:y)
                    if i==0 {trace.move(to:point)}else{trace.addLine(to:point)}
                }
                ctx.stroke(trace,with:.color(Color(0xa7dfad)),lineWidth:1.2)
                let dy=(h-baseline-20)/60
                for (row,line) in history.reversed().enumerated(){
                    for (i,v) in line.enumerated(){
                        let a=Double(max(0,min(1,(v+94)/56)))
                        let color=Color(red:max(0,a*2-1),green:min(1,a*1.45),blue:0.25+min(a,1-a))
                        ctx.fill(Path(CGRect(x:CGFloat(i)*dx,y:baseline+20+CGFloat(row)*dy,width:dx+0.5,height:dy+0.5)),with:.color(color))
                    }
                }
                let x=CGFloat(radio.tune.hz+monitor.correction-lower)/CGFloat(span)*w
                ctx.fill(Path(CGRect(x:x-1,y:0,width:2,height:baseline)),with:.color(Color(0xffaa63)))
            }.background(Color(0x0b1c2a))
            .contentShape(Rectangle()).onTapGesture{point in
                guard radio.playing else{return}
                let hz=lower+Int(point.x/g.size.width*CGFloat(span)),step=radio.tune.step
                let snapped=((hz+step/2)/step)*step
                if radio.band.range.contains(snapped){radio.setHz(snapped)}
            }
            .overlay(alignment:.topTrailing){
                if radio.playing{Text(String(format:"%.1f dBFS",monitor.db)).font(.caption.monospacedDigit()).foregroundStyle(.white).padding(5)}
            }
        }.help("刻度单位 MHz · 点击频谱按当前步进调台")
    }
}
