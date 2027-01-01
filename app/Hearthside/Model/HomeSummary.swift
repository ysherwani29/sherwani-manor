import Foundation

/// "Good morning, Robin": the greeting at the top of Home.
enum Greeting {
    /// Morning from 5 am to noon, afternoon to 5 pm, evening otherwise.
    static func text(hour: Int, name: String?) -> String {
        let part = switch hour {
        case 5..<12: "morning"
        case 12..<17: "afternoon"
        default: "evening"
        }
        guard let first = firstName(name) else { return "Good \(part)" }
        return "Good \(part), \(first)"
    }

    /// "Robin Hale" → "Robin". Nil for no name.
    static func firstName(_ name: String?) -> String? {
        guard let word = name?.split(separator: " ").first, !word.isEmpty else { return nil }
        return String(word)
    }
}

/// What moves in front of the house on Home for a weather condition: rain, snow, hail, lightning,
/// fog, wind, clouds, sun or stars, alone or together (a thunderstorm is heavy rain, lightning and
/// low clouds).
struct WeatherEffect: Hashable {
    enum Amount: Int, Comparable {
        case light, steady, heavy

        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var rain: Amount?
    var snow: Amount?
    var hail = false
    var lightning = false
    var fog = false
    var wind = false
    var clouds: Amount?
    var sun = false
    var stars = false

    /// Rain, snow, hail, wind and lightning move quickly; the rest drifts.
    var isLively: Bool { rain != nil || snow != nil || hail || wind || lightning }
}

/// The weather line under the house on Home: "46° · Partly cloudy · Springfield".
enum WeatherSummary {
    /// The town is fixed: Home Assistant's weather entity has no place name.
    static let place = "Springfield"

    static func line(state: String?, temperature: Double?) -> String? {
        guard let state, let words = condition(state) else { return nil }
        var parts: [String] = []
        if let temperature { parts.append("\(Int(temperature.rounded()))°") }
        parts.append(words)
        parts.append(place)
        return parts.joined(separator: " · ")
    }

    /// Home Assistant's weather conditions in words. Nil for unknown or unavailable.
    static func condition(_ state: String) -> String? {
        switch state {
        case "clear-night": "Clear"
        case "cloudy": "Cloudy"
        case "exceptional": "Unusual weather"
        case "fog": "Fog"
        case "hail": "Hail"
        case "lightning", "lightning-rainy": "Thunderstorms"
        case "partlycloudy": "Partly cloudy"
        case "pouring": "Heavy rain"
        case "rainy": "Rain"
        case "snowy": "Snow"
        case "snowy-rainy": "Sleet"
        case "sunny": "Sunny"
        case "windy", "windy-variant": "Windy"
        default: nil
        }
    }

    /// What moves in front of the house on Home. Nil for unusual or unknown weather.
    static func effect(_ state: String?) -> WeatherEffect? {
        switch state {
        case "clear-night": WeatherEffect(stars: true)
        case "sunny": WeatherEffect(sun: true)
        case "partlycloudy": WeatherEffect(clouds: .light)
        case "cloudy": WeatherEffect(clouds: .heavy)
        case "fog": WeatherEffect(fog: true)
        case "windy": WeatherEffect(wind: true)
        case "windy-variant": WeatherEffect(wind: true, clouds: .light)
        case "rainy": WeatherEffect(rain: .steady, clouds: .steady)
        case "pouring": WeatherEffect(rain: .heavy, clouds: .heavy)
        case "lightning": WeatherEffect(lightning: true, clouds: .heavy)
        case "lightning-rainy": WeatherEffect(rain: .heavy, lightning: true, clouds: .heavy)
        case "snowy": WeatherEffect(snow: .steady, clouds: .steady)
        case "snowy-rainy": WeatherEffect(rain: .light, snow: .light, clouds: .steady)
        case "hail": WeatherEffect(hail: true, clouds: .steady)
        default: nil
        }
    }

