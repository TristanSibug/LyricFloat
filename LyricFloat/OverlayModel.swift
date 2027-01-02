import Combine
import Foundation
import QuartzCore
import UIKit

// Only the progress bar and the active karaoke row observe playback ticks.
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

    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var activeIndex: Int?
    @Published private(set) var isPlaying = false
    @Published private(set) var permissions = PlaybackPermissions()
    @Published private(set) var artwork: AlbumArt?
    @Published private(set) var controlError: String?
    @Published private(set) var sendingCommand = false
    @Published var settings = DisplaySettings.load() {
        didSet {
            settings.save()
            update(forceFrame: true)
        }
    }
    @Published private(set) var pendingSeek: PlaybackSeek?
    @Published private(set) var seekRevision = 0
    private var confirmedSeek: (request: PlaybackSeek, time: TimeInterval)?
    private var commandID: UUID?
    private var commandTimeout: Task<Void, Never>?
    private var artworkID: UUID?
    private var nextLine: String?
    private var previousLine: String?
    var canControl: Bool { spotifySession == .ready && title != nil && !sendingCommand }
    @Published private(set) var title: String?
    @Published private(set) var artist: String?
    @Published private(set) var duration: TimeInterval = 0
    let progress = PlaybackProgress()
    @Published private(set) var currentLine = "Connect Spotify to see lyrics"
    @Published private(set) var adjustment: TimeInterval = 0

    @Published private(set) var spotifySession = SpotifySession.signedOut(nil)

    var canConnectSpotify: Bool { spotify.isConfigured && spotifySession.canAuthorize }
    var canDisconnectSpotify: Bool { spotifySession.hasAccount && !spotifySession.isAuthorizing }
    var hasLyrics: Bool { lyrics != nil }
    var canStartLyricsDisplay: Bool { hasLyrics && spotifySession == .ready }

    private var foreground = false
    private var playbackDisplayObservation: AnyCancellable?
    private var spotifyPoll: Task<Void, Never>?
    private var lyricsLookup: Task<Void, Never>?
    private var spotifyTrack: SpotifyTrack?
    var trackID: String? { spotifyTrack?.id }
    private var spotifyDisplayMessage = "Looking for Spotify playback…"
    private var nextLyricsAttempt: Date?
    private var theme = LyricTheme.defaultTheme
    private var lyricFont = LyricFont.system
    private var lastPlaybackSample: Date?

    private var playbackClock: Task<Void, Never>?
    private var clockPosition: TimeInterval = 0
    private var startedAt: TimeInterval?
    private var displayedFrame: (current: String, next: String?)?
    private var displayedHighlight: KaraokeHighlight?
    private var lastRenderedAt: TimeInterval = 0

    init() {
        if spotify.hasSavedConnection { spotifySession = .checking }
        player.onPlaybackRequest = { [weak self] playing in
            guard let self, self.isPlaying != playing else { return }
            self.send(playing ? .resume : .pause)
        }
        playbackDisplayObservation = player.$isActive
            .combineLatest(player.$isStarting, liveActivity.$isActive)
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.lockedLyrics.isActive && !self.liveActivity.isActive { self.lockedLyrics.stop() }
                    self.updateSpotifyActivity()
                    if self.player.isStarting { self.update(forceFrame: true) }
                }
            }
    }

    func setSceneActive(_ active: Bool) {
        if active && !foreground {
            // Refresh immediately, even if a background display kept the poll alive.
            stopPolling()
            spotifySession.resume(showingLyrics: showingLyrics)
            if spotifySession == .checking {
                lastPlaybackSample = nil
                setClock(position: progress.position, playing: false)
            }
        }
        foreground = active
        updateSpotifyActivity()
        if active { update(forceFrame: true) }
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

    func send(_ command: PlaybackCommand) {
        guard canControl else { return }
        let outgoing: PlaybackCommand
        switch command {
        case .previous where !permissions.previous, .next where !permissions.next, .seek where !permissions.seek:
            return
        case .seek(let position):
            guard let request = PlaybackSeek(position: position, duration: duration) else { return }
            pendingSeek = request
            outgoing = .seek(request.target)
        default: outgoing = command
        }
        confirmedSeek = nil
        controlError = nil
        let id = UUID()
        commandID = id
        sendingCommand = true
        commandTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.finishCommand(id, succeeded: false)
        }
        spotify.send(outgoing) { [weak self] succeeded in
            self?.finishCommand(id, succeeded: succeeded)
        }
    }

    private func finishCommand(_ id: UUID, succeeded: Bool) {
        guard id == commandID else { return }
        commandTimeout?.cancel()
        commandID = nil
        if let request = pendingSeek, succeeded {
            confirmedSeek = (request, CACurrentMediaTime())
            setClock(position: request.target, playing: isPlaying)
            seekRevision &+= 1
        }
        pendingSeek = nil
        sendingCommand = false
        controlError = succeeded ? nil : "Spotify couldn’t complete that action."
        // Discard any older state request before reading the result of this command.
        stopPolling()
        if shouldPoll { startPollingIfNeeded() }
    }

    private func stopPolling() {
        spotifyPoll?.cancel()
        spotifyPoll = nil
        spotify.cancelPlaybackRead()
    }

    func connectSpotify() async {
        guard canConnectSpotify else { return }
        spotifySession = .authorizing(reconnecting: spotifySession.hasAccount)
        controlError = nil
        updateSpotifyActivity()
        update(forceFrame: true)
        do {
            try await spotify.authorize()
            spotifySession.finishAuthorization(error: nil)
        } catch {
            spotifySession.finishAuthorization(error: error.localizedDescription)
        }
        updateSpotifyActivity()
        update(forceFrame: true)
    }

    func disconnectSpotify() {
        guard canDisconnectSpotify else { return }
        do {
            try spotify.disconnect()
        } catch {
            spotifySession = .interrupted(error.localizedDescription)
            return
        }
        player.stop()
        liveActivity.stop()
        lockedLyrics.stop()
        spotifySession = .signedOut(nil)
        lastPlaybackSample = nil
        setSpotifyTrack(nil)
        setClock(position: 0, playing: false)
        updateSpotifyActivity()
    }

    private func updateSpotifyActivity() {
        spotify.setActivity(foreground: foreground, showingLyrics: showingLyrics)
        if shouldPoll {
            startPollingIfNeeded()
        } else {
            stopPolling()
        }
        updatePlaybackClock()
    }

    private var showingLyrics: Bool {
        player.isActive || player.isStarting || liveActivity.isActive
    }

    private var shouldPoll: Bool {
        spotifySession.shouldPoll(foreground: foreground, showingLyrics: showingLyrics)
    }

    private var animatingWords: Bool {
        guard isPlaying, settings.karaokeEnabled, spotifySession == .ready,
              foreground || player.isActive || player.isStarting,
              let activeIndex, let lyrics else { return false }
        return !lyrics.cues[activeIndex].words.isEmpty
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
                    let interval = self?.animatingWords == true ? 40 : 125
                    try await Task.sleep(for: .milliseconds(interval))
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
            if spotifySession != .ready { spotifySession = .ready }
            lastPlaybackSample = Date()
            if let playback {
                if spotifyTrack?.id != playback.track.id {
                    setSpotifyTrack(playback.track)
                }
                if let seek = confirmedSeek {
                    let age = CACurrentMediaTime() - seek.time
                    if seek.request.shouldRetry(reported: playback.position, playing: playback.isPlaying,
                                                sinceConfirmation: age) {
                        return 0.2
                    }
                    confirmedSeek = nil
                }
                if permissions != playback.permissions { permissions = playback.permissions }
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
            let wasReady = spotifySession == .ready
            if !spotifySession.canAuthorize { spotifySession = .interrupted(error.localizedDescription) }
            lastPlaybackSample = nil
            setClock(position: currentPosition(), playing: false)
            // Retry a dropped session once promptly, then space out silent attempts.
            return wasReady ? 1 : 8
        }
    }

    private func setSpotifyTrack(_ track: SpotifyTrack?) {
        lyricsLookup?.cancel()
        lyricsLookup = nil
        spotifyTrack = track
        artwork = nil
        artworkID = nil
        activeIndex = nil
        nextLine = nil
        previousLine = nil
        permissions = PlaybackPermissions()
        pendingSeek = nil
        confirmedSeek = nil
        commandID = nil
        sendingCommand = false
        commandTimeout?.cancel()
        controlError = nil
        if let track {
            let request = UUID()
            artworkID = request
            spotify.fetchArtwork(for: track.id) { [weak self] image in
                guard let self, self.artworkID == request, let image else { return }
                self.artwork = AlbumArt(image)
                self.update(forceFrame: true)
            }
        }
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
                guard let self, self.spotifySession.hasAccount, self.spotifyTrack?.id == track.id else { return }
                self.lyrics = lyrics
                self.spotifyDisplayMessage = lyrics == nil ? "No timed lyrics found" : ""
                self.nextLyricsAttempt = nil
                self.lyricsLookup = nil
                self.update(forceFrame: true)
            } catch {
                guard !Task.isCancelled, let self, self.spotifySession.hasAccount, self.spotifyTrack?.id == track.id else { return }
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
        let playing = startedAt != nil
        if isPlaying != playing { isPlaying = playing }
        player.setPaused(!playing)

        if spotifySession.hasAccount || spotifySession.isAuthorizing, let message = spotifySession.message {
            render(current: message, next: nil, at: now, forceFrame: forceFrame)
            return
        }

        guard let lyrics else {
            let message = spotifySession.hasAccount ? spotifyDisplayMessage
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

        let ended = elapsed >= duration || cueTime >= lyrics.duration
        let active = ended ? nil : index
        let moved = activeIndex != active
        if moved { activeIndex = active }
        previousLine = active.flatMap { $0 > 0 ? lyrics.cues[$0 - 1].text : nil }
        // The immersive reader observes progress directly. Only generate extra video
        // frames while PiP or the Classic preview is actually visible.
        let visible = player.isActive || player.isStarting || (foreground && settings.layout == .classic)
        let highlight = settings.karaokeEnabled && visible
            ? active.flatMap { lyrics.cues[$0].highlight(at: cueTime) } : nil
        render(current: line, next: ended ? nil : next, at: now, forceFrame: forceFrame || moved,
               highlight: highlight)
    }

    private func render(current: String, next: String?, at now: TimeInterval, forceFrame: Bool,
                        highlight: KaraokeHighlight? = nil) {
        nextLine = next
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
        let wordChanged = highlight?.current != displayedHighlight?.current
            || (highlight != displayedHighlight && now - lastRenderedAt >= 0.06)
        if forceFrame || changed || refresh || wordChanged {
            player.render(.init(previous: spotifySession == .ready ? previousLine : nil,
                                current: current, next: next, theme: theme, lyricFont: lyricFont,
                                settings: settings, artwork: artwork, title: spotifySession == .ready ? title : nil,
                                highlight: highlight, fraction: duration > 0 ? progress.position / duration : 0))
            displayedFrame = (current, next)
            displayedHighlight = highlight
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
            fontID: lyricFont.rawValue,
            next: nextLine.map { String(decoding: $0.utf8.prefix(220), as: UTF8.self) },
            artwork: artwork?.thumbnail,
            centered: settings.centered,
            fontScale: Double(settings.size.scale),
            playing: isPlaying
        )
    }
}
