import SwiftUI
import AppKit
import Carbon.HIToolbox

@MainActor final class GlobalKeys {
    private var keys=[EventHotKeyRef]()
    private var handler:EventHandlerRef?
    weak var radio:Radio?
    func enable(_ enabled:Bool) {
        for key in keys{UnregisterEventHotKey(key)}
        keys.removeAll()
        if let handler{RemoveEventHandler(handler);self.handler=nil}
        guard enabled else{return}
        var type=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let err=InstallEventHandler(GetApplicationEventTarget(),{_,event,context in
            guard let event,let context else{return OSStatus(eventNotHandledErr)}
            var key=EventHotKeyID()
            let result=GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&key)
            guard result==noErr,key.signature==0x52414432 else{return OSStatus(eventNotHandledErr)}
            let owner=Unmanaged<GlobalKeys>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated{
                guard let radio=owner.radio,!radio.busy else{return}
                if key.id==1{radio.skip(-1)}
                if key.id==2{if radio.listening{radio.stop()}else{radio.play()}}
                if key.id==3{radio.skip(1)}
            }
            return noErr
        },1,&type,Unmanaged.passUnretained(self).toOpaque(),&handler)
        guard err==noErr else{radio?.error="无法注册全局快捷键。";return}
        for (i,code) in [kVK_LeftArrow,kVK_Space,kVK_RightArrow].enumerated(){
            var ref:EventHotKeyRef?
            let id=EventHotKeyID(signature:0x52414432,id:UInt32(i+1))
            let status=RegisterEventHotKey(UInt32(code),UInt32(cmdKey|controlKey|optionKey),id,GetApplicationEventTarget(),0,&ref)
            guard status==noErr,let ref else{
                enable(false);UserDefaults.standard.set(false,forKey:"radio.globalKeys")
                radio?.error="全局快捷键已被占用，未启用。";return
            }
            keys.append(ref)
        }
    }
}
@MainActor final class Delegate:NSObject,NSApplicationDelegate {
    weak var radio:Radio?
    let shortcuts=GlobalKeys()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{false}
    func applicationWillTerminate(_ notification:Notification){shortcuts.enable(false);radio?.stop()}
}
@main struct WaveDial:App {
    @NSApplicationDelegateAdaptor(Delegate.self) var delegate
    @StateObject private var radio:Radio
    @AppStorage("radio.globalKeys") private var global=false
    @Environment(\.openWindow) private var openWindow
    init(){
        do{let store=try Library();_radio=StateObject(wrappedValue:Radio(library:store))}
        catch{
            let alert=NSAlert()
            alert.messageText="无法打开本地台库"
            alert.informativeText=error.localizedDescription
            alert.runModal()
            exit(1)
        }
    }
    var body:some Scene{
        Window("WaveDial · 收音机",id:"radio"){
            MainView(radio:radio).onAppear{
                delegate.radio=radio;delegate.shortcuts.radio=radio
                delegate.shortcuts.enable(global)
            }
        }.defaultSize(width:910,height:574)
        .windowResizability(.contentMinSize)
        .commands{CommandMenu("调谐"){
            Button("播放或停止"){if radio.listening{radio.stop()}else{radio.play()}}.keyboardShortcut("p",modifiers:[.command,.shift]).disabled(radio.busy)
            Button("上一台"){radio.skip(-1)}.keyboardShortcut(.leftArrow,modifiers:.command).disabled(radio.busy)
            Button("下一台"){radio.skip(1)}.keyboardShortcut(.rightArrow,modifiers:.command).disabled(radio.busy)
            Toggle("全局切台与播放  ⌃⌥⌘ + ← / 空格 / →",isOn:Binding(get:{global},set:{global=$0;delegate.shortcuts.enable($0)}))
            Divider()
            Button("主窗口"){openWindow(id:"radio")}.keyboardShortcut("1")
            Button("迷你播放器"){openWindow(id:"mini")}.keyboardShortcut("2")
            Button("无线电探索"){openWindow(id:"explore")}.keyboardShortcut("3")
            Divider()
            Button("自动搜台"){radio.scan()}.keyboardShortcut("f",modifiers:[.command,.shift]).disabled(radio.busy || radio.listening)
            Button("重新检测设备"){radio.probe()}.disabled(radio.busy || radio.listening)
            Button("显示台库文件"){if let url=try? Library.defaultURL(){NSWorkspace.shared.activateFileViewerSelecting([url])}}
        }}
        Window("迷你收音机",id:"mini"){
            MiniPlayer(radio:radio).fixedSize()
        }.windowResizability(.contentSize).defaultPosition(.center)
        Window("无线电探索",id:"explore"){
            Explorer(radio:radio)
        }.defaultSize(width:840,height:590).windowResizability(.contentMinSize)
        MenuBarExtra("WaveDial",systemImage:radio.playing ? "radio.fill":"radio"){
            MiniPlayer(radio:radio,menu:true)
        }.menuBarExtraStyle(.window)
    }
}
