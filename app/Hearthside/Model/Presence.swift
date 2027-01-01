import Foundation

/// Where a person who is home is: in a room, somewhere on a floor, or just home.
struct Placement: Equatable, Hashable {
    var floorId: String?
    var roomId: String?

    /// Home, but nobody can say where.
    static let home = Placement(floorId: nil, roomId: nil)
    static func room(_ id: String) -> Placement { Placement(floorId: HouseLayout.room(id: id)?.1.id, roomId: id) }
    static func floor(_ id: String) -> Placement { Placement(floorId: id, roomId: nil) }

    var room: Room? { roomId.flatMap { HouseLayout.room(id: $0)?.0 } }
    var floor: Floor? { HouseLayout.floors.first { $0.id == floorId } }

    /// "Office · Third Floor", "Third Floor" or "Home".
    var text: String {
        if let room, let floor { return "\(room.name) · \(floor.name)" }
        if let floor { return floor.name }
        return "Home"
    }
}

/// A person's home or away, and where they are, as the app shows them.
struct PersonPresence: Equatable {
    var isHome: Bool
    /// When they got home, or when they left.
    var since: Date?
    /// Whether they got home through the front door.
    var byDoor = false
    /// Where they are; nil while they are away.
    var placement: Placement?
    /// When they got to where they are, when known.
    var roomSince: Date?
}

/// Someone at home whom the house can't name: a room a presence sensor sees someone in with nobody
/// tracked placed there, or a guest who opened the front door with their own code.
struct OthersHome: Equatable {
    struct Guest: Equatable {
        let name: String
        let since: Date?
    }

    /// Room ids, in the plan's order.
    var rooms: [String]
    var guests: [Guest]

    static let none = OthersHome(rooms: [], guests: [])
}

/// Reads who is home and where from Home Assistant.
///
/// The rules live in Home Assistant, in the hearthside_presence integration (homeassistant/ in this repo):
/// it follows Bermuda, the presence sensors and the front door, and writes for each person
/// `binary_sensor.<key>_home` (attributes since, by_door) and `sensor.<key>_place` (a room id, "home" or
/// "away"; attributes floor_id, room_since, source), and for everyone else `sensor.others_home`
/// (attributes rooms, guests, guest_since). Changing the rules there needs no new build of the app.
///
/// While those entities are missing, home or away comes from the person's Bermuda trackers (or, with no
/// reading from them, the person entity), with no room, and `isRunning` says so.
enum Presence {
    /// Whether Home Assistant's presence integration has a reading for everyone.
    static func isRunning(state: (String) -> EntityState?) -> Bool {
        HouseConfig.people.allSatisfy { ["on", "off"].contains(state($0.homeSensor)?.state ?? "") }
    }

    static func person(_ person: Person, state: (String) -> EntityState?) -> PersonPresence {
        if let home = state(person.homeSensor), ["on", "off"].contains(home.state) {
            let since = date(home.attributes["since"])
            guard home.state == "on" else { return PersonPresence(isHome: false, since: since) }
            let place = state(person.placeSensor)
            return PersonPresence(isHome: true, since: since, byDoor: home.attributes["by_door"] as? Bool ?? false,
                                  placement: placement(from: place), roomSince: date(place?.attributes["room_since"]))
        }
        let (home, changed) = trackedHome(person, state: state)
        return PersonPresence(isHome: home, since: changed, placement: home ? .home : nil)
    }

    /// A place sensor's reading: a room of the plan, else its floor, else just home.
    static func placement(from place: EntityState?) -> Placement {
        guard let place else { return .home }
        if HouseLayout.room(id: place.state) != nil { return .room(place.state) }
        if let floor = place.attributes["floor_id"] as? String, HouseLayout.floors.contains(where: { $0.id == floor }) {
            return .floor(floor)
        }
        return .home
    }

    /// The fallback: home while a proxy hears one of their devices; the person entity only when none of
    /// their trackers has a reading. And when that last changed.
    static func trackedHome(_ person: Person, state: (String) -> EntityState?) -> (Bool, Date?) {
        let trackers = person.devices.compactMap { state($0.tracker) }
            .filter { !["unknown", "unavailable"].contains($0.state) }
        guard !trackers.isEmpty else {
            guard let entity = state(person.id), !["unknown", "unavailable"].contains(entity.state) else { return (false, nil) }
            return (entity.state == "home", entity.lastChanged)
        }
        let heard = trackers.filter { $0.state == "home" }
        if !heard.isEmpty { return (true, heard.compactMap(\.lastChanged).min()) }
        return (false, trackers.compactMap(\.lastChanged).max())
    }

    /// Everyone else home, from `sensor.others_home`; nil while it is missing.
    static func others(state: (String) -> EntityState?) -> OthersHome? {
        guard let entity = state(HouseConfig.othersHome), !["unknown", "unavailable"].contains(entity.state) else {
            return nil
        }
        let rooms = (entity.attributes["rooms"] as? [String] ?? []).filter { HouseLayout.room(id: $0) != nil }
        let since = entity.attributes["guest_since"] as? [String: Any] ?? [:]
        let guests = (entity.attributes["guests"] as? [String] ?? []).map { OthersHome.Guest(name: $0, since: date(since[$0])) }
        return OthersHome(rooms: rooms, guests: guests)
    }

    /// The line on Home about everyone else: "Someone else in the Kitchen", "Cleaner home since 9:02 AM",
    /// joined with " · "; nil when there is nobody.
    static func othersLine(_ others: OthersHome, time: (Date) -> String) -> String? {
        var parts: [String] = []
        let names = others.rooms.compactMap { HouseLayout.room(id: $0)?.0.name }
        if !names.isEmpty { parts.append("Someone else in the " + listed(names)) }
        for guest in others.guests {
            parts.append(guest.since.map { "\(guest.name) home since \(time($0))" } ?? "\(guest.name) home")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Kitchen", "Kitchen and Office", "Kitchen, Office and Playroom".
    static func listed(_ names: [String]) -> String {
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    private static func date(_ value: Any?) -> Date? {
        (value as? String).flatMap(ISO8601DateFormatter.haDate)
    }
}
