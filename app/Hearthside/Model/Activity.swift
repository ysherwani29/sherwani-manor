import SwiftUI

/// The common types of activity, used to group and filter the Activity page.
enum ActivityKind: String, CaseIterable, Identifiable {
    case lock, alarm, doorbell, cameras, people, rooms, shades, climate, vacuum, pets, music, voice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lock: "Door & Lock"
        case .alarm: "Alarm"
        case .doorbell: "Doorbell"
        case .cameras: "Cameras"
        case .people: "People"
        case .rooms: "Rooms"
        case .shades: "Shades"
        case .climate: "Climate"
        case .vacuum: "Vacuum"
        case .pets: "Pets"
        case .music: "Music"
        case .voice: "Voice"
        }
    }

    var systemImage: String {
        switch self {
        case .lock: "lock.fill"
        case .alarm: "shield.fill"
        case .doorbell: "bell.fill"
        case .cameras: "video.fill"
        case .people: "person.fill"
        case .rooms: "figure.walk"
        case .shades: "blinds.horizontal.closed"
        case .climate: "thermometer.medium"
        case .vacuum: "robotic.vacuum.fill"
        case .pets: "pawprint.fill"
        case .music: "music.note"
        case .voice: "mic.fill"
        }
    }

    var tint: Color {
        switch self {
        case .lock: .green
        case .alarm: .red
        case .doorbell: .orange
        case .cameras: .indigo
        case .people: .blue
        case .rooms: .teal
        case .shades: .mint
        case .climate: .cyan
        case .vacuum: .gray
        case .pets: .brown
        case .music: .pink
        case .voice: .purple
        }
    }
}

/// One line on the Activity page.
struct ActivityItem: Identifiable, Equatable {
    let id: String
    let date: Date
    let kind: ActivityKind
    let title: String
    /// A second line, such as who or what worked the lock.
    var detail: String?
    let systemImage: String
}

/// The dates the Activity page can show.
enum ActivityRange: Hashable {
    case today, yesterday, lastSevenDays
    /// One whole day.
    case day(Date)

    func interval(now: Date = Date(), calendar: Calendar = .current) -> DateInterval {
        let startOfToday = calendar.startOfDay(for: now)
        switch self {
        case .today:
            return DateInterval(start: startOfToday, end: max(now, startOfToday))
        case .yesterday:
            let start = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: startOfToday)
        case .lastSevenDays:
            let start = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return DateInterval(start: start, end: max(now, start))
        case .day(let date):
            let start = calendar.startOfDay(for: date)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            return DateInterval(start: start, end: min(end, max(now, start)))
        }
    }

    /// True when new events belong in this range as they happen.
    func includesNow(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        switch self {
        case .today, .lastSevenDays: true
        case .yesterday: false
        case .day(let date): calendar.isDate(date, inSameDayAs: now)
        }
    }
}

/// Turns Home Assistant state changes into lines for the Activity page. The same rules are used
/// for history from the logbook, for changes as they arrive, and for demo data.
enum ActivityFeed {
    /// Every entity whose history the Activity page asks Home Assistant's logbook for. The climate
    /// units are asked for apart (`climateItems`): the logbook leaves out their temperatures.
    static var entityIds: [String] {
        var ids = [HouseConfig.frontDoor, HouseConfig.frontDoorOperator, HouseConfig.doorbell,
                   HouseConfig.vacuum, HouseConfig.matic, HouseConfig.litterRobotStatus, HouseConfig.feederLastFeeding]
        ids += HouseConfig.doorContacts.values
        ids += HouseConfig.alarmContacts.values
        ids += HouseConfig.cameraMotion.keys
        ids += HouseConfig.people.map(\.homeSensor)
        ids += HouseConfig.presence.values
        ids += HouseConfig.speakers
        ids += HouseConfig.shades.flatMap { [$0.id, $0.batteryLow, $0.chargeState] }
        ids.append(HouseConfig.alarm)
        ids += alarmZones.map(\.entityId)
        return Array(Set(ids)).sorted()
    }

