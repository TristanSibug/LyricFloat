import Foundation
import SwiftUI

@main
@MainActor
struct LyricFloatApp: App {
    var body: some Scene {
        WindowGroup {
            OverlayView()
        }
    }
}

@MainActor
private struct OverlayView: View {
    private enum Panel: String, Identifiable {
        case themes, appIcon, font, timing, display
        var id: String { rawValue }
    }

    @StateObject private var model = OverlayModel()
    @AppStorage("lyricFloat.theme") private var themeID = LyricTheme.defaultID
    @AppStorage("lyricFloat.font") private var lyricFont = LyricFont.system
    @State private var showingOptions = false
    @State private var panel: Panel?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var theme: LyricTheme { LyricTheme.find(themeID) }

    var body: some View {
        Group {
            if immersive {
                VStack(spacing: 12) {
                    header
                    NowPlaying(model: model, player: model.player, liveActivity: model.liveActivity,
                               lockedLyrics: model.lockedLyrics, theme: theme, font: lyricFont,
                               timing: { panel = .timing }, customize: { panel = .display })
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            } else {
                classic
            }
        }
        .scrollDisabled(showingOptions)
        .accessibilityHidden(showingOptions)
        .overlay(alignment: .top) {
            ZStack(alignment: .top) {
                if showingOptions {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showingOptions = false }
                        .accessibilityHidden(true)
                        .transition(.identity)

                    optionsPanel
                        .transition(reduceMotion ? .opacity :
                            .scale(scale: 0.94, anchor: .topTrailing).combined(with: .opacity))
                        .frame(maxWidth: 480, alignment: .trailing)
                        .padding(.horizontal, 22)
                        .padding(.top, 78)
                        .padding(.bottom, 12)
                        .accessibilityElement(children: .contain)
                        .accessibilityAction(.escape) { showingOptions = false }
                }
            }
            // Limit the transition to the overlay so a tap can present its sheet immediately.
            .animation(reduceMotion ? .easeOut(duration: 0.12) : .snappy(duration: 0.22), value: showingOptions)
        }
        .foregroundStyle(theme.foreground)
        .background {
            if immersive {
                // AVKit needs its sample buffer layer mounted even while the reader is on top.
                LyricsPreview(player: model.player, theme: theme)
                    .aspectRatio(720.0 / 320, contentMode: .fit)
                    .accessibilityHidden(true)
                AlbumBackdrop(theme: theme, artwork: model.settings.albumColors ? model.artwork : nil)
                    .ignoresSafeArea()
            } else {
                theme.backdrop.ignoresSafeArea()
            }
        }
        .tint(theme.highlight)
        .preferredColorScheme(theme.colorScheme)
        .onOpenURL { model.handleSpotifyCallback($0) }
        .onAppear { model.setSceneActive(scenePhase == .active) }
        .onChange(of: scenePhase) { _, phase in
            model.setSceneActive(phase == .active)
        }
        .onChange(of: themeID, initial: true) { _, id in
            model.applyTheme(LyricTheme.find(id))
        }
        .onChange(of: lyricFont, initial: true) { _, font in
            model.applyFont(font)
        }
        .sheet(item: $panel) { panel in
            switch panel {
            case .display:
                DisplaySettingsView(settings: $model.settings, theme: theme)
            case .themes:
                ThemePickerView(themeID: $themeID)
            case .appIcon:
                AppIconPickerView(theme: theme)
            case .font:
                LyricFontPickerView(selection: $lyricFont, theme: theme)
            case .timing:
                TimingAdjustmentView(model: model, theme: theme)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var immersive: Bool {
        model.spotifySession.hasAccount && model.settings.layout == .immersive
    }

    private var classic: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header

                if model.spotifySession == .ready, let title = model.title {
                    track(title: title)
                        .padding(.top, 6)
                }

                LyricsPreview(player: model.player, theme: theme)
                    .aspectRatio(720.0 / 320, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 20))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(model.currentLine)

                FloatingControls(model: model, player: model.player, liveActivity: model.liveActivity,
                                 lockedLyrics: model.lockedLyrics, theme: theme)
            }
            .padding(.horizontal, 22)
            .padding(.top, 26)
            .padding(.bottom, 18)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            titleBar

            if !immersive {
                if model.canConnectSpotify {
                    SpotifyConnectButton(model: model, theme: theme)
                }
                if case .signedOut(let error?) = model.spotifySession {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(theme.secondary)
                }
            }
        }
    }

    private var titleBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lyric Float")
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)

                Group {
                    switch model.spotifySession {
                    case .ready:
                        Label("Spotify connected", systemImage: "checkmark.circle")
                    case .interrupted:
                        Label("Spotify connection interrupted", systemImage: "exclamationmark.circle")
                    case .checking, .authorizing:
                        Label("Connecting to Spotify", systemImage: "arrow.triangle.2.circlepath")
                    case .signedOut:
                        EmptyView()
                    }
                }
                .font(.footnote)
                .foregroundStyle(theme.secondary)
            }

            Spacer()
            Button {
                showingOptions = true
            } label: {
                let icon = Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(theme.foreground)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                if #available(iOS 26.0, *) {
                    icon.glassEffect(.regular.interactive(), in: Circle())
                } else {
                    icon.background(theme.surface, in: Circle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Options")
        }
    }

    @ViewBuilder
    private var optionsPanel: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let content = ViewThatFits(in: .vertical) {
            options.fixedSize(horizontal: false, vertical: true)
            ScrollView { options }
        }
        .frame(maxWidth: 280)

        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
        }
    }

    private var options: some View {
        VStack(spacing: 0) {
            option("Display", icon: "slider.horizontal.3") { panel = .display }
            option("Theme", icon: "paintpalette") { panel = .themes }
            option("App Icon", icon: "app") { panel = .appIcon }
            option("Font", icon: "textformat") { panel = .font }
            if model.canStartLyricsDisplay {
                option("Timing adjustment", icon: "clock") { panel = .timing }
            }
            if model.canDisconnectSpotify {
                Divider()
                option("Disconnect Spotify", icon: "link.badge.minus", role: .destructive,
                       action: model.disconnectSpotify)
            }
        }
        .padding(8)
    }

    private func option(_ title: String, icon: String, role: ButtonRole? = nil,
                        action: @escaping () -> Void) -> some View {
        Button(role: role) {
            showingOptions = false
            action()
        } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: icon)
            }
            .foregroundStyle(role == .destructive ? Color.red : theme.foreground)
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func track(title: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.title.bold())
                .accessibilityAddTraits(.isHeader)

            if let artist = model.artist, !artist.isEmpty {
                Text(artist)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondary)
            }
        }
    }
}

