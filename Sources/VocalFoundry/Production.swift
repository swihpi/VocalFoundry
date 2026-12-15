import AVFoundation
import SwiftUI

struct PitchFrame: Codable { var time: Double, pitch: Double }
struct Pulse: Codable { var time: Double, bpm: Double, confidence: Double }

extension Studio {
  func bestCandidate(_ track: Int, after start: Int) -> Int? {
    let list = song.tracks[track].takes
    return list.indices.filter { $0 >= start && (list[$0].flags ?? []).isEmpty }.min {
      (list[$0].analysisCost ?? .infinity) < (list[$1].analysisCost ?? .infinity)
    }
  }
  func match(_ c: Int) {
    let takes = song.tracks[c].takes
    let ids = takes.map(\.id)
    run("match", ["files": takes.map(\.file), "begin": limits.0, "end": limits.1]) { p in
      guard let gains = p.gains, gains.count == ids.count else { return }
      self.matched = Dictionary(uniqueKeysWithValues: zip(ids, gains))
      self.status = p.answer ?? "Monitor levels matched"
    }
  }
  func balance() {
    run("balance", ["files": song.tracks.map(\.file)]) { r in
      self.assistant = true
      self.reply = r
    }
  }
  func backing() {
    var parts = song.reading.sections
    for i in parts.indices {
      let p = parts[i]
      let text = (p.response ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let enabled =
        p.harmony != "Off"
        && (!text.isEmpty || p.harmony != "Auto" || p.name.lowercased().contains("chorus"))
      parts[i].instrumental = p.instrumental || !enabled
      parts[i].singer = role
      parts[i].lyrics =
        text.isEmpty ? (backingStyle == "Sustained vowels" ? "Ooh, ahh\nOoh, ahh" : p.lyrics) : text
    }
    let tags =
      song.genre + ", " + song.profiles[role == "A" ? 0 : 1].tags + ", " + backingStyle
      + ", backing vocals only, clear response phrases"
    process(
      "generate",
      [
        "independentBacking": true, "sections": dict(parts), "tags": tags, "guide": "",
        "notes": [Int](),
      ])
  }
  func layerMix() {
    let layers: [[String: Any]] = song.tracks[2].takes.compactMap { t in
      guard let gain = t.layerGain else { return nil }
      return ["file": t.file, "db": gain, "pan": t.layerPan ?? 0]
    }
    process("stack", ["layers": layers])
  }
  func exportLayer(_ t: Take) {
    if let out = destination(t.name + ".wav") {
      run("dry", ["source": t.file, "index": 2, "output": out.path, "silence": song.silence]) { _ in
        self.status = "Layer saved"
      }
    }
  }
}

struct BackingEditor: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    DisclosureGroup("Independent backing vocals and layers") {
      HStack {
        Options("Voice", $s.role, ["A", "B"]).frame(width: 125)
        Options(
          "Delivery", $s.backingStyle,
          [
            "Natural response", "Sustained vowels", "Whispered harmony", "Gospel choir",
            "Final chorus lift", "Unison double",
          ]
        ).frame(width: 255)
        Button("Generate backing take") { s.backing() }.disabled(s.busy)
        Button("Blend selected layers") { s.layerMix() }.disabled(
          s.busy || !s.song.tracks[2].takes.contains { $0.layerGain != nil })
        Button("Harmony MIDI") { s.process("harmonyMidi") }.disabled(
          s.busy || s.song.tracks[2].file.isEmpty)
      }
      Text(
        "Write responses for individual sections. Auto uses the lead chorus where no response is entered. Off silences backing. A new performance can change singer identity."
      ).font(.caption)
      ForEach(s.song.reading.sections.indices, id: \.self) { i in
        let p = s.song.reading.sections[i]
        if !p.instrumental && p.harmony != "Off" {
          HStack {
            Text(p.name).frame(width: 112, alignment: .leading)
            TextField(
              "Backing words",
              text: Binding(
                get: { p.response ?? "" }, set: { s.song.reading.sections[i].response = $0 }),
              axis: .vertical
            ).disabled(p.locked || p.lyricsLocked == true)
          }
        }
      }
      ForEach(s.song.tracks[2].takes.indices, id: \.self) { i in
        let t = s.song.tracks[2].takes[i]
        HStack {
          Toggle(
            t.name,
            isOn: Binding(
              get: { t.layerGain != nil },
              set: { s.song.tracks[2].takes[i].layerGain = $0 ? -6 : nil })
          ).frame(width: 200)
          if let gain = t.layerGain {
            Slider(
              value: Binding(get: { gain }, set: { s.song.tracks[2].takes[i].layerGain = $0 }),
              in: -36...6)
            Text("\(gain,specifier:"%.1f") dB")
            Knob(
              label: "Pan",
              value: Binding(
                get: { t.layerPan ?? 0 }, set: { s.song.tracks[2].takes[i].layerPan = $0 }),
              range: -1...1)
          }
          Spacer()
          Button("Save layer") { s.exportLayer(t) }
        }
      }
    }
  }
}

