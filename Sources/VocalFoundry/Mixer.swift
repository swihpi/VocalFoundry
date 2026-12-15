import SwiftUI

struct Assistant: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("Creative assistant", systemImage: "sparkles").font(.title3.bold())
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(s.song.history.indices, id: \.self) { i in
            Text(s.song.history[i]).textSelection(.enabled).padding(10).background(
              (i % 2 == 0 ? ink : Color.secondary).opacity(0.13), in: .rect(cornerRadius: 10))
          }
          if !s.streaming.isEmpty {
            Text(s.streaming).textSelection(.enabled).foregroundStyle(.secondary)
          }
          if let r = s.reply {
            ForEach(r.sections ?? [], id: \.index) { c in
              Text(c.name ?? "").bold()
              Text(c.lyrics ?? "")
            }
            ForEach(r.actions ?? [], id: \.parameter) { a in
              Text("Track \(a.track+1)   \(a.parameter)   \(a.value,specifier:"%.2f")")
            }
            if let op = r.operation {
              Text("Proposed action · " + op.kind + " · region " + String(op.section + 1)).bold()
              Text(op.direction ?? "")
              if let value = op.value { Text("Value " + String(value)) }
              if op.kind == "regenerate" { Text("Applying this starts a local neural render.") }
            }
            HStack {
              Button("Apply") { s.accept() }.disabled(s.busy).buttonStyle(.borderedProminent)
              Button("Dismiss") { s.reply = nil }
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }
      TextField("Describe a change…", text: $s.question, axis: .vertical).lineLimit(3...7)
      Button("Send to Codex") { s.ask(s.question) }.disabled(
        s.busy || s.question.isEmpty || s.url == nil)
      Button("Check App Server") { s.connection() }.disabled(s.busy || s.url == nil)
      if !s.usage.isEmpty { Text(s.usage).font(.caption.monospacedDigit()) }
      Text("Text and project measurements only. Review proposed edits before applying.").font(
        .caption
      ).foregroundStyle(.secondary)
    }.padding(16)
  }
}
struct Knob: View {
  var label: String
  @Binding var value: Double
  var range: ClosedRange<Double>
  var reset = 0.0
  var color = ink
  @State private var initial: Double?
  var pct: Double {
    min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))
  }
  var body: some View {
    VStack(spacing: 4) {
      ZStack {
        Circle().trim(from: 0, to: 0.76).stroke(.secondary.opacity(0.3), lineWidth: 3)
        Circle().trim(from: 0, to: 0.76 * pct).stroke(color, lineWidth: 3)
        Circle().fill(
          .linearGradient(
            colors: [Color(white: 0.33), Color(white: 0.12)], startPoint: .leading,
            endPoint: .trailing)
        ).padding(4).shadow(radius: 2)
        Capsule().fill(.white).frame(width: 2, height: 9).offset(y: -10).rotationEffect(
          .degrees(90 + pct * 273.6))
      }.rotationEffect(.degrees(133.2)).frame(width: 40, height: 40).contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 1).onChanged { v in
            if initial == nil { initial = value }
            let factor = NSEvent.modifierFlags.contains(.shift) ? 750.0 : 136.0
            value = min(
              range.upperBound,
              max(
                range.lowerBound,
                (initial ?? value) - v.translation.height * (range.upperBound - range.lowerBound)
                  / factor))
          }.onEnded { _ in initial = nil }
        )
        .onTapGesture(count: 2) { value = reset }
        .overlay(
          WheelCapture { delta in
            value = min(
              range.upperBound,
              max(range.lowerBound, value + delta * (range.upperBound - range.lowerBound) / 100))
          })
      Text(label).font(.caption).foregroundStyle(.secondary)
      TextField(
        label,
        value: Binding(
          get: { value }, set: { value = min(range.upperBound, max(range.lowerBound, $0)) }),
        format: .number.precision(.fractionLength(0...1))
      ).multilineTextAlignment(.center).textFieldStyle(.plain).font(.caption.monospacedDigit())
    }.frame(minWidth: 48).help(
      "\(label) · \(value.formatted(.number.precision(.fractionLength(0...2)))) · Shift for fine adjustment · Double-click to reset"
    )
    .accessibilityElement(children: .combine).accessibilityLabel(label)
    .accessibilityValue(value.formatted()).accessibilityAdjustableAction { direction in
      let step = (range.upperBound - range.lowerBound) / 100
      value = min(
        range.upperBound, max(range.lowerBound, value + (direction == .increment ? step : -step)))
    }
  }
}
struct StripView: View {
  @Binding var t: Strip
  let i: Int
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(spacing: 13) {
      Capsule().fill(colors[i]).frame(height: 3)
      Text(t.name).font(.headline)
      HStack {
        Toggle("M", isOn: $t.mute).accessibilityLabel("Mute " + t.name)
        if i != 4 { Toggle("S", isOn: $t.solo).accessibilityLabel("Solo " + t.name) }
        Toggle("Dry", isOn: $t.bypass)
      }.toggleStyle(.button).controlSize(.small)
      HStack {
        Knob(label: "Low", value: $t.low, range: -12...12)
        Knob(label: "Mid", value: $t.mid, range: -12...12)
        Knob(label: "High", value: $t.high, range: -12...12)
      }
      HStack {
        Knob(label: "Room", value: $t.reverb, range: 0...100)
        Knob(label: "Chorus", value: $t.chorus, range: 0...100)
        Knob(label: "Delay", value: $t.delay, range: 0...100)
      }
      HStack {
        Knob(label: "Pan", value: $t.pan, range: -1...1)
        Slider(value: $t.volume, in: -60...6).frame(width: 124).rotationEffect(.degrees(-90)).frame(
          width: 44, height: 130
        ).tint(colors[i]).accessibilityLabel(t.name + " volume").accessibilityValue(
          "\(t.volume,specifier:"%.1f") decibels")
        ZStack(alignment: .bottom) {
          Capsule().fill(.secondary.opacity(0.15))
          Capsule().fill(
            LinearGradient(
              colors: [.green, .mint, .yellow, .orange], startPoint: .bottom, endPoint: .top)
          ).frame(height: 126 * max(0, min(1, 1 + log10(max(s.meters[i], 0.0001)) / 3)))
        }.frame(width: 9, height: 126)
      }
      if s.meters[i] >= 1 { Text("CLIP").font(.caption.bold()).foregroundStyle(.red) }
      Text("\(t.volume,specifier:"%.1f") dB").font(.body.monospacedDigit()).onTapGesture(count: 2) {
        t.volume = 0
      }
      Text("RMS \(20*log10(max(s.levels[i],0.00001)),specifier:"%.1f") dB").font(
        .caption.monospacedDigit())
      Button("Channel settings") { s.channel = i }
    }.padding(12).background(
      colors[i].opacity(s.channel == i ? 0.13 : 0.045), in: .rect(cornerRadius: 12))
  }
}
struct Effects: View {
  @EnvironmentObject var studio: Studio
  func setting(_ path: WritableKeyPath<Strip, Double?>, _ defaultValue: Double) -> Binding<Double> {
    Binding(get: { t[keyPath: path] ?? defaultValue }, set: { t[keyPath: path] = $0 })
  }

