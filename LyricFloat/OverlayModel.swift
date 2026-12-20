import Combine
import Foundation
import QuartzCore
import UIKit

// Only the progress bar needs to redraw on every playback tick.
@MainActor
final class PlaybackProgress: ObservableObject {
    @Published fileprivate(set) var position: TimeInterval = 0
}

@MainActor
final class OverlayModel: ObservableObject {
    let player = FloatingPlayer()
    let liveActivity = LyricLiveActivity()
    let lockedLyrics = LockedLyricsSession()
    private let catalog = LyricsCatalog()
    private let spotify = Spotify()

    @Published private var lyrics: Lyrics?
    @Published private(set) var title: String?
    @Published private(set) var artist: String?
    @Published private(set) var duration: TimeInterval = 0
    let progress = PlaybackProgress()
    @Published private(set) var currentLine = "Connect Spotify to see lyrics"
    @Published private(set) var adjustment: TimeInterval = 0

    @Published private(set) var isSpotifyConnected = false
    @Published private(set) var isConnectingSpotify = false
    @Published private(set) var spotifyStatus: String?

    var canConnectSpotify: Bool { spotify.isConfigured }
    var canDisconnectSpotify: Bool { !isConnectingSpotify && (isSpotifyConnected || spotify.hasSavedConnection) }
    var hasLyrics: Bool { lyrics != nil }
    var canStartLyricsDisplay: Bool { hasLyrics && isSpotifyConnected && spotifyStatus == nil }

    private var foreground = false
    private var playbackDisplayObservation: AnyCancellable?
    private var spotifyPoll: Task<Void, Never>?
    private var lyricsLookup: Task<Void, Never>?
    private var spotifyTrack: SpotifyTrack?
    private var spotifyDisplayMessage = "Looking for Spotify playback…"
    private var nextLyricsAttempt: Date?
    private var theme = LyricTheme.defaultTheme
    private var lyricFont = LyricFont.system
    private var lastPlaybackSample: Date?

    private var playbackClock: Task<Void, Never>?
    private var clockPosition: TimeInterval = 0
    private var startedAt: TimeInterval?
    private var displayedFrame: (current: String, next: String?)?
    private var lastRenderedAt: TimeInterval = 0

