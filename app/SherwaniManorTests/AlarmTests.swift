import Foundation
import Testing
import UIKit
@testable import SherwaniManor

// The alarm: reading its state, its sensors, Home Assistant's refusals, and the switches set before
// every arm.

@Suite("The alarm")
struct AlarmTests {
    @Test func readsEveryStateHomeAssistantReports() {
        #expect(AlarmStatus("disarmed") == .disarmed)
        #expect(AlarmStatus("arming") == .arming)
        #expect(AlarmStatus("armed_home") == .armedHome)
        #expect(AlarmStatus("armed_away") == .armedAway)
        #expect(AlarmStatus("armed_night") == .armedNight)
        #expect(AlarmStatus("pending") == .pending)
        #expect(AlarmStatus("triggered") == .triggered)
        #expect(AlarmStatus("unavailable") == .unavailable)
        #expect(AlarmStatus(nil) == .unavailable)
    }

    @Test func onlyHomeAndAwayAreOffered() {
        #expect(AlarmMode.allCases == [.home, .away])
        #expect(AlarmMode.home.service == "alarm_arm_home")
        #expect(AlarmMode.away.service == "alarm_arm_away")
        // Armed for the night at the panel shows, but no mode in the control is chosen.
        #expect(AlarmStatus.armedNight.isArmed)
        #expect(AlarmStatus.armedNight.mode == nil)
    }

    @Test func stoppingNeedsADisarmFromArmingOn() {
        #expect(!AlarmStatus.disarmed.needsDisarm)
        #expect(!AlarmStatus.unavailable.needsDisarm)
        for status in [AlarmStatus.arming, .armedHome, .armedAway, .pending, .triggered] {
            #expect(status.needsDisarm)
        }
    }

    @Test func zonesMatchThePanel() {
        #expect(AlarmRules.zones(.opening).count == 9)
        #expect(AlarmRules.zones(.smoke).count == 3)
        #expect(AlarmRules.zones(.carbonMonoxide).count == 2)
        #expect(AlarmRules.zones(.heat).count == 1)
        #expect(AlarmRules.zones(.water).count == 4)
        #expect(Set(HouseConfig.alarmZones.map(\.entityId)).count == HouseConfig.alarmZones.count)
    }

    @Test func everyRoomIdIsARealRoom() {
        for zone in HouseConfig.alarmZones {
            if let room = zone.room { #expect(HouseLayout.room(id: room) != nil, "\(zone.name): \(room)") }
        }
        let kitchen = HouseConfig.alarmZones.first { $0.entityId == "binary_sensor.zone7_kitchen_right_window" }
        #expect(kitchen?.placeName == "Kitchen")
        let basement = HouseConfig.alarmZones.first { $0.entityId == "binary_sensor.zone8_basement_door" }
        #expect(basement?.placeName == "Basement")
        let upstairs = HouseConfig.alarmZones.first { $0.entityId == "binary_sensor.zone18_upstairs_co" }
        #expect(upstairs?.placeName == nil)
    }

    @Test func openDoorsAndWindowsAreCountedAndNamed() {
        let open = AlarmRules.open { $0 == "binary_sensor.zone7_kitchen_right_window" ? "on" : "off" }
        #expect(open.map(\.name) == ["Kitchen right window"])
        #expect(AlarmRules.openSummary(open) == "1 window is open")
        #expect(AlarmRules.closedSummary(open: open) == "1 window open")
        #expect(AlarmRules.closedSummary(open: []) == "9 doors and windows closed")

        let two = AlarmRules.open { ["binary_sensor.zone4_back_door", "binary_sensor.zone2_guest_bedroom_window"].contains($0) ? "on" : "off" }
        #expect(AlarmRules.openSummary(two) == "1 door and 1 window are open")
    }

    @Test func detectorsSayClearSoundingOrNoReading() {
        let clear = AlarmRules.detectors(.carbonMonoxide) { _ in "off" }
        #expect(clear.summary == "2 clear")
        let sounding = AlarmRules.detectors(.smoke) { $0 == "binary_sensor.zone21_basement_smoke" ? "on" : "off" }
        #expect(sounding.summary == "1 alarm")
        #expect(sounding.sounding.first?.placeName == "Basement")
        let silent = AlarmRules.detectors(.heat) { _ in "unavailable" }
        #expect(silent.summary == "No reading")
        let partly = AlarmRules.detectors(.smoke) { $0 == "binary_sensor.zone20_second_floor_smoke" ? "unavailable" : "off" }
        #expect(partly.summary == "2 clear")
    }

    @Test func homeAssistantsRefusalsBecomeReasons() {
        #expect(AlarmError(message: "Invalid user code.") == .wrongCode)
        #expect(AlarmError(message: "The alarm panel did not respond in time.") == .timeout)
        #expect(AlarmError(message: "Not connected to Home Assistant") == .notConnected)
        #expect(AlarmError(message: "Failed to disarm the partition.") == .refused("Failed to disarm the partition."))
    }

    @Test func everyArmSetsAllFourSwitches() {
        // The integration keeps the switches' last value, so each arm sets every one of them.
        let plain = Dictionary(uniqueKeysWithValues: AlarmRules.armingSwitches(silent: false, noEntryDelay: false, bypass: false).map { ($0.entityId, $0.on) })
        #expect(plain == [HouseConfig.alarmExitSounds: true, HouseConfig.alarmEntryDelay: true,
                          HouseConfig.alarmArmStayInstant: false, HouseConfig.alarmForceArm: false])
        let quick = Dictionary(uniqueKeysWithValues: AlarmRules.armingSwitches(silent: true, noEntryDelay: true, bypass: true).map { ($0.entityId, $0.on) })
        #expect(quick == [HouseConfig.alarmExitSounds: false, HouseConfig.alarmEntryDelay: false,
                          HouseConfig.alarmArmStayInstant: true, HouseConfig.alarmForceArm: true])
    }
}