    /// One state change as a line, or nil when it is not worth showing (no reading, an in-between state, noise).
    /// - Parameter friendlyName: the entity's name in Home Assistant, used for speakers.
    /// - Parameter previous: the state the entity was in before, when known. The Litter-Robot needs
    ///   it to tell a new clean cycle from one carrying on after its pause.
    static func item(entityId: String, state: String, attributes: [String: Any] = [:], date: Date,
                     friendlyName: String? = nil, previous: String? = nil) -> ActivityItem? {
        guard !["unknown", "unavailable", ""].contains(state) else { return nil }

        func make(_ kind: ActivityKind, _ title: String, _ systemImage: String? = nil) -> ActivityItem {
            ActivityItem(id: "\(entityId)@\(date.timeIntervalSince1970)", date: date, kind: kind, title: title,
                         detail: nil, systemImage: systemImage ?? kind.systemImage)
        }

        if entityId == HouseConfig.frontDoor {
            switch state {
            case "locked": return make(.lock, "Front door locked", "lock.fill")
            case "unlocked": return make(.lock, "Front door unlocked", "lock.open.fill")
            case "jammed": return make(.lock, "Front door lock jammed", "exclamationmark.lock.fill")
            default: return nil   // locking and unlocking are over in a moment
            }
        }
        // The front door, from the lock's sensor or the alarm's own contact on it. Both report every
        // change while the lock works: `droppingDoubledFrontDoor` then drops the alarm's line.
        if entityId == HouseConfig.doorContacts["front_door"] || entityId == HouseConfig.alarmFrontDoor {
            // A change out of "unavailable" is Home Assistant reloading the integration.
            if entityId == HouseConfig.alarmFrontDoor, let previous, ["unavailable", "unknown"].contains(previous) {
                return nil
            }
            switch state {
            case "on": return make(.lock, "Front door opened", "door.left.hand.open")
            case "off": return make(.lock, "Front door closed", "door.left.hand.closed")
            default: return nil
            }
        }
        if entityId == HouseConfig.doorbell {
            return make(.doorbell, "Doorbell rang")
        }
        // The alarm and its sensors. A change out of "unavailable" is Home Assistant reloading the
        // panel's integration, not something that happened in the house.
        if entityId == HouseConfig.alarm || alarmZones.contains(where: { $0.entityId == entityId }) {
            if let previous, ["unavailable", "unknown"].contains(previous) { return nil }
        }
        if entityId == HouseConfig.alarm {
            switch state {
            case "disarmed":
                return previous == "arming" ? make(.alarm, "Alarm arming cancelled", "shield.slash")
                    : make(.alarm, alarmOffTitle, "shield")
            case "arming": return make(.alarm, "Alarm arming", "hourglass")
            case "armed_home": return make(.alarm, "Alarm armed Home", "house.fill")
            case "armed_away": return make(.alarm, "Alarm armed Away", "lock.shield.fill")
            case "armed_night": return make(.alarm, "Alarm armed Night", "moon.fill")
            case "pending": return make(.alarm, entryDelayTitle, "door.left.hand.open")
            case "triggered": return make(.alarm, "Alarm went off", "exclamationmark.shield.fill")
            default: return nil
            }
        }
        if let zone = alarmZones.first(where: { $0.entityId == entityId }) {
            guard var item = alarmZoneItem(zone, isOn: state == "on", make: make) else { return nil }
            item.detail = zone.placeName
            return item
        }
        if let place = HouseConfig.cameraMotion[entityId] {
            switch attributes["event_type"] as? String {
            case "camera_person": return make(.cameras, "Person seen at the \(place)", "person.fill.viewfinder")
            case "camera_sound": return make(.cameras, "Sound heard at the \(place)", "waveform")
            default: return make(.cameras, "Motion at the \(place)")
            }
        }
        // Arrivals and departures, as Home Assistant's presence integration decides them (see `Presence`).
        if let person = HouseConfig.people.first(where: { $0.homeSensor == entityId }) {
            switch state {
            case "on": return make(.people, "\(person.name) arrived home", "figure.walk.arrival")
            case "off": return make(.people, "\(person.name) left home", "figure.walk.departure")
            default: return nil
            }
        }
        if let roomId = HouseConfig.presence.first(where: { $0.value == entityId })?.key {
            let room = roomName(roomId)
            switch state {
            case "on": return make(.rooms, "Someone entered the \(room)", "figure.walk.arrival")
            case "off": return make(.rooms, "\(room) is empty", "figure.walk.departure")
            default: return nil
            }
        }
        if entityId == HouseConfig.vacuum || entityId == HouseConfig.matic {
            let name = entityId == HouseConfig.matic ? "Matic" : "Vacuum"
            switch state {
            case "cleaning": return make(.vacuum, "\(name) started cleaning")
            case "returning": return make(.vacuum, "\(name) heading back to its dock")
            case "docked": return make(.vacuum, "\(name) docked")
            case "paused": return make(.vacuum, "\(name) paused")
            case "error": return make(.vacuum, "\(name) needs attention", "exclamationmark.triangle.fill")
            default: return nil
            }
        }
        if entityId == HouseConfig.litterRobotStatus {
            // Litter-Robot status codes. Only the ones that mean something happened are shown.
            switch state {
            // "Cat detected" starts every visit. The wait that follows (cst) is not always reported,
            // so it is the detection that counts.
            case "cd": return make(.pets, catVisitTitle)
            case "ccp":
                // One cycle reports itself several times: it pauses partway (csi) and carries on.
                if let previous, midCycleCodes.contains(previous) { return nil }
                return make(.pets, cleanCycleTitle, "arrow.triangle.2.circlepath")
            case "df1", "df2": return make(.pets, "Litter drawer almost full", "tray.full.fill")
            case "dfs", "sdf": return make(.pets, "Litter drawer full", "tray.full.fill")
            case "offline": return make(.pets, "Litter box went offline", "wifi.slash")
            default: return nil
            }
        }
        if let shade = HouseConfig.shades.first(where: { $0.id == entityId }) {
            switch state {
            case "closed": return make(.shades, "\(shade.fullName) closed", "arrow.down.to.line")
            case "open":
                // Live changes carry the height; the logbook does not, so a shade that stopped on
                // its way down reads as lowered.
                if let position = (attributes["current_position"] as? NSNumber)?.intValue, (1...99).contains(position) {
                    return make(.shades, "\(shade.fullName) set to \(position)%", "blinds.horizontal.open")
                }
                if previous == "closing" { return make(.shades, "\(shade.fullName) lowered partway", "arrow.down") }
                return make(.shades, "\(shade.fullName) opened", "arrow.up.to.line")
            default: return nil   // opening and closing are over in a few seconds
            }
        }
        if let shade = HouseConfig.shades.first(where: { $0.batteryLow == entityId }) {
            return state == "on" ? make(.shades, "\(shade.fullName) battery low", "battery.25percent") : nil
        }
        if let shade = HouseConfig.shades.first(where: { $0.chargeState == entityId }) {
            switch state {
            case "charging": return make(.shades, "\(shade.fullName) charging", "battery.100percent.bolt")
            case "full_charge": return make(.shades, "\(shade.fullName) fully charged", "battery.100percent")
            default: return nil
            }
        }
        if entityId == HouseConfig.feederLastFeeding {
            return make(.pets, "Feeder dispensed food", "fork.knife")
        }
        if HouseConfig.speakers.contains(entityId) {
            let speaker = friendlyName ?? "a speaker"
            switch state {
            case "playing": return make(.music, "Music started on \(speaker)", "play.fill")
            case "paused": return make(.music, "Music paused on \(speaker)", "pause.fill")
            case "idle": return make(.music, "Music stopped on \(speaker)", "stop.fill")
            default: return nil
            }
        }
        return nil
    }

