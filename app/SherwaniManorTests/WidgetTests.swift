import Foundation
import Testing
import UIKit
@testable import SherwaniManor

// The logic behind the Home Screen widgets: what they read of the house, how the front door shows,
// the links they open the app with, and when they look again.

/// Entity states by id, as a widget gets them from Home Assistant.
private func house(_ entries: [String: String], attributes: [String: [String: Any]] = [:]) -> (String) -> EntityState? {
    let states = Dictionary(uniqueKeysWithValues: entries.map {
        ($0.key, EntityState(entityId: $0.key, state: $0.value, attributes: attributes[$0.key] ?? [:]))
    })
    return { states[$0] }
}

private let contact = "binary_sensor.front_door_door"

@Suite("The front door on a widget")
struct DoorDisplayTests {
    @Test func lockedAndShutIsGreenAndOffersUnlock() {
        let door = DoorDisplay(lock: .locked, isOpen: false)
        #expect(door.title == "Locked")
        #expect(door.tone == .good)
        #expect(door.doorTitle == "Closed")
        #expect(door.doorTone == .good)
        #expect(door.overallTone == .good)
        #expect(door.action == .unlock)
    }

    @Test func unlockedIsRedAndOffersLock() {
        let door = DoorDisplay(lock: .unlocked, isOpen: false)
        #expect(door.title == "Unlocked")
        #expect(door.tone == .alarm)
        #expect(door.overallTone == .alarm)
        #expect(door.action == .lock(isEnabled: true))
    }

    @Test func anOpenDoorCannotBeLocked() {
        let door = DoorDisplay(lock: .unlocked, isOpen: true)
        #expect(door.doorTitle == "Open")
        #expect(door.doorTone == .alarm)
        #expect(door.action == .lock(isEnabled: false))
    }

    @Test func aDoorStandingOpenIsNeverGreen() {
        // The bolt can be thrown with the door open; the lock then says "locked".
        let door = DoorDisplay(lock: .locked, isOpen: true)
        #expect(door.tone == .good)
        #expect(door.overallTone == .alarm)
    }

    @Test func noReadingOffersNothingToPress() {
        let door = DoorDisplay(lock: .unknown, isOpen: nil)
        #expect(door.title == "No reading")
        #expect(door.tone == .quiet)
        #expect(door.doorTitle == "No sensor")
        #expect(door.action == .lock(isEnabled: false))
    }

    @Test("While the bolt is moving there is nothing to press", arguments: [LockState.locking, .unlocking])
    func whileTheBoltMoves(lock: LockState) {
        let door = DoorDisplay(lock: lock, isOpen: false)
        #expect(door.isChanging)
        #expect(door.action == .lock(isEnabled: false))
    }

    @Test func aJammedLockIsRed() {
        #expect(DoorDisplay(lock: .jammed, isOpen: false).tone == .alarm)
    }
}

@Suite("Reading the house for a widget")
struct HouseSnapshotTests {
    @Test func readsTheDoorAndItsLock() {
        let snapshot = HouseSnapshot.make(state: house([HouseConfig.frontDoor: "locked", contact: "off"]))
        #expect(snapshot.lock == "locked")
        #expect(snapshot.doorIsOpen == false)
        #expect(snapshot.door == DoorDisplay(lock: .locked, isOpen: false))
    }

    @Test func anOpenDoor() {
        let snapshot = HouseSnapshot.make(state: house([HouseConfig.frontDoor: "unlocked", contact: "on"]))
        #expect(snapshot.doorIsOpen == true)
        #expect(snapshot.door.action == .lock(isEnabled: false))
    }

    @Test("A lock that is out of reach has no reading", arguments: ["unknown", "unavailable"])
    func lockOutOfReach(state: String) {
        let snapshot = HouseSnapshot.make(state: house([HouseConfig.frontDoor: state]))
        #expect(snapshot.lock == nil)
        #expect(snapshot.doorIsOpen == nil)
        #expect(snapshot.door.title == "No reading")
    }