@Suite("The alarm in Activity")
struct AlarmActivityTests {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    private func line(_ entityId: String, _ state: String, previous: String? = nil) -> ActivityItem? {
        ActivityFeed.item(entityId: entityId, state: state, date: date, previous: previous)
    }

    @Test func activityAsksForTheAlarmAndItsSensors() {
        let ids = ActivityFeed.entityIds
        #expect(ids.contains(HouseConfig.alarm))
        #expect(ids.contains("binary_sensor.zone4_back_door"))
        #expect(ids.contains("binary_sensor.zone20_second_floor_smoke"))
        // The alarm's front door contact is asked for too: it is the door's line while the lock is silent.
        #expect(ids.contains(HouseConfig.alarmFrontDoor))
    }

    @Test func everyAlarmStateHasALine() {
        #expect(line(HouseConfig.alarm, "armed_home", previous: "arming")?.title == "Alarm armed Home")
        #expect(line(HouseConfig.alarm, "armed_away", previous: "arming")?.title == "Alarm armed Away")
        #expect(line(HouseConfig.alarm, "arming", previous: "disarmed")?.title == "Alarm arming")
        #expect(line(HouseConfig.alarm, "disarmed", previous: "armed_away")?.title == "Alarm turned off")
        #expect(line(HouseConfig.alarm, "disarmed", previous: "arming")?.title == "Alarm arming cancelled")
        #expect(line(HouseConfig.alarm, "pending", previous: "armed_away")?.title == "Entry delay started")
        #expect(line(HouseConfig.alarm, "triggered", previous: "pending")?.title == "Alarm went off")
        #expect(line(HouseConfig.alarm, "disarmed")?.kind == .alarm)
    }

    @Test func reloadingTheIntegrationIsNotActivity() {
        #expect(line(HouseConfig.alarm, "disarmed", previous: "unavailable") == nil)
        #expect(line("binary_sensor.zone4_back_door", "off", previous: "unavailable") == nil)
        #expect(line("binary_sensor.zone4_back_door", "unavailable", previous: "off") == nil)
    }

    @Test func sensorsSayWhatHappenedAndWhere() {
        let door = line("binary_sensor.zone4_back_door", "on", previous: "off")
        #expect(door?.title == "Back door opened")
        #expect(door?.detail == "Living Room")
        #expect(line("binary_sensor.zone7_kitchen_right_window", "off", previous: "on")?.title == "Kitchen right window closed")
        #expect(line("binary_sensor.zone20_second_floor_smoke", "on", previous: "off")?.title == "2nd floor smoke detector went off")
        #expect(line("binary_sensor.zone12_kitchen_leak", "on", previous: "off")?.title == "Water detected: Kitchen")
        #expect(line("binary_sensor.zone15_hallway_motion", "on", previous: "off")?.title == "Hallway motion detected")
        // Motion stopping is not worth a line.
        #expect(line("binary_sensor.zone15_hallway_motion", "off", previous: "on") == nil)
        // The alarm's front door contact is the front door's own line, not "Front door opened".
        #expect(line(HouseConfig.alarmFrontDoor, "on", previous: "off")?.title == "Front door opened")
        #expect(line(HouseConfig.alarmFrontDoor, "on", previous: "off")?.detail == nil)
    }

