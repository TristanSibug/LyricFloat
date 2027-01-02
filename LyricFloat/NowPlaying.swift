import SwiftUI

struct AlbumBackdrop: View {
    let theme: LyricTheme
    let artwork: AlbumArt?

    var body: some View {
        ZStack {
            theme.backdrop
            if let artwork {
                RadialGradient(colors: [Color(uiColor: artwork.primary).opacity(theme.isLight ? 0.23 : 0.38), .clear],
                               center: .topLeading, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Color(uiColor: artwork.secondary).opacity(theme.isLight ? 0.19 : 0.32), .clear],
                               center: .bottomTrailing, startRadius: 0, endRadius: 440)
            }
        }
    }
}

@MainActor
struct NowPlaying: View {
    @ObservedObject var model: OverlayModel
    @ObservedObject var player: FloatingPlayer
    @ObservedObject var liveActivity: LyricLiveActivity
    @ObservedObject var lockedLyrics: LockedLyricsSession
    let theme: LyricTheme
    let font: LyricFont
    let timing: () -> Void
    let customize: () -> Void

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content.frame(minHeight: 540) }
        }
    }

    private var content: some View {
        VStack(spacing: 12) {
            if model.spotifySession == .ready, let title = model.title {
                HStack(spacing: 12) {
                    Group {
                        if let image = model.artwork?.image {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "music.note").font(.title3)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(theme.highlight.opacity(0.18))
                        }
                    }
                    .frame(width: 54, height: 54)
                    .clipShape(.rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline).lineLimit(2)
                        if let artist = model.artist {
                            Text(artist).font(.subheadline).foregroundStyle(theme.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if liveActivity.isActive {
                        Label("Live", systemImage: "waveform").font(.caption.bold())
                            .foregroundStyle(theme.highlight)
                    }
                }
                .padding(12)
                .background(theme.surface.opacity(0.65), in: RoundedRectangle(cornerRadius: 20))
            }

            Group {
                if let message = model.spotifySession.message {
                    VStack(spacing: 16) {
                        if model.canConnectSpotify {
                            Image(systemName: "exclamationmark.circle")
                                .font(.largeTitle)
                                .foregroundStyle(theme.secondary)
                                .accessibilityHidden(true)
                        } else {
                            ProgressView().controlSize(.large)
                        }
                        Text(message)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        if model.canConnectSpotify {
                            SpotifyConnectButton(model: model, theme: theme)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let lyrics = model.lyrics {
                    ScrollingLyrics(model: model, lyrics: lyrics, theme: theme, font: font)
                        .id(model.trackID)
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "music.note.list").font(.largeTitle)
                        Text(model.currentLine).font(.headline).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(theme.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minHeight: 160)

            if model.spotifySession == .ready, model.duration > 0 {
                transport
            }
            displayButtons
            if let message = model.controlError ?? player.errorMessage ?? liveActivity.message ?? lockedLyrics.message {
                Text(message).font(.footnote).foregroundStyle(theme.secondary)
            } else if !player.isSupported {
                Text("Picture in Picture is unavailable on this device.").font(.footnote)
            }
        }
    }

    private var transport: some View {
        VStack(spacing: 0) {
            let trackID = model.trackID
            SeekBar(progress: model.progress, duration: model.duration, theme: theme,
                    enabled: model.canControl && model.permissions.seek, pending: model.pendingSeek?.target) {
                guard trackID == model.trackID else { return }
                model.send(.seek($0))
            }
            .id(trackID)
            .padding(.horizontal, 8)
            HStack(spacing: 0) {
                Button(action: timing) {
                    ViewThatFits(in: .horizontal) {
                        Label(String(format: "%+.2fs", model.adjustment), systemImage: "clock")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .fixedSize()
                            .frame(minWidth: 88)
                        Image(systemName: "clock").frame(width: 44)
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .layoutPriority(1)
                .disabled(!model.hasLyrics)
                .accessibilityLabel("Timing adjustment")
                .accessibilityValue("\(model.adjustment) seconds")
                transportButton("Previous track", "backward.end.fill", enabled: model.permissions.previous) {
                    model.send(.previous)
                }
                Button {
                    model.send(model.isPlaying ? .pause : .resume)
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3).foregroundStyle(theme.backdrop)
                        .frame(width: 48, height: 48).background(theme.foreground, in: Circle())
                }
                .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
                .disabled(!model.canControl)
                transportButton("Next track", "forward.end.fill", enabled: model.permissions.next) {
                    model.send(.next)
                }
                Button {
                    model.settings.karaokeEnabled.toggle()
                } label: {
                    Image(systemName: model.settings.karaokeEnabled ? "mic.fill" : "mic")
                        .foregroundStyle(model.settings.karaokeEnabled ? theme.onAccent : theme.foreground)
                        .frame(width: 34, height: 34)
                        .background(model.settings.karaokeEnabled ? theme.highlight : .clear, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Karaoke mode")
                .accessibilityValue(model.settings.karaokeEnabled ? "On" : "Off")
                .accessibilityHint("Highlights timed words here and in Picture in Picture.")
                Button(action: customize) {
                    Image(systemName: "textformat.size")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Display settings")
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
    }

    private func transportButton(_ title: String, _ icon: String, enabled: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3)
                .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .disabled(!enabled || !model.canControl)
    }

    private var displayButtons: some View {
        HStack(spacing: 10) {
            Button { player.toggle() } label: {
                Label(player.isActive ? "Close float" : "Float lyrics",
                      systemImage: player.isActive ? "pip.exit" : "pip.enter")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ThemedButtonStyle(theme: theme))
            .disabled(player.isStarting || (!player.isActive && (!player.isPossible || !model.canStartLyricsDisplay)))
            Button(action: model.toggleLockScreenLyrics) {
                Label(liveActivity.isActive ? "End live" : "Lock Screen",
                      systemImage: liveActivity.isActive ? "lock.open" : "lock")
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(!liveActivity.isActive && !model.canStartLyricsDisplay)
        }
        .font(.subheadline.weight(.semibold))
        .minimumScaleFactor(0.85)
    }
}

private struct SeekBar: View {
    @ObservedObject var progress: PlaybackProgress
    let duration: TimeInterval
    let theme: LyricTheme
    let enabled: Bool
    let pending: TimeInterval?
    let seek: (TimeInterval) -> Void
    @GestureState private var preview: TimeInterval?

    var body: some View {
        let position = min(preview ?? pending ?? progress.position, duration)
        VStack(spacing: 0) {
            if enabled || pending != nil {
                GeometryReader { geometry in
                    let scale = SeekScale(duration: duration, width: geometry.size.width, inset: 16)
                    let center = scale.center(for: position)
                    ZStack(alignment: .leading) {
                        Capsule().fill(theme.secondary.opacity(0.32)).frame(height: 5)
                        Capsule().fill(theme.highlight).frame(width: center, height: 5)
                        thumb.offset(x: center - scale.inset)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .local)
                            .updating($preview) { touch, value, _ in
                                value = scale.position(at: touch.location.x)
                            }
                            .onEnded { touch in
                                // Use the actual release coordinate, even for a tap with no movement.
                                if enabled, let target = scale.position(at: touch.location.x) {
                                    seek(target)
                                }
                            }
                    )
                }
                .frame(height: 44)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(time(position)) of \(time(duration))")
                .accessibilityAdjustableAction { direction in
                    guard enabled else { return }
                    switch direction {
                    case .increment: seek(position + 10)
                    case .decrement: seek(position - 10)
                    @unknown default: break
                    }
                }
                .disabled(!enabled)
            } else {
                ProgressView(value: position, total: duration).frame(height: 44)
            }

            HStack {
                Text(time(position))
                Spacer()
                Text(time(duration))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .font(.caption.monospacedDigit()).foregroundStyle(theme.secondary)
        }
    }

    @ViewBuilder
    private var thumb: some View {
        let handle = Capsule().fill(.white).frame(width: 32, height: 20)
        if #available(iOS 26.0, *), preview != nil {
            Capsule().fill(.white.opacity(0.32)).frame(width: 32, height: 20)
                .glassEffect(.regular, in: Capsule())
                .scaleEffect(1.18)
        } else {
            handle.shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                .scaleEffect(preview == nil ? 1 : 1.12)
        }
    }

    private func time(_ seconds: Double) -> String {
        String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

@MainActor
private struct ScrollingLyrics: View {
    @ObservedObject var model: OverlayModel
    let lyrics: Lyrics
    let theme: LyricTheme
    let font: LyricFont
    @State private var browsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title2) private var baseSize: CGFloat = 25

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(lyrics.cues.indices, id: \.self) { index in
                            row(index).id(index)
                        }
                    }
                    .padding(.vertical, geometry.size.height * 0.34)
                }
                .scrollIndicators(.hidden)
                .mask(LinearGradient(stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.09),
                    .init(color: .black, location: 0.91), .init(color: .clear, location: 1)
                ], startPoint: .top, endPoint: .bottom))
                .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { _ in browsing = true })
                .onChange(of: model.activeIndex, initial: true) { old, current in
                    guard !browsing else { return }
                    let destination = current ?? (model.progress.position >= lyrics.duration ? lyrics.cues.count - 1 : 0)
                    withAnimation(reduceMotion || old == current ? nil : .easeInOut(duration: 0.32)) {
                        proxy.scrollTo(destination, anchor: .center)
                    }
                }
                .onChange(of: model.seekRevision) {
                    guard browsing else { return }
                    browsing = false
                    proxy.scrollTo(model.activeIndex ?? 0, anchor: .center)
                }
                .overlay(alignment: .bottom) {
                    if browsing {
                        Button {
                            browsing = false
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                proxy.scrollTo(model.activeIndex ?? 0, anchor: .center)
                            }
                        } label: {
                            Label("Follow lyrics", systemImage: "scope").font(.subheadline.bold())
                                .padding(.horizontal, 16).frame(minHeight: 44)
                                .background(.thickMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let cue = lyrics.cues[index]
        let active = model.activeIndex == index
        let centered = model.settings.centered
        let canSeek = model.permissions.seek && model.canControl
        let label = Group {
            if active && model.settings.karaokeEnabled && !cue.words.isEmpty {
                KaraokeLine(cue: cue, progress: model.progress, adjustment: model.adjustment, theme: theme)
            } else {
                Text(cue.text.isEmpty ? "♪" : cue.text)
                    .foregroundStyle(theme.foreground.opacity(active ? 1 : 0.58))
            }
        }
        .font(Font(font.uiFont(size: baseSize * model.settings.size.scale, weight: .bold)))
        .multilineTextAlignment(centered ? .center : .leading)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: centered ? .center : .leading)
        .contentShape(Rectangle())
        .accessibilityAddTraits(active ? .isSelected : [])

        return Group {
            if canSeek {
                Button {
                    browsing = false
                    model.send(.seek(cue.seekPosition(adjustment: model.adjustment, duration: model.duration)))
                } label: { label }
                .buttonStyle(.plain)
                .accessibilityHint("Seek to this lyric")
            } else {
                label
            }
        }
    }
}