    static func systemImage(_ state: String?) -> String {
        switch state {
        case "clear-night": "moon.stars"
        case "cloudy": "cloud"
        case "fog": "cloud.fog"
        case "hail": "cloud.hail"
        case "lightning", "lightning-rainy": "cloud.bolt.rain"
        case "partlycloudy": "cloud.sun"
        case "pouring": "cloud.heavyrain"
        case "rainy": "cloud.rain"
        case "snowy": "cloud.snow"
        case "snowy-rainy": "cloud.sleet"
        case "sunny": "sun.max"
        case "windy", "windy-variant": "wind"
        default: "cloud.sun"
        }
    }
}

// MARK: - Alerts

/// Something in the house that needs doing, shown as the card on Home.
struct HomeAlert: Identifiable, Equatable {
    enum Severity: Int, Comparable {
        case warning, critical
        static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }
    }

    /// Where an alert's own button on the Alerts screen leads: "Open Security", "Arm Home".
    struct Action: Equatable {
        let title: String
        let link: AppLink
    }

    let id: String
    let severity: Severity
    let title: String
    let detail: String
    let systemImage: String
    var action: Action? = nil

    /// A battery running low: the lock's or a shade's. Home gives each its own card.
    var isBattery: Bool { id == "lock-battery" || id.hasPrefix("shade-battery-") }
}

/// The rules for the alert card. Each reads the house through `state`, so the rules can be tested
/// without Home Assistant.
enum AlertRules {
    static let drawerAlmostFull = 80.0
    static let foodLow = 25.0
    static let lockBatteryLow = 20.0
    /// How long the front door may stand open before it is an alert.
    static let doorOpenLimit: TimeInterval = 5 * 60

