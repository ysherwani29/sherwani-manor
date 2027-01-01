import Foundation

/// What the alarm is
/// doing, from its `alarm_control_panel` state.
enum AlarmStatus: Equatable {
    case disarmed
    /// The exit delay after arming: the panel counts down before it sets.
    case arming
    case armedHome, armedAway
    /// Armed for the night at the panel. The app never offers it, but shows it if the panel says so.
    case armedNight
    /// The entry delay after a door opened while armed: disarm now or the alarm sounds.
    case pending
    case triggered
    case disarming
    /// No reading: Home Assistant can't reach the panel, or the integration is not loaded.
    case unavailable

    init(_ state: String?) {
        switch state {
        case "disarmed": self = .disarmed
        case "arming": self = .arming
        case "armed_home": self = .armedHome
        case "armed_away": self = .armedAway
        case "armed_night": self = .armedNight
        case "pending": self = .pending
        case "triggered": self = .triggered
        case "disarming": self = .disarming
        default: self = .unavailable
        }
    }

    var isArmed: Bool { [.armedHome, .armedAway, .armedNight].contains(self) }

    /// The armed mode the Off / Home / Away control shows as chosen.
    var mode: AlarmMode? {
        switch self {
        case .armedHome: .home
        case .armedAway: .away
        default: nil
        }
    }

    /// Stopping it needs a disarm, which needs the code: everything from arming to an alarm going off.
    var needsDisarm: Bool { [.arming, .armedHome, .armedAway, .armedNight, .pending, .triggered].contains(self) }
}

/// The two ways the app arms the alarm. Night exists on the panel but is left out on purpose.
enum AlarmMode: String, CaseIterable, Identifiable {
    case home, away

    var id: String { rawValue }
    var title: String { self == .home ? "Home" : "Away" }
    /// The `alarm_control_panel` service.
    var service: String { self == .home ? "alarm_arm_home" : "alarm_arm_away" }
    /// What it watches, as the arm sheet explains it.
    var explanation: String {
        self == .home ? "Doors and windows. For when you're in for the night."
            : "Doors, windows and motion. For when nobody is home."
    }
    var armedTitle: String { self == .home ? "Armed Home" : "Armed Away" }
}

/// One of the panel's zones: a sensor wired or paired to the alarm.
struct AlarmZone: Identifiable, Equatable {
    enum Kind: Equatable {
        /// A door or window contact.
        case opening
        case motion, glassBreak, smoke, carbonMonoxide, heat, water, lowTemperature
    }

    let entityId: String
    /// As the panel names it, tidied: "Kitchen right window".
    let name: String
    let kind: Kind
    /// The app's room id, or nil for a place the app has no room for.
    let room: String?
    /// Where it is, for a place with no app room ("Basement"), or nil when nobody has said.
    var place: String? = nil

    var id: String { entityId }

    /// "Kitchen", "Basement", or nil when nobody has said where it is.
    var placeName: String? {
        if let room, let found = HouseLayout.room(id: room)?.0 { return found.name }
        return place
    }
}

/// Why an arm or disarm did not happen.
enum AlarmError: Error, Equatable {
    case wrongCode
    case notConnected
    case timeout
    /// Home Assistant said no, in its own words.
    case refused(String)

    /// From Home Assistant's reply to a refused service call. An alarm panel's integration says, for example,
    /// "Invalid user code." and "The alarm panel did not respond in time."
    init(message: String) {
        let lower = message.lowercased()
        if lower.contains("invalid user code") || lower.contains("invalid code") {
            self = .wrongCode
        } else if lower.contains("did not respond") || lower.contains("timed out") || lower.contains("timeout") {
            self = .timeout
        } else if lower.contains("not connected") {
            self = .notConnected
        } else {
            self = .refused(message)
        }
    }

    var message: String {
        switch self {
        case .wrongCode: "That code isn't right."
        case .notConnected: "Not connected to Home Assistant."
        case .timeout: "The alarm panel did not answer in time. Try again."
        case .refused(let message): message
        }
    }
}

/// Reading the alarm's sensors, kept free of the store so it can be tested.
enum AlarmRules {
    /// Zones whose sensor is reporting, by kind.
    static func zones(_ kind: AlarmZone.Kind) -> [AlarmZone] {
        HouseConfig.alarmZones.filter { $0.kind == kind }
    }

    /// Doors and windows that are open, from each zone's state.
    static func open(state: (String) -> String?) -> [AlarmZone] {
        zones(.opening).filter { state($0.entityId) == "on" }
    }

