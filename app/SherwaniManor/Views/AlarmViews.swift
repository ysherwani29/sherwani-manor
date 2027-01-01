import SwiftUI

/// Home and Security share the arm sheet, owner confirmation and keypad.
/// Only Security handles requests from widgets and routines.
struct AlarmSection: View {
    var compact = false
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    /// The arm sheet, open for the mode it starts on.
    @State private var arming: AlarmMode?
    @State private var keypad: KeypadRequest?
    @State private var isBusy = false
    @State private var failure: String?
    /// Why a routine's Arm did not arm.
    @State private var armFailure: String?
    @State private var biometry = Biometry.current

    var body: some View {
        AlarmCard(compact: compact, status: compact && !store.canSendCommands ? .unavailable : store.alarm,
                  armingMode: store.armingMode, since: store.alarmChanged,
                  closedSummary: AlarmRules.closedSummary(open: store.openAlarmZones),
                  cause: store.alarmCause, offNote: offNote, offTitle: offTitle, offImage: offImage,
                  isBusy: isBusy,
                  onArm: { arming = $0 },
                  onOff: { Task { await turnOff(cancelling: false) } },
                  onCancel: { Task { await turnOff(cancelling: true) } })
            .sheet(item: $arming) { mode in
                ArmSheet(mode: mode, open: store.openAlarmZones, autoBypass: store.alarmAutoBypass,
                         doorsAndWindows: AlarmRules.zones(.opening).count) { mode, silent, noEntryDelay in
                    do {
                        try await store.armAlarm(mode, silent: silent, noEntryDelay: noEntryDelay)
                        return nil
                    } catch {
                        return (error as? AlarmError)?.message ?? error.localizedDescription
                    }
                }
            }
            .sheet(item: $keypad) { request in
                AlarmKeypad(request: request, biometry: biometry, demoCode: store.isDemo ? HomeStore.demoAlarmCode : nil) { code, remember in
                    do {
                        try await store.disarmAlarm(code: code)
                        if remember { store.saveAlarmCode(code) }
                        return nil
                    } catch {
                        return error as? AlarmError ?? .refused(error.localizedDescription)
                    }
                }
            }
            .alert("The alarm is still on", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
            .alert("The alarm was not armed", isPresented: Binding(get: { armFailure != nil }, set: { if !$0 { armFailure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(armFailure ?? "")
            }
            .task(id: compact ? nil : router.alarmRequest?.id) {
                if !compact { await answerWidget() }
            }
    }

    /// A widget's alarm button opened the app. A widget never turns the alarm off or sends its code:
    /// this runs the same steps as the buttons here, as soon as the app can reach the house (it may
    /// have only just come to the front). Arm opens the arm sheet. Turn Off asks for Face ID or the
    /// code; while the alarm is still arming it cancels, which asks for neither.
    ///
    /// The app's own alarm routines (Arm Home, Arm Away, Disarm) come through here too, from Home
    /// or the Routines screen (`AppRouter.run`). Their Arm arms at once when everything is closed.
    private func answerWidget() async {
        guard let request = router.alarmRequest else { return }
        // If Security was rebuilt under this, its new alarm section takes the request instead.
        defer { if !Task.isCancelled, router.alarmRequest?.id == request.id { router.alarmRequest = nil } }
        let deadline = ContinuousClock.now.advanced(by: AppRouter.unlockWait)
        while !store.canSendCommands {
            if store.connection == .notSetUp || Task.isCancelled { return }
            guard ContinuousClock.now < deadline else {
                switch request.kind {
                case .turnOff: failure = "The app could not reach the house."
                case .armNow: armFailure = "The app could not reach the house."
                case .arm: break
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard request.isFresh, !Task.isCancelled else { return }
        switch request.kind {
        case .arm(let mode):
            if store.alarm == .disarmed { arming = mode }
        case .armNow(let mode):
            // A routine's Arm Home or Arm Away. With something open the sheet comes first, to say what
            // the panel will skip; otherwise it arms as the sheet would with nothing switched on.
            guard store.alarm == .disarmed else { return }
            guard store.openAlarmZones.isEmpty else {
                arming = mode
                return
            }
            isBusy = true
            defer { isBusy = false }
            do {
                try await store.armAlarm(mode, silent: false, noEntryDelay: false)
            } catch {
                armFailure = (error as? AlarmError)?.message ?? error.localizedDescription
            }
        case .turnOff:
            // The app has only just come forward, and its reading of the alarm may be a moment
            // behind the widget's: give it a few seconds to show something to turn off.
            let caughtUp = ContinuousClock.now.advanced(by: .seconds(3))
            while !store.alarm.needsDisarm, ContinuousClock.now < caughtUp, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard store.alarm.needsDisarm, !Task.isCancelled else { return }
            await turnOff(cancelling: store.alarm == .arming)
        }
    }

    /// Kept for the code: "Face ID", or nil when the keypad is next.
    private var usesBiometry: Bool { store.alarm.needsDisarm && biometry.name != nil && store.savedAlarmCode != nil }

    private var offTitle: String { usesBiometry ? "Turn Off with \(biometry.name ?? "")" : "Turn Off" }
    private var offImage: String { usesBiometry ? biometry.systemImage : "circle.grid.3x3" }
    private var offNote: String {
        usesBiometry ? "Turning the alarm off asks for \(biometry.name ?? "Face ID")." : "Turning the alarm off asks for your code."
    }

    /// Off, Turn Off or Cancel. With a code kept on this phone, Face ID or Touch ID first (not to
    /// cancel arming), then the code goes to Home Assistant. Otherwise, or when that fails, the keypad.
    private func turnOff(cancelling: Bool) async {
        guard let code = store.savedAlarmCode else {
            keypad = KeypadRequest(cancelling: cancelling)
            return
        }
        if !cancelling, !(await store.confirmOwner("Turn the alarm off")) {
            keypad = KeypadRequest(cancelling: false)
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            try await store.disarmAlarm(code: code)
        } catch AlarmError.wrongCode {
            store.forgetAlarmCode()
            keypad = KeypadRequest(cancelling: cancelling, note: "The code kept on this \(UIDevice.spokenName) no longer works. Enter the new one.")
        } catch {
            failure = (error as? AlarmError)?.message ?? error.localizedDescription
        }
    }
}

/// Why the keypad is open.
struct KeypadRequest: Identifiable {
    let id = UUID()
    var cancelling = false
    var note: String? = nil
}

/// The card itself, drawn from what it is given, so the screen and the previews share it.
struct AlarmCard: View {
    var compact = false
    let status: AlarmStatus
    let armingMode: AlarmMode?
    let since: Date?
    let closedSummary: String
    let cause: String?
    let offNote: String
    let offTitle: String
    let offImage: String
    let isBusy: Bool
    let onArm: (AlarmMode) -> Void
    let onOff: () -> Void
    let onCancel: () -> Void
    /// Half open on a table the alarm shares its half with the detectors, so it draws tighter.
    @Environment(\.screenLayout) private var layout
    private var tight: Bool { layout == .table }

    var body: some View {
        if compact {
            homeRow
        } else {
            securityCard
        }
    }

    private var homeRow: some View {
        HStack(spacing: 8) {
            AlarmRing(status: status, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text("Alarm").font(Typeface.caption).foregroundStyle(Palette.text)
                Text(title).font(Typeface.footnote)
                    .foregroundStyle(status == .disarmed || status == .unavailable ? Palette.secondary : titleColor)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("home.alarm.status")
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                switch status {
                case .disarmed:
                    ForEach(AlarmMode.allCases) { mode in
                        Button("Arm \(mode.title)") { onArm(mode) }
                            .accessibilityHint("Opens the arm sheet")
                            .accessibilityIdentifier("home.alarm.arm.\(mode.id)")
                    }
                case .arming:
                    Button("Cancel", action: onCancel)
                        .accessibilityLabel("Cancel arming")
                case .armedHome, .armedAway, .armedNight, .pending, .triggered:
                    Button(action: onOff) { Label("Disarm", systemImage: offImage) }
                        .accessibilityHint(offNote)
                        .accessibilityIdentifier("home.alarm.disarm")
                case .disarming:
                    ProgressView().tint(Palette.control)
                case .unavailable:
                    EmptyView()
                }
            }
            .buttonStyle(HomeAlarmButtonStyle())
            .fixedSize()
            .disabled(isBusy)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: 340, minHeight: 48)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, lineWidth: 1))
        .frame(maxWidth: .infinity)
        .animation(.smooth, value: status)
    }

    /// The outline is compact, but the entire 44-point height accepts taps.
    private struct HomeAlarmButtonStyle: ButtonStyle {
        @Environment(\.isEnabled) private var isEnabled

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .font(Typeface.caption)
                .foregroundStyle(Palette.control)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(configuration.isPressed ? Palette.divider : .clear, in: .rect(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Palette.border, lineWidth: 1))
                .frame(minHeight: 44)
                .contentShape(.rect)
                .opacity(isEnabled ? 1 : 0.4)
        }
    }

    private var securityCard: some View {
        VStack(spacing: tight ? 12 : 16) {
            VStack(spacing: tight ? 8 : 12) {
                AlarmRing(status: status, size: tight ? 64 : 84)
                VStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: tight ? 24 : 28, weight: .semibold))
                        .foregroundStyle(titleColor)
                    Text(subtitle)
                        .font(Typeface.detail)
                        .foregroundStyle(Palette.secondary)
                        .multilineTextAlignment(.center)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
            }
            control
        }
        .padding(.top, tight ? 16 : 22)
        .padding(.bottom, 14)
        .card(border: border)
        .animation(.smooth, value: status)
    }

    private var title: String {
        switch status {
        case .disarmed: "Disarmed"
        case .arming: armingMode.map { "Arming \($0.title)" } ?? "Arming"
        case .armedHome: AlarmMode.home.armedTitle
        case .armedAway: AlarmMode.away.armedTitle
        case .armedNight: "Armed Night"
        case .pending: "Entry Delay"
        case .triggered: compact ? "Triggered" : "Alarm"
        case .disarming: "Turning Off…"
        case .unavailable: compact ? "Unavailable" : "Alarm Unavailable"
        }
    }

    private var subtitle: String {
        switch status {
        case .disarmed: closedSummary
        case .arming: "Leave now. The alarm sets when the panel's countdown ends."
        case .armedHome: "Doors and windows are watched"
        case .armedAway: "Doors, windows and motion are watched"
        case .armedNight: "Armed at the panel"
        case .pending: "A door opened. Turn the alarm off before it sounds."
        case .triggered: cause ?? "The alarm is going off"
        case .disarming: "Waiting for the panel"
        case .unavailable: "Home Assistant can't reach the alarm panel."
        }
    }

    private var titleColor: Color {
        switch status {
        case .triggered: Palette.alarm
        case .pending: Palette.warning
        default: Palette.text
        }
    }

    private var border: Color {
        switch status {
        case .triggered: Palette.alarmBorder
        case .pending: Palette.warningBorder
        default: Palette.border
        }
    }

    @ViewBuilder private var control: some View {
        switch status {
        case .disarmed, .armedHome, .armedAway, .armedNight, .unavailable, .disarming:
            VStack(spacing: 10) {
                ModeControl(status: status, isBusy: isBusy, onArm: onArm, onOff: onOff)
                if status.isArmed {
                    Text(offNote).font(Typeface.footnote).foregroundStyle(Palette.secondary)
                }
            }
            .padding(.horizontal, 14)
        case .arming:
            Button(action: onCancel) {
                if isBusy { ProgressView().tint(Palette.control) } else { Text("Cancel") }
            }
            .buttonStyle(OutlineButtonStyle(tint: Palette.text, minHeight: 44))
            .disabled(isBusy)
            .padding(.horizontal, 14)
            .accessibilityHint("Stops arming the alarm")
        case .pending, .triggered:
            Button(action: onOff) {
                if isBusy { ProgressView().tint(Palette.background) } else { Label(offTitle, systemImage: offImage) }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(isBusy)
            .padding(.horizontal, 14)
        }
    }
}

/// Off / Home / Away, the chosen one white. Off while armed turns the alarm off; Home or Away while
/// disarmed opens the arm sheet. Changing between Home and Away needs the alarm off first.
private struct ModeControl: View {
    let status: AlarmStatus
    let isBusy: Bool
    let onArm: (AlarmMode) -> Void
    let onOff: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            segment("Off", isOn: status == .disarmed, enabled: status.isArmed) { onOff() }
            ForEach(AlarmMode.allCases) { mode in
                segment(mode.title, isOn: status.mode == mode, enabled: status == .disarmed) { onArm(mode) }
            }
        }
        .padding(3)
        .frame(height: 44)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border, lineWidth: 1))
        .disabled(isBusy || status == .unavailable || status == .disarming)
        .opacity(status == .unavailable ? 0.4 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Alarm mode")
    }

