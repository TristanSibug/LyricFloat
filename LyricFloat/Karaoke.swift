import Foundation

/// Times are relative to the line, so offsets and repeated LRC lines move the words too.
struct TimedWord: Sendable {
    let start: TimeInterval
    let end: TimeInterval?
    let range: Range<String.Index>
}

struct KaraokeHighlight: Equatable, Sendable {
    let sung: Substring
    let current: Substring
    let upcoming: Substring
    let fraction: Double
}

extension LyricCue {
    struct Segment {
        let text: String
        let start: TimeInterval
        var end: TimeInterval? = nil
    }

    // Keep the original line, including its spacing and punctuation. Never guess which
    // characters to highlight when a contributor's word list doesn't match the line.
    init(time: TimeInterval, text: String, segments: [Segment] = []) {
        self.time = time
        self.text = text
        self.words = Self.align(segments, to: text, at: time)
    }

    private static func align(_ segments: [Segment], to text: String, at time: TimeInterval) -> [TimedWord] {
        guard !segments.isEmpty, segments.count <= 512, text.utf8.count <= 8192 else { return [] }
        var result: [TimedWord] = []
        var cursor = text.startIndex
        for segment in segments {
            let token = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !token.isEmpty else { continue }
            while cursor < text.endIndex, text[cursor].isWhitespace { cursor = text.index(after: cursor) }
            let start = segment.start - time
            guard start >= 0, start >= (result.last?.start ?? 0),
                  segment.end.map({ $0 >= segment.start }) ?? true,
                  text[cursor...].hasPrefix(token) else { return [] }
            let next = text.index(cursor, offsetBy: token.count)
            result.append(TimedWord(start: start, end: segment.end.map { $0 - time }, range: cursor..<next))
            cursor = next
        }
        guard text[cursor...].allSatisfy(\.isWhitespace) else { return [] }
        return result
    }

    /// Resolve from the absolute playback clock on every tick. Pauses, backward seeks,
    /// and timing adjustments need no separate animation state.
    func highlight(at position: TimeInterval) -> KaraokeHighlight? {
        guard !words.isEmpty, position >= time else { return nil }
        let elapsed = position - time
        guard let index = words.lastIndex(where: { $0.start <= elapsed }) else {
            return KaraokeHighlight(sung: "", current: "", upcoming: text[...], fraction: 0)
        }
        let word = words[index]
        let nextStart = index + 1 < words.count ? words[index + 1].start : nil
        // A final word with only a start time gets a short color transition.
        let end = word.end ?? nextStart ?? (word.start + 0.45)
        let lower = elapsed >= end ? word.range.upperBound : word.range.lowerBound
        let upper = word.range.upperBound
        let fraction = elapsed >= end ? 1 : (elapsed - word.start) / (end - word.start)
        return KaraokeHighlight(sung: text[..<lower], current: text[lower..<upper],
                                upcoming: text[upper...], fraction: fraction)
    }
}