    /// The alarm's sensors that Activity shows as the alarm's own: all of them but its front door
    /// contact, whose changes are the front door's lines (see `droppingDoubledFrontDoor`).
    static var alarmZones: [AlarmZone] {
        HouseConfig.alarmZones.filter { $0.entityId != HouseConfig.alarmFrontDoor }
    }

    /// How far apart the lock's sensor and the alarm's contact may report the same change of the front
    /// door: the lock's sensor can be well behind the alarm's contact.
    static let frontDoorEcho: TimeInterval = 60

    /// The front door has two sensors, the lock's and the alarm's, and each makes a line. The alarm's
    /// line is dropped when the lock's sensor reported the same change within a minute of it, so each
    /// opening shows once; while the lock is silent the alarm's lines are the only ones, and stay.
    static func droppingDoubledFrontDoor(_ items: [ActivityItem]) -> [ActivityItem] {
        guard let contact = HouseConfig.doorContacts["front_door"] else { return items }
        let fromLock = items.filter { $0.id.hasPrefix("\(contact)@") }
        return items.filter { item in
            guard item.id.hasPrefix("\(HouseConfig.alarmFrontDoor)@") else { return true }
            return !fromLock.contains { $0.title == item.title && abs($0.date.timeIntervalSince(item.date)) <= frontDoorEcho }
        }
    }