    @Test func countsTheShadesAndSumsUpEachRoom() {
        // Both Office shades up, everything else down.
        var entries: [String: String] = [:]
        for shade in HouseConfig.shades { entries[shade.id] = shade.room == "office" ? "open" : "closed" }
        let snapshot = HouseSnapshot.make(state: house(entries))
        #expect(snapshot.shadesNote == "2 of 7 open")
        #expect(snapshot.shades.map(\.id) == ["guest_bedroom", "primary_bedroom", "office"])
        #expect(snapshot.shades.map(\.room) == ["Guest Bedroom", "Primary Bedroom", "Office"])
        #expect(snapshot.shades.map(\.summary) == ["Both closed", "All closed", "Both open"])
        #expect(snapshot.shades.map(\.anyOpen) == [false, false, true])
    }

    @Test func aShadePartWayCountsAsOpen() throws {
        let shade = try #require(HouseConfig.shades.first)
        let snapshot = HouseSnapshot.make(state: house([shade.id: "open"], attributes: [shade.id: ["current_position": 65]]))
        #expect(snapshot.shadesOpen == 1)
        #expect(snapshot.shades.first?.anyOpen == true)
    }

    @Test func theAppsOwnPlacesAreKept() {
        let places = [HouseSnapshot.PersonPlace(id: "person.morgan", name: "Morgan", isHome: true, roomId: "kitchen", floorId: "parlor")]
        let snapshot = HouseSnapshot.make(state: house([:]), people: places)
        #expect(snapshot.people == places)
        #expect(snapshot.people(inRoom: "kitchen").map(\.name) == ["Morgan"])
        #expect(snapshot.people(onFloor: "parlor").map(\.name) == ["Morgan"])
        #expect(snapshot.people(onFloor: "top").isEmpty)
    }

    @Test func onlyTheHouseDecidesWhetherToRedraw() {
        let early = HouseSnapshot.sample(now: Date(timeIntervalSince1970: 0))
        var late = HouseSnapshot.sample(now: Date(timeIntervalSince1970: 600))
        // The sample's bell rang a while before it was read: the same ring for both readings.
        late.lastRing = early.lastRing
        #expect(early != late)
        #expect(early.hasSameHouse(as: late))
        late.lock = "unlocked"
        #expect(!early.hasSameHouse(as: late))
    }

    @Test func survivesBeingSavedAndLoaded() throws {
        let snapshot = HouseSnapshot.sample(now: Date(timeIntervalSince1970: 1_700_000_000))
        let copy = try JSONDecoder().decode(HouseSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(copy == snapshot)
    }

    @Test func readsHomeAssistantsListOfStates() throws {
        let json = #"[{"entity_id": "lock.front_door", "state": "locked", "attributes": {"friendly_name": "Front Door"}}, {"state": "no id"}]"#
        let states = try #require(HouseSnapshot.states(fromJSON: Data(json.utf8)))
        #expect(states.count == 1)
        #expect(states["lock.front_door"]?.state == "locked")
        #expect(HouseSnapshot.states(fromJSON: Data(#"{"message": "401: Unauthorized"}"#.utf8)) == nil)
    }

    @Test func theSampleMatchesTheDesigns() {
        let sample = HouseSnapshot.sample()
        #expect(sample.isDemo)
        #expect(sample.door.action == .unlock)
        #expect(sample.shadesNote == "2 of 7 open")
        #expect(sample.people.map(\.placeText) == ["Office", "Kitchen"])
        #expect(sample.peopleHome == 2)
    }
}

@Suite("The small widgets, for HomeView and CarPlay")
struct SmallWidgetTests {
    private static let locks: [LockState] = [.locked, .unlocked, .locking, .unlocking, .jammed, .unknown]

    @Test("A small widget never offers Unlock", arguments: locks)
    func neverOffersUnlock(lock: LockState) {
        for isOpen in [true, false, nil] as [Bool?] {
            let door = DoorDisplay(lock: lock, isOpen: isOpen)
            #expect(door.smallWidgetAction != .unlock)
        }
    }

    @Test func offersLockOnlyWhileItCanRun() {
        #expect(DoorDisplay(lock: .unlocked, isOpen: false).smallWidgetAction == .lock(isEnabled: true))
        #expect(DoorDisplay(lock: .unlocked, isOpen: true).smallWidgetAction == nil)
        #expect(DoorDisplay(lock: .locked, isOpen: false).smallWidgetAction == nil)
        #expect(DoorDisplay(lock: .unknown, isOpen: nil).smallWidgetAction == nil)
    }

