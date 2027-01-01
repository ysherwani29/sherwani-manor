import Foundation
import Testing
@testable import SherwaniManor

// The front door's lock and door sensor reach Home Assistant through Yale's cloud and over Bluetooth;
// the app reads whichever heard a change last (see `Readings`).

private let t0 = Date(timeIntervalSince1970: 1_797_120_000)

/// Entity states by id: a state and when it changed, in minutes after `t0` (nil for no time).
private func house(_ entries: [String: (String, Double?)]) -> (String) -> EntityState? {
    let states = Dictionary(uniqueKeysWithValues: entries.map { id, entry in
        (id, EntityState(entityId: id, state: entry.0, lastChanged: entry.1.map { t0.addingTimeInterval($0 * 60) }))
    })
    return { states[$0] }
}

private let cloud = HouseConfig.frontDoor
private let bluetooth = HouseConfig.frontDoorBluetooth

@Suite("Reading the front door through Yale's cloud and Bluetooth")
struct ReadingsTests {
    @Test func bluetoothWinsWhenTheCloudStalls() {
        // The cloud held a stale Unlocked while the lock had locked since.
        let state = house([cloud: ("unlocked", 0), bluetooth: ("locked", 5)])
        #expect(Readings.reading(cloud, state: state)?.state == "locked")
    }

    @Test func theCloudWinsWhenBluetoothStalls() {
        // The lock isn't in Apple Home, so Bluetooth may not hear every change: a newer cloud reading wins.
        let state = house([cloud: ("unlocked", 30), bluetooth: ("locked", 5)])
        #expect(Readings.reading(cloud, state: state)?.state == "unlocked")
    }

    @Test func aTieGoesToBluetooth() {
        #expect(Readings.reading(cloud, state: house([cloud: ("unlocked", 5), bluetooth: ("locked", 5)]))?.state == "locked")
        #expect(Readings.reading(cloud, state: house([cloud: ("unlocked", nil), bluetooth: ("locked", nil)]))?.state == "locked")
    }

    @Test func aLinkWithNoReadingDoesNotCount() {
        for missing in ["unavailable", "unknown"] {
            let state = house([cloud: ("locked", 0), bluetooth: (missing, 10)])
            #expect(Readings.reading(cloud, state: state)?.state == "locked")
            let other = house([cloud: (missing, 10), bluetooth: ("unlocked", 0)])
            #expect(Readings.reading(cloud, state: other)?.state == "unlocked")
        }
    }

    @Test func withNoReadingAnywhereTheCloudSaysWhy() {
        let state = house([cloud: ("unavailable", 0), bluetooth: ("unknown", 10)])
        #expect(Readings.reading(cloud, state: state)?.state == "unavailable")
    }

    @Test func withoutBluetoothTheCloudIsRead() {
        #expect(Readings.reading(cloud, state: house([cloud: ("locked", 0)]))?.state == "locked")
        #expect(Readings.reading(cloud, state: house([bluetooth: ("locked", 0)]))?.state == "locked")
        #expect(Readings.reading(cloud, state: house([:])) == nil)
    }

    @Test func theDoorSensorIsMergedToo() {
        let state = house([HouseConfig.frontDoorContact: ("on", 0), HouseConfig.frontDoorContactBluetooth: ("off", 3)])
        #expect(Readings.reading(HouseConfig.frontDoorContact, state: state)?.state == "off")
    }

    @Test func theBatteryIsTheLocksOwnFigure() {
        // The Bluetooth figure is the one the Yale app shows; the cloud's wanders.
        // The cloud's figure being newer does not make it the one to show.
        let battery = HouseConfig.frontDoorBattery
        let state = house([battery: ("66", 30), HouseConfig.frontDoorBatteryBluetooth: ("50", 10)])
        #expect(Readings.reading(battery, state: state)?.state == "50")
    }

