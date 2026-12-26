import AppKit
import SwiftUI

@main struct Preview{
    @MainActor static func main() throws {
        let app=NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        let real = CommandLine.arguments.contains("--real")
        let db = real ? try Library(url:URL(fileURLWithPath:".build/preview.sqlite")) : try Library(memory:true)
        let radio=Radio(library:db)
        if !real {radio.prefs=Preferences()}
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:910,height:574),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
        window.appearance=NSAppearance(named:.aqua)
        let fieldCases=[("patrol",700,535),("radar",840,590),("heat",700,535)]
        let cases = real ? [("radio",910,574)] : CommandLine.arguments.contains("--field") ? fieldCases :
            [("empty",910,574),("desktop",910,574),("narrow",460,770),("settings",466,614),("mini",308,200),("schedule",730,545),("journal",730,545),("antenna",730,545),("history",730,545),("station",440,470),("map",730,545)]+fieldCases
        for (name,w,h) in cases{
            if name=="desktop"{
                let hits=[881,905,928,966,974,981,993,1021,1080].enumerated().map{i,hz in
                    Hit(hz:hz*100000,score:18,report:Reception(quality:[79,87,63,58,91,92,67,51,31][i],offsetHz:126,scatterHz:200,jitterHz:5600,pilot:i%2==1,detectedAt:Date()))
                }
                try db.merge(hits,prefs:radio.prefs)
                radio.notice="评级演示 · 测试数据"
                radio.prefs.city="北京"
                radio.prefs.current.hz=97400000
                radio.monitor.db = -36
                radio.monitor.status.left=0.19
                radio.monitor.status.right=0.12
                radio.monitor.status.stereo=0.9
                for (i,s) in db.all.enumerated(){
                    try db.record(Listening(key:s.key,band:.fm,tune:s.tuning,title:s.title("北京"),started:Date().addingTimeInterval(Double(i-10)*500),seconds:Double(i*42+13),peak:Float(-20-i)))
                }
                for i in 0..<110{
                    try db.sample(Reading(time:Date().addingTimeInterval(Double(i-110)*560),db:Float(-34+4*sin(Double(i)*0.13)),noise:-90),key:radio.currentKey)
                }
            }
            let screen:AnyView
            switch name{
            case "patrol":screen=AnyView(Explorer(radio:radio,page:"智能守听"))
            case "radar":
                radio.prefs.receiverSite=Site(31.2,121.5)
                for i in 0..<4{
                    var a=Aircraft(id:i+1,last:Date(),name:"TEST0\(i)",messages:7)
                    a.position=Site(31.2+Double(i-2)*0.58,121.5+(i%2==1 ? -0.67:0.73))
                    a.course=Double(i*70+30);a.knots=340;a.altitude=29000
                    radio.field.aircraft.append(a)
                }
                radio.field.frames=28
                screen=AnyView(Explorer(radio:radio,page:"飞机雷达"))
            case "heat":
                for hour in 0..<24{
                    var h=ActivityHour(.air,hour:ActivityHour.stamp(Date())-hour)
                    for k in 0..<22{h.seen[k]=80;h.active[k]=(hour*7+k*17+hour*k*4)%81}
                    radio.field.hours.append(h)
                }
                screen=AnyView(Explorer(radio:radio,page:"活动热图"))
            case "settings":screen=AnyView(SettingsView(radio:radio,config:radio.prefs))
            case "mini":screen=AnyView(MiniPlayer(radio:radio))
            case "station":screen=AnyView(StationEditor(radio:radio,station:radio.target))
            case "schedule","journal","antenna","history","map":
                let tabs=["map":"探索地图","schedule":"短波节目表","journal":"收听日志","antenna":"天线助手","history":"信号历史"]
                screen=AnyView(Explorer(radio:radio,page:tabs[name]!))
            default:screen=AnyView(MainView(radio:radio))
            }
            let view=NSHostingView(rootView:screen)
            window.contentView=view
            window.setContentSize(NSSize(width:w,height:h))
            view.layoutSubtreeIfNeeded()
            RunLoop.main.run(until:Date().addingTimeInterval(0.18))
            view.layoutSubtreeIfNeeded()
            guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else{fatalError()}
            view.cacheDisplay(in:view.bounds,to:rep)
            try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:".build/"+name+".png"))
            print(name,view.bounds)
        }
    }
}
