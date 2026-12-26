import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StationBadge:View{
    let station:Station
    let city:String
    var body:some View{
        let symbol=station.badge ?? station.match(city)?.icon ?? "antenna.radiowaves.left.and.right"
        let shape=RoundedRectangle(cornerRadius:7)
        ZStack{
            if let data=station.artwork,let icon=NSImage(data:data) {
                Image(nsImage:icon).resizable().scaledToFill()
            }else{
                shape.fill(gloss(station.favorite ? [0xf5d87c,0xd9a230,0xc68218,0xd6952c]:[0x9eb7d5,0x6a8bb0,0x507299,0x3e628b]))
                Image(systemName:symbol).font(.system(size:15,weight:.semibold)).foregroundStyle(.white).shadow(radius:1,y:-1)
            }
        }.frame(width:32,height:32).clipShape(shape).overlay(shape.strokeBorder(.black.opacity(0.24)))
         .overlay(alignment:.bottomTrailing){
             if station.favorite{Image(systemName:"star.fill").font(.system(size:11)).foregroundStyle(.yellow).shadow(color:.black,radius:1).offset(x:3,y:2)}
         }
    }
}
struct StationEditor:View{
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var radio:Radio
    @State var station:Station
    @State private var lat=""
    @State private var lon=""
    @State private var message=""
    private func choose(){
        let picker=NSOpenPanel();picker.allowedContentTypes=[.png,.jpeg,.heic]
        guard picker.runModal() == .OK,let url=picker.url else{return}
        let options=[kCGImageSourceThumbnailMaxPixelSize:128,kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary
        guard let src=CGImageSourceCreateWithURL(url as CFURL,nil),let cg=CGImageSourceCreateThumbnailAtIndex(src,0,options) else{message="无法读取图片";return}
        station.artwork=NSBitmapImageRep(cgImage:cg).representation(using:.png,properties:[:])
    }
    private func save(){
        let site=Site(lat,lon)
        guard (lat.isEmpty && lon.isEmpty) || site != nil else{message="请填写有效的经纬度，或同时留空。";return}
        station.transmitter=site
        station.name=String(station.name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(64))
        do{try radio.library.save(station);radio.objectWillChange.send();dismiss()}catch{message=error.localizedDescription}
    }
    var body:some View{
        VStack(spacing:0){
            HStack{Button("取消"){dismiss()};Spacer();Text("编辑电台").bold().foregroundStyle(.white);Spacer()
                Button("保存"){save()}.buttonStyle(Key(kind:.primary)).keyboardShortcut(.defaultAction)
            }.buttonStyle(Key()).padding(12).background(ChromeBar())
            Form{
                Section("电台资料"){
                    HStack{StationBadge(station:station,city:radio.prefs.city);TextField("名称",text:$station.name,prompt:Text("留空使用识别结果"))}
                    if let rds=station.rds{Text("RDS · "+rds)}
                    if let hint=station.match(radio.prefs.city),let url=URL(string:hint.source){Link(hint.city+"频率参考 · "+hint.name,destination:url)}
                    HStack{
                        ForEach(["antenna.radiowaves.left.and.right","newspaper.fill","music.note","car.fill","mic.fill","globe.asia.australia.fill"],id:\.self){s in
                            Button{station.badge=s;station.artwork=nil}label:{Image(systemName:s).frame(width:19)}
                        }
                        Spacer();Button("选图片"){choose()}
                    }
                    Button("恢复默认台标"){station.artwork=nil;station.badge=nil}
                }
                Section("已确认的发射地 · 十进制度"){
                    TextField("纬度",text:$lat,prompt:Text("−90 至 90"))
                    TextField("经度",text:$lon,prompt:Text("−180 至 180"))
                    Text("仅在知道发射地点时填写。南纬和西经用负数。").font(.caption)
                }
                if !message.isEmpty{Text(message).foregroundStyle(.red)}
            }.formStyle(.grouped).scrollContentBackground(.hidden).background(Stripes())
        }.frame(width:440,height:470).preferredColorScheme(.light)
        .onAppear{if let site=station.transmitter{lat=String(site.lat);lon=String(site.lon)}}
    }
}
struct MiniPlayer:View{
    @ObservedObject var radio:Radio
    @Environment(\.openWindow) private var openWindow
    var menu=false
    var body:some View{
        VStack(spacing:0){
            HStack{
                Button{openWindow(id:"radio");NSApp.activate(ignoringOtherApps:true)}label:{Image(systemName:"macwindow")}.help("打开主窗口")
                Spacer();Text("收音机").font(.headline).foregroundStyle(.white);Spacer()
                Button{radio.toggleFavorite()}label:{Image(systemName:radio.selected?.favorite==true ? "star.fill":"star")}.disabled(radio.busy)
            }.buttonStyle(Key(compact:true)).padding(8).background(ChromeBar())
            VStack(spacing:4){
                HStack{Text(radio.band.id);Spacer();Meter(monitor:radio.monitor,showAFC:false);Spacer();Text(radio.tune.mode.rawValue)}.font(.caption.bold())
                Text(radio.frequency).font(.system(size:30,weight:.bold,design:.rounded)).monospacedDigit().lineLimit(1)
                NowLine(monitor:radio.monitor,fallback:radio.live != nil || radio.title.isEmpty ? radio.notice:radio.title,manual:!radio.target.name.isEmpty)
            }.padding(9).frame(maxWidth:.infinity).foregroundStyle(lcd).background(vertical([0xa6b68d,0xe1edc6,0xbacb9a]),in:RoundedRectangle(cornerRadius:8))
             .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Color(0x4f5457),lineWidth:2)).padding(10)
            HStack(spacing:7){
                Button{radio.skip(-1)}label:{Image(systemName:"backward.end.fill")}.disabled(radio.rows.isEmpty || radio.busy)
                Button{if radio.live != nil{radio.finishLive()}else if radio.listening{radio.stop()}else{radio.play()}}label:{Image(systemName:radio.listening || radio.live != nil ? "stop.fill":"play.fill")}.buttonStyle(Key(kind:.primary))
                Button{radio.skip(1)}label:{Image(systemName:"forward.end.fill")}.disabled(radio.rows.isEmpty || radio.busy)
                DialSlider(fraction:Binding(get:{Double(radio.prefs.volume)},set:{radio.volume(Float($0))}),label:"音量")
            }.buttonStyle(Key()).disabled(radio.progress != nil).padding(.horizontal,10).padding(.bottom,10)
            if let error=radio.error{Text(error).font(.caption).padding(6)}
            if menu{
                HStack{Button("迷你窗口"){openWindow(id:"mini");NSApp.activate(ignoringOtherApps:true)};Spacer()
                    Button("退出收音机"){radio.stop();NSApp.terminate(nil)}
                }.buttonStyle(Key(compact:true)).padding(8).background(ChromeBar())
            }
        }.frame(width:308).background(BrushedMetal()).preferredColorScheme(.light).foregroundStyle(ink)
    }
}
