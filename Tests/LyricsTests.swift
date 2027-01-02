import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let timedFile = """
version: '1.0'
metadata: {title: Example, artist: Someone}
lines:
  - text: 'First test'
    start_ms: 1500
    words:
      - text: 'First '
        start_ms: 1600
        end_ms: 2000
      - text: test
        start_ms: 2200
        end_ms: 2700
  - text: Only a line
    start_ms: 3000
  - text: '世界💡'
    start_ms: 5000
    words:
      - {text: 世, start_ms: 5000}
      - {text: 界, start_ms: 5200}
      - {text: '💡', start_ms: 5700, end_ms: 11000}
"""

// Exercise the real URLSession request and decoding paths without contacting LRCLIB.
private final class CatalogStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let title = query.queryItems!.first { $0.name == "track_name" }!.value!
        precondition(url.host == "lrclib.net" && url.scheme == "https")
        precondition(query.queryItems!.contains(URLQueryItem(name: "artist_name", value: "A+B & C")))
        precondition(query.percentEncodedQuery!.contains("A%2BB%20%26%20C"))

        func respond(_ code: Int, _ body: String = "") {
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: Data(body.utf8))
            client!.urlProtocolDidFinishLoading(self)
        }

        if url.path == "/api/get" {
            precondition(query.queryItems!.contains(URLQueryItem(name: "album_name", value: "Album")))
            switch title {
            case "Exact":
                respond(200, #"{"trackName":"Exact","duration":120,"instrumental":false,"syncedLyrics":"[00:01]original"}"#)
            case "Karaoke", "Broken", "No legacy":
                let yaml = title == "Broken" ? "version: [" : timedFile
                var record: [String: Any] = ["trackName": title, "duration": 120, "instrumental": false,
                                              "lyricsfile": yaml, "hasWordSync": true]
                if title != "No legacy" { record["syncedLyrics"] = "[00:01.50]First test" }
                respond(200, String(decoding: try! JSONSerialization.data(withJSONObject: record), as: UTF8.self))
            case "Instrumental":
                respond(200, #"{"trackName":"Instrumental","duration":120,"instrumental":true}"#)
            case "Busy": respond(429)
            case "Missing", "Unrelated": respond(404)
            case "Plain":
                respond(200, #"{"trackName":"Plain","duration":120,"instrumental":false,"syncedLyrics":null}"#)
            default: preconditionFailure("Unexpected lookup")
            }
            return
        }
        precondition(url.path == "/api/search")
        precondition(["Missing", "Plain", "No album", "Unrelated"].contains(title))
        precondition(query.queryItems!.count == 2)
        respond(200, """
        [
          {"trackName":"\(title)","artistName":"Other","duration":120,"instrumental":false,"syncedLyrics":"[00:00]cover"},
          {"trackName":"Live","artistName":"A+B & C","duration":120,"instrumental":false,"syncedLyrics":"[00:00]live"},
          {"trackName":"\(title)","artistName":"A+B & C","duration":130,"instrumental":false,"syncedLyrics":"[00:00]too long"},
          {"trackName":"\(title)","artistName":"A+B & C","duration":120,"instrumental":true,"syncedLyrics":"[00:00]instrumental"},
          {"trackName":"\(title)","artistName":"A+B & C","duration":120,"instrumental":false,"syncedLyrics":"untimed"},
          {"trackName":"\(title == "Unrelated" ? "Other" : title.lowercased())","artistName":"A+B & C","duration":121,"instrumental":false,"syncedLyrics":"[00:00]match"}
        ]
        """)
    }
}

@main
struct LyricsTests {
    static func main() async throws {
        let lyrics = try Lyrics.parse("""
        [ti:Song]
        [offset:250]
        [00:04.25]
        [00:01.50] [00:05.50]<00:01.50>repeat
        [00:03]second
        [00:03]
        """, fallbackTitle: "fallback")
        precondition(lyrics.title == "Song")
        precondition(lyrics.cues.map(\.time) == [1.25, 2.75, 4, 5.25])
        precondition(lyrics.cues.map(\.text) == ["repeat", "second", "", "repeat"])
        precondition(lyrics.index(at: 1) == nil && lyrics.index(at: 2.75) == 1)
        let intro = try Lyrics.parse("[offset:2000]\n[00:02]now\n[00:01]earlier", fallbackTitle: "Song")
        precondition(intro.cues.last?.text == "now" && intro.index(at: 0) == 1)
        precondition((try? Lyrics.parse("untimed", fallbackTitle: "")) == nil)
        let enhanced = try Lyrics.parse("""
        [offset:250]
        [00:02][00:07]<00:02>One <00:02.75>two<00:03>
        [00:10]Only a line
        """, fallbackTitle: "")
        precondition(enhanced.cues.map(\.text) == ["One two", "One two", "Only a line"])
        precondition(enhanced.cues.map(\.time) == [1.75, 6.75, 9.75])
        precondition(enhanced.index(at: 2.5) == 0 && enhanced.index(at: 7.5) == 1)
        precondition(enhanced.cues[1].seekPosition(adjustment: 0.25, duration: 10) == 6.5)
        precondition(enhanced.cues[0].seekPosition(adjustment: 3, duration: 10) == 0)
        precondition(enhanced.cues[2].seekPosition(adjustment: -1, duration: 10) < 10)
        precondition(enhanced.cues[0].highlight(at: 1.8)?.current == "One")
        precondition(enhanced.cues[1].highlight(at: 7.5)?.current == "two")
        precondition(enhanced.cues[1].highlight(at: 7.75)?.current == "")
        precondition(enhanced.cues[2].highlight(at: 10) == nil)
        let invalid = try Lyrics.parse("[00:00]<00:02>a <00:01>b", fallbackTitle: "")
        precondition(invalid.cues[0].text == "a b" && invalid.cues[0].words.isEmpty)
        print("Line timing, inline word timing, repeated lines and adjusted seeking passed")
        checkKaraoke()
        checkSeeking()
        checkLockScreenIDs()
        checkSpotifyRecovery()

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let catalog = LyricsCatalog(session: session)
        func lookup(_ title: String, album: String? = "Album") async throws -> String? {
            try await catalog.match(title: title, artist: "A+B & C", album: album, duration: 120)?.cues.first?.text
        }
        for title in ["Karaoke", "No legacy", "Broken"] {
            let result = try await catalog.match(title: title, artist: "A+B & C", album: "Album", duration: 120)
            precondition(result?.cues.first?.text == "First test")
            precondition(result?.cues.first?.words.count == (title == "Broken" ? 0 : 2))
        }
        let exact = try await lookup("Exact")
        precondition(exact == "original")
        for title in ["Missing", "Plain", "No album"] {
            let text = try await lookup(title, album: title == "No album" ? nil : "Album")
            precondition(text == "match")
        }
        for title in ["Instrumental", "Unrelated"] {
            let text = try await lookup(title)
            precondition(text == nil)
        }
        for title in ["Busy", "During cooldown"] {
            do {
                _ = try await lookup(title)
                preconditionFailure("Expected rate limit")
            } catch {
                precondition(error.localizedDescription.contains("busy"))
            }
        }
        print("Catalog lookups and rate limiting passed")
    }

    static func checkSpotifyRecovery() {
        var session = SpotifySession.signedOut(nil)
        session.resume(showingLyrics: false)
        precondition(session.canAuthorize && !session.hasAccount)
        precondition(!session.shouldPoll(foreground: true, showingLyrics: false))

        session = .ready
        precondition(!session.shouldPoll(foreground: false, showingLyrics: false))
        session.resume(showingLyrics: false)
        precondition(session == .checking && session.hasAccount && !session.canAuthorize)
        precondition(session.shouldPoll(foreground: true, showingLyrics: false))

        session = .interrupted("Offline")
        session.resume(showingLyrics: false)
        precondition(session.canAuthorize && session.hasAccount)
        precondition(session.shouldPoll(foreground: true, showingLyrics: false))
        session = .authorizing(reconnecting: session.hasAccount)
        session.resume(showingLyrics: false)
        precondition(!session.canAuthorize && !session.shouldPoll(foreground: true, showingLyrics: true))
        session.finishAuthorization(error: "Cancelled")
        precondition(session == .interrupted("Cancelled") && session.canAuthorize)
        session = .authorizing(reconnecting: true)
        session.finishAuthorization(error: nil)
        precondition(session == .checking)

        session = .ready
        precondition(session.shouldPoll(foreground: false, showingLyrics: true))
        session.resume(showingLyrics: true)
        precondition(session == .ready)
        session = .authorizing(reconnecting: false)
        session.finishAuthorization(error: "Cancelled")
        precondition(session == .signedOut("Cancelled") && session.canAuthorize)
        print("Spotify resume, retry, cancellation and background display checks passed")
    }

    static func checkLockScreenIDs() {
        let original = "app.lyricfloat.remote"
        let installed = original + ".TEAM123"
        let originalTask = original + ".locked-song.*"
        let signedTask = installed + ".locked-song.*"
        let extra = installed + ".other.*"
        for allowed in [[originalTask, signedTask], [extra, signedTask, originalTask], [signedTask]] {
            let first = LockedLyricsTaskID.make(bundleID: installed, permitted: allowed)!
            let second = LockedLyricsTaskID.make(bundleID: installed, permitted: allowed)!
            precondition(first.hasPrefix(installed + ".locked-song."))
            precondition(UUID(uuidString: String(first.suffix(36))) != nil && first != second)
        }
        for bundle in [original, installed] {
            let single = LockedLyricsTaskID.make(bundleID: bundle, permitted: [originalTask])
            precondition(single?.hasPrefix(original + ".locked-song.") == true)
        }
        precondition(LockedLyricsTaskID.make(bundleID: installed, permitted: [extra]) == nil)
        precondition(LockedLyricsTaskID.make(bundleID: installed, permitted: []) == nil)
        print("Original, re-signed and missing Lock Screen task ID checks passed")
    }

    static func checkSeeking() {
        // A tap and a drag ending in the same place use the same scale.
        let scale = SeekScale(duration: 180, width: 332, inset: 16)
        precondition(scale.position(at: -20) == 0)
        precondition(scale.position(at: 166) == 90)
        precondition(scale.position(at: 370) == 180)
        precondition(SeekScale(duration: 180, width: 0, inset: 16).position(at: 0) == nil)
        for time in stride(from: 180.0, through: 0, by: -0.25) {
            let target = scale.position(at: scale.center(for: time))!
            precondition(abs(target - time) < 0.00001)
        }
        precondition(PlaybackSeek(position: -10, duration: 180)?.target == 0)
        precondition(PlaybackSeek(position: 180, duration: 180)?.target == 179.999)
        precondition(PlaybackSeek(position: .nan, duration: 180) == nil)
        let request = PlaybackSeek(position: 90, duration: 180)!
        precondition(request.shouldRetry(reported: 15, playing: true, sinceConfirmation: 0.15))
        precondition(!request.shouldRetry(reported: 90.9, playing: true, sinceConfirmation: 0.9))
        precondition(!request.shouldRetry(reported: 90, playing: false, sinceConfirmation: 0.9))
        precondition(!request.shouldRetry(reported: 15, playing: true, sinceConfirmation: 1.1))
        print("Seek bar mapping, endpoint limits and stale playback handling passed")
    }

    static func checkKaraoke() {
        let lyrics = Lyricsfile.parse(timedFile, title: "Example")!
        precondition(lyrics.cues.count == 3 && lyrics.duration >= 11)
        let cue = lyrics.cues[0]
        precondition(cue.highlight(at: 1.4) == nil)
        precondition(cue.highlight(at: 1.5)?.upcoming == "First test")
        let singing = cue.highlight(at: 1.8)!
        precondition(singing.current == "First" && abs(singing.fraction - 0.5) < 0.0001)
        precondition(cue.highlight(at: 2.1)?.current.isEmpty == true)
        precondition(cue.highlight(at: 2.2)?.current == "test")
        precondition(cue.highlight(at: 2.8)?.sung == "First test")
        precondition(cue.highlight(at: 1.8) == singing)
        precondition(lyrics.cues[1].highlight(at: 4) == nil)
        let unicode = lyrics.cues[2]
        precondition(unicode.highlight(at: 5.4)?.current == "界")
        precondition(unicode.highlight(at: 5.7)?.current == "💡")
        for time in stride(from: 5.0, to: 12, by: 0.05) {
            let run = unicode.highlight(at: time)!
            precondition(String(run.sung) + run.current + run.upcoming == unicode.text)
            precondition((0...1).contains(run.fraction))
        }
        let mismatch = timedFile.replacingOccurrences(of: "text: test", with: "text: changed")
        let result = Lyricsfile.parse(mismatch, title: "")!
        precondition(result.cues[0].words.isEmpty && result.cues[2].words.count == 3)
        let invalid = timedFile.replacingOccurrences(of: "start_ms: 2200", with: "start_ms: 1400")
        precondition(Lyricsfile.parse(invalid, title: "")?.cues[0].words.isEmpty == true)
        let future = timedFile.replacingOccurrences(of: "'1.0'", with: "'2.0'")
        precondition(Lyricsfile.parse(future, title: "") == nil)
        print("Lyricsfile timing, gaps, seeks, Unicode, mixed lines and silent fallback passed")
    }
}