    @Test func readsWhenTheBellLastRang() throws {
        let rang = try #require(ISO8601DateFormatter.haDate("2026-12-08T21:05:00.123+00:00"))
        let snapshot = HouseSnapshot.make(state: house(["lock.front_door": "locked",
                                                        HouseConfig.doorbell: "2026-12-08T21:05:00.123+00:00"]))
        #expect(snapshot.lastRing == rang)
        #expect(HouseSnapshot.make(state: house([HouseConfig.doorbell: "unknown"])).lastRing == nil)
        #expect(HouseSnapshot.make(state: house([:])).lastRing == nil)
    }

    @Test func theDoorLineSaysWhenTheBellRangToday() {
        let now = Date()
        var snapshot = HouseSnapshot.sample(now: now)
        let rang = now.addingTimeInterval(-25 * 60)
        snapshot.lastRing = rang
        #expect(snapshot.doorLine(now: now) == "Rang " + HouseSnapshot.timeText(rang, now: now))
    }

    @Test func aDoorStandingOpenSaysSoEvenAfterARing() {
        let now = Date()
        var snapshot = HouseSnapshot.sample(now: now)
        snapshot.lastRing = now.addingTimeInterval(-5 * 60)
        snapshot.doorIsOpen = true
        #expect(snapshot.doorLine(now: now) == "Open")
    }

    @Test func theDoorLineLeavesOutARingMoreThanADayAgo() {
        let now = Date()
        var snapshot = HouseSnapshot.sample(now: now)
        snapshot.lastRing = now.addingTimeInterval(-25 * 60 * 60)
        #expect(snapshot.doorLine(now: now) == "Closed")
        snapshot.lastRing = nil
        snapshot.doorIsOpen = true
        #expect(snapshot.doorLine(now: now) == "Open")
    }

    @Test func countsWhoIsHome() {
        var snapshot = HouseSnapshot.sample()
        #expect(snapshot.homeCount == "2 of 2")
        snapshot.people[1].isHome = false
        #expect(snapshot.homeCount == "1 of 2")
        #expect(snapshot.people[1].placeText == "Away")
    }
}

@Suite("Who is where, for the widgets")
struct WidgetPeopleTests {
    private let robin = HouseConfig.people[0]
    private let morgan = HouseConfig.people[1]

    @Test func readsHomeAssistantsPresenceIntegration() {
        let people = HouseSnapshot.placePeople(state: house(
            [robin.homeSensor: "on", robin.placeSensor: "office", morgan.homeSensor: "off", morgan.placeSensor: "away"],
            attributes: [robin.placeSensor: ["floor_id": "top"]]))
        #expect(people.map(\.isHome) == [true, false])
        #expect(people[0].roomId == "office")
        #expect(people[0].floorId == "top")
        #expect(people[0].placeText == "Office")
        #expect(people[1].placeText == "Away")
    }

    @Test func homeOnAFloorWithNoRoom() {
        let people = HouseSnapshot.placePeople(state: house([robin.homeSensor: "on", robin.placeSensor: "home"],
                                                            attributes: [robin.placeSensor: ["floor_id": "top"]]))
        #expect(people[0].roomId == nil)
        #expect(people[0].placeText == "Third Floor")
    }

    @Test func withoutTheIntegrationBluetoothDecidesHomeAndThereIsNoRoom() {
        let phone = robin.devices[0], watch = robin.devices[1]
        #expect(HouseSnapshot.isHome(robin, state: house([robin.id: "unknown", phone.tracker: "home"])))
        #expect(!HouseSnapshot.isHome(robin, state: house([robin.id: "home", phone.tracker: "not_home",
                                                           watch.tracker: "not_home"])))
        let people = HouseSnapshot.placePeople(state: house([phone.tracker: "home", phone.area: "Office",
                                                             phone.floor: "Third Floor"]))
        #expect(people[0].isHome)
        #expect(people[0].placeText == "Home")
    }
}

@Suite("Links from a widget")
struct AppLinkTests {
    private let key = "5F0C6B5E-1D8A-4F0E-9A57-3B0C1A2D4E6F"

