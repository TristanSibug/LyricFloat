import Foundation

struct LyricCue: Sendable {
    let time: TimeInterval
    let text: String
    struct Word: Sendable {
        let time: TimeInterval
        let text: String
    }
    let words: [Word]

    func seekPosition(adjustment: TimeInterval, duration: TimeInterval) -> TimeInterval {
        min(max(0, duration - 0.001), max(0, time - adjustment))
    }
}

struct Lyrics: Sendable {
    let title: String
    let cues: [LyricCue]

    var duration: TimeInterval { (cues.last?.time ?? 0) + 5 }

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

            guard let firstTime = times.first else { continue }
            let content = String(line[textStart...]).trimmingCharacters(in: .whitespaces)
            let markers = content.matches(of: wordStamp)
            var words: [LyricCue.Word] = []
            var start = content.startIndex
            var wordTime = firstTime
            for marker in markers {
                if start < marker.range.lowerBound {
                    words.append(.init(time: wordTime, text: String(content[start..<marker.range.lowerBound])))
                }
                let (_, minutes, seconds, fraction) = marker.output
                let partial = fraction.flatMap { Double("0." + String($0)) } ?? 0
                wordTime = (Double(minutes) ?? 0) * 60 + (Double(seconds) ?? 0) + partial
                start = marker.range.upperBound
            }
            if !markers.isEmpty, start < content.endIndex {
                words.append(.init(time: wordTime, text: String(content[start...])))
            }
            let text = content.replacing(wordStamp, with: "").trimmingCharacters(in: .whitespaces)
            // An enhanced LRC line can repeat. Its word times refer to the first occurrence.
            // Bound expansion when an untrusted row repeats many word timestamps.
            guard times.count <= 100_000 / max(1, words.count) else { continue }
            for time in times {
                let shifted = words.count > 1 ? words.map {
                    LyricCue.Word(time: $0.time + (time - firstTime), text: $0.text)
                } : []
                cues.append(LyricCue(time: time, text: text, words: shifted))
            }
        }

        guard cues.contains(where: { !$0.text.isEmpty }) else { throw LRCError.noTimedLyrics }
        // Sort before clamping so the latest pre-roll lyric wins at time zero.
        var timeline: [LyricCue] = []
        var previousTime: TimeInterval?
        for cue in cues.sorted(by: { $0.time < $1.time }) {
            // An empty separator at the same timestamp must not hide the lyric.
            if cue.time == previousTime {
                if cue.text.isEmpty { continue }
                if timeline.last?.text.isEmpty == true { timeline.removeLast() }
            }
            let words = cue.words.map { LyricCue.Word(time: max(0, $0.time - offset), text: $0.text) }
            timeline.append(LyricCue(time: max(0, cue.time - offset), text: cue.text, words: words))
            previousTime = cue.time
        }
        return Lyrics(title: title, cues: timeline)
    }

    enum LRCError: LocalizedError {
        case noTimedLyrics

        var errorDescription: String? { "This file needs at least one timestamped lyric line." }
    }
}
