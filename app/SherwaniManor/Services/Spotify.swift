import CryptoKit
import Foundation
import Observation

/// Signing in to Spotify with PKCE: the app has a client ID but no secret, so it proves each sign-in
/// with a one-off code instead. Spotify is used only to search (Home Assistant cannot search
/// Spotify); what is found plays through Home Assistant like anything else.
enum SpotifyAuth {
    /// Registered as a redirect URI in the Spotify app's dashboard. `sherwanimanor` is the app's
    /// own scheme; the sign-in sheet catches this address before the app sees it.
    static let redirectURI = "sherwanimanor://spotify-callback"
    static let callbackScheme = "sherwanimanor"

    /// The Spotify app's client ID, from the build setting `SPOTIFY_CLIENT_ID` (`app/project.yml`).
    /// Nil until it is set, and search then says it is not set up.
    static var clientId: String? {
        let id = (Bundle.main.object(forInfoDictionaryKey: "SpotifyClientID") as? String)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return id.isEmpty ? nil : id
    }

    /// A new random code verifier: 64 bytes as base64url, 86 characters.
    static func makeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        for index in bytes.indices { bytes[index] = UInt8.random(in: .min ... .max) }
        return base64URL(Data(bytes))
    }

    /// The challenge sent with the sign-in: the verifier's SHA-256, as base64url.
    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Spotify's sign-in page. It asks for no scopes: search and the account's name need none.
    static func authorizeURL(clientId: String, challenge: String, state: String) -> URL? {
        var parts = URLComponents(string: "https://accounts.spotify.com/authorize")
        parts?.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
        ]
        return parts?.url
    }

    /// The code Spotify sent back, when the sign-in is the one the app started.
    static func code(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") {
            throw error == "access_denied" ? SpotifyError.cancelled : SpotifyError.failed("Spotify said: \(error)")
        }
        guard value("state") == state, let code = value("code"), !code.isEmpty else {
            throw SpotifyError.failed("The sign-in did not come back as expected. Try again.")
        }
        return code
    }

    /// A form body, as Spotify's token endpoint takes it.
    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let pairs = fields.sorted { $0.key < $1.key }.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }
        return Data(pairs.joined(separator: "&").utf8)
    }
}

/// Spotify's access token, which lasts an hour, and the refresh token that gets a new one.
struct SpotifyToken: Codable, Equatable {
    let access: String
    let refresh: String
    let expires: Date

    /// Reads the token endpoint's reply. A refresh may leave out the refresh token, which then
    /// carries on; when it gives a new one, the old one stops working.
    init?(json: [String: Any], previousRefresh: String? = nil, now: Date = Date()) {
        guard let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String ?? previousRefresh else { return nil }
        let seconds = (json["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        self.init(access: access, refresh: refresh, expires: now.addingTimeInterval(seconds))
    }

    init(access: String, refresh: String, expires: Date) {
        self.access = access
        self.refresh = refresh
        self.expires = expires
    }

    /// True while the access token has more than a minute left.
    func isFresh(at now: Date = Date()) -> Bool { expires.timeIntervalSince(now) > 60 }
}

enum SpotifyError: LocalizedError, Equatable {
    case notSetUp, signedOut, cancelled, notOnUserList, busy
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .notSetUp: "Spotify search is not set up in this build."
        case .signedOut: "Sign in to Spotify to search."
        case .cancelled: "The sign-in was cancelled."
        case .notOnUserList: "This Spotify account is not on the app's user list. Add it in the Spotify developer dashboard, under User Management."
        case .busy: "Spotify is busy. Try again in a moment."
        case .failed(let text): text
        }
    }
}

/// This phone's Spotify sign-in. The tokens live only in the Keychain.
@MainActor
@Observable
final class SpotifyAccount {
    private(set) var isSignedIn = false
    /// The account's name ("Robin Hale"), once Spotify has said it.
    private(set) var name: String?
    @ObservationIgnored private var token: SpotifyToken?
    @ObservationIgnored private var pending: (verifier: String, state: String)?
    @ObservationIgnored private let session = URLSession(configuration: .ephemeral)

    private static let tokenKey = "spotify_token"
    private static let nameKey = "spotify_name"

    init() {
        if let text = Keychain.load(Self.tokenKey), let token = try? JSONDecoder().decode(SpotifyToken.self, from: Data(text.utf8)) {
            self.token = token
            isSignedIn = true
            name = Keychain.load(Self.nameKey)
        }
    }

    var isSetUp: Bool { SpotifyAuth.clientId != nil }

