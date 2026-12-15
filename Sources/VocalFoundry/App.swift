import AVFoundation
import SwiftUI

#if !LAYOUT_TEST
  @main struct VocalFoundryApp: App {
    @StateObject var store = Studio()
    @AppStorage("appearance") var appearance = "Dark"
    var body: some Scene {
      WindowGroup("VocalFoundry", id: "studio") {
        Workspace().environmentObject(store)
          .preferredColorScheme(
            appearance == "System" ? nil : appearance == "Dark" ? .dark : .light
          )
          .onOpenURL { store.open($0) }
          .onReceive(
            NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)
          ) { _ in
            store.save()
            store.cancel()
          }
          .onAppear {
            store.connection()
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
          }
      }.defaultSize(width: 1350, height: 875)
        .commands {
          CommandGroup(replacing: .newItem) {
            Button("New Song") { store.reset() }.keyboardShortcut("n")
            Button("Open…") { store.choose() }.keyboardShortcut("o")
            Button("Open Last Project") { store.open(URL(fileURLWithPath: store.path("recent"))) }
              .disabled(store.path("recent").isEmpty)
          }
          CommandGroup(replacing: .saveItem) {
            Button("Save") { store.save() }.keyboardShortcut("s")
            Button("Save As…") { store.duplicate() }.keyboardShortcut(
              "s", modifiers: [.command, .shift])
            Button("Duplicate Project…") { store.duplicate(switchToCopy: false) }
          }
          CommandMenu("Navigate") {
            ForEach(0..<5, id: \.self) { i in
              Button(["Analyse", "Lyrics", "Vocals", "Generate", "Studio"][i]) {
                store.mode = false
                store.page = i
              }
              .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: [.command])
              .disabled(store.song.duration == 0 || store.busy)
            }
            Button("Previous section") { store.stepSection(-1) }.keyboardShortcut(
              .leftArrow, modifiers: [.command, .option])
            Button("Next section") { store.stepSection(1) }.keyboardShortcut(
              .rightArrow, modifiers: [.command, .option])
            Button("Stop processing") { store.cancel() }.keyboardShortcut(
              ".", modifiers: [.command]
            ).disabled(!store.busy)
          }
          CommandMenu("Song") {
            Button("Play / Pause") { store.play() }.keyboardShortcut(" ", modifiers: [])
            Button("Loop Section") { store.loop.toggle() }.keyboardShortcut("l")
            Button("Undo Take or Assistant Edit") { store.undo() }.keyboardShortcut(
              "z", modifiers: [.command, .option])
            Button("Redo Take or Assistant Edit") { store.undo(true) }
            Button("Show Project in Finder") { NSWorkspace.shared.open(store.dir) }.disabled(
              store.url == nil)
          }
        }
      Window("VocalFoundry Timeline", id: "timeline") {
        if store.song.duration > 0 {
          VStack {
            Transport()
            Timeline()
            PitchPanel()
          }.padding().environmentObject(store).disabled(store.busy).frame(
            minWidth: 900, minHeight: 640)
        } else {
          Text("Open a song first.")
        }
      }
      Window("VocalFoundry Console", id: "console") {
        if store.song.duration > 0 {
          ScrollView {
            VStack {
              Transport()
              Mixer()
            }.padding()
          }.environmentObject(store).disabled(store.busy).frame(minWidth: 1060, minHeight: 650)
        } else {
          Text("Open a song first.")
        }
      }
      Window("VocalFoundry Effects", id: "effects") {
        ScrollView {
          if store.channel == 4 {
            Effects(t: $store.song.master)
          } else {
            Effects(t: $store.song.tracks[store.channel])
          }
        }.environmentObject(store).disabled(store.busy).frame(minWidth: 910, minHeight: 560)
      }
      Settings { Preferences().environmentObject(store) }
    }
  }
