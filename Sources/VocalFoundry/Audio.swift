import AVFoundation
import Accelerate
import AudioToolbox

let rate = 44100.0
final class Meter: @unchecked Sendable {
  private let lock = NSLock()
  private var rms: Float = 0
  func level() -> Double {
    lock.lock()
    defer { lock.unlock() }
    return Double(rms)
  }
  private var value: Float = 0
  private var samples = [Float](repeating: 0, count: 1024)
  private let fft = vDSP.DFT(
    count: 1024, direction: .forward, transformType: .complexComplex, ofType: Float.self)
  func bins() -> [Float] {
    guard let fft else { return [] }
    lock.lock()
    var frame = [Float](repeating: 0, count: 1024)
    frame.withUnsafeMutableBufferPointer { buf in
      samples.withUnsafeBufferPointer { p in
        buf.baseAddress!.update(from: p.baseAddress!, count: 1024)
      }
    }
    lock.unlock()
    let win: [Float] = vDSP.window(
      ofType: Float.self, usingSequence: .hanningDenormalized, count: 1024, isHalfWindow: false)
    let pair = fft.transform(
      inputReal: vDSP.multiply(frame, win), inputImaginary: [Float](repeating: 0, count: 1024))
    var values = [Float](repeating: 0, count: 72)
    for i in 1..<465 {
      let idx = min(71, max(0, Int(log10(Double(i) * 43.066 / 20) * 24)))
      let amp = hypotf(pair.real[i], pair.imaginary[i]) / 256
      values[idx] = max(values[idx], min(1, 1 + log10f(max(0.00001, amp)) / 4))
    }
    return values
  }
  func read() -> Double {
    lock.lock()
    defer { lock.unlock() }
    return Double(value)
  }
  func ingest(_ b: AVAudioPCMBuffer) {
    guard let data = b.floatChannelData, b.frameLength > 0 else { return }
    var energy: Float = 0
    var peak: Float = 0
    for i in 0..<Int(b.format.channelCount) {
      var v: Float = 0
      vDSP_maxmgv(data[i], 1, &v, vDSP_Length(b.frameLength))
      peak = max(v, peak)
      vDSP_measqv(data[i], 1, &v, vDSP_Length(b.frameLength))
      energy += v
    }
    if lock.try() {
      if b.frameLength >= 1024 {
        samples.withUnsafeMutableBufferPointer {
          $0.baseAddress!.update(from: data[0], count: 1024)
        }
      }
      rms = sqrt(energy / Float(b.format.channelCount))
      value = max(value * 0.79, peak)
      lock.unlock()
    }
  }
}
private func effect(_ subtype: OSType) -> AVAudioUnitEffect {
  AVAudioUnitEffect(
    audioComponentDescription: AudioComponentDescription(
      componentType: kAudioUnitType_Effect, componentSubType: subtype,
      componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
  )
}
final class Channel {
  let player = AVAudioPlayerNode(), input = AVAudioMixerNode(), output = AVAudioMixerNode(),
    eq = AVAudioUnitEQ(numberOfBands: 6), reverb = AVAudioUnitReverb(), delay = AVAudioUnitDelay(),
    chorus = AVAudioUnitDelay(), compressor = effect(kAudioUnitSubType_DynamicsProcessor),
    meter = Meter()
  let early = AVAudioUnitDelay(), late = AVAudioUnitDelay()
  var file: AVAudioFile?
  var insert: AVAudioUnit?
  var oldRoom = -1
  static let rooms: [AVAudioUnitReverbPreset] = [
    .smallRoom, .mediumRoom, .largeRoom, .plate, .mediumHall, .largeHall, .cathedral,
  ]
  func attach(_ eng: AVAudioEngine, format: AVAudioFormat, master: Bool, live: Bool) {
    let chain: [AVAudioNode] =
      (master ? [] : [player as AVAudioNode]) + [
        input, eq, compressor, chorus, delay, early, late, reverb,
      ]
      + [insert, output].compactMap { $0 }
    for n in chain { eng.attach(n) }
    for (l, r) in zip(chain, chain.dropFirst()) { eng.connect(l, to: r, format: format) }
    if live {
      output.installTap(onBus: 0, bufferSize: 1024, format: format) { [meter] b, _ in
        meter.ingest(b)
      }
    }
  }
  func set(_ strip: Strip, silent: Bool) {
    output.outputVolume = silent ? 0 : Float(pow(10, strip.volume / 20))
    output.pan = Float(strip.pan)
    if let insert {
      insert.auAudioUnit.shouldBypassEffect = strip.bypass
      for (key, value) in strip.insert?.values ?? [:] {
        if let address = UInt64(key),
          let p = insert.auAudioUnit.parameterTree?.parameter(withAddress: address)
        {
          p.value = min(p.maxValue, max(p.minValue, value))
        }
      }
    }
    let types: [AVAudioUnitEQFilterType] = [
      .highPass, .lowShelf, .parametric, .highShelf, .parametric, .lowPass,
    ]
    for (i, b) in eq.bands.enumerated() {
      b.filterType = types[i]
      b.frequency = Float(
        [strip.cut, 160, strip.frequency, 8200, strip.bellHz ?? 3500, strip.lowPass ?? 20000][i])
      b.gain = Float([0, strip.low, strip.mid, strip.high, strip.bellDB ?? 0, 0][i])
      b.bandwidth = Float(1 / max(0.1, i == 4 ? (strip.bellQ ?? 1) : strip.q))
      b.bypass =
        strip.bypass || strip.disabledEffects?.contains("EQ") == true || (i == 0 && strip.cut <= 20)
        || (i == 5 && (strip.lowPass ?? 20000) >= 20000)
        || strip.disabledBands?.contains(i) == true
    }
    if oldRoom != strip.room {
      reverb.loadFactoryPreset(Self.rooms[strip.room])
      oldRoom = strip.room
    }
    let disabled = strip.disabledEffects ?? []
    // Keep factory room presets intact. Two filtered reflection taps supply
    // controllable early energy and a feedback decay before the room.
    let enabled =
      strip.matrixRoom == true && !strip.bypass && !disabled.contains("Reverb") && strip.reverb > 0
    early.bypass = !enabled
    late.bypass = !enabled
    if enabled {
      let time = min(10, max(0.4, strip.decay ?? 2.4))
      early.delayTime = min(0.03, max(0.001, (strip.preDelay ?? 16) / 1000))
      late.delayTime = min(0.10, max(0.03, (strip.reflectionTime ?? 55) / 1000))
      let cutoff = Float(17000 - 15500 * min(1, max(0, strip.damping ?? 0.5)))
      early.lowPassCutoff = cutoff
      late.lowPassCutoff = cutoff
      early.feedback = 0
      late.feedback = Float(min(94, 100 * pow(0.001, late.delayTime / time)))
      early.wetDryMix = Float(strip.reverb * 0.25)
      late.wetDryMix = Float(strip.reverb * min(1, max(0, strip.density ?? 0.8)) * 0.3)
    }
    reverb.wetDryMix = Float(strip.reverb)
    delay.wetDryMix = Float(strip.delay)
    delay.delayTime = strip.delayTime / 1000
    delay.feedback = Float(strip.feedback)
    chorus.delayTime = strip.depth / 1000
    delay.lowPassCutoff = Float(strip.echoCut ?? 15000)
    chorus.feedback = Float(strip.chorusFeedback ?? 4)
    chorus.wetDryMix = Float(strip.chorus)
    let dynamics: [(Int, Double)] = [
      (0, strip.threshold), (4, strip.attack / 1000), (5, strip.release / 1000),
      (6, strip.makeup ?? 0), (1, strip.headroom ?? 5), (2, strip.expansion ?? 1),
      (3, strip.gateThreshold ?? -60),
    ]
    for (key, v) in dynamics {
      AudioUnitSetParameter(
        compressor.audioUnit, AudioUnitParameterID(key), kAudioUnitScope_Global, 0, Float(v), 0)
    }
    compressor.bypass =
      strip.bypass || disabled.contains("Dynamics")
      || (strip.threshold == 0 && (strip.expansion ?? 1) <= 1)
    delay.bypass = strip.bypass || disabled.contains("Delay") || strip.delay == 0
    reverb.bypass = strip.bypass || disabled.contains("Reverb") || strip.reverb == 0
    chorus.bypass = strip.bypass || disabled.contains("Chorus") || strip.chorus == 0
  }
}
final class Graph {
  let engine = AVAudioEngine(), channels = (0..<4).map { _ in Channel() }, master = Channel(),
    limiter = effect(kAudioUnitSubType_PeakLimiter)
  let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
  var silence = [[[Int]]]()
  var origin = 0.0
  var active = false
  let rack: Rack
  init(_ song: Song, _ dir: URL, live: Bool, rack: Rack = Rack()) throws {
    self.rack = rack
    for (idx, c) in (channels + [master]).enumerated() { c.insert = rack.units[idx] }
    master.attach(engine, format: format, master: true, live: live)
    for (i, c) in channels.enumerated() {
      c.attach(engine, format: format, master: false, live: live)
      engine.connect(
        c.output, to: master.input, fromBus: 0, toBus: AVAudioNodeBus(i), format: format)
      let f = song.tracks[i].file
      if !f.isEmpty { c.file = try AVAudioFile(forReading: dir.appendingPathComponent(f)) }
    }
    engine.attach(limiter)
    engine.connect(master.output, to: limiter, format: format)
    engine.connect(limiter, to: engine.mainMixerNode, format: format)
    if !live {
      try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    }
    apply(song)
  }
  func apply(_ song: Song) {
    silence = song.silence
    let any = song.tracks.contains { $0.solo }
    for (c, t) in zip(channels, song.tracks) { c.set(t, silent: t.mute || (any && !t.solo)) }
    master.set(song.master, silent: song.master.mute)
    limiter.bypass = song.master.bypass
  }
  func play(_ position: Double) throws {
    stop()
    origin = position
    let start = Int64((position * rate).rounded())
    for (i, c) in channels.enumerated() {
      guard let f = c.file, f.length > start else { continue }
      var head = start
      for gap in silence[i] + [[Int(f.length), Int(f.length)]] {
        let until = min(Int64(gap[0]), f.length)
        if until > head {
          c.player.scheduleSegment(
            f, startingFrame: head, frameCount: AVAudioFrameCount(clamping: until - head),
            at: AVAudioTime(sampleTime: head - start, atRate: rate))
        }
        head = max(head, Int64(gap[1]))
      }
    }
    try engine.start()
    let time: AVAudioTime? =
      engine.isInManualRenderingMode
      ? nil : AVAudioTime(hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.065))
    for c in channels where c.file != nil { c.player.play(at: time) }
    active = true
  }
  var time: Double {
    let p = channels[0].player
    guard let n = p.lastRenderTime, let t = p.playerTime(forNodeTime: n) else { return origin }
    return origin + Double(t.sampleTime) / t.sampleRate
  }
  func stop() {
    for c in channels { c.player.stop() }
    engine.stop()
    engine.reset()
    active = false
  }
  func modulate(_ song: Song, _ t: Double) {
    let solo = song.tracks.contains { $0.solo }
    for (c, p) in zip(channels + [master], song.tracks + [song.master]) {
      if p.chorus > 0 {
        c.chorus.delayTime =
          (p.depth + 1.6 * sin(2 * Double.pi * t * (p.chorusRate ?? 0.65))) / 1000
      }
      if let a = p.automation, !a.isEmpty {
        let (vol, pan) = p.value(at: t)
        c.output.outputVolume =
          (p.mute || (c !== master && solo && !p.solo)) ? 0 : Float(pow(10, min(vol, 6) / 20))
        c.output.pan = Float(min(1, max(-1, pan)))
      }
    }
  }
  static func render(_ song: Song, _ dir: URL, _ out: URL, rack: Rack = Rack()) throws {
    let graph = try Graph(song, dir, live: false, rack: rack)
    let eng = graph.engine
    let buf = AVAudioPCMBuffer(pcmFormat: graph.format, frameCapacity: 4096)!
    let f = try AVAudioFile(forWriting: out, settings: graph.format.settings)
    try graph.play(0)
    defer { graph.stop() }
    let total = Int64((song.duration * rate).rounded())
    var stalls = 0
    while eng.manualRenderingSampleTime < total {
      try Task.checkCancellation()
      graph.modulate(song, Double(eng.manualRenderingSampleTime) / rate)
      let n = AVAudioFrameCount(min(1024, total - eng.manualRenderingSampleTime))
      let status = try eng.renderOffline(n, to: buf)
      if status == .success && buf.frameLength > 0 {
        try f.write(from: buf)
        stalls = 0
      } else {
        stalls += 1
        if stalls > 20 || status == .error { throw problem("Unable to render audio") }
      }
    }
  }
}
