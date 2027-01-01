import Foundation

/// The alarm as the widgets show it: its state, the doors and windows it sees open, and the smoke,
/// CO and heat detectors. Part of `HouseSnapshot`, so the app and the widget extension read it the
/// same way.
struct AlarmGlance: Codable, Equatable {
    /// One row of detectors: "Smoke", "3 clear".
    struct Detectors: Codable, Equatable, Identifiable {
        let id: String
        let title: String
        let summary: String
        var isSounding = false
        var hasReading = true
    }

    /// The `alarm_control_panel` state ("disarmed", "armed_home" and so on), or nil with no reading.
    var state: String?
    /// When that state began.
    var changedAt: Date?
    /// The mode being armed, while it is known: Home Assistant says only "arming".
    var armingMode: String?
    /// The entity ids of the doors and windows the alarm sees open.
    var open: [String] = []
    var detectors: [Detectors] = []
    /// What set the alarm off, when it is going off and the panel says.
    var cause: String?

    var status: AlarmStatus { AlarmStatus(state) }
    var openZones: [AlarmZone] { HouseConfig.alarmZones.filter { open.contains($0.entityId) } }

    /// Reads the alarm from entity states.
    static func make(state: (String) -> EntityState?, armingMode: AlarmMode? = nil) -> AlarmGlance {
        let alarm = state(HouseConfig.alarm)
        let status = AlarmStatus(alarm?.state)
        let rows: [(String, String, AlarmZone.Kind)] = [("smoke", "Smoke", .smoke), ("co", "CO", .carbonMonoxide), ("heat", "Heat", .heat)]
        var detectors: [Detectors] = []
        for (id, title, kind) in rows {
            let found = AlarmRules.detectors(kind) { state($0)?.state }
            detectors.append(Detectors(id: id, title: title, summary: found.summary, isSounding: !found.sounding.isEmpty,
                                       hasReading: found.summary != "No reading"))
        }
        return AlarmGlance(
            state: status == .unavailable ? nil : alarm?.state,
            changedAt: alarm?.lastChanged,
            armingMode: status == .arming ? armingMode?.rawValue : nil,
            open: AlarmRules.open { state($0)?.state }.map(\.entityId),
            detectors: detectors,
            cause: status == .triggered ? AlarmRules.cause { state($0)?.state } : nil)
    }

    /// Made-up data for the widget gallery: the alarm off, everything closed, every detector clear.
    static let sample = AlarmGlance(state: "disarmed", detectors: [
        Detectors(id: "smoke", title: "Smoke", summary: "3 clear"),
        Detectors(id: "co", title: "CO", summary: "5 clear"),
        Detectors(id: "heat", title: "Heat", summary: "1 clear"),
    ])
}

/// How a widget shows the alarm, and the one thing its buttons do in each state.
///
/// What a widget may do is fixed. Arming runs from the widget, and only while every door and window
/// is closed; with something open the button opens the app's arm sheet, which says what the panel
/// will skip. Turning the alarm off, and cancelling while it arms, always open the app: the app asks
/// for Face ID or the code (see `AlarmSection`). A widget never sends the alarm's code.
struct AlarmDisplay: Equatable {
    enum Tone: Equatable {
        /// Off: nothing to say.
        case off
        case good, warning, alarm
        /// No reading, or on its way to another state.
        case quiet
    }

    enum Action: Equatable {
        /// Arm Home and Arm Away. `inApp` when something is open, so the app's arm sheet asks first.
        case arm(inApp: Bool)
        /// Stops the exit delay. Opens the app, which asks for no Face ID.
        case cancel
        /// Opens the app, which asks for Face ID or the code.
        case turnOff
        case none
    }

    let status: AlarmStatus
    var armingMode: AlarmMode?
    var open: [AlarmZone] = []
    var cause: String?
    var changedAt: Date?

