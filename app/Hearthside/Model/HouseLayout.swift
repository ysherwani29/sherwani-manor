import CoreGraphics

// Floor plan model. The geometry itself is in HouseLayoutData.swift, which is generated from
// design/floorplan/build_floorplan.py so the app always matches the to-scale drawing.
//
// Units are feet. x runs from the stair-side wall (0) to the far wall (24);
// y runs from the rear wall (0) to the street facade (36).

struct Room: Identifiable {
    enum Kind { case room, minor, closet }

    let id: String
    let name: String
    /// Other names Home Assistant or the Aqara app may use for this room.
    var aliases: [String] = []
    var kind: Kind = .room
    let points: [CGPoint]
    /// Anchor for the room's name.
    let label: CGPoint
    /// Where people markers go, clear of the name where the room allows.
    let marker: CGPoint
    /// A shorter or stacked label for the plan; lines are separated by "\n".
    var labelText: String? = nil
    /// Font size for the label when the room is too tight for the usual one.
    var labelSize: CGFloat? = nil
    /// True when the label runs across the house instead of along it.
    var labelIsVertical = false
    /// False for spaces drawn without a name, such as the roof stair.
    var showsLabel = true
    /// False for spaces that are in the plan but left out of the app's room lists (two closets
    /// and the roof stair).
    var isListed = true

    var isMinor: Bool { kind != .room }
}

/// Which way a wall runs. A vertical wall runs along y at x = `at`; a horizontal one along x at y = `at`.
enum WallAxis { case vertical, horizontal }

struct Door {
    /// The jamb the leaf is hung on: the `from` end, the `to` end, or one leaf on each (a pair).
    enum Hinge { case from, to, pair }

    let axis: WallAxis
    let at: CGFloat
    let from: CGFloat
    let to: CGFloat
    let hinge: Hinge
    /// +1 or -1: the side of the wall the leaf opens to.
    let swing: CGFloat
    /// Names the door so a contact sensor and a lock can be tied to it (see HouseConfig).
    var id: String? = nil
    /// Drawn shut, with no swing, unless a sensor reports the door open. Other doors are drawn open.
    var closedByDefault = false
    /// Where the lock icon for this door goes on the plan.
    var badge: CGPoint? = nil
}

struct SlidingDoor {
    /// The end the leaf slides into, or both for a pair.
    enum Pocket { case from, to, pair }

    let axis: WallAxis
    let at: CGFloat
    let from: CGFloat
    let to: CGFloat
    let pocket: Pocket
    /// Names the door, so a sensor can be tied to it later.
    var id: String? = nil
    /// Drawn shut across its opening. Other sliding doors are drawn half open.
    var closedByDefault = false
}

struct CasedOpening {
    let axis: WallAxis
    let at: CGFloat
    let from: CGFloat
    let to: CGFloat
}

struct Fixture {
    enum Kind { case cabinet, island, appliance, roundedBox, ellipse, shower, glass }

    let kind: Kind
    let rect: CGRect
    var label: String? = nil
}

struct Stair {
    let rect: CGRect
    var labels: [String] = []
    /// Winders fill a square at the rear end of the flight.
    var hasWinders = false
    /// The part of an upper flight shown below the cut line.
    var isCut = false
    /// x of the far side of the handrail, when one is drawn.
    var railTo: CGFloat? = nil
}

/// An Aqara FP2 presence sensor. `facing` is in degrees: 0 points at the far wall (+x), 90 at the street (+y).
struct PresenceSensor: Identifiable {
    let id: String
    let name: String
    let at: CGPoint
    let facing: CGFloat
}

struct Floor: Identifiable {
    let id: String
    let name: String
    let rooms: [Room]
    /// Outside walls, partitions and chimneys, already cut at every door, window and opening.
    var masonry: [CGRect] = []
    var fireboxes: [CGRect] = []
    var windows: [CGRect] = []
    var doors: [Door] = []
    var slidingDoors: [SlidingDoor] = []
    var casedOpenings: [CasedOpening] = []
    var fixtures: [Fixture] = []
    var stairs: [Stair] = []
    var sensors: [PresenceSensor] = []
}

enum HouseLayout {
    static let width = HouseLayoutData.width
    static let depth = HouseLayoutData.depth
    static let sideWall = HouseLayoutData.sideWall
    static let endWall = HouseLayoutData.endWall
    static let partition = HouseLayoutData.partition

    static let floors = HouseLayoutData.floors
    static var parlor: Floor { floors[0] }

    /// The rooms the app lists for a floor, in the plan's order.
    static func listedRooms(on floor: Floor) -> [Room] {
        floor.rooms.filter(\.isListed)
    }

    static func room(id: String) -> (Room, Floor)? {
        for floor in floors {
            if let room = floor.rooms.first(where: { $0.id == id }) { return (room, floor) }
        }
        return nil
    }

    /// Match a Bermuda / area sensor value ("Living Room", "living_room", "Master Bedroom") to a room.
    /// Room ids and names win over aliases.
    static func room(matching value: String) -> (Room, Floor)? {
        let v = normalize(value)
        for floor in floors {
            if let room = floor.rooms.first(where: { normalize($0.id) == v || normalize($0.name) == v }) {
                return (room, floor)
            }
        }
        for floor in floors {
            if let room = floor.rooms.first(where: { $0.aliases.contains { normalize($0) == v } }) {
                return (room, floor)
            }
        }
        return nil
    }

    /// Every room a value matches, ids and names before aliases. Some aliases name a room on more
    /// than one floor ("Hall", "Bath"), so this can give more than one.
    static func rooms(matching value: String) -> [(Room, Floor)] {
        let v = normalize(value)
        let named = floors.flatMap { floor in
            floor.rooms.filter { normalize($0.id) == v || normalize($0.name) == v }.map { ($0, floor) }
        }
        let aliased = floors.flatMap { floor in
            floor.rooms.filter { $0.aliases.contains { normalize($0) == v } }.map { ($0, floor) }
        }
        return named + aliased
    }

    /// Home Assistant's names for the floors where they differ from the app's: it calls the Parlor
    /// Floor the "First Floor". The plan's floor data is generated, so the aliases live here.
    static let floorAliases: [String: [String]] = ["parlor": ["First Floor"]]

    /// Match a Bermuda floor value ("First Floor", "Second Floor", "third_floor") to a floor.
    static func floor(matching value: String) -> Floor? {
        let v = normalize(value)
        return floors.first { floor in
            normalize(floor.id) == v || normalize(floor.name) == v
                || (floorAliases[floor.id] ?? []).contains { normalize($0) == v }
        }
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "_" }.joined()
            .split(separator: "_").joined(separator: "_")
    }
}