    @Test func everyLineHasARealSymbol() {
        var lines = ["disarmed", "arming", "armed_home", "armed_away", "armed_night", "pending", "triggered"]
            .compactMap { line(HouseConfig.alarm, $0, previous: "armed_home") }
        lines.append(contentsOf: [line(HouseConfig.alarm, "disarmed", previous: "arming")].compactMap { $0 })
        for zone in ActivityFeed.alarmZones {
            lines += [line(zone.entityId, "on", previous: "off"), line(zone.entityId, "off", previous: "on")].compactMap { $0 }
        }
        for item in lines {
            #expect(UIImage(systemName: item.systemImage) != nil, "\(item.title): \(item.systemImage)")
        }
    }

    @Test func turningOffFromTheAppIsNotAnEntryDelay() {
        // Home Assistant passes through "pending" for a moment when it turns the alarm off.
        let events: [[String: Any]] = [
            ["entity_id": HouseConfig.alarm, "state": "armed_home", "when": 1_800_000_000.0],
            ["entity_id": HouseConfig.alarm, "state": "pending", "when": 1_800_000_100.0],
            ["entity_id": HouseConfig.alarm, "state": "disarmed", "when": 1_800_000_100.4],
            // A real entry delay: the door opened, and the alarm was turned off 20 seconds later.
            ["entity_id": HouseConfig.alarm, "state": "armed_away", "when": 1_800_000_200.0],
            ["entity_id": HouseConfig.alarm, "state": "pending", "when": 1_800_000_300.0],
            ["entity_id": HouseConfig.alarm, "state": "disarmed", "when": 1_800_000_320.0],
        ]
        let titles = ActivityFeed.items(fromLogbook: events).items.map(\.title)
        #expect(titles == ["Alarm armed Home", "Alarm turned off", "Alarm armed Away", "Entry delay started", "Alarm turned off"])
    }
}

// The alarm's cards on Home and the Alerts screen. Home Assistant sends the matching notifications
// itself (homeassistant/sherwani_alerts.yaml, tested in homeassistant/tests/test_alerts.py).

