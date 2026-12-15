import SwiftUI
@main struct LayoutCheck {
 @MainActor static func main() throws {
    _=NSApplication.shared
    let s=Studio(),root=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    var demo=Song()
    demo.title="Last Ferry"
    demo.brief="A ferry operator remembers the last crossing before the bridge opened. Keep the verses intimate. Let the chorus open out over the water."
    demo.mood="Bittersweet, quietly hopeful"
    demo.genre="Indie folk with electric piano"
    demo.reading.bpm=96
    demo.reading.duration=140
    demo.reading.key="D major"
    let verse="I kept a roll of tickets in my coat\nThe blue came off and stained my hands"
    let chorus="One last light across the water\nOne last bell before the bridge"
    demo.reading.sections=[Part(name:"Intro",start:0,instrumental:true),Part(name:"Verse 1",start:10,lyrics:verse),Part(name:"Chorus",start:30,lyrics:chorus),Part(name:"Verse 2",start:50,lyrics:"By June the gulls had claimed the landing\nThe timetable was curling at the edge"),Part(name:"Chorus",start:70,lyrics:chorus),Part(name:"Solo",start:90,instrumental:true),Part(name:"Chorus",start:110,lyrics:chorus),Part(name:"Outro",start:130,instrumental:true)]
    demo.reading.chords=(0..<28).map{Chord(time:Double($0)*5,name:["D","A","Bm","G"][$0%4])}
    for track in 0...2 {
      var values=[Double]()
      for i in 0..<1400 {
        let t=Double(i)/10
        let sing=(10..<90).contains(t) || (110..<130).contains(t)
        let backing=(30..<50).contains(t) || (70..<90).contains(t) || (110..<130).contains(t)
        let level=0.36+0.19*sin(t*3.1)+0.13*sin(t*21.2+Double(track))
        let amp=track==0 ? 0.18+level*0.7 : ((track==1 ? sing : backing) ? level*abs(sin(t*1.25)) : 0)
        values.append(amp)
      }
      demo.tracks[track].takes=[Take(file:"demo-\(track).wav",name:"Take 1",peaks:values)]
    }
    s.song=demo
    s.section=1
    s.cursor=10
    for page in 0...6 {
      let small=NSSize(width:page==6 ? 1080:1450,height:page==6 ? 705:1050)
      s.page=min(4,page);s.assistant=page>=5
      let view=NSHostingView(rootView:Workspace().environmentObject(s).environment(\.colorScheme,page==5 ? .light:.dark))
      let win=NSWindow(contentRect:NSRect(origin:.zero,size:small),styleMask:[.borderless],backing:.buffered,defer:false)
      win.contentView=view
      win.appearance=NSAppearance(named:page==5 ? .aqua:.darkAqua)
      view.frame=NSRect(origin:.zero,size:small)
      RunLoop.current.run(until:Date().addingTimeInterval(0.18))
      view.layoutSubtreeIfNeeded()
      let b=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
      view.cacheDisplay(in:view.bounds,to:b)
      try b.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("Tests/Live/page-\(page).png"))
      precondition(view.bounds.width <= small.width && view.bounds.height <= small.height)
      print(page,view.bounds)
      win.orderOut(nil)
    }
 }
}
