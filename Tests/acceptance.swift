import SwiftUI
import AVFoundation
// Explicit opt-in integration test. Runs real local synthesis and a text-only Codex brief.
@main struct Acceptance {
 @MainActor static func wait(_ s:Studio) async throws {
  while s.busy {try await Task.sleep(for:.milliseconds(150))}
  if !s.error.isEmpty {
   print("Review",s.error)
   guard s.error.contains("review flags") else {throw problem(s.error)}
   s.error=""
  }
 }
 @MainActor static func main() async throws {
  guard CommandLine.arguments.count==3 else {throw problem("Supply source MP3 and fresh test directory")}
  _=NSApplication.shared
  let s=Studio(),source=URL(fileURLWithPath:CommandLine.arguments[1]),out=URL(fileURLWithPath:CommandLine.arguments[2])
  let folder=out.appendingPathComponent("Crossing.vocalfoundry")
  let replay=ProcessInfo.processInfo.environment["VF_REPLAY"]=="YES"
  guard replay || ProcessInfo.processInfo.environment["VF_LIVE_TEST"]=="YES" else {throw problem("Set VF_LIVE_TEST=YES after approving local generation and a Codex test call.")}
  let view=NSHostingView(rootView:Workspace().environmentObject(s))
  let win=NSWindow(contentRect:NSRect(x:0,y:0,width:1450,height:1050),styleMask:[.borderless],backing:.buffered,defer:false)
  win.contentView=view
  func page(_ i:Int) async throws {
   s.page=i
   try await Task.sleep(for:.milliseconds(300))
   view.layoutSubtreeIfNeeded()
   let b=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
   view.cacheDisplay(in:view.bounds,to:b)
   try b.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("stage-\(i).png"))
  }
  if FileManager.default.fileExists(atPath:folder.appendingPathComponent("Project.json").path) {s.open(folder)}
  else {
   guard !replay else {throw problem("A replay needs a completed session.")}
   try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   s.url=folder
   let src=folder.appendingPathComponent("Original.mp3")
   try FileManager.default.copyItem(at:source,to:src)
   s.run("import",["source":src.path,"index":0]){p in
    s.song.title="Last Ferry";s.song.source="Original.mp3";s.song.reading=p.analysis!
    s.take(0,p,"Original");s.loadGraph()
   }
   try await wait(s)
  }
  if replay && (s.song.tracks[1].takes.count<3 || s.song.reading.sections[1].lyrics.isEmpty) {throw problem("Incomplete replay session")}
  guard s.song.reading.bpm==92,s.song.reading.sections.count==8,!s.song.reading.chords.isEmpty else {throw problem("Unexpected map")}
  for i in [5,7] {s.song.reading.sections[i].instrumental=true}
  s.song.reading.sections[5].name="Solo"
  try await page(0)
  print("Map",s.song.reading.key,s.song.reading.bpm)
  s.song.brief="A ferry operator remembers the last crossing before the bridge opened. Write intimate first person lyrics. Use four short lines of six to eight syllables per verse and one repeating four-line chorus. Keep the same chorus each time."
  if s.song.reading.sections[1].lyrics.isEmpty {
   let context:[String:Any]=["request":s.song.brief+" Write sections 1,2,3,4,6 only. Explain the musical structure in answer. No actions or operation.","bpm":92,"key":s.song.reading.key,"chords":s.dict(s.song.reading.chords),"sections":s.song.reading.sections.enumerated().map{["index":$0.offset,"name":$0.element.name,"start":$0.element.start] as [String:Any]}]
   s.run("assistant",["codex":s.path("codex"),"context":context]){p in s.reply=p;s.song.summary=p.answer ?? ""}
   try await wait(s)
   guard let reply=s.reply,reply.operation==nil,(reply.actions ?? []).isEmpty else {throw problem("Expected lyrics only")}
   s.accept();s.save()
  }
  guard [1,2,3,4,6].allSatisfy({!s.song.reading.sections[$0].lyrics.isEmpty}) else {throw problem("Missing sections")}
  try await page(1)
  s.song.profiles[0]=Profile();s.role="A";s.section=1;s.channel=1
  try await page(2)
  print("Writing and casting ready")
  if s.song.tracks[1].takes.isEmpty {
    s.scope="Section";s.cursor=s.start;s.song.seed=124;s.song.strength=0.52;s.song.profiles[0].details="immediate singing, expressive clear sustained solo vocal, upfront"
    s.process("generate");try await wait(s);s.save();print("Audition complete")
  }
  if s.song.tracks[1].takes.count==1 {
   s.scope="Full song";s.song.seed=47;s.song.strength=0.66;s.process("generate");try await wait(s)
   s.song.tracks[1].active=1;s.save();print("Full performance",s.song.warnings)
  }
  s.scope="Full song"
  if s.song.tracks[2].takes.isEmpty {s.process("harmony");try await wait(s)}
  guard FileManager.default.contentsEqual(atPath:source.path,andPath:folder.appendingPathComponent("Original.mp3").path) else {throw problem("Source mismatch")}
  s.song.tracks[0].volume = -4;s.song.tracks[1].volume = -1;s.song.tracks[2].volume = -13
  s.song.tracks[1].mid=1.5;s.song.tracks[1].chorus=3;s.song.tracks[1].reverb=7
  s.channel=1;s.process("review");try await wait(s)
  print("Pitch review",s.song.warnings.count)
  for i in [2,4,6]{s.song.reading.sections[i].locked=true}
  s.scope="Section";s.section=1
  if s.song.tracks[1].takes.count==2 {s.process("generate");try await wait(s)}
  s.match(1);try await wait(s)
  guard s.matched.count>=3 else {throw problem("Level match")}
  try await page(3)
  s.song.tracks[1].active=2;s.loudness = -14;s.cursor=20.87;s.loadGraph();s.save()
  try await page(4)
  s.run("dry",["source":s.song.tracks[1].file,"index":1,"output":out.appendingPathComponent("Lead.wav").path,"silence":s.song.silence]){_ in}
  try await wait(s)
  for ext in ["mp3","wav"] {
   s.render(out.appendingPathComponent("Mix."+ext));try await wait(s);print(ext,s.report)
  }
  s.save();let files=s.song.tracks.map(\.file);s.open(folder)
  guard s.song.tracks.map(\.file)==files,s.song.tracks[1].mid==1.5,s.song.reading.sections[2].locked,s.cursor==20.87 else {throw problem("State mismatch")}
  print("PASS",folder.path)
 }
}
