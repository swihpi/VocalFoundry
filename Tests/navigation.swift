import SwiftUI
@main struct Navigation {
 @MainActor static func main() throws {
    _=NSApplication.shared
    let s=Studio()
    var demo=Song()
    demo.reading.duration=45
    demo.reading.sections=[Part(name:"Intro",start:0,instrumental:true),Part(name:"Verse",start:5,lyrics:"One two three"),Part(name:"Chorus",start:25,lyrics:"Here we go")]
    s.song=demo
    let size=NSSize(width:1450,height:1050)
    let view=NSHostingView(rootView:Workspace().environmentObject(s))
    let win=NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.borderless],backing:.buffered,defer:false)
    win.contentView=view
    win.orderFrontRegardless()
    win.makeKey()
    defer {win.orderOut(nil)}
    view.frame=NSRect(origin:.zero,size:size)
    func settle() {
      RunLoop.current.run(until:Date().addingTimeInterval(0.35))
      view.layoutSubtreeIfNeeded()
    }
    settle()
    for i in [1,2,3,4,0] {
      let pt=NSPoint(x:(Double(i)+0.5)*size.width/5,y:size.height-80)
      for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
        let event=NSEvent.mouseEvent(with:type,location:pt,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        win.sendEvent(event)
        RunLoop.current.run(until:Date().addingTimeInterval(0.08))
      }
      settle()
      guard s.page==i else { print("FAIL requested",i,"actual",s.page); exit(1) }
      print("PASS navigate",i)
    }
 }
}
