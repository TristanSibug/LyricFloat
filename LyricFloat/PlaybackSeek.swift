import Foundation

/// The bar measures time between the two extreme positions of the thumb's center.
struct SeekScale {
    let duration: TimeInterval
    let width: CGFloat
    let inset: CGFloat

    private var travel: CGFloat { max(0, width - 2 * inset) }

    func center(for position: TimeInterval) -> CGFloat {
        guard duration > 0 else { return inset }
        return inset + travel * min(1, max(0, position / duration))
    }

    func position(at x: CGFloat) -> TimeInterval? {
        guard travel > 0, duration > 0, x.isFinite else { return nil }
        let fraction = min(1, max(0, (x - inset) / travel))
        return fraction * duration
    }
}

struct PlaybackSeek {
    let target: TimeInterval

    init?(position: TimeInterval, duration: TimeInterval) {
        guard position.isFinite, duration.isFinite, duration > 0 else { return nil }
        // Asking Spotify for exactly the track duration can skip to the next track.
        target = min(max(0, duration - 0.001), max(0, position))
    }

    // App Remote can acknowledge a seek before getPlayerState reflects it. Allow
    // a bounded retry window, then always defer to Spotify (including remote edits).
    func shouldRetry(reported: TimeInterval, playing: Bool, sinceConfirmation age: TimeInterval) -> Bool {
        let expected = target + (playing ? age : 0)
        return age < 1 && abs(reported - expected) > 0.75
    }
}