    static let alarmOffTitle = "Alarm turned off"
    static let entryDelayTitle = "Entry delay started"

    /// A sensor's line: "Back door opened", "Water detected: Kitchen flood". Nil for the changes not
    /// worth a line, such as motion stopping.
    private static func alarmZoneItem(_ zone: AlarmZone, isOn: Bool,
                                      make: (ActivityKind, String, String?) -> ActivityItem) -> ActivityItem? {
        let name = zone.name
        switch zone.kind {
        case .opening:
            let isWindow = name.localizedCaseInsensitiveContains("window")
            let image = isWindow ? (isOn ? "window.vertical.open" : "window.vertical.closed")
                                 : (isOn ? "door.left.hand.open" : "door.left.hand.closed")
            return make(.alarm, "\(name) \(isOn ? "opened" : "closed")", image)
        // The names say what each sensor is ("2nd floor smoke detector"); the water sensors are named
        // after where they are ("Kitchen").
        case .motion: return isOn ? make(.alarm, "\(name) detected", "figure.walk.motion") : nil
        case .glassBreak: return isOn ? make(.alarm, "\(name) went off", "exclamationmark.triangle.fill") : nil
        case .smoke: return make(.alarm, "\(name) \(isOn ? "went off" : "cleared")", "smoke.fill")
        case .carbonMonoxide: return make(.alarm, "\(name) \(isOn ? "went off" : "cleared")", "aqi.high")
        case .heat: return make(.alarm, "\(name) \(isOn ? "went off" : "cleared")", "thermometer.high")
        case .water: return make(.alarm, isOn ? "Water detected: \(name)" : "Dry again: \(name)", "drop.fill")
        case .lowTemperature: return isOn ? make(.alarm, "\(name) went off", "thermometer.snowflake") : nil
        }
    }

    /// Turning the alarm off from Home Assistant passes through "pending" for a moment. That is not
    /// an entry delay, so an entry delay ended by "turned off" within 3 seconds is dropped.
    static func droppingBriefEntryDelays(_ items: [ActivityItem]) -> [ActivityItem] {
        let offs = items.filter { $0.kind == .alarm && $0.title == alarmOffTitle }.map(\.date)
        return items.filter { item in
            guard item.kind == .alarm, item.title == entryDelayTitle else { return true }
            return !offs.contains { $0 >= item.date && $0.timeIntervalSince(item.date) <= 3 }
        }
    }

    /// The Litter-Robot's codes while a clean cycle is under way: cycling, its pause partway, and paused by hand.
    static let midCycleCodes: Set<String> = ["ccp", "csi", "p"]

    /// History from Home Assistant's logbook as lines, telling each entity's line what state came before it.
    /// Entries for the lock's operator are handed back apart, to be matched to the lock's own lines.
    static func items(fromLogbook events: [[String: Any]], friendlyName: (String) -> String? = { _ in nil })
        -> (items: [ActivityItem], operators: [(date: Date, name: String)]) {
        var items: [ActivityItem] = []
        var operators: [(date: Date, name: String)] = []
        var previous: [String: String] = [:]
        let inOrder = events.sorted { ($0["when"] as? Double ?? 0) < ($1["when"] as? Double ?? 0) }
        for event in inOrder {
            if event["domain"] as? String == voiceDomain, let message = event["message"] as? String,
               let when = event["when"] as? Double,
               let item = voiceItem(message: message, date: Date(timeIntervalSince1970: when)) {
                items.append(item)
                continue
            }
            guard let entityId = event["entity_id"] as? String, let state = event["state"] as? String,
                  let when = event["when"] as? Double else { continue }
            let date = Date(timeIntervalSince1970: when)
            if entityId == HouseConfig.frontDoorOperator {
                operators.append((date, state))
            } else if let item = item(entityId: entityId, state: state,
                                      attributes: event["attributes"] as? [String: Any] ?? [:],
                                      date: date, friendlyName: friendlyName(entityId), previous: previous[entityId]) {
                items.append(item)
            }
            previous[entityId] = state
        }
        return (droppingDoubledFrontDoor(droppingBriefEntryDelays(items)), operators)
    }

