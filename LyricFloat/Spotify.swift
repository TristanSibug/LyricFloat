import Foundation
import Security
import SpotifyiOS
import UIKit

struct SpotifyTrack: Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let duration: TimeInterval
}

enum PlaybackCommand {
    case previous, next, pause, resume, seek(TimeInterval)
}

struct PlaybackPermissions: Equatable, Sendable {
    var previous = false
    var next = false
    var seek = false
}

struct SpotifyPlayback: Sendable {
    let permissions: PlaybackPermissions
    let track: SpotifyTrack
    let position: TimeInterval
    let isPlaying: Bool
}

@MainActor
final class Spotify: NSObject, @preconcurrency SPTAppRemoteDelegate {
    static let callbackScheme = "app.lyricfloat.remote.oauth"
    static let redirectURL = URL(string: "\(callbackScheme)://callback")!

    enum Failure: LocalizedError {
        case notConfigured
        case openSpotify
        case authorizationRejected(String?)
        case authorizationTimedOut
        case connectionFailed
        case keychain
        case playbackUnavailable
        case playbackTimedOut

        var errorDescription: String? {
            switch self {
            case .notConfigured: "App Remote is unavailable in this build."
            case .openSpotify: "Install Spotify and start a song, then try again."
            case .authorizationRejected(let code):
                code.map { "Spotify rejected access (\($0))." } ?? "Spotify rejected access."
            case .authorizationTimedOut: "Spotify didn’t finish connecting. Check that a song is playing and try again."
            case .connectionFailed:
                "Couldn’t reach Spotify. Make sure a song is playing and try again."
            case .keychain: "Lyric Float couldn’t remove the saved Spotify connection."
            case .playbackUnavailable: "Couldn’t read Spotify playback."
            case .playbackTimedOut: "Spotify stopped responding."
            }
        }
    }

    private var remote: SPTAppRemote?
    private let clientID: String?
    private var savedToken: String?
    var isConfigured: Bool { clientID != nil }
    var hasSavedConnection: Bool { savedToken != nil }

    private var foreground = false
    private var connection: (continuation: CheckedContinuation<Void, Error>, restoring: Bool, started: Bool)?
    private var connectionTimeout: Task<Void, Never>?
    private var playbackRequest: (id: UUID, continuation: CheckedContinuation<SpotifyPlayback?, Error>)?
    private var playbackTimeout: Task<Void, Never>?
    private var artworkTrack: SPTAppRemoteTrack?

    override init() {
        let value = Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String
        let id = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if id.isEmpty || id.hasPrefix("$(") {
            clientID = nil
        } else {
            clientID = id
            savedToken = RemoteAuthorizationStore.read(clientID: id)
        }
        super.init()
    }

    func authorize() async throws {
        try await connect(restoring: false)
    }

    private func connect(restoring: Bool) async throws {
        guard let clientID else { throw Failure.notConfigured }
        guard connection == nil, !restoring || savedToken != nil else { throw Failure.connectionFailed }

        // Give each attempt its own delegate source. A delayed disconnect from
        // the old Spotify process must never tear down the new connection.
        discardRemote()
        let configuration = SPTConfiguration(clientID: clientID, redirectURL: Self.redirectURL)
        let remote = SPTAppRemote(configuration: configuration, logLevel: .none)
        self.remote = remote
        remote.delegate = self
        remote.connectionParameters.accessToken = restoring ? savedToken : nil

        try await withCheckedThrowingContinuation { continuation in
            connection = (continuation, restoring, false)
            if restoring {
                requestConnection()
            } else {
                // Only a button tap may open Spotify or request new permission.
                startTimeout(seconds: 60, failure: .authorizationTimedOut)
                remote.authorizeAndPlayURI("") { [weak self, weak remote] opened in
                    guard let self, let remote, remote === self.remote else { return }
                    if !opened { self.completeConnection(.failure(Failure.openSpotify)) }
                }
            }
        }
    }

