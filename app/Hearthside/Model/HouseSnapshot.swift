import Foundation

/// What the widgets show: the front door, who is home and where, and the shades, as last read.
/// The app writes one whenever the house changes while it is open; the widget extension reads its own
/// from Home Assistant when iOS lets it refresh (see `SharedStore`).
struct HouseSnapshot: Codable, Equatable {
    struct PersonPlace: Codable, Equatable, Identifiable {
        /// The person entity's id, as in `HouseConfig.people`.
        let id: String
        let name: String
        var isHome: Bool
        var roomId: String? = nil
        var floorId: String? = nil

        /// "Office", "Third Floor", "Home" or "Away".
        var placeText: String {
            guard isHome else { return "Away" }
            if let roomId, let room = HouseLayout.room(id: roomId)?.0 { return room.name }
            if let floorId, let floor = HouseLayout.floors.first(where: { $0.id == floorId }) { return floor.name }
            return "Home"
        }
    }

    /// One room's shades in a few words.
    struct RoomShades: Codable, Equatable, Identifiable {
        /// The room's id.
        let id: String
        let room: String
        /// "Both open", "All closed", "Left 65% · Right closing".
        let summary: String
        let anyOpen: Bool
    }

    /// The lock's Home Assistant state ("locked", "unlocked" and so on), or nil with no reading.
    var lock: String?
    /// True when the front door is open, false when closed, nil when its sensor has no reading.
    var doorIsOpen: Bool?
    var people: [PersonPlace]
    var shades: [RoomShades]
    var shadesOpen: Int
    var shadesTotal: Int
    /// When the house was read.
    var readAt: Date
    var isDemo = false
    /// When the doorbell last rang, from its event entity.
    var lastRing: Date? = nil
    /// The alarm. Nil only in a snapshot kept by a build from before the widgets showed it.
    var alarm: AlarmGlance? = nil

    var door: DoorDisplay { DoorDisplay(lock: LockState(lock), isOpen: doorIsOpen) }
    var alarmDisplay: AlarmDisplay { AlarmDisplay(alarm) }

    var peopleHome: Int { people.filter(\.isHome).count }

    /// "2 of 2", beside "Who's home" on the small widget.
    var homeCount: String { "\(peopleHome) of \(people.count)" }

    /// The line under the lock's state on the small Front Door widget, which has room for only a few
    /// words: "Rang 4:05 pm" when the bell rang in the last day and the door is shut, otherwise
    /// whether it is shut ("Closed", "Open", "No sensor"). A door standing open always says so.
    func doorLine(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard doorIsOpen != true, let lastRing, lastRing <= now, now.timeIntervalSince(lastRing) < 24 * 60 * 60 else {
            return door.doorTitle
        }
        return "Rang " + Self.timeText(lastRing, now: now, calendar: calendar, locale: locale)
    }

    /// "2 of 7 open", as the Shades heading in the app has it.
    var shadesNote: String { "\(shadesOpen) of \(shadesTotal) open" }

    /// The people in a room, and those known to be on a floor but not in which room.
    func people(inRoom roomId: String) -> [PersonPlace] { people.filter { $0.isHome && $0.roomId == roomId } }
    func people(onFloor floorId: String) -> [PersonPlace] { people.filter { $0.isHome && $0.floorId == floorId } }

    /// The same house, ignoring when it was read: what decides whether the widgets need redrawing.
    func hasSameHouse(as other: HouseSnapshot) -> Bool {
        var a = self, b = other
        a.readAt = .distantPast
        b.readAt = .distantPast
        return a == b
    }
}

