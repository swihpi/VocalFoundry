import Foundation
import AVFoundation
@main struct Protection {
 @MainActor static func main() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
    defer {try? FileManager.default.removeItem(at:dir)}
    let sample=dir.appendingPathComponent("test.wav")
    let format=AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!
    let size:AVAudioFrameCount=44100*4
    do {
      let f=try AVAudioFile(forWriting:sample,settings:format.settings)
      let b=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:size)!
      b.frameLength=size
      for i in 0..<Int(size) {
        let v=Float(0.1*sin(2*Double.pi*440*Double(i)/44100))
        for c in 0..<2 {b.floatChannelData![c][i]=v}
      }
      try f.write(from:b)
    }
    var s=Song()
    s.reading.duration=4
    s.reading.sections=[Part(name:"Intro",start:0,instrumental:true),Part(name:"Verse",start:1),Part(name:"Solo",start:2,instrumental:true),Part(name:"Chorus",start:3,locked:true)]
    for i in 0...2 {
      s.tracks[i]=Strip(name:"Test",takes:[Take(file:"test.wav",name:"Test",peaks:[])],mute:i != 2,bypass:true)
    }
    s.master.bypass=true
    let dest=dir.appendingPathComponent("mix.wav")
    try Graph.render(s,dir,dest)
    let file=try AVAudioFile(forReading:dest)
    let b=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:size)!
    try file.read(into:b)
    precondition(b.frameLength==size)
    for i in 0..<4 {
        let start=44100*i+2000
        let peak=(start..<(start+38000)).map{abs(b.floatChannelData![0][$0])}.max()!
        print("second",i,"peak",peak)
        precondition(i%2==0 ? peak<0.00001 : peak>0.08)
    }
    s.tracks[2].bypass=false;s.tracks[2].matrixRoom=true;s.tracks[2].reverb=55
    s.tracks[2].threshold = -16;s.tracks[2].expansion=1.1;s.tracks[2].decay=2.2
    let processed=dir.appendingPathComponent("room.wav")
    let room=Channel().reverb
    print("Room type",room.audioComponentDescription.componentSubType)
    try Graph.render(s,dir,processed)
    let wet=try AVAudioFile(forReading:processed)
    try wet.read(into:b)
    let tail=(89000..<94000).map{abs(b.floatChannelData![0][$0])}.max()!
    precondition(tail>0.00001 && tail<1)
    print("Custom room tail",tail)
    let omissions=WordDiff.compare("We watched the last boat leave today","We watched the last boat")
    precondition(omissions.count==2 && omissions[0].contains("leave") && omissions[1].contains("today"))
    precondition(WordDiff.compare("I’ll sing", "I'll sing!").isEmpty)
    precondition(WordDiff.compare("stay here","stay stay here").count==1)
    precondition(WordDiff.compare("stay here","stay there").count==1)
    print("PASS routing and text comparison")
 }
}