    func handleCallback(_ url: URL) {
        guard connection?.restoring == false, let remote,
              url.scheme?.lowercased() == Self.callbackScheme,
              url.host?.lowercased() == "callback",
              url.path.isEmpty || url.path == "/",
              url.user == nil, url.password == nil, url.port == nil,
              remote.connectionParameters.accessToken == nil else { return }

        let parameters = remote.authorizationParameters(from: url)
        guard let token = parameters?[SPTAppRemoteAccessTokenKey], !token.isEmpty else {
            let rawCode = parameters?[SPTAppRemoteErrorKey]
            let code = rawCode?.range(of: #"^[a-zA-Z0-9_]{1,48}$"#, options: .regularExpression) == nil
                ? nil : rawCode
            completeConnection(.failure(Failure.authorizationRejected(code)))
            return
        }
        remote.connectionParameters.accessToken = token
        if foreground { requestConnection() }
    }

    func setActivity(foreground: Bool, showingLyrics: Bool) {
        let returning = foreground && !self.foreground
        self.foreground = foreground
        if foreground {
            if returning, connection?.restoring == false, remote?.connectionParameters.accessToken == nil {
                // Allow for the URL callback arriving just after the scene becomes active.
                startTimeout(seconds: 8, failure: .authorizationTimedOut)
            }
            requestConnection()
        } else if !showingLyrics {
            if connection?.restoring == false { return } // Spotify is handling authorization.
            cancelPlaybackRead()
            discardRemote()
        }
    }

    func disconnect() throws {
        if let clientID, !RemoteAuthorizationStore.remove(clientID: clientID) { throw Failure.keychain }
        savedToken = nil
        cancelPlaybackRead()
        discardRemote()
    }

    func fetchArtwork(for id: String, completion: @escaping (UIImage?) -> Void) {
        guard let track = artworkTrack, track.uri == id, let api = remote?.imageAPI else { return }
        api.fetchImage(forItem: track, with: CGSize(width: 240, height: 240)) { image, _ in
            completion(image as? UIImage)
        }
    }

    func send(_ command: PlaybackCommand, completion: @escaping (Bool) -> Void) {
        guard let remote, remote.isConnected, let player = remote.playerAPI else {
            completion(false)
            return
        }
        let result: SPTAppRemoteCallback = { _, error in completion(error == nil) }
        switch command {
        case .pause: player.pause(result)
        case .resume: player.resume(result)
        case .previous: player.skip(toPrevious: result)
        case .next: player.skip(toNext: result)
        case .seek(let time): player.seek(toPosition: Int((time * 1000).rounded()), callback: result)
        }
    }

    func cancelPlaybackRead() {
        if connection?.restoring == true {
            completeConnection(.failure(CancellationError()))
        }
        if let id = playbackRequest?.id {
            completePlayback(id: id, result: .failure(CancellationError()))
        }
    }

    func playback() async throws -> SpotifyPlayback? {
        if remote?.isConnected != true || remote?.playerAPI == nil {
            try await connect(restoring: true)
            try Task.checkCancellation()
        }
        guard let remote, remote.isConnected, let player = remote.playerAPI else {
            throw Failure.connectionFailed
        }
        guard playbackRequest == nil else { throw Failure.playbackUnavailable }

        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            playbackRequest = (id, continuation)
            playbackTimeout = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                self?.completePlayback(id: id, result: .failure(Failure.playbackTimedOut))
            }
            player.getPlayerState { [weak self] value, error in
                guard let self, self.playbackRequest?.id == id else { return }
                guard error == nil, let state = value as? SPTAppRemotePlayerState else {
                    self.completePlayback(id: id, result: .failure(Failure.playbackUnavailable))
                    return
                }

                let track = state.track
                guard !track.isEpisode, !track.isAdvertisement, track.duration > 0, !track.uri.isEmpty else {
                    self.artworkTrack = nil
                    self.completePlayback(id: id, result: .success(nil))
                    return
                }
                let song = SpotifyTrack(id: track.uri, title: track.name, artist: track.artist.name,
                                        album: track.album.name, duration: Double(track.duration) / 1_000)
                self.artworkTrack = track
                let rules = state.playbackRestrictions
                let permissions = PlaybackPermissions(previous: rules.canSkipPrevious,
                                                      next: rules.canSkipNext, seek: rules.canSeek)
                let playback = SpotifyPlayback(permissions: permissions, track: song,
                                               position: Double(state.playbackPosition) / 1_000,
                                               isPlaying: !state.isPaused)
                self.completePlayback(id: id, result: .success(playback))
            }
        }
    }

    private func requestConnection() {
        guard let remote, connection?.started == false,
              remote.connectionParameters.accessToken != nil else { return }
        connection?.started = true
        startTimeout(seconds: 8, failure: .connectionFailed)
        remote.connect()
    }

    private func startTimeout(seconds: Int, failure: Failure) {
        connectionTimeout?.cancel()
        connectionTimeout = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled else { return }
            self?.completeConnection(.failure(failure))
        }
    }

    private func discardRemote() {
        let previous = remote
        remote = nil
        previous?.disconnect()
        artworkTrack = nil
    }

    private func completeConnection(_ result: Result<Void, Error>) {
        guard let pending = connection else { return }
        connection = nil
        connectionTimeout?.cancel()
        connectionTimeout = nil
        if case .failure = result {
            discardRemote()
        } else if !pending.restoring, let clientID, let token = remote?.connectionParameters.accessToken {
            savedToken = token
            _ = RemoteAuthorizationStore.save(token, clientID: clientID)
        }
        pending.continuation.resume(with: result)
    }

    private func completePlayback(id: UUID, result: Result<SpotifyPlayback?, Error>) {
        guard let request = playbackRequest, request.id == id else { return }
        playbackRequest = nil
        playbackTimeout?.cancel()
        playbackTimeout = nil
        // A timed-out SDK can still claim to be connected. The next read must
        // open a fresh transport, except when we only cancelled an obsolete poll.
        if case .failure(let error) = result, !(error is CancellationError) {
            discardRemote()
        }
        request.continuation.resume(with: result)
    }

    func appRemoteDidEstablishConnection(_ appRemote: SPTAppRemote) {
        guard appRemote === remote else { return }
        completeConnection(.success(()))
    }

    func appRemote(_ appRemote: SPTAppRemote, didFailConnectionAttemptWithError error: Error?) {
        guard appRemote === remote else { return }
        completeConnection(.failure(Failure.connectionFailed))
    }

    func appRemote(_ appRemote: SPTAppRemote, didDisconnectWithError error: Error?) {
        guard appRemote === remote else { return }
        if connection != nil {
            completeConnection(.failure(Failure.connectionFailed))
        } else if let id = playbackRequest?.id {
            completePlayback(id: id, result: .failure(Failure.connectionFailed))
        } else {
            discardRemote()
        }
    }
}

private enum RemoteAuthorizationStore {
    private static func query(clientID: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.lyricfloat.spotify.app-remote",
            kSecAttrAccount as String: clientID
        ]
    }

    static func read(clientID: String) -> String? {
        var attributes = query(clientID: clientID)
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else { return nil }
        return token
    }

    static func save(_ token: String, clientID: String) -> Bool {
        let query = query(clientID: clientID)
        let data = Data(token.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    static func remove(clientID: String) -> Bool {
        let status = SecItemDelete(query(clientID: clientID) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