#endif
struct Preferences: View {
  @EnvironmentObject var s: Studio
  @AppStorage("offline") var offline = false
  @AppStorage("appearance") var appearance = "Dark"
  @AppStorage("model") var model = ""
  @AppStorage("effort") var effort = ""
  var body: some View {
    Form {
      Picker("Appearance", selection: $appearance) {
        ForEach(["Dark", "Light", "System"], id: \.self) { Text($0) }
      }
      Toggle("Offline Studio", isOn: $offline)
      Text(
        "Codex is enabled by default. Offline Studio blocks Codex requests. You confirm each creative request before sending."
      )
      .foregroundStyle(.secondary)
      TextField("Codex model (blank for account default)", text: $model)
      Picker("Reasoning", selection: $effort) {
        ForEach(["", "low", "medium", "high"], id: \.self) { Text($0.isEmpty ? "Default" : $0) }
      }
      ForEach(["python", "codex", "comfy", "separator"], id: \.self) { key in
        TextField(
          key,
          text: Binding(
            get: { s.path(key) },
            set: {
              s.settings.set($0, forKey: key)
              s.objectWillChange.send()
            })
        ).onSubmit { if key == "codex" || key == "python" { s.connection() } }
      }
      Diagnostics()
      Text(
        "Use trusted executables only. Comfy points to the local ComfyUI folder. Separator points to the HDemucs checkpoint. Codex uses the CLI account."
      ).font(.caption)
    }.formStyle(.grouped).frame(width: 680, height: 520)
  }
}
struct Workspace: View {
  @EnvironmentObject var s: Studio
  @AppStorage("offline") var offline = false
  @State var drop = false
  let clock = Timer.publish(every: 1 / 30, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 14) {
        Image(systemName: "waveform.badge.mic").font(.title2).foregroundStyle(ink)
        Text("VocalFoundry").font(.title3.bold())
        Divider().frame(height: 18)
        TextField("Song", text: $s.song.title).textFieldStyle(.plain)
        Button {
          s.choose()
        } label: {
          Label("Open", systemImage: "folder")
        }
        Button {
          s.save()
        } label: {
          Label("Save", systemImage: "square.and.arrow.down")
        }.disabled(s.url == nil)
        WorkspaceTools()
        SettingsLink { Image(systemName: "gearshape") }
        Button {
          s.assistant.toggle()
        } label: {
          Label("Assistant", systemImage: "sparkles")
        }.tint(ink)
      }.padding(16)
      Divider()
      HStack(spacing: 8) {
        ForEach(0..<5) { i in
          Button {
            s.mode = false
            s.page = i
          } label: {
            HStack {
              Text(String(format: "%02d", i + 1)).monospacedDigit().foregroundStyle(
                s.page == i ? ink : .secondary)
              Text(steps[i]).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10).background(
              s.page == i ? ink.opacity(0.17) : Color.clear, in: .rect(cornerRadius: 9))
          }.buttonStyle(.plain).disabled(s.song.duration == 0 && i != 0)
        }
      }.padding(.horizontal, 16).padding(.vertical, 9)
      Divider()
      HSplitView {
        if s.song.duration == 0 {
          welcome
        } else {
          VStack(spacing: 0) {
            if s.song.stale == true {
              HStack {
                Label(
                  "Arrangement, words or casting changed. Review existing vocals and backing before export.",
                  systemImage: "exclamationmark.triangle"
                ).foregroundStyle(.orange)
                Button("Reviewed") { s.song.stale = false }
              }.padding(6)
            }
            Transport()
            if s.busy { ProductionDashboard() }
            Divider()
            GeometryReader { content in
              ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 18) {
                  Timeline()
                  if s.mode {
                    HStack {
                      Button(s.compactMixer ? "Show console" : "Hide console") {
                        s.compactMixer.toggle()
                      }
                      Button("Edit pitch") {
                        s.page = 3
                        s.mode = false
                      }
                      Button("Edit song map") {
                        s.page = 0
                        s.mode = false
                      }
                    }
                    if !s.compactMixer { Mixer() }
                  } else {
                    switch s.page {
                    case 0: Arrangement()
                    case 1: Writing()
                    case 2: Casting()
                    case 3: Generation()
                    default: Mixer()
                    }
                  }
                }.disabled(s.busy).frame(
                  width: max(960, content.size.width - 40), alignment: .topLeading
                ).padding(20)
              }
            }
          }.frame(minWidth: 720)
        }
        if s.assistant {
          Assistant().disabled(s.busy).frame(minWidth: 250, idealWidth: 310, maxWidth: 440)
        }
      }
      Divider()
      HStack {
        if s.busy {
          ProgressView().controlSize(.small)
          Button("Stop") { s.cancel() }
        }
        if s.recording {
          Text("Input " + stamp(s.recordedSeconds) + " · " + String(Int(s.inputDB)) + " dB")
            .monospacedDigit()
          Button("Finish recording") { s.toggleRecording() }.tint(.red)
        }
        Text(s.status).lineLimit(1)
        Spacer()
        Button(offline ? "Offline Studio" : s.codexStatus) { s.connection() }
          .buttonStyle(.plain).disabled(offline)
          .foregroundStyle(
            s.codexStatus == "Codex ready" && !offline ? Color.green : Color.secondary
          )
          .help("Check Codex sign-in again. Each creative request requires confirmation.")
        Text("44.1 kHz").monospacedDigit()
      }.font(.caption).foregroundStyle(.secondary).padding(10)
    }.background(Color(nsColor: .windowBackgroundColor)).frame(minWidth: 1080, minHeight: 705)
      .sheet(
        isPresented: Binding(
          get: { s.pendingAudio != nil }, set: { if !$0 { s.pendingAudio = nil } })
      ) {
        if let file = s.pendingAudio { PreviewImport(file: file).environmentObject(s) }
      }
      .onChange(of: offline) { _, _ in s.connection() }
      .onReceive(clock) { _ in s.tick() }
      .alert(
        "VocalFoundry",
        isPresented: Binding(get: { !s.error.isEmpty }, set: { if !$0 { s.error = "" } })
      ) {
        Button("OK") { s.error = "" }
      } message: {
        Text(s.error)
      }
      .dropDestination(for: URL.self) { urls, _ in
        guard let first = urls.first else { return false }
        s.open(first)
        return true
      } isTargeted: {
        drop = $0
      }
  }
  var welcome: some View {
    VStack(spacing: 22) {
      HStack(alignment: .center, spacing: 4) {
        ForEach(0..<64) { i in
          Capsule().fill(colors[i < 24 ? 0 : i < 44 ? 1 : 2].gradient).frame(
            width: 4, height: 8 + abs(sin(Double(i) * 0.45) * sin(Double(i) * 0.109)) * 85)
        }
      }
      Text("Bring in your instrumental").font(.largeTitle.bold())
      Text("Drop a recording here to map its tempo, chords and arrangement.").foregroundStyle(
        .secondary)
      Button("Choose audio or project…") { s.choose() }.buttonStyle(.borderedProminent).tint(ink)
        .controlSize(.large).disabled(s.busy)
      Text("MP3    WAV    AIFF    FLAC    AAC    ALAC").font(.caption.monospaced()).foregroundStyle(
        .secondary)
      if !s.recentAudio.isEmpty {
        Menu("Recent audio") {
          ForEach(s.recentAudio, id: \.self) { path in
            Button(URL(fileURLWithPath: path).lastPathComponent) {
              s.open(URL(fileURLWithPath: path))
            }
          }
        }.frame(width: 190)
      }
      if !s.path("recent").isEmpty {
        Button("Reopen last project") { s.open(URL(fileURLWithPath: s.path("recent"))) }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(ink.opacity(drop ? 0.18 : 0.025))
  }
}
struct Transport: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    HStack(spacing: 16) {
      Button {
        s.seek(0)
      } label: {
        Image(systemName: "backward.end.fill")
      }.accessibilityLabel("Return to beginning")
      Button {
        s.play()
      } label: {
        Image(systemName: s.playing ? "pause.fill" : "play.fill").frame(width: 30)
      }.buttonStyle(.borderedProminent).tint(ink).accessibilityLabel(s.playing ? "Pause" : "Play")
      Button {
        if s.recording {
          s.toggleRecording()
        } else {
          s.stop()
          s.seek(s.start)
        }
      } label: {
        Image(systemName: "stop.fill")
      }.accessibilityLabel("Stop playback or recording")
      Toggle(isOn: $s.loop) { Image(systemName: "repeat") }.toggleStyle(.button).help(
        "Loop selected section"
      ).accessibilityLabel("Loop selected section")
      Text(stamp(s.cursor) + "  /  " + stamp(s.song.duration)).font(
        .system(.body, design: .monospaced))
      Spacer()
      let here = s.song.map(at: s.cursor)
      Text(
        "\(here.bpm,specifier:"%.1f") BPM    \(here.key)    \(here.beats)/4"
      ).foregroundStyle(.secondary)
      Options("Snap", $s.snap, ["Free", "Beat", "Bar"]).frame(width: 132)
      Slider(value: $s.zoom, in: 1...8).frame(width: 85).help("Timeline zoom")
    }.padding(.horizontal, 20).padding(.vertical, 10)
  }
}
struct Timeline: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    let tracks = s.page >= 3 ? (s.song.tracks[3].file.isEmpty ? 3 : 4) : 1
    GeometryReader { proxy in
      let w = proxy.size.width * s.zoom
      let unit = w / s.song.duration
      ScrollView(.horizontal, showsIndicators: s.zoom > 1) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 0) {
            ForEach(s.song.reading.sections.indices, id: \.self) { i in
              let part = s.song.reading.sections[i]
              let stop =
                i + 1 < s.song.reading.sections.count
                ? s.song.reading.sections[i + 1].start : s.song.duration
              Button {
                s.section = i
                s.seek(part.start)
              } label: {
                Text((part.locked ? "◆ " : "") + part.name).font(.caption.bold()).lineLimit(1)
                  .frame(width: max(1, (stop - part.start) * unit - 1), height: 25).background(
                    (s.section == i ? ink : Color.secondary).opacity(s.section == i ? 0.4 : 0.14))
              }.buttonStyle(.plain)
            }
          }
          TimelineRuler(width: w)
          ForEach(0..<tracks, id: \.self) { i in
            let points = s.song.tracks[i].peaks
            Canvas { ctx, size in
              let h = size.height / 2
              let hidden = s.song.silence[i]
              var bars = Path()
              for j in stride(from: 0, to: Int(size.width), by: 2) {
                let sample = Int(Double(j) * s.song.duration * 44100 / size.width)
                if hidden.contains(where: { $0[0] <= sample && sample < $0[1] }) { continue }
                let index = Int(Double(j) * Double(points.count) / size.width)
                let height =
                  points.indices.contains(index) ? max(0.7, min(h, points[index] * h * 1.35)) : 0.4
                bars.move(to: .init(x: Double(j), y: h - height))
                bars.addLine(to: .init(x: Double(j), y: h + height))
              }
              ctx.stroke(bars, with: .color(colors[i]), lineWidth: 1.35)
              var grid = Path()
              for (index, part) in s.song.reading.sections.enumerated() {
                let next =
                  index + 1 < s.song.reading.sections.count
                  ? s.song.reading.sections[index + 1].start : s.song.duration
                let bar =
                  60 * Double(part.beats ?? s.song.meter) / (part.tempo ?? s.song.reading.bpm)
                  * unit
                for j in stride(from: part.start * unit, to: next * unit, by: max(2, bar)) {
                  grid.move(to: .init(x: j, y: 0))
                  grid.addLine(to: .init(x: j, y: size.height))
                }
              }
              ctx.stroke(grid, with: .color(.secondary.opacity(0.3)), lineWidth: 0.6)
            }.frame(width: w, height: tracks == 1 ? 90 : 44).background(colors[i].opacity(0.08))
              .overlay(alignment: .topLeading) {
                Text(s.song.tracks[i].name).font(.caption2).padding(3).background(.thinMaterial)
              }.contentShape(Rectangle()).gesture(
                DragGesture(minimumDistance: 0).onEnded { v in
                  let time = v.location.x / unit

                  s.seek(s.song.snapTime(time, to: s.snap))
                  s.channel = i
                })
          }
        }.overlay(alignment: .leading) {
          Rectangle().fill(.primary).frame(width: 1.4).offset(x: s.cursor * unit).allowsHitTesting(
            false)
        }
      }
    }.frame(height: tracks == 1 ? 177 : CGFloat(87 + tracks * 47))
  }
}