@MainActor
struct SpotifyConnectButton: View {
    @ObservedObject var model: OverlayModel
    let theme: LyricTheme

    var body: some View {
        Button {
            Task { await model.connectSpotify() }
        } label: {
            if model.spotifySession.hasAccount {
                Label("Reconnect Spotify", systemImage: "arrow.clockwise")
            } else {
                Text("Connect Spotify")
            }
        }
        .buttonStyle(ThemedButtonStyle(theme: theme))
        .accessibilityHint("Opens Spotify to connect to playback.")
    }
}

@MainActor
private struct FloatingControls: View {
    @ObservedObject var model: OverlayModel
    @ObservedObject var player: FloatingPlayer
    @ObservedObject var liveActivity: LyricLiveActivity
    @ObservedObject var lockedLyrics: LockedLyricsSession
    let theme: LyricTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.spotifySession == .ready, model.duration > 0 {
                PlaybackProgressView(progress: model.progress, duration: model.duration, theme: theme)
            }

            Button {
                player.toggle()
            } label: {
                Label(player.isActive ? "Close floating window" : "Float lyrics",
                      systemImage: player.isActive ? "pip.exit" : "pip.enter")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ThemedButtonStyle(theme: theme))
            .disabled(player.isStarting || (!player.isActive && (!player.isPossible || !model.canStartLyricsDisplay)))

            if !player.isSupported {
                Text("Picture in Picture is unavailable on this device.")
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
            } else if let error = player.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
            }

            Button(action: model.toggleLockScreenLyrics) {
                Label(liveActivity.isActive ? "Remove from Lock Screen" : "Show on Lock Screen",
                      systemImage: liveActivity.isActive ? "iphone.slash" : "lock.iphone")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(theme.surface, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(!liveActivity.isActive && !model.canStartLyricsDisplay)
            .opacity(liveActivity.isActive || model.canStartLyricsDisplay ? 1 : 0.45)

            if let message = liveActivity.message ?? lockedLyrics.message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(theme.secondary)
            }
        }
    }
}

@MainActor
private struct PlaybackProgressView: View {
    @ObservedObject var progress: PlaybackProgress
    let duration: TimeInterval
    let theme: LyricTheme

    var body: some View {
        VStack(spacing: 6) {
            ProgressView(value: progress.position, total: duration)
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(format(progress.position)) of \(format(duration))")

            HStack {
                Text(format(progress.position))
                Spacer()
                Text(format(duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(theme.secondary)
            .accessibilityHidden(true)
        }
    }

    private func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

struct ThemedButtonStyle: ButtonStyle {
    let theme: LyricTheme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(theme.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background(
                LinearGradient(colors: [theme.highlight, theme.highlight2], startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .opacity(configuration.isPressed ? 0.75 : 1)
            .opacity(isEnabled ? 1 : 0.45)
    }
}

@MainActor
private struct TimingAdjustmentView: View {
    @ObservedObject var model: OverlayModel
    let theme: LyricTheme
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: Binding(get: { model.adjustment }, set: { model.adjust(to: $0) }),
                            in: -10...10, step: 0.25) {
                        Text("\(model.adjustment.formatted(.number.precision(.fractionLength(2)))) seconds")
                            .foregroundStyle(theme.foreground)
                    }
                    .accessibilityLabel("Timing adjustment")
                    .listRowBackground(theme.surface)

                    Button("Reset to zero") { model.adjust(to: 0) }
                        .disabled(model.adjustment == 0)
                        .listRowBackground(theme.surface)
                } footer: {
                    Text("A positive value shows lyrics earlier.")
                        .foregroundStyle(theme.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.backdrop.ignoresSafeArea())
            .onChange(of: model.hasLyrics) { _, hasLyrics in
                if !hasLyrics { dismiss() }
            }
            .navigationTitle("Timing adjustment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .tint(theme.highlight)
        .preferredColorScheme(theme.colorScheme)
    }
}
