import Foundation

struct LyricCue: Sendable {
    let time: TimeInterval
    let text: String
    let words: [TimedWord]

    func seekPosition(adjustment: TimeInterval, duration: TimeInterval) -> TimeInterval {
        min(max(0, duration - 0.001), max(0, time - adjustment))
    }
}

struct Lyrics: Sendable {
    let title: String
    let cues: [LyricCue]
    enum SyncMode: Sendable { case word, line }
    let syncMode: SyncMode

    init(title: String, cues: [LyricCue]) {
        self.title = title
        self.cues = cues
        // A song with an untimed verse or instrumental break keeps its song-level label.
        syncMode = cues.contains { !$0.words.isEmpty } ? .word : .line
    }

    var duration: TimeInterval {
        guard let last = cues.last else { return 0 }
        let word = last.words.last
        return last.time + max(5, word?.end ?? ((word?.start ?? 0) + 0.45))
    }

    func index(at time: TimeInterval) -> Int? {
        var lower = 0
        var upper = cues.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if cues[middle].time <= time {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        return lower == 0 ? nil : lower - 1
    }

    static func parse(_ lrc: String, fallbackTitle: String) throws -> Lyrics {
        let lineStamp = #/\[(\d{1,4}):([0-5]\d)(?:[.:](\d{1,3}))?\]/#
        let wordStamp = #/<(\d{1,4}):([0-5]\d)(?:[.:](\d{1,3}))?>/#
        var title = fallbackTitle
        var offset = 0.0
        var cues: [LyricCue] = []

        for raw in lrc.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            let prefix = line.prefix(8).lowercased()
            if prefix.hasPrefix("[ti:"), line.hasSuffix("]") {
                let value = line.dropFirst(4).dropLast().trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { title = value }
                continue
            }
            if prefix == "[offset:", line.hasSuffix("]"),
               let milliseconds = Int(line.dropFirst(8).dropLast().trimmingCharacters(in: .whitespaces)) {
                offset = Double(milliseconds) / 1000
                continue
            }

            let stamps = line.matches(of: lineStamp)
            guard stamps.first?.range.lowerBound == line.startIndex else { continue }
            var textStart = line.startIndex
            var times: [TimeInterval] = []

            for stamp in stamps {
                guard line[textStart..<stamp.range.lowerBound].allSatisfy(\.isWhitespace) else { break }
                textStart = stamp.range.upperBound
                let (_, minutes, seconds, fraction) = stamp.output
                guard let minuteValue = Double(minutes), let secondValue = Double(seconds) else { continue }
                let fractionalSeconds = fraction.flatMap { Double("0." + String($0)) } ?? 0
                times.append(minuteValue * 60 + secondValue + fractionalSeconds)
            }

            guard let first = times.first else { continue }
            let body = line[textStart...]
            let markers = body.matches(of: wordStamp)
            let text = String(body).replacing(wordStamp, with: "").trimmingCharacters(in: .whitespaces)
            var parts: [LyricCue.Segment] = []
            if !markers.isEmpty, markers.count <= 513 {
                var start = first
                var cursor = body.startIndex
                for marker in markers {
                    let (_, minute, second, fraction) = marker.output
                    let partial = fraction.flatMap { Double("0." + String($0)) } ?? 0
                    let end = (Double(minute) ?? 0) * 60 + (Double(second) ?? 0) + partial
                    parts.append(.init(text: String(body[cursor..<marker.range.lowerBound]), start: start, end: end))
                    cursor = marker.range.upperBound
                    start = end
                }
                parts.append(.init(text: String(body[cursor...]), start: start))
            }
            let cue = LyricCue(time: first, text: text, segments: parts)
            cues.append(contentsOf: times.map { LyricCue(time: $0, text: text, words: cue.words) })
        }
        return try timeline(title: title, cues: cues, offset: offset)
    }

    static func timeline(title: String, cues: [LyricCue], offset: TimeInterval = 0) throws -> Lyrics {
        guard cues.contains(where: { !$0.text.isEmpty }) else { throw LRCError.noTimedLyrics }
        // Sort before clamping so the latest pre-roll lyric wins at time zero.
        var timeline: [LyricCue] = []
        var previousTime: TimeInterval?
        for cue in cues.sorted(by: { $0.time < $1.time }) {
            if cue.time == previousTime {
                if cue.text.isEmpty { continue }
                if timeline.last?.text.isEmpty == true { timeline.removeLast() }
            }
            timeline.append(LyricCue(time: max(0, cue.time - offset), text: cue.text, words: cue.words))
            previousTime = cue.time
        }
        return Lyrics(title: title, cues: timeline)
    }

    enum LRCError: LocalizedError {
        case noTimedLyrics

        var errorDescription: String? { "This file needs at least one timestamped lyric line." }
    }
}