    @Test("Every link reads back as itself", arguments: AppLink.allCases)
    func roundTrip(link: AppLink) {
        #expect(AppLink(url: link.url(key: key), key: key) == link)
    }

    @Test func onlyTheUnlockLinkCarriesTheKey() {
        #expect(AppLink.shades.url(key: key).absoluteString == "sherwanimanor://shades")
        #expect(AppLink.frontCamera.url(key: key).absoluteString == "sherwanimanor://camera")
        #expect(AppLink.unlockFrontDoor.url(key: key).absoluteString == "sherwanimanor://unlock?key=\(key)")
    }

    @Test("An unlock link without the widgets' key only opens the front door's screen", arguments: [
        "sherwanimanor://unlock", "sherwanimanor://unlock?key=", "sherwanimanor://unlock?key=guess",
        "sherwanimanor://unlock?other=5F0C6B5E-1D8A-4F0E-9A57-3B0C1A2D4E6F", "SHERWANIMANOR://UNLOCK",
    ])
    func unlockNeedsTheKey(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(AppLink(url: url, key: key) == .frontDoor)
    }

    @Test func anEmptyKeyNeverUnlocks() throws {
        let url = try #require(URL(string: "sherwanimanor://unlock?key="))
        #expect(AppLink(url: url, key: "") == .frontDoor)
    }

    @Test("Other addresses are not links", arguments: ["https://example.com/unlock", "sherwanimanor://garage", "sherwanimanor://", "other://shades"])
    func notALink(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(AppLink(url: url, key: key) == nil)
    }
}

@Suite("When a widget looks again")
struct WidgetScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func everyQuarterOfAnHour() {
        let door = DoorDisplay(lock: .locked, isOpen: false)
        #expect(WidgetSchedule.nextRefresh(after: now, door: door) == now.addingTimeInterval(15 * 60))
        #expect(WidgetSchedule.nextRefresh(after: now, door: nil) == now.addingTimeInterval(15 * 60))
    }

    @Test func soonWhileTheBoltIsMoving() {
        let door = DoorDisplay(lock: .locking, isOpen: false)
        #expect(WidgetSchedule.nextRefresh(after: now, door: door) == now.addingTimeInterval(20))
    }

    @Test func aReadingTurnsStaleAfterThreeQuartersOfAnHour() {
        #expect(!WidgetSchedule.isStale(readAt: now.addingTimeInterval(-44 * 60), now: now))
        #expect(WidgetSchedule.isStale(readAt: now.addingTimeInterval(-45 * 60), now: now))
        #expect(WidgetSchedule.turnsStale(readAt: now, now: now) == now.addingTimeInterval(45 * 60))
        #expect(WidgetSchedule.turnsStale(readAt: now.addingTimeInterval(-60 * 60), now: now) == nil)
    }
}

@Suite("Times on a widget")
struct WidgetTimeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        return calendar
    }
    private let locale = Locale(identifier: "en_US")

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// The time with any kind of space made a plain one: iOS puts a narrow no-break space before "pm".
    private func text(_ date: Date, now: Date) -> String {
        HouseSnapshot.timeText(date, now: now, calendar: calendar, locale: locale)
            .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    @Test func todayIsJustTheTime() {
        #expect(text(date(8, 18, 45), now: date(8, 19, 0)) == "6:45 pm")
    }

    @Test func earlierThisWeekNamesTheDay() {
        #expect(text(date(7, 18, 45), now: date(8, 9, 0)) == "Mon 6:45 pm")
    }

    @Test func longerAgoIsTheDate() {
        #expect(text(date(1, 18, 45), now: date(8, 9, 0)) == "Dec 1")
    }
}

@Suite("Requests to Home Assistant from a widget")
struct HouseAPITests {
    @Test func asksTheSavedAddressWithTheToken() throws {
        let base = try #require(URL(string: "http://homeassistant.test:8123/lovelace/0?x=1"))
        let request = try #require(HouseAPI.request(base: base, path: "/api/states", token: "test-token", timeout: 5))
        #expect(request.url?.absoluteString == "http://homeassistant.test:8123/api/states")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.httpBody == nil)
        #expect(request.timeoutInterval == 5)
    }

