import ActivityKit
import Foundation

struct LyricActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let title: String
        let line: String
        let themeID: String
        let fontID: String
        let next: String?
        var artwork: Data?
        let centered: Bool?
        let fontScale: Double?
        let fraction: Double?
        let playing: Bool?

        func sizedForActivity() -> Self {
            // Leave room for the activity envelope and JSON escaping under the 4 KB limit.
            guard artwork != nil else { return self }
            if let data = try? JSONEncoder().encode(self), data.count <= 3500 { return self }
            var compact = self
            compact.artwork = nil
            return compact
        }
    }
}
