import Foundation
import Testing
@testable import SherwaniManor

/// The app's reading of Home Assistant's presence integration (homeassistant/ in this repo), whose own
/// rules are tested there.
@Suite("Who's home, from Home Assistant")
struct PresenceTests {
    private let robin = HouseConfig.people[0]
    private let morgan = HouseConfig.people[1]
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func house(_ entries: [String: String], attributes: [String: [String: Any]] = [:]) -> (String) -> EntityState? {
        let states = Dictionary(uniqueKeysWithValues: entries.map {
            ($0.key, EntityState(entityId: $0.key, state: $0.value, attributes: attributes[$0.key] ?? [:], lastChanged: t0))
        })
        return { states[$0] }
    }

    @Test func entityIdsFollowThePersonsKey() {
        #expect(robin.homeSensor == "binary_sensor.robin_home")
        #expect(robin.placeSensor == "sensor.robin_place")
        #expect(morgan.homeSensor == "binary_sensor.morgan_home")
    }

    @Test func readsHomeRoomAndSince() throws {
        // Home Assistant writes times with microseconds.
        let state = house([robin.homeSensor: "on", robin.placeSensor: "office"], attributes: [
            robin.homeSensor: ["since": "2027-01-15T08:00:00.123456+00:00", "by_door": true],
            robin.placeSensor: ["floor_id": "top", "room_since": "2027-01-15T08:05:00.5+00:00", "source": "bluetooth"],
        ])
        let p = Presence.person(robin, state: state)
        #expect(p.isHome)
        #expect(p.byDoor)
        #expect(p.placement == .room("office"))
        let since = try #require(p.since)
        #expect(abs(since.timeIntervalSince1970 - 1_800_000_000.123) < 0.01)
        #expect(p.roomSince.map { abs($0.timeIntervalSince1970 - 1_800_000_300.5) < 0.01 } == true)
        #expect(Presence.isRunning(state: house([robin.homeSensor: "on", morgan.homeSensor: "off"])))
    }

    @Test func awayHasNoPlaceAndSaysWhenTheyLeft() {
        let state = house([robin.homeSensor: "off", robin.placeSensor: "away"],
                          attributes: [robin.homeSensor: ["since": "2027-01-15T08:00:00+00:00"]])
        let p = Presence.person(robin, state: state)
        #expect(!p.isHome)
        #expect(p.placement == nil)
        #expect(p.since == t0)
    }

    @Test func aPlaceThatIsntARoomIsTheFloorOrJustHome() {
        func place(_ value: String, floor: String?) -> Placement {
            Presence.placement(from: EntityState(entityId: robin.placeSensor, state: value,
                                                 attributes: floor.map { ["floor_id": $0] } ?? [:]))
        }
        #expect(place("home", floor: "bedroom") == .floor("bedroom"))
        #expect(place("home", floor: nil) == .home)
        #expect(place("garage", floor: "basement") == .home)
        #expect(place("primary_bedroom", floor: "bedroom").text == "Primary Bedroom · Second Floor")
    }

    @Test func withoutTheIntegrationBluetoothDecidesAndNoRoomIsGiven() {
        let phone = robin.devices[0], watch = robin.devices[1]
        #expect(!Presence.isRunning(state: house([phone.tracker: "home"])))
        let heard = Presence.person(robin, state: house([phone.tracker: "not_home", watch.tracker: "home",
                                                         robin.id: "not_home"]))
        #expect(heard.isHome && heard.placement == .home)
        // The GPS stuck on home doesn't count while Bluetooth has a reading.
        #expect(!Presence.person(robin, state: house([phone.tracker: "not_home", watch.tracker: "not_home",
                                                      robin.id: "home"])).isHome)
        // With no tracker reading at all, the person entity decides.
        #expect(Presence.person(robin, state: house([phone.tracker: "unavailable", robin.id: "home"])).isHome)
        #expect(!Presence.person(robin, state: house([:])).isHome)
        // An unavailable integration counts as missing.
        #expect(Presence.person(robin, state: house([robin.homeSensor: "unavailable", phone.tracker: "home"])).isHome)
    }

    @Test func readsEveryoneElse() {
        let state = house([HouseConfig.othersHome: "3"], attributes: [HouseConfig.othersHome: [
            "rooms": ["kitchen", "office", "garage"], "guests": ["Cleaner"],
            "guest_since": ["Cleaner": "2027-01-15T08:00:00+00:00"],
        ]])
        let others = Presence.others(state: state)
        #expect(others?.rooms == ["kitchen", "office"])   // rooms the app doesn't know are left out
        #expect(others?.guests == [OthersHome.Guest(name: "Cleaner", since: t0)])
        #expect(Presence.others(state: house([:])) == nil)
        #expect(Presence.others(state: house([HouseConfig.othersHome: "unavailable"])) == nil)
    }

    @Test func theLineOnHome() throws {
        let time: (Date) -> String = { _ in "9:02 AM" }
        #expect(Presence.othersLine(.none, time: time) == nil)
        #expect(Presence.othersLine(OthersHome(rooms: ["kitchen"], guests: []), time: time) == "Someone else in the Kitchen")
        #expect(Presence.othersLine(OthersHome(rooms: ["kitchen", "office", "playroom"], guests: []), time: time)
                == "Someone else in the Kitchen, Office and Playroom")
        #expect(Presence.othersLine(OthersHome(rooms: [], guests: [.init(name: "Cleaner", since: t0)]), time: time)
                == "Cleaner home since 9:02 AM")
        #expect(Presence.othersLine(OthersHome(rooms: ["kitchen", "office"], guests: [.init(name: "Babysitter", since: nil)]),
                                    time: time) == "Someone else in the Kitchen and Office · Babysitter home")
    }

    @Test func activitySaysWhoArrivedAndLeft() {
        let now = Date()
        #expect(ActivityFeed.item(entityId: robin.homeSensor, state: "on", date: now)?.title == "Robin arrived home")
        #expect(ActivityFeed.item(entityId: morgan.homeSensor, state: "off", date: now)?.title == "Morgan left home")
        #expect(ActivityFeed.item(entityId: morgan.homeSensor, state: "unavailable", date: now) == nil)
        #expect(ActivityFeed.entityIds.contains(robin.homeSensor))
        #expect(!ActivityFeed.entityIds.contains(robin.id))
    }
}