    private func segment(_ title: String, isOn: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if isBusy, isOn == false, enabled, title == "Off" {
                    ProgressView().tint(Palette.control)
                } else {
                    Text(title)
                }
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isOn ? (status.isArmed ? Palette.background : .white) : Palette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isOn ? (status.isArmed ? Palette.text : Palette.border) : .clear, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The chosen one can't be pressed again; the others only when they make sense.
        .allowsHitTesting(enabled && !isOn)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(enabled && !isOn ? (title == "Off" ? "Turns the alarm off" : "Opens the arm sheet") : "")
    }
}

/// The ring above the status: outlined when off, filled white when armed, turning while arming,
/// amber for the entry delay and red when the alarm is going off.
struct AlarmRing: View {
    let status: AlarmStatus
    var size: CGFloat = 84
    @State private var turning = false

    var body: some View {
        ZStack {
            switch status {
            case .armedHome, .armedAway, .armedNight:
                Circle().fill(Palette.text)
                Image(systemName: symbol).font(.system(size: 32, weight: .semibold)).foregroundStyle(Palette.background)
            case .arming:
                Circle().strokeBorder(Palette.border, lineWidth: 3)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(Palette.text, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .padding(1.5)
                    .rotationEffect(.degrees(turning ? 360 : 0))
                    .animation(.linear(duration: 1.6).repeatForever(autoreverses: false), value: turning)
                    .onAppear { turning = true }
                Image(systemName: symbol).font(.system(size: 30, weight: .semibold)).foregroundStyle(Palette.text)
            case .pending:
                Circle().strokeBorder(Palette.warning, lineWidth: 3)
                Image(systemName: symbol).font(.system(size: 32, weight: .semibold)).foregroundStyle(Palette.warning)
            case .triggered:
                Circle().fill(Palette.alarm)
                Image(systemName: symbol).font(.system(size: 32, weight: .bold)).foregroundStyle(Palette.background)
            default:
                Circle().strokeBorder(Palette.border, lineWidth: 2)
                Image(systemName: symbol).font(.system(size: 32, weight: .regular))
                    .foregroundStyle(status == .unavailable ? Palette.secondary : Palette.text)
            }
        }
        .frame(width: 84, height: 84)
        .scaleEffect(size / 84)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var symbol: String {
        switch status {
        case .armedHome: "house.fill"
        case .armedAway: "lock.fill"
        case .armedNight: "moon.fill"
        case .arming: "shield"
        case .pending: "door.left.hand.open"
        case .triggered: "exclamationmark"
        case .unavailable: "shield.slash"
        default: "shield"
        }
    }
}

/// Smoke, CO and Heat: how many detectors are clear, or which is sounding.
struct DetectorTiles: View {
    @Environment(HomeStore.self) private var store
    /// Half open on a table the icon sits beside the words, so the tiles stay above the fold.
    @Environment(\.screenLayout) private var layout

    var body: some View {
        HStack(spacing: 10) {
            tile("Smoke", systemImage: "smoke", kind: .smoke)
            tile("CO", systemImage: nil, kind: .carbonMonoxide)
            tile("Heat", systemImage: "thermometer.high", kind: .heat)
        }
    }

    private func tile(_ title: String, systemImage: String?, kind: AlarmZone.Kind) -> some View {
        let detectors = store.alarmDetectors(kind)
        let sounding = !detectors.sounding.isEmpty
        let quiet = detectors.summary == "No reading"
        let stack = layout == .table
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 10))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        return stack {
            ZStack {
                Circle().strokeBorder(sounding ? Palette.alarmBorder : Palette.border, lineWidth: 1)
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 14))
                } else {
                    Text("CO").font(.system(size: 11, weight: .bold))
                }
            }
            .foregroundStyle(sounding ? Palette.alarm : Palette.control)
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typeface.title).foregroundStyle(Palette.text)
                HStack(spacing: 4) {
                    if !quiet {
                        Image(systemName: sounding ? "exclamationmark.triangle.fill" : "checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(sounding ? Palette.alarm : Palette.good)
                    }
                    Text(detectors.summary).font(Typeface.detail)
                        .foregroundStyle(sounding ? Palette.alarm : Palette.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(sounding ? Palette.alarmBorder : Palette.border, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility(title, detectors))
    }

    private func accessibility(_ title: String, _ detectors: AlarmRules.Detectors) -> String {
        if let first = detectors.sounding.first {
            return "\(title): alarm at \(first.name)"
        }
        return "\(title) detectors: \(detectors.summary)"
    }
}

/// Arming: Home or Away, whether anything is open, the two choices the panel takes with an arm, and
/// the button. Open doors and windows are skipped (bypassed) until the alarm is next turned off.
struct ArmSheet: View {
    @State var mode: AlarmMode
    let open: [AlarmZone]
    let autoBypass: Bool
    let doorsAndWindows: Int
    /// Arms, and answers with why it did not, or nil.
    let arm: (AlarmMode, _ silent: Bool, _ noEntryDelay: Bool) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var silent = false
    @State private var noEntryDelay = false
    @State private var isBusy = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Arm the alarm").font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(RoundButtonStyle())
                        .accessibilityLabel("Close")
                }
                SegmentedChoice(options: AlarmMode.allCases.map { ($0.title, $0) }, selection: $mode)
                    .frame(height: 44)
                Text(mode.explanation)
                    .font(Typeface.detail).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                readiness
                VStack(spacing: 0) {
                    option("Silent arming", "No beeps from the panel while you leave", isOn: $silent)
                    Rectangle().fill(Palette.divider).frame(height: 1)
                    option("No entry delay", "The alarm sounds the moment a door opens", isOn: $noEntryDelay)
                }
                .card()
                if let failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(Typeface.detail).foregroundStyle(Palette.alarm)
                }
                Button {
                    Task {
                        isBusy = true
                        failure = await arm(mode, silent, noEntryDelay)
                        isBusy = false
                        if failure == nil { dismiss() }
                    }
                } label: {
                    if isBusy { ProgressView().tint(Palette.background) } else { Text("Arm \(mode.title)") }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isBusy)
                Text("The exit delay starts as soon as you arm.")
                    .font(Typeface.footnote).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Palette.background.ignoresSafeArea())
        .presentationDetents([.height(open.isEmpty ? 560 : 600), .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var readiness: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().strokeBorder(open.isEmpty ? Palette.good.opacity(0.5) : Palette.warningBorder, lineWidth: 1)
                Image(systemName: open.isEmpty ? "checkmark" : "exclamationmark.triangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(open.isEmpty ? Palette.good : Palette.warning)
            }
            .frame(width: 32, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                if open.isEmpty {
                    Text("Ready to arm").font(Typeface.title).foregroundStyle(Palette.text)
                    Text("All \(doorsAndWindows) doors and windows are closed").font(Typeface.detail).foregroundStyle(Palette.secondary)
                } else {
                    Text(AlarmRules.openSummary(open)).font(Typeface.title).foregroundStyle(Palette.text)
                    Text(open.map { [$0.name, $0.placeName].compactMap { $0 }.joined(separator: " · ") }.joined(separator: "\n"))
                        .font(Typeface.detail).foregroundStyle(Palette.secondary)
                    Text(autoBypass ? "The panel will skip \(open.count == 1 ? "it" : "them") until you next turn the alarm off."
                         : "Arming will bypass \(open.count == 1 ? "it" : "them") until you next turn the alarm off.")
                        .font(Typeface.detail).foregroundStyle(Palette.secondary)
                        .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .card(border: open.isEmpty ? Palette.border : Palette.warningBorder)
        .accessibilityElement(children: .combine)
    }

    private func option(_ title: String, _ detail: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typeface.title).foregroundStyle(Palette.text)
                Text(detail).font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
        }
        .toggleStyle(OutlineToggleStyle())
        .frame(minHeight: 62)
    }
}