extension HouseSnapshot {
    /// Reads a snapshot from entity states. The app passes `people` as it has placed them (see
    /// `HomeStore`); the widget extension leaves them out, and each person is placed from this one
    /// reading instead (see `placePeople`).
    static func make(state: (String) -> EntityState?, people: [PersonPlace]? = nil,
                     now: Date = .now, isDemo: Bool = false, armingMode: AlarmMode? = nil) -> HouseSnapshot {
        let lock = Readings.reading(HouseConfig.frontDoor, state: state)?.state
        let door: Bool? = switch HouseConfig.doorContacts["front_door"].flatMap({ Readings.reading($0, state: state)?.state }) {
        case "on": true
        case "off": false
        default: nil
        }
        let readings = HouseConfig.shades.map { (shade: $0, reading: ShadeReading(state($0.id))) }
        // The rooms with shades, in the order the app lists them.
        var roomIds: [String] = []
        for shade in HouseConfig.shades where !roomIds.contains(shade.room) { roomIds.append(shade.room) }
        let rooms = roomIds.map { roomId in
            let inRoom = readings.filter { $0.shade.room == roomId }
            return RoomShades(id: roomId, room: HouseLayout.room(id: roomId)?.0.name ?? roomId,
                              summary: ShadeRules.roomSummary(inRoom), anyOpen: inRoom.contains { $0.reading.isOpen })
        }
        return HouseSnapshot(lock: ["unknown", "unavailable"].contains(lock ?? "") ? nil : lock, doorIsOpen: door,
                             people: people ?? placePeople(state: state), shades: rooms,
                             shadesOpen: readings.filter(\.reading.isOpen).count, shadesTotal: readings.count,
                             readAt: now, isDemo: isDemo,
                             // An event entity's state is the time of its last event.
                             lastRing: state(HouseConfig.doorbell).flatMap { ISO8601DateFormatter.haDate($0.state) },
                             alarm: AlarmGlance.make(state: state, armingMode: armingMode))
    }

    /// A widget reading Home Assistant itself sees only "arming". While that lasts it keeps the mode
    /// the reading before it knew, so the widget goes on saying "Arming Away".
    mutating func keepArmingMode(from earlier: HouseSnapshot?) {
        guard alarm?.status == .arming, alarm?.armingMode == nil, earlier?.alarm?.status == .arming else { return }
        alarm?.armingMode = earlier?.alarm?.armingMode
    }

    /// Everyone's place, as Home Assistant's presence integration works it out (see `Presence`): the same
    /// people and rooms the app shows.
    static func placePeople(state: (String) -> EntityState?) -> [PersonPlace] {
        HouseConfig.people.map { person in
            let presence = Presence.person(person, state: state)
            return PersonPlace(id: person.id, name: person.name, isHome: presence.isHome,
                               roomId: presence.placement?.roomId, floorId: presence.placement?.floorId)
        }
    }

    static func isHome(_ person: Person, state: (String) -> EntityState?) -> Bool {
        Presence.person(person, state: state).isHome
    }

    /// The entity states in Home Assistant's reply to `GET /api/states`, by entity id.
    static func states(fromJSON data: Data) -> [String: EntityState]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return Dictionary(list.compactMap(EntityState.init(json:)).map { ($0.entityId, $0) }, uniquingKeysWith: { _, new in new })
    }

    /// When something was read or taken, as a widget says it: "6:45 pm" today, "Mon 6:45 pm" within
    /// the last week, "Dec 1" before that.
    static func timeText(_ date: Date, now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        // "6:45 PM" reads as "6:45 pm" in the designs.
        let clock = date.formatted(time).lowercased()
        if calendar.isDate(date, inSameDayAs: now) { return clock }
        let day = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if now.timeIntervalSince(date) < 6 * 24 * 60 * 60, date < now {
            return date.formatted(day.weekday(.abbreviated)) + " " + clock
        }
        return date.formatted(day.month(.abbreviated).day())
    }

    /// Made-up data for the widget gallery and for a widget added before the app has ever run.
    static func sample(now: Date = .now) -> HouseSnapshot {
        HouseSnapshot(lock: "locked", doorIsOpen: false,
                      people: [PersonPlace(id: "person.robin_hale", name: "Robin", isHome: true, roomId: "office", floorId: "top"),
                               PersonPlace(id: "person.morgan", name: "Morgan", isHome: true, roomId: "kitchen", floorId: "parlor")],
                      shades: [RoomShades(id: "guest_bedroom", room: "Guest Bedroom", summary: "Both closed", anyOpen: false),
                               RoomShades(id: "primary_bedroom", room: "Primary Bedroom", summary: "All closed", anyOpen: false),
                               RoomShades(id: "office", room: "Office", summary: "Both open", anyOpen: true)],
                      shadesOpen: 2, shadesTotal: 7, readAt: now, isDemo: true,
                      lastRing: now.addingTimeInterval(-34 * 60), alarm: .sample)
    }
}