    @Test func theBatteryFallsBackToTheCloud() {
        let battery = HouseConfig.frontDoorBattery
        for missing in ["unknown", "unavailable"] {
            let state = house([battery: ("66", 0), HouseConfig.frontDoorBatteryBluetooth: (missing, 10)])
            #expect(Readings.reading(battery, state: state)?.state == "66")
        }
        #expect(Readings.reading(battery, state: house([battery: ("66", 0)]))?.state == "66")
        // With no figure from either, the cloud's own word is given, and with neither entity, nothing.
        let none = house([battery: ("unavailable", 0), HouseConfig.frontDoorBatteryBluetooth: ("unknown", 0)])
        #expect(Readings.reading(battery, state: none)?.state == "unavailable")
        #expect(Readings.reading(battery, state: house([:])) == nil)
    }

    @Test func whoWorkedTheLockStaysOnTheCloud() {
        let state = house([HouseConfig.frontDoorOperator: ("Manual Lock", 0)])
        #expect(Readings.reading(HouseConfig.frontDoorOperator, state: state)?.state == "Manual Lock")
    }

    @Test func theLowBatteryAlertFollowsTheLocksOwnFigure() {
        let battery = HouseConfig.frontDoorBattery
        let low = AlertRules.alerts(state: house([battery: ("31", 0), HouseConfig.frontDoorBatteryBluetooth: ("15", 0)]), now: t0)
        #expect(low.first { $0.id == "lock-battery" }?.detail == "Front door lock · 15%")
        let fine = AlertRules.alerts(state: house([battery: ("15", 0), HouseConfig.frontDoorBatteryBluetooth: ("31", 0)]), now: t0)
        #expect(!fine.contains { $0.id == "lock-battery" })
        // Bluetooth silent: the cloud's low figure still raises it.
        let fallback = AlertRules.alerts(state: house([battery: ("15", 0)]), now: t0)
        #expect(fallback.contains { $0.id == "lock-battery" })
    }

    @Test func theWidgetsReadTheMergedDoor() {
        let state = house([cloud: ("unlocked", 0), bluetooth: ("locked", 5),
                           HouseConfig.frontDoorContact: ("on", 0), HouseConfig.frontDoorContactBluetooth: ("off", 5)])
        let snapshot = HouseSnapshot.make(state: state, people: [])
        #expect(snapshot.lock == "locked")
        #expect(snapshot.doorIsOpen == false)
    }

    @Test func alertsReadTheMergedDoor() {
        let now = t0.addingTimeInterval(20 * 60)
        // Jammed over Bluetooth, after the cloud's last word.
        let jammed = AlertRules.alerts(state: house([cloud: ("locked", 0), bluetooth: ("jammed", 5)]), now: now)
        #expect(jammed.contains { $0.id == "lock-jammed" })
        // Open for 15 minutes by Bluetooth, though the cloud still says closed.
        let open = AlertRules.alerts(state: house([cloud: ("locked", 0), HouseConfig.frontDoorContact: ("off", 0),
                                                   HouseConfig.frontDoorContactBluetooth: ("on", 5)]), now: now)
        #expect(open.first { $0.id == "door-open" }?.detail == "Open for 15 min")
    }

    @Test func theLockIsOfflineWhenTheCloudIsDown() {
        // Commands go through the cloud, so its link going down is worth saying even while Bluetooth reads.
        let alerts = AlertRules.alerts(state: house([cloud: ("unavailable", 0), bluetooth: ("locked", 0)]), now: t0)
        #expect(alerts.contains { $0.id == "offline-\(cloud)" })
    }
}

// The lock itself can go silent. The alarm has its own contact on the front door, and the app reads the
// door from it until the lock is heard again.

private let contact = HouseConfig.frontDoorContact
private let contactBluetooth = HouseConfig.frontDoorContactBluetooth
private let alarmContact = HouseConfig.alarmFrontDoor