struct PerformanceProtection: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    DisclosureGroup("Performance protection and comping") {
      HStack {
        ForEach(1...3, id: \.self) { i in
          Toggle(
            s.song.tracks[i].name,
            isOn: Binding(
              get: { s.song.protectTracks?.contains(i) == true },
              set: { on in
                var tracks = Set(s.song.protectTracks ?? [])
                if on { tracks.insert(i) } else { tracks.remove(i) }
                s.song.protectTracks = Array(tracks)
              }))
        }
        Button("Protect range") {
          s.song.protectedRanges = (s.song.protectedRanges ?? []) + [[s.limits.0, s.limits.1]]
        }
        Text("Crossfade")
        Slider(value: $s.fade, in: 0.001...0.25).frame(width: 110)
        Text("\(Int(s.fade*1000)) ms")
      }
      ForEach((s.song.protectedRanges ?? []).indices, id: \.self) { i in
        if let range = s.song.protectedRanges?[i], range.count == 2 {
          HStack {
            Label(stamp(range[0]) + " – " + stamp(range[1]), systemImage: "lock")
            Button("Unlock") { s.song.protectedRanges?.remove(at: i) }
          }
        }
      }
      Text(
        "Locks preserve audio in new edits. Switching complete takes or snapshots selects a different version."
      ).font(.caption)
    }
  }
}

struct PreviewImport: View {
  let file: URL
  @EnvironmentObject var s: Studio
  @State private var player: AVAudioPlayer?
  @State private var failure = ""
  @State private var position = 0.0
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Import instrumental").font(.title2.bold())
      Text(file.lastPathComponent).textSelection(.enabled)
      if let player {
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        Text(
          "\(stamp(player.duration)) · \(Int(player.format.sampleRate)) Hz · \(player.numberOfChannels) channels · "
            + ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        HStack {
          Button("Play / pause") { if player.isPlaying { player.pause() } else { player.play() } }
          Slider(
            value: Binding(
              get: { position },
              set: {
                position = $0
                player.currentTime = $0
              }), in: 0...max(0.01, player.duration))
          Text(stamp(position)).monospacedDigit()
        }
      } else if !failure.isEmpty {
        Text("Quick preview unavailable. The import decoder can still try this file.")
          .foregroundStyle(.orange)
      }
      HStack {
        Button("Cancel") {
          player?.stop()
          s.pendingAudio = nil
        }.keyboardShortcut(.cancelAction)
        Spacer()
        Button("Copy and analyse") {
          player?.stop()
          s.pendingAudio = nil
          Task { @MainActor in
            await Task.yield()
            s.add(file, 0, confirmed: true)
          }
        }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 540)
      .onAppear {
        do { player = try AVAudioPlayer(contentsOf: file) } catch {
          failure = error.localizedDescription
        }
      }
      .onReceive(Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()) { _ in
        if let player, player.isPlaying { position = player.currentTime }
      }
      .onDisappear { player?.stop() }
  }
}

struct WorkspaceTools: View {
  @EnvironmentObject var s: Studio
  @Environment(\.openWindow) private var open
  var body: some View {
    Menu {
      Button("Guided workflow") {
        s.mode = false
        s.compactMixer = false
        s.page = 0
      }
      Button("Studio workspace") {
        s.mode = true
        s.compactMixer = false
        s.page = 4
      }
      Divider()
      Button("Timeline window") { open(id: "timeline") }
      Button("Mixer window") { open(id: "console") }
      Button("Channel effects window") { open(id: "effects") }
      Button("Check runtime dependencies") {
        s.run("preflight", ["comfy": s.path("comfy"), "separator": s.path("separator")]) { r in
          let a = NSAlert()
          a.messageText = "Runtime status"
          a.informativeText = r.answer ?? ""
          a.runModal()
        }
      }
      Button("Project storage") { s.storageReport() }
      Button("Move unreferenced media to Trash…") { s.storageReport(clean: true) }
      Button("Portable ZIP…") { s.archive() }
      ShareLink(item: s.dir) { Text("Share project…") }
    } label: {
      Label(s.mode ? "Studio" : "Guided", systemImage: "rectangle.split.3x1")
    }
    .fixedSize().disabled(s.url == nil || s.busy || s.recording)
  }
}

