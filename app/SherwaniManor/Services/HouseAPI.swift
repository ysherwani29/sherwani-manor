import Foundation

/// Home Assistant's REST API (https://developers.home-assistant.io/docs/api/rest), which the widgets
/// use. iOS gives a widget a few seconds now and then, too short a visit for the WebSocket connection
/// the app keeps open, so a widget asks for every state in one request instead.
struct HouseAPI {
    /// The address on the home network, tried first.
    let home: URL
    /// The remote address (Nabu Casa), used when the home address does not answer. Optional.
    var remote: URL?
    let token: String

    /// How long the home address is given before the remote one is tried as well.
    static let headStart: Duration = .milliseconds(1500)
    static let homeTimeout: TimeInterval = 5
    static let remoteTimeout: TimeInterval = 10

    /// The connection the app saved in the Keychain, if there is one.
    static func saved() -> HouseAPI? {
        guard let home = Keychain.load("ha_url").flatMap(URL.init(string:)), let token = Keychain.load("ha_token") else {
            return nil
        }
        return HouseAPI(home: home, remote: Keychain.load("ha_remote_url").flatMap(URL.init(string:)), token: token)
    }

    /// A request for `path` ("/api/states") at an address, signed with the token. With `json` it is a POST.
    static func request(base: URL, path: String, token: String, json: [String: Any]? = nil,
                        timeout: TimeInterval) -> URLRequest? {
        guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false), parts.host != nil else { return nil }
        // Whatever path was saved with the address is dropped, as the WebSocket client does.
        parts.path = path
        parts.query = nil
        parts.fragment = nil
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    /// Every entity's state, by entity id. Nil when neither address answers.
    func states() async -> [String: EntityState]? {
        await read("/api/states").flatMap(HouseSnapshot.states(fromJSON:))
    }

    /// One entity's state.
    func state(of entityId: String) async -> EntityState? {
        guard let data = await read("/api/states/\(entityId)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return EntityState(json: json)
    }

    /// Calls a service on one entity. Returns whether Home Assistant took the call.
    func call(domain: String, service: String, entityId: String) async -> Bool {
        await call(domain: domain, service: service, data: ["entity_id": entityId])
    }

    /// Calls a service with whatever it takes. Returns whether Home Assistant took the call.
    func call(domain: String, service: String, data: [String: Any]) async -> Bool {
        // One address after the other, so the call is not sent twice.
        for (base, timeout) in [(home, Self.homeTimeout)] + (remote.map { [($0, Self.remoteTimeout)] } ?? []) {
            let request = Self.request(base: base, path: "/api/services/\(domain)/\(service)", token: token,
                                       json: data, timeout: timeout)
            if await Self.send(request) != nil { return true }
        }
        return false
    }

    /// Asks Home Assistant's Assist, as typing in its own app does: Siri's "Ask Sherwani Manor". The
    /// reply is Assist's, in the shape `VoiceReply(intentOutput:)` reads. Nil when neither address
    /// answers; sent to one address after the other, so it is not acted on twice.
    ///
    /// Without `agent` it goes to Home Assistant's default agent, the house's own sentences. With
    /// one ("conversation.claude"), to that agent alone: REST has no pipelines, so nothing tries the
    /// house's sentences first, which is why Siri asks the house before the model.
    func converse(_ text: String, agent: String? = nil) async -> [String: Any]? {
        var json: [String: Any] = ["text": text, "language": "en"]
        if let agent { json["agent_id"] = agent }
        // A language model takes longer than the house's sentences.
        let extra: TimeInterval = agent == nil ? 10 : 25
        for (base, timeout) in [(home, Self.homeTimeout + extra)] + (remote.map { [($0, Self.remoteTimeout + extra)] } ?? []) {
            let request = Self.request(base: base, path: "/api/conversation/process", token: token,
                                       json: json, timeout: timeout)
            if let data = await Self.send(request) {
                return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            }
        }
        return nil
    }

    /// `text` spoken in one of Home Assistant's text-to-speech voices, as audio (MP3 from Home Assistant
    /// Cloud): `POST /api/tts_get_url` makes it, and the path it gives is then read from the same
    /// address. Nil when neither address can.
    func speech(_ text: String, voice: AssistVoice) async -> Data? {
        // Making the audio takes a second or two the first time a sentence is said.
        let extra: TimeInterval = 5
        for (base, timeout) in [(home, Self.homeTimeout + extra)] + (remote.map { [($0, Self.remoteTimeout + extra)] } ?? []) {
            let made = Self.request(base: base, path: "/api/tts_get_url", token: token, json: voice.request(text),
                                    timeout: timeout)
            guard let data = await Self.send(made),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = json["path"] as? String, path.hasPrefix("/api/tts_proxy/") else { continue }
            if let audio = await Self.send(Self.request(base: base, path: path, token: token, timeout: timeout)),
               !audio.isEmpty {
                return audio
            }
        }
        return nil
    }

    /// Reads `path` from the home address, and from the remote one as well once home has had its
    /// head start. The first good answer wins.
    private func read(_ path: String) async -> Data? {
        await withTaskGroup(of: Data?.self) { group in
            group.addTask {
                await Self.send(Self.request(base: home, path: path, token: token, timeout: Self.homeTimeout))
            }
            if let remote {
                group.addTask {
                    try? await Task.sleep(for: Self.headStart)
                    guard !Task.isCancelled else { return nil }
                    return await Self.send(Self.request(base: remote, path: path, token: token, timeout: Self.remoteTimeout))
                }
            }
            for await data in group {
                if let data {
                    group.cancelAll()
                    return data
                }
            }
            return nil
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// The reply's body when Home Assistant answers with success; nil for anything else.
    private static func send(_ request: URLRequest?) async -> Data? {
        guard let request, let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return data
    }
}
