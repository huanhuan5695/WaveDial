import SwiftUI
import MapKit

private struct VoiceSelector:View {
    @Binding var selected:VoiceBand
    var body:some View{
        Segments(labels:VoiceBand.allCases.map(\.rawValue),selection:selected.rawValue,height:31){
            if let band=VoiceBand(rawValue:$0){selected=band}
        }
    }
}
private struct InsetPanel:ViewModifier {
    func body(content:Content)->some View{
        content.background(vertical([0xffffff,0xe7edf4]),in:RoundedRectangle(cornerRadius:9))
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color(0x8c9baa)))
            .shadow(color:.white.opacity(0.8),radius:0,y:1)
    }
}

struct PatrolPanel:View{
    @ObservedObject var radio:Radio
    @ObservedObject var field:FieldMonitor
    var body:some View{
        let band=field.options.band,active=radio.live == .patrol
        let held=field.held
        VStack(spacing:11){
            VoiceSelector(selected:$field.options.band).disabled(radio.busy)
                .onChange(of:field.options.band){_,_ in field.recent=[];field.pass=0;field.observations=0;field.fraction=0}
            HStack(spacing:13){
                VStack(alignment:.leading,spacing:9){
                    HStack{
                        Image(systemName:band == .air ? "airplane":"antenna.radiowaves.left.and.right")
                        Text(band.rawValue+" · "+band.mode.rawValue).bold()
                        Spacer()
                        Text(active ? (held==nil ? "循环扫描":"信号锁定"):"就绪").bold()
                        Circle().fill(active ? Color(0x47782b):Color(0x839374)).frame(width:9,height:9)
                    }
                    Text(held.map{band.band.format($0)+" MHz"} ?? band.title)
                        .font(.system(size:26,weight:.bold,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
                    Text("步进 "+Tuning.units(band.step)+"   ·   带宽 "+Tuning.units(band.width)+"   ·   \(band.count) 个频点").font(.callout)
                    GeometryReader{g in
                        ZStack(alignment:.leading){
                            Capsule().fill(lcd.opacity(0.16))
                            Capsule().fill(lcd.opacity(0.76)).frame(width:g.size.width*min(1,field.fraction))
                        }
                    }.frame(height:6)
                    HStack{
                        Text(field.pass==0 ? "等待开始":"第 \(field.pass) 轮")
                        Spacer()
                        if held != nil {Text(String(format:"局部余量 %.1f dB",field.signal))}
                        else{Text("已检查 \(field.observations) 次")}
                    }.monospacedDigit().font(.caption.bold())
                }.padding(15).frame(maxWidth:.infinity).foregroundStyle(lcd)
                    .background(vertical([0x9eaf86,0xdbe7bd,0xb6c897]),in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color(0x53634d),lineWidth:2))
                VStack(spacing:9){
                    Picker("开启门限",selection:$field.options.threshold){
                        ForEach([9,12,16,20],id:\.self){Text("\($0) dB").tag(Float($0))}
                    }
                    Picker("消失后等待",selection:$field.options.delay){
                        ForEach([1,2,4,8],id:\.self){Text("\($0) 秒").tag(Double($0))}
                    }
                    Picker("单次停留",selection:$field.options.maxHold){
                        ForEach([15,45,120,0],id:\.self){Text($0==0 ? "不限时":"最多 \($0) 秒").tag(Double($0))}
                    }
                    Toggle("静音守听，只统计活动",isOn:$field.options.muted)
                }.frame(width:222).padding(13).modifier(InsetPanel()).disabled(radio.busy)
            }
            HStack(spacing:9){
                Button("应用预设"){radio.useVoiceBand(band)}.buttonStyle(Key(kind:.silver)).disabled(radio.busy)
                    .help("将此波段、频率、步进、带宽和搜台范围应用到主机")
                Button(active ? "停止守听":"开始守听"){
                    if active{radio.finishLive()}else{radio.beginLive(.patrol)}
                }.buttonStyle(Key(kind:active ? .stop:.primary)).disabled(radio.busy && !active)
                Button("跳过此频率"){radio.skipLive()}.disabled(held==nil).buttonStyle(Key(kind:.silver))
                if let held{Button("转为收听"){radio.finishLive(tune:held)}.buttonStyle(Key(kind:.silver))}
                Spacer()
                Image(systemName:"speaker.wave.2.fill")
                DialSlider(fraction:Binding(get:{Double(radio.prefs.volume)},set:{radio.volume(Float($0))}),label:"守听音量")
                    .frame(width:105).disabled(field.options.muted)
            }
            VStack(spacing:0){
                HStack{
                    Text("最近锁定").bold();Spacer()
                    Text("选中频率可转为持续收听").font(.caption).foregroundStyle(slate)
                }.padding(.horizontal,12).frame(height:32).background(Color(0xe0e8f1))
                Divider()
                if field.recent.isEmpty{
                    Text(active ? "正在寻找重复出现的窄带信号…":"开始守听后，复测通过的频率会出现在这里。")
                        .foregroundStyle(slate).frame(maxWidth:.infinity,maxHeight:.infinity)
                }else{
                    ScrollView{
                        LazyVStack(spacing:0){
                            ForEach(field.recent,id:\.self){hz in
                                Button{
                                    if active{radio.finishLive(tune:hz)}else{radio.useVoiceBand(band,hz:hz,playNow:true)}
                                }label:{
                                    HStack{
                                        Circle().fill(held==hz ? Color(0x459453):Color(0x9caec2)).frame(width:8,height:8)
                                        Text(band.band.format(hz)+" MHz").bold().monospacedDigit()
                                        Spacer();Text(band.mode.rawValue);Image(systemName:"chevron.right")
                                    }.padding(.horizontal,13).frame(height:33).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(radio.busy && !active)
                                Divider()
                            }
                        }
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius:9)).modifier(InsetPanel())
            Text("守听会暂停原台，停止后恢复。跳过的频率冷却 10 秒。信号可能是干扰或数据，仅接收获准收听的内容。")
                .font(.caption).foregroundStyle(slate)
        }
    }
}

private func heatColor(_ value:Float)->Color{
    if value<0{return Color(0xd8dee4)}
    if value==0{return Color(0x9cb8d3)}
    if value<0.1{return Color(0x328e9c)}
    if value<0.4{return Color(0x51ae74)}
    if value<0.75{return Color(0xe1a531)}
    return Color(0xc34e30)
}
struct HeatPanel:View{
    @ObservedObject var radio:Radio
    @ObservedObject var field:FieldMonitor
    @State private var band=VoiceBand.air
    @State private var onlyActive=true
    @State private var rows=[HeatLine]()
    @State private var current=Date()
    @State private var confirm=false
    private func refresh(){
        current=Date()
        rows=HeatLine.rows(field.hours,band:band,now:current)
    }
    private func label(_ index:Int)->String{
        let hour=Calendar.current.component(.hour,from:current.addingTimeInterval(Double(index-23)*3600))
        return String(format:"%02d",hour)
    }
    var body:some View{
        let shown=onlyActive ? rows.filter{$0.active>0}:rows
        VStack(spacing:10){
            VoiceSelector(selected:$band)
            HStack{
                Text("频率活动热力图").bold()
                Text("最近 24 个整点 · 本地时间").font(.caption).foregroundStyle(slate)
                Spacer()
                Toggle("仅有活动",isOn:$onlyActive)
                Button("清除热图…"){confirm=true}.disabled(field.hours.isEmpty || radio.live == .patrol)
            }
            VStack(spacing:0){
                HStack(spacing:2){
                    Text("MHz").frame(width:84)
                    ForEach(0..<24,id:\.self){i in Text(label(i)).frame(maxWidth:.infinity)}
                    Text("占比").frame(width:51)
                }.font(.system(size:10,weight:.bold,design:.monospaced)).padding(.horizontal,9).frame(height:30).background(Color(0xe0e8f1))
                Divider()
                if shown.isEmpty{
                    ContentUnavailableView(rows.isEmpty ? "还没有守听样本":"这段时间未发现活动",systemImage:"square.grid.3x3.fill",description:Text(rows.isEmpty ? "在“智能守听”中选择同一频段，开始后这里会自动更新。":"关闭“仅有活动”可查看已测频率。"))
                }else{
                    ScrollView{
                        LazyVStack(spacing:2){
                            ForEach(shown){line in
                                HStack(spacing:2){
                                    Button(band.band.format(line.id)){
                                        if radio.live == .patrol {radio.finishLive(tune:line.id,band:band)}
                                        else{radio.useVoiceBand(band,hz:line.id,playNow:true)}
                                    }.buttonStyle(.plain).foregroundStyle(Color(0x1d5795)).frame(width:84)
                                        .disabled(radio.busy && radio.live != .patrol).help("转为持续收听")
                                    ForEach(0..<24,id:\.self){i in
                                        let value=line.values[i]
                                        RoundedRectangle(cornerRadius:2).fill(heatColor(value)).frame(maxWidth:.infinity).frame(height:18)
                                            .help(label(i)+" 时 · "+(value<0 ? "未采样":String(format:"%.1f%% 达标",100*value)))
                                    }
                                    Text(String(format:"%.1f%%",100*line.occupancy)).frame(width:51).help("达标 \(line.active) 次，共检查 \(line.seen) 次")
                                }.font(.system(size:11,weight:.medium,design:.monospaced))
                            }
                        }.padding(.horizontal,9).padding(.vertical,8)
                    }
                }
            }.clipShape(RoundedRectangle(cornerRadius:9)).modifier(InsetPanel())
            HStack(spacing:7){
                ForEach(Array(["未采样","无活动","<10%","10–40%","40–75%","≥75%"].enumerated()),id:\.offset){i,title in
                    RoundedRectangle(cornerRadius:2).fill(heatColor([-1,0,0.01,0.1,0.4,0.75][i])).frame(width:13,height:13)
                    Text(title)
                }
                Spacer();Text("\(shown.count) 个频点")
            }.font(.caption.bold()).foregroundStyle(slate)
            Text("颜色表示守听样本中达到门限的比例，锁定时采样更密。点击频率收听。"+(radio.prefs.keepJournal==false ? "新样本仅在本次守听中有效。":"仅在本机保存统计，不录音。"))
                .font(.caption).foregroundStyle(slate)
        }.onAppear{band=field.options.band;refresh()}
        .onChange(of:band){_,_ in refresh()}
        .onChange(of:field.lastHeatUpdate){_,_ in refresh()}
        .onReceive(Timer.publish(every:60,on:.main,in:.common).autoconnect()){_ in refresh()}
        .alert("清除所有频段的活动热力图？",isPresented:$confirm){
            Button("取消",role:.cancel){}
            Button("清除",role:.destructive){radio.clearHeat();refresh()}
        }message:{Text("保留台库、收藏和收听日志。")}
    }
}