@Suite("Reading the front door from the alarm while the lock is silent")
struct SilentLockTests {
    /// The lock stopped seconds after the door opened. The cloud went on saying Open and
    /// Unlocked, Bluetooth went unavailable four minutes later, and the alarm's contact said Closed.
    private let stopped = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4),
                                 contact: ("on", 0), contactBluetooth: ("unavailable", 4), alarmContact: ("off", 0.1)])

    @Test func theAlarmsContactIsReadWhileTheLockIsSilent() {
        #expect(Readings.lockIsSilent(state: stopped))
        #expect(Readings.reading(contact, state: stopped)?.state == "off")
        // The alarm's contact goes on being followed.
        let opened = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4),
                            contact: ("on", 0), contactBluetooth: ("unavailable", 4), alarmContact: ("on", 30)])
        #expect(Readings.reading(contact, state: opened)?.state == "on")
    }

    @Test func theBoltIsStillTheLocksLastWord() {
        // The alarm knows nothing about the bolt.
        #expect(Readings.reading(cloud, state: stopped)?.state == "unlocked")
    }

    @Test func theLocksSensorIsReadWhileBluetoothHearsTheLock() {
        // Ajar: the lock's sensor says Open while the alarm's contact, which allows a wider gap, says Closed.
        let ajar = house([cloud: ("unlocked", 0), bluetooth: ("unlocked", 0),
                          contact: ("on", 0), contactBluetooth: ("on", 0), alarmContact: ("off", 5)])
        #expect(!Readings.lockIsSilent(state: ajar))
        #expect(Readings.reading(contact, state: ajar)?.state == "on")
    }

    @Test func unknownCountsAsSilentToo() {
        let state = house([cloud: ("unlocked", 0), bluetooth: ("unknown", 4), contact: ("on", 0), alarmContact: ("off", 1)])
        #expect(Readings.reading(contact, state: state)?.state == "off")
    }

    @Test func withoutABluetoothLockTheCloudSaysWhetherItIsSilent() {
        let down = house([cloud: ("unavailable", 4), contact: ("unavailable", 4), alarmContact: ("off", 1)])
        #expect(Readings.lockIsSilent(state: down))
        #expect(Readings.reading(contact, state: down)?.state == "off")
        let up = house([cloud: ("locked", 4), contact: ("on", 4), alarmContact: ("off", 5)])
        #expect(!Readings.lockIsSilent(state: up))
        #expect(Readings.reading(contact, state: up)?.state == "on")
        // No lock at all: nothing to be silent.
        #expect(!Readings.lockIsSilent(state: house([contact: ("on", 0), alarmContact: ("off", 1)])))
    }

    @Test func withNoReadingFromTheAlarmTheLocksLastOneStays() {
        for missing in ["unavailable", "unknown"] {
            let state = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4), contact: ("on", 0),
                               contactBluetooth: ("unavailable", 4), alarmContact: (missing, 5)])
            #expect(Readings.reading(contact, state: state)?.state == "on")
        }
        let noAlarm = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4), contact: ("on", 0)])
        #expect(Readings.reading(contact, state: noAlarm)?.state == "on")
    }

    @Test func theWidgetsAndAlertsFollowTheAlarmsContact() {
        #expect(HouseSnapshot.make(state: stopped, people: []).doorIsOpen == false)
        #expect(HouseSnapshot.make(state: stopped, people: []).lock == "unlocked")
        // Twenty minutes on, the lock's stale Open is no alert, since the alarm says the door is shut.
        let later = t0.addingTimeInterval(20 * 60)
        #expect(!AlertRules.alerts(state: stopped, now: later).contains { $0.id == "door-open" })
        // A door the alarm says has stood open for 15 minutes is one.
        let open = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4), contact: ("off", 0), alarmContact: ("on", 5)])
        #expect(AlertRules.alerts(state: open, now: later).first { $0.id == "door-open" }?.detail == "Open for 15 min")
    }
}