@Suite("The alarm's alerts")
struct AlarmAlertTests {
    private let smoke = "binary_sensor.zone20_second_floor_smoke"
    private let backDoor = "binary_sensor.zone4_back_door"
    private let laundry = "binary_sensor.zone17_laundry_leak"
    private let boiler = "binary_sensor.zone11_boiler_leak"
    private let cold = "binary_sensor.zone14_basement_cold"

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: hour, minute: minute))!
    }

    /// The alarm's alerts with the alarm in `alarm` and these sensors on, at 3 in the afternoon
    /// unless `now` says otherwise.
    private func alerts(_ alarm: String = "disarmed", on: [String] = [], now: Date? = nil) -> [HomeAlert] {
        AlertRules.alarmAlerts(state: { id in
            if id == HouseConfig.alarm { return alarm }
            return on.contains(id) ? "on" : "off"
        }, now: now ?? time(15), calendar: calendar)
    }

    @Test func nothingWhileAllIsQuiet() {
        for state in ["disarmed", "arming", "armed_home", "armed_away", "armed_night", "disarming", "unavailable"] {
            #expect(alerts(state).isEmpty, "\(state)")
        }
    }

    @Test func theAlarmGoingOffSaysWhatSetItOff() throws {
        let door = try #require(alerts("triggered", on: [backDoor]).first)
        #expect(door.id == "alarm-triggered" && door.severity == .critical)
        #expect(door.title == "Alarm going off" && door.detail == "Back door is open")
        #expect(door.action == HomeAlert.Action(title: "Open Security", link: .frontDoor))

        // The panel's own word for a break-in is not put before the door that is open.
        #expect(alerts("triggered", on: [backDoor, HouseConfig.alarmPolice]).first?.detail == "Back door is open")
        #expect(alerts("triggered", on: [HouseConfig.alarmPolice]).first?.detail == "Intrusion")
        #expect(alerts("triggered", on: [backDoor, "binary_sensor.zone7_kitchen_right_window"]).first?.detail
                == "1 door and 1 window are open")
        #expect(alerts("triggered", on: [HouseConfig.alarmFire]).first?.detail == "Fire alarm")
        #expect(alerts("triggered").first?.detail == "Check the house")
    }

    @Test func aDetectorSoundingIsToldOnceNotTwice() {
        // Named by the alarm's own alert while the panel is sounding...
        let sounding = alerts("triggered", on: [smoke])
        #expect(sounding.map(\.id) == ["alarm-triggered"])
        #expect(sounding.first?.detail == "2nd floor smoke detector · Hallway")
        // ...and by its own when the panel has not said so (yet).
        let alone = alerts("disarmed", on: [smoke, "binary_sensor.zone16_first_floor_co", "binary_sensor.zone19_kitchen_heat"])
        #expect(alone.map(\.title) == ["Smoke detected", "Carbon monoxide detected", "Heat detected"])
        #expect(alone.allSatisfy { $0.severity == .critical && $0.action?.link == .frontDoor })
        #expect(alone.last?.detail == "Kitchen heat sensor")
    }

    @Test func theEntryDelayIsAnAlert() {
        let entry = alerts("pending")
        #expect(entry.map(\.title) == ["Entry delay"])
        #expect(entry.first?.detail == "Turn the alarm off now" && entry.first?.severity == .critical)
    }

    @Test func aLeakSaysWhere() {
        let leaks = alerts("armed_away", on: [laundry, boiler])
        #expect(leaks.map(\.title) == ["Water detected", "Water detected"])
        // In the order of the panel's zones. A name that already says where is not said twice.
        #expect(leaks.map(\.detail) == ["Boiler room · Basement", "Laundry"])
        #expect(leaks.allSatisfy { $0.severity == .critical })
        #expect(Set(leaks.map(\.id)).count == 2)
    }

    @Test func aColdBasementIsAWarning() throws {
        let alert = try #require(alerts(on: [cold]).first)
        #expect(alert.title == "Low temperature" && alert.detail == "Basement · pipes could freeze")
        #expect(alert.severity == .warning)
    }

    @Test func stillOffAtNightIsARemindertoArm() throws {
        #expect(alerts(now: time(21, 29)).isEmpty)
        let card = try #require(alerts(now: time(22, 0)).first)
        #expect(card.id == "alarm-off-tonight" && card.severity == .warning)
        #expect(card.title == "Alarm is off" && card.detail == "Arm it for the night")
        #expect(card.action == HomeAlert.Action(title: "Arm Home", link: .armHome))
        // Through the night, and gone by morning.
        #expect(alerts(now: time(23, 59)).count == 1)
        #expect(alerts(now: time(0, 5)).count == 1)
        #expect(alerts(now: time(4, 59)).count == 1)
        #expect(alerts(now: time(5)).isEmpty)
        // Not once it is armed, arming, or cannot be read.
        for state in ["arming", "armed_home", "armed_away", "armed_night", "unavailable"] {
            #expect(alerts(state, now: time(22)).isEmpty, "\(state)")
        }
        #expect(AlarmRules.reminderTime == "10 pm")
        #expect(AlarmRules.reminderStart.hour == 22 && AlarmRules.reminderStart.minute == 0)
    }

    @Test func theAlarmComesFirstOnHome() {
        // With the front door open too, the alarm's serious alerts lead and its reminder follows the door's.
        let contact = HouseConfig.doorContacts["front_door"]!
        let now = time(22)
        let all = AlertRules.alerts(state: { id in
            switch id {
            case HouseConfig.alarm: EntityState(entityId: id, state: "disarmed")
            case contact: EntityState(entityId: id, state: "on", lastChanged: now.addingTimeInterval(-600))
            case laundry: EntityState(entityId: id, state: "on")
            default: nil
            }
        }, now: now, calendar: calendar)
        #expect(all.map(\.id) == ["water-\(laundry)", "door-open", "alarm-off-tonight"])
        let cards = AlertRules.homeCards(all)
        #expect(cards.count == 1 && cards[0].alert.title == "Water detected" && cards[0].more == 2)
    }

    @Test func aPanelHomeAssistantCannotReachIsOffline() {
        let all = AlertRules.alerts(state: { id in
            id == HouseConfig.alarm ? EntityState(entityId: id, state: "unavailable") : nil
        }, now: time(22), calendar: calendar)
        #expect(all.map(\.title) == ["Alarm panel offline"])
    }

    @Test func aZoneSaysWhereItIsOnce() {
        func zone(_ id: String) -> AlarmZone { HouseConfig.alarmZones.first { $0.entityId == id }! }
        #expect(AlarmRules.whereabouts(zone("binary_sensor.zone12_kitchen_leak")) == "Kitchen")
        #expect(AlarmRules.whereabouts(zone("binary_sensor.zone21_basement_smoke")) == "Basement smoke detector")
        #expect(AlarmRules.whereabouts(zone("binary_sensor.zone13_primary_bath_leak")) == "Primary en-suite")
        #expect(AlarmRules.whereabouts(zone("binary_sensor.zone18_upstairs_co")) == "Upstairs CO detector")
        #expect(AlarmRules.whereabouts(zone(backDoor)) == "Back door · Living Room")
    }
}

