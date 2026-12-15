import Foundation

struct Diction: Codable, Equatable {
  var word: String
  var weights: [String: Double]?
  var spoken = ""
  var delayMs = 0.0, length = 1.0, attack = 1.0, release = 1.0
}
struct Part: Codable, Equatable {
  var diction: [String: Diction]?, editedLyrics: String?
  var repeatOf: Int?

  var name: String
  var start: Double
  var instrumental = false
  var lyrics = ""
  var tempo: Double?, tonality: String?, beats: Int?
  var suggestedTempo: Double?, suggestedKey: String?, suggestedMeter: Int?, suggestedSolo: Bool?
  var response: String?
  var variants: [String]?
  var melodyLocked: Bool?
  var lyricsLocked: Bool?
  var performanceLocked: Bool?
  var locked = false
  var singer = "A"
  var harmony = "Auto"
}
struct Chord: Codable, Equatable {
  var time: Double
  var name: String
}
struct Note: Codable, Equatable {
  var start: Double
  var end: Double
  var pitch: Double
}
struct Reading: Codable {
  var pulse: [Pulse]?, dynamics: Double?
  var bpm = 100.0, key = "C major", duration = 0.0, chords: [Chord] = [], sections: [Part] = [],
    confidence = 0.0, peak = 0.0, rms = 0.0
}
struct Take: Codable, Identifiable {
  var id = UUID()
  var file: String
  var name: String
  var peaks: [Double]
  var analysisCost: Double?, generationSeconds: Double?, rangeStart: Double?, rangeEnd: Double?
  var voiceAnchor: Bool?
  var productionGuide: [Note]?
  var layerGain: Double?, layerPan: Double?
  var rating: Int?
  var flags: [String]?
  var favorite = false, seed = 0, detail = ""
}
struct Strip: Codable {
  var matrixRoom: Bool?, earlyMix: Double?, decay: Double?, preDelay: Double?, damping: Double?,
    density: Double?, reflectionTime: Double?
  var headroom: Double?, gateThreshold: Double?, expansion: Double?
  var disabledEffects: [String]?
  var chorusRate: Double?, chorusFeedback: Double?, echoCut: Double?, makeup: Double?
  var bellHz: Double?, bellDB: Double?, bellQ: Double?, lowPass: Double?
  var disabledBands: [Int]?
  var insert: Insert?
  var automation: [AutomationPoint]?
  var name: String, takes: [Take] = [], active = 0, volume = 0.0, pan = 0.0, mute = false,
    solo = false, bypass = false
  var low = 0.0, mid = 0.0, high = 0.0, frequency = 1800.0, q = 1.0, cut = 20.0, reverb = 0.0,
    room = 0, delay = 0.0, delayTime = 326.0, feedback = 16.0, chorus = 0.0, depth = 8.0,
    threshold = 0.0, attack = 12.0, release = 120.0
  var file: String { takes.indices.contains(active) ? takes[active].file : "" }
  var peaks: [Double] { takes.indices.contains(active) ? takes[active].peaks : [] }
}
struct Profile: Codable, Equatable {
  var name = "Velvet", gender = "Female", character = "Warm intimate mezzo-soprano", emotion = 75.0,
    power = 65.0, vibrato = 35.0, breath = 25.0, rasp = 15.0, details = ""
  var tags: String {
    "\(gender) solo singer, \(character), expressive natural phrasing, clear words, upfront vocal, intensity \(Int(emotion))%, power \(Int(power))%, vibrato \(Int(vibrato))%, breathiness \(Int(breath))%, rasp \(Int(rasp))%, \(details)"
  }
  static let library = [
    "Velvet": "Warm intimate mezzo-soprano", "Aurora": "Airy delicate soprano",
    "Scarlett": "Powerful raspy rock", "Grace": "Soulful expressive",
    "Summer": "Bright contemporary pop", "Midnight": "Dark low atmospheric",
    "Ivy": "Natural indie songwriter", "Celeste": "Cinematic soaring soprano",
    "James": "Warm acoustic tenor", "Miles": "Intimate deep baritone", "Hudson": "Gritty rock",
    "Oliver": "Contemporary pop", "Atlas": "Powerful cinematic",
    "Mason": "Soulful expressive gospel", "River": "Organic indie singer",
    "Elias": "Emotional high tenor",
  ]
  static let male = ["James", "Miles", "Hudson", "Oliver", "Atlas", "Mason", "River", "Elias"]
}
struct Song: Codable {
  var productionHistory: [String]?, lastPreview: String?
  var mixedGuide: Bool?
  var protectedRanges: [[Double]]?
  var protectTracks: [Int]?
  var writing: [String: String]?
  var metadata: [String: String]?
  var stale: Bool?
  var playhead: Double?
  var title = "Untitled", source = "", reading = Reading(), meter = 4, language = "en", brief = "",
    style = "Conversational", point = "First person", mood = "", genre = "Melodic pop rock",
    history: [String] = [], seed = 47, steps = 8, strength = 0.62, guide = "", notes: [Note] = [],
    harmony = "Upper third", artist = "", album = "", summary = "", warnings: [String] = []
  var profiles = [
    Profile(), Profile(name: "Miles", gender: "Male", character: "Rich intimate baritone"),
  ]
  var tracks = [
    Strip(name: "Instrumental", volume: -3), Strip(name: "Lead A", cut: 85, reverb: 9),
    Strip(name: "Backing vocals", volume: -10, cut: 130, reverb: 17),
    Strip(name: "Lead B", cut: 85, reverb: 9),
  ]
  var master = Strip(name: "Master", volume: -1)
  var duration: Double { reading.duration }
  var lyrics: String {
    reading.sections.map { "[\($0.name)]\n\($0.lyrics)" }.joined(separator: "\n\n")
  }
}
struct Proposal: Decodable {
  var guides: [String: [Note]]?
  var stems: [ProducedStem]?, productionLog: [String]?, renders: Int?, words: [WordMark]?,
    risks: [Note]?
  struct Operation: Decodable {
    let kind: String
    let section: Int
    let value: Double?
    let direction: String?
  }
  var usage: String?
  var penalty: Double?, gains: [Double]?, curve: [PitchFrame]?
  var operation: Operation?
  struct Change: Decodable {
    let index: Int
    let name: String?
    let lyrics: String?
  }
  struct Action: Decodable {
    let track: Int
    let parameter: String
    let value: Double
  }
  var answer: String?, sections: [Change]?, actions: [Action]?, analysis: Reading?,
    peaks: [Double]?, file: String?, notes: [Note]?, warnings: [String]?
}
func stamp(_ seconds: Double) -> String {
  String(format: "%02d:%05.2f", Int(seconds) / 60, seconds.truncatingRemainder(dividingBy: 60))
}
func problem(_ message: String) -> NSError {
  NSError(domain: "VocalFoundry", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}

extension Song {
  // Half-open frame intervals are shared by playback, mixdown and stem export.
  var silence: [[[Int]]] {
    var result = [[[Int]]](repeating: [], count: 4)
    for (i, p) in reading.sections.enumerated() {
      let end = i + 1 < reading.sections.count ? reading.sections[i + 1].start : duration
      let span = [Int((p.start * 44100).rounded()), Int((end * 44100).rounded())]
      if p.instrumental || p.singer == "B" { result[1].append(span) }
      if p.instrumental || p.harmony == "Off" { result[2].append(span) }
      if p.instrumental || p.singer == "A" { result[3].append(span) }
    }
    return result
  }
  func protected(_ n: Note) -> Bool {
    reading.sections.enumerated().contains { i, p in
      let end = i + 1 < reading.sections.count ? reading.sections[i + 1].start : duration
      return (p.locked || p.melodyLocked == true) && n.start < end && n.end > p.start
    }
  }
}

extension Part {
  var protectedStructure: Bool {
    locked || melodyLocked == true || lyricsLocked == true || performanceLocked == true
  }
}
extension Song {
  func revisionChanged(from old: Song) -> Bool {
    if reading.bpm != old.reading.bpm || reading.key != old.reading.key || meter != old.meter
      || reading.chords != old.reading.chords || profiles != old.profiles || guide != old.guide
      || harmony != old.harmony || language != old.language
      || reading.sections.count != old.reading.sections.count
    {
      return true
    }
    return zip(reading.sections, old.reading.sections).contains { a, b in
      a.diction != b.diction || a.response != b.response || a.name != b.name || a.start != b.start
        || a.lyrics != b.lyrics
        || a.singer != b.singer || a.tempo != b.tempo || a.tonality != b.tonality
        || a.beats != b.beats
        || a.harmony != b.harmony || a.instrumental != b.instrumental
    }
  }
}

extension Part {
  var syllables: Int {
    lyrics.lowercased().split(whereSeparator: { !$0.isLetter }).reduce(0) { sum, w in
      let vowels = "aeiouyăâîáàåäéèíóöúü"
      let groups = w.split(whereSeparator: { !vowels.contains($0) }).count
      return sum + max(1, groups - ((w.hasSuffix("e") && !w.hasSuffix("le")) ? 1 : 0))
    }
  }
}

extension Song {
  static let keyNames = ["major", "minor"].flatMap { mode in
    "C C# D Eb E F F# G Ab A Bb B".split(separator: " ").map { String($0) + " " + mode }
  }
  func map(at time: Double) -> (start: Double, bpm: Double, key: String, beats: Int) {
    let section = reading.sections.last(where: { $0.start <= time })
    return (
      section?.start ?? 0, section?.tempo ?? reading.bpm, section?.tonality ?? reading.key,
      section?.beats ?? meter
    )
  }
  func snapTime(_ time: Double, to grid: String) -> Double {
    guard grid != "Free" else { return time }
    let region = map(at: time)
    let step = 60 / region.bpm * (grid == "Beat" ? 1 : Double(region.beats))
    let next = reading.sections.first(where: { $0.start > time })?.start ?? duration
    return min(next, region.start + ((time - region.start) / step).rounded() * step)
  }
}

struct ProducedStem: Decodable {
  let index: Int, file: String, name: String, peaks: [Double], selected: Bool, seed: Int
}
struct WordMark: Decodable { let text: String, time: Double, end: Double }
