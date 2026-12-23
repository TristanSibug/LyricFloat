import ActivityKit
import Foundation

struct LyricActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let title: String
        let line: String
        let themeID: String
        let fontID: String
        let next: String?
        let artwork: Data?
        let centered: Bool?
        let fontScale: Double?
        let fraction: Double?
        let playing: Bool?
    }
}
