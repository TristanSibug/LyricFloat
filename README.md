# Lyric Float

Follow Spotify lyrics on your iPhone. Read along in the app, keep a floating window over other apps, or see the next line on your Lock Screen.

<p align="center">
  <img src="docs/screenshots/now-playing.png" width="260" alt="Immersive view with the current line highlighted above Spotify playback controls">
  <img src="docs/screenshots/floating-lyrics-compact.png" width="260" alt="Picture in Picture showing the album cover, song title, current lyric and next line">
</p>

This guide covers **Lyric Float 2.1**. [Download the stable release](https://github.com/TristanSibug/LyricFloat/releases/latest). If you’re using 1.x, see the [1.0.3 guide](https://github.com/TristanSibug/LyricFloat/blob/v1.0.3/README.md).

## Install and connect

You’ll need an iPhone running iOS 17 or later and the Spotify app on the same phone. Continuous Lock Screen sync requires iOS 26.

1. Download `LyricFloat.ipa` from [GitHub Releases](https://github.com/TristanSibug/LyricFloat/releases) and sideload it with AltStore. Choose **Keep App Extensions** for Lock Screen lyrics. If you’re updating, use the same AltStore account as before.
2. Start a song in Spotify. Open Lyric Float, tap **Connect Spotify**, and approve the connection in Spotify.
3. Once the lyrics appear, tap **Float lyrics** to use Picture in Picture or **Lock Screen** to start a Live Activity.

## Read along or replay a verse

The **Immersive** layout scrolls with the song and highlights the current line. Scroll back to read an earlier verse without changing playback. Tap **Follow lyrics** to return to the line playing now.

To hear a line again, tap it. Tap the playback bar to jump to a time, or drag to preview the time and lift your finger to seek. You can also pause or skip tracks. Spotify decides which controls are available for each song.

### Karaoke mode

Tap the microphone beside **aA** to highlight words as they’re sung. Tap again to turn it off. The button lights up when karaoke is on. It controls highlighting only and never records audio.

The same setting applies to Picture in Picture. Lyric Float remembers your choice and follows whole lines whenever a song or verse has no word timing. In Classic, open **Options → Display → Karaoke mode**. The Lock Screen always shows whole lines.

## Customize the display

Tap **aA** beside the playback controls or open the three-dot menu and choose **Display**. You can change the text size, center the lyrics, or turn off **Album colors**. Choose **Classic** if you prefer a preview of the floating window in place of the scrolling lyrics.

<p align="center">
  <img src="docs/screenshots/options-menu.png" width="240" alt="Options menu with Display, Theme, App Icon, Font and Timing adjustment">
  <img src="docs/screenshots/display-settings.png" width="240" alt="Display settings with Immersive, album colors, album tint and two lyric lines selected">
</p>

The **Options** menu also lets you change the theme, lyric font, and Home Screen icon.

### Picture in Picture

Under **Display → Floating window**, choose a background that matches your theme, **OLED black**, or **Album tint**. In Immersive mode, turn off **Show album art and song title** to give the lyrics more room. The playback progress bar stays visible either way.

| Lyric lines | What the window shows |
| --- | --- |
| 1 | Current line only |
| 2 | Current and next lines |
| 3 | Previous, current, and next lines |

### Lock Screen and Dynamic Island

Tap **Lock Screen** in Immersive or **Show on Lock Screen** in Classic. The lyrics card shows the current line and the next one. Spotify’s player already shows the song details and progress. On supported iPhones, press and hold the Dynamic Island to see the lyrics.

<p align="center">
  <img src="docs/screenshots/lock-screen.jpg" width="520" alt="Two lines of lyrics below Spotify’s Lock Screen player and the iOS sync indicator">
</p>

On **iOS 26**, lyrics can follow playback across songs for up to 15 minutes per session. iOS may show a separate sync indicator. A pause or lost Spotify connection lasting 30 seconds can end the session early. To start another session, tap **Lock Screen** again.

On **iOS 17 and 18**, updates may stop when iOS suspends the app. Tap the lyrics card to reopen Lyric Float and refresh it.

## Troubleshooting

**Spotify connection interrupted?** When you return to Lyric Float, it checks what’s playing. If the connection fails, start a song in Spotify and tap **Reconnect Spotify** in Immersive or Classic. You can leave your saved account connected.

**Lyrics out of sync?** Tap the clock beside the playback controls or open **Options → Timing adjustment**. Increase the value if lyrics appear late and decrease it if they appear early. Each step changes the timing by 0.25 seconds. Tap **Reset to zero** to undo the adjustment. It also resets when the song changes.

**No timed lyrics found?** Lyric Float looks up synced lyrics on [LRCLIB](https://lrclib.net/). If the album lookup fails to find a match, the app checks other releases with the same title and artist and a duration within two seconds. Some songs only have plain text, which has no timing information.

To disconnect, choose **Options → Disconnect Spotify**. This removes the saved Spotify token from your iPhone. [Privacy policy](PRIVACY.md)

## Build from source

The app uses Spotify’s iOS SDK 5.0.1 and [Yams](https://github.com/jpsim/Yams) 6.4.1 via Swift Package Manager. Yams reads LRCLIB’s [Lyricsfile](https://github.com/tranxuanthang/lyricsfile) word timings. In your [Spotify Dashboard](https://developer.spotify.com/dashboard), enable **iOS** for your app and register the following values.

| Setting | Value |
| --- | --- |
| Bundle ID | `app.lyricfloat.remote` |
| Redirect URI | `app.lyricfloat.remote.oauth://callback` |

Use your app’s public client ID for `SPOTIFY_CLIENT_ID`. Never include a client secret. [Spotify iOS setup](https://developer.spotify.com/documentation/ios/getting-started)

### Build an IPA without a Mac

1. In your fork, open **Actions → Build Lyric Float for iPhone → Run workflow** and select the branch you want to build.
2. Enter the public client ID or set the repository variable `SPOTIFY_CLIENT_ID` under **Settings → Secrets and variables → Actions → Variables**. Without a client ID, the workflow runs the tests and checks compilation but skips IPA packaging.
3. Download the **LyricFloat** artifact within three days of the completed run. Unzip it and sideload `LyricFloat.ipa` with AltStore.

### Build in Xcode

Open `LyricFloat.xcodeproj` in Xcode 26 or later. Set `SPOTIFY_CLIENT_ID` in the app target’s build settings, choose your signing team for the app and Live Activity extension, and select your iPhone.

Lyric lookup sends the track’s title, artist, duration, and album name when available to LRCLIB. Review the [Spotify Developer Policy](https://developer.spotify.com/policy) before distributing a Spotify-connected build.

### Run the offline lyrics tests

With Swift 6.2 on Linux or macOS, run the command below from the repository root. Swift Package Manager downloads Yams on the first run. The tests use local lyrics and simulated LRCLIB responses.

```sh
swift run LyricsTests
```
