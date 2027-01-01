import Foundation

/// What a notification is about. Home Assistant's automations send one of these as `kind`
/// (see `homeassistant/README.md`); the app picks the buttons from it, and each can be turned off
/// on this phone in Settings.
enum PushKind: String, CaseIterable, Identifiable {
    case doorbell, unlocked, door, guest, lock, alarm, armed, water, arm, pets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .doorbell: "Doorbell"
        case .unlocked: "Front Door Unlocks"
        case .door: "Front Door Left Open"
        case .guest: "Guest Codes"
        case .lock: "Lock Problems"
        case .alarm: "Alarm"
        case .armed: "Alarm On and Off"
        case .water: "Leaks and Cold"
        case .arm: "Arm Reminder"
        case .pets: "Pets"
        }
    }

    /// When it is sent, for the switch's second line.
    var detail: String {
        switch self {
        case .doorbell: "Someone rings at the front door"
        case .unlocked: "Someone opens it with a fingerprint or code"
        case .door: "The front door is left open or unlocked"
        case .guest: "A guest's code opens the front door"
        case .lock: "The lock jams or its battery runs low"
        case .alarm: "The alarm, smoke, CO or heat goes off"
        case .armed: "The alarm is armed or turned off"
        case .water: "A leak sensor gets wet or the basement gets cold"
        case .arm: "The alarm is still off at \(AlarmRules.reminderTime)"
        case .pets: "Food is low or the litter box needs emptying"
        }
    }

    var systemImage: String {
        switch self {
        case .doorbell: "bell"
        case .unlocked: "lock.open"
        case .door: "door.left.hand.open"
        case .guest: "person.badge.key"
        case .lock: "lock.trianglebadge.exclamationmark"
        case .alarm: "light.beacon.max"
        case .armed: "checkmark.shield"
        case .water: "drop"
        case .arm: "moon"
        case .pets: "pawprint"
        }
    }

    /// Where a tap opens the app when the notification names no link of its own.
    var link: AppLink {
        switch self {
        case .doorbell: .frontCamera
        // The alarm is at the top of the Security tab, which is where the front door's link opens.
        case .unlocked, .door, .guest, .lock, .alarm, .armed, .water: .frontDoor
        case .arm: .armHome
        case .pets: .home
        }
    }

    /// Sent to come through a Focus: someone at the door, or something wrong in the house now.
    var isTimeSensitive: Bool { [.doorbell, .alarm, .water].contains(self) }

    /// The buttons a notification of this kind carries.
    var actions: [PushAction] {
        switch self {
        case .doorbell: [.viewLive, .unlock]
        case .alarm: [.alarmOff]
        case .arm: [.armHome, .armAway]
        case .unlocked, .door, .guest, .lock, .armed, .water, .pets: []
        }
    }

    /// A made-up notification of this kind, for demo mode.
    var demo: (title: String, message: String) {
        switch self {
        case .doorbell: ("Front door", "Someone is at the door")
        case .unlocked: ("Front door", "Morgan unlocked the front door with her fingerprint")
        case .door: ("Front door unlocked", "It has been unlocked for 10 minutes")
        case .guest: ("Front door", "Cleaner unlocked the front door with their code")
        case .lock: ("Lock battery low", "The front door lock is at 15%")
        case .alarm: ("Alarm going off", "Back door is open")
        case .armed: ("Armed Home", "The alarm is on")
        case .water: ("Water detected", "Laundry")
        case .arm: ("Alarm is off", "Arm it for the night?")
        case .pets: ("Food running low", "The feeder is under 25%")
        }
    }
}

/// The buttons on a notification, by the identifier iOS hands back when one is tapped.
enum PushAction: String {
    /// Opens the Front Door camera's live view.
    case viewLive = "view-live"
    /// Opens the app at the front door and asks for Face ID. The notification never unlocks anything
    /// itself: this leads to the same check as the Unlock button in the app.
    case unlock
    /// Opens the app at the alarm and asks for Face ID or the code, as its own Turn Off button does.
    /// The notification never turns the alarm off itself.
    case alarmOff = "alarm-off"
    /// Open the app with the arm sheet on Home or Away. Arming still takes a tap there.
    case armHome = "arm-home"
    case armAway = "arm-away"

    var title: String {
        switch self {
        case .viewLive: "View Live"
        case .unlock: "Unlock"
        case .alarmOff: "Turn Off"
        case .armHome: "Arm Home"
        case .armAway: "Arm Away"
        }
    }