extension Studio {
  func archive() {
    guard let url, let out = destination(song.title + ".zip"),
      out.pathExtension.lowercased() == "zip"
    else { return }
    save()
    run("archive", ["output": out.path, "project": url.lastPathComponent]) { _ in
      self.status = "Project archive saved"
    }
  }
  func storageReport(clean: Bool = false) {
    guard let url, !busy, !recording else { return }
    do {
      let fm = FileManager.default
      let files = try fm.contentsOfDirectory(
        at: url, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey])
      var states = [song] + undoList + redoList
      for f in files
      where f.pathExtension == "json"
        && (f.lastPathComponent.hasPrefix("Snapshot-")
          || ["Project.json", "Recovery.json"].contains(f.lastPathComponent))
      {
        states.append(try JSONDecoder().decode(Song.self, from: Data(contentsOf: f)))
      }
      var used = Set<String>()
      for doc in states {
        used.insert(doc.guide)
        used.insert(doc.source)
        for t in doc.tracks { for v in t.takes { used.insert(v.file) } }
      }
      let unused = files.filter { f in
        let stem = f.deletingPathExtension().lastPathComponent
        return f.pathExtension == "wav" && UUID(uuidString: stem) != nil
          && !used.contains(f.lastPathComponent)
          && (try? f.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
      }
      func size(_ urls: [URL]) -> String {
        let n = urls.reduce(Int64(0)) {
          $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
      }
      let a = NSAlert()
      a.messageText = "Project storage · " + size(files)
      a.informativeText =
        "\(unused.count) unreferenced working files · " + size(unused)
        + "\nActive tracks, saved takes, snapshots, undo history, recovery media and original sources are retained."
      if clean && !unused.isEmpty {
        a.informativeText +=
          "\n" + unused.prefix(5).map(\.lastPathComponent).joined(separator: "\n")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Move to Trash")
        if a.runModal() == .alertSecondButtonReturn {
          for f in unused { try fm.trashItem(at: f, resultingItemURL: nil) }
        }
      } else {
        a.runModal()
      }
    } catch { self.error = error.localizedDescription }
  }
}

struct PresetLibrary: View {
  @Binding var strip: Strip
  @State private var name = ""
  @State private var selected = ""
  @AppStorage("channelPresets92") private var saved = Data()
  private var library: [String: Strip] {
    (try? JSONDecoder().decode([String: Strip].self, from: saved)) ?? [:]
  }
  private let presets: [(String, Double, Double, Double, Double, Double)] = [
    ("Natural Studio Vocal", 0, 1, 1, 6, 0), ("Warm Acoustic", 2, 0, 0, 8, 2),
    ("Modern Pop", -1, 2, 3, 9, 5),
    ("Classic Rock", 1, 3, 0, 11, 4), ("Female Power Ballad", -1, 2, 2, 16, 7),
    ("Male Acoustic Ballad", 2, 1, 1, 10, 3),
    ("Intimate Close Microphone", 1, 1, 2, 4, 0), ("Cinematic Vocal", 0, 2, 3, 23, 9),
    ("Vintage 80s", 1, 2, 2, 20, 19), ("Wide Background Harmonies", -2, 0, 3, 24, 24),
  ]
  private func write(_ d: [String: Strip]) {
    if let data = try? JSONEncoder().encode(d) { saved = data }
  }
  var body: some View {
    DisclosureGroup("Channel preset library") {
      HStack {
        Menu("Factory") {
          ForEach(presets.indices, id: \.self) { i in
            let p = presets[i]
            Button(p.0) {
              strip.low = p.1
              strip.mid = p.2
              strip.high = p.3
              strip.reverb = p.4
              strip.chorus = p.5
              strip.cut = 85
              strip.threshold = -17
            }
          }
        }.frame(width: 126)
        Menu(selected.isEmpty ? "My presets" : selected) {
          ForEach(library.keys.sorted(), id: \.self) { k in
            Button(k) {
              selected = k
              name = k
            }
          }
        }.frame(width: 180)
        TextField("Preset name", text: $name)
        Button("Save new") {
          var data = library
          var v = strip
          v.takes = []
          v.insert = nil
          v.automation = nil
          data[name] = v
          write(data)
          selected = name
        }.disabled(name.isEmpty || library[name] != nil)
        Button("Load") {
          guard var v = library[selected] else { return }
          v.takes = strip.takes
          v.active = strip.active
          v.name = strip.name
          v.automation = strip.automation
          v.insert = strip.insert
          v.solo = strip.solo
          v.mute = strip.mute
          strip = v
        }.disabled(library[selected] == nil)
        Button("Rename") {
          var data = library
          data[name] = data.removeValue(forKey: selected)
          write(data)
          selected = name
        }.disabled(library[selected] == nil || name.isEmpty || library[name] != nil)
        Button("Delete") {
          var data = library
          data[selected] = nil
          write(data)
          name = ""
          selected = ""
        }.disabled(library[selected] == nil)
      }
    }
  }
}

struct WheelCapture: NSViewRepresentable {
  let change: (Double) -> Void
  class Surface: NSView {
    var adjust: ((Double) -> Void)?
    override func hitTest(_ point: NSPoint) -> NSView? {
      NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
    }
    override func scrollWheel(with event: NSEvent) {
      if event.momentumPhase.isEmpty {
        let factor = event.modifierFlags.contains(.shift) ? 0.1 : 1
        adjust?(event.scrollingDeltaY * factor * (event.hasPreciseScrollingDeltas ? 0.12 : 1))
      }
    }
  }
  func makeNSView(context: Context) -> Surface { Surface() }
  func updateNSView(_ view: Surface, context: Context) { view.adjust = change }
}
struct MasterProfiles: View {
  @EnvironmentObject var s: Studio
  let choices: [(String, Int, Double, Double, Double, Double)] = [
    ("Transparent", 0, 0, 0, 0, 0), ("Streaming", -14, 0, 0, 0.5, -12),
    ("Dynamic", -18, 0, 0, 0, 0),
    ("Warm analogue", -16, 1.3, 0, -0.5, -14), ("Modern pop", -12, 0.7, 0.6, 1, -17),
    ("Rock", -14, 0, 1.25, 0.7, -16), ("Acoustic", -17, -0.5, 0, 1, -10),
    ("Ballad", -16, 0.5, 0.3, 0.6, -12),
  ]
  var body: some View {
    Menu("Master profiles") {
      ForEach(choices.indices, id: \.self) { i in
        let p = choices[i]
        Button(p.0) {
          s.checkpoint()
          s.loudness = p.1
          s.song.master.low = p.2
          s.song.master.mid = p.3
          s.song.master.high = p.4
          s.song.master.threshold = p.5
          s.song.master.bypass = false
        }
      }
    }.fixedSize()
  }
}

struct ProductionStatus {
  var stage = "Preparing", detail = "", attempt = "", step = ""
  var start = Date(), fraction = 0.0, base = 0.0, width = 0.0
  var events = [String]()
  mutating func consume(_ message: String) {
    if message.hasPrefix("VF|") {
      let v = message.components(separatedBy: "|")
      guard v.count == 5, let n = Double(v[3]), let total = Double(v[4]), total > 0 else { return }
      stage = v[1]
      detail = v[2]
      step = ""
      switch stage {
      case "Section":
        base = 0.04 + 0.79 * n / total
        width = 0.79 / total
        attempt = ""
        fraction = max(fraction, base)
      case "Candidate":
        attempt = "Attempt " + v[3] + " of " + v[4]
        fraction = max(fraction, base + width * (1 - pow(0.5, n - 1)))
      case "Review": fraction = max(fraction, base + width * (1 - pow(0.5, n)))
      case "Balance", "Harmony":
        fraction = 0.84
        attempt = ""
      case "Inspect": fraction = 0.89
      default: fraction = 0.02
      }
    } else if let key = [
      "Checking model integrity", "Preparing private cue", "Loading ACE-Step", "Encoding reference",
      "ACE step",
      "Decoding performance", "Separating vocals", "Separated ",
    ].first(where: { message.contains($0) }), let range = message.range(of: key) {
      step = String(message[range.lowerBound...].prefix(96))
      let nums = step.split(whereSeparator: { !$0.isNumber && $0 != "." }).compactMap { Double($0) }
      if nums.count >= 2, nums[1] > 0 {
        let local =
          (key == "Separated " ? 0.72 : 0) + min(1, nums[0] / nums[1])
          * (key == "ACE step" ? 0.7 : 0.25)
        let number = Double(attempt.split(separator: " ").dropFirst().first ?? "1") ?? 1
        fraction = max(fraction, base + width * (1 - pow(0.5, number - 1) * (1 - local / 2)))
      }
    } else {
      return
    }
    events = Array(
      (events + [[stage, detail, attempt, step].filter { !$0.isEmpty }.joined(separator: " · ")])
        .suffix(80))
  }
}

extension Studio {
  func automatic() {
    guard !busy, !recording, url != nil, song.duration > 0 else { return }
    stop()
    production = ProductionStatus()
    producing = true
    stopped = false
    previewFile = nil
    productionLog = []
    page = 3
    process("autoProduce")
  }
  func focusVocal() {
    let parts = song.reading.sections
    guard
      let j = parts.firstIndex(where: {
        !$0.instrumental && ($0.singer == role || $0.singer == "Both")
      }) ?? parts.firstIndex(where: { !$0.instrumental })
    else { return }
    section = j
    scope = "Section"
    if parts[j].singer != "Both" { role = parts[j].singer }
    channel = role == "B" ? 3 : 1
    seek(start)
  }
  func applyProduction(_ result: Proposal) {
    guard let stems = result.stems,
      stems.allSatisfy({
        (1...3).contains($0.index)
          && FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.file).path)
      })
    else {
      producing = false
      error = "The engine returned incomplete stems."
      return
    }
    if !stems.contains(where: { $0.selected && ($0.index == 1 || $0.index == 3) })
      && song.tracks[1].file.isEmpty && song.tracks[3].file.isEmpty
    {
      producing = false
      productionLog = result.productionLog ?? []
      song.warnings = result.warnings ?? []
      error =
        "No usable lead was produced. The production report lists the sections that need another take."
      return
    }
    checkpoint()
    productionLog = result.productionLog ?? []
    song.warnings = result.warnings ?? []
    for stem in stems {
      let i = stem.index
      var take = Take(
        file: stem.file, name: stem.name, peaks: stem.peaks, flags: song.warnings, seed: stem.seed,
        detail: productionMode + " · " + song.genre)
      if stem.selected {
        take.productionGuide =
          result.guides?[String(i)]
          ?? (song.tracks[i].takes.indices.contains(song.tracks[i].active)
            ? song.tracks[i].takes[song.tracks[i].active].productionGuide : nil)
      }
      if stem.selected { song.tracks[i].active = song.tracks[i].takes.count }
      song.tracks[i].takes.append(take)
    }
    applyMix((result.actions ?? []).filter { !(song.protectTracks ?? []).contains($0.track) })
    song.productionHistory = productionLog
    song.lastPreview = nil
    if song.warnings.isEmpty { song.stale = false }
    song.seed = (song.seed + (result.renders ?? 0)) % 1_000_000_000
    regenerate = false
    role = "A"
    focusVocal()
    loadGraph()
    save()
    production.stage = "Mixing"
    production.fraction = 0.93
    production.step = ""
    production.detail = "Creating the MP3 preview"
    render(dir.appendingPathComponent("Automatic-" + UUID().uuidString + ".mp3"))
  }
  var pitchGuide: [Note] {
    let t = song.tracks[min(3, max(1, channel))]
    if channel == 1 && !song.notes.isEmpty { return song.notes }
    return t.takes.indices.contains(t.active) ? t.takes[t.active].productionGuide ?? [] : []
  }
  var chartID: String {
    let file = song.tracks[max(1, min(3, channel))].file
    return [
      dir.path, file, role, String(channel), song.lyrics, song.reading.key,
      String(song.reading.bpm), String(describing: song.reading.sections.map(\.start)),
    ].joined(separator: "|")
  }
  func measureVocal() async {
    let identity = chartID
    let folder = dir
    let file = song.tracks[max(1, min(3, channel))].file
    curve = []
    measured = []
    labels = []
    risks = []
    guard !file.isEmpty,
      FileManager.default.fileExists(atPath: folder.appendingPathComponent(file).path)
    else {
      chartMessage = "Generate or import a vocal to see its pitch."
      return
    }
    chartMessage = "Measuring pitch…"
    let python = path("python")
    let worker = Bundle.main.resourceURL!.appendingPathComponent("Engine/worker.py")
    do {
      let data = try JSONSerialization.data(
        withJSONObject: [
          "op": "visualPitch", "file": file, "role": channel == 3 ? "B" : role,
          "sections": dict(song.reading.sections), "duration": song.duration,
          "bpm": song.reading.bpm, "key": song.reading.key,
        ] as [String: Any])
      let p = Process()
      let result = try await withTaskCancellationHandler(
        operation: {
          try await Task.detached {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(
              UUID().uuidString)
            try FileManager.default.createDirectory(
              at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: tmp) }
            let input = tmp.appendingPathComponent("in")
            let output = tmp.appendingPathComponent("out")
            try data.write(to: input)
            p.executableURL = URL(fileURLWithPath: python)
            p.currentDirectoryURL = folder
            p.arguments = ["-I", worker.path, input.path, output.path]
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return try JSONDecoder().decode(Proposal.self, from: Data(contentsOf: output))
          }.value
        }, onCancel: { if p.isRunning { p.terminate() } })
      guard identity == chartID, !Task.isCancelled else { return }
      curve = result.curve ?? []
      measured = result.notes ?? []
      labels = result.words ?? []
      risks = result.risks ?? []
      chartMessage = measured.isEmpty ? "No sustained pitch detected in this take." : ""
    } catch {
      if identity == chartID && !Task.isCancelled {
        chartMessage = "Pitch analysis failed. Check the local Python setup."
      }
    }
  }
}

