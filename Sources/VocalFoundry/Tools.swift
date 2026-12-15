import AVFoundation
import Metal
import SwiftUI

struct AutomationPoint: Codable, Identifiable {
  var id = UUID()
  var time: Double, volume: Double, pan: Double
}
extension Strip {
  func value(at time: Double) -> (Double, Double) {
    guard let automation, let first = automation.first else { return (volume, pan) }
    if time <= first.time { return (first.volume, first.pan) }
    var prev = first
    for p in automation.dropFirst() {
      if time <= p.time {
        let t = (time - prev.time) / max(0.0001, p.time - prev.time)
        return (prev.volume + (p.volume - prev.volume) * t, prev.pan + (p.pan - prev.pan) * t)
      }
      prev = p
    }
    return (prev.volume, prev.pan)
  }
}
struct Automation: View {
  @Binding var t: Strip
  @EnvironmentObject var s: Studio
  var body: some View {
    DisclosureGroup("Volume & pan automation · \(t.automation?.count ?? 0) points") {
      HStack {
        Button("Capture at " + stamp(s.cursor)) {
          var points = t.automation ?? []
          points.removeAll { abs($0.time - s.cursor) < 0.02 }
          points.append(AutomationPoint(time: s.cursor, volume: t.volume, pan: t.pan))
          t.automation = points.sorted { $0.time < $1.time }
        }
        Button("Clear") {
          s.checkpoint()
          t.automation = nil
        }
        Spacer()
        Text("Points override the fader and pan during playback.").font(.caption)
      }
      ScrollView(.horizontal) {
        HStack {
          ForEach(t.automation ?? []) { p in
            HStack {
              Button(stamp(p.time)) { s.seek(p.time) }
              Text("\(p.volume,specifier:"%.1f") dB · \(p.pan,specifier:"%.2f")")
              Button {
                t.automation?.removeAll { $0.id == p.id }
              } label: {
                Image(systemName: "xmark")
              }
            }
          }
        }
      }
    }
  }
}
struct EQPlot: View {
  @Binding var t: Strip
  @EnvironmentObject var s: Studio
  var body: some View {
    GeometryReader { g in
      Canvas { ctx, size in
        let h = size.height / 2
        let spectrum = s.spectrum
        for i in spectrum.indices {
          let w = size.width / CGFloat(spectrum.count)
          let level = CGFloat(spectrum[i]) * size.height
          ctx.fill(
            Path(
              CGRect(x: Double(i) * w, y: size.height - level, width: max(1, w - 1), height: level)),
            with: .color(ink.opacity(0.26)))
        }
        var path = Path()
        for i in 0...200 {
          let pct = Double(i) / 200
          let frequency = 20 * pow(1000, pct)
          let low = t.low / (1 + pow(frequency / 160, 3))
          let high = t.high / (1 + pow(8200 / frequency, 3))
          let octave = log2(frequency / t.frequency)
          let mid = t.mid * exp(-2.77 * octave * octave * t.q * t.q)
          let cut = t.cut > 20 ? -10 * log10(1 + pow(t.cut / frequency, 4)) : 0
          let db = t.bypass ? 0 : max(-18, min(18, low + high + mid + cut))
          let p = CGPoint(x: size.width * pct, y: h - h * db / 18)
          if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        ctx.stroke(path, with: .color(.mint), lineWidth: 1.75)
        for (hz, db) in [(160.0, t.low), (t.frequency, t.mid), (8200.0, t.high)] {
          let pt = CGPoint(x: size.width * log10(hz / 20) / 3, y: h - h * db / 18)
          ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)),
            with: .color(.mint))
        }
      }.contentShape(Rectangle()).gesture(
        DragGesture().onChanged { v in
          let fr = 20 * pow(1000, v.location.x / g.size.width)
          let gain = min(12, max(-12, 18 - 36 * v.location.y / g.size.height))
          let start = 20 * pow(1000, v.startLocation.x / g.size.width)
          if start < 220 {
            t.low = gain
          } else if start > 8000 {
            t.high = gain
          } else {
            t.frequency = min(8000, max(220, fr))
            t.mid = gain
          }
        })
    }.frame(height: 118).background(.black.opacity(0.25), in: .rect(cornerRadius: 8))
      .help(
        "Approximate EQ curve. Drag low, mid and high regions to adjust gain. Move the mid point horizontally to set frequency."
      )
  }
}
struct Notes: View {
  @EnvironmentObject var s: Studio
  var body: some View {
    if s.song.notes.indices.contains(s.selectedNote) {
      let i = s.selectedNote
      let n = s.song.notes[i]
      HStack {
        Text("Guide · \(i+1)").font(.headline)
        Stepper(
          "Note \(n.pitch,specifier:"%.1f")", value: $s.song.notes[i].pitch, in: 24...100, step: 1)
        Stepper(
          stamp(n.start),
          value: Binding(
            get: { n.start },
            set: { v in
              var z = n
              z.start = v
              if !s.song.protected(z) { s.song.notes[i] = z }
            }), in: 0...max(0, n.end - 0.03), step: 0.02)
        Stepper(
          stamp(n.end),
          value: Binding(
            get: { n.end },
            set: { v in
              var z = n
              z.end = v
              if !s.song.protected(z) { s.song.notes[i] = z }
            }),
          in: min(n.start + 0.03, s.song.duration)...s.song.duration, step: 0.02)
        Button("Split") {
          s.checkpoint()
          var z = n
          z.start = (n.start + n.end) / 2
          s.song.notes[i].end = z.start
          s.song.notes.insert(z, at: i + 1)
        }.disabled(n.end - n.start < 0.1)
        Button("Join") {
          s.checkpoint()
          guard !s.song.protected(s.song.notes[i + 1]),
            !s.song.protected(Note(start: n.start, end: s.song.notes[i + 1].end, pitch: n.pitch)),
            s.song.notes[i + 1].end > n.start
          else { return }
          let stop = s.song.notes.remove(at: i + 1).end
          s.song.notes[i].end = stop
        }.disabled(i + 1 >= s.song.notes.count)
        Button("Delete") {
          s.checkpoint()
          s.song.notes.remove(at: i)
          s.selectedNote = 0
        }
      }
    }
  }
}
struct Diagnostics: View {
  @EnvironmentObject var s: Studio
  @State private var components: [String] = []
  var body: some View {
    ForEach(["python", "codex", "comfy", "separator"], id: \.self) { k in
      let path =
        s.path(k) + (k == "comfy" ? "/models/checkpoints/ace_step_1.5_turbo_aio.safetensors" : "")
      let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?
        .int64Value
      HStack {
        Image(systemName: size == nil ? "exclamationmark.triangle" : "checkmark.circle")
          .foregroundStyle(size == nil ? Color.orange : Color.mint)
        Text(k.capitalized)
        Spacer()
        Text(
          size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Missing")
      }
    }
    Text(
      "Memory \(ProcessInfo.processInfo.physicalMemory/1_073_741_824) GB · Metal \(MTLCreateSystemDefaultDevice()?.name ?? "unavailable")"
    )
    Button("Scan installed Audio Unit effects") {
      let d = AudioComponentDescription(
        componentType: kAudioUnitType_Effect, componentSubType: 0, componentManufacturer: 0,
        componentFlags: 0, componentFlagsMask: 0)
      components = AVAudioUnitComponentManager.shared().components(matching: d).map { $0.name }
        .sorted()
    }
    if !components.isEmpty {
      DisclosureGroup("Detected effects · \(components.count)") {
        ForEach(components, id: \.self) { Text($0) }
      }
    }
  }
}
let ink = Color(red: 0.64, green: 0.53, blue: 1)
let colors: [Color] = [Color(red: 0.3, green: 0.64, blue: 1), ink, .mint, .orange, .green]
let steps = ["Analyse", "Lyrics", "Vocals", "Generate", "Studio"]
struct RegionTools: View {
  @EnvironmentObject var s: Studio
  @State private var effect = "De-ess"
  @State private var gain = 0.0
  @State private var amount = 0.6
  @State private var width = 1.2
  var body: some View {
    DisclosureGroup("Process selected range as a new take") {
      HStack {
        Button("Mark source at cursor") { s.copyFrom = s.cursor }
        Text("From " + stamp(s.copyFrom))
        TextField("Source seconds", value: $s.copyFrom, format: .number).frame(width: 85)
        Button("Copy phrase into range") {
          s.process("paste", ["copyFrom": s.copyFrom, "gain": gain])
        }
        .disabled(
          s.busy || s.copyFrom < 0 || s.copyFrom + s.limits.1 - s.limits.0 > s.song.duration)
        Knob(label: "Copy dB", value: $gain, range: -20...6)
      }
      HStack {
        Options(
          "Treatment", $effect,
          [
            "De-ess", "Gate", "Double", "Saturation", "Stereo width", "Fade in", "Fade out", "Gain",
            "Silence",
          ])
        if effect == "Gain" {
          Knob(label: "dB", value: $gain, range: -20...12)
        } else if effect == "Stereo width" {
          Knob(label: "Width", value: $width, range: 0...2, reset: 1)
        } else if ["De-ess", "Gate", "Double", "Saturation"].contains(effect) {
          Slider(value: $amount, in: 0...1)
        }
        Button("Process " + stamp(s.limits.0) + " – " + stamp(s.limits.1)) {
          s.process(
            "region", ["treatment": effect, "amount": amount, "gain": gain, "width": width])
        }
      }.disabled(s.busy)
    }
  }
}
struct Macros: View {
  @Binding var t: Strip
  @AppStorage("customChannel") var custom = Data()
  var body: some View {
    DisclosureGroup("Tone & space") {
      HStack {
        Knob(label: "Warmth", value: $t.low, range: -8...8)
        Knob(label: "Presence", value: $t.mid, range: -8...8)
        Knob(label: "Air", value: $t.high, range: -8...8)
        Knob(label: "Space", value: $t.reverb, range: 0...60)
        Knob(
          label: "Intimacy",
          value: Binding(
            get: { -t.threshold },
            set: {
              t.threshold = -$0
              t.attack = 18
              t.release = 110
            }), range: 0...30)
        Button("Save strip") {
          var c = t
          c.takes = []
          c.insert = nil
          c.automation = nil
          custom = (try? JSONEncoder().encode(c)) ?? Data()
        }
        Button("Recall strip") {
          if var c = try? JSONDecoder().decode(Strip.self, from: custom) {
            c.takes = t.takes
            c.active = t.active
            c.name = t.name
            c.insert = t.insert
            c.automation = t.automation
            c.mute = t.mute
            c.solo = t.solo
            t = c
          }
        }.disabled(custom.isEmpty)
      }
    }
  }
}
let harmonyOptions = [
  "Upper third", "Lower third", "Fifth", "Octave", "Double", "Two parts", "Choir",
]
