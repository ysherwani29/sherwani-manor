import Foundation

/// Minimal client for the Home Assistant WebSocket API
/// (https://developers.home-assistant.io/docs/api/websocket).
/// It authenticates, loads every state, then streams state changes. It can also send any other
/// command and wait for the reply (`request`), or open a subscription that keeps delivering
/// events (`subscribe`), which the logbook and the camera streams use.
/// HAKit (github.com/home-assistant/HAKit) can replace this later if you want
/// its caching and reconnection logic.
@MainActor
final class HomeAssistantClient {
    enum Status: Equatable {
        case disconnected, connecting, connected
        case failed(String)
    }

    struct RequestError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// The failure message when Home Assistant rejects the token.
    static let tokenRefused = "Home Assistant did not accept the access token"

    var onStatus: (Status) -> Void = { _ in }
    var onAllStates: ([EntityState]) -> Void = { _ in }
    var onStateChanged: (EntityState) -> Void = { _ in }

    private let baseURL: URL
    private let token: String
    private var task: URLSessionWebSocketTask?
    private var isAuthenticated = false
    private var nextId = 1
    private var getStatesId = 0
    /// Commands waiting for their result, by message id.
    private var pending: [Int: CheckedContinuation<Any, Error>] = [:]
    /// Open subscriptions, by the id of the message that started them.
    private var subscriptions: [Int: ([String: Any]) -> Void] = [:]
    /// When anything last arrived from Home Assistant. The heartbeat uses it to spot a dead connection.
    private var lastHeard = Date()
    private var heartbeat: Task<Void, Never>?

    /// How often to check the connection, and how long Home Assistant may stay silent before it counts as lost.
    private static let heartbeatInterval: Duration = .seconds(20)
    private static let silenceLimit: TimeInterval = 45

    /// True while a connection is open or being opened.
    var isActive: Bool { task != nil }

