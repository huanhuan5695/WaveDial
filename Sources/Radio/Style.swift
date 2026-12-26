import SwiftUI

extension Color {
    init(_ hex:Int){self.init(.sRGB,red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,opacity:1)}
}
let ink=Color(0x243549), slate=Color(0x465c76), lcd=Color(0x253423)
func vertical(_ colors:[Int])->LinearGradient{
    LinearGradient(colors:colors.map{ Color($0) },startPoint:.top,endPoint:.bottom)
}
func gloss(_ colors:[Int])->LinearGradient{
    let stops=zip(colors,[0.0,0.485,0.51,1.0]).map{Gradient.Stop(color:Color($0.0),location:$0.1)}
    return LinearGradient(stops:stops,startPoint:.top,endPoint:.bottom)
}
struct Stripes:View {
    var body:some View{
        Canvas { ctx,size in
            for x in stride(from:CGFloat.zero,to:size.width,by:4){
                ctx.fill(Path(CGRect(x:x,y:0,width:1,height:size.height)),with:.color(Color.white.opacity(0.23)))
                ctx.fill(Path(CGRect(x:x+1,y:0,width:1,height:size.height)),with:.color(Color(0x73869a).opacity(0.09)))
            }
        }.background(Color(0xcbd3de)).allowsHitTesting(false)
    }
}
struct BrushedMetal:View{
    var body:some View{
        Canvas { ctx,size in
            for y in stride(from:CGFloat.zero,to:size.height,by:2){
                let a=Double(Int(y*973)%17)/240
                ctx.fill(Path(CGRect(x:0,y:y,width:size.width,height:1)),with:.color(.white.opacity(a+0.04)))
                ctx.fill(Path(CGRect(x:0,y:y+1,width:size.width,height:1)),with:.color(.black.opacity(a*0.5)))
            }
        }.background(LinearGradient(colors:[Color(0xb5b9bf),Color(0xe9ebee),Color(0xd4d7da),Color(0xb1b6bd)],startPoint:.topLeading,endPoint:.bottomTrailing)).allowsHitTesting(false)
    }
}
struct ChromeBar:View{
    var body:some View{
        gloss([0xb2c2d5,0x849db9,0x718ba9,0x587392])
            .overlay(alignment:.top){Color.white.opacity(0.65).frame(height:1)}
            .overlay(alignment:.bottom){Color(0x38536e).frame(height:1)}
    }
}
enum KeyStyle{case normal,primary,stop,silver}
struct Key:ButtonStyle{
    var kind:KeyStyle = .normal
    var compact=false
    @Environment(\.isEnabled) private var enabled
    var shades:[Int] {
        switch kind{
        case .normal:return [0x90a8c2,0x617d9f,0x4c688b,0x46678f]
        case .primary:return [0x79a7ed,0x3978d8,0x1a5ec5,0x164eaf]
        case .stop:return [0xe78a82,0xc43e36,0x9c1915,0xb82a20]
        case .silver:return [0xffffff,0xe0e4e9,0xc5cbd1,0xe1e4e6]
        }
    }
    func makeBody(configuration:Configuration)->some View{
        let shape=RoundedRectangle(cornerRadius:6)
        return configuration.label
            .font(.system(size:compact ? 12:14,weight:.semibold))
            .foregroundStyle(kind == .silver ? ink:.white)
            .shadow(color:kind == .silver ? .white:.black.opacity(0.5),radius:0,y:kind == .silver ? 1:-1)
            .padding(.horizontal,compact ? 8:12).frame(height:compact ? 27:33)
            .background(shape.fill(gloss(shades)).overlay(shape.strokeBorder(.white.opacity(0.45),lineWidth:2)))
            .overlay(shape.strokeBorder(kind == .silver ? Color(0x81878d):Color(0x38516f),lineWidth:1))
            .shadow(color:.white.opacity(0.5),radius:0,y:1)
            .brightness(configuration.isPressed ? -0.14:0).opacity(enabled ? 1:0.55)
            .contentShape(shape)
    }
}

