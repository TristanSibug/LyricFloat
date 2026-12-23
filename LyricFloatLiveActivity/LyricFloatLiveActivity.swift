import ActivityKit
import SwiftUI
import WidgetKit

@main
struct LyricFloatLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LyricActivityAttributes.self) { context in
            let theme = LyricTheme.find(context.state.themeID)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Cover(state: context.state, size: 28)
                    Text(context.state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    StatusIcon(context: context)
                }
                .foregroundStyle(theme.secondary)
                ActivityLyrics(context: context, theme: theme)
                if let fraction = context.state.fraction, !context.isStale {
                    ProgressView(value: fraction).tint(theme.highlight)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .activityBackgroundTint(theme.surface)
            .activitySystemActionForegroundColor(theme.foreground)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    HStack {
                        Cover(state: context.state, size: 24)
                        Text(context.state.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityLyrics(context: context, theme: nil)
                }
            } compactLeading: {
                Cover(state: context.state, size: 21)
            } compactTrailing: {
                StatusIcon(context: context)
            } minimal: {
                StatusIcon(context: context)
            }
        }
    }
}

private struct StatusIcon: View {
    let context: ActivityViewContext<LyricActivityAttributes>

    var body: some View {
        let paused = context.state.playing == false
        Image(systemName: context.isStale ? "arrow.clockwise" : (paused ? "pause.fill" : "waveform"))
            .accessibilityLabel(context.isStale ? "Lyrics need refresh" : (paused ? "Paused" : "Playing"))
    }
}

private struct Cover: View {
    let state: LyricActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        if let data = state.artwork, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(.rect(cornerRadius: 5))
                .accessibilityHidden(true)
        } else {
            Image(systemName: "music.note").accessibilityLabel("Lyric Float")
        }
    }
}

private struct ActivityLyrics: View {
    let context: ActivityViewContext<LyricActivityAttributes>
    let theme: LyricTheme?

    var body: some View {
        let state = context.state
        let font = LyricFont(rawValue: state.fontID) ?? .system
        let centered = state.centered == true
        let muted = theme?.secondary ?? Color.white.opacity(0.7)
        VStack(alignment: centered ? .center : .leading, spacing: 4) {
            if context.isStale {
                Text("Tap to refresh").font(.subheadline).foregroundStyle(muted)
            } else {
                Text(state.line)
                    .font(Font(font.uiFont(size: 19 * CGFloat(state.fontScale ?? 1), weight: .semibold)))
                    .foregroundStyle(theme?.foreground ?? .white)
                    .lineLimit(2).minimumScaleFactor(0.78)
                if let next = state.next, !next.isEmpty {
                    Text(next).font(Font(font.uiFont(size: 14, weight: .medium)))
                        .lineLimit(1).foregroundStyle(muted)
                }
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}