    static func alerts(state: (String) -> EntityState?, now: Date = Date(), calendar: Calendar = .current) -> [HomeAlert] {
        var list: [HomeAlert] = []
        func value(_ id: String) -> Double? { state(id).flatMap { Double($0.state) } }
        func isOffline(_ id: String) -> Bool { state(id).map { $0.state == "unavailable" } ?? false }

        // The alarm going off, smoke, CO, heat and leaks come before everything else.
        let alarm = alarmAlerts(state: { state($0)?.state }, now: now, calendar: calendar)
        list += alarm.filter { $0.severity == .critical }

        // Voice must never reach the lock or the alarm: Home Assistant's hearthside_voice says when either
        // has been exposed to Assist, which would let a Voice speaker unlock the door with no code.
        if state(HouseConfig.voiceExposed)?.state == "on" {
            list.append(HomeAlert(id: "voice-exposed", severity: .critical, title: "Voice can reach the lock or alarm",
                                  detail: "Home Assistant · take them out of Assist's exposed devices", systemImage: "mic.slash"))
        }

        // Front door. Its lock and door sensor come from whichever of Yale's cloud and Bluetooth heard a
        // change last (see `Readings`); "offline" below is the cloud's, which carries the app's commands.
        if Readings.reading(HouseConfig.frontDoor, state: state)?.state == "jammed" {
            list.append(HomeAlert(id: "lock-jammed", severity: .critical, title: "Front door lock jammed",
                                  detail: "Yale lock · check the door", systemImage: "exclamationmark.lock"))
        }
        // The lock gone silent: what the app shows for it is its last reading (see `Readings.lockIsSilent`).
        // With the cloud's link down as well, "offline" below says so instead.
        if Readings.lockIsSilent(state: state), !isOffline(HouseConfig.frontDoor) {
            list.append(HomeAlert(id: "lock-silent", severity: .warning, title: "Front door lock not responding",
                                  detail: "Yale lock · showing its last reading", systemImage: "lock.slash"))
        }
        if let contact = HouseConfig.doorContacts["front_door"], let door = Readings.reading(contact, state: state),
           door.state == "on",
           let since = door.lastChanged, now.timeIntervalSince(since) >= doorOpenLimit {
            let minutes = Int(now.timeIntervalSince(since) / 60)
            list.append(HomeAlert(id: "door-open", severity: .warning, title: "Front door open",
                                  detail: "Open for \(minutes) min", systemImage: "door.left.hand.open"))
        }
        // The alarm's lesser alerts (cold in the basement, still off at night) come after the door's,
        // so an open front door is not the one hidden behind "+1 more".
        list += alarm.filter { $0.severity == .warning }
        // The battery is the lock's own figure over Bluetooth, or the cloud's when Bluetooth has none.
        if let battery = Readings.reading(HouseConfig.frontDoorBattery, state: state).flatMap({ Double($0.state) }),
           battery < lockBatteryLow {
            list.append(HomeAlert(id: "lock-battery", severity: .warning, title: "Lock battery low",
                                  detail: "Front door lock · \(Int(battery))%", systemImage: "battery.25percent"))
        }

        // Pets.
        let code = state(HouseConfig.litterRobotStatus)?.state
        let drawer = value(HouseConfig.litterRobotDrawer)
        if ["dfs", "sdf"].contains(code) || (drawer ?? 0) >= 100 {
            list.append(HomeAlert(id: "drawer", severity: .critical, title: "Waste drawer full",
                                  detail: "Litter-Robot · empty it now", systemImage: "exclamationmark.triangle"))
        } else if ["df1", "df2"].contains(code) || (drawer ?? 0) >= drawerAlmostFull {
            let reading = drawer.map { " · \(Int($0.rounded()))%" } ?? ""
            list.append(HomeAlert(id: "drawer", severity: .warning, title: "Waste drawer almost full",
                                  detail: "Litter-Robot\(reading) · empty it soon", systemImage: "exclamationmark.triangle"))
        }
        if let litter = value(HouseConfig.litterRobotLitterLevel), PetStatus.litterLevel(litter).title == "Refill" {
            list.append(HomeAlert(id: "litter", severity: .warning, title: "Litter running low",
                                  detail: "Litter-Robot · \(Int(litter.rounded()))% · top it up", systemImage: "exclamationmark.triangle"))
        }
        if let food = value(HouseConfig.feederFood), food < foodLow {
            list.append(HomeAlert(id: "food", severity: .warning, title: "Cat food running low",
                                  detail: "Feeder · \(Int(food.rounded()))% left · refill it soon", systemImage: "exclamationmark.triangle"))
        }

        // The Matic, when it has stopped with an error.
        let matic = MaticStatus(state: state(HouseConfig.matic)?.state, error: state(HouseConfig.maticError)?.state)
        if let problem = matic.problem {
            list.append(HomeAlert(id: "matic", severity: .warning, title: "Matic needs attention",
                                  detail: "Robot vacuum · \(problem)", systemImage: "exclamationmark.triangle"))
        }

        // Shades.
        for shade in HouseConfig.shades {
            let battery = ShadeBattery(level: value(shade.battery), saysLow: state(shade.batteryLow)?.state == "on",
                                       isCharging: state(shade.chargeState)?.state == "charging")
            guard battery.isLow, !isOffline(shade.id) else { continue }
            let reading = battery.level.map { " · \(Int($0.rounded()))%" } ?? ""
            list.append(HomeAlert(id: "shade-battery-\(shade.id)", severity: .warning, title: "Shade battery low",
                                  detail: "\(shade.place)\(reading)", systemImage: "battery.25percent"))
        }

        // Devices that cannot be reached.
        var offline: [(id: String, name: String)] = [
            (HouseConfig.alarm, "Alarm panel"),
            (HouseConfig.frontDoor, "Front door lock"),
            (HouseConfig.litterRobot, "Litter-Robot"),
            (HouseConfig.feederFood, "Feeder"),
        ]
        offline += HouseConfig.cameras.map { ($0, HouseConfig.cameraNames[$0] ?? "Camera") }
        offline += HouseConfig.shades.map { ($0.id, $0.fullName) }
        offline += HouseConfig.climateUnits.compactMap { unit in unit.entityId.map { ($0, "\(unit.name) climate") } }
        for device in offline where isOffline(device.id) {
            list.append(HomeAlert(id: "offline-\(device.id)", severity: .warning, title: "\(device.name) offline",
                                  detail: "Home Assistant cannot reach it", systemImage: "wifi.slash"))
        }

        // The most serious first; otherwise in the order above.
        return list.enumerated()
            .sorted { $0.element.severity != $1.element.severity ? $0.element.severity > $1.element.severity : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The alarm's alerts: it is going off or about to, a detector or a leak sensor has tripped, the
    /// basement is cold, or it is still off at night (see `AlarmRules.isReminderTime`). Home
    /// Assistant sends the matching notifications itself (`homeassistant/hearthside_alerts.yaml`).
    static func alarmAlerts(state: (String) -> String?, now: Date = Date(), calendar: Calendar = .current) -> [HomeAlert] {
        var list: [HomeAlert] = []
        let status = AlarmStatus(state(HouseConfig.alarm))
        let security = HomeAlert.Action(title: "Open Security", link: .frontDoor)

        if status == .triggered {
            // The detector that is sounding, or what is open; failing both, the panel's own word.
            let cause = AlarmRules.cause(state: state)
            let open = AlarmRules.open(state: state)
            let entry: String? = open.count == 1 ? "\(open[0].name) is open" : open.isEmpty ? nil : AlarmRules.openSummary(open)
            let detail = (cause == nil || cause == "Intrusion" ? entry : cause) ?? cause ?? "Check the house"
            list.append(HomeAlert(id: "alarm-triggered", severity: .critical, title: "Alarm going off",
                                  detail: detail, systemImage: "light.beacon.max", action: security))
        } else if status == .pending {
            list.append(HomeAlert(id: "alarm-pending", severity: .critical, title: "Entry delay",
                                  detail: "Turn the alarm off now", systemImage: "light.beacon.max", action: security))
        }
        // A detector that is sounding has its own alert unless the alarm's already names it.
        if status != .triggered {
            let titles: [(AlarmZone.Kind, String, String)] = [
                (.smoke, "Smoke detected", "smoke"), (.carbonMonoxide, "Carbon monoxide detected", "carbon.monoxide.cloud"),
                (.heat, "Heat detected", "flame"),
            ]
            for (kind, title, image) in titles {
                for zone in AlarmRules.detectors(kind, state: state).sounding {
                    list.append(HomeAlert(id: "detector-\(zone.entityId)", severity: .critical, title: title,
                                          detail: AlarmRules.whereabouts(zone), systemImage: image, action: security))
                }
            }
        }
        for zone in AlarmRules.zones(.water) where state(zone.entityId) == "on" {
            list.append(HomeAlert(id: "water-\(zone.entityId)", severity: .critical, title: "Water detected",
                                  detail: AlarmRules.whereabouts(zone), systemImage: "drop", action: security))
        }
        for zone in AlarmRules.zones(.lowTemperature) where state(zone.entityId) == "on" {
            list.append(HomeAlert(id: "cold-\(zone.entityId)", severity: .warning, title: "Low temperature",
                                  detail: "\(zone.placeName ?? zone.name) · pipes could freeze",
                                  systemImage: "thermometer.snowflake", action: security))
        }
        if status == .disarmed, AlarmRules.isReminderTime(now, calendar: calendar) {
            list.append(HomeAlert(id: "alarm-off-tonight", severity: .warning, title: "Alarm is off",
                                  detail: "Arm it for the night", systemImage: "moon",
                                  action: HomeAlert.Action(title: "Arm Home", link: .armHome)))
        }
        return list
    }

    /// The cards at the top of Home, each with how many other alerts it stands for. Every low
    /// battery has its own card, so none is hidden behind "+1 more"; the other alerts share one card,
    /// the most serious of them, which counts the rest. A critical alert comes before the batteries.
    /// `alerts` is in the order `alerts(state:)` gives, most serious first.
    static func homeCards(_ alerts: [HomeAlert]) -> [(alert: HomeAlert, more: Int)] {
        let batteries = alerts.filter(\.isBattery).map { (alert: $0, more: 0) }
        let others = alerts.filter { !$0.isBattery }
        guard let top = others.first else { return batteries }
        let card = (alert: top, more: others.count - 1)
        return top.severity == .critical ? [card] + batteries : batteries + [card]
    }
}

/// The alerts someone has marked as read on the Alerts screen. Home leaves these out; the Alerts
/// screen still lists them. A mark lasts while its alert does: once the alert is over the mark is
/// forgotten, so the same thing going wrong again shows on Home again, and an alert that has become
/// more serious since it was read counts as new.
struct ReadAlerts: Equatable {
    /// Alert id → the severity it had when it was marked as read.
    private(set) var marks: [String: Int]

    init(marks: [String: Int] = [:]) { self.marks = marks }

    var isEmpty: Bool { marks.isEmpty }

    func isRead(_ alert: HomeAlert) -> Bool {
        marks[alert.id].map { $0 >= alert.severity.rawValue } ?? false
    }

    func unread(_ alerts: [HomeAlert]) -> [HomeAlert] { alerts.filter { !isRead($0) } }
    func read(_ alerts: [HomeAlert]) -> [HomeAlert] { alerts.filter(isRead) }

    mutating func markRead(_ alert: HomeAlert) { marks[alert.id] = alert.severity.rawValue }
    mutating func markUnread(_ alert: HomeAlert) { marks[alert.id] = nil }

    /// "2 new", "1 new · 1 read", "1 read" or "None": the note on the Alerts row in Settings.
    func summary(_ alerts: [HomeAlert]) -> String {
        let new = unread(alerts).count, old = alerts.count - new
        let parts = [new > 0 ? "\(new) new" : nil, old > 0 ? "\(old) read" : nil].compactMap { $0 }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }

    /// Drops the marks of alerts that are no longer in `current`.
    mutating func forgetEnded(current: [HomeAlert]) {
        let ids = Set(current.map(\.id))
        marks = marks.filter { ids.contains($0.key) }
    }
}

// MARK: - Devices in each room

/// A device shown in a room's list.
struct RoomDevice: Identifiable, Equatable {
    enum Kind { case presence, speaker, vacuum, lock, doorSensor, camera, litterRobot, feeder, shade }

    let entityId: String
    let kind: Kind
    /// The name in the list; for speakers and cameras, nil means use Home Assistant's name.
    let name: String?
    /// The second line: the model or the kind of device.
    let detail: String

    var id: String { entityId }

    var systemImage: String {
        switch kind {
        case .presence: "person.wave.2"
        case .speaker: "hifispeaker"
        case .vacuum: "robotic.vacuum"
        case .lock: "lock"
        case .doorSensor: "door.left.hand.closed"
        case .camera: "video"
        case .litterRobot: "pawprint"
        case .feeder: "fork.knife"
        case .shade: "blinds.horizontal.closed"
        }
    }
}

enum RoomDevices {
    /// Every device in a room, from `HouseConfig`: its presence sensor first, then the rest in the
    /// order they are listed there.
    static func devices(in roomId: String) -> [RoomDevice] {
        var list: [RoomDevice] = []
        if let sensor = HouseConfig.presence[roomId] {
            list.append(RoomDevice(entityId: sensor, kind: .presence, name: "Presence sensor", detail: "Aqara FP2"))
        }
        for placed in HouseConfig.placedDevices where placed.room == roomId {
            list.append(placed.device)
        }
        for shade in HouseConfig.shades where shade.room == roomId {
            list.append(RoomDevice(entityId: shade.id, kind: .shade, name: shade.title, detail: "SmartWings shade"))
        }
        return list
    }

    /// Where a placed device is, as "Landing · Third Floor". Nil when it is not placed in a room.
    static func place(of entityId: String) -> String? {
        guard let roomId = HouseConfig.placedDevices.first(where: { $0.device.entityId == entityId })?.room,
              let (room, floor) = HouseLayout.room(id: roomId) else { return nil }
        return "\(room.name) · \(floor.name)"
    }

    /// "4 devices", "1 device", "No devices".
    static func countText(_ count: Int) -> String {
        switch count {
        case 0: "No devices"
        case 1: "1 device"
        default: "\(count) devices"
        }
    }
}