    @Test func aServiceCallIsAPostNamingTheEntity() throws {
        let base = try #require(URL(string: "https://example.test"))
        let request = try #require(HouseAPI.request(base: base, path: "/api/services/lock/lock", token: "test-token",
                                                    json: ["entity_id": HouseConfig.frontDoor], timeout: 10))
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
        #expect(json == ["entity_id": "lock.front_door"])
    }

    @Test func anAddressWithNoHostMakesNoRequest() throws {
        let base = try #require(URL(string: "notanaddress"))
        #expect(HouseAPI.request(base: base, path: "/api/states", token: "test-token", timeout: 5) == nil)
    }
}

@Suite("The alarm on a widget")
struct AlarmWidgetTests {
    private let window = "binary_sensor.zone5_office_window"
    private let smoke = "binary_sensor.zone20_second_floor_smoke"

    /// Every alarm sensor quiet, the alarm in `state`, and whatever `more` adds.
    private func glance(_ state: String, _ more: [String: String] = [:], armingMode: AlarmMode? = nil) -> AlarmGlance {
        var entries = Dictionary(uniqueKeysWithValues: HouseConfig.alarmZones.map { ($0.entityId, "off") })
        entries[HouseConfig.alarm] = state
        entries.merge(more) { _, new in new }
        return AlarmGlance.make(state: house(entries), armingMode: armingMode)
    }

    @Test func offWithEverythingClosedArmsFromTheWidget() {
        let alarm = AlarmDisplay(glance("disarmed"))
        #expect(alarm.title == "Disarmed")
        #expect(alarm.subtitle == "9 doors and windows closed")
        #expect(alarm.tone == .off)
        #expect(alarm.action == .arm(inApp: false))
    }

    @Test func withAWindowOpenArmingGoesThroughTheApp() {
        let alarm = AlarmDisplay(glance("disarmed", [window: "on"]))
        #expect(alarm.subtitle == "1 window open")
        #expect(alarm.tone == .warning)
        // The app's arm sheet says what the panel will skip; the widget never arms past an open window.
        #expect(alarm.action == .arm(inApp: true))
    }

    @Test func armingOffersOnlyCancel() {
        let alarm = AlarmDisplay(glance("arming", armingMode: .away))
        #expect(alarm.title == "Arming Away")
        #expect(alarm.action == .cancel)
        #expect(alarm.isChanging)
        #expect(AlarmDisplay(glance("arming")).title == "Arming")
    }

    @Test("Armed, in the entry delay or going off, the only button is Turn Off",
          arguments: ["armed_home", "armed_away", "armed_night", "pending", "triggered"])
    func turnOff(state: String) {
        #expect(AlarmDisplay(glance(state)).action == .turnOff)
    }

