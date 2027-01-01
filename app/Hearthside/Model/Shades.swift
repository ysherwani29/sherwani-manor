import Foundation

/// A motorized shade on one window, and the Home Assistant entities that report on it.
/// The shades are SmartWings roller shades, paired with Home Assistant through Matter over Thread.
struct Shade: Identifiable, Hashable {
    /// The cover.* entity that moves the shade.
    let id: String
    /// The room it is in, by room id.
    let room: String
    /// Which window, as the app says it: "Left", "Middle", "Right".
    let name: String
    /// The battery level, in percent.
    let battery: String
    /// On when the shade itself says its battery is low.
    let batteryLow: String
    /// Whether the battery is charging: "charging", "full_charge" or "not_charging".
    let chargeState: String

    /// A Matter shade's entities all start with the same name, the one Home Assistant gave the
    /// device when it was paired: cover.<name>, sensor.<name>_battery and so on.
    static func matter(_ device: String, room: String, name: String) -> Shade {
        Shade(id: "cover.\(device)", room: room, name: name,
              battery: "sensor.\(device)_battery",
              batteryLow: "binary_sensor.\(device)_battery",
              chargeState: "sensor.\(device)_battery_charge_state")
    }

    /// "Left Window", the shade's title on its own screen.
    var title: String { "\(name) Window" }

    var roomName: String { HouseLayout.room(id: room)?.0.name ?? room }

    var floor: Floor? { HouseLayout.room(id: room)?.1 }

    /// "Primary Bedroom Middle shade", for the Activity page and alerts.
    var fullName: String { "\(roomName) \(name) shade" }

    /// "Primary Bedroom · Middle".
    var place: String { "\(roomName) · \(name)" }
}

/// Where a shade is and whether it is moving, from its cover entity.
struct ShadeReading: Equatable {
    enum Motion: Equatable { case still, opening, closing }

    /// How far open, from 0 (closed) to 100 (open). Nil when Home Assistant has no reading.
    let position: Int?
    let motion: Motion
    /// False when Home Assistant cannot reach the shade, or has no such entity.
    let isAvailable: Bool

    init(position: Int?, motion: Motion = .still, isAvailable: Bool = true) {
        self.position = position
        self.motion = motion
        self.isAvailable = isAvailable
    }

    init(_ state: EntityState?) {
        guard let state, !["unavailable", "unknown"].contains(state.state) else {
            // "unknown" is a shade Home Assistant can reach that has not said where it is yet.
            self.init(position: nil, isAvailable: state?.state == "unknown")
            return
        }
        let reported = (state.attributes["current_position"] as? NSNumber)?.intValue
        let position: Int? = switch state.state {
        // A shade that reports no position is all the way open or closed.
        case "open": reported ?? 100
        case "closed": reported ?? 0
        default: reported
        }
        let motion: Motion = switch state.state {
        case "opening": .opening
        case "closing": .closing
        default: .still
        }
        self.init(position: position.map { min(max($0, 0), 100) }, motion: motion)
    }

    var isMoving: Bool { motion != .still }

    /// Open at all. Home Assistant counts a shade as closed only at 0.
    var isOpen: Bool { (position ?? 0) > 0 }

    /// "Open", "Closed", "65% open", or "Not responding".
    var text: String {
        guard isAvailable else { return "Not responding" }
        guard let position else { return "No reading" }
        switch position {
        case 0: return "Closed"
        case 100: return "Open"
        default: return "\(position)% open"
        }
    }

    /// The text with what it is doing: "Closing · 62% open".
    var detail: String {
        switch motion {
        case .still: text
        case .opening: position.map { "Opening · \($0)% open" } ?? "Opening"
        case .closing: position.map { "Closing · \($0)% open" } ?? "Closing"
        }
    }

    /// A word or two for a summary: "65%", "open", "closed", "closing", "offline".
    var short: String {
        guard isAvailable else { return "offline" }
        switch motion {
        case .opening: return "opening"
        case .closing: return "closing"
        case .still: break
        }
        switch position {
        case nil: return "no reading"
        case 0?: return "closed"
        case 100?: return "open"
        case let p?: return "\(p)%"
        }
    }
}

/// The battery of one shade.
struct ShadeBattery: Equatable {
    /// Percent, or nil with no reading.
    let level: Double?
    /// The shade's own low-battery flag.
    let saysLow: Bool
    let isCharging: Bool

