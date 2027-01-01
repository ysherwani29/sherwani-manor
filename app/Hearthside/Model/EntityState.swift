import Foundation

/// One Home Assistant entity state.
struct EntityState {
    let entityId: String
    let state: String
    let attributes: [String: Any]
    let lastChanged: Date?

    var friendlyName: String { attributes["friendly_name"] as? String ?? entityId }

    init(entityId: String, state: String, attributes: [String: Any] = [:], lastChanged: Date? = nil) {
        self.entityId = entityId
        self.state = state
        self.attributes = attributes
        self.lastChanged = lastChanged
    }

    init?(json: [String: Any]) {
        guard let id = json["entity_id"] as? String, let state = json["state"] as? String else { return nil }
        self.entityId = id
        self.state = state
        self.attributes = json["attributes"] as? [String: Any] ?? [:]
        if let changed = json["last_changed"] as? String {
            self.lastChanged = ISO8601DateFormatter.ha.date(from: changed)
        } else {
            self.lastChanged = nil
        }
    }
}

extension ISO8601DateFormatter {
    static let ha: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let wholeSeconds: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// Reads a time from Home Assistant, which writes some with fractions of a second and some
    /// (timestamp sensors such as the feeder's next feeding) without.
    static func haDate(_ text: String) -> Date? {
        ha.date(from: text) ?? wholeSeconds.date(from: text)
    }
}
