// Having a saved account doesn't mean App Remote can still read playback.
enum SpotifySession: Equatable {
    case signedOut(String?)
    case authorizing(reconnecting: Bool)
    case checking
    case ready
    case interrupted(String)

    var hasAccount: Bool {
        switch self {
        case .signedOut: false
        case .authorizing(let reconnecting): reconnecting
        default: true
        }
    }

    var isAuthorizing: Bool {
        if case .authorizing = self { return true }
        return false
    }

    var canAuthorize: Bool {
        switch self {
        case .signedOut, .interrupted: true
        default: false
        }
    }

    var message: String? {
        switch self {
        case .signedOut(let error): error
        case .authorizing: "Waiting for Spotify…"
        case .checking: "Checking Spotify playback…"
        case .ready: nil
        case .interrupted(let message): message
        }
    }

    func shouldPoll(foreground: Bool, showingLyrics: Bool) -> Bool {
        hasAccount && !isAuthorizing && (foreground || showingLyrics)
    }

    mutating func resume(showingLyrics: Bool) {
        // A background display can still have a live player. Keep a retry button
        // visible after a failure while subsequent silent attempts are in flight.
        if self == .ready && !showingLyrics { self = .checking }
    }

    mutating func finishAuthorization(error: String?) {
        guard case .authorizing(let reconnecting) = self else { return }
        if let error {
            self = reconnecting ? .interrupted(error) : .signedOut(error)
        } else {
            self = .checking
        }
    }
}