    /// Low below 20%, the same as the lock, or when the shade itself says so first.
    var isLow: Bool { !isCharging && (saysLow || (level ?? 100) < ShadeRules.lowBattery) }

    /// "71%", or "No reading".
    var text: String { level.map { "\(Int($0.rounded()))%" } ?? "No reading" }

    /// The SF Symbol for the level: a battery filled about as far as the shade's is.
    var systemImage: String {
        if isCharging { return "battery.100percent.bolt" }
        guard let level else { return "battery.0percent" }
        switch level {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    /// "Charging", "Low" or "Good".
    var status: String { isCharging ? "Charging" : isLow ? "Low" : level == nil ? "No reading" : "Good" }
}

/// The rules the shade screens use, apart from Home Assistant so they can be tested.
enum ShadeRules {
    /// Below this, in percent, a shade's battery counts as low.
    static let lowBattery = 20.0

    /// The heights the shade screens offer, open first.
    static let presets = [100, 75, 50, 25, 0]

    /// "Open", "75%", "Closed": a preset's name.
    static func presetTitle(_ position: Int) -> String {
        switch position {
        case 100: "Open"
        case 0: "Closed"
        default: "\(position)%"
        }
    }

    /// The shades a command should go to: those Home Assistant can reach. A shade that is not
    /// responding is left out, so it does not hold up the others.
    static func targets(_ shades: [(shade: Shade, reading: ShadeReading)]) -> [String] {
        shades.filter(\.reading.isAvailable).map(\.shade.id)
    }

    /// One room's shades in a few words: "Open", "Both closed", "All 50%", "Left 65% · Right closing".
    static func roomSummary(_ shades: [(shade: Shade, reading: ShadeReading)]) -> String {
        guard !shades.isEmpty else { return "No shades" }
        if shades.count == 1 { return shades[0].reading.isAvailable ? shades[0].reading.detail : "Not responding" }
        let words = Set(shades.map(\.reading.short))
        if words.count == 1, let word = words.first {
            let all = shades.count == 2 ? "Both" : "All"
            return word == "offline" ? "\(all) not responding" : "\(all) \(word)"
        }
        return shades.map { "\($0.shade.name) \($0.reading.short)" }.joined(separator: " · ")
    }

    /// Several shades in counts: "All open", "All closed · 1 opening", "2 open · 1 closed · 1 not responding".
    static func countSummary(_ readings: [ShadeReading]) -> String {
        guard !readings.isEmpty else { return "No shades" }
        let available = readings.filter(\.isAvailable)
        let still = available.filter { !$0.isMoving }
        let open = still.filter(\.isOpen).count, closed = still.count - open
        var parts: [String] = []
        if still.count == readings.count {
            if open == readings.count { parts.append("All open") }
            else if closed == readings.count { parts.append("All closed") }
            else { parts += ["\(open) open", "\(closed) closed"] }
        } else {
            if open > 0 { parts.append("\(open) open") }
            if closed > 0 { parts.append("\(closed) closed") }
        }
        let opening = available.filter { $0.motion == .opening }.count
        let closing = available.filter { $0.motion == .closing }.count
        if opening > 0 { parts.append("\(opening) opening") }
        if closing > 0 { parts.append("\(closing) closing") }
        let offline = readings.count - available.count
        if offline > 0 { parts.append("\(offline) not responding") }
        return parts.joined(separator: " · ")
    }

    /// When a shade's battery was last charging or full, from its charge-state entries in Home
    /// Assistant's logbook. Nil when the logbook has none.
    static func lastCharged(fromLogbook events: [[String: Any]], chargeState: String) -> Date? {
        events
            .filter { $0["entity_id"] as? String == chargeState
                && ["charging", "full_charge"].contains($0["state"] as? String ?? "") }
            .compactMap { ($0["when"] as? Double).map(Date.init(timeIntervalSince1970:)) }
            .max()
    }

    /// The position for a finger at `y` on the large window picture, whose glass runs from `top` to
    /// `bottom`. The shade's bottom edge follows the finger: at the top of the glass the shade is
    /// open (100), at the bottom closed (0).
    static func position(atY y: Double, top: Double, bottom: Double) -> Int {
        guard bottom > top else { return 0 }
        let fraction = min(max((y - top) / (bottom - top), 0), 1)
        return Int((100 * (1 - fraction)).rounded())
    }
}