    var systemImage: String {
        switch self {
        case .viewLive: "video"
        case .unlock: "lock.open"
        case .alarmOff: "shield.slash"
        case .armHome, .armAway: "shield"
        }
    }

    /// Where the button opens the app.
    var link: AppLink {
        switch self {
        case .viewLive: .frontCamera
        case .unlock: .unlockFrontDoor
        case .alarmOff: .alarmOff
        case .armHome: .armHome
        case .armAway: .armAway
        }
    }

    /// The buttons that lead to a Face ID prompt in the app. iOS offers these on an unlocked phone only.
    var needsUnlockedPhone: Bool { link.needsKey }
}

/// What came with a notification, beyond its words.
struct PushPayload: Equatable {
    var kind: PushKind?
    var link: AppLink?
    /// A camera whose picture goes with the notification. Not shown yet.
    var image: String?

    init(kind: PushKind? = nil, link: AppLink? = nil, image: String? = nil) {
        self.kind = kind
        self.link = link
        self.image = image
    }

    /// Reads a notification's `userInfo`. Anything the app does not know is left out, not an error:
    /// Home Assistant's automations can change without a new build.
    init(userInfo: [AnyHashable: Any]) {
        kind = (userInfo["kind"] as? String).flatMap(PushKind.init(rawValue:))
        link = (userInfo["link"] as? String).flatMap(AppLink.init(rawValue:))
        image = userInfo["image"] as? String
    }

    /// The same, as a `userInfo` to post: demo mode's notifications carry what Home Assistant's would.
    var userInfo: [String: Any] {
        var info: [String: Any] = [:]
        if let kind { info["kind"] = kind.rawValue }
        if let link { info["link"] = link.rawValue }
        if let image { info["image"] = image }
        return info
    }

    /// Where a tap leads. `action` is the identifier of the button tapped, or anything else (iOS's
    /// own default identifier) for a tap on the notification itself.
    ///
    /// Only the Unlock and Turn Off buttons lead to the Face ID prompt (or cancel arming). A
    /// notification whose link says "unlock" or "alarm-off" opens the Security tab and asks for
    /// nothing, as a link from outside the app does.
    func destination(action: String) -> AppLink {
        if let button = PushAction(rawValue: action) { return button.link }
        let link = link ?? kind?.link ?? .home
        return link.needsKey ? .frontDoor : link
    }
}

/// Which of Apple's two push services this build's device token is good for. Home Assistant has to
/// send to the right one: a token sent to the other is refused.
enum PushEnvironment: String {
    case production, sandbox

    /// - Parameters:
    ///   - profile: The app's `embedded.mobileprovision`, which a build from Xcode carries and one
    ///     from TestFlight or the App Store does not.
    ///   - isSimulator: The Simulator always gets sandbox tokens, and has no profile.
    static func detect(profile: Data?, isSimulator: Bool) -> PushEnvironment {
        if isSimulator { return .sandbox }
        // The profile is a signed envelope round a property list, which is plain text inside it.
        guard let profile, let text = String(data: profile, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>"),
              let open = text.range(of: "<string>", range: key.upperBound..<text.endIndex),
              let close = text.range(of: "</string>", range: open.upperBound..<text.endIndex) else {
            return .production
        }
        return text[open.upperBound..<close.lowerBound] == "development" ? .sandbox : .production
    }
}

/// The kinds turned off on this phone, as they are kept in `UserDefaults` and sent to Home Assistant.
struct MutedPushKinds: Equatable {
    private(set) var kinds: Set<PushKind> = []

    init(_ kinds: Set<PushKind> = []) { self.kinds = kinds }

    /// Reads what `stored` wrote. A kind this build does not know is dropped.
    init(stored: [String]) { kinds = Set(stored.compactMap(PushKind.init(rawValue:))) }

    /// In the order the kinds are declared, so the same choices always read the same.
    var stored: [String] { PushKind.allCases.filter(kinds.contains).map(\.rawValue) }

    func isOn(_ kind: PushKind) -> Bool { !kinds.contains(kind) }

    mutating func set(_ kind: PushKind, on: Bool) {
        if on { kinds.remove(kind) } else { kinds.insert(kind) }
    }
}

extension Data {
    /// A device token as Home Assistant and Apple take it: lower-case hex.
    var pushTokenHex: String { map { String(format: "%02x", $0) }.joined() }
}