    /// Spotify's sign-in page for a new sign-in, which `finishSignIn` completes.
    func signInURL() -> URL? {
        guard let clientId = SpotifyAuth.clientId else { return nil }
        let verifier = SpotifyAuth.makeVerifier()
        let state = UUID().uuidString
        pending = (verifier, state)
        return SpotifyAuth.authorizeURL(clientId: clientId, challenge: SpotifyAuth.challenge(for: verifier), state: state)
    }

    /// Swaps the code Spotify sent back for tokens, and keeps them.
    func finishSignIn(_ callback: URL) async throws {
        guard let clientId = SpotifyAuth.clientId else { throw SpotifyError.notSetUp }
        guard let pending else { throw SpotifyError.failed("Start the sign-in again.") }
        self.pending = nil
        let code = try SpotifyAuth.code(from: callback, state: pending.state)
        let json = try await tokenRequest([
            "client_id": clientId, "grant_type": "authorization_code", "code": code,
            "redirect_uri": SpotifyAuth.redirectURI, "code_verifier": pending.verifier,
        ])
        guard let token = SpotifyToken(json: json) else { throw SpotifyError.failed("Spotify did not send a sign-in.") }
        keep(token)
        isSignedIn = true
        await loadName()
    }

    func signOut() {
        token = nil
        name = nil
        isSignedIn = false
        Keychain.delete(Self.tokenKey)
        Keychain.delete(Self.nameKey)
    }

    /// Searches Spotify for songs, albums and playlists. `library` is Spotify's place in Home
    /// Assistant's media browser (see `SpotifySearch.results`).
    func search(_ query: String, library: String?) async throws -> SpotifyResults {
        guard let url = SpotifySearch.url(for: query) else { return SpotifyResults() }
        let json = try await get(url)
        return SpotifySearch.results(json: json, library: library)
    }

    /// An artist's page: songs from a search for their name, and their albums and singles.
    func artist(id: String, name: String, library: String?) async throws -> SpotifyResults {
        guard let albumsURL = SpotifySearch.artistAlbumsURL(id), let songsURL = SpotifySearch.artistSongsURL(name) else {
            return SpotifyResults()
        }
        let albums = try await get(albumsURL)
        let songs = try await get(songsURL)
        return SpotifySearch.artist(id: id, albums: albums, songs: songs, library: library)
    }

    // MARK: Requests

    private func loadName() async {
        guard let url = URL(string: "https://api.spotify.com/v1/me"), let json = try? await get(url) else { return }
        name = json["display_name"] as? String
        if let name { Keychain.save(name, for: Self.nameKey) }
    }

    /// A GET with the access token, refreshed first if it is about to run out, and once more if
    /// Spotify refuses it.
    private func get(_ url: URL, retried: Bool = false) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(try await accessToken())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await load(request)
        switch response.statusCode {
        case 200..<300:
            return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        case 401 where !retried:
            if let token { self.token = SpotifyToken(access: "", refresh: token.refresh, expires: .distantPast) }
            return try await get(url, retried: true)
        case 401: signOut(); throw SpotifyError.signedOut
        case 403: throw SpotifyError.notOnUserList
        case 429: throw SpotifyError.busy
        default: throw SpotifyError.failed("Spotify answered \(response.statusCode).")
        }
    }

    private func accessToken() async throws -> String {
        guard let token else { throw SpotifyError.signedOut }
        if token.isFresh() { return token.access }
        guard let clientId = SpotifyAuth.clientId else { throw SpotifyError.notSetUp }
        let json: [String: Any]
        do {
            json = try await tokenRequest(["client_id": clientId, "grant_type": "refresh_token", "refresh_token": token.refresh])
        } catch SpotifyError.failed {
            // The refresh token was refused (revoked, or past its 180 days): sign in again.
            signOut()
            throw SpotifyError.signedOut
        }
        guard let fresh = SpotifyToken(json: json, previousRefresh: token.refresh) else { throw SpotifyError.signedOut }
        keep(fresh)
        return fresh.access
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> [String: Any] {
        guard let url = URL(string: "https://accounts.spotify.com/api/token") else { throw SpotifyError.notSetUp }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = SpotifyAuth.form(fields)
        let (data, response) = try await load(request)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 403 { throw SpotifyError.notOnUserList }
            throw SpotifyError.failed(json["error_description"] as? String ?? "Spotify refused the sign-in.")
        }
        return json
    }

    private func load(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SpotifyError.failed("Could not reach Spotify. Check the connection.")
        }
        guard let http = response as? HTTPURLResponse else { throw SpotifyError.failed("Spotify did not answer.") }
        return (data, http)
    }

    private func keep(_ token: SpotifyToken) {
        self.token = token
        if let data = try? JSONEncoder().encode(token), let text = String(data: data, encoding: .utf8) {
            Keychain.save(text, for: Self.tokenKey)
        }
    }
}