    init() {
        playbackDisplayObservation = player.$isActive
            .combineLatest(player.$isStarting, liveActivity.$isActive)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.lockedLyrics.isActive && !self.liveActivity.isActive { self.lockedLyrics.stop() }
                    self.updateSpotifyActivity()
                }
            }
    }

    func setSceneActive(_ active: Bool) {
        let becomingActive = active && !foreground
        foreground = active
        updateSpotifyActivity()
        guard active else { return }
        update(forceFrame: true)
        if becomingActive, spotify.hasSavedConnection {
            Task { [weak self] in await self?.connectSpotify(restoring: true) }
        }
    }

    func handleSpotifyCallback(_ url: URL) {
        spotify.handleCallback(url)
    }

    func toggleLockScreenLyrics() {
        if liveActivity.isActive {
            lockedLyrics.stop()
            liveActivity.stop()
        } else if canStartLyricsDisplay {
            liveActivity.start(lockScreenState(line: currentLine), lastPlaybackSample: lastPlaybackSample)
            if #available(iOS 26.0, *), liveActivity.isActive {
                lockedLyrics.start(at: CACurrentMediaTime()) { [weak liveActivity] in
                    liveActivity?.stop()
                }
                // A failed background request must not leave a stale card behind.
                if !lockedLyrics.isActive { liveActivity.stop() }
            }
        }
    }

    func applyTheme(_ theme: LyricTheme) {
        guard self.theme != theme else { return }
        self.theme = theme
        update(forceFrame: true)
    }

    func applyFont(_ font: LyricFont) {
        guard lyricFont != font else { return }
        lyricFont = font
        update(forceFrame: true)
    }

    func adjust(to time: TimeInterval) {
        adjustment = time
        update(forceFrame: true)
    }

    func connectSpotify(restoring: Bool = false) async {
        guard !isConnectingSpotify, !isSpotifyConnected, canConnectSpotify else { return }
        isConnectingSpotify = true
        spotifyStatus = nil
        defer { isConnectingSpotify = false }
        do {
            try await spotify.connect(restoring: restoring)
            isSpotifyConnected = true
            prepareSpotifyTimeline()
        } catch {
            spotifyStatus = error.localizedDescription
        }
    }

    private func prepareSpotifyTimeline() {
        lyrics = nil
        title = nil
        artist = nil
        duration = 0
        adjustment = 0
        spotifyDisplayMessage = "Looking for Spotify playback…"
        spotifyStatus = nil
        setClock(position: 0, playing: false)
        updateSpotifyActivity()
    }

    func disconnectSpotify() {
        do {
            try spotify.disconnect()
        } catch {
            spotifyStatus = error.localizedDescription
            return
        }
        player.stop()
        liveActivity.stop()
        lockedLyrics.stop()
        isSpotifyConnected = false
        lastPlaybackSample = nil
        setSpotifyTrack(nil)
        spotifyStatus = nil
        setClock(position: 0, playing: false)
        updateSpotifyActivity()
    }

    private func updateSpotifyActivity() {
        spotify.setActivity(foreground: foreground, showingLyrics: showingLyrics)
        if shouldPoll {
            startPollingIfNeeded()
        } else {
            // A sleeping poll must not delay the first sample after returning to the app.
            spotifyPoll?.cancel()
            spotifyPoll = nil
        }
        updatePlaybackClock()
    }

    private var showingLyrics: Bool {
        player.isActive || player.isStarting || liveActivity.isActive
    }

    private var shouldPoll: Bool {
        isSpotifyConnected && (foreground || showingLyrics)
    }

    private func updatePlaybackClock() {
        guard shouldPoll else {
            playbackClock?.cancel()
            playbackClock = nil
            return
        }
        guard playbackClock == nil else { return }

        playbackClock = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(125))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                self.update()
            }
        }
    }

    private func startPollingIfNeeded() {
        guard spotifyPoll == nil else { return }
        spotifyPoll = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = await self?.pollSpotifyIfNeeded() else { break }
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    break
                }
            }
            if !Task.isCancelled { self?.spotifyPoll = nil }
        }
    }

    private func pollSpotifyIfNeeded() async -> TimeInterval? {
        guard shouldPoll else { return nil }
        do {
            let playback = try await spotify.playback()
            guard !Task.isCancelled, shouldPoll else { return nil }
            spotifyStatus = nil
            lastPlaybackSample = Date()
            if let playback {
                if spotifyTrack?.id != playback.track.id {
                    setSpotifyTrack(playback.track)
                }
                loadTimedLyricsIfNeeded(for: playback.track)
                setClock(position: playback.position, playing: playback.isPlaying)
            } else {
                if spotifyTrack != nil { setSpotifyTrack(nil) }
                spotifyDisplayMessage = "Play a song in Spotify"
                setClock(position: 0, playing: false)
            }
            return 3
        } catch {
            guard !Task.isCancelled, shouldPoll else { return nil }
            spotifyStatus = error.localizedDescription
            lastPlaybackSample = nil
            setClock(position: currentPosition(), playing: false)
            return 3
        }
    }

    private func setSpotifyTrack(_ track: SpotifyTrack?) {
        lyricsLookup?.cancel()
        lyricsLookup = nil
        spotifyTrack = track
        lyrics = nil
        title = track?.title
        artist = track?.artist
        duration = track?.duration ?? 0
        adjustment = 0
        nextLyricsAttempt = track == nil ? nil : .distantPast
        spotifyDisplayMessage = track == nil ? "Play a song in Spotify" : "Finding timed lyrics…"
    }

    private func loadTimedLyricsIfNeeded(for track: SpotifyTrack) {
        guard lyricsLookup == nil, let nextLyricsAttempt, nextLyricsAttempt <= Date() else { return }
        let catalog = self.catalog
        spotifyDisplayMessage = "Finding timed lyrics…"
        lyricsLookup = Task { [weak self] in
            do {
                let lyrics = try await catalog.match(title: track.title, artist: track.artist,
                                                     album: track.album, duration: track.duration)
                try Task.checkCancellation()
                guard let self, self.isSpotifyConnected, self.spotifyTrack?.id == track.id else { return }
                self.lyrics = lyrics
                self.spotifyDisplayMessage = lyrics == nil ? "No timed lyrics found" : ""
                self.nextLyricsAttempt = nil
                self.lyricsLookup = nil
                self.update(forceFrame: true)
            } catch {
                guard !Task.isCancelled, let self, self.isSpotifyConnected, self.spotifyTrack?.id == track.id else { return }
                self.spotifyDisplayMessage = "The lyrics service will retry shortly"
                self.nextLyricsAttempt = Date().addingTimeInterval(25)
                self.lyricsLookup = nil
                self.update(forceFrame: true)
            }
        }
    }

    private func currentPosition(at now: TimeInterval = CACurrentMediaTime()) -> TimeInterval {
        clockPosition + (startedAt.map { now - $0 } ?? 0)
    }

    private func setClock(position: TimeInterval, playing: Bool) {
        clockPosition = max(0, position)
        startedAt = playing ? CACurrentMediaTime() : nil
        update(forceFrame: true)
    }

    private func update(forceFrame: Bool = false) {
        let now = CACurrentMediaTime()
        let elapsed = currentPosition(at: now)
        if elapsed >= duration {
            clockPosition = duration
            startedAt = nil
        }
        let position = min(elapsed, duration)
        if progress.position != position { progress.position = position }
        player.setPaused(startedAt == nil)

        if isSpotifyConnected, let spotifyStatus {
            render(current: spotifyStatus, next: nil, at: now, forceFrame: forceFrame)
            return
        }

        guard let lyrics else {
            let message = isSpotifyConnected ? spotifyDisplayMessage
                : (canConnectSpotify ? "Connect Spotify to see lyrics" : "Spotify is unavailable in this build")
            render(current: message, next: nil, at: now, forceFrame: forceFrame)
            return
        }

        let cueTime = elapsed + adjustment
        let index = lyrics.index(at: cueTime)
        let nextIndex = (index ?? -1) + 1
        let next = lyrics.cues.indices.contains(nextIndex) ? lyrics.cues[nextIndex].text : nil
        let line: String
        if elapsed >= duration || cueTime >= lyrics.duration {
            line = "End of lyrics"
        } else if let index {
            line = lyrics.cues[index].text.isEmpty ? "♪" : lyrics.cues[index].text
        } else {
            line = "♪"
        }

        render(current: line, next: next, at: now, forceFrame: forceFrame)
    }

    private func render(current: String, next: String?, at now: TimeInterval, forceFrame: Bool) {
        if currentLine != current { currentLine = current }
        if lockedLyrics.isActive {
            let sampleIsFresh = lastPlaybackSample.map { Date().timeIntervalSince($0) < 15 } ?? false
            lockedLyrics.update(playing: startedAt != nil && sampleIsFresh, at: now)
        }
        if liveActivity.isActive, lastPlaybackSample != nil {
            liveActivity.publish(lockScreenState(line: current), lastPlaybackSample: lastPlaybackSample)
        }
        let changed = displayedFrame?.current != current || displayedFrame?.next != next
        let refresh = now - lastRenderedAt >= 1 && (player.isActive || player.isStarting)
        if forceFrame || changed || refresh {
            player.render(current: current, next: next, theme: theme, lyricFont: lyricFont)
            displayedFrame = (current, next)
            lastRenderedAt = now
        }
    }

    private func lockScreenState(line: String) -> LyricLiveActivity.State {
        let song = String(decoding: (title ?? "Lyric Float").utf8.prefix(128), as: UTF8.self)
        let header: String
        if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
            let performer = String(decoding: artist.utf8.prefix(64), as: UTF8.self)
            header = "\(song) ⋅ \(performer)"
        } else {
            header = song
        }
        return LyricLiveActivity.State(
            title: header,
            line: String(decoding: line.utf8.prefix(400), as: UTF8.self),
            themeID: theme.id,
            fontID: lyricFont.rawValue
        )
    }
}
