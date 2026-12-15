@preconcurrency import AVFoundation
import SwiftUI

struct Insert: Codable, Identifiable {
  let name: String, subtype: UInt32, vendor: UInt32
  var bypass = false
  var values: [String: Float] = [:]
  var id: String { "\(vendor)_\(subtype)" }
  var description: AudioComponentDescription {
    AudioComponentDescription(
      componentType: kAudioUnitType_Effect, componentSubType: subtype,
      componentManufacturer: vendor, componentFlags: 0, componentFlagsMask: 0)
  }
  static func scan() -> [Insert] {
    let query = AudioComponentDescription(
      componentType: kAudioUnitType_Effect, componentSubType: 0, componentManufacturer: 0,
      componentFlags: 0, componentFlagsMask: 0)
    return AVAudioUnitComponentManager.shared().components(matching: query).map { c in
      let d = c.audioComponentDescription
      return Insert(name: c.name, subtype: d.componentSubType, vendor: d.componentManufacturer)
    }.sorted { $0.name < $1.name }
  }
}
final class Rack: @unchecked Sendable {
  var units: [Int: AVAudioUnit] = [:]
  static func prepare(_ song: Song) async throws -> Rack {
    let rack = Rack()
    for (i, t) in (song.tracks + [song.master]).enumerated() {
      guard let spec = t.insert, !spec.bypass else { continue }
      guard UserDefaults.standard.bool(forKey: "trustedAU_" + spec.id) else {
        throw problem("Enable or remove the unapproved insert " + spec.name)
      }
      let opts: AudioComponentInstantiationOptions =
        spec.vendor == kAudioUnitManufacturer_Apple ? [] : .loadOutOfProcess
      let node = try await AVAudioUnit.instantiate(with: spec.description, options: opts)
      guard node.numberOfInputs == 1, node.numberOfOutputs == 1 else {
        throw problem("Choose a stereo effect without additional buses.")
      }
      rack.units[i] = node
    }
    return rack
  }
}
extension Studio {
  func insert(_ spec: Insert?, _ i: Int) {
    if let spec, !spec.bypass {
      let confirm = NSAlert()
      confirm.messageText = "Load \(spec.name) on this Mac?"
      confirm.informativeText =
        "Allow this installed Audio Unit to process audio in VocalFoundry, including when reopening projects using this effect."
      confirm.addButton(withTitle: "Load")
      confirm.addButton(withTitle: "Cancel")
      guard confirm.runModal() == .alertFirstButtonReturn else { return }
      settings.set(true, forKey: "trustedAU_" + spec.id)
    }
    checkpoint()
    if i == 4 { song.master.insert = spec } else { song.tracks[i].insert = spec }
    loadGraph()
  }
}
struct InsertEditor: View {
  @Binding var t: Strip
  @EnvironmentObject var s: Studio
  @State private var choices: [Insert] = []
  @State private var search = ""
  var body: some View {
    DisclosureGroup("AU insert · " + (t.insert?.name ?? "None")) {
      HStack {
        Button("Scan") { choices = Insert.scan() }
        if !choices.isEmpty {
          Menu("Choose effect") {
            ForEach(choices) { c in Button(c.name) { s.insert(c, s.channel) } }
          }.frame(width: 225)
        }
        if let spec = t.insert {
          Button(spec.bypass ? "Enable" : "Bypass") {
            var copy = spec
            copy.bypass.toggle()
            s.insert(copy, s.channel)
          }
          Button("Remove") { s.insert(nil, s.channel) }
          TextField("Filter parameters", text: $search)
        }
      }
      if let unit = s.graph?.rack.units[s.channel],
        let parameters = unit.auAudioUnit.parameterTree?.allParameters
      {
        ParameterList(t: $t, parameters: parameters, search: search)
      }
    }.disabled(s.busy)
  }
}
struct ParameterList: View {
  @Binding var t: Strip
  let parameters: [AUParameter]
  let search: String
  func binding(_ p: AUParameter) -> Binding<Float> {
    Binding(
      get: { t.insert?.values[String(p.address)] ?? p.value },
      set: { v in
        t.insert?.values[String(p.address)] = v
        p.value = v
      })
  }
  var filtered: [AUParameter] {
    parameters.filter { p in
      p.flags.contains(.flag_IsWritable) && p.maxValue > p.minValue
        && (search.isEmpty || p.displayName.localizedCaseInsensitiveContains(search))
    }
  }
  var body: some View {
    ScrollView {
      LazyVStack {
        ForEach(filtered, id: \.address) { p in
          HStack {
            Text(p.displayName).frame(width: 180, alignment: .leading)
            Slider(value: binding(p), in: p.minValue...p.maxValue)
            Text(p.string(fromValue: nil)).frame(width: 100)
          }
        }
      }
    }.frame(maxHeight: 200)
  }
}