struct TimelineRuler: View {
  @EnvironmentObject var s: Studio
  let width: CGFloat
  var body: some View {
    let parts = s.song.reading.sections
    let scale: Double = Double(width) / max(0.01, s.song.duration)
    ZStack(alignment: .topLeading) {
      Canvas { context, size in
        var right = -1.0
        for c in s.song.reading.chords {
          let x = c.time * scale
          if x >= right {
            context.draw(
              Text(c.name).font(.caption.bold()).foregroundStyle(.secondary),
              at: CGPoint(x: x + 4, y: 1), anchor: .topLeading)
            right = x + 35
          }
        }
        for (i, p) in parts.enumerated() where !p.instrumental {
          let end = i + 1 < parts.count ? parts[i + 1].start : s.song.duration
          let rect = CGRect(
            x: p.start * scale + 4, y: 21, width: max(1, (end - p.start) * scale - 8), height: 17)
          var layer = context
          layer.clip(to: Path(rect))
          layer.draw(
            Text(p.lyrics.replacingOccurrences(of: "\n", with: "  ·  ")).font(.caption),
            at: rect.origin, anchor: .topLeading)
        }
      }
      ForEach(parts.indices, id: \.self) { i in
        if i > 0 && !parts[i].protectedStructure && !parts[i - 1].protectedStructure {
          Capsule().fill(ink.opacity(0.65)).frame(width: 5, height: 38).contentShape(
            Rectangle().inset(by: -3)
          )
          .gesture(
            DragGesture().onEnded { v in
              let lower = parts[i - 1].start + 0.1
              let upper = (i + 1 < parts.count ? parts[i + 1].start : s.song.duration) - 0.1
              guard upper > lower else { return }
              let time = parts[i].start + Double(v.translation.width) / scale

              s.checkpoint()
              s.song.reading.sections[i].start = min(
                upper, max(lower, s.song.snapTime(time, to: s.snap)))
            }
          ).offset(x: scale * parts[i].start - 2.5).help("Drag section boundary")
        }
      }
    }.frame(width: width, height: 40)
  }
}
