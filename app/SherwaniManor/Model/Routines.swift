import Foundation

/// The routines in their two groups, and which of them show on Home.
enum Routines {
    /// Arrive Home, Leave Home, Good Night and Movie Night.
    static var house: [HomeScene] { HouseConfig.scenes.filter { $0.blinds == nil && $0.tv == nil && $0.alarm == nil } }

    /// Arm Home, Arm Away and Disarm.
    static var alarm: [HomeScene] { HouseConfig.scenes.filter { $0.alarm != nil } }

    /// The Living Room TV's mount, Down before Up.
    static var tv: [HomeScene] { HouseConfig.scenes.filter { $0.tv != nil } }

    /// Each room's blinds, floor by floor in the house's order, Open before Close.
    static var blinds: [HomeScene] {
        let rooms = HouseLayout.floors.flatMap(\.rooms).map(\.id)
        return HouseConfig.scenes.filter { $0.blinds != nil }.sorted { a, b in
            guard let ba = a.blinds, let bb = b.blinds else { return false }
            let (ra, rb) = (rooms.firstIndex(of: ba.room) ?? .max, rooms.firstIndex(of: bb.room) ?? .max)
            return ra != rb ? ra < rb : ba.opens && !bb.opens
        }
    }

    /// The groups in the order the Routines screen lists them, which is Home's order too: the
    /// house's, the TV's, the blinds', and the alarm's last.
    static var sections: [(title: String, scenes: [HomeScene])] {
        [("House", house), ("TV", tv), ("Blinds", blinds), ("Alarm", alarm)]
    }

    /// Whether a routine's button would do anything now. One that runs in Home Assistant needs its
    /// script or scene to be there (`isAvailable`); Arm needs the alarm off, and Disarm needs it on.
    static func canRun(_ scene: HomeScene, alarm: AlarmStatus, isAvailable: (String) -> Bool) -> Bool {
        scene.alarm.map { $0.canRun(alarm) } ?? isAvailable(scene.id)
    }

    /// What Home shows of a group: the routines chosen for Home that can run now. Home leaves out
    /// the ones the Routines screen greys out, so every button on it does something.
    static func onHome(_ scenes: [HomeScene], hidden: Set<String>, alarm: AlarmStatus,
                       isAvailable: (String) -> Bool) -> [HomeScene] {
        scenes.filter { !hidden.contains($0.id) && canRun($0, alarm: alarm, isAvailable: isAvailable) }
    }

    /// Where the phone keeps the routines hidden from Home. It keeps the hidden ones, not the shown,
    /// so a routine added to the app later shows on Home until someone hides it.
    static let hiddenKey = "homeHiddenRoutines"

    static func hidden(from stored: String) -> Set<String> {
        Set(stored.split(separator: ",").map(String.init))
    }

    static func stored(_ hidden: Set<String>) -> String { hidden.sorted().joined(separator: ",") }

    /// Shows a hidden routine on Home again, or hides a shown one.
    static func toggling(_ id: String, in stored: String) -> String {
        let hidden = hidden(from: stored)
        return Self.stored(hidden.contains(id) ? hidden.subtracting([id]) : hidden.union([id]))
    }
}

/// What an alarm routine does. Arming needs no check, as on the Security tab; Disarm asks for Face ID
/// or Touch ID, or the alarm's code, every time (but not to cancel while the alarm is still arming).
enum AlarmRoutine: Hashable {
    case arm(AlarmMode)
    case disarm

    /// Arm while the alarm is off; Disarm from the moment it starts arming.
    func canRun(_ status: AlarmStatus) -> Bool {
        switch self {
        case .arm: status == .disarmed
        case .disarm: status.needsDisarm
        }
    }

    /// The line under the routine's name on the Routines screen: what a tap will do now, or why it
    /// can't. `since` is when the alarm last changed, already in words ("5:49 PM"); `biometry` is
    /// "Face ID" or "Touch ID", or nil when the phone has neither.
    func detail(status: AlarmStatus, open: [AlarmZone], since: String?, biometry: String?) -> String {
        switch (self, status) {
        case (_, .unavailable): return "The alarm panel can't be reached"
        case (_, .disarming): return "The alarm is turning off"
        case (.arm, .disarmed):
            // With something open, the arm sheet says what the panel will skip before anything is armed.
            return open.isEmpty ? "Ready to arm" : "\(AlarmRules.closedSummary(open: open)) · asks before arming"
        case (.arm(let mode), _) where status.mode == mode:
            return since.map { "On since \($0)" } ?? "On"
        case (.arm, _): return "The alarm is already on"
        case (.disarm, .disarmed): return "The alarm is off"
        case (.disarm, .arming): return "Cancels arming"
        case (.disarm, _): return biometry.map { "Asks for \($0) or your code" } ?? "Asks for your code"
        }
    }
}
