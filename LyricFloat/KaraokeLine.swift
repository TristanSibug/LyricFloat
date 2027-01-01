import SwiftUI
import UIKit

// Use the same color sweep in SwiftUI and in AVKit's attributed video frames.
extension KaraokeHighlight {
    @MainActor
    func runs(theme: LyricTheme, darkWindow: Bool = false) -> [(text: String, color: UIColor)] {
        let ink: UInt32 = darkWindow ? 0xffffff : theme.text
        let accent = darkWindow && theme.isLight ? LyricTheme.defaultTheme.accent : theme.accent
        let foreground = UIColor(lyricHex: ink)
        var runs: [(String, UIColor)] = []
        if !sung.isEmpty { runs.append((String(sung), foreground)) }
        if !current.isEmpty {
            // Sing in the accent color, easing each character into the finished text
            // color. Iterate grapheme clusters so accents and emoji stay together.
            let count = current.count
            if UIAccessibility.isReduceMotionEnabled || count > 48 {
                runs.append((String(current), UIColor(lyricHex: accent)))
            } else {
                for (index, character) in current.enumerated() {
                    let mix = min(1, max(0, CGFloat(fraction * Double(count) - Double(index))))
                    func channel(_ shift: Int) -> CGFloat {
                        let from = CGFloat((accent >> shift) & 255)
                        let to = CGFloat((ink >> shift) & 255)
                        return (from + (to - from) * mix) / 255
                    }
                    runs.append((String(character), UIColor(red: channel(16), green: channel(8),
                                                            blue: channel(0), alpha: 1)))
                }
            }
        }
        if !upcoming.isEmpty { runs.append((String(upcoming), foreground.withAlphaComponent(0.58))) }
        return runs
    }
}

struct KaraokeLine: View {
    let cue: LyricCue
    @ObservedObject var progress: PlaybackProgress
    let adjustment: TimeInterval
    let theme: LyricTheme

    var body: some View {
        Text(styledLine).accessibilityLabel(Text(verbatim: cue.text))
    }

    private var styledLine: AttributedString {
        guard let highlight = cue.highlight(at: progress.position + adjustment) else {
            return AttributedString(cue.text)
        }
        var result = AttributedString()
        for run in highlight.runs(theme: theme) {
            var part = AttributedString(run.text)
            part.foregroundColor = Color(uiColor: run.color)
            result.append(part)
        }
        return result
    }
}