    @Test func armedIsGreenAndSaysSinceWhen() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .gmt
        let armed = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 22, minute: 40)) ?? .distantPast
        let alarm = AlarmDisplay(status: .armedHome, changedAt: armed)
        #expect(alarm.title == "Armed Home")
        #expect(alarm.tone == .good)
        let since = alarm.since(now: armed.addingTimeInterval(120), calendar: calendar, locale: Locale(identifier: "en_US"))
        #expect(since?.replacingOccurrences(of: "\u{202F}", with: " ") == "Since 10:40 pm")
        #expect(AlarmDisplay(status: .disarmed, changedAt: armed).since(now: armed) == nil)
        // Beside a button there is room for a few words: the time, or what is watched when there is none.
        #expect(alarm.shortSubtitle(now: armed, calendar: calendar, locale: Locale(identifier: "en_US")).hasPrefix("Since 10:40"))
        #expect(AlarmDisplay(status: .armedAway).shortSubtitle(now: armed) == "Doors, windows, motion")
        #expect(AlarmDisplay(status: .disarmed).shortSubtitle(now: armed) == "All closed")
    }

    @Test func anAlarmSaysWhatSetItOff() {
        let alarm = AlarmDisplay(glance("triggered", [smoke: "on"]))
        #expect(alarm.title == "Alarm")
        #expect(alarm.tone == .alarm)
        #expect(alarm.subtitle.hasPrefix("2nd floor smoke detector"))
        #expect(glance("disarmed", [smoke: "on"]).cause == nil)
    }

    @Test func noReadingOffersNothingToPress() {
        let alarm = AlarmDisplay(glance("unavailable"))
        #expect(alarm.title == "No reading")
        #expect(alarm.action == .none)
        #expect(AlarmDisplay(nil).action == .none)
    }

    @Test func theDetectorsAreCounted() {
        let rows = glance("disarmed", [smoke: "on"]).detectors
        #expect(rows.map(\.title) == ["Smoke", "CO", "Heat"])
        #expect(rows.map(\.summary) == ["1 alarm", "2 clear", "1 clear"])
        #expect(rows.map(\.isSounding) == [true, false, false])
    }

    @Test func theModeBeingArmedIsKeptOnlyWhileArming() {
        #expect(glance("arming", armingMode: .home).armingMode == "home")
        #expect(glance("armed_home", armingMode: .home).armingMode == nil)
        // A widget's own reading does not know the mode: it keeps the one the reading before it had.
        var read = HouseSnapshot.sample()
        read.alarm = glance("arming")
        var earlier = HouseSnapshot.sample()
        earlier.alarm = glance("arming", armingMode: .away)
        read.keepArmingMode(from: earlier)
        #expect(read.alarmDisplay.title == "Arming Away")
        read.alarm = glance("armed_away")
        read.keepArmingMode(from: earlier)
        #expect(read.alarm?.armingMode == nil)
    }

    @Test func everyStateHasARealSymbol() {
        for state in ["disarmed", "arming", "armed_home", "armed_away", "armed_night", "pending", "triggered", "disarming", "unavailable"] {
            let symbol = AlarmDisplay(glance(state)).symbol
            #expect(UIImage(systemName: symbol) != nil, "\(state): \(symbol)")
        }
    }

    @Test func aSnapshotFromBeforeTheAlarmStillReads() throws {
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(HouseSnapshot.sample())) as? [String: Any])
        json.removeValue(forKey: "alarm")
        let old = try JSONDecoder().decode(HouseSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.alarm == nil)
        #expect(old.alarmDisplay.title == "No reading")
    }

    @Test func aWidgetLooksAgainSoonWhileTheAlarmIsChanging() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let door = DoorDisplay(lock: .locked, isOpen: false)
        #expect(WidgetSchedule.nextRefresh(after: now, door: door, alarm: AlarmDisplay(status: .arming)) == now.addingTimeInterval(30))
        #expect(WidgetSchedule.nextRefresh(after: now, door: door, alarm: AlarmDisplay(status: .armedAway)) == now.addingTimeInterval(15 * 60))
    }
}

@Suite("The alarm's links from a widget")
struct AlarmLinkTests {
    private let key = "0B2E6C0E-TEST"

    @Test func turnOffCarriesTheKeyAndArmDoesNot() {
        #expect(AppLink.alarmOff.url(key: key).absoluteString == "sherwanimanor://alarm-off?key=\(key)")
        #expect(AppLink.armHome.url(key: key).absoluteString == "sherwanimanor://arm-home")
        #expect(AppLink.armAway.url(key: key).absoluteString == "sherwanimanor://arm-away")
    }

    @Test("A turn-off link from anywhere else only opens Security",
          arguments: ["sherwanimanor://alarm-off", "sherwanimanor://alarm-off?key=guess", "sherwanimanor://alarm-off?key="])
    func withoutTheKey(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(AppLink(url: url, key: key) == .frontDoor)
        #expect(AppLink(url: url, key: "") == .frontDoor)
    }

    @MainActor @Test func theAppTakesTheRequestToSecurity() throws {
        let router = AppRouter()
        router.open(.alarmOff)
        #expect(router.tab == .security)
        #expect(router.alarmRequest?.kind == .turnOff)
        router.open(.armAway)
        #expect(router.alarmRequest?.kind == .arm(.away))
        // A made-up link never becomes a request.
        router.alarmRequest = nil
        router.open(try #require(URL(string: "sherwanimanor://alarm-off?key=guess")))
        #expect(router.tab == .security)
        #expect(router.alarmRequest == nil)
    }
}
