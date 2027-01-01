import Foundation

/// One indoor heating and cooling unit, and the rooms it serves. A Wi-Fi controller fitted in a unit
/// makes it a `climate` entity in Home Assistant.
struct ClimateUnit: Identifiable, Hashable {
    /// The app's own name for the unit, which never changes: "office".
    let id: String
    /// "Dining & Living Room".
    let name: String
    /// The rooms it heats and cools, by room id. The first is the one its thermostat stands for.
    let rooms: [String]
    /// The climate.* entity of the controller fitted in it. Nil until one is fitted.
    let entityId: String?
    /// The outdoor unit it runs on also serves other units, which can keep it waiting.
    var sharesOutdoorUnit = false

    /// The entity it has in demo mode, where every unit has a controller.
    var demoEntityId: String { entityId ?? "climate.demo_\(id)" }

    var floor: Floor? { rooms.first.flatMap { HouseLayout.room(id: $0)?.1 } }
}

/// What a unit is set to do. The house as a whole is off, heating or cooling; a unit can also be put
/// in another mode on its wall thermostat, which the app shows but never chooses.
enum ClimateMode: Equatable, Hashable {
    case off, heat, cool
    /// "Auto", "Dry" or "Fan only", set on the wall.
    case other(String)

    init(_ state: String) {
        switch state {
        case "off": self = .off
        case "heat": self = .heat
        case "cool": self = .cool
        default: self = .other(state == "fan_only" ? "Fan only" : state.prefix(1).uppercased() + state.dropFirst())
        }
    }

    /// The modes the app offers, for the whole house.
    static let house: [ClimateMode] = [.off, .heat, .cool]

    var title: String {
        switch self {
        case .off: "Off"
        case .heat: "Heat"
        case .cool: "Cool"
        case .other(let name): name
        }
    }

    /// Home Assistant's name for it. Only for the modes the app sets.
    var service: String {
        switch self {
        case .off, .other: "off"
        case .heat: "heat"
        case .cool: "cool"
        }
    }

    /// "Heating", "Cooling": what a unit in this mode does.
    var verb: String {
        switch self {
        case .off: "Off"
        case .heat: "Heating"
        case .cool: "Cooling"
        case .other(let name): name
        }
    }
}

/// How hard a unit's fan runs. The wall thermostat has more speeds; these are the four the app sets.
enum ClimateFan: String, CaseIterable, Identifiable {
    case auto, quiet, low, high

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// A unit as Home Assistant reports it, in whole degrees Fahrenheit. Many units work in half
/// degrees Celsius, so what was set to 63° reads back as 62.6°; rounding gives the 63° that was asked for.
struct ClimateReading: Equatable {
    enum Link: Equatable {
        /// No controller is fitted, or Home Assistant has not met it yet.
        case none
        /// Home Assistant knows the controller but cannot reach it.
        case lost
        case connected
    }

    var link: Link
    var mode: ClimateMode = .off
    /// The temperature where the unit measures it.
    var current: Int?
    var target: Int?
    /// Heating or cooling this moment, rather than waiting at temperature.
    var isRunning = false
    /// Home Assistant's fan mode, which may be one only the wall thermostat sets ("medium").
    var fan: String?
    /// When Home Assistant lost the controller.
    var lostAt: Date?

    init(link: Link, mode: ClimateMode = .off, current: Int? = nil, target: Int? = nil, isRunning: Bool = false,
         fan: String? = nil, lostAt: Date? = nil) {
        self.link = link
        self.mode = mode
        self.current = current
        self.target = target
        self.isRunning = isRunning
        self.fan = fan
        self.lostAt = lostAt
    }

    init(_ state: EntityState?) {
        guard let state else {
            self.init(link: .none)
            return
        }
        guard !["unavailable", "unknown", ""].contains(state.state) else {
            self.init(link: .lost, lostAt: state.lastChanged)
            return
        }
        func degrees(_ key: String) -> Int? {
            (state.attributes[key] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        }
        let action = state.attributes["hvac_action"] as? String
        self.init(link: .connected, mode: ClimateMode(state.state), current: degrees("current_temperature"),
                  target: degrees("temperature"), isRunning: action == "heating" || action == "cooling",
                  fan: state.attributes["fan_mode"] as? String)
    }

    var isConnected: Bool { link == .connected }
    var isOn: Bool { isConnected && mode != .off }
    /// Set to heat or to cool, so it has a target that means something. Not "Fan only" or "Dry".
    var hasTarget: Bool { isConnected && (mode == .heat || mode == .cool) }
}

/// A unit and what it reads.
typealias ClimateState = (unit: ClimateUnit, reading: ClimateReading)

/// The rules the climate screens use, apart from Home Assistant so they can be tested.
enum ClimateRules {
    /// The targets the app sets, in °F. The wall thermostats keep their full range.
    static let range = 62...78
    /// Targets for a unit the app has never seen heat or cool.
    static let usualHeat = 70, usualCool = 74

    static func clamp(_ target: Int) -> Int { min(max(target, range.lowerBound), range.upperBound) }

