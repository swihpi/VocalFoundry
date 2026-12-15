import SwiftUI

struct Options: View {
  let label: String
  @Binding var value: String
  let items: [String]
  init(_ label: String, _ value: Binding<String>, _ items: [String]) {
    self.label = label
    self._value = value
    self.items = items
  }
  var body: some View {
    Picker(label, selection: $value) { ForEach(items, id: \.self) { Text($0) } }
  }
}
struct Next: View {
  @EnvironmentObject var s: Studio
  var text: String
  var body: some View {
    HStack {
      Spacer()
      Button(text) {
        s.save()
        s.page = min(4, s.page + 1)
      }.buttonStyle(.borderedProminent).tint(ink).controlSize(.large)
    }
  }
}
struct Arrangement: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    Group {
      HStack {
        Text("Arrangement").font(.title2.bold())
        Spacer()
        Text("BPM")
        TextField("Tempo", value: $s.song.reading.bpm, format: .number).frame(width: 60).onChange(
          of: s.song.reading.bpm
        ) { _, v in s.song.reading.bpm = min(300, max(20, v)) }
        Options(
          "Key", $s.song.reading.key,
          ["major", "minor"].flatMap { m in
            "C C# D Eb E F F# G Ab A Bb B".split(separator: " ").map { String($0) + " " + m }
          }
        ).frame(width: 140)
        Picker("Beats", selection: $s.song.meter) {
          ForEach([2, 3, 4, 6], id: \.self) { Text(String($0)) }
        }.frame(width: 100)
        Button("Interpret with Codex") {
          s.ask(
            "Interpret the measured arrangement, likely genre, mood, possible themes, ranges and vocal entry points. Suggest corrections and keep lyrics unchanged."
          )
        }
      }
      Text(
        "Estimated sections · confirm by ear     Pulse correlation \(s.song.reading.confidence,specifier:"%.2f")     Peak \(20*log10(max(s.song.reading.peak,0.00001)),specifier:"%.1f") dBFS     RMS \(20*log10(max(s.song.reading.rms,0.00001)),specifier:"%.1f") dBFS"
      ).foregroundStyle(.secondary)
      if !s.song.summary.isEmpty { Text(s.song.summary).textSelection(.enabled) }
      DisclosureGroup("Estimated chords · edit a symbol to correct it") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))]) {
          ForEach(s.song.reading.chords.indices, id: \.self) { i in
            VStack {
              Button(stamp(s.song.reading.chords[i].time)) { s.seek(s.song.reading.chords[i].time) }
                .buttonStyle(.plain)
              TextField("Chord", text: $s.song.reading.chords[i].name)
            }
          }
        }
      }
      if let windows = s.song.reading.pulse {
        DisclosureGroup(
          "Local tempo estimates · \(s.song.reading.dynamics ?? 0,specifier:"%.1f") dB envelope range"
        ) {
          Text(
            "Tap an estimate to listen. These local measurements do not warp the audio or change the ruler."
          ).font(.caption)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 118))]) {
            ForEach(windows.indices, id: \.self) { i in
              Button("\(stamp(windows[i].time)) · \(windows[i].bpm,specifier:"%.1f")") {
                s.seek(windows[i].time)
              }
            }
          }
        }
      }
      DisclosureGroup("Section map · review tempo, key, meter and possible solos") {
        ForEach(s.song.reading.sections.indices, id: \.self) { i in
          SectionMapRow(part: $s.song.reading.sections[i])
        }
        Text(
          "Changes affect grid snapping, melody and synthesis. Different vocal maps render separately. Existing audio stays in place."
        ).font(.caption)
      }
      ForEach(s.song.reading.sections.indices, id: \.self) { i in PartRow(i: i) }
      Next(text: "Approve arrangement  →  Lyrics")
    }
  }
}
struct PartRow: View {
  @EnvironmentObject var s: Studio
  var i: Int
  var body: some View {
    let p = s.song.reading.sections[i]
    let stop =
      i + 1 < s.song.reading.sections.count ? s.song.reading.sections[i + 1].start : s.song.duration
    HStack {
      Button {
        s.section = i
        s.seek(p.start)
        if !s.playing { s.play() }
      } label: {
        Image(systemName: "play.circle.fill").foregroundStyle(ink)
      }
      Text(stamp(p.start)).monospacedDigit()
      if i > 0 {
        let low = s.song.reading.sections[i - 1].start + 0.1
        Stepper(
          "", value: $s.song.reading.sections[i].start, in: low...max(low, stop - 0.1), step: 0.1
        ).labelsHidden().disabled(
          p.protectedStructure || s.song.reading.sections[i - 1].protectedStructure)
      }
      TextField("Section", text: $s.song.reading.sections[i].name).disabled(p.locked)
      Text(
        "\((stop-p.start)*(p.tempo ?? s.song.reading.bpm)/60/Double(p.beats ?? s.song.meter),specifier:"%.1f") bars"
      )
      .frame(width: 76)
      Toggle("Instrumental", isOn: $s.song.reading.sections[i].instrumental).disabled(
        p.protectedStructure)
      Button("Split at cursor") {
        s.checkpoint()
        var copy = p
        copy.start = s.cursor
        copy.lyrics = ""
        s.song.reading.sections.insert(copy, at: i + 1)
        for j in s.song.reading.sections.indices { s.song.reading.sections[j].repeatOf = nil }
      }.disabled(p.protectedStructure || s.cursor <= p.start + 0.25 || s.cursor >= stop - 0.25)
      Button("Merge") {
        s.checkpoint()
        s.section = 0
        s.song.reading.sections[i - 1].lyrics += "\n" + p.lyrics
        s.song.reading.sections.remove(at: i)
        for j in s.song.reading.sections.indices { s.song.reading.sections[j].repeatOf = nil }
      }.disabled(
        i == 0 || p.protectedStructure
          || (i > 0 && s.song.reading.sections[i - 1].protectedStructure))
      Menu("Protect") {
        Toggle(
          "Lyrics",
          isOn: Binding(
            get: { p.lyricsLocked == true }, set: { s.song.reading.sections[i].lyricsLocked = $0 }))
        Toggle(
          "Melody",
          isOn: Binding(
            get: { p.melodyLocked == true }, set: { s.song.reading.sections[i].melodyLocked = $0 }))
        Toggle(
          "Performance",
          isOn: Binding(
            get: { p.performanceLocked == true },
            set: { s.song.reading.sections[i].performanceLocked = $0 }))
      }.disabled(p.locked).fixedSize()
      Lock(i: i)
    }.padding(9).background(
      (s.section == i ? ink : Color.secondary).opacity(0.09), in: .rect(cornerRadius: 7))
  }
}
struct Lock: View {
  @EnvironmentObject var s: Studio
  var i: Int
  var body: some View {
    Button {
      s.song.reading.sections[i].locked.toggle()
    } label: {
      Image(systemName: s.song.reading.sections[i].locked ? "lock.fill" : "lock.open")
    }.help("Preserve lyrics and performance during regeneration")
  }
}
struct Writing: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    Group {
      Text("What should the song be about?").font(.title2.bold())
      TextEditor(text: $s.song.brief).font(.body).frame(height: 72).padding(7).background(
        .quaternary, in: .rect(cornerRadius: 8))
      HStack {
        Options(
          "Language", $s.song.language,
          ["en", "ro", "nl", "de", "fr", "es", "it", "pt", "ja", "ko", "zh"])
        Options(
          "Style", $s.song.style,
          ["Conversational", "Poetic", "Narrative", "Cinematic", "Direct", "Custom"])
        Options(
          "Voice", $s.song.point, ["First person", "Second person", "Third person", "Alternating"])
        TextField("Mood, rhyme, intensity…", text: $s.song.mood)
      }
      DisclosureGroup("Songwriting direction") {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 290))]) {
          ForEach(directionChoices.indices, id: \.self) { i in
            let (field, values) = directionChoices[i]
            Options(
              field,
              Binding(
                get: { s.song.writing?[field] ?? "Open" },
                set: { v in
                  var settings = s.song.writing ?? [:]
                  settings[field] = v == "Open" ? nil : v
                  s.song.writing = settings
                }), ["Open"] + values)
          }
        }
      }
      HStack {
        Menu("Adapt") {
          Button("Improve existing words") {
            s.ask("Improve lyrical flow and stresses while preserving the story and locked lines.")
          }
          Button("Suggest backing responses") {
            s.ask(
              "Suggest separate call-and-response backing lyrics with times. Advice only, preserve lead lyrics."
            )
          }
          Button("Translate for singing") {
            s.ask(
              "Translate and adapt the approved words in unlocked sections into " + s.song.language
                + ". Keep word stresses and line lengths singable.")
          }
          Button("Finish unfinished lyrics") {
            s.ask(
              "Fill only gaps in my existing lyrics, respecting existing words and all locked sections."
            )
          }
          Button("Alternate chorus") {
            s.ask("Rewrite only unlocked chorus sections. Preserve syllable counts.")
          }
          Button("Duet dialogue") {
            s.ask(
              "Write a dialogue following A and B assignments for each part. Do not label lines with singer names."
            )
          }
          Button("Title ideas") {
            s.ask("Suggest three memorable song titles without changing the lyrics.")
          }
        }.frame(width: 100)
        Button("Suggest 3 directions") {
          s.ask(
            "Propose three distinct song concepts, titles and hooks using the measured structure. Advice only."
          )
        }
        Button("Write to arrangement") {
          s.ask(
            "Write original, singable lyrics for every unlocked vocal section. Derive a subject if blank. Respect duration, repeated chorus, rests, word stress and language. Return sections."
          )
        }
        Button("Review lyrics") {
          s.ask(
            "Assess lyrical continuity, stress, breathing, rhymes, pronunciation and syllable density by section. Advice only."
          )
        }
        Spacer()
        Button("TXT") { s.lyrics(false) }
        Button("LRC") { s.lyrics(true) }.help("Approximate line timing")
      }
      ForEach(s.song.reading.sections.indices, id: \.self) { i in
        let p = s.song.reading.sections[i]
        if !p.instrumental {
          VStack(alignment: .leading) {
            HStack {
              Button(p.name + "   " + stamp(p.start)) {
                s.seek(p.start)
                s.section = i
              }
              let duration =
                (i + 1 < s.song.reading.sections.count
                  ? s.song.reading.sections[i + 1].start : s.song.duration) - p.start
              Text(
                "\(duration,specifier:"%.1f") s · \(duration*(p.tempo ?? s.song.reading.bpm)/60/Double(p.beats ?? s.song.meter),specifier:"%.1f") bars · Singer \(p.singer) · ≈\(p.syllables) syllables · ≈\(Double(p.syllables)/3.2,specifier:"%.1f") s"
              )
              .help(
                "Rough vowel-group count and a reference rate of 3.2 syllables per second. Most useful for English."
              )
              .foregroundStyle(.secondary)
              Spacer()
              Menu("Versions") {
                Button("Keep current lyrics") {
                  var versions = p.variants ?? []
                  versions.append(p.lyrics)
                  s.song.reading.sections[i].variants = Array(versions.suffix(24))
                }
                ForEach((p.variants ?? []).indices, id: \.self) { j in
                  if let words = p.variants?[j] {
                    Button(String(words.prefix(52))) {
                      s.checkpoint()
                      s.song.reading.sections[i].lyrics = words
                    }
                  }
                }
              }.fixedSize().disabled(p.locked || p.lyricsLocked == true)
              Button("Rewrite") {
                s.section = i
                s.ask("Rewrite only section index \(i). Preserve other lyrics.")
              }.disabled(p.locked || p.lyricsLocked == true)
              Lock(i: i)
            }
            if let repeatOf = p.repeatOf, s.song.reading.sections.indices.contains(repeatOf),
              repeatOf < i
            {
              Button("Copy earlier words from " + stamp(s.song.reading.sections[repeatOf].start)) {
                s.checkpoint()
                s.song.reading.sections[i].lyrics = s.song.reading.sections[repeatOf].lyrics
              }.disabled(p.protectedStructure || s.song.reading.sections[repeatOf].lyrics.isEmpty)
            }
            TextEditor(text: $s.song.reading.sections[i].lyrics).frame(height: 102).font(
              .system(size: 15)
            ).disabled(p.locked || p.lyricsLocked == true)
            DictionEditor(part: $s.song.reading.sections[i]).disabled(
              p.locked || p.lyricsLocked == true)
          }.padding(12).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
      }
      Next(text: "Approve lyrics  →  Vocals")
    }
  }
}
struct Casting: View {
  @EnvironmentObject var s: Studio
  @AppStorage("customProfiles") var profiles = Data()
  var body: some View {
    Group {
      HStack {
        Text("Vocal direction").font(.title2.bold())
        Spacer()
        TextField("Genre", text: $s.song.genre).frame(width: 240)
      }
      HStack(alignment: .top) {
        ForEach(0..<2) { i in
          let p = $s.song.profiles[i]
          VStack(alignment: .leading, spacing: 10) {
            Text(i == 0 ? "Singer A" : "Singer B").font(.headline).foregroundStyle(
              i == 0 ? ink : .orange)
            HStack {
              Picker("Profile", selection: p.name) {
                ForEach(Profile.library.keys.sorted(), id: \.self) { Text($0) }
              }.onChange(of: p.wrappedValue.name) { _, name in
                if let c = Profile.library[name] {
                  p.wrappedValue.character = c
                  p.wrappedValue.gender = Profile.male.contains(name) ? "Male" : "Female"
                }
              }
              Options("", p.gender, ["Female", "Male"])
            }
            TextField("Character and register", text: p.character)
            ForEach(["Emotion", "Power", "Vibrato", "Breath", "Rasp"].indices, id: \.self) { j in
              let vals = [p.emotion, p.power, p.vibrato, p.breath, p.rasp]
              HStack {
                Text(["Emotion", "Power", "Vibrato", "Breath", "Rasp"][j]).frame(
                  width: 76, alignment: .leading)
                Slider(value: vals[j], in: 0...100)
                Text("\(Int(vals[j].wrappedValue))%").monospacedDigit().frame(width: 44)
              }
            }
            TextField(
              "Accent, age, warmth, articulation, ornamentation…", text: p.details, axis: .vertical)
          }.padding(14).background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
        }
      }
      HStack {
        Button("Save pair") { profiles = (try? JSONEncoder().encode(s.song.profiles)) ?? Data() }
        Button("Recall pair") {
          if let p = try? JSONDecoder().decode([Profile].self, from: profiles), p.count == 2 {
            s.song.profiles = p
          }
        }.disabled(profiles.isEmpty)
        Text("Creative prompts • voice identity may vary across takes.").foregroundStyle(.secondary)
      }
      ForEach(s.song.reading.sections.indices, id: \.self) { i in
        let p = s.song.reading.sections[i]
        if !p.instrumental {
          HStack {
            Text(p.name).frame(width: 120, alignment: .leading)
            Options("Singer", $s.song.reading.sections[i].singer, ["A", "B", "Both"]).frame(
              width: 160
            )
            .disabled(p.locked || p.performanceLocked == true)
            Options(
              "Backing", $s.song.reading.sections[i].harmony, ["Auto", "Off"] + harmonyOptions
            ).frame(width: 240).disabled(p.locked || p.performanceLocked == true)
            Spacer()
            Lock(i: i)
          }
        }
      }
      Text(
        "Auto adds harmony on choruses. For a duet, render A and B separately with the assignments above."
      ).foregroundStyle(.secondary)
      HStack {
        Text("Audition").font(.headline)
        Options("Singer", $s.role, ["A", "B"]).frame(width: 120)
        ForEach([10, 20, 30], id: \.self) { len in
          Button("\(len)s from cursor") {
            s.scope = "Selection"
            s.preview = Double(len)
            s.page = 3
            s.process("generate")
          }.disabled(s.busy)
        }
        Button("Selected section") {
          s.scope = "Section"
          s.page = 3
          s.process("generate")
        }.disabled(s.busy)
      }
      Next(text: "Approve casting  →  Generate")
    }
  }
}
struct Generation: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    Group {
      AutomaticControls().onAppear {
        if s.song.reading.sections.indices.contains(s.section),
          s.song.reading.sections[s.section].instrumental
        {
          s.focusVocal()
        }
      }
      DisclosureGroup("Manual performance controls") {
        HStack {
          Text("Performance").font(.title2.bold())
          Spacer()
          Options("Singer", $s.role, ["A", "B"]).frame(width: 130)
          Options("Range", $s.scope, ["Full song", "Section", "Selection"]).frame(width: 200)
          if s.scope == "Selection" {
            Stepper(
              "\(s.preview,specifier:"%.1f") s from cursor", value: $s.preview, in: 0.1...300,
              step: 0.1)
          }
        }
        HStack {
          Picker("Quality", selection: $s.song.steps) {
            Text("Draft · 4 steps").tag(4)
            Text("Turbo · 8 steps").tag(8)
            Text("Extended · 12 steps").tag(12)
          }.frame(width: 200)
          Text("Reference")
          Slider(value: $s.song.strength, in: 0.1...0.98)
          TextField(
            "Seed",
            value: Binding(
              get: { s.song.seed }, set: { s.song.seed = min(999_999_999, max(0, $0)) }),
            format: .number
          ).frame(width: 90)
          Button("New seed") { s.song.seed = Int.random(in: 1...9_999_999) }
        }
        if s.scope == "Selection" {
          DisclosureGroup("Repair a phrase using the current singer") {
            Text(
              "Place the cursor at the first consonant and set the duration above. The whole section supplies context. Only the selection is replaced in a new take. Enter the full section with optional phonetic spelling. Saved lyrics stay unchanged."
            ).font(.caption)
            TextField(
              "Optional full section for this render", text: $s.pronunciation, axis: .vertical
            ).lineLimit(2...6)
            HStack {
              Button("Load section words") {
                s.pronunciation =
                  s.song.reading.sections.last(where: { $0.start <= s.cursor })?.lyrics ?? ""
              }
              Button("Render phrase") { s.process("generate", ["punch": true]) }.disabled(
                s.busy || s.song.tracks[s.role == "A" ? 1 : 3].file.isEmpty)
            }
          }.onChange(of: s.song.map(at: s.cursor).start) { _, _ in s.pronunciation = "" }
            .onDisappear { s.pronunciation = "" }
        }
        if !s.song.guide.isEmpty {
          Toggle(
            "Guide already contains the instrumental",
            isOn: Binding(get: { s.song.mixedGuide == true }, set: { s.song.mixedGuide = $0 }))
        }
        HStack {
          Button(s.recording ? "Finish recording" : "Record melody guide") { s.toggleRecording() }
            .disabled(s.busy)
          if !s.song.guide.isEmpty { Toggle("Include one beat of guide pickup", isOn: $s.pickup) }
          Toggle("Temporary word-timed guide", isOn: $s.wordGuide).disabled(!s.song.guide.isEmpty)
            .help(
              "Uses local system speech only to cue the singing model. Disable to use instrumental guide tones."
            )
        }
        HStack {
          Button(s.song.guide.isEmpty ? "Import vocal guide" : "Replace guide") { s.choose(4) }
          if !s.song.guide.isEmpty { Button("Detach guide") { s.song.guide = "" } }
          Menu("Compose guide") {
            ForEach(0..<3) { idx in
              Button("Variation " + String(idx + 1)) { s.process("melody", ["seed": idx]) }
            }
            Button("Hear guide as a take") {
              s.channel = 1
              s.process("audition")
            }
          }.frame(width: 142)
          Button("MIDI in") {
            let p = NSOpenPanel()
            if p.runModal() == .OK, let u = p.url { s.process("midi", ["source": u.path]) }
          }
          Button("MIDI out") { s.process("saveMidi") }
          Spacer()
          Menu("Generate take") {
            Button("One performance") { s.process("generate") }
            if s.scope == "Full song" {
              Button("One pass per vocal section") { s.process("generate", ["bySection": true]) }
            }
            Button("Studio · assess three and select a candidate") {
              s.process("generate", ["rank": true], remaining: 3)
            }
            Button("Three alternatives") { s.process("generate", remaining: 3) }
          }.frame(width: 144)
        }.disabled(s.busy)
        Text(
          "ACE-Step Turbo • \(stamp(s.limits.0)) – \(stamp(s.limits.1))   ·   \(s.song.notes.count) guide notes. An attached guide recording overrides the notes. MIDI and preview MP3 are saved in the project."
        ).foregroundStyle(.secondary)
        HStack {
          Options("Chorus harmony", $s.song.harmony, harmonyOptions).frame(width: 260)
          Button("Arrange backing from A") { s.process("harmony") }.disabled(s.busy)
          Spacer()
          Button("Reveal files") { NSWorkspace.shared.open(s.dir) }
        }
      }
      DisclosureGroup(
        s.song.warnings.isEmpty ? "Production report" : "Production report · review suggested"
      ) {
        Text("Timing and pitch estimates cannot verify sung words.").font(.caption)
        ForEach(Array(s.productionLog.enumerated()), id: \.offset) { _, line in
          Text(line).font(.caption)
        }
        ForEach(Array(s.song.warnings.enumerated()), id: \.offset) { _, warning in
          if let token = warning.split(separator: " ").first, token.hasSuffix("s"),
            let time = Double(token.dropLast())
          {
            Button(warning) {
              s.section = s.song.reading.sections.lastIndex(where: { $0.start <= time }) ?? 0
              s.scope = "Selection"
              s.seek(max(s.start, time - 0.1))
              s.preview = min(2.5, s.end - s.cursor)
            }.buttonStyle(.plain).foregroundStyle(.orange).help("Select this passage for review")
          } else {
            Text(warning).foregroundStyle(.orange)
          }
        }
      }
      PitchPanel()
      PerformanceProtection()
      BackingEditor()
      Takes()
      RegionTools()
      Next(text: "Open mixing studio")
    }
  }
}
struct Takes: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("Takes").font(.headline)
        Picker("", selection: $s.channel) {
          ForEach(1...3, id: \.self) { i in Text(s.song.tracks[i].name).tag(i) }
        }.pickerStyle(.segmented).frame(width: 350)
        Spacer()
        Button("Import stem") { s.choose(min(3, max(1, s.channel))) }
        Button("Save stem") { s.exportStem(min(3, max(1, s.channel))) }.disabled(
          s.song.tracks[min(3, max(1, s.channel))].file.isEmpty)
      }
      let c = min(3, max(1, s.channel))
      if s.song.tracks[c].takes.count > 1 {
        HStack {
          Button("Match audition loudness") { s.match(c) }.disabled(s.busy)
          if !s.matched.isEmpty {
            Button("Clear monitor trim") {
              s.stop()
              s.matched.removeAll()
            }
          }
          Text("Measures the current range. Playback only.").font(.caption)
        }
      }
      ForEach(s.song.tracks[c].takes.indices, id: \.self) { i in
        let take = s.song.tracks[c].takes[i]
        HStack {
          Button {
            s.song.tracks[c].takes[i].favorite.toggle()
          } label: {
            Image(systemName: take.favorite ? "star.fill" : "star")
          }
          TextField("Take", text: $s.song.tracks[c].takes[i].name)
          Menu("\(take.rating ?? 0) ★") {
            ForEach(0...5, id: \.self) { score in
              Button("\(score) stars") { s.song.tracks[c].takes[i].rating = score }
            }
          }.frame(width: 68)
          if c == 1 || c == 3 {
            Button {
              let select = take.voiceAnchor != true
              for j in s.song.tracks[c].takes.indices {
                s.song.tracks[c].takes[j].voiceAnchor = select && i == j
              }
            } label: {
              Image(
                systemName: take.voiceAnchor == true
                  ? "person.crop.circle.fill.badge.checkmark" : "person.crop.circle")
            }
            .help(
              "Pin this take as the tone reference for future vocal checks. Only one reference per singer."
            )
            .accessibilityLabel("Use " + take.name + " as singer reference").accessibilityValue(
              take.voiceAnchor == true ? "Selected" : "Off")
          }
          Text("Seed \(take.seed)").foregroundStyle(.secondary)
          if let elapsed = take.generationSeconds {
            Text("\(elapsed,specifier:"%.1f") s").help(
              take.detail + " · " + stamp(take.rangeStart ?? 0) + " – " + stamp(take.rangeEnd ?? 0))
          }
          if let db = s.matched[take.id] { Text("\(db,specifier:"%.1f") dB") }
          Button("Listen dry") { s.previewDry(take) }.help(
            "Hear the selected interval with a short lead-in and tail. The active take stays unchanged."
          )
          Button("Comp range") {
            s.channel = c
            s.process("comp", ["take": take.file])
          }.disabled(s.busy)
          Button(s.song.tracks[c].active == i ? "▶  Active" : "▶  Use take") {
            guard !s.busy else { return }
            if s.song.tracks[c].active != i {
              guard s.song.protectTracks?.contains(c) != true else {
                s.error = "Unlock the track before switching takes."
                return
              }
              guard
                (s.song.protectedRanges ?? []).isEmpty
                  && !s.song.reading.sections.contains(where: {
                    $0.locked || $0.performanceLocked == true
                  })
              else {
                s.error =
                  "Use Comp range to preserve locked audio, or unlock the performance before switching the whole take."
                return
              }
              s.checkpoint()
            }
            s.song.tracks[c].active = i
            s.song.warnings = take.flags ?? []
            s.loadGraph()
            s.cursor = s.limits.0
            s.play()
          }
        }
      }
    }.padding(14).background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 10))
  }
}
struct PitchPanel: View {
  @EnvironmentObject var s: Studio
  var low: Double { s.limits.0 }
  var high: Double { s.limits.1 }
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text("Pitch & timing").font(.headline)
        Options("View", $s.scope, ["Section", "Full song", "Selection"]).frame(width: 190)
        Spacer()
        Button("Compare words locally") { s.reviewWords() }.disabled(s.busy).help(
          "Use on-device speech recognition for the selected section and singer. Recognition of singing can be inaccurate."
        )
        Button("Check take") { s.process("review") }
        Button("Auto timing") {
          s.scope = "Section"
          s.process("alignEntry")
        }.help(
          "Create an alternate take by moving the first sustained vocal near the start of this section. Keeps a short breath and protects other sections."
        ).disabled(!(1...3).contains(s.channel))
        Button("Use pitch as guide") { s.process("pitch") }.disabled(s.channel != 1)
        Slider(value: $s.tune, in: 0...1).frame(width: 100)
        Button("Auto tune") { s.process("Tune") }
      }
      HStack {
        Picker("Stem", selection: $s.channel) {
          ForEach([1, 3, 2], id: \.self) { i in Text(s.song.tracks[i].name).tag(i) }
        }.frame(width: 165).onChange(of: s.channel) { _, c in
          if c == 1 || c == 3 {
            s.role = c == 1 ? "A" : "B"
            s.focusVocal()
          }
        }
        Text("Measured").foregroundStyle(.mint)
        Text("Guide").foregroundStyle(ink)
        Text("Pitch risk").foregroundStyle(.red)
        Text("Locked").foregroundStyle(.yellow)
        Text(s.chartMessage).foregroundStyle(.secondary)
        Spacer()
        Button("Repair song") { s.automatic() }
        Button("Match takes for comparison") { s.match(max(1, s.channel)) }.disabled(
          s.song.tracks[max(1, s.channel)].takes.count < 2)
        Button("Undo last edit") { s.undo() }
      }.font(.caption)
      GeometryReader { g in
        Canvas { ctx, size in
          let spacing = size.width * 60 / s.song.map(at: low).bpm / max(0.1, high - low)
          var grid = Path()
          for x in stride(from: 0.0, to: Double(size.width), by: max(4, spacing)) {
            grid.move(to: CGPoint(x: x, y: 0))
            grid.addLine(to: CGPoint(x: x, y: size.height))
          }
          ctx.stroke(grid, with: .color(.secondary.opacity(0.3)), lineWidth: 0.7)
          let unit = size.width / max(0.1, high - low)
          for key in 32...85 {
            let y = Double(85 - key) * 3
            let dark = [1, 3, 6, 8, 10].contains(key % 12)
            ctx.fill(
              Path(CGRect(x: 0, y: y, width: dark ? 10 : 17, height: 2.7)),
              with: .color(.white.opacity(dark ? 0.18 : 0.65)))
            if key % 12 == 0 {
              ctx.fill(
                Path(CGRect(x: 17, y: y, width: size.width, height: 0.6)),
                with: .color(.secondary.opacity(0.25)))
              ctx.draw(
                Text("C" + String(key / 12 - 1)).font(.system(size: 8)), at: CGPoint(x: 26, y: y))
            }
          }
          for n in s.measured where n.end > low && n.start < high {
            let rect = CGRect(
              x: (n.start - low) * unit, y: (85 - n.pitch) * 3 - 2,
              width: max(1, (n.end - n.start) * unit), height: 5)
            let risk = s.risks.contains(n)
            ctx.fill(Path(rect), with: .color(risk ? .red : .mint.opacity(0.32)))
          }
          var edge = -1.0
          for w in s.labels where w.time >= low && w.time < high {
            let x = (w.time - low) * unit
            if x < edge { continue }
            ctx.draw(Text(w.text).font(.caption2), at: CGPoint(x: x, y: 171), anchor: .leading)
            edge = x + Double(w.text.count * 6 + 5)
          }
          if s.cursor >= low && s.cursor <= high {
            ctx.fill(
              Path(CGRect(x: (s.cursor - low) * unit, y: 0, width: 1.5, height: size.height)),
              with: .color(.white))
          }
          var pitchLine = Path()
          var connected = false
          for point in s.curve where point.time >= low && point.time < high {
            if point.pitch <= 0 {
              connected = false
              continue
            }
            let point = CGPoint(
              x: (point.time - low) * size.width / max(0.1, high - low),
              y: (85 - point.pitch) * 3)
            if connected { pitchLine.addLine(to: point) } else { pitchLine.move(to: point) }
            connected = true
          }
          ctx.stroke(pitchLine, with: .color(.mint), lineWidth: 1.5)
          for n in s.pitchGuide where n.end > low && n.start < high {
            let u = size.width / max(0.1, high - low)
            let r = CGRect(
              x: (n.start - low) * u, y: (85 - n.pitch) * 3,
              width: max(2, (n.end - n.start) * u), height: 4)
            ctx.fill(
              Path(roundedRect: r, cornerRadius: 2),
              with: .color(s.song.protected(n) ? .yellow : ink))
            if r.width > 24 {
              let midi = max(0, Int(n.pitch.rounded()))
              let name =
                ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][midi % 12]
                + String(midi / 12 - 1)
              ctx.draw(Text(name).font(.caption2), at: CGPoint(x: r.midX, y: r.minY - 7))
            }
          }
        }.contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 0).onEnded { v in
            guard s.channel == 1 else { return }
            let t: Double = low + (high - low) * Double(v.startLocation.x / g.size.width)
            if let i = s.song.notes.firstIndex(where: { $0.start <= t && t <= $0.end }) {
              guard !s.song.protected(s.song.notes[i]) else { return }
              s.checkpoint()
              s.selectedNote = i
              s.song.notes[i].pitch = min(
                100, max(30, s.song.notes[i].pitch - round(v.translation.height / 3)))
              s.cursor = s.song.notes[i].start
            } else {
              let span: Double = max(
                0.08, (high - low) * Double(v.translation.width / g.size.width))
              let note = Note(
                start: t, end: min(high, t + span),
                pitch: (85.0 - Double(v.startLocation.y) / 3.0).rounded())
              guard note.end > t, t >= low, !s.song.protected(note),
                !s.song.notes.contains(where: { $0.start < note.end && $0.end > t })
              else { return }
              let index = s.song.notes.firstIndex(where: { $0.start > t }) ?? s.song.notes.count
              s.checkpoint()
              s.song.notes.insert(note, at: index)
              s.selectedNote = index
              s.cursor = t
            }
          })
      }.frame(height: 182).clipped().task(id: s.chartID) { await s.measureVocal() }.background(
        .black.opacity(0.24))
      HStack {
        Knob(label: "Vibrato ×", value: $s.vibratoScale, range: 0...2, reset: 1)
        Knob(label: "Glide s", value: $s.transition, range: 0.005...0.2, reset: 0.045)
        if s.channel == 1 && s.song.notes.indices.contains(s.selectedNote) {
          let n = s.song.notes[s.selectedNote]
          Button("Tune selected note to guide") {
            s.process("Tune", ["begin": n.start, "end": n.end, "noteTarget": n.pitch])
          }.disabled(s.busy || n.end - n.start < 0.08 || s.song.protected(n))
        }
        Text("Word labels show planned timing.").font(.caption)
      }
      Notes().disabled(
        s.channel != 1
          || (s.song.notes.indices.contains(s.selectedNote)
            && s.song.protected(s.song.notes[s.selectedNote]))
      )
      Text(
        "Edit the Lead A guide by dragging right to draw and vertically to change pitch. Gold notes are protected."
      ).font(.caption)
      HStack {
        Stepper(
          "\(s.pitchShift,specifier:"%.1f") semitones", value: $s.pitchShift, in: -12...12,
          step: 0.1)
        Button("Transpose") { s.process("Edit") }
        Spacer()
        Stepper("\(Int(s.offset)) ms", value: $s.offset, in: -1000...1000, step: 10)
        Button("Move") { s.process("move") }
      }
    }.disabled(s.busy)
  }
}