/// The keypad for the alarm code, when Face ID or Touch ID is not an option: no code kept on this
/// phone yet, the face or finger not recognised, or the kept code no longer right.
struct AlarmKeypad: View {
    let request: KeypadRequest
    let biometry: Biometry
    /// Demo mode's code, shown so it can be tried.
    let demoCode: String?
    /// Disarms with the code; answers with why not, or nil.
    let disarm: (String, _ remember: Bool) async -> AlarmError?

    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var remember = true
    @State private var isBusy = false
    @State private var failure: String?

    private static let length = 4

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Text(request.cancelling ? "Cancel arming" : "Turn the alarm off")
                    .font(.system(size: 19, weight: .semibold)).foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(RoundButtonStyle())
                    .accessibilityLabel("Close")
            }
            VStack(spacing: 8) {
                Text("Enter your alarm code").font(Typeface.title).foregroundStyle(Palette.text)
                HStack(spacing: 18) {
                    ForEach(0..<Self.length, id: \.self) { index in
                        Circle()
                            .fill(index < code.count ? Palette.text : .clear)
                            .overlay(Circle().strokeBorder(Palette.dimBorder, lineWidth: 1.5))
                            .frame(width: 14, height: 14)
                    }
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(code.count) of \(Self.length) digits entered")
                Group {
                    if let failure {
                        Text(failure).foregroundStyle(Palette.alarm)
                    } else if let note = request.note {
                        Text(note).foregroundStyle(Palette.warning)
                    } else if let demoCode {
                        Text("Demo code: \(demoCode)").foregroundStyle(Palette.secondary)
                    } else {
                        Text("Home Assistant checks it before the alarm turns off.").foregroundStyle(Palette.secondary)
                    }
                }
                .font(Typeface.detail)
                .multilineTextAlignment(.center)
                .frame(minHeight: 34, alignment: .top)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 12) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9"], id: \.self) { key($0) }
                Color.clear.frame(height: 60)
                key("0")
                Button {
                    if !code.isEmpty { code.removeLast() }
                } label: {
                    Image(systemName: "delete.left").font(.system(size: 20)).foregroundStyle(Palette.text)
                        .frame(maxWidth: .infinity, minHeight: 60)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete")
            }
            .disabled(isBusy)
            if let name = biometry.name {
                Toggle(isOn: $remember) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use \(name) next time").font(Typeface.title).foregroundStyle(Palette.text)
                        Text("Keeps the code on this \(UIDevice.spokenName) only").font(Typeface.detail).foregroundStyle(Palette.secondary)
                    }
                }
                .toggleStyle(OutlineToggleStyle())
                .frame(minHeight: 56)
                .card()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .overlay { if isBusy { ProgressView().tint(Palette.text).controlSize(.large) } }
        .background(Palette.background.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func key(_ digit: String) -> some View {
        Button {
            guard code.count < Self.length else { return }
            failure = nil
            code.append(digit)
            if code.count == Self.length { submit() }
        } label: {
            Text(digit)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(Palette.text)
                .frame(maxWidth: .infinity, minHeight: 60)
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border, lineWidth: 1))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let entered = code
        Task {
            isBusy = true
            let error = await disarm(entered, remember && biometry.name != nil)
            isBusy = false
            if let error {
                code = ""
                failure = error.message
            } else {
                dismiss()
            }
        }
    }
}