    /// A row of detectors (smoke, CO or heat): how many there are, how many are sounding, and how
    /// many have no reading.
    struct Detectors: Equatable {
        var total = 0
        var sounding: [AlarmZone] = []
        var silent = 0

        /// "3 clear", "1 alarm", "No reading".
        var summary: String {
            if !sounding.isEmpty { return sounding.count == 1 ? "1 alarm" : "\(sounding.count) alarms" }
            if total == 0 || total == silent { return "No reading" }
            return "\(total - silent) clear"
        }
    }

    static func detectors(_ kind: AlarmZone.Kind, state: (String) -> String?) -> Detectors {
        var result = Detectors()
        for zone in zones(kind) {
            result.total += 1
            switch state(zone.entityId) {
            case "on": result.sounding.append(zone)
            case "off": break
            default: result.silent += 1
            }
        }
        return result
    }

    /// What set the alarm off: the detector that is sounding, or the panel's own fire, CO or police
    /// alarm. Nil when the panel doesn't say.
    static func cause(state: (String) -> String?) -> String? {
        let sounding = [AlarmZone.Kind.smoke, .heat, .carbonMonoxide].flatMap { detectors($0, state: state).sounding }
        if let first = sounding.first { return "\(first.name)\(first.placeName.map { " · \($0)" } ?? "")" }
        if state(HouseConfig.alarmFire) == "on" { return "Fire alarm" }
        if state(HouseConfig.alarmCarbonMonoxide) == "on" { return "Carbon monoxide" }
        if state(HouseConfig.alarmPolice) == "on" { return "Intrusion" }
        return nil
    }

    /// "1 window is open", "2 doors are open", "1 door and 2 windows are open".
    static func openSummary(_ open: [AlarmZone]) -> String {
        let doors = open.filter { $0.name.lowercased().contains("door") || $0.name.lowercased().contains("hatch") }.count
        let windows = open.count - doors
        func count(_ n: Int, _ word: String) -> String { n == 1 ? "1 \(word)" : "\(n) \(word)s" }
        let parts = [doors > 0 ? count(doors, "door") : nil, windows > 0 ? count(windows, "window") : nil].compactMap { $0 }
        return parts.joined(separator: " and ") + (open.count == 1 ? " is open" : " are open")
    }

    /// The line under the status when disarmed: "11 doors and windows closed", or what is open.
    static func closedSummary(open: [AlarmZone]) -> String {
        if open.isEmpty { return "\(zones(.opening).count) doors and windows closed" }
        return openSummary(open).replacingOccurrences(of: " is open", with: " open")
            .replacingOccurrences(of: " are open", with: " open")
    }

    // MARK: The reminder to arm for the night

    /// When the house reminds everyone to arm, if the alarm is still off. Home Assistant sends the
    /// notification ("Alert: arm reminder" in `homeassistant/hearthside_alerts.yaml`, which names the
    /// same time: change both together); the card on Home shows from then until morning.
    static let reminderStart = (hour: 22, minute: 0)
    /// The hour in the morning from which the card on Home is no longer shown.
    static let reminderEndHour = 5
    /// `reminderStart` in words.
    static let reminderTime = "10 pm"

    /// True from 10 pm until 5 am, by the phone's clock.
    static func isReminderTime(_ now: Date, calendar: Calendar = .current) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return minutes >= reminderStart.hour * 60 + reminderStart.minute || minutes < reminderEndHour * 60
    }

    /// "Boiler room · Basement", or the name alone when it already says where: "Kitchen",
    /// "Basement smoke detector".
    static func whereabouts(_ zone: AlarmZone) -> String {
        guard let place = zone.placeName, !zone.name.localizedCaseInsensitiveContains(place) else { return zone.name }
        return "\(zone.name) · \(place)"
    }

    /// The four switches Home Assistant sends with every arm, set from the arm sheet's choices. The
    /// integration keeps their last value, so the app sets each one before each arm rather than trust
    /// what was left. Force arm matters only when the panel's own auto-bypass is off.
    static func armingSwitches(silent: Bool, noEntryDelay: Bool, bypass: Bool) -> [(entityId: String, on: Bool)] {
        [
            (HouseConfig.alarmExitSounds, !silent),
            (HouseConfig.alarmEntryDelay, !noEntryDelay),
            (HouseConfig.alarmArmStayInstant, noEntryDelay),
            (HouseConfig.alarmForceArm, bypass),
        ]
    }
}