    /// What a voice speaker was asked, which Home Assistant's `hearthside_voice` logs against the
    /// speaker as "<area>: <sentence> — <answer>". The app's own requests are not logged.
    static let voiceDomain = "hearthside_voice"

    /// A speaker's request as a line: what was said, then where and the answer.
    static func voiceItem(message: String, date: Date) -> ActivityItem? {
        let parts = message.components(separatedBy: " \u{2014} ")
        let answer = parts.count > 1 ? parts.dropFirst().joined(separator: " \u{2014} ") : nil
        var said = parts[0].trimmingCharacters(in: .whitespaces)
        var area: String?
        if let colon = said.range(of: ": ") {
            area = String(said[..<colon.lowerBound])
            said = String(said[colon.upperBound...])
        }
        guard !said.isEmpty else { return nil }
        let detail = [area, answer].compactMap { $0 }.joined(separator: " · ")
        return ActivityItem(id: "voice@\(date.timeIntervalSince1970)", date: date, kind: .voice,
                            title: "\u{201C}\(said.prefix(1).uppercased() + said.dropFirst())\u{201D}",
                            detail: detail.isEmpty ? nil : detail, systemImage: ActivityKind.voice.systemImage)
    }

    // MARK: Climate

    /// The unit behind a climate entity, in the house or in demo mode.
    static func climateUnit(_ entityId: String) -> ClimateUnit? {
        guard entityId.hasPrefix("climate.") else { return nil }
        return HouseConfig.climateUnits.first { $0.entityId == entityId || $0.demoEntityId == entityId }
    }

    /// What changed between two readings of a unit, as a line: switched on or off, or a new target.
    /// Nil for a change of the room's temperature, and for a controller coming back.
    static func climateItem(_ unit: ClimateUnit, from old: ClimateReading, to new: ClimateReading, date: Date) -> ActivityItem? {
        guard old.isConnected, new.isConnected else { return nil }
        let entityId = unit.demoEntityId
        if old.mode != new.mode {
            return ActivityItem(id: "\(entityId)@\(date.timeIntervalSince1970)", date: date, kind: .climate,
                                title: new.mode == .off ? "\(unit.name) turned off" : "\(unit.name) switched to \(new.mode.title)",
                                detail: nil, systemImage: climateImage(new.mode))
        }
        guard new.isOn, let target = new.target, old.target != target else { return nil }
        return ActivityItem(id: "\(entityId)#target@\(date.timeIntervalSince1970)", date: date, kind: .climate,
                            title: "\(unit.name) set to \(target)°", detail: nil, systemImage: ActivityKind.climate.systemImage)
    }

    private static func climateImage(_ mode: ClimateMode) -> String {
        switch mode {
        case .off: "power"
        case .heat: "flame"
        case .cool: "snowflake"
        case .other: ActivityKind.climate.systemImage
        }
    }

    /// History from Home Assistant (`history/history_during_period`) as lines, for each unit.
    static func climateItems(fromHistory history: [String: [[String: Any]]]) -> [ActivityItem] {
        var items: [ActivityItem] = []
        for (entityId, rows) in history {
            guard let unit = climateUnit(entityId) else { continue }
            var last: ClimateReading?
            for row in rows {
                guard let state = row["s"] as? String, let when = (row["lu"] ?? row["lc"]) as? Double else { continue }
                let reading = ClimateReading(EntityState(entityId: entityId, state: state, attributes: row["a"] as? [String: Any] ?? [:]))
                guard reading.isConnected else { continue }
                if let last, let item = climateItem(unit, from: last, to: reading, date: Date(timeIntervalSince1970: when)) {
                    items.append(item)
                }
                last = reading
            }
        }
        return foldingClimate(items)
    }

    /// How close together units change when the house is switched, and how long a run of taps on a
    /// thermostat can last.
    static let houseSwitchSpan: TimeInterval = 15, targetSpan: TimeInterval = 120

