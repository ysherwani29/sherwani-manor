import Foundation

/// The front door's Yale lock reaches Home Assistant two ways: through Yale's cloud (the August
/// integration) and over Bluetooth, straight from the lock through the ESPHome proxies (Yale Access
/// Bluetooth). Either can stall: the cloud link can stop hearing the lock and leave the
/// app saying Unlocked while the door is locked, and some Yale locks need to be in Apple Home before they
/// announce changes over Bluetooth.
///
/// So for the lock and its door sensor the app reads whichever link heard a change last: a stalled link
/// still holds an old reading, and loses to the one that kept up. A tie goes to Bluetooth, which comes
/// from the lock itself. A link that reads unknown or unavailable doesn't count while the other has a
/// reading.
///
/// The battery level is not merged that way. The two links give different figures for it, so the newer
/// one would make it jump: the app shows the Bluetooth figure, the lock's own and the one the Yale app
/// shows, and the cloud's only when Bluetooth has none.
///
/// Commands and who worked the lock stay on the cloud: only the cloud says who worked it. Reading
/// Bluetooth costs the lock nothing more: Home Assistant listens for it either way, and only its
/// "Always connected" option, which is off, keeps a connection open.
///
/// The lock itself can go silent too, with a flat battery for one: the cloud goes on giving its last
/// reading for hours without ever reading unavailable, and only Bluetooth, which stops hearing a dead
/// lock within minutes, says so. The alarm has its own
/// contact on the same door, so while the lock is silent (see `lockIsSilent`) the door's open or closed
/// reading comes from the alarm. The alarm knows nothing about the bolt: the lock's own reading stays
/// the last one the lock gave.
enum Readings {
    /// What a link says when it has no reading.
    private static let missing = ["unknown", "unavailable"]

    /// An entity's reading: for the front door's lock and door sensor, the newer of the cloud's and the
    /// Bluetooth one; for the door sensor while the lock is silent, the alarm's contact on that door;
    /// for the lock's battery, the Bluetooth one while it has one (see the type's comment); for
    /// anything else, its own.
    static func reading(_ id: String, state: (String) -> EntityState?) -> EntityState? {
        if let own = HouseConfig.bluetoothFirst[id] { return first([own, id], state: state) }
        guard let twin = HouseConfig.bluetoothTwins[id] else { return state(id) }
        if lockIsSilent(state: state), let contact = HouseConfig.alarmContacts[id].flatMap(state),
           !missing.contains(contact.state) {
            return contact
        }
        return newest([twin, id], state: state)
    }

    /// True when nothing is heard from the front door's lock: Bluetooth has no reading from it. Home
    /// Assistant marks the Bluetooth lock unavailable once its receivers have gone a few minutes without
    /// hearing it, while the cloud may hold its last reading for hours. A house with no Bluetooth lock
    /// at all goes by the cloud's instead.
    static func lockIsSilent(state: (String) -> EntityState?) -> Bool {
        guard let lock = state(HouseConfig.frontDoorBluetooth) ?? state(HouseConfig.frontDoor) else { return false }
        return missing.contains(lock.state)
    }

    /// True when `id`'s reading is the alarm's: the front door's sensor while the lock is silent and
    /// the alarm's contact has a reading.
    static func isFromAlarm(_ id: String, state: (String) -> EntityState?) -> Bool {
        guard let contact = HouseConfig.alarmContacts[id] else { return false }
        return reading(id, state: state)?.entityId == contact
    }

    /// What the Front Door card says while the lock is silent: which of its two readings is whose.
    /// "The lock is not responding. Unlocked is its last reading. Closed comes from the alarm."
    static func silentLockNote(lock: LockState, doorIsOpen: Bool?, doorIsFromAlarm: Bool) -> String {
        var note = "The lock is not responding."
        if lock != .unknown { note += " \(lock.title) is its last reading." }
        if let doorIsOpen {
            let door = doorIsOpen ? "Open" : "Closed"
            // With no reading from the alarm either, the door's is the lock's last one as well.
            note += doorIsFromAlarm ? " \(door) comes from the alarm." : " So is \(door)."
        }
        return note
    }

    /// The reading of the first of `ids` that has one. When none has, the last id's unknown or
    /// unavailable is given.
    static func first(_ ids: [String], state: (String) -> EntityState?) -> EntityState? {
        let found = ids.compactMap(state)
        return found.first { !missing.contains($0.state) } ?? found.last
    }

    /// The reading that changed last among `ids`, the earlier id winning a tie or a reading without a
    /// time. Unknown and unavailable readings are passed over unless every id has one, when the last
    /// id's reading is given.
    static func newest(_ ids: [String], state: (String) -> EntityState?) -> EntityState? {
        let found = ids.compactMap(state)
        let real = found.filter { !missing.contains($0.state) }
        guard var best = real.first else { return found.last }
        for next in real.dropFirst() where (next.lastChanged ?? .distantPast) > (best.lastChanged ?? .distantPast) {
            best = next
        }
        return best
    }
}
