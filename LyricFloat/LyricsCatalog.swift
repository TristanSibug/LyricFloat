import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

actor LyricsCatalog {
    private struct Record: Decodable {
        let trackName: String
        let artistName: String?
        let duration: TimeInterval
        let instrumental: Bool
        let syncedLyrics: String?
        let hasWordSync: Bool?
        let lyricsfile: String?
    }

    private let session: URLSession
    private var retryAfter = Date.distantPast

    init(session: URLSession = .shared) {
        self.session = session
    }

    func match(title: String, artist: String, album: String?, duration: TimeInterval) async throws -> Lyrics? {
        guard (1...3600).contains(duration), !title.isEmpty, !artist.isEmpty else { return nil }
        let song = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist)
        ]
        let decoder = JSONDecoder()
        if let album, !album.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let parameters = song + [
                URLQueryItem(name: "duration", value: String(duration)),
                URLQueryItem(name: "album_name", value: album)
            ]
            if let data = try await requestLyrics(path: "/api/get", parameters: parameters) {
                let record = try decoder.decode(Record.self, from: data)
                if abs(record.duration - duration) <= 2 {
                    if record.instrumental { return nil }
                    if let lyrics = Self.parse(record) { return lyrics }
                }
            }
        }

        // A single and an album can have different metadata for the same recording.
        // Search once, but never accept a fuzzy title, cover or different-length edit.
        guard let data = try await requestLyrics(path: "/api/search", parameters: song) else { return nil }
        let candidates = try decoder.decode([Record].self, from: data)
            .filter {
                !$0.instrumental && abs($0.duration - duration) <= 2 &&
                $0.trackName.caseInsensitiveCompare(title) == .orderedSame &&
                $0.artistName?.caseInsensitiveCompare(artist) == .orderedSame
            }
            .sorted { abs($0.duration - duration) < abs($1.duration - duration) }
        for candidate in candidates {
            try Task.checkCancellation()
            if let lyrics = Self.parse(candidate) { return lyrics }
        }
        return nil
    }

    private static func parse(_ record: Record) -> Lyrics? {
        if let yaml = record.lyricsfile,
           record.hasWordSync == true || record.syncedLyrics == nil || yaml.contains("words:"),
           let lyrics = Lyricsfile.parse(yaml, title: record.trackName),
           record.syncedLyrics == nil || lyrics.cues.contains(where: { !$0.words.isEmpty }) {
            return lyrics
        }
        guard let lrc = record.syncedLyrics, lrc.utf8.count <= 1_000_000 else { return nil }
        return try? Lyrics.parse(lrc, fallbackTitle: record.trackName)
    }

    private func requestLyrics(path: String, parameters: [URLQueryItem]) async throws -> Data? {
        try Task.checkCancellation()
        guard retryAfter <= Date() else { throw Failure.rateLimited }
        var url = URLComponents(string: "https://lrclib.net")!
        url.path = path
        url.queryItems = parameters
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")

        var request = URLRequest(url: url.url!, timeoutInterval: 10)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3"
        request.setValue("LyricFloat/\(version) (https://github.com/TristanSibug/LyricFloat)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw Failure.unavailable }

        if response.statusCode == 429 || response.statusCode == 503 {
            let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
            let delay = seconds.flatMap { $0.isFinite ? max(1, $0) : nil } ?? 30
            retryAfter = max(retryAfter, Date().addingTimeInterval(delay))
            throw Failure.rateLimited
        }
        try Task.checkCancellation()
        if response.statusCode == 404 { return nil }
        guard response.statusCode == 200 else { throw Failure.unavailable }
        return data
    }

    private enum Failure: LocalizedError {
        case rateLimited
        case unavailable

        var errorDescription: String? {
            switch self {
            case .rateLimited: "The lyrics service is busy. Try again in a moment."
            case .unavailable: "The lyrics service couldn’t look up this song."
            }
        }
    }
}