    /// Fewer lines for the climate: units switched the same way together are one line ("House switched
    /// to Heat"), a run of target changes on one unit is its last, and a target that came with a switch
    /// is left out. Every other line is kept. Newest first.
    static func foldingClimate(_ items: [ActivityItem]) -> [ActivityItem] {
        let climate = items.filter { $0.kind == .climate }.sorted { $0.date < $1.date }
        guard climate.count > 1 else { return items }
        func isTarget(_ item: ActivityItem) -> Bool { item.id.contains("#target@") }
        func entity(_ item: ActivityItem) -> String { String(item.id.prefix { $0 != "@" && $0 != "#" }) }
        func names(_ item: ActivityItem) -> [String] {
            if item.id.hasPrefix(houseClimateId) { return item.detail?.components(separatedBy: ", ") ?? [] }
            return climateUnit(entity(item)).map { [$0.name] } ?? []
        }

        var switches: [ActivityItem] = []
        for item in climate where !isTarget(item) {
            if let index = switches.lastIndex(where: { $0.systemImage == item.systemImage && item.date.timeIntervalSince($0.date) <= houseSwitchSpan }),
               item.systemImage != ActivityKind.climate.systemImage, !names(switches[index]).contains(where: names(item).contains) {
                let first = switches[index]
                let title = switch item.systemImage {
                case "flame": "House switched to Heat"
                case "snowflake": "House switched to Cool"
                default: "Heating and cooling turned off"
                }
                switches[index] = ActivityItem(id: "\(houseClimateId)@\(first.date.timeIntervalSince1970)", date: first.date, kind: .climate,
                                               title: title, detail: (names(first) + names(item)).joined(separator: ", "),
                                               systemImage: item.systemImage)
            } else {
                switches.append(item)
            }
        }
        let targets = climate.filter(isTarget)
        let kept = targets.filter { item in
            let name = names(item)
            let superseded = targets.contains {
                entity($0) == entity(item) && $0.date > item.date && $0.date.timeIntervalSince(item.date) <= targetSpan
            }
            let cameWithSwitch = switches.contains {
                abs($0.date.timeIntervalSince(item.date)) <= houseSwitchSpan && names($0).contains(where: name.contains)
            }
            return !superseded && !cameWithSwitch
        }
        return (items.filter { $0.kind != .climate } + switches + kept).sorted { $0.date > $1.date }
    }

    private static let houseClimateId = "climate.house"

    /// The lines for a cat's visit and a clean cycle, which the Litter-Robot screen counts.
    static let catVisitTitle = "Cat used the litter box"
    static let cleanCycleTitle = "Clean cycle started"

    /// The Yale lock reports who or what worked it a few seconds after the lock itself changes.
    /// This matches each lock line with that report and puts it on the second line.
    static func attachOperators(_ operators: [(date: Date, name: String)], to items: inout [ActivityItem]) {
        for index in items.indices where items[index].systemImage.hasPrefix("lock") {
            let lockTime = items[index].date
            let isLocked = items[index].systemImage == "lock.fill"
            let match = operators
                .filter { $0.date.timeIntervalSince(lockTime) > -3 && $0.date.timeIntervalSince(lockTime) < 15 }
                .filter { !contradicts($0.name, locked: isLocked) }
                .min { abs($0.date.timeIntervalSince(lockTime)) < abs($1.date.timeIntervalSince(lockTime)) }
            if let match { items[index].detail = operatorDetail(match.name) }
        }
    }

    /// The lock sometimes sends a stale report just before the right one (a "Manual Unlock" a moment
    /// before the "Auto Lock" that actually locked it). A report that says the opposite of what
    /// happened is never used.
    static func contradicts(_ operatorName: String, locked: Bool) -> Bool {
        let name = operatorName.lowercased()
        let saysUnlock = name.contains("unlock")
        let saysLock = name.contains("lock") && !saysUnlock
        return locked ? saysUnlock : saysLock
    }

    /// "Auto Lock" stays as it is; a person's name becomes "by Robin Hale".
    static func operatorDetail(_ name: String) -> String? {
        guard !["unknown", "unavailable", ""].contains(name) else { return nil }
        let isMethod = name.localizedCaseInsensitiveContains("lock") || name.localizedCaseInsensitiveContains("keypad")
        return isMethod ? name : "by \(name)"
    }

    private static func roomName(_ roomId: String) -> String {
        HouseLayout.room(id: roomId)?.0.name ?? roomId
    }
}
