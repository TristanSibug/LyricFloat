// swift-tools-version: 5.9
import PackageDescription

// Run the same catalog and timing code on Linux and macOS without UIKit or Spotify.
let package = Package(
    name: "LyricFloatChecks",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/jpsim/Yams.git", exact: "6.4.1")],
    targets: [
        .executableTarget(
            name: "LyricsTests",
            dependencies: ["Yams"],
            path: ".",
            exclude: [
                "LICENSE", "PRIVACY.md", "README.md", "docs", "LyricFloatLiveActivity",
                "LyricFloat/App.xcconfig", "LyricFloat/Info.plist", "LyricFloat/Assets.xcassets",
                "LyricFloat/KaraokeLine.swift", "LyricFloat/IconPreviews", "LyricFloat/Notices.txt", "LyricFloat/AppearancePickers.swift",
                "LyricFloat/DisplaySettings.swift", "LyricFloat/FloatingPlayer.swift",
                "LyricFloat/LockedLyricsSession.swift", "LyricFloat/LyricActivityAttributes.swift",
                "LyricFloat/LyricFloatApp.swift", "LyricFloat/LyricFont.swift", "LyricFloat/LyricLiveActivity.swift",
                "LyricFloat/LyricTheme.swift", "LyricFloat/NowPlaying.swift", "LyricFloat/OverlayModel.swift",
                "LyricFloat/Spotify.swift"
            ],
            sources: ["LyricFloat/SpotifySession.swift", "LyricFloat/LockedLyricsTaskID.swift", "LyricFloat/PlaybackSeek.swift",
                      "LyricFloat/Karaoke.swift", "LyricFloat/Lyricsfile.swift",
                      "LyricFloat/Lyrics.swift", "LyricFloat/LyricsCatalog.swift", "Tests/LyricsTests.swift"]
        )
    ]
)