/// How a widget shows the front door, by the Security screen's rules: green only when it is locked
/// and shut, red when it is unlocked, jammed or standing open, and the button unlocks a locked door
/// and locks any other, which a door standing open cannot do.
struct DoorDisplay: Equatable {
    enum Tone: Equatable { case good, alarm, quiet }
    enum Action: Equatable {
        /// Opens the app, which asks for Face ID before it unlocks.
        case unlock
        /// Locks from the widget itself. Not while the door is open, or with no reading from the lock.
        case lock(isEnabled: Bool)
    }

    let lock: LockState
    let isOpen: Bool?

    /// "Locked", "Unlocked", "Locking…", "Jammed", or "No reading" when the lock is out of reach.
    var title: String { lock == .unknown ? "No reading" : lock.title }

    var tone: Tone {
        switch lock {
        case .locked: .good
        case .unlocked, .jammed: .alarm
        case .locking, .unlocking, .unknown: .quiet
        }
    }

    /// "Closed", "Open", or "No sensor" when the door's sensor has no reading.
    var doorTitle: String {
        switch isOpen {
        case true?: "Open"
        case false?: "Closed"
        case nil: "No sensor"
        }
    }

    var doorTone: Tone {
        switch isOpen {
        case true?: .alarm
        case false?: .good
        case nil: .quiet
        }
    }

    /// The whole door in one tone, for the lock badge: good only when it is locked and not open.
    var overallTone: Tone {
        if isOpen == true { return .alarm }
        return tone
    }

    var action: Action {
        lock == .locked ? .unlock : .lock(isEnabled: isOpen != true && lock == .unlocked)
    }

    /// The button on a small widget, if any. Small widgets also show on HomeView and in CarPlay, away
    /// from the phone, so they offer only what runs by itself: Lock, while it can. Unlock needs Face ID
    /// on the phone, so a small widget never offers it, and shows no button rather than one that does nothing.
    var smallWidgetAction: Action? {
        action == .lock(isEnabled: true) ? action : nil
    }

    /// True while the lock is on its way to locked or unlocked, when a widget should look again soon.
    var isChanging: Bool { lock == .locking || lock == .unlocking }
}

/// When a widget looks at the house again, and when what it shows has gone too old to stand for the
/// house as it is now.
enum WidgetSchedule {
    /// How often a widget asks iOS to let it read the house again. iOS allows a widget some 40 to 70
    /// readings a day, so this is about as often as it will ever get.
    static let refreshEvery: TimeInterval = 15 * 60
    /// How soon it looks again while the lock is on its way to locked or unlocked.
    static let whileChanging: TimeInterval = 20
    /// How soon it looks again while the alarm is arming, in its entry delay, or turning off.
    static let whileAlarmChanging: TimeInterval = 30
    /// A reading older than this is shown in grey with its time in amber: the door may have changed since.
    static let staleAfter: TimeInterval = 45 * 60
    /// A reading the app shared this recently is used as it is, without asking Home Assistant again.
    static let sharedIsFresh: TimeInterval = 20

    static func nextRefresh(after now: Date, door: DoorDisplay?, alarm: AlarmDisplay? = nil) -> Date {
        if door?.isChanging == true { return now.addingTimeInterval(whileChanging) }
        return now.addingTimeInterval(alarm?.isChanging == true ? whileAlarmChanging : refreshEvery)
    }

    static func isStale(readAt: Date, now: Date) -> Bool {
        now.timeIntervalSince(readAt) >= staleAfter
    }

    /// When a reading taken at `readAt` turns stale, if that is still to come.
    static func turnsStale(readAt: Date, now: Date) -> Date? {
        let date = readAt.addingTimeInterval(staleAfter)
        return date > now ? date : nil
    }
}
