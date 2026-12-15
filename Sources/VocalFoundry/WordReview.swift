import AVFoundation
import Foundation
@preconcurrency import Speech

enum WordDiff {
  static func tokens(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "").replacingOccurrences(
      of: "'", with: ""
    )
    .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
  }
  static func compare(_ expected: String, _ transcript: String) -> [String] {
    let a = tokens(expected)
    let b = tokens(transcript)
    guard !a.isEmpty, !b.isEmpty else {
      return ["No comparable transcript. Listen to the section."]
    }
    guard a.count <= 600, b.count <= 600 else {
      return ["Too many words. Split the section and check again."]
    }
    var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 0...a.count { d[i][0] = i }
    for j in 0...b.count { d[0][j] = j }
    for i in 1...a.count {
      for j in 1...b.count {
        d[i][j] = min(
          d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
      }
    }
    var i = a.count
    var j = b.count
    var result = [String]()
    while i > 0 || j > 0 {
      if i > 0 && j > 0 && a[i - 1] == b[j - 1] {
        i -= 1
        j -= 1
      } else if i > 0 && d[i][j] == d[i - 1][j] + 1 {
        result.append("Word \(i) • possibly missing “\(a[i-1])”")
        i -= 1
      } else if j > 0 && d[i][j] == d[i][j - 1] + 1 {
        result.append("After word \(i) • extra or repeated “\(b[j-1])”")
        j -= 1
      } else {
        result.append("Word \(i) • expected “\(a[i-1])”, heard “\(b[j-1])”")
        i -= 1
        j -= 1
      }
    }
    return result.reversed()
  }
}

extension Studio {
  func finishWordReview(_ id: UUID, _ message: String, flags: [String] = []) {
    guard wordJob == id else { return }
    wordJob = nil
    recognizerTask?.cancel()
    recognizerTask = nil
    if let temporary = wordURL { try? FileManager.default.removeItem(at: temporary) }
    wordURL = nil
    busy = false
    status = message
    song.warnings = flags
  }

  func reviewWords() {
    guard !busy, !recording, song.reading.sections.indices.contains(section) else { return }
    let part = song.reading.sections[section]
    let i = role == "A" ? 1 : 3
    let file = song.tracks[i].file
    guard !file.isEmpty, !part.instrumental, !part.lyrics.isEmpty,
      part.singer == role || part.singer == "Both"
    else {
      error = "Select a sung section with lyrics and a take for the selected singer."
      return
    }
    let from = start
    let to = end
    let source = dir.appendingPathComponent(file)
    guard to - from <= 55 else {
      error = "Split this section into intervals under 55 seconds before checking words."
      return
    }
    let language = song.language
    let id = UUID()
    wordJob = id
    busy = true
    status = "Checking on-device speech availability"
    Task {
      let access = await withCheckedContinuation { continuation in
        SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0.rawValue) }
      }
      guard wordJob == id else { return }
      guard access == SFSpeechRecognizerAuthorizationStatus.authorized.rawValue,
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)),
        recognizer.supportsOnDeviceRecognition
      else {
        finishWordReview(
          id, "Word check unavailable",
          flags: ["No on-device recognition for this language or access denied. Listen manually."])
        return
      }
      let temp = FileManager.default.temporaryDirectory.appendingPathComponent(
        UUID().uuidString + ".wav")
      wordURL = temp
      do {
        try await Task.detached {
          let input = try AVAudioFile(forReading: source)
          let format = input.processingFormat
          input.framePosition = Int64((from * format.sampleRate).rounded())
          let out = try AVAudioFile(forWriting: temp, settings: format.settings)
          guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw problem("Unable to allocate review buffer")
          }
          var left = Int64(((to - from) * format.sampleRate).rounded())
          while left > 0 {
            try input.read(into: block, frameCount: AVAudioFrameCount(min(8192, left)))
            if block.frameLength == 0 { break }
            try out.write(from: block)
            left -= Int64(block.frameLength)
          }
        }.value
        guard wordJob == id else {
          try? FileManager.default.removeItem(at: temp)
          return
        }
        let request = SFSpeechURLRecognitionRequest(url: temp)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        status = "Comparing sung words locally"
        recognizerTask = recognizer.recognitionTask(with: request) { [weak self] result, err in
          guard result?.isFinal == true || err != nil else { return }
          let text = result?.bestTranscription.formattedString ?? ""
          let failure = err?.localizedDescription
          Task { @MainActor in
            guard let self, self.wordJob == id else { return }
            if let failure {
              self.finishWordReview(id, "Recognition failed", flags: [failure])
              return
            }
            let issues = WordDiff.compare(part.lyrics, text)
            self.finishWordReview(
              id, "Word review finished",
              flags: ["\(part.name) • machine transcript, verify by ear • " + text] + issues)
          }
        }
        try? await Task.sleep(for: .seconds(90))
        if wordJob == id {
          finishWordReview(
            id, "Word review timed out", flags: ["Listen manually. No transcript returned."])
        }
      } catch { finishWordReview(id, "Word review failed", flags: [error.localizedDescription]) }
    }
  }
}