  @Binding var t: Strip
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text(t.name).font(.headline)
        Spacer()
        Picker("Reverb", selection: $t.room) {
          ForEach(0..<7) { i in
            Text(
              [
                "Small room", "Medium room", "Large room", "Plate", "Medium hall", "Large hall",
                "Cathedral",
              ][i]
            ).tag(i)
          }
        }.frame(width: 220)
        Menu("Presets") {
          Button("Intimate") {
            t.cut = 85
            t.high = 2
            t.reverb = 7
            t.room = 0
            t.threshold = -16
          }
          Button("Power ballad") {
            t.cut = 95
            t.mid = 2
            t.reverb = 16
            t.room = 3
            t.delay = 9
            t.chorus = 7
            t.threshold = -19
          }
          Button("Wide harmonies") {
            t.reverb = 24
            t.room = 5
            t.chorus = 24
            t.high = 3
            t.cut = 150
          }
          Button("Reset effects") {
            let v = t
            t = Strip(
              name: v.name, takes: v.takes, active: v.active, volume: v.volume, pan: v.pan,
              mute: v.mute, solo: v.solo)
          }
        }
      }
      InsertEditor(t: $t)
      HStack {
        Text("Bypass")
        ForEach(["EQ", "Dynamics", "Chorus", "Delay", "Reverb"], id: \.self) { name in
          Toggle(
            name,
            isOn: Binding(
              get: { t.disabledEffects?.contains(name) == true },
              set: { flag in
                var list = Set(t.disabledEffects ?? [])
                if flag { list.insert(name) } else { list.remove(name) }
                t.disabledEffects = Array(list)
              })
          ).toggleStyle(.button)
        }
      }
      DisclosureGroup("Room reflections and dynamics") {
        Toggle(
          "Customize reverb reflections",
          isOn: Binding(get: { t.matrixRoom == true }, set: { t.matrixRoom = $0 }))
        if t.matrixRoom == true {
          HStack {
            Knob(label: "Echo tail s", value: setting(\.decay, 2.4), range: 0.4...10, reset: 2.4)
            Knob(label: "Pre ms", value: setting(\.preDelay, 16), range: 1...30, reset: 16)
            Knob(label: "Late ms", value: setting(\.reflectionTime, 55), range: 30...100, reset: 55)
            Knob(label: "Damping", value: setting(\.damping, 0.5), range: 0...0.9, reset: 0.5)
            Knob(label: "Reflections", value: setting(\.density, 0.8), range: 0...1, reset: 0.8)
          }
        }
        HStack {
          Knob(label: "Headroom dB", value: setting(\.headroom, 5), range: 0.1...40, reset: 5)
          Knob(
            label: "Gate dB", value: setting(\.gateThreshold, -60), range: -80 ... -10, reset: -60)
          Knob(label: "Expansion", value: setting(\.expansion, 1), range: 1...10, reset: 1)
        }
      }
      PresetLibrary(strip: $t)
      Macros(t: $t)
      EQPlot(t: $t)
      DisclosureGroup("Additional EQ, modulation and dynamics") {
        HStack {
          ForEach(0..<6) { i in
            Toggle(
              ["HP", "Low", "Mid", "High", "Bell 2", "LP"][i],
              isOn: Binding(
                get: { !(t.disabledBands ?? []).contains(i) },
                set: { enabled in
                  var off = Set(t.disabledBands ?? [])
                  if enabled { off.remove(i) } else { off.insert(i) }
                  t.disabledBands = Array(off).sorted()
                }))
          }
          Menu("Sync delay") {
            ForEach(["Quarter", "Eighth", "Dotted eighth", "Eighth triplet"].indices, id: \.self) {
              i in
              Button(["Quarter", "Eighth", "Dotted eighth", "Eighth triplet"][i]) {
                t.delayTime = min(
                  1800, 60000 / studio.song.reading.bpm * [1.0, 0.5, 0.75, 1.0 / 3][i])
              }
            }
          }.fixedSize()
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
          Knob(label: "Bell 2 Hz", value: setting(\.bellHz, 3500), range: 80...16000, reset: 3500)
          Knob(label: "Bell 2 dB", value: setting(\.bellDB, 0), range: -12...12)
          Knob(label: "Bell 2 Q", value: setting(\.bellQ, 1), range: 0.5...6, reset: 1)
          Knob(label: "LP Hz", value: setting(\.lowPass, 20000), range: 500...20000, reset: 20000)
          Knob(label: "Rate Hz", value: setting(\.chorusRate, 0.65), range: 0.1...5, reset: 0.65)
          Knob(label: "Chorus FB %", value: setting(\.chorusFeedback, 4), range: -60...60, reset: 4)
          Knob(
            label: "Echo LP Hz", value: setting(\.echoCut, 15000), range: 300...20000, reset: 15000)
          Knob(label: "Makeup dB", value: setting(\.makeup, 0), range: -12...12)
        }
      }
      Automation(t: $t)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 74))]) {
        Knob(label: "HP Hz", value: $t.cut, range: 20...500, reset: 20)
        Knob(label: "Mid Hz", value: $t.frequency, range: 180...8000, reset: 1800)
        Knob(label: "Q", value: $t.q, range: 0.5...6, reset: 1)
        Knob(label: "Echo ms", value: $t.delayTime, range: 1...1800, reset: 326)
        Knob(label: "Feedback", value: $t.feedback, range: 0...90, reset: 16)
        Knob(label: "Depth ms", value: $t.depth, range: 2...32, reset: 8)
        Knob(label: "Comp dB", value: $t.threshold, range: -45...0)
        Knob(label: "Attack ms", value: $t.attack, range: 1...100, reset: 12)
        Knob(label: "Release ms", value: $t.release, range: 10...500, reset: 120)
      }
    }.padding(14).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 12))
  }
}
struct Mixer: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    Group {
      HStack {
        Text("Console").font(.title2.bold())
        MasterProfiles()
        Spacer()
        Options("Format", $s.format, ["mp3", "wav", "aiff", "flac", "m4a", "alac"]).frame(
          width: 130)
        if ["mp3", "m4a"].contains(s.format) {
          Picker("kbps", selection: $s.bitrate) {
            ForEach([128, 192, 256, 320], id: \.self) { Text(String($0)) }
          }.frame(width: 126)
        } else if s.format != "flac" {
          Picker("Bit", selection: $s.depth) {
            Text("16").tag(16)
            Text("24").tag(24)
            Text("32 float").tag(32)
          }.frame(width: 100)
        }
        Picker("Hz", selection: $s.sampleRate) {
          ForEach([44100, 48000], id: \.self) { Text(String($0)) }
        }.frame(width: 130)
        Button("Export mix…") {
          if let u = s.destination(s.song.title + "." + (s.format == "alac" ? "m4a" : s.format)) {
            s.render(u)
          }
        }.buttonStyle(.borderedProminent).tint(ink).disabled(s.busy)
      }
      HStack {
        Picker("Master", selection: $s.loudness) {
          Text("As mixed").tag(0)
          Text("Streaming  −14 LUFS").tag(-14)
          Text("Dynamic  −18 LUFS").tag(-18)
          Text("Pop  −12 LUFS").tag(-12)
          Text("−16 LUFS").tag(-16)
          Text("−17 LUFS").tag(-17)
        }.frame(width: 235)
        Button("Suggest balance") { s.balance() }.disabled(s.busy)
        Button("Measure mix") { s.render(s.dir, measure: true) }
        Menu("Export stems") {
          Button("Unmastered stereo mix") {
            if let out = s.destination(s.song.title + " Unmastered.wav") {
              s.render(out, unmastered: true)
            }
          }
          ForEach(0..<4) { i in
            if !s.song.tracks[i].file.isEmpty {
              Button(s.song.tracks[i].name + " • dry") { s.exportStem(i) }
              Button(s.song.tracks[i].name + " • processed") {
                if let u = s.destination(s.song.tracks[i].name + " FX.wav") {
                  s.render(u, only: [i])
                }
              }
            }
          }
          Button("Vocals only") {
            if let u = s.destination("Vocals.wav") { s.render(u, only: [1, 2, 3]) }
          }
          Button("AAF • dry tracks") {
            if let u = s.destination(s.song.title + ".aaf") {
              s.run(
                "aaf",
                [
                  "output": u.path, "silence": s.song.silence,
                  "files": s.song.tracks.map { $0.file },
                ]
              ) { _ in
                s.status = "AAF saved"
              }
            }
          }
        }.frame(width: 150)
        Spacer()
        TextField("Snapshot name", text: $s.snapshotTitle).frame(width: 135)
        Button("Snapshot") { s.snapshot() }
        Menu("Restore") {
          ForEach(s.snapshots, id: \.self) { name in Button(name) { s.restore(name) } }
        }.frame(width: 88).disabled(s.snapshots.isEmpty)
      }.disabled(s.busy)
      if !s.report.isEmpty { Text(s.report).foregroundStyle(.secondary).textSelection(.enabled) }
      HStack(alignment: .top, spacing: 9) {
        ForEach(0..<(s.song.tracks[3].file.isEmpty ? 3 : 4), id: \.self) { i in
          StripView(t: $s.song.tracks[i], i: i)
        }
        StripView(t: $s.song.master, i: 4)
      }
      if s.channel == 4 {
        Effects(t: $s.song.master)
      } else {
        Effects(t: $s.song.tracks[s.channel])
      }
      HStack {
        TextField("Artist", text: $s.song.artist)
        TextField("Album", text: $s.song.album)
        TextField("Genre", text: $s.song.genre)
      }
      DisclosureGroup("Additional export tags") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220))]) {
          ForEach(["composer", "lyricist", "date", "comment", "copyright"], id: \.self) { field in
            TextField(
              field.capitalized,
              text: Binding(
                get: { s.song.metadata?[field] ?? "" },
                set: { v in
                  var m = s.song.metadata ?? [:]
                  m[field] = v.isEmpty ? nil : v
                  s.song.metadata = m
                }))
          }
        }
      }
      Takes()
    }
  }
}
