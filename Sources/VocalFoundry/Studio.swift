import AVFoundation
import Speech
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Studio: ObservableObject {
  @Published var song = Song() {
    didSet {
      if oldValue.duration > 0 && song.duration == oldValue.duration && song.stale != true
        && song.tracks.dropFirst().contains(where: { !$0.file.isEmpty })
        && song.revisionChanged(from: oldValue)
      {
        song.stale = true
      }
      let restart = playing && oldValue.silence != song.silence
      graph?.apply(song)
      if restart {
        stop()
        play()
      }
      autosave()
    }
  }
  @Published var page = 0
  @Published var section = 0
  @Published var channel = 1
  @Published var selectedNote = 0
  @Published var cursor = 0.0
  @Published var loop = false
  @Published var playing = false
  @Published var zoom = 1.0
  @Published var assistant = false
  @Published var mode = false
  @Published var curve = [PitchFrame]()
  @Published var fade = 0.015
  @Published var transition = 0.045
  @Published var vibratoScale = 1.0
  @Published var matched = [UUID: Double]()
  @Published var backingStyle = "Natural response"
  @Published var streaming = ""
  @Published var usage = ""
  @Published var compactMixer = false
  @Published var production = ProductionStatus()
  @Published var producing = false
  @Published var autoMix = true
  @Published var productionMode = "Automatic"
  @Published var retries = 3
  @Published var autoBacking = true
  @Published var regenerate = false
  @Published var productionLog = [String]()
  @Published var previewFile: URL?
  @Published var measured = [Note]()
  @Published var risks = [Note]()
  @Published var labels = [WordMark]()
  @Published var chartMessage = ""
  var stopped = false
  @Published var busy = false
  @Published var status = "Ready"
  @Published var error = ""
  @Published var question = ""
  @Published var reply: Proposal?
  @Published var snap = "Free"
  @Published var levels = [Double](repeating: 0, count: 5)
  @Published var meters = [Double](repeating: 0, count: 5)
  @Published var url: URL?
  @Published var pitchShift = 0.0
  @Published var offset = 0.0
  @Published var tune = 0.6
  @Published var scope = "Full song"
  @Published var pronunciation = ""
  @Published var preview = 20.0
  @Published var role = "A"
  @Published var format = "mp3"
  @Published var bitrate = 320
  @Published var depth = 24
  @Published var sampleRate = 44100
  @Published var spectrum = [Float]()
  @Published var inputDB: Float = -90
  @Published var recordedSeconds = 0.0
  @Published var recording = false
  @Published var pendingAudio: URL?
  @Published var recentAudio: [String] =
    UserDefaults.standard.stringArray(forKey: "recentAudio") ?? []
  @Published var copyFrom = 0.0
  @Published var pickup = false
  @Published var wordGuide = true
  var recognizerTask: SFSpeechRecognitionTask?
  var wordJob: UUID?
  var wordURL: URL?
  var recorder: AVAudioRecorder?
  @Published var loudness = 0
  @Published var report = ""
  @Published var snapshots: [String] = []
  @Published var snapshotTitle = ""
  var graph: Graph?, job: Process?, saveTask: Task<Void, Never>?, renderTask: Task<Void, Never>?
  var undoList = [Song](), redoList = [Song]()
  var settings: UserDefaults { .standard }
  var home: URL { FileManager.default.homeDirectoryForCurrentUser }
  var dataDir: URL { home.appendingPathComponent("Library/Application Support/VocalFoundry") }
  var start: Double {
    song.reading.sections.indices.contains(section) ? song.reading.sections[section].start : 0
  }
  var end: Double {
    song.reading.sections.indices.contains(section + 1)
      ? song.reading.sections[section + 1].start : song.duration
  }
  var limits: (Double, Double) {
    switch scope {
    case "Section": return (start, end)
    case "Selection": return (cursor, min(cursor + preview, song.duration))
    default: return (0, song.duration)
    }
  }
  var dir: URL { url ?? FileManager.default.temporaryDirectory }
  init() {
    settings.register(defaults: [
      "python": dataDir.appendingPathComponent("v/bin/python").path,
      "comfy": home.appendingPathComponent("ComfyUI").path,
      "separator": dataDir.appendingPathComponent("ACE/hdemucs.pt").path,
      "codex":
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
      "offline": false,
    ])
  }
  func path(_ key: String) -> String { settings.string(forKey: key) ?? "" }
  func autosave() {
    saveTask?.cancel()
    guard url != nil else { return }
    saveTask = Task {
      try? await Task.sleep(for: .milliseconds(420))
      if !Task.isCancelled { save() }
    }
  }
  func save() {
    guard let url, song.duration > 0 else { return }
    do {
      let f = url.appendingPathComponent("Project.json")
      if let old = try? Data(contentsOf: f),
        let previous = try? JSONDecoder().decode(Song.self, from: old),
        (try? validate(previous, url, metadataOnly: true)) != nil
      {
        try old.write(to: url.appendingPathComponent("Recovery.json"), options: .atomic)
      }
      var saved = song
      saved.playhead = cursor
      try JSONEncoder().encode(saved).write(to: f, options: .atomic)
      settings.set(url.path, forKey: "recent")
    } catch { self.error = error.localizedDescription }
  }
  func checkpoint() {
    undoList.append(song)
    if undoList.count > 30 { undoList.removeFirst() }
    redoList = []
  }
  func undo(_ forward: Bool = false) {
    guard !busy else { return }
    if forward, let s = redoList.popLast() {
      undoList.append(song)
      song = s
    } else if !forward, let s = undoList.popLast() {
      redoList.append(song)
      song = s
    }
    section = 0
    productionLog = song.productionHistory ?? []
    previewFile = song.lastPreview.flatMap { name in
      name.hasPrefix("Automatic-") && !name.contains("/") ? dir.appendingPathComponent(name) : nil
    }
    if page == 3 { focusVocal() }
    loadGraph()
  }
  private var dryPlayer: AVAudioPlayer?
  private var dryEnd = 0.0
  func previewDry(_ take: Take) {
    guard !recording, !busy else { return }
    stop()
    do {
      let player = try AVAudioPlayer(contentsOf: dir.appendingPathComponent(take.file))
      player.currentTime = max(0, limits.0 - 0.35)
      dryEnd = min(player.duration, limits.1 + 0.35)
      player.volume = Float(pow(10, min(0, matched[take.id] ?? 0) / 20))
      guard dryEnd > player.currentTime, player.play() else {
        throw problem("Choose a playable interval.")
      }
      dryPlayer = player
      status = "Auditioning dry · " + take.name
    } catch { self.error = error.localizedDescription }
  }
  func stop() {
    if let player = dryPlayer {
      player.stop()
      dryPlayer = nil
      status = "Ready"
    }
    playing = false
    graph?.stop()
  }
  var graphVersion = 0
  func loadGraph() {
    stop()
    graph = nil
    graphVersion += 1
    guard url != nil, song.duration > 0 else { return }
    if !(song.tracks + [song.master]).contains(where: {
      $0.insert != nil && $0.insert?.bypass == false
    }) {
      do { graph = try Graph(song, dir, live: true) } catch {
        self.error = error.localizedDescription
      }
      return
    }
    let version = graphVersion
    Task {
      do {
        let rack = try await Rack.prepare(song)
        guard version == graphVersion, url != nil else { return }
        graph = try Graph(song, dir, live: true, rack: rack)
      } catch { self.error = error.localizedDescription }
    }
  }
  func seek(_ t: Double) {
    cursor = min(max(t, 0), song.duration)
    if playing {
      stop()
      play()
    }
  }
  func play() {
    if dryPlayer != nil { stop() }
    if playing && recording {
      toggleRecording()
      return
    }
    if playing {
      stop()
      return
    }
    guard let graph else { return }
    if cursor >= song.duration || (loop && (cursor < start || cursor >= end)) {
      cursor = loop ? start : 0
    }
    do {
      for (idx, c) in graph.channels.enumerated() {
        let t = song.tracks[idx]
        let trim = t.takes.indices.contains(t.active) ? matched[t.takes[t.active].id] ?? 0 : 0
        c.player.volume = Float(pow(10, min(0, trim) / 20))
      }
      try graph.play(cursor)
      playing = true
    } catch { self.error = error.localizedDescription }
  }
  func tick() {
    if recording, let mic = recorder {
      guard mic.isRecording else {
        toggleRecording()
        return
      }
      mic.updateMeters()
      let level = mic.averagePower(forChannel: 0)
      inputDB = level.isFinite ? max(-160, min(level, 0)) : -160
      recordedSeconds = mic.currentTime
    }
    if let player = dryPlayer, !player.isPlaying || player.currentTime >= dryEnd { stop() }
    guard playing, let graph else { return }
    cursor = graph.time
    graph.modulate(song, cursor)
    spectrum = (graph.channels + [graph.master])[channel].meter.bins()
    levels = (graph.channels + [graph.master]).map { $0.meter.level() }
    meters = (graph.channels + [graph.master]).map { $0.meter.read() }
    if loop && cursor >= end {
      seek(start)
    } else if cursor >= song.duration {
      if recording { toggleRecording() } else { stop() }
      cursor = 0
    }
  }
  func reset() {
    guard !busy, !recording else { return }
    save()
    stop()
    graph = nil
    url = nil
    curve = []
    measured = []
    risks = []
    labels = []
    productionLog = []
    previewFile = nil
    regenerate = false
    production = ProductionStatus()
    matched = [:]
    streaming = ""
    usage = ""
    mode = false
    copyFrom = 0
    scope = "Full song"
    role = "A"
    song = Song()
    page = 0
    channel = 1
    section = 0
    cursor = 0
    undoList = []
    redoList = []
    reply = nil
    report = ""
    snapshots = []
    pronunciation = ""
    status = "Ready"
  }
  func validate(_ s: Song, _ folder: URL, locate: Bool = false, metadataOnly: Bool = false) throws {
    guard
      (s.protectedRanges ?? []).allSatisfy({
        $0.count == 2 && $0[0] >= 0 && $0[1] > $0[0] && $0[1] <= s.duration
      }), s.tracks.count == 4, s.profiles.count == 2, s.duration > 0, s.duration < 86400,
      s.reading.sections.first?.start == 0, !s.reading.sections.isEmpty, s.reading.bpm >= 10,
      [2, 3, 4, 6].contains(s.meter),
      s.reading.sections.allSatisfy({ part in
        (20...300).contains(part.tempo ?? 100) && [2, 3, 4, 6].contains(part.beats ?? 4)
          && Song.keyNames.contains(part.tonality ?? "C major")
      }),
      s.reading.bpm <= 300, (0..<Int.max - 3).contains(s.seed),
      s.profiles.allSatisfy({ p in
        [p.emotion, p.power, p.breath, p.vibrato, p.rasp].allSatisfy { (0...100).contains($0) }
      }),
      s.tracks.allSatisfy({ $0.takes.isEmpty || $0.takes.indices.contains($0.active) }),
      s.reading.chords.allSatisfy({ $0.time >= 0 && $0.time <= s.duration }),
      s.notes.allSatisfy({ $0.start >= 0 && $0.end > $0.start && (0...127).contains($0.pitch) }),
      (s.tracks + [s.master]).allSatisfy({
        (0...6).contains($0.room) && $0.volume <= 12 && $0.q > 0 && $0.depth >= 2 && $0.depth <= 40
          && $0.delayTime >= 0 && $0.delayTime <= 2000
      })
    else { throw problem("Unsupported project") }
    guard [2, 3, 4, 6].contains(s.meter),
      s.reading.sections.allSatisfy({ $0.start >= 0 && $0.start < s.duration }),
      zip(s.reading.sections, s.reading.sections.dropFirst()).allSatisfy({ $0.start < $1.start }),
      !s.tracks[0].file.isEmpty
    else { throw problem("Invalid arrangement") }
    if metadataOnly { return }
    for f in s.tracks.flatMap({ $0.takes.map(\.file) }) + [s.guide] where !f.isEmpty {
      let path = folder.appendingPathComponent(f)
      guard !f.contains("/"), f.hasSuffix(".wav"),
        path.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
          == folder.resolvingSymlinksInPath().standardizedFileURL.path,
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path.path)) == nil
      else { throw problem("Invalid media path: " + f) }
      if !FileManager.default.fileExists(atPath: path.path) {
        guard locate else { throw problem("Missing media: " + f) }
        let panel = NSOpenPanel()
        panel.message =
          "Locate the original project WAV named " + f
          + ". A matching file will be copied into this project."
        panel.allowedContentTypes = [.wav]
        guard panel.runModal() == .OK, let source = panel.url,
          source.lastPathComponent == f, source == source.resolvingSymlinksInPath()
        else { throw problem("Missing media: " + f) }
        let media = try AVAudioFile(forReading: source)
        guard media.processingFormat.channelCount == 2, media.processingFormat.sampleRate == 44100,
          abs(Double(media.length) / 44100 - s.duration) < 0.02
        else { throw problem("The selected WAV does not match the project format or duration.") }
        try FileManager.default.copyItem(at: source, to: path)
      }
    }
  }
  func open(_ file: URL) {
    guard !busy, !recording else { return }
    let folder = file.lastPathComponent == "Project.json" ? file.deletingLastPathComponent() : file
    if folder.pathExtension != "vocalfoundry" {
      add(file, 0)
      return
    }
    do {
      var s: Song
      do {
        s = try JSONDecoder().decode(
          Song.self, from: Data(contentsOf: folder.appendingPathComponent("Project.json")))
        try validate(s, folder, metadataOnly: true)
      } catch {
        s = try JSONDecoder().decode(
          Song.self, from: Data(contentsOf: folder.appendingPathComponent("Recovery.json")))
        try validate(s, folder, metadataOnly: true)
        let damaged = folder.appendingPathComponent("Project.json")
        if FileManager.default.fileExists(atPath: damaged.path) {
          try FileManager.default.copyItem(
            at: damaged, to: folder.appendingPathComponent("Damaged-" + UUID().uuidString + ".json")
          )
        }
        self.error = "Recovered the previous project state. The damaged file was preserved."
      }
      try validate(s, folder, locate: true)
      reset()
      url = folder
      song = s
      productionLog = s.productionHistory ?? []
      if let name = s.lastPreview, name.hasPrefix("Automatic-"), !name.contains("/"),
        FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
      {
        previewFile = folder.appendingPathComponent(name)
      }
      cursor = min(s.duration, max(0, s.playhead ?? 0))
      loadGraph()
      page = previewFile == nil ? 4 : 3
      if page == 3 { focusVocal() }
      refreshSnapshots()
      NSDocumentController.shared.noteNewRecentDocumentURL(folder)
    } catch { self.error = error.localizedDescription }
  }
  func choose(_ index: Int = -1) {
    let p = NSOpenPanel()
    p.canChooseDirectories = index == -1
    p.allowedContentTypes =
      index == -1
      ? [.audio, .folder, .json, UTType(filenameExtension: "vocalfoundry") ?? .package] : [.audio]
    if p.runModal() == .OK, let u = p.url { if index == -1 { open(u) } else { add(u, index) } }
  }
  func destination(_ name: String) -> URL? {
    let p = NSSavePanel()
    p.nameFieldStringValue = name.replacingOccurrences(of: "/", with: "-")
    p.canCreateDirectories = true
    guard p.runModal() == .OK, let u = p.url else { return nil }
    if let url, u.resolvingSymlinksInPath().path.hasPrefix(url.resolvingSymlinksInPath().path + "/")
    {
      error = "Export outside the project package to protect the original audio."
      return nil
    }
    return u
  }
  func duplicate(switchToCopy: Bool = true) {
    guard let url, let out = destination(song.title + " Copy.vocalfoundry") else { return }
    save()
    do {
      try FileManager.default.copyItem(at: url, to: out)
      if switchToCopy { open(out) } else { status = "Copy saved" }
    } catch { self.error = error.localizedDescription }
  }
  func add(_ file: URL, _ index: Int, confirmed: Bool = false) {
    guard !busy, !recording else { return }
    if index > 0 && index < 4 && song.protectTracks?.contains(index) == true {
      error = "Unlock the selected track before importing."
      return
    }
    if index == 0 && !confirmed {
      stop()
      pendingAudio = file
      return
    }
    if index == 0 {
      let name = file.deletingPathExtension().lastPathComponent
      guard var target = destination(name + ".vocalfoundry") else { return }
      if target.pathExtension != "vocalfoundry" { target.appendPathExtension("vocalfoundry") }
      do {
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let copy = target.appendingPathComponent("Original." + file.pathExtension)
        try FileManager.default.copyItem(at: file, to: copy)
        reset()
        url = target
        song.title = name
        song.source = copy.lastPathComponent
      } catch {
        self.error = error.localizedDescription
        return
      }
    }
    run("import", ["source": file.path, "index": index, "duration": song.duration]) { r in
      guard let f = r.file else { return }
      if index == 4 {
        self.song.mixedGuide = false
        self.song.guide = f
        return
      }
      if let a = r.analysis {
        self.recentAudio = Array(
          ([file.path] + self.recentAudio.filter { $0 != file.path }).prefix(8))
        self.settings.set(self.recentAudio, forKey: "recentAudio")
        self.song.reading = a
        self.refreshSnapshots()
      }
      self.take(index, r, file.lastPathComponent)
      self.loadGraph()
      if index == 0 && !self.settings.bool(forKey: "offline") {
        self.ask(
          "Interpret the measured structure and chords. Recommend subject, mood, vocal style and possible instrumental breaks. No lyrics or changes yet."
        )
      }
    }
  }
  func take(_ i: Int, _ r: Proposal, _ name: String, activate: Bool = true) {
    guard let f = r.file, let peaks = r.peaks else { return }
    if i > 0 { checkpoint() }
    let current = song.tracks[i].takes.count
    song.tracks[i].takes.append(
      Take(
        file: f, name: name, peaks: peaks, flags: r.warnings, seed: song.seed, detail: song.genre))
    if activate { song.tracks[i].active = current }
    if let notes = r.notes, i == 1 && song.notes.isEmpty && (r.warnings ?? []).isEmpty {
      song.notes = notes.filter { !song.protected($0) }
    }
    song.warnings = r.warnings ?? []
    save()
  }
  func run(_ op: String, _ extra: [String: Any], done: @escaping @MainActor (Proposal) -> Void) {
    guard !busy, !recording, let url else { return }
    do {
      var obj = extra
      obj["op"] = op
      let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(
        at: tmp, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      var started = false
      defer { if !started { try? FileManager.default.removeItem(at: tmp) } }
      let input = tmp.appendingPathComponent("in.json")
      let output = tmp.appendingPathComponent("out.json")
      try JSONSerialization.data(withJSONObject: obj).write(to: input)
      let p = Process()
      let pipe = Pipe()
      p.executableURL = URL(fileURLWithPath: path("python"))
      p.arguments = [
        "-I", "-u", Bundle.main.resourceURL!.appendingPathComponent("Engine/worker.py").path,
        input.path, output.path,
      ]
      p.currentDirectoryURL = url
      p.standardOutput = pipe
      p.standardError = pipe
      busy = true
      if !producing {
        production = ProductionStatus(stage: op)
        stopped = false
      }
      status = "Starting " + op
      job = p
      if op == "assistant" {
        streaming = ""
        usage = ""
      }
      try p.run()
      started = true
      Task {
        let result = await Task.detached { () -> Result<Proposal, Error> in
          defer { try? FileManager.default.removeItem(at: tmp) }
          var log = ""
          var carry = ""
          while true {
            let d = pipe.fileHandleForReading.availableData
            if d.isEmpty { break }
            let line = String(decoding: d, as: UTF8.self).trimmingCharacters(
              in: .whitespacesAndNewlines)
            if op == "autoProduce" || op == "generate" {
              carry += String(decoding: d, as: UTF8.self).replacingOccurrences(of: "\r", with: "\n")
              let parts = carry.components(separatedBy: "\n")
              carry = String((parts.last ?? "").suffix(1024))
              let complete = Array(parts.dropLast())
              await MainActor.run { for message in complete { self.production.consume(message) } }
            }
            if op == "assistant",
              let state = try? Data(contentsOf: tmp.appendingPathComponent("stream.json")),
              let progress = try? JSONDecoder().decode(Proposal.self, from: state)
            {
              await MainActor.run {
                self.streaming = progress.answer ?? ""
                self.usage = progress.usage ?? ""
              }
            }
            log = String((log + "\n" + line).suffix(2400))
            if let last = line.split(whereSeparator: { $0.isNewline }).last, last.count < 140 {
              let update = String(last)
              await MainActor.run { if !self.producing { self.status = update } }
            }
          }
          p.waitUntilExit()
          if p.terminationStatus != 0 { return .failure(problem(String(log.suffix(900)))) }
          return Result { try JSONDecoder().decode(Proposal.self, from: Data(contentsOf: output)) }
        }.value
        busy = false
        job = nil
        status = "Ready"
        if op == "assistant" { streaming = "" }
        if stopped {
          producing = false
          status = "Stopped"
          return
        }
        switch result {
        case .success(let r):
          if let count = r.usage { usage = count }
          done(r)
        case .failure(let e):
          producing = false
          error = e.localizedDescription
        }
      }
    } catch {
      busy = false
      job = nil
      producing = false
      self.error = error.localizedDescription
    }
  }
  func cancel() {
    if let wordJob {
      finishWordReview(wordJob, "Word review stopped")
      return
    }
    stopped = true
    job?.terminate()
    renderTask?.cancel()
    status = "Stopping…"
  }
  func dict<T: Encodable>(_ x: T) -> Any {
    (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(x))) ?? []
  }
  @Published private(set) var codexStatus = "Codex enabled"
  private var accountCheck: Process?
  func connection() {
    if let previous = accountCheck, previous.isRunning { previous.terminate() }
    accountCheck = nil
    guard !settings.bool(forKey: "offline") else {
      codexStatus = "Offline Studio"
      return
    }
    let python = path("python")
    let cli = path("codex")
    guard FileManager.default.isExecutableFile(atPath: python),
      FileManager.default.isExecutableFile(atPath: cli),
      let script = Bundle.main.resourceURL?.appendingPathComponent("Engine/assistant.py")
    else {
      codexStatus = "Codex unavailable · check paths in Settings"
      return
    }
    let task = Process()
    task.executableURL = URL(fileURLWithPath: python)
    task.arguments = ["-I", script.path, "--check", cli]
    task.currentDirectoryURL = FileManager.default.temporaryDirectory
    task.standardInput = FileHandle.nullDevice
    task.standardOutput = FileHandle.nullDevice
    task.standardError = FileHandle.nullDevice
    task.terminationHandler = { [weak self] finished in
      Task { @MainActor in
        guard let self, self.accountCheck === finished else { return }
        self.accountCheck = nil
        self.codexStatus =
          finished.terminationStatus == 0 ? "Codex ready" : "Codex unavailable · check sign-in"
      }
    }
    accountCheck = task
    codexStatus = "Checking Codex…"
    do { try task.run() } catch {
      accountCheck = nil
      codexStatus = "Codex unavailable · check Settings"
    }
  }
  func ask(_ prompt: String) {
    guard !settings.bool(forKey: "offline") else {
      error = "Disable Offline Studio in Settings to use Codex."
      return
    }
    let parts = song.reading.sections.enumerated().map {
      ["index": $0.offset, "section": dict($0.element)] as [String: Any]
    }
    let context: [String: Any] = [
      "request": prompt, "bpm": song.reading.bpm, "key": song.reading.key, "meter": song.meter,
      "duration": song.duration, "sections": parts, "chords": dict(song.reading.chords),
      "tempoObservations": dict(song.reading.pulse ?? []), "dynamicsDb": song.reading.dynamics ?? 0,
      "selection": [limits.0, limits.1],
      "selected": section, "subject": song.brief, "language": song.language, "style": song.style,
      "songwriting": song.writing ?? [:], "perspective": song.point, "mood": song.mood,
      "history": Array(song.history.suffix(6)),
      "mix": song.tracks.map { [$0.volume, $0.pan, $0.reverb, $0.delay] },
    ]
    let confirm = NSAlert()
    confirm.messageText = "Send this project’s text to Codex?"
    confirm.informativeText =
      "Includes the brief, lyrics, measured chords, section timing, mixer values and recent conversation. No audio files. Uses your signed-in Codex account."
    confirm.addButton(withTitle: "Send")
    confirm.addButton(withTitle: "Cancel")
    guard confirm.runModal() == .alertFirstButtonReturn else { return }
    assistant = true
    question = ""
    reply = nil
    run(
      "assistant",
      [
        "codex": path("codex"), "model": path("model"), "effort": path("effort"),
        "context": context,
      ]
    ) { r in
      self.reply = r
      self.song.history += [prompt, r.answer ?? ""]
      self.song.summary = r.answer ?? ""
    }
  }
  func accept() {
    guard let reply else { return }
    checkpoint()
    for z in reply.sections ?? []
    where song.reading.sections.indices.contains(z.index) && !song.reading.sections[z.index].locked
    {
      if let name = z.name { song.reading.sections[z.index].name = name }
      if let lyric = z.lyrics, song.reading.sections[z.index].lyricsLocked != true,
        !song.reading.sections[z.index].instrumental
      {
        let previous = song.reading.sections[z.index].lyrics
        if !previous.isEmpty && previous != lyric {
          var variants = song.reading.sections[z.index].variants ?? []
          if variants.last != previous { variants.append(previous) }
          song.reading.sections[z.index].variants = Array(variants.suffix(24))
        }
        song.reading.sections[z.index].lyrics = lyric
      }
    }
    applyMix(reply.actions ?? [])
    self.reply = nil
    if let op = reply.operation, song.reading.sections.indices.contains(op.section) {
      section = op.section
      scope = "Section"
      let v = op.value ?? 0
      switch op.kind {
      case "compare": match(min(3, max(1, channel)))
      case "balance": balance()
      case "pitchReview": process("review")
      case "exportMix":
        if let out = destination(song.title + ".mp3") { render(out) }
      case "exportStem":
        let target = min(3, max(1, channel))
        if !song.tracks[target].file.isEmpty {
          exportStem(target)
        } else {
          error = "No active vocal stem"
        }
      case "restore":
        if let name = op.direction, snapshots.contains(name) {
          restore(name)
        } else {
          error = "Select an existing snapshot in Studio."
        }
      case "lock": song.reading.sections[section].locked = true
      case "unlock": song.reading.sections[section].locked = false
      case "melody": process("melody")
      case "regenerate":
        guard !song.reading.sections[section].locked else {
          error = "Unlock the selected region first."
          return
        }
        process(
          "generate",
          [
            "tags": song.genre + ", " + song.profiles[role == "A" ? 0 : 1].tags + ", "
              + (op.direction ?? "")
          ])
      case "harmony": process("harmony")
      case "tune":
        tune = min(1, max(0, op.value ?? 0.6))
        process("Tune")
      case "transpose":
        pitchShift = max(-12, min(12, v))
        process("Edit")
      case "offset":
        offset = max(-1000, min(1000, v))
        process("move")
      default: error = "Unsupported action"
      }
    }
  }
  func toggleRecording() {
    if let recorder, recording {
      recorder.stop()
      stop()
      recording = false
      self.recorder = nil
      do {
        try Self.validateRecording(recorder.url)
        add(recorder.url, 4)
      } catch { self.error = error.localizedDescription }
      return
    }
    guard !busy, let originalURL = url, song.duration > 0 else { return }
    let alert = NSAlert()
    alert.messageText = "Record a private melody guide?"
    alert.informativeText =
      "Use headphones. Recording starts at the beginning of the project and stays in this package. The microphone is used only while recording."
    alert.addButton(withTitle: "Record")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    Task {
      guard await AVCaptureDevice.requestAccess(for: .audio) else {
        error = "Enable microphone access in System Settings to capture a guide."
        return
      }
      guard originalURL == url, !busy, !recording else { return }
      do {
        stop()
        loop = false
        cursor = 0
        let file = dir.appendingPathComponent("Guide-" + UUID().uuidString + ".wav")
        let mic = try AVAudioRecorder(
          url: file,
          settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
          ])
        mic.isMeteringEnabled = true
        inputDB = -90
        recordedSeconds = 0
        guard mic.prepareToRecord(), mic.record() else {
          throw problem("Unable to start microphone")
        }
        recorder = mic
        recording = true
        play()
        if !playing {
          mic.stop()
          recording = false
          recorder = nil
        }
      } catch { self.error = error.localizedDescription }
    }
  }
  func applyMix(_ actions: [Proposal.Action]) {
    for a in actions where (0...3).contains(a.track) {
      let v = a.value
      switch a.parameter {
      case "chorus": song.tracks[a.track].chorus = min(100, max(0, v))
      case "feedback": song.tracks[a.track].feedback = min(90, max(0, v))
      case "cut": song.tracks[a.track].cut = min(500, max(20, v))
      case "threshold": song.tracks[a.track].threshold = min(0, max(-45, v))
      case "volume": song.tracks[a.track].volume = min(6, max(-60, v))
      case "pan": song.tracks[a.track].pan = min(1, max(-1, v))
      case "reverb": song.tracks[a.track].reverb = min(100, max(0, v))
      case "delay": song.tracks[a.track].delay = min(100, max(0, v))
      case "low": song.tracks[a.track].low = min(12, max(-12, v))
      case "mid": song.tracks[a.track].mid = min(12, max(-12, v))
      case "high": song.tracks[a.track].high = min(12, max(-12, v))
      default: break
      }
    }
  }
  func process(_ op: String, _ extra: [String: Any] = [:], remaining: Int = 1) {
    let backing = extra["independentBacking"] as? Bool == true
    let i =
      backing || op == "stack" || op == "harmony"
      ? 2 : op == "generate" ? (role == "A" ? 1 : 3) : min(3, max(1, channel))
    if song.protectTracks?.contains(i) == true
      && !["autoProduce", "pitch", "saveMidi", "review", "melody", "harmonyMidi"].contains(op)
    {
      error = "Unlock the selected performance track first."
      return
    }
    let startedAt = Date()
    let batchStart = extra["batchStart"] as? Int ?? song.tracks[i].takes.count
    var r: [String: Any] = [
      "mixedGuide": song.mixedGuide ?? false, "protectedRanges": song.protectedRanges ?? [],
      "fade": fade,
      "transition": transition, "vibratoScale": vibratoScale,
      "pickup": pickup, "wordGuide": wordGuide,
      "register": song.profiles[role == "A" ? 0 : 1].gender,
      "files": song.tracks.map(\.file), "index": i, "duration": song.duration,
      "sections": dict(song.reading.sections), "key": song.reading.key, "bpm": song.reading.bpm,
      "chords": dict(song.reading.chords), "meter": song.meter, "language": song.language,
      "begin": limits.0, "end": limits.1, "seed": song.seed, "strength": song.strength,
      "steps": song.steps, "guide": song.guide, "role": role,
      "tags": song.genre + ", " + song.profiles[role == "A" ? 0 : 1].tags, "tune": tune,
      "shift": op == "move" ? offset : pitchShift, "harmony": song.harmony,
      "separator": path("separator"), "comfy": path("comfy"),
    ]
    if op == "generate"
      && (song.reading.sections.filter {
        !$0.instrumental && !$0.locked && $0.performanceLocked != true && !$0.lyrics.isEmpty
      }.isEmpty && !backing)
    {
      error = "No editable vocal section with lyrics."
      return
    }
    if op == "generate" || op == "saveMidi" || op == "audition" { r["notes"] = dict(song.notes) }
    r["protectedNotes"] = dict(song.notes)
    r["composeOnly"] = op == "melody"
    if op == "generate", let anchor = song.tracks[i].takes.first(where: { $0.voiceAnchor == true })
    {
      r["anchor"] = anchor.file
    }
    r.merge(extra) { _, v in v }
    if op == "autoProduce" {
      var cast = [String: [String: String]]()
      for (j, i) in [1, 3].enumerated() {
        let v = song.profiles[j]
        var person = ["name": v.name, "gender": v.gender, "tags": song.genre + ", " + v.tags]
        person["anchor"] = song.tracks[i].takes.first(where: { $0.voiceAnchor == true })?.file
        cast[String(i)] = person
      }
      r["cast"] = cast
      r["notes"] = dict(song.notes)
      r["begin"] = 0
      r["end"] = song.duration
      r["protectTracks"] = song.protectTracks ?? []
      r["autoMix"] = autoMix
      r["budget"] = retries
      r["mode"] = productionMode
      r["backing"] = autoBacking
      r["fresh"] = regenerate || song.stale == true
      run(op, r) { self.applyProduction($0) }
      return
    }
    if extra["punch"] as? Bool == true {
      guard let part = song.reading.sections.last(where: { $0.start <= limits.0 }),
        part.lyricsLocked != true || pronunciation.isEmpty
      else {
        error = "Unlock the lyrics before changing pronunciation."
        return
      }
      r["pronunciation"] = pronunciation
    }
    let from = limits.0
    let to = limits.1
    let details =
      "ACE-Step 1.5 Turbo · " + song.profiles[role == "A" ? 0 : 1].name + " · " + String(song.steps)
      + " steps · " + String(format: "%.2f", song.strength)
    if op == "generate" && remaining > 1 { r["batchStart"] = batchStart }
    run(op == "saveMidi" ? "melody" : op, r) { res in
      if res.file != nil {
        let previous = self.song.tracks[i].active
        let suspect = op == "generate" && !(res.warnings ?? []).isEmpty
        let repair = extra["punch"] as? Bool == true || op == "alignEntry"
        let label = op == "alignEntry" ? "Earlier entry" : (repair ? "Phrase candidate" : op)
        self.take(
          i, res, "\(label) · \(self.song.tracks[i].takes.count+1)",
          activate: self.song.tracks[i].takes.isEmpty || (!repair && !suspect))
        if op == "generate" {
          let index = self.song.tracks[i].takes.count - 1
          self.song.tracks[i].takes[index].detail = details
          self.song.tracks[i].takes[index].analysisCost = res.penalty
          self.song.tracks[i].takes[index].generationSeconds = Date().timeIntervalSince(startedAt)
          self.song.tracks[i].takes[index].rangeStart = from
          self.song.tracks[i].takes[index].rangeEnd = to
        }
        if suspect {
          let last = self.song.tracks[i].takes.count - 1
          self.song.tracks[i].takes[last].name = "Review • " + self.song.tracks[i].takes[last].name
          if last > 0 { self.song.tracks[i].active = previous }
          self.save()
        }
        self.channel = i
        self.loadGraph()
        self.cursor = from
        if op == "alignEntry" {
          self.status =
            "Original kept. Listen dry, then use Comp range to accept the earlier entry."
        }
        if op == "generate" {
          self.song.seed = (self.song.seed + 1) % 1_000_000_000
          if repair {
            self.save()
            self.status =
              "Original kept. Audition the candidate with Listen dry, then use Comp range to accept."
          } else if remaining > 1 {
            var next = extra
            next["batchStart"] = batchStart
            self.process("generate", next, remaining: remaining - 1)
          } else if extra["rank"] as? Bool == true,
            let best = self.bestCandidate(i, after: batchStart)
          {
            self.song.tracks[i].active = best
            self.song.warnings = self.song.tracks[i].takes[best].flags ?? []
            self.loadGraph()
            self.render(self.dir.appendingPathComponent("Preview.mp3"))
          } else if suspect {
            self.status = "Review flagged take before export"
            self.error =
              self.song.tracks[i].takes.count > 1
              ? "The new take has review flags. Your previous take remains active. Listen to the flagged take before using it. Preview MP3 was not updated."
              : "This first take has review flags. Listen before exporting. No preview was rendered."
          } else {
            self.render(self.dir.appendingPathComponent("Preview.mp3"))
          }
        }
      } else if op == "harmonyMidi" {
        self.status = "Harmony.mid saved in project"
      } else if op == "review" {
        self.song.warnings = res.warnings ?? []
        self.status = res.answer ?? ""
      } else if let notes = res.notes {
        self.checkpoint()
        self.curve = res.curve ?? []
        self.song.notes = notes
        self.selectedNote = 0
        self.status = "\(notes.count) melody notes"
      }
    }
  }
  func render(_ dest: URL, measure: Bool = false, only: [Int]? = nil, unmastered: Bool = false) {
    guard !busy, song.duration > 0 else { return }
    if !producing {
      stopped = false
      production = ProductionStatus(stage: "Mixing")
    }
    var candidate = song
    if unmastered { candidate.master = Strip(name: "Master", bypass: true) }
    if let only {
      for i in candidate.tracks.indices {
        candidate.tracks[i].solo = false
        candidate.tracks[i].mute = !only.contains(i)
      }
      candidate.master = Strip(name: "Master", bypass: true)
    }
    let s = candidate
    let folder = dir
    let tmp = folder.appendingPathComponent(UUID().uuidString + ".wav")
    busy = true
    status = "Rendering mix"
    let task = Task.detached {
      let rack = try await Rack.prepare(s)
      try Graph.render(s, folder, tmp, rack: rack)
    }
    renderTask = Task {
      do {
        try await withTaskCancellationHandler(
          operation: { try await task.value }, onCancel: { task.cancel() })
        busy = false
        status = "Encoding"
        if producing {
          production.stage = "Encoding"
          production.fraction = 0.98
        }
        let params: [String: Any] = [
          "target": only == nil && !unmastered ? (producing ? -14 : loudness) : 0,
          "alac": format == "alac" && dest.pathExtension == "m4a", "source": tmp.path,
          "output": dest.path, "bitrate": bitrate, "depth": depth, "rate": sampleRate,
          "metadata": ["title": s.title, "artist": s.artist, "album": s.album, "genre": s.genre]
            .merging(s.metadata ?? [:]) { original, _ in original },
        ]
        run(measure ? "measure" : "export", params) { r in
          try? FileManager.default.removeItem(at: tmp)
          if self.producing {
            self.producing = false
            self.previewFile = dest
            self.production.fraction = 1
            self.production.stage = "Complete"
            self.productionLog += r.warnings ?? []
            self.song.productionHistory = self.productionLog
            self.song.lastPreview = dest.lastPathComponent
            self.save()
          }
          if measure {
            self.report = ([r.answer ?? ""] + (r.warnings ?? [])).joined(separator: " · ")
            self.status = "Analysis complete"
          } else {
            let warnings = r.warnings ?? []
            self.report = ([r.answer ?? ""] + warnings).joined(separator: " · ")
            self.status =
              "Saved " + dest.lastPathComponent
              + (warnings.isEmpty ? "" : " · " + warnings.joined(separator: " · "))
          }
        }
      } catch {
        busy = false
        producing = false
        if stopped {
          status = "Stopped"
          return
        }
        status = "Ready"
        self.error = error.localizedDescription
      }
    }
  }
  func refreshSnapshots() {
    snapshots = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter {
      $0.hasPrefix("Snapshot-") && $0.hasSuffix(".json")
    }.sorted().reversed()
  }
  func snapshot() {
    let label = snapshotTitle.replacingOccurrences(of: "/", with: "-")
    let name =
      "Snapshot-" + String(Int(Date().timeIntervalSince1970)) + "-" + String(label.prefix(50))
      + ".json"
    do {
      var saved = song
      saved.playhead = cursor
      try JSONEncoder().encode(saved).write(
        to: dir.appendingPathComponent(name), options: .withoutOverwriting)
      refreshSnapshots()
      snapshotTitle = ""
    } catch { self.error = error.localizedDescription }
  }
  func restore(_ name: String) {
    guard snapshots.contains(name), !busy else { return }
    do {
      let candidate = try JSONDecoder().decode(
        Song.self, from: Data(contentsOf: dir.appendingPathComponent(name)))
      try validate(candidate, dir)
      checkpoint()
      song = candidate
      cursor = min(candidate.duration, max(0, candidate.playhead ?? 0))
      section = 0
      channel = 1
      loadGraph()
    } catch { self.error = error.localizedDescription }
  }
  func exportStem(_ i: Int) {
    let tr = song.tracks[i]
    if let out = destination(tr.name + ".wav") {
      run("dry", ["source": tr.file, "index": i, "output": out.path, "silence": song.silence]) {
        _ in self.status = "Saved " + out.lastPathComponent
      }
    }
  }
  func lyrics(_ timed: Bool) {
    if let out = destination(song.title + (timed ? ".lrc" : ".txt")) {
      var text = song.lyrics
      if timed {
        text = song.reading.sections.enumerated().map { i, p in
          let lines = p.lyrics.split(separator: "\n")
          let next =
            i + 1 < song.reading.sections.count ? song.reading.sections[i + 1].start : song.duration
          return lines.enumerated().map { j, line in
            "[" + stamp(p.start + Double(j) * (next - p.start) / Double(max(1, lines.count))) + "]"
              + String(line)
          }.joined(separator: "\n")
        }.joined(separator: "\n")
      }
      do { try text.write(to: out, atomically: true, encoding: .utf8) } catch {
        self.error = error.localizedDescription
      }
    }
  }
}

extension Studio {
  static func validateRecording(_ file: URL) throws {
    let source = try AVAudioFile(forReading: file)
    guard Double(source.length) / source.processingFormat.sampleRate >= 0.25,
      let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: 8192)
    else { throw problem("Recording too short. Previous guide retained.") }
    var peak: Float = 0
    while source.framePosition < source.length {
      try source.read(into: buffer)
      guard buffer.frameLength > 0, let data = buffer.floatChannelData else {
        throw problem("Recording was interrupted. Previous guide retained.")
      }
      for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[0][i])) }
      if peak > 0.001 { return }
    }
    throw problem("No audible microphone input. Check your input device. Previous guide retained.")
  }
  func stepSection(_ offset: Int) {
    guard !song.reading.sections.isEmpty, !recording else { return }
    section = min(max(0, section + offset), song.reading.sections.count - 1)
    seek(start)
  }
}