private let directionChoices: [(String, [String])] = [
  ("Narrator", ["Female", "Male", "Neutral", "Alternating"]),
  ("Intensity", ["Restrained", "Moderate", "Intense"]),
  ("Complexity", ["Simple", "Accessible", "Sophisticated"]),
  ("Rhyme density", ["Minimal", "Moderate", "Strong"]),
  ("Chorus", ["Anthemic", "Intimate", "Repetitive", "Narrative"]),
  ("Language limits", ["Clean", "Explicit allowed"]),
  ("Storytelling", ["Linear", "Reflective", "Abstract", "Dialogue"]),
  ("Creative freedom", ["Faithful", "Balanced", "Interpretive"]),
]

struct SectionMapRow: View {
  @EnvironmentObject var s: Studio
  @Binding var part: Part
  var body: some View {
    HStack {
      Button(stamp(part.start) + " " + part.name) { s.seek(part.start) }.frame(width: 125)
      TextField(
        "Tempo",
        value: Binding(
          get: { part.tempo ?? s.song.reading.bpm }, set: { part.tempo = min(300, max(20, $0)) }),
        format: .number
      ).frame(width: 65)
      Options(
        "Key", Binding(get: { part.tonality ?? s.song.reading.key }, set: { part.tonality = $0 }),
        Song.keyNames
      ).frame(width: 142)
      Picker(
        "Beats", selection: Binding(get: { part.beats ?? s.song.meter }, set: { part.beats = $0 })
      ) {
        ForEach([2, 3, 4, 6], id: \.self) { Text(String($0)) }
      }.frame(width: 100)
      Button("Reset") {
        part.tempo = nil
        part.beats = nil
        part.tonality = nil
      }
      if let bpm = part.suggestedTempo {
        Button("\(bpm,specifier:"%.1f") BPM") { part.tempo = bpm }
      }
      if let key = part.suggestedKey { Button(key) { part.tonality = key } }
      if let beats = part.suggestedMeter { Button("\(beats)/4") { part.beats = beats } }
      if part.suggestedSolo == true {
        Button("Mark solo") {
          part.name = "Solo"
          part.instrumental = true
        }
      }
    }.disabled(part.protectedStructure)
  }
}