    init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    func connect() {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            onStatus(.failed("Invalid Home Assistant URL"))
            return
        }
        components.scheme = components.scheme == "https" ? "wss" : "ws"
        components.path = "/api/websocket"
        guard let url = components.url else {
            onStatus(.failed("Invalid Home Assistant URL"))
            return
        }
        onStatus(.connecting)
        let task = URLSession.shared.webSocketTask(with: url)
        // The first reply carries every entity's state, which can pass the 1 MB default limit.
        task.maximumMessageSize = 16 * 1024 * 1024
        self.task = task
        task.resume()
        Task { await receiveLoop(task) }
        // Give up on an attempt that has not signed in within 15 seconds, so the owner can try again
        // rather than wait for iOS's much longer timeout.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self, self.task === task, !self.isAuthenticated else { return }
            self.connectionLost("Could not reach Home Assistant")
        }
    }

    func disconnect() {
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        isAuthenticated = false
        failEverything(RequestError(message: "Disconnected from Home Assistant"))
        onStatus(.disconnected)
    }

    /// Call a service, e.g. callService(domain: "lock", service: "unlock", entityId: "lock.front_door").
    func callService(domain: String, service: String, entityId: String, data: [String: Any] = [:]) {
        callService(domain: domain, service: service, entityIds: [entityId], data: data)
    }

    /// Calls a service on several entities at once, such as every shade in a room.
    func callService(domain: String, service: String, entityIds: [String], data: [String: Any] = [:]) {
        guard !entityIds.isEmpty else { return }
        send([
            "type": "call_service",
            "domain": domain,
            "service": service,
            "target": ["entity_id": entityIds.count == 1 ? entityIds[0] as Any : entityIds],
            "service_data": data,
        ], withId: true)
    }

    /// Sends a command and waits for Home Assistant's result.
    func request(_ payload: [String: Any]) async throws -> Any {
        guard task != nil, isAuthenticated else { throw RequestError(message: "Not connected to Home Assistant") }
        let id = nextId
        nextId += 1
        var payload = payload
        payload["id"] = id
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            write(payload)
        }
    }

    /// Opens a subscription. Its events go to `onEvent` until `unsubscribe` is called with the returned id.
    func subscribe(_ payload: [String: Any], onEvent: @escaping ([String: Any]) -> Void) async throws -> Int {
        guard task != nil, isAuthenticated else { throw RequestError(message: "Not connected to Home Assistant") }
        let id = nextId
        nextId += 1
        var payload = payload
        payload["id"] = id
        // Registered before sending: the first events can arrive right behind the result.
        subscriptions[id] = onEvent
        do {
            _ = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any, Error>) in
                pending[id] = continuation
                write(payload)
            }
            return id
        } catch {
            subscriptions[id] = nil
            throw error
        }
    }

    func unsubscribe(_ id: Int) {
        guard subscriptions.removeValue(forKey: id) != nil else { return }
        send(["type": "unsubscribe_events", "subscription": id], withId: true)
    }

    // MARK: - Private

    private func receiveLoop(_ task: URLSessionWebSocketTask) async {
        while self.task === task {
            do {
                let message = try await task.receive()
                lastHeard = Date()
                let text: String?
                switch message {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: text = nil
                }
                if let text, let data = text.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    handle(json)
                }
            } catch {
                // A socket that was closed on purpose (disconnect, or a refused token) has already reported why.
                guard self.task === task else { return }
                connectionLost(error.localizedDescription)
                return
            }
        }
    }

    private func handle(_ json: [String: Any]) {
        switch json["type"] as? String {
        case "auth_required":
            send(["type": "auth", "access_token": token], withId: false)
        case "auth_ok":
            isAuthenticated = true
            lastHeard = Date()
            startHeartbeat()
            onStatus(.connected)
            getStatesId = nextId
            send(["type": "get_states"], withId: true)
            send(["type": "subscribe_events", "event_type": "state_changed"], withId: true)
        case "auth_invalid":
            // Close the socket without reporting "disconnected", so the reason stays on screen.
            heartbeat?.cancel()
            heartbeat = nil
            task?.cancel(with: .normalClosure, reason: nil)
            task = nil
            isAuthenticated = false
            onStatus(.failed(Self.tokenRefused))
        case "result":
            let id = json["id"] as? Int ?? -1
            if id == getStatesId, let list = json["result"] as? [[String: Any]] {
                onAllStates(list.compactMap(EntityState.init(json:)))
            } else if let continuation = pending.removeValue(forKey: id) {
                if json["success"] as? Bool == true {
                    continuation.resume(returning: json["result"] ?? NSNull())
                } else {
                    let message = (json["error"] as? [String: Any])?["message"] as? String
                    continuation.resume(throwing: RequestError(message: message ?? "Home Assistant refused the request"))
                }
            }
        case "event":
            guard let event = json["event"] as? [String: Any] else { return }
            if let id = json["id"] as? Int, let deliver = subscriptions[id] {
                deliver(event)
            } else if let data = event["data"] as? [String: Any],
                      let newState = data["new_state"] as? [String: Any],
                      let state = EntityState(json: newState) {
                onStateChanged(state)
            }
        default:
            break
        }
    }

    /// Every so often, ask Home Assistant for a "pong". If nothing at all has arrived for a while, the
    /// connection is dead even if iOS has not noticed yet (a Wi-Fi change, a sleeping router), so drop it
    /// and let the owner reconnect.
    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.heartbeatInterval)
                guard let self, !Task.isCancelled, self.task != nil else { return }
                if Date().timeIntervalSince(self.lastHeard) > Self.silenceLimit {
                    self.connectionLost("Home Assistant stopped answering")
                    return
                }
                self.send(["type": "ping"], withId: true)
            }
        }
    }

    /// Asks for a "pong" now and drops the connection if nothing at all arrives in time. For when the
    /// network has just changed, and the connection may have died with it without iOS saying so.
    func checkAlive(within limit: Duration = .seconds(3)) {
        guard let task, isAuthenticated else { return }
        let asked = Date()
        send(["type": "ping"], withId: true)
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, self.task === task, self.lastHeard < asked else { return }
            self.connectionLost("Home Assistant stopped answering")
        }
    }

    #if DEBUG
    /// Testing only: breaks the connection as if the network had dropped.
    func simulateDrop() { connectionLost("Connection dropped (simulated)") }
    #endif

    /// The connection broke without being asked to: close what is left and report why.
    private func connectionLost(_ reason: String) {
        heartbeat?.cancel()
        heartbeat = nil
        task?.cancel(with: .abnormalClosure, reason: nil)
        task = nil
        isAuthenticated = false
        failEverything(RequestError(message: reason))
        onStatus(.failed(reason))
    }

    /// Ends every waiting command and open subscription, for when the connection goes away.
    private func failEverything(_ error: Error) {
        let waiting = pending
        pending = [:]
        subscriptions = [:]
        for continuation in waiting.values { continuation.resume(throwing: error) }
    }

    private func send(_ payload: [String: Any], withId: Bool) {
        var payload = payload
        if withId {
            payload["id"] = nextId
            nextId += 1
        }
        write(payload)
    }

    private func write(_ payload: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { _ in }
    }
}