// The alarm's routines: Arm Home, Arm Away and Disarm, on Home and the Routines screen.

@Suite("The alarm's routines")
struct AlarmRoutineTests {
    private let window = HouseConfig.alarmZones.first { $0.entityId == "binary_sensor.zone7_kitchen_right_window" }!

    @Test func thereAreThreeAndTheyAreTheAppsOwn() {
        #expect(Routines.alarm.map(\.name) == ["Arm Home", "Arm Away", "Disarm"])
        #expect(Routines.alarm.map(\.alarm) == [.arm(.home), .arm(.away), .disarm])
        // No Home Assistant script or scene stands behind one: nothing there can turn the alarm off
        // without the app's check. The ids never change, since the phone keeps which are hidden by id.
        #expect(Routines.alarm.map(\.id) == ["alarm.arm_home", "alarm.arm_away", "alarm.disarm"])
        #expect(HouseConfig.scenes.filter { $0.id.hasPrefix("script.") || $0.id.hasPrefix("scene.") }.allSatisfy { $0.alarm == nil })
        // They are a group of their own, in none of the others.
        #expect((Routines.house + Routines.tv + Routines.blinds).allSatisfy { $0.alarm == nil })
        #expect(Routines.house.count + Routines.alarm.count + Routines.tv.count + Routines.blinds.count == HouseConfig.scenes.count)
        #expect(Set(HouseConfig.scenes.map(\.id)).count == HouseConfig.scenes.count)
    }

    @Test func theAlarmsRoutinesComeLast() {
        #expect(Routines.sections.map(\.title) == ["House", "TV", "Blinds", "Alarm"])
        #expect(Routines.sections.last?.scenes == Routines.alarm)
        // Every routine is in exactly one group.
        #expect(Routines.sections.flatMap(\.scenes).map(\.id).sorted() == HouseConfig.scenes.map(\.id).sorted())
    }

    @Test func armRunsOnlyWhileTheAlarmIsOff() {
        for mode in AlarmMode.allCases {
            #expect(AlarmRoutine.arm(mode).canRun(.disarmed))
            for status in [AlarmStatus.arming, .armedHome, .armedAway, .armedNight, .pending, .triggered, .disarming, .unavailable] {
                #expect(!AlarmRoutine.arm(mode).canRun(status), "\(status)")
            }
        }
    }

    @Test func disarmRunsFromTheMomentItStartsArming() {
        for status in [AlarmStatus.arming, .armedHome, .armedAway, .armedNight, .pending, .triggered] {
            #expect(AlarmRoutine.disarm.canRun(status), "\(status)")
        }
        for status in [AlarmStatus.disarmed, .disarming, .unavailable] {
            #expect(!AlarmRoutine.disarm.canRun(status), "\(status)")
        }
    }

