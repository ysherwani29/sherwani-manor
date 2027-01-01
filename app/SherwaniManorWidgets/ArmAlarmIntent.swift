import AppIntents
import Foundation
import WidgetKit

/// Arms the alarm from a widget, Home or Away, without opening the app. Arming needs no code.
///
/// There is no intent that turns the alarm off or cancels arming, and there must never be one: those
/// buttons are links that open the app, which asks for Face ID or the code (see `AppLink.alarmOff`).
/// The widget extension never reads the alarm's code.
struct ArmAlarmIntent: AppIntent {
    static let title: LocalizedStringResource = "Arm the Alarm"
    static let description = IntentDescription("Arms the alarm, Home or Away.")
    /// A widget button only; not offered in Shortcuts or Siri.
    static let isDiscoverable = false

    /// "home" or "away" (`AlarmMode`).
    @Parameter(title: "Mode") var mode: String

    init() {}

    init(mode: AlarmMode) {
        self.mode = mode.rawValue
    }

    func perform() async throws -> some IntentResult {
        if let mode = AlarmMode(rawValue: mode) { await AlarmArmer.arm(mode) }
        // The widget that was pressed reads the house again as this returns. So must the others:
        // one widget saying "Armed" beside another still saying "Disarmed" would be worse than a wait.
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

enum AlarmArmer {
    /// How long to wait for the panel to start its exit delay, so the widget shows "Arming" when it redraws.
    static let waitForPanel = 6

    static func arm(_ mode: AlarmMode) async {
        if SharedStore.isDemo {
            armDemoAlarm(mode)
            return
        }
        guard let api = HouseAPI.saved(), let states = await api.states() else { return }
        var house = HouseSnapshot.make(state: { states[$0] })
        defer { SharedStore.save(house) }
        // Only from off, with every door and window closed. With something open the widget's button
        // is a link to the app's arm sheet instead, and this guards against a reading gone out of date.
        guard house.alarmDisplay.action == .arm(inApp: false) else { return }
        // The same four switches the app sets before every arm, as its arm sheet starts out: the
        // panel beeps while you leave, with an entry delay, and nothing bypassed.
        for item in AlarmRules.armingSwitches(silent: false, noEntryDelay: false, bypass: false) {
            guard await api.call(domain: "switch", service: item.on ? "turn_on" : "turn_off", entityId: item.entityId) else { return }
        }
        guard await api.call(domain: "alarm_control_panel", service: mode.service, entityId: HouseConfig.alarm) else { return }
        for _ in 0..<waitForPanel {
            try? await Task.sleep(for: .seconds(1))
            guard let read = await api.state(of: HouseConfig.alarm) else { continue }
            house.alarm?.state = read.state
            house.alarm?.changedAt = read.lastChanged
            if read.state != "disarmed" { break }
        }
        if house.alarm?.status == .arming { house.alarm?.armingMode = mode.rawValue }
        house.readAt = Date()
    }

    /// Demo mode's alarm is the app's own, so the widget shows it armed at once, with no exit delay,
    /// and the app arms its made-up alarm when it is next on screen.
    private static func armDemoAlarm(_ mode: AlarmMode) {
        var house = SharedStore.loadSnapshot().flatMap { $0.isDemo ? $0 : nil } ?? .sample()
        guard house.alarmDisplay.action == .arm(inApp: false) else { return }
        house.alarm?.state = mode == .home ? "armed_home" : "armed_away"
        house.alarm?.changedAt = Date()
        house.readAt = Date()
        SharedStore.save(house)
        SharedStore.demoArmRequested = mode.rawValue
    }
}
