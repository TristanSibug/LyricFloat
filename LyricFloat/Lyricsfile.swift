import Foundation
import Yams

// LRCLIB projects Lyricsfile into line-only syncedLyrics. Read the original
// document for word timings, retaining syncedLyrics as a safe fallback.
struct Lyricsfile: Decodable {
    private struct Word: Decodable {
        let text: String?
        let start_ms: Int?
        let end_ms: Int?
    }

    private struct Line: Decodable {
        let text: String?
        let start_ms: Int?
        let words: [Word]?

        func cue() -> LyricCue? {
            guard let start_ms, start_ms >= 0, let text else { return nil }
            var segments: [LyricCue.Segment] = []
            for word in words ?? [] {
                guard let token = word.text, let time = word.start_ms else {
                    segments.removeAll()
                    break
                }
                segments.append(.init(text: token, start: Double(time) / 1000,
                                      end: word.end_ms.map { Double($0) / 1000 }))
            }
            return LyricCue(time: Double(start_ms) / 1000,
                            text: text.trimmingCharacters(in: .whitespacesAndNewlines), segments: segments)
        }
    }

    private let version: String
    private let lines: [Line]

    static func parse(_ yaml: String, title: String) -> Lyrics? {
        // Lyricsfile 1.0 doesn't need aliases. Bound work on user-submitted YAML.
        guard yaml.utf8.count <= 1_000_000,
              !yaml.contains(#/(?:^|[\s\[,{}])&[^\s\[\]{},]+/#),
              let file = try? YAMLDecoder().decode(Self.self, from: yaml),
              file.version == "1.0" else { return nil }
        let cues = file.lines.compactMap { $0.cue() }
        guard cues.count == file.lines.count else { return nil }
        return try? Lyrics.timeline(title: title, cues: cues)
    }
}
