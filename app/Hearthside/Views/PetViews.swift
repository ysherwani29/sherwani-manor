import SwiftUI

/// The Litter-Robot's own screen, opened from the Pets card on Home or from its room: how full the
/// waste drawer is and how much litter is left, the clean cycle and reset buttons, the cat's visits
/// today, the unit's settings, and what it has done today.
///
/// Every reading and setting beyond the levels is optional: a row is left out when Home Assistant
/// has no such entity, so the screen fits whatever the Whisker integration offers.
struct LitterRobotView: View {
    @Environment(HomeStore.self) private var store

    private var isCleaning: Bool { store.state(HouseConfig.litterRobot)?.state == "cleaning" }

    var body: some View {
        let isOnline = store.isAvailable(HouseConfig.litterRobot)
        let code = store.state(HouseConfig.litterRobotStatus)?.state
        let status = isOnline ? PetStatus.litterRobot(code: code) : .offline
        let drawer = store.percentage(HouseConfig.litterRobotDrawer)
        let isFull = (drawer ?? 0) >= 100 || ["dfs", "sdf"].contains(code)
        let isAlmostFull = !isFull && ((drawer ?? 0) >= AlertRules.drawerAlmostFull || ["df1", "df2"].contains(code))
        let drawerTint = isFull ? Palette.alarm : isAlmostFull ? Palette.warning : Palette.text
        let litter = store.percentage(HouseConfig.litterRobotLitterLevel)
        let litterLevel = litter.map(PetStatus.litterLevel)
        let events = store.petEvents(for: HouseConfig.litterRobotStatus)
        let day = LitterDay(events: events)

        PetScreen(title: "Litter-Robot") {
            PetPills(status: status, entityId: HouseConfig.litterRobot)

            if store.isOn(HouseConfig.litterRobotLaserDirty) {
                InfoRow(systemImage: "exclamationmark.triangle", title: "Cat sensor needs cleaning",
                        subtitle: "Wipe the sensor so the litter box can see the cat.", minHeight: 64)
                    .card(border: Palette.warningBorder)
            }

            VStack(alignment: .leading, spacing: 14) {
                PetLevel(title: "Waste drawer", value: drawer, unit: "full", tint: drawerTint,
                         flag: isFull ? "Empty it now" : isAlmostFull ? "Empty it soon" : nil)
                Rectangle().fill(Palette.divider).frame(height: 1)
                VStack(spacing: 6) {
                    ValueRow(key: "Litter",
                             value: litter.map { "\(litterLevel?.title ?? "") · \(Int($0.rounded()))%" } ?? "No reading",
                             valueColor: litterLevel.map { $0.title == "Optimal" ? Palette.text : Palette.warning } ?? Palette.secondary,
                             minHeight: 0)
                    LevelBar(fraction: (litter ?? 0) / 100,
                             tint: litterLevel.map { $0.title == "Optimal" ? Palette.text : Palette.warning } ?? Palette.text)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .card(border: isFull ? Palette.alarmBorder : isAlmostFull ? Palette.warningBorder : Palette.border,
                  padding: EdgeInsets())

            PetActionButton(title: "Start Clean Cycle", busyTitle: "Cleaning…", systemImage: "arrow.triangle.2.circlepath",
                            isBusy: isCleaning, isEnabled: isOnline) {
                store.startLitterCleanCycle()
            }
            PetActionButton(title: "Reset Litter Box", systemImage: "arrow.counterclockwise", isPrimary: false,
                            isEnabled: store.isAvailable(HouseConfig.litterRobotReset),
                            confirmation: ("Reset the litter box?", "Reset Litter Box",
                                           "This clears a fault and may start a clean cycle. Check that the globe is empty first.")) {
                store.resetLitterBox()
            }
            footnote("Reset clears a fault and may start a clean cycle. The app asks first.")

            SectionHeading(title: "Cat", small: true)
            CardRows {
                ValueRow(key: "Last visit", value: day.lastVisit.map { PetFormat.time($0) } ?? "None today",
                         valueColor: day.lastVisit == nil ? Palette.secondary : Palette.text)
                if let weight = store.number(HouseConfig.litterRobotPetWeight) {
                    ValueRow(key: "Weight at last visit", value: PetFormat.weight(weight.value, unit: weight.unit))
                }
                ValueRow(key: "Visits today", value: "\(day.visits)")
                ValueRow(key: "Clean cycles today", value: "\(day.cleanCycles)")
            }

            let choices = [("Clean Cycle Wait", HouseConfig.litterRobotWaitTime), ("Globe Light", HouseConfig.litterRobotGlobeLight),
                           ("Globe Brightness", HouseConfig.litterRobotGlobeBrightness),
                           ("Panel Brightness", HouseConfig.litterRobotPanelBrightness)]
                .filter { store.state($0.1) != nil }
            let hasPanelLock = store.state(HouseConfig.litterRobotPanelLock) != nil
            if !choices.isEmpty || hasPanelLock {
                SectionHeading(title: "Settings", small: true)
                CardRows {
                    ForEach(choices, id: \.1) { choice in
                        PetChoiceRow(title: choice.0, entityId: choice.1)
                    }
                    if hasPanelLock {
                        PetToggleRow(title: "Panel Lock", note: "Stops the buttons on the unit",
                                     entityId: HouseConfig.litterRobotPanelLock)
                    }
                }
            }

            let hopper = store.state(HouseConfig.litterRobotHopper).map { PetFormat.hopper($0.state) }
            let firmware = store.state(HouseConfig.litterRobotFirmware)?.state
            let hasSleep = store.state(HouseConfig.litterRobotSleepStart) != nil
            if hopper != nil || firmware != nil || hasSleep {
                SectionHeading(title: "Device", small: true)
                CardRows {
                    if hasSleep {
                        ValueRow(key: "Sleep mode",
                                 value: PetFormat.sleepMode(start: store.date(HouseConfig.litterRobotSleepStart),
                                                            end: store.date(HouseConfig.litterRobotSleepEnd)))
                    }
                    if let hopper {
                        ValueRow(key: "Litter hopper", value: hopper.title,
                                 valueColor: hopper.needsAttention ? Palette.warning : Palette.text)
                    }
                    if let firmware {
                        ValueRow(key: "Firmware", value: firmware == "on" ? "Update available" : "Up to date",
                                 valueColor: firmware == "on" ? Palette.warning : Palette.text)
                    }
                }
            }

            SectionHeading(title: "Today", small: true)
            PetEventList(items: events, empty: "Nothing yet today.")

            PetFooter(text: "Whisker Litter-Robot 4")
        }
    }
}

/// The feeder's own screen: how much food is left, the last and next feeding, a snack button,
/// what it has dispensed today, and the unit's settings. Rows are left out when Home Assistant has
/// no such entity.
struct FeederView: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        let isOnline = store.isAvailable(HouseConfig.feederFood)
        let food = store.percentage(HouseConfig.feederFood)
        let isLow = (food ?? 100) < AlertRules.foodLow
        let last = store.date(HouseConfig.feederLastFeeding)
        let next = store.date(HouseConfig.feederNextFeeding)
        let dispensed = store.number(HouseConfig.feederDispensedToday)
        let events = store.petEvents(for: HouseConfig.feederLastFeeding)

        PetScreen(title: "Feeder") {
            PetPills(status: PetStatus.feeder(isAvailable: isOnline), entityId: HouseConfig.feederFood)

            VStack(alignment: .leading, spacing: 14) {
                PetLevel(title: "Food", value: food, unit: "left", tint: isLow ? Palette.warning : Palette.text,
                         flag: isLow ? "Refill it soon" : nil)
                Rectangle().fill(Palette.divider).frame(height: 1)
                HStack(alignment: .top, spacing: 12) {
                    feeding("Last feeding", last)
                    if store.state(HouseConfig.feederNextFeeding) != nil { feeding("Next feeding", next) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .card(border: isLow ? Palette.warningBorder : Palette.border, padding: EdgeInsets())

            PetActionButton(title: "Give a Snack", systemImage: "fork.knife",
                            isEnabled: store.isAvailable(HouseConfig.feederSnack)) {
                store.giveSnack()
            }
            footnote("A snack is a small extra portion, on top of the scheduled meals.")

            SectionHeading(title: "Today", small: true)
            if dispensed == nil && events.isEmpty {
                PetEventList(items: [], empty: "Nothing dispensed yet today.")
            } else {
                CardRows {
                    if let dispensed { ValueRow(key: "Dispensed today", value: PetFormat.cups(dispensed.value)) }
                    ForEach(events.prefix(PetEventList.limit)) { ActivityRow(item: $0) }
                    if events.count > PetEventList.limit { PetEarlierRow(count: events.count - PetEventList.limit) }
                }
            }

            let hasMealSize = store.state(HouseConfig.feederMealSize) != nil
            let switches = [
                ("Gravity Mode", "Keeps the bowl full instead of meals", HouseConfig.feederGravityMode),
                ("Night Light", "Lights the bowl in the dark", HouseConfig.feederNightLight),
                ("Panel Lock", "Stops the buttons on the unit", HouseConfig.feederPanelLock),
            ].filter { store.state($0.2) != nil }
            if hasMealSize || !switches.isEmpty {
                SectionHeading(title: "Settings", small: true)
                CardRows {
                    if hasMealSize { PetChoiceRow(title: "Meal Size", entityId: HouseConfig.feederMealSize) }
                    ForEach(switches, id: \.2) { item in
                        let isGravity = item.2 == HouseConfig.feederGravityMode
                        PetToggleRow(title: item.0, note: item.1, entityId: item.2,
                                     confirmation: isGravity
                                        ? ("Turn on Gravity Mode?", "Turn On",
                                           "The feeder keeps the bowl full and stops following the meal schedule.")
                                        : nil)
                    }
                }
            }

            PetFooter(text: "Whisker Feeder-Robot")
        }
    }

    private func feeding(_ title: String, _ date: Date?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(Typeface.detail).foregroundStyle(Palette.secondary)
            Text(date.map { PetFormat.time($0) } ?? "No reading")
                .font(Typeface.value)
                .foregroundStyle(date == nil ? Palette.secondary : Palette.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Parts the two screens share

/// The frame of a pet screen: a scrolling column on the app's ground, with today's pet events loaded.
private struct PetScreen<Content: View>: View {
    @Environment(HomeStore.self) private var store
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .readableWidth()
        }
        .screenBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task { await store.loadPetEvents() }
    }
}

/// The device's status and the room it is in.
private struct PetPills: View {
    let status: DeviceStatus
    let entityId: String

    var body: some View {
        HStack(spacing: 6) {
            Pill(title: status.title, dot: dot)
            if let place = RoomDevices.place(of: entityId) { Pill(title: place) }
        }
    }

    private var dot: Color {
        switch status.tint {
        case .blue: Palette.good
        case .orange: Palette.warning
        case .red: Palette.alarm
        default: Palette.secondary
        }
    }
}

/// A large reading over a thin bar ("86% full"), with an optional flag when it needs someone.
private struct PetLevel: View {
    let title: String
    let value: Double?
    /// The word after the number: "full", "left".
    let unit: String
    var tint: Color = Palette.text
    var flag: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Typeface.key).foregroundStyle(Palette.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(value.map { "\(Int($0.rounded()))%" } ?? "No reading")
                        .font(.system(size: value == nil ? 22 : 44, weight: .semibold))
                        .foregroundStyle(value == nil ? Palette.secondary : tint)
                        .contentTransition(.numericText())
                        .animation(.smooth, value: value)
                    if value != nil { Text(unit).font(Typeface.key).foregroundStyle(Palette.secondary) }
                    Spacer(minLength: 8)
                    if let flag {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle").font(.system(size: 12, weight: .semibold))
                            Text(flag).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(tint)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .overlay(Capsule().strokeBorder(tint.opacity(0.6), lineWidth: 1))
                        .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 8 }
                    }
                }
            }
            LevelBar(fraction: (value ?? 0) / 100, tint: tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([value.map { "\(Int($0.rounded())) percent \(unit)" } ?? "No reading", flag].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A button that sends an action to the device. It shows a tick for a moment once the request is
/// sent; the device's own state on the screen shows when it has actually done it.
private struct PetActionButton: View {
    let title: String
    var busyTitle: String? = nil
    let systemImage: String
    var isPrimary = true
    var isBusy = false
    var isEnabled = true
    /// When set, the button asks before acting.
    var confirmation: (title: String, confirm: String, message: String)? = nil
    let action: () -> Void

    @State private var asks = false
    @State private var sent = 0
    @State private var showsTick = false

    var body: some View {
        let button = Button {
            if confirmation == nil { run() } else { asks = true }
        } label: {
            Label(isBusy ? (busyTitle ?? title) : showsTick ? "Sent" : title, systemImage: showsTick && !isBusy ? "checkmark" : systemImage)
                .contentTransition(.opacity)
        }
        Group {
            if isPrimary { button.buttonStyle(PrimaryButtonStyle()) } else { button.buttonStyle(OutlineButtonStyle()) }
        }
        .disabled(!isEnabled || isBusy)
        .sensoryFeedback(.success, trigger: sent)
        .confirmationDialog(confirmation?.title ?? "", isPresented: $asks, titleVisibility: .visible) {
            Button(confirmation?.confirm ?? "OK") { run() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation?.message ?? "")
        }
    }

    private func run() {
        action()
        sent += 1
        withAnimation { showsTick = true }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { showsTick = false }
        }
    }
}

/// A setting with a few choices: the row shows the current one and opens a menu of them all.
private struct PetChoiceRow: View {
    @Environment(HomeStore.self) private var store
    let title: String
    let entityId: String
    /// The choice just made, shown until Home Assistant reports it (or a few seconds pass).
    @State private var pending: String?

    var body: some View {
        let reported = store.state(entityId)?.state ?? ""
        let current = pending ?? reported
        Menu {
            ForEach(Self.ordered(store.options(entityId)), id: \.self) { option in
                Button {
                    choose(option)
                } label: {
                    if option == current {
                        Label(PetFormat.option(option, for: entityId), systemImage: "checkmark")
                    } else {
                        Text(PetFormat.option(option, for: entityId))
                    }
                }
            }
        } label: {
            InfoRow(title: title) {
                HStack(spacing: 8) {
                    Text(PetFormat.option(current, for: entityId))
                        .font(Typeface.detail).foregroundStyle(Palette.secondary)
                        .contentTransition(.opacity)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!store.isAvailable(entityId))
        .accessibilityLabel(title)
        .accessibilityValue(PetFormat.option(current, for: entityId))
        .onChange(of: reported) { pending = nil }
    }

    private func choose(_ option: String) {
        pending = option
        store.choose(option, for: entityId)
        Task {
            try? await Task.sleep(for: .seconds(8))
            pending = nil
        }
    }

    /// Numbers smallest first; words in Home Assistant's order.
    static func ordered(_ options: [String]) -> [String] {
        let numbers = options.compactMap(Double.init)
        guard numbers.count == options.count else { return options }
        return options.sorted { (Double($0) ?? 0) < (Double($1) ?? 0) }
    }
}

/// A setting that is on or off, with a line saying what it does.
private struct PetToggleRow: View {
    @Environment(HomeStore.self) private var store
    let title: String
    let note: String
    let entityId: String
    /// When set, turning the switch on asks first.
    var confirmation: (title: String, confirm: String, message: String)? = nil
    /// The position just chosen, shown until Home Assistant reports it (or a few seconds pass).
    @State private var pending: Bool?
    @State private var asks = false

    var body: some View {
        let reported = store.isOn(entityId)
        Toggle(isOn: Binding(get: { pending ?? reported }, set: { isOn in
            if isOn, confirmation != nil { asks = true } else { set(isOn) }
        })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Typeface.title).foregroundStyle(Palette.text)
                Text(note).font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
        }
        .toggleStyle(OutlineToggleStyle())
        .frame(minHeight: 60)
        .disabled(!store.isAvailable(entityId))
        .opacity(store.isAvailable(entityId) ? 1 : 0.5)
        .onChange(of: reported) { pending = nil }
        .confirmationDialog(confirmation?.title ?? "", isPresented: $asks, titleVisibility: .visible) {
            Button(confirmation?.confirm ?? "OK") { set(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(confirmation?.message ?? "")
        }
    }

    private func set(_ isOn: Bool) {
        guard isOn != store.isOn(entityId) else { return }
        pending = isOn
        store.toggle(entityId)
        Task {
            try? await Task.sleep(for: .seconds(8))
            pending = nil
        }
    }
}

/// Today's newest lines for one device, or a line saying there are none. A busy day is cut short,
/// with a count of the rest: the Activity page has them all.
private struct PetEventList: View {
    let items: [ActivityItem]
    let empty: String
    static let limit = 6

    var body: some View {
        if items.isEmpty {
            Text(empty)
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
                .card()
        } else {
            CardRows {
                ForEach(items.prefix(Self.limit)) { ActivityRow(item: $0) }
                if items.count > Self.limit { PetEarlierRow(count: items.count - Self.limit) }
            }
        }
    }
}

/// "12 earlier today", closing a list that was cut short.
private struct PetEarlierRow: View {
    let count: Int

    var body: some View {
        Text("\(count) earlier today, in Settings › Activity")
            .font(Typeface.detail)
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// The make and model, small and centered at the foot of the screen.
private struct PetFooter: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Typeface.footnote)
            .foregroundStyle(Palette.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }
}