    /// What the house as a whole is doing. Home Assistant has no such setting: it is what the units
    /// that are on are set to, or the greater number of them when the wall thermostats disagree.
    static func houseMode(_ readings: [ClimateReading]) -> ClimateMode {
        let on = readings.filter(\.isOn)
        let heating = on.filter { $0.mode == .heat }.count, cooling = on.filter { $0.mode == .cool }.count
        if heating == 0 && cooling == 0 { return .off }
        return heating >= cooling ? .heat : .cool
    }

    /// What to call the house as a whole when no unit heats or cools but some still run, set on the
    /// wall: "Fan only", or "Mixed" when they differ. Nil when a unit heats or cools, or all are off.
    static func wallMode(_ readings: [ClimateReading]) -> String? {
        guard houseMode(readings) == .off else { return nil }
        let modes = Set(readings.filter(\.isOn).map(\.mode.title))
        return modes.count > 1 ? "Mixed" : modes.first
    }

    /// A unit in one line: "Heating to 70°", "Set to 70°", "Off", or what is wrong with it.
    static func line(_ reading: ClimateReading, isStuck: Bool = false, house: ClimateMode) -> String {
        switch reading.link {
        case .none: return "No controller yet"
        case .lost: return "Not responding"
        case .connected: break
        }
        if disagrees(reading, house: house) { return "Set to \(reading.mode.title)" }
        if isStuck, reading.isOn { return reading.mode == .cool ? "Not cooling down" : "Not warming up" }
        guard reading.hasTarget else { return reading.mode.title }
        guard let target = reading.target else { return reading.mode.verb }
        return reading.isRunning ? "\(reading.mode.verb) to \(target)°" : "Set to \(target)°"
    }

    /// Whether that line says something is wrong, and is shown in amber.
    static func isWrong(_ reading: ClimateReading, isStuck: Bool = false, house: ClimateMode) -> Bool {
        reading.link == .lost || (isStuck && reading.isOn) || disagrees(reading, house: house)
    }

    /// On, but not in the house's mode: someone changed it on the wall.
    static func disagrees(_ reading: ClimateReading, house: ClimateMode) -> Bool {
        reading.isOn && house != .off && reading.mode != house
    }

    /// The whole house in one line, on Home: "Heating 3 rooms", "Heating the Office", "At temperature", "Off".
    static func houseLine(_ states: [ClimateState]) -> String {
        let readings = states.map(\.reading), mode = houseMode(readings)
        if mode == .off { return wallMode(readings) ?? "Off" }
        let running = states.filter { $0.reading.isRunning && $0.reading.mode == mode }
        switch running.count {
        case 0: return "At temperature"
        case 1: return "\(mode.verb) the \(running[0].unit.name)"
        default: return "\(mode.verb) \(running.count) rooms"
        }
    }

    /// "68–70°", "69°", or nil with no reading.
    static func span(_ degrees: [Int]) -> String? {
        guard let low = degrees.min(), let high = degrees.max() else { return nil }
        return low == high ? "\(low)°" : "\(low)–\(high)°"
    }

    // MARK: Switching the house

    /// What to tell one unit.
    struct Order: Equatable {
        let unit: ClimateUnit
        let mode: ClimateMode
        /// Nil when it is being turned off.
        let target: Int?
    }

    /// What switching the house to `mode` tells each unit. The units turned off one by one stay off,
    /// unless that would leave the house with nothing on; units that cannot be reached are left out.
    static func orders(for mode: ClimateMode, states: [ClimateState], memory: ClimateMemory) -> [Order] {
        let connected = states.filter(\.reading.isConnected)
        if mode == .off {
            return connected.filter(\.reading.isOn).map { Order(unit: $0.unit, mode: .off, target: nil) }
        }
        var units = connected.filter { !memory.keptOff.contains($0.unit.id) || $0.reading.isOn }
        if units.isEmpty { units = connected }
        return units
            .filter { $0.reading.mode != mode }
            .map { Order(unit: $0.unit, mode: mode, target: memory.target(for: $0.unit.id, mode: mode)) }
    }

    // MARK: Trouble

    /// How long a unit may ask for heat, or cooling, with nothing to show for it.
    static let stuckAfter: TimeInterval = 40 * 60
    /// How far from its target, in °F, a unit has to be to count as asking.
    static let stuckGap = 2.0

    /// A unit at one moment, from Home Assistant's history. Nil temperatures and `isKnown` false for
    /// a moment it could not be reached.
    struct Sample: Equatable {
        let date: Date
        let mode: ClimateMode
        let current: Double?
        let target: Double?
        var isKnown = true
    }

