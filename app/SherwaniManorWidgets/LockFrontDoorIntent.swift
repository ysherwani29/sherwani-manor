import AppIntents
import Foundation

/// Locks the front door from a widget, without opening the app. Locking needs no Face ID.
///
/// There is no intent that unlocks, and there must never be one: a widget's Unlock button is a link
/// that opens the app, which asks for Face ID before it unlocks (see `AppLink.unlockFrontDoor`).
struct LockFrontDoorIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock the Front Door"
    static let description = IntentDescription("Locks the front door.")
    /// A widget button only; not offered in Shortcuts or Siri.
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await FrontDoorLocker.lock()
        // The widget reads the house again as this returns.
        return .result()
    }
}

enum FrontDoorLocker {
    /// How long to wait for the bolt to throw, so the widget shows "Locked" when it redraws.
    static let waitForBolt = 8

    static func lock() async {
        if SharedStore.isDemo {
            lockDemoDoor()
            return
        }
        guard let api = HouseAPI.saved(), let states = await api.states() else { return }
        var house = HouseSnapshot.make(state: { states[$0] })
        defer { SharedStore.save(house) }
        // The same rule as the app: locking with the door open would throw the bolt into thin air.
        guard house.door.action == .lock(isEnabled: true) else { return }
        guard await api.call(domain: "lock", service: "lock", entityId: HouseConfig.frontDoor) else { return }
        house.lock = "locking"
        for _ in 0..<waitForBolt {
            try? await Task.sleep(for: .seconds(1))
            // The lock reports through Yale's cloud and over Bluetooth; read both, as the app does.
            var read: [String: EntityState] = [:]
            for id in [HouseConfig.frontDoorBluetooth, HouseConfig.frontDoor] {
                if let state = await api.state(of: id) { read[id] = state }
            }
            if let state = Readings.reading(HouseConfig.frontDoor, state: { read[$0] })?.state { house.lock = state }
            if house.lock == "locked" { break }
        }
        house.readAt = Date()
    }

    /// Demo mode's door is the app's own, so the widget shows it locked at once and the app locks
    /// its made-up door when it is next on screen.
    private static func lockDemoDoor() {
        var house = SharedStore.loadSnapshot().flatMap { $0.isDemo ? $0 : nil } ?? .sample()
        guard house.door.action == .lock(isEnabled: true) else { return }
        house.lock = "locked"
        house.readAt = Date()
        SharedStore.save(house)
        SharedStore.demoLockRequested = true
    }
}