    @Test func eachSaysWhatATapWillDo() {
        func arm(_ status: AlarmStatus, open: [AlarmZone] = [], since: String? = nil) -> String {
            AlarmRoutine.arm(.home).detail(status: status, open: open, since: since, biometry: "Face ID")
        }
        #expect(arm(.disarmed) == "Ready to arm")
        #expect(arm(.disarmed, open: [window]) == "1 window open · asks before arming")
        #expect(arm(.armedHome, since: "5:49 PM") == "On since 5:49 PM")
        #expect(arm(.armedHome) == "On")
        #expect(arm(.armedAway, since: "5:49 PM") == "The alarm is already on")
        #expect(arm(.arming) == "The alarm is already on")
        #expect(arm(.unavailable) == "The alarm panel can't be reached")
        #expect(AlarmRoutine.arm(.away).detail(status: .armedAway, open: [], since: "9:02 AM", biometry: nil) == "On since 9:02 AM")

        func disarm(_ status: AlarmStatus, biometry: String? = "Face ID") -> String {
            AlarmRoutine.disarm.detail(status: status, open: [], since: nil, biometry: biometry)
        }
        #expect(disarm(.armedAway) == "Asks for Face ID or your code")
        #expect(disarm(.triggered, biometry: "Touch ID") == "Asks for Touch ID or your code")
        #expect(disarm(.armedHome, biometry: nil) == "Asks for your code")
        // Cancelling during the exit delay asks for neither.
        #expect(disarm(.arming) == "Cancels arming")
        #expect(disarm(.disarmed) == "The alarm is off")
        #expect(disarm(.disarming) == "The alarm is turning off")
        #expect(disarm(.unavailable) == "The alarm panel can't be reached")
    }

    @Test func homeLeavesOutRoutinesThatCannotRun() {
        let everything: (String) -> Bool = { _ in true }
        func names(_ scenes: [HomeScene], hidden: Set<String> = [], alarm: AlarmStatus,
                   isAvailable: (String) -> Bool = everything) -> [String] {
            Routines.onHome(scenes, hidden: hidden, alarm: alarm, isAvailable: isAvailable).map(\.name)
        }
        // The alarm's: Arm while it is off, Disarm from the moment it starts arming.
        #expect(names(Routines.alarm, alarm: .disarmed) == ["Arm Home", "Arm Away"])
        for status in [AlarmStatus.arming, .armedHome, .armedAway, .armedNight, .pending, .triggered] {
            #expect(names(Routines.alarm, alarm: status) == ["Disarm"], "\(status)")
        }
        // With the panel out of reach, or the alarm on its way off, none of the three can run.
        #expect(names(Routines.alarm, alarm: .unavailable).isEmpty)
        #expect(names(Routines.alarm, alarm: .disarming).isEmpty)

        // The alarm's routines are the app's own: they never wait on anything in Home Assistant.
        #expect(names(Routines.alarm, alarm: .disarmed, isAvailable: { _ in false }) == ["Arm Home", "Arm Away"])

        // The rest run in Home Assistant, and only those set up there show.
        let setUp: Set<String> = ["script.leave_home", "script.living_room_tv_down", "script.living_room_tv_up"]
        #expect(names(Routines.house, alarm: .disarmed, isAvailable: setUp.contains) == ["Leave Home"])
        #expect(names(Routines.tv, alarm: .armedAway, isAvailable: setUp.contains) == ["Living Room TV Down", "Living Room TV Up"])
        #expect(names(Routines.blinds, alarm: .disarmed, isAvailable: setUp.contains).isEmpty)

        // One hidden on the Routines screen stays hidden, whether or not it can run.
        #expect(names(Routines.alarm, hidden: ["alarm.arm_home"], alarm: .disarmed) == ["Arm Away"])
        #expect(names(Routines.alarm, hidden: ["alarm.disarm"], alarm: .armedHome).isEmpty)
        #expect(names(Routines.house, hidden: ["script.leave_home"], alarm: .disarmed, isAvailable: setUp.contains).isEmpty)
    }

    @MainActor @Test func aRoutineShowsSecurityAndAsksTheAlarmSection() {
        let router = AppRouter()
        router.showsFrontCamera = true
        router.run(.arm(.away))
        #expect(router.tab == .security && !router.showsFrontCamera)
        #expect(router.alarmRequest?.kind == .armNow(.away))
        #expect(router.alarmRequest?.isFresh == true)
        router.run(.arm(.home))
        #expect(router.alarmRequest?.kind == .armNow(.home))
        // Disarm is the same request as the Turn Off button's: Face ID or the code comes next.
        router.run(.disarm)
        #expect(router.alarmRequest?.kind == .turnOff)
    }

    @MainActor @Test func noLinkFromOutsideArmsAtOnce() {
        // A link (from a widget, a notification, or anything else on the phone) opens the arm sheet
        // at most; only a routine's button in the app arms without it.
        let router = AppRouter()
        for link in AppLink.allCases {
            router.alarmRequest = nil
            router.open(link)
            if case .armNow = router.alarmRequest?.kind { Issue.record("\(link) arms at once") }
        }
        router.open(.armHome)
        #expect(router.alarmRequest?.kind == .arm(.home))
    }
}
