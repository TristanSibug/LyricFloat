# Lyric Float

Follow Spotify lyrics while you use other apps or lock your iPhone. Lyric Float reads playback from Spotify on the same phone and looks up timed lyrics on LRCLIB.

You’ll need iOS 17 or later. Continuous Lock Screen sync requires iOS 26.

[Privacy policy](PRIVACY.md)

<p align="center">
  <img src="docs/screenshots/now-playing.png" width="240" alt="Lyric Float now playing in the Sunrise theme">
  <img src="docs/screenshots/floating-lyrics-compact.png" width="240" alt="Compact Picture in Picture lyrics window">
</p>

## Install and connect

1. Download `LyricFloat.ipa` from [GitHub Releases](https://github.com/TristanSibug/LyricFloat/releases). Sideload it with AltStore and choose **Keep App Extensions**.
2. Play a song in Spotify, then open **Lyric Float** and tap **Connect Spotify**. Approve the connection in Spotify.
3. When lyrics appear, tap **Float lyrics** or **Show on Lock Screen**.

If you installed the previous App Remote build, update it with the same AltStore account. The app now appears as **Lyric Float** and can reuse its saved Spotify connection and appearance settings. If you also installed the older Spotify Web API build, you can remove that separate app from your iPhone.

## Appearance and playback

Open **Options** to change the theme, lyric font, or Home Screen icon. The theme and font apply to both Picture in Picture and the Lock Screen.

If the lyrics lag behind the music, open **Options → Timing adjustment** and increase the value. If they appear too soon, decrease it. Each step changes the timing by a quarter of a second. Tap **Reset to zero** to undo the adjustment. Timing resets when the song changes.

### When lyrics are missing

If LRCLIB can’t find timed lyrics for your album, Lyric Float checks other releases of the song. The title and artist must match, and the duration must be within two seconds. Some songs only have plain text, which Lyric Float can’t sync.

### Lock Screen sessions

On iOS 26, **Show on Lock Screen** follows playback across songs for up to 15 minutes. iOS may show a separate progress card. If iOS declines background sync, Lyric Float removes the lyrics card and shows the reason in the app. When a session ends, tap **Show on Lock Screen** to start another.

On earlier versions of iOS, lyrics can stop updating when iOS suspends the app. Tap the card to reopen Lyric Float and refresh it. [About Live Activities](https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities)

## Screenshots

<p align="center">
  <img src="docs/screenshots/lock-screen.jpg" width="540" alt="Live lyrics below Spotify’s Lock Screen player on iOS 26">
</p>

<details>
<summary>Themes, icons, and lyric fonts</summary>

<p>
  <img src="docs/screenshots/theme-picker.png" width="200" alt="Theme picker with Sunrise selected">
  <img src="docs/screenshots/app-icon-picker.png" width="200" alt="Home Screen app icon picker">
  <img src="docs/screenshots/lyrics-font-picker.png" width="200" alt="System, Rounded, Serif, and Monospaced lyric fonts">
</p>

</details>

<details>
<summary>Setup and playback controls</summary>

<p>
  <img src="docs/screenshots/connect-spotify.png" width="220" alt="Connect Spotify screen">
  <img src="docs/screenshots/options-menu.png" width="220" alt="Options menu with theme, app icon, font, and disconnect controls">
</p>
<p>
  <img src="docs/screenshots/floating-lyrics-large.png" width="220" alt="Expanded Picture in Picture lyrics window">
  <img src="docs/screenshots/lock-screen-sync.png" width="220" alt="In-app view while the Lock Screen sync session is active">
</p>

</details>

## Build an IPA without a Mac

In GitHub Actions, choose **Build Lyric Float for iPhone → Run workflow** and select your branch. Enter your Spotify app’s public client ID or set the repository variable `SPOTIFY_CLIENT_ID` under **Settings → Secrets and variables → Actions → Variables**. Never supply a client secret. Register the Spotify app as described below.

Download the **LyricFloat** artifact from the completed run within three days. Unzip it and sideload `LyricFloat.ipa` as described above. Without a client ID the workflow runs the tests and checks compilation, then skips packaging because Spotify would be unavailable.

## Run the offline lyrics tests

With Swift 6.2 on Linux or macOS, run these commands from the repository root. The tests use local responses for LRCLIB and require no Spotify account.

```sh
mkdir -p .build
swiftc LyricFloat/Lyrics.swift LyricFloat/LyricsCatalog.swift Tests/LyricsTests.swift -o .build/lyrics-tests
.build/lyrics-tests
```

## Build from source

Open `LyricFloat.xcodeproj` in Xcode 26 or later. The project pins Spotify’s iOS SDK at 5.0.1 via Swift Package Manager.

In your Spotify Dashboard app settings, enable **iOS** and register the bundle ID `app.lyricfloat.remote` and redirect URI `app.lyricfloat.remote.oauth://callback`. Set `SPOTIFY_CLIENT_ID` to your Spotify app’s public Client ID in Xcode and choose an iPhone target. [Spotify iOS setup](https://developer.spotify.com/documentation/ios/getting-started)

Lyric lookup sends the track’s title, artist, album, and duration to LRCLIB. Verify that the use case is permitted before distributing a Spotify-connected build. [Spotify Developer Policy](https://developer.spotify.com/policy)