struct DictionEditor: View {
  @Binding var part: Part
  @State private var selected = 0
  var words: [String] {
    part.lyrics.split(separator: "\n").filter {
      !$0.trimmingCharacters(in: .whitespaces).hasPrefix("[")
    }.flatMap { line in
      String(line).matches(of: /[\w’']+/).map { String($0.output) }
    }
  }
  var body: some View {
    let list = words
    if !list.isEmpty {
      DisclosureGroup("Word timing and pronunciation") {
        let i = min(selected, list.count - 1)
        let key = String(i)
        let edit = Binding<Diction>(
          get: {
            if part.editedLyrics == part.lyrics, let e = part.diction?[key], e.word == list[i] {
              return e
            }
            return Diction(word: list[i])
          },
          set: { value in
            if part.editedLyrics != part.lyrics {
              part.diction = [:]
              part.editedLyrics = part.lyrics
            }
            if part.diction == nil { part.diction = [:] }
            part.diction?[key] = value
          })
        HStack {
          Picker("Word", selection: $selected) {
            ForEach(list.indices, id: \.self) { j in Text(String(j + 1) + " · " + list[j]).tag(j) }
          }.frame(width: 210)
          TextField("Sing as (optional)", text: edit.spoken)
          Button("Reset word") { part.diction?[key] = nil }
        }
        HStack {
          control("Onset ms", edit.delayMs, -150...150)
          control("Duration", edit.length, 0.6...1.35)
          control("Attack", edit.attack, 0.35...2)
          control("Release", edit.release, 0.35...2)
        }
        let chunks = edit.wrappedValue.spoken.split(separator: "-").map(String.init)
        if chunks.count > 1 && chunks.count <= 8 {
          Text("Sound lengths · relative weights within this word").font(.caption)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))]) {
            ForEach(chunks.indices, id: \.self) { j in
              control(
                chunks[j],
                Binding(
                  get: { edit.wrappedValue.weights?[String(j)] ?? 1 },
                  set: { v in
                    var changed = edit.wrappedValue
                    var weights = changed.weights ?? [:]
                    weights[String(j)] = v
                    changed.weights = weights
                    edit.wrappedValue = changed
                  }), 0.25...3)
            }
          }
        }
        Text(
          "Split sounds with a hyphen, such as fer-ree. Very short words stay joined. Respelling affects generation. Timing and consonant controls shape the temporary word guide. Changes to the lyric suspend prior word edits."
        ).font(.caption)
      }.onChange(of: part.lyrics) { _, _ in selected = 0 }
    }
  }
  func control(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View
  {
    VStack {
      Text(title + " " + value.wrappedValue.formatted(.number.precision(.fractionLength(2))))
      Slider(value: value, in: range).accessibilityLabel(title)
    }
  }
}