    /// Whether a unit has been asking for heat, or cooling, for `stuckAfter` without getting a degree
    /// closer. `samples` are in order, each lasting until the next.
    static func isStuck(_ samples: [Sample], now: Date) -> Bool {
        guard let last = samples.last, last.isKnown, last.mode == .heat || last.mode == .cool else { return false }
        let start = now.addingTimeInterval(-stuckAfter)
        // The sample in force when the time began, and everything since.
        guard let first = samples.lastIndex(where: { $0.date <= start }) else { return false }
        let window = samples[first...]
        func gap(_ sample: Sample) -> Double? {
            guard sample.isKnown, sample.mode == last.mode, let current = sample.current, let target = sample.target else { return nil }
            return last.mode == .heat ? target - current : current - target
        }
        let gaps = window.map(gap)
        guard gaps.allSatisfy({ ($0 ?? 0) >= stuckGap }), let begun = window.first?.current, let ended = last.current else { return false }
        return (last.mode == .heat ? ended - begun : begun - ended) < 1
    }

    /// Home Assistant's history of one entity as samples (`history/history_during_period`).
    static func samples(fromHistory rows: [[String: Any]]) -> [Sample] {
        rows.compactMap { row in
            guard let state = row["s"] as? String, let when = (row["lu"] ?? row["lc"]) as? Double else { return nil }
            let attributes = row["a"] as? [String: Any] ?? [:]
            return Sample(date: Date(timeIntervalSince1970: when), mode: ClimateMode(state),
                          current: (attributes["current_temperature"] as? NSNumber)?.doubleValue,
                          target: (attributes["temperature"] as? NSNumber)?.doubleValue,
                          isKnown: !["unavailable", "unknown", ""].contains(state))
        }
    }

    /// Something wrong with one unit, in words.
    struct Trouble: Equatable, Identifiable {
        let id: String
        let title: String
        let detail: String
    }

    /// What is wrong, unit by unit: the title for Home, the detail for the room's dial.
    static func troubles(_ states: [ClimateState], stuck: Set<String>, house: ClimateMode,
                         time: (Date) -> String) -> [Trouble] {
        states.compactMap { unit, reading in
            switch reading.link {
            case .none: return nil
            case .lost:
                let since = reading.lostAt.map { "The house lost touch with this room \(time($0))." } ?? "The house can't reach this room."
                return Trouble(id: unit.id, title: "The \(unit.name) isn't responding",
                               detail: "\(since) The thermostat on the wall still works.")
            case .connected: break
            }
            if disagrees(reading, house: house) {
                return Trouble(id: unit.id, title: "The \(unit.name) is set to \(reading.mode.title)",
                               detail: "The house is set to \(house.title), and rooms can't heat and cool at the same time.")
            }
            guard stuck.contains(unit.id), reading.isOn else { return nil }
            let cooling = reading.mode == .cool
            let asked = "It has asked for \(cooling ? "cooling" : "heat") for \(Int(stuckAfter / 60)) minutes."
            let why = unit.sharesOutdoorUnit
                ? " It can't \(cooling ? "cool while another unit on the same outdoor unit is heating" : "heat while another unit on the same outdoor unit is cooling")."
                : " Check that nothing blocks its vents."
            return Trouble(id: unit.id, title: "The \(unit.name) isn't \(cooling ? "cooling down" : "warming up")", detail: asked + why)
        }
    }
}

/// What this phone remembers so that the house can go back to how it was: each unit's last target
/// for heating and for cooling, and which units were turned off on their own. Home Assistant keeps
/// one target per unit, the one in use. It is never shown as a reading.
struct ClimateMemory: Codable, Equatable {
    var heat: [String: Int] = [:]
    var cool: [String: Int] = [:]
    var keptOff: Set<String> = []
    /// Whether the house last cooled rather than heated, for a room turned on while the house is off.
    /// Optional, like `on`, so what a phone stored before they existed still reads.
    var wasCooling: Bool?
    /// The units on when last learnt from. One that is off was turned off on its own only if it was on
    /// here: with the house off none is, so turning one room on doesn't keep the others off.
    var on: Set<String>?

    /// The mode a room comes on in while the house is off.
    var lastMode: ClimateMode { wasCooling == true ? .cool : .heat }

    func target(for unit: String, mode: ClimateMode) -> Int {
        ClimateRules.clamp(mode == .cool ? cool[unit] ?? ClimateRules.usualCool : heat[unit] ?? ClimateRules.usualHeat)
    }

    /// Learns from the house as it stands. With every unit off nothing is learnt about which were
    /// turned off on their own: the house as a whole is off.
    mutating func learn(_ states: [ClimateState]) {
        let connected = states.filter(\.reading.isConnected)
        for (unit, reading) in connected {
            guard let target = reading.target else { continue }
            if reading.mode == .heat { heat[unit.id] = target }
            if reading.mode == .cool { cool[unit.id] = target }
        }
        let mode = ClimateRules.houseMode(connected.map(\.reading))
        if mode != .off { wasCooling = mode == .cool }
        let nowOn = Set(connected.filter(\.reading.isOn).map(\.unit.id))
        if !nowOn.isEmpty {
            for (unit, reading) in connected {
                if reading.isOn { keptOff.remove(unit.id) } else if on?.contains(unit.id) ?? true { keptOff.insert(unit.id) }
            }
        }
        // A unit out of reach just now keeps its place.
        on = nowOn.isEmpty ? [] : nowOn.union((on ?? []).subtracting(connected.map(\.unit.id)))
    }
}