struct Segments:View {
    let labels:[String]
    let selection:String
    var height:CGFloat=34
    var action:(String)->Void
    var body:some View{
        HStack(spacing:0){
            ForEach(labels,id:\.self){s in
                let on=s==selection
                Button{
                    action(s)
                }label:{
                    Text(s).font(.system(size:height>30 ? 14:12,weight:.semibold)).lineLimit(1)
                        .foregroundStyle(on ? .white:ink).shadow(color:on ? .black.opacity(0.4):.white,radius:0,y:on ? -1:1)
                        .frame(maxWidth:.infinity).frame(height:height)
                        .background(on ? gloss([0x3d5a80,0x57769c,0x57769c,0x6485ac]):gloss([0xfdfefe,0xe2e6ea,0xced3d9,0xe1e4e8]))
                        .overlay(alignment:.leading){if s != labels.first {Color(0x8b939c).frame(width:1)}}
                        .overlay(alignment:.top){if on {vertical([0x334c69,0x415e83]).frame(height:2)}}
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected:[])
            }
        }.clipShape(RoundedRectangle(cornerRadius:7))
            .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(Color(0x7a8491),lineWidth:1))
            .shadow(color:.white.opacity(0.7),radius:0,y:1)
    }
}
struct DialSlider:View{
    @Binding var fraction:Double
    var label:String
    var body:some View{
        GeometryReader{ geo in
            let w=max(1,geo.size.width-23),x=w*min(1,max(0,fraction))
            ZStack(alignment:.leading){
                Capsule().fill(vertical([0x676e76,0xa0a8b1,0xb9bfc3])).frame(height:9)
                    .overlay(alignment:.leading){Capsule().fill(vertical([0x154aa5,0x3387ed,0x69acfb])).frame(width:x+11.5)}
                    .overlay(Capsule().strokeBorder(.black.opacity(0.23))).shadow(color:.white.opacity(0.8),radius:0,y:1)
                Circle().fill(vertical([0xffffff,0xd6d9dc,0xf1f2f2])).overlay(Circle().strokeBorder(Color(0x85898e)))
                    .shadow(color:.black.opacity(0.3),radius:1.5,y:1).frame(width:23,height:23).offset(x:x)
            }.frame(height:geo.size.height).contentShape(Rectangle())
              .gesture(DragGesture(minimumDistance:0).onChanged{ value in fraction=min(1,max(0,(value.location.x-11.5)/w))})
        }.frame(height:30).accessibilityElement().accessibilityLabel(label)
          .accessibilityValue("\(Int(fraction*100))%").accessibilityAdjustableAction{direction in
              fraction=min(1,max(0,fraction+(direction == .increment ? 0.02 : -0.02)))
          }
    }
}
struct Meter:View{
    @ObservedObject var monitor:Monitor
    var showAFC:Bool
    var body:some View{
        ZStack{
            HStack(spacing:4){
                ForEach(0..<8,id:\.self){i in
                    RoundedRectangle(cornerRadius:1).fill(lcd.opacity(monitor.db > -72+Float(i)*8 ? 0.9:0.17)).frame(width:4,height:10)
                }
            }
            if monitor.status.amLocked != 0{
                Text(String(format:"同步 %+.0f Hz",monitor.status.amOffset))
                    .font(.system(size:10,weight:.semibold,design:.monospaced)).fixedSize().offset(y:14)
            }else if showAFC{
                Text(String(format:"AFC %+.1f kHz",Double(monitor.correction)/1000))
                    .font(.system(size:10,weight:.semibold,design:.monospaced)).fixedSize().offset(y:14)
            }
        }.help(String(format:"%.1f dBFS",monitor.db))
    }
}
struct LCD:View{
    @ObservedObject var radio:Radio
    @State private var input=""
    @State private var editing=false
    @FocusState private var focused:Bool
    private var value:String{radio.band.format(radio.tune.hz)}
    var body:some View{
        VStack(spacing:0){
            HStack{
                Text(radio.band.title)
                Spacer()
                Meter(monitor:radio.monitor,showAFC:radio.playing && radio.prefs.afc && radio.tune.mode == .wfm)
                Spacer()
                Text(radio.tune.mode.rawValue+" · "+Tuning.units(radio.tune.width))
            }.font(.system(size:12,weight:.semibold))
            HStack(alignment:.firstTextBaseline,spacing:6){
                if editing{
                    TextField("频率",text:$input).textFieldStyle(.plain).multilineTextAlignment(.trailing).focused($focused)
                        .onSubmit{editing=false;radio.enter(input)}
                        .onExitCommand{editing=false}.font(.system(size:36,weight:.bold,design:.rounded))
                        .onChange(of:focused){_,active in if !active{editing=false}}
                }else{
                    Button{
                        input=value;editing=true
                        DispatchQueue.main.async{focused=true}
                    }label:{
                        Text(value).font(.system(size:66,weight:.semibold,design:.rounded))
                            .monospacedDigit().tracking(-2).minimumScaleFactor(0.43).lineLimit(1)
                    }.buttonStyle(.plain).help("点击输入频率，按回车确认")
                }
                Text(radio.band.unit).font(.system(size:18,weight:.bold))
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            NowLine(monitor:radio.monitor,fallback:radio.title,manual:!radio.target.name.isEmpty).padding(.bottom,4)
            Scale(band:radio.band,tune:radio.tune)
        }.foregroundStyle(lcd).padding(.horizontal,14).padding(.top,12).padding(.bottom,6)
        .background{
            RoundedRectangle(cornerRadius:10).fill(vertical([0x96a681,0xdce8bc,0xbccc9f]))
                .overlay{GeometryReader{g in
                    Path{p in p.move(to:.zero);p.addLine(to:CGPoint(x:g.size.width*0.95,y:0));p.addLine(to:CGPoint(x:0,y:g.size.height*0.72));p.closeSubpath()}
                        .fill(.white.opacity(0.13))
                }}
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(.black.opacity(0.18),lineWidth:7).blur(radius:3))
                .clipShape(RoundedRectangle(cornerRadius:10))
                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color(0x464b4f),lineWidth:3))
                .shadow(color:.white,radius:0.6,y:1.5)
        }
    }
}
struct Scale:View{
    var band:Band
    var tune:Tuning
    var body:some View{
        Canvas{ctx,size in
            let w=size.width
            let n=band.format(tune.hz).count>5 || tune.step<1000 ? 1:(w>450 ? 3:2)
            let gap=w/CGFloat(2*n+1)/5
            ctx.fill(Path(CGRect(x:0,y:0,width:w,height:1)),with:.color(lcd.opacity(0.55)))
            for j in (-n*5-2)...(n*5+2){
                let hz=tune.hz+j*tune.step
                guard band.range.contains(hz) else{continue}
                let x=w/2+CGFloat(j)*gap
                let major=j%5==0
                ctx.fill(Path(CGRect(x:x-0.5,y:0,width:1,height:major ? 15:7)),with:.color(lcd.opacity(0.8)))
                if major{
                    let t=Text(band.format(hz)).font(.system(size:11,weight:.medium)).foregroundColor(lcd)
                    ctx.draw(t,at:CGPoint(x:x,y:26))
                }
            }
            ctx.fill(Path(CGRect(x:w/2-1.5,y:0,width:3,height:18)),with:.color(Color(0xb03921)))
        }.frame(height:37)
    }
}
