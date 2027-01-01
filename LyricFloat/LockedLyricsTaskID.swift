import Foundation

enum LockedLyricsTaskID {
    private static let suffix = ".locked-song.*"

    static func make(bundleID: String?, permitted: [String]) -> String? {
        // BariStore keeps the original wildcard first and appends the signed one.
        // Prefer the installed bundle ID, but preserve single-pattern installs.
        let signed = bundleID.map { $0 + suffix }
        let pattern = permitted.first { $0 == signed } ?? permitted.first { $0.hasSuffix(suffix) }
        guard let pattern else { return nil }
        return String(pattern.dropLast()) + UUID().uuidString
    }
}