@Suite("Saying that the lock is silent")
struct SilentLockWarningTests {
    private let stopped = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4),
                                 contact: ("on", 0), contactBluetooth: ("unavailable", 4), alarmContact: ("off", 0.1)])

    @Test func aSilentLockIsAnAlert() {
        let alert = AlertRules.alerts(state: stopped, now: t0).first { $0.id == "lock-silent" }
        #expect(alert?.title == "Front door lock not responding")
        #expect(alert?.severity == .warning)
    }

    @Test func aLockThatIsHeardIsNot() {
        let heard = house([cloud: ("unlocked", 0), bluetooth: ("unlocked", 0), contact: ("off", 0), alarmContact: ("off", 0)])
        #expect(!AlertRules.alerts(state: heard, now: t0).contains { $0.id == "lock-silent" })
        // A house with no lock in it yet has nothing to warn about.
        #expect(!AlertRules.alerts(state: house([:]), now: t0).contains { $0.id == "lock-silent" })
    }

    @Test func withTheCloudDownTooItIsSaidOnce() {
        let down = house([cloud: ("unavailable", 4), bluetooth: ("unavailable", 4)])
        let ids = AlertRules.alerts(state: down, now: t0).map(\.id)
        #expect(ids.contains("offline-\(cloud)"))
        #expect(!ids.contains("lock-silent"))
    }

    @Test func theCardSaysWhichReadingIsWhose() {
        #expect(Readings.isFromAlarm(contact, state: stopped))
        #expect(Readings.silentLockNote(lock: .unlocked, doorIsOpen: false, doorIsFromAlarm: true)
                == "The lock is not responding. Unlocked is its last reading. Closed comes from the alarm.")
        // No reading from the alarm either: the door's is the lock's last one as well.
        let noAlarm = house([cloud: ("unlocked", 0), bluetooth: ("unavailable", 4), contact: ("on", 0)])
        #expect(!Readings.isFromAlarm(contact, state: noAlarm))
        #expect(Readings.silentLockNote(lock: .unlocked, doorIsOpen: true, doorIsFromAlarm: false)
                == "The lock is not responding. Unlocked is its last reading. So is Open.")
        #expect(Readings.silentLockNote(lock: .unknown, doorIsOpen: false, doorIsFromAlarm: true)
                == "The lock is not responding. Closed comes from the alarm.")
        #expect(Readings.silentLockNote(lock: .unknown, doorIsOpen: nil, doorIsFromAlarm: false) == "The lock is not responding.")
    }

    @Test func aLockThatIsHeardReadsItsOwnSensor() {
        let heard = house([cloud: ("unlocked", 0), bluetooth: ("unlocked", 0), contact: ("on", 0), alarmContact: ("off", 5)])
        #expect(!Readings.isFromAlarm(contact, state: heard))
    }
}

@Suite("The front door's lines in Activity, from the lock's sensor and the alarm's contact")
struct FrontDoorActivityTests {
    /// Logbook entries: an entity, its state, and when, in seconds after `t0`.
    private func lines(_ entries: [(String, String, Double)]) -> [String] {
        let events: [[String: Any]] = entries.map { ["entity_id": $0.0, "state": $0.1, "when": t0.timeIntervalSince1970 + $0.2] }
        return ActivityFeed.items(fromLogbook: events).items.sorted { $0.date < $1.date }.map(\.title)
    }

    @Test func historyAsksForTheAlarmsContact() {
        #expect(ActivityFeed.entityIds.contains(alarmContact))
    }

    @Test func eachOpeningShowsOnceWhileBothReport() {
        // The alarm's contact opened 18 seconds before the lock's sensor.
        let both = lines([(alarmContact, "off", -600), (contact, "off", -600),
                          (alarmContact, "on", 0), (contact, "on", 18), (contact, "off", 21), (alarmContact, "off", 21)])
        #expect(both == ["Front door closed", "Front door opened", "Front door closed"])
    }

    @Test func theAlarmsLinesStayWhileTheLockIsSilent() {
        // The lock's last word was Open. The close, and all after it, is the alarm's.
        let silent = lines([(alarmContact, "on", 0), (contact, "on", 4), (alarmContact, "off", 6),
                            (alarmContact, "on", 3600), (alarmContact, "off", 3610)])
        #expect(silent == ["Front door opened", "Front door closed", "Front door opened", "Front door closed"])
    }

    @Test func reloadingTheAlarmIsNotTheDoor() {
        #expect(lines([(alarmContact, "unavailable", 0), (alarmContact, "off", 3)]).isEmpty)
    }

    @Test func theAlarmsContactIsNotOneOfTheAlarmsOwnLines() {
        let item = ActivityFeed.item(entityId: alarmContact, state: "on", date: t0, previous: "off")
        #expect(item?.kind == .lock)
        #expect(item?.title == "Front door opened")
    }
}