    init(_ glance: AlarmGlance?) {
        status = glance?.status ?? .unavailable
        armingMode = glance?.armingMode.flatMap(AlarmMode.init(rawValue:))
        open = glance?.openZones ?? []
        cause = glance?.cause
        changedAt = glance?.changedAt
    }

    init(status: AlarmStatus, armingMode: AlarmMode? = nil, open: [AlarmZone] = [], cause: String? = nil, changedAt: Date? = nil) {
        self.status = status
        self.armingMode = armingMode
        self.open = open
        self.cause = cause
        self.changedAt = changedAt
    }

    /// The same words as the Security tab's card, but "No reading" where that says "Alarm Unavailable".
    var title: String {
        switch status {
        case .disarmed: "Disarmed"
        case .arming: armingMode.map { "Arming \($0.title)" } ?? "Arming"
        case .armedHome: "Armed Home"
        case .armedAway: "Armed Away"
        case .armedNight: "Armed Night"
        case .pending: "Entry Delay"
        case .triggered: "Alarm"
        case .disarming: "Turning Off…"
        case .unavailable: "No reading"
        }
    }

    /// One line under the title, where there is room for a sentence.
    var subtitle: String {
        switch status {
        case .disarmed: doorsAndWindows
        case .arming: "Leave now. The panel is counting down"
        case .armedHome: "Doors and windows are watched"
        case .armedAway: "Doors, windows and motion are watched"
        case .armedNight: "Armed at the panel"
        case .pending: "A door opened. Turn it off now"
        case .triggered: cause ?? "The alarm is going off"
        case .disarming: "Waiting for the panel"
        case .unavailable: "Can't reach the alarm panel"
        }
    }

    /// A few words under the title, where a button sits beside it: "All closed", "Since 8:08 am".
    func shortSubtitle(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        switch status {
        case .disarmed: open.isEmpty ? "All closed" : doorsAndWindows
        case .arming: "Leave now"
        case .armedHome, .armedAway, .armedNight: since(now: now, calendar: calendar, locale: locale) ?? watching
        case .pending: "A door opened"
        case .triggered: cause ?? "Going off"
        case .disarming: "Waiting"
        case .unavailable: "Can't reach the panel"
        }
    }

    /// What is watched while armed, in two or three words, for when the panel did not say since when.
    private var watching: String {
        switch status {
        case .armedAway: "Doors, windows, motion"
        case .armedNight: "Armed at the panel"
        default: "Doors and windows"
        }
    }

    /// "Since 10:40 pm", while armed and the panel said when.
    func since(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard status.isArmed, let changedAt else { return nil }
        return "Since " + HouseSnapshot.timeText(changedAt, now: now, calendar: calendar, locale: locale)
    }

    /// "11 doors and windows closed", or "1 window open".
    var doorsAndWindows: String { AlarmRules.closedSummary(open: open) }

    var tone: Tone {
        switch status {
        case .disarmed: open.isEmpty ? .off : .warning
        case .arming, .pending: .warning
        case .armedHome, .armedAway, .armedNight: .good
        case .triggered: .alarm
        case .disarming, .unavailable: .quiet
        }
    }

    /// A system symbol, in outline.
    var symbol: String {
        switch status {
        case .disarmed, .disarming: "shield"
        case .arming: "hourglass"
        case .armedHome, .armedAway, .armedNight: "checkmark.shield"
        case .pending: "door.left.hand.open"
        case .triggered: "bell"
        case .unavailable: "shield.slash"
        }
    }

    var action: Action {
        switch status {
        case .disarmed: .arm(inApp: !open.isEmpty)
        case .arming: .cancel
        case .armedHome, .armedAway, .armedNight, .pending, .triggered: .turnOff
        case .disarming, .unavailable: .none
        }
    }

    /// True while the panel is on its way to another state, when a widget should look again soon.
    var isChanging: Bool { [.arming, .pending, .disarming].contains(status) }
}
