import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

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
        precondition(enhanced.cues[0].words.map(\.text) == ["One ", "two"])
        precondition(enhanced.cues[0].words.map(\.time) == [1.75, 2.5])
        precondition(enhanced.cues[1].words.map(\.time) == [6.75, 7.5])
        precondition(enhanced.cues[2].words.isEmpty)
        precondition(enhanced.cues[1].seekPosition(adjustment: 0.25, duration: 10) == 6.5)
        precondition(enhanced.cues[0].seekPosition(adjustment: 3, duration: 10) == 0)
        precondition(enhanced.cues[2].seekPosition(adjustment: -1, duration: 10) < 10)
        print("Timed lyrics, repeated words and adjusted seeking passed")

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CatalogStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let catalog = LyricsCatalog(session: session)
        func lookup(_ title: String, album: String? = "Album") async throws -> String? {
            try await catalog.match(title: title, artist: "A+B & C", album: album, duration: 120)?.cues.first?.text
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
}
