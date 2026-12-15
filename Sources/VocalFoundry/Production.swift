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
