import Foundation
import AVFoundation
@main struct Resilience {
 @MainActor static func main() throws {
    let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".vocalfoundry")
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:dir)}
    func recording(_ name:String,_ length:Int,_ gain:Float) throws ->URL {
      let url=dir.appendingPathComponent(name+".wav")
      let fmt=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
      let writer=try AVAudioFile(forWriting:url,settings:fmt.settings)
      let b=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:AVAudioFrameCount(length))!
      b.frameLength=b.frameCapacity
      for i in 0..<length {b.floatChannelData![0][i]=gain*Float(sin(Double(i)*0.04))}
      try writer.write(from:b)
      return url
    }
    let short=try recording("short",3500,.init(0.1))
    let mute=try recording("silent",44100,0)
    let guide=try recording("voice",44100,.init(0.1))
    for url in [short,mute] {
      do {try Studio.validateRecording(url);fatalError("Accepted invalid guide")} catch {}
    }
    try Studio.validateRecording(guide)
    print("PASS silent, truncated and audible capture files")
    let s=Studio()
    var sample=Song()
    sample.reading.duration=1
    sample.reading.sections=[Part(name:"A",start:0),Part(name:"B",start:0.5)]
    sample.tracks[0].takes=[Take(file:"voice.wav",name:"Input",peaks:[])]
    sample.reading.sections[1].diction=["0":Diction(word:"Test")]
    try s.validate(sample,dir)
    s.song=sample
    s.stepSection(1)
    precondition(s.cursor==0.5 && s.section==1)
    s.stepSection(1)
    precondition(s.cursor==0.5)
    s.stepSection(-1)
    precondition(s.cursor==0)
    for i in 0..<500 {s.checkpoint();s.song.seed=i}
    precondition(s.undoList.count==30)
    let recovery=dir.appendingPathComponent("Recovery.json")
    let primary=dir.appendingPathComponent("Project.json")
    try JSONEncoder().encode(sample).write(to:recovery)
    var bad=sample
    bad.reading.sections[1].start=0
    try JSONEncoder().encode(bad).write(to:primary)
    s.open(dir)
    precondition(s.song.reading.sections.last?.start==0.5 && s.error.contains("Recovered"))
    precondition(s.song.reading.sections[1].diction?["0"]?.word=="Test")
    s.save()
    let restored=try JSONDecoder().decode(Song.self,from:Data(contentsOf:recovery))
    precondition(restored.reading.sections[1].start==0.5)
    let names=try FileManager.default.contentsOfDirectory(atPath:dir.path)
    precondition(names.contains(where:{$0.hasPrefix("Damaged-")}))
    print("PASS section navigation, 500 checkpoints, recovery, diction round trip")
 }
}