struct ProductionDashboard: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    let p = s.production
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(s.producing ? "Automatic Vocal Production" : "Working").bold()
        Text(p.stage).foregroundStyle(ink)
        Text(p.detail).lineLimit(1)
        Text(p.attempt)
        Spacer()
        TimelineView(.periodic(from: .now, by: 1)) { t in
          let elapsed = max(0, t.date.timeIntervalSince(p.start))
          let eta =
            p.fraction > 0.08 && p.fraction < 1
            ? " · ~" + String(Int(elapsed * (1 - p.fraction) / p.fraction)) + "s left" : ""
          Text(String(Int(elapsed)) + "s elapsed" + eta).monospacedDigit()
        }
        Button("Cancel") { s.cancel() }.keyboardShortcut(.cancelAction)
      }
      HStack {
        if s.producing {
          ProgressView(value: min(1, p.fraction))
          Text("\(Int(p.fraction*100))%").monospacedDigit()
        } else {
          ProgressView().progressViewStyle(.linear)
        }
        if !p.step.isEmpty { Text(p.step).font(.caption) }
      }
      if !p.events.isEmpty {
        DisclosureGroup("Activity") {
          ScrollView {
            Text(p.events.suffix(12).joined(separator: "\n")).font(.caption.monospaced())
          }.frame(height: 86)
        }
      }
    }.padding(10).background(ink.opacity(0.08))
  }
}
struct AutomaticControls: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("Automatic Vocal Production").font(.title2.bold())
        Spacer()
        Picker("Mode", selection: $s.productionMode) {
          ForEach(["Quick", "Automatic", "Studio"], id: \.self) { Text($0) }
        }.pickerStyle(.segmented).frame(width: 295)
        Button("Generate Complete Song") { s.automatic() }.buttonStyle(.borderedProminent).tint(ink)
          .controlSize(.large).disabled(s.busy || s.recording)
      }
      HStack {
        Text(
          s.song.profiles.enumerated().compactMap { j, v in
            s.song.reading.sections.contains {
              !$0.instrumental && ($0.singer == "Both" || $0.singer == (j == 0 ? "A" : "B"))
            } ? v.name : nil
          }.joined(separator: " + ")
        ).bold()
        if s.productionMode != "Quick" {
          Stepper("Up to \(s.retries) retries per section", value: $s.retries, in: 0...3)
        }
        Toggle("Initial mix", isOn: $s.autoMix)
        Toggle("Arrange harmonies", isOn: $s.autoBacking)
        Toggle("Regenerate unlocked vocals", isOn: $s.regenerate).disabled(s.song.stale == true)
      }
      Text(
        s.song.stale == true
          ? "The arrangement changed. Unlocked vocals will be regenerated."
          : s.productionMode == "Quick"
            ? "One pass per section with no retries."
            : s.productionMode == "Studio"
              ? "Compare multiple takes and keep alternatives."
              : "Keep existing performances, repair weak phrases and create a mixed MP3."
      ).foregroundStyle(.secondary)
      if let file = s.previewFile {
        HStack {
          Label(
            s.song.warnings.isEmpty ? "Preview ready" : "Preview ready with unresolved passages",
            systemImage: "waveform")
          if s.production.fraction == 1 { Text("100%").monospacedDigit() }
          Button("Reveal MP3") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
      }
    }.padding(14).background(ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
  }
}
