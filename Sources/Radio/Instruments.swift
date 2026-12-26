import SwiftUI
import AppKit

// The transparent cap receives only events over the knob, never global scrolls.
private final class Cap:NSView {
    var turn:((Int)->Void)?
    var click:(()->Void)?
    var angle=0.0,travel=0.0,remainder=0.0
    private func bearing(_ e:NSEvent)->Double{
        let p=convert(e.locationInWindow,from:nil)
        return atan2(p.x-bounds.midX,p.y-bounds.midY)
    }
    private func advance(_ amount:Double){
        remainder+=amount
        let steps=max(-50,min(50,Int(remainder)))
        if steps != 0 {turn?(steps);remainder-=Double(steps)}
    }
    override func mouseDown(with e:NSEvent){angle=bearing(e);travel=0;remainder=0}
    override func mouseDragged(with e:NSEvent){
        let next=bearing(e),d=atan2(sin(next-angle),cos(next-angle))
        travel+=abs(d);angle=next;advance(d*5*(abs(d)>0.24 ? 2:1))
    }
    override func mouseUp(with e:NSEvent){if travel<0.075{click?()};remainder=0}
    override func scrollWheel(with e:NSEvent){
        guard e.momentumPhase.isEmpty else{return}
        advance(e.scrollingDeltaY/(e.hasPreciseScrollingDeltas ? 9:1))
    }
}
private struct CapView:NSViewRepresentable {
    let turn:(Int)->Void
    let click:()->Void
    func makeNSView(context:Context)->Cap{Cap()}
    func updateNSView(_ v:Cap,context:Context){v.turn=turn;v.click=click}
}
struct TuningKnob:View {
    @ObservedObject var radio:Radio
    @State private var coarse=false
    @State private var degrees=0.0
    private func turn(_ n:Int){
        guard !radio.busy else{return}
        degrees+=Double(n)*12
        radio.setHz(radio.tune.hz+n*radio.tune.step*(coarse ? 10:1),debounce:true)
    }
    var body:some View{
        ZStack{
            Circle().fill(vertical([0x3d4249,0x929aa1,0xffffff]))
            Circle().fill(Color(0x34383d)).padding(2)
            Circle().fill(AngularGradient(colors:[0x777e86,0xffffff,0x9a9fa7,0xfafafa,0x888f97,0xf9fbfd,0x777e86].map{Color($0)},center:.center)).padding(5)
                .shadow(color:.black.opacity(0.55),radius:2,y:2)
            Canvas{ctx,size in
                ctx.translateBy(x:size.width/2,y:size.height/2)
                for i in 0..<60 {
                    ctx.fill(Path(CGRect(x:-0.6,y:-size.height/2+5,width:1.2,height:i%5==0 ? 6:3)),with:.color(.black.opacity(0.4)))
                    ctx.rotate(by:.degrees(6))
                }
            }
            Circle().fill(vertical([0xe6ebf1,0xa2a9b3,0xe0e5e9])).padding(12)
                .overlay(Circle().stroke(Color(0x858b91)).padding(12))
            Capsule().fill(Color(0xa33221)).frame(width:4,height:12).offset(y:-23)
                .rotationEffect(.degrees(degrees)).animation(.spring(duration:0.24,bounce:0.16),value:degrees)
            Text(coarse ? "×10":"×1").font(.system(size:12,weight:.bold)).shadow(color:.white,radius:0,y:1)
            CapView(turn:turn){coarse.toggle()}
        }.frame(width:82,height:82)
        .help("拖动旋钮或用滚轮调谐，点按切换 1 倍或 10 倍步进")
        .accessibilityElement().accessibilityLabel("调谐旋钮").accessibilityValue(radio.frequency)
        .accessibilityAdjustableAction{turn($0 == .increment ? 1:-1)}
    }
}
struct SignalNeedle:View {
    var db:Float
    private var ratio:Double{max(0,min(1,(Double(db)+87)/77))}
    var body:some View{
        GeometryReader{g in
            let w=g.size.width,h=g.size.height
            ZStack{
                Canvas{ctx,size in
                    let center=CGPoint(x:w/2,y:h*0.88),radius=min(h*0.80,w*0.57)
                    for i in 0...24{
                        let angle=(Double(i)/24-0.5)*1.84,mark=i%6==0
                        func pt(_ r:Double)->CGPoint{CGPoint(x:center.x+r*sin(angle),y:center.y-r*cos(angle))}
                        var p=Path();p.move(to:pt(radius));p.addLine(to:pt(radius-(mark ? 8:4)))
                        let color=i>=20 ? Color(0xb12b22):Color(0x403d35)
                        ctx.stroke(p,with:.color(color),lineWidth:mark ? 1.6:0.8)
                        if mark {ctx.draw(Text("\(i*100/24)").font(.system(size:8,weight:.bold)).foregroundColor(color),at:pt(radius-15))}
                    }
                    ctx.draw(Text("SIGNAL").font(.system(size:8,weight:.heavy)).foregroundColor(Color(0x71583b)),at:CGPoint(x:w/2,y:h*0.67))
                }
                let len=min(h*0.78,w*0.55)
                Capsule().fill(Color(0xbb321e)).frame(width:1.6,height:len)
                    .rotationEffect(.degrees((ratio-0.5)*105),anchor:.bottom)
                    .animation(.spring(duration:0.34,bounce:0.17),value:ratio)
                    .position(x:w/2,y:h*0.88-len/2)
                Circle().fill(vertical([0x76736e,0x24272a])).frame(width:11).position(x:w/2,y:h*0.88)
            }
        }.background(vertical([0xb6a886,0xfff5d1,0xeee1bb])).clipShape(RoundedRectangle(cornerRadius:6))
        .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color(0x3e4349),lineWidth:3))
        .shadow(color:.white,radius:0,y:1).help("相对信号强度 · "+String(format:"%.1f dBFS",db))
    }
}
struct LevelDisplay:View{
    @ObservedObject var monitor:Monitor
    var playing:Bool
    var body:some View{
        VStack(spacing:5){
            HStack{
                Text(playing ? monitor.status.stereo>0.5 ? "STEREO":"MONO":"AUDIO")
                Spacer()
                Text(monitor.status.reduction>0.18 ? "NR":"VU")
            }.font(.system(size:10,weight:.bold,design:.monospaced))
            ForEach(["L","R"],id:\.self){ch in
                let rms=ch=="L" ? monitor.status.left:monitor.status.right
                let db=20*log10(max(0.00001,rms))
                HStack(spacing:4){
                    Text(ch).font(.system(size:10,weight:.bold,design:.monospaced))
                    Canvas{ctx,size in
                        let step=size.width/20
                        for i in 0..<20{
                            let color=Color(i>17 ? 0xf36647:i>14 ? 0xeab543:0x95df75)
                            ctx.fill(Path(CGRect(x:CGFloat(i)*step,y:0,width:max(1,step-1.4),height:size.height)),with:.color(color.opacity(db>Float(i-20)*2 ? 1:0.17)))
                        }
                    }.frame(height:8)
                }
            }
            HStack{Text("−40");Spacer();Text("−20");Spacer();Text("−6  0")}.font(.system(size:8,design:.monospaced))
        }.foregroundStyle(Color(0xb7c9b6)).padding(9)
            .background(vertical([0x111b1e,0x243337])).clipShape(RoundedRectangle(cornerRadius:6))
            .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(Color(0x555b60),lineWidth:2))
            .shadow(color:.white,radius:0,y:1).help("左右声道 RMS · 音量调节前的电平")
    }
}
struct Instruments:View{
    @ObservedObject var radio:Radio
    @ObservedObject var monitor:Monitor
    var body:some View{
        HStack(spacing:16){
            SignalNeedle(db:monitor.db).frame(maxWidth:.infinity).frame(height:74)
            TuningKnob(radio:radio)
            LevelDisplay(monitor:monitor,playing:radio.playing).frame(maxWidth:.infinity)
        }.frame(height:84)
    }
}
struct NowLine:View{
    @ObservedObject var monitor:Monitor
    let fallback:String
    var manual=false
    var body:some View{
        let ps=monitor.ps
        let line=ps.isEmpty ? fallback:(manual ? fallback+"  ·  ":"")+"RDS · "+ps+(monitor.text.isEmpty ? "":"   "+monitor.text)
        Text(line).font(.system(size:12,weight:.semibold)).lineLimit(1).help(line)
    }
}
