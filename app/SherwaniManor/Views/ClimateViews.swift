import SwiftUI

// The heating and cooling: the Climate tab, a room's dial, a room's row in the House screen and in
// voice's answers, and the row on Home. Heat or Cool is one setting for the whole house, because the
// rooms share outdoor units, which can't do both at once (see `ClimateRules`).

// MARK: - The Climate tab

/// A tile for each room with a controller, and the whole house's Heat, Cool or Off at the top. A tile
/// opens the room's dial: in a sheet, or beside the tiles on an open iPhone Duo or an iPad on its side.
struct ClimateView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.screenLayout) private var layout
    /// The room whose dial is up in the sheet.
    @State private var open: ClimateUnit?
    /// The room whose dial is beside the tiles, where there is space for both.
    @State private var beside: ClimateUnit?

    private var units: [ClimateUnit] { store.climate.filter { $0.reading.link != .none }.map(\.unit) }

    var body: some View {
        Group {
            if units.isEmpty {
                ScrollView { notSetUp.padding(20).readableWidth() }
            } else if layout == .wide {
                FoldSplit {
                    FoldPanel {
                        ClimateHeader(title: "Climate") { HouseModeMenu() }
                        tiles(columns: 2)
                    }
                } second: {
                    FoldPanel {
                        if let unit = besideUnit {
                            ClimateHeader(title: unit.name) { EmptyView() }
                            ClimateDial(unit: unit).padding(.top, 14)
                        }
                    }
                }
                .toolbar(.hidden, for: .navigationBar)
            } else {
                ScrollView {
                    tiles(columns: layout == .tall ? 3 : 2)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                        .padding(.bottom, 28)
                        .readableWidth()
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { HouseModeMenu(inToolbar: true) }
                }
            }
        }
        .refreshable { await store.refresh() }
        .screenBackground()
        .navigationTitle("Climate")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.checkClimate() }
        .sheet(item: $open) { ClimateSheet(unit: $0) }
        .onChange(of: layout) { _, new in
            // Unfolding the Duo moves the room from the sheet to its place beside the tiles.
            if new == .wide, let unit = open {
                beside = unit
                open = nil
            }
        }
    }

    /// The room chosen, or to begin with the first one that is on.
    private var besideUnit: ClimateUnit? {
        if let beside, units.contains(beside) { return beside }
        return units.first { store.reading($0).isOn } ?? units.first
    }

    private func tiles(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns), spacing: 12) {
            ForEach(units) { unit in
                ClimateTile(unit: unit, isChosen: layout == .wide && unit == besideUnit) {
                    if layout == .wide { beside = unit } else { open = unit }
                }
            }
        }
    }

    private var notSetUp: some View {
        VStack(spacing: 8) {
            Image(systemName: "thermometer.medium").font(.system(size: 32, weight: .light))
            Text("No Controllers Yet").font(Typeface.title).foregroundStyle(Palette.text)
            Text("Rooms show here once a unit's controller is in Home Assistant. The wall thermostats still work.")
                .font(Typeface.detail)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(Palette.secondary)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

/// A title in the middle and a control at the right, for a panel or a sheet with no bar of its own.
private struct ClimateHeader<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                trailing.fixedSize()
            }
            .frame(maxWidth: .infinity)
        }
        .frame(minHeight: 44)
    }
}

/// "Heat ⌄": what the whole house is set to, and a menu to change it.
private struct HouseModeMenu: View {
    @Environment(HomeStore.self) private var store
    /// The toolbar draws its own glass round a control.
    var inToolbar = false

    var body: some View {
        let readings = store.climate.map(\.reading)
        // With only fans running the house is neither off nor heating nor cooling, so nothing is ticked.
        let wall = ClimateRules.wallMode(readings), mode = store.climateMode
        Menu {
            Section("Whole house") {
                ForEach([ClimateMode.heat, .cool, .off], id: \.self) { choice in
                    // Choosing Heat again brings on the rooms that are only waiting for the house.
                    Toggle(choice.title, isOn: Binding(get: { wall == nil && mode == choice },
                                                       set: { _ in store.setClimateMode(choice) }))
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(wall ?? mode.title)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, inToolbar ? 6 : 16)
            .frame(height: inToolbar ? nil : 44)
            .overlay { if !inToolbar { Capsule().strokeBorder(Palette.border, lineWidth: 1) } }
            .contentShape(.capsule)
        }
        .disabled(!store.canSendCommands || !readings.contains(where: \.isConnected))
        .accessibilityLabel("Whole house, set to \(wall ?? mode.title)")
    }
}

/// A room: its name, how warm it is and one line. White while its unit runs, outlined while it waits
/// at temperature, grey when off and amber when something is wrong.
private struct ClimateTile: View {
    @Environment(HomeStore.self) private var store
    let unit: ClimateUnit
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        let reading = store.reading(unit), house = store.climateMode
        let isStuck = store.climateStuck.contains(unit.id)
        let isWrong = ClimateRules.isWrong(reading, isStuck: isStuck, house: house)
        let runs = reading.isRunning && !isWrong
        let line = ClimateRules.line(reading, isStuck: isStuck, house: house)
        let color = runs ? Palette.background : reading.isOn || isWrong ? Palette.text : Palette.secondary
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(unit.name)
                    .font(Typeface.title)
                    .foregroundStyle(color)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(reading.current.map { "\($0)°" } ?? "–")
                    .font(.system(size: 44, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .contentTransition(.numericText(value: Double(reading.current ?? 0)))
                Text(line)
                    .font(Typeface.detail)
                    .foregroundStyle(isWrong ? Palette.warning : runs ? Palette.divider : Palette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(.numericText())
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 180)
            .background(runs ? Palette.text : .clear, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16)
                .strokeBorder(isWrong ? Palette.warningBorder : runs ? Palette.text : Palette.border, lineWidth: 1))
            .overlay {
                if isChosen { RoundedRectangle(cornerRadius: 20).strokeBorder(Palette.text, lineWidth: 2).padding(-5) }
            }
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: reading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([unit.name, reading.current.map { "\($0) degrees" }, line].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint("Shows its temperature control")
    }
}

// MARK: - A room's dial

/// A room's dial, from the bottom of the screen.
private struct ClimateSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppRouter.self) private var router
    let unit: ClimateUnit
    @State private var height: CGFloat = 480

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                ClimateHeader(title: unit.name) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(RoundButtonStyle())
                        .accessibilityLabel("Close")
                }
                ClimateDial(unit: unit)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.height(height)])
        .presentationBackground(Palette.tile)
        .modifier(ClimateFeedback(onSheet: true))
        .onAppear { router.showsClimateRoom = true }
        .onDisappear { router.showsClimateRoom = false }
    }
}

/// The target on a ring with minus and plus, then on or off and the fan. What is wrong is said in a
/// sentence; for a room that is not responding, that is all there is.
private struct ClimateDial: View {
    @Environment(HomeStore.self) private var store
    let unit: ClimateUnit

    var body: some View {
        let reading = store.reading(unit)
        VStack(spacing: 18) {
            if reading.isConnected { ring(reading) }
            if let trouble = store.climateTroubles.first(where: { $0.id == unit.id }) {
                Text(trouble.detail)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.warning)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, reading.isConnected ? 0 : 24)
            }
            if reading.isConnected {
                HStack(spacing: 12) {
                    powerButton(reading)
                    fanMenu(reading)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(!store.canSendCommands)
    }

    private func ring(_ reading: ClimateReading) -> some View {
        let target = reading.hasTarget ? reading.target : nil
        let runs = reading.isRunning && target != nil
        return ZStack {
            ClimateRing(current: runs ? reading.current : nil, target: target)
            VStack(spacing: 0) {
                Text(target == nil ? reading.mode.title : runs ? "\(reading.mode.verb) to" : "Set to")
                    .contentTransition(.opacity)
                Text((target ?? reading.current).map { "\($0)°" } ?? "–")
                    .font(.system(size: 92, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(target == nil ? Palette.secondary : Palette.text)
                    .contentTransition(.numericText(value: Double(target ?? 0)))
                    // Makes up for the degree sign, so the figures look centered in the ring.
                    .padding(.leading, target ?? reading.current == nil ? 0 : 28)
                    .frame(height: 96)
                Text(target == nil ? "now" : reading.current.map { "\($0)° now" } ?? " ")
            }
            .font(Typeface.title)
            .foregroundStyle(Palette.secondary)
            .offset(y: -13)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken(reading, target: target))
            if let target {
                HStack(spacing: 28) {
                    StepButton(unit: unit, target: target, by: -1)
                    StepButton(unit: unit, target: target, by: 1)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 6)
            }
        }
        .frame(width: ClimateRing.size, height: ClimateRing.size)
        .animation(.snappy, value: reading)
    }

    private func spoken(_ reading: ClimateReading, target: Int?) -> String {
        let now = reading.current.map { "\($0) degrees now" }
        let set = target.map { "\(reading.isRunning ? "\(reading.mode.verb) to" : "Set to") \($0) degrees" } ?? reading.mode.title
        return [set, now].compactMap { $0 }.joined(separator: ", ")
    }

    @ViewBuilder private func powerButton(_ reading: ClimateReading) -> some View {
        let house = store.climateMode
        if ClimateRules.disagrees(reading, house: house) {
            // Someone set it to something else on the wall; the way out is to match the house.
            Button("Set to \(house.title)") { store.setClimate(unit, on: true) }
                .buttonStyle(DialButtonStyle())
        } else {
            Button { store.setClimate(unit, on: !reading.isOn) } label: {
                Label(reading.isOn ? "Turn off" : "Turn on", systemImage: "power")
            }
            .buttonStyle(DialButtonStyle())
        }
    }

    private func fanMenu(_ reading: ClimateReading) -> some View {
        // A speed only the wall thermostat sets ("Medium") is shown, with nothing ticked.
        let speed = reading.fan?.capitalized ?? "–"
        return Menu {
            ForEach(ClimateFan.allCases) { fan in
                Toggle(fan.title, isOn: Binding(get: { reading.fan == fan.rawValue }, set: { _ in store.setFan(unit, to: fan) }))
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "fan")
                Text("Fan \(Text(speed).foregroundStyle(Palette.secondary))")
            }
        }
        .menuOrder(.fixed)
        .buttonStyle(DialButtonStyle())
        .disabled(!reading.isOn)
        .accessibilityLabel("Fan, \(speed)")
    }
}

/// The two wide outlined buttons under the dial.
private struct DialButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typeface.title)
            .foregroundStyle(Palette.text)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 60)
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Palette.border, lineWidth: 1))
            .contentShape(.rect(cornerRadius: 16))
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.7 : 1)
    }
}

/// The app's range round three quarters of a circle, with a knob at the target and, while the unit
/// runs, a white arc from the temperature now.
private struct ClimateRing: View {
    /// Nil unless the unit is running.
    let current: Int?
    let target: Int?

    static let size: CGFloat = 310
    private let line: CGFloat = 10

    var body: some View {
        let now = place(current ?? target), knob = place(target)
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(Palette.border, style: StrokeStyle(lineWidth: line, lineCap: .round))
            if current != nil {
                Circle().trim(from: min(now, knob) * 0.75, to: max(now, knob) * 0.75)
                    .stroke(Palette.text, style: StrokeStyle(lineWidth: line, lineCap: .round))
            }
            if target != nil {
                Circle().fill(Palette.text).frame(width: 24, height: 24)
                    .offset(x: Self.size / 2 - 13)
                    .rotationEffect(.degrees(knob * 270))
            }
        }
        .padding(13)
        // The gap is at the bottom, where minus and plus are.
        .rotationEffect(.degrees(135))
        .accessibilityHidden(true)
    }

    /// Where a temperature falls in the range, from 0 to 1.
    private func place(_ degrees: Int?) -> Double {
        let low = ClimateRules.range.lowerBound, high = ClimateRules.range.upperBound
        return Double(ClimateRules.clamp(degrees ?? low) - low) / Double(high - low)
    }
}

/// A round minus or plus that moves a unit's target one degree, within the app's limits.
private struct StepButton: View {
    @Environment(HomeStore.self) private var store
    let unit: ClimateUnit
    let target: Int
    let by: Int

    var body: some View {
        // A target set past the limits on the wall can still be brought back inside them.
        let canMove = by > 0 ? target < ClimateRules.range.upperBound : target > ClimateRules.range.lowerBound
        Button { store.setTarget(unit, to: ClimateRules.clamp(target + by)) } label: {
            Image(systemName: by > 0 ? "plus" : "minus")
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(Palette.text)
                .frame(width: 64, height: 64)
                .overlay(Circle().strokeBorder(Palette.dimBorder, lineWidth: 1))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(!canMove)
        .opacity(canMove ? 1 : 0.4)
        .accessibilityLabel(by > 0 ? "Warmer" : "Cooler")
    }
}

// MARK: - In a room, and in voice's answers

/// A unit in one row: its name, its line and how warm it is. It opens the same dial as its tile.
struct ClimateRow: View {
    @Environment(HomeStore.self) private var store
    let unit: ClimateUnit
    @State private var isOpen = false

    var body: some View {
        let reading = store.reading(unit), house = store.climateMode
        let isStuck = store.climateStuck.contains(unit.id)
        Button { isOpen = true } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(unit.name).font(Typeface.title).foregroundStyle(Palette.text)
                    Text(ClimateRules.line(reading, isStuck: isStuck, house: house))
                        .font(Typeface.detail)
                        .foregroundStyle(ClimateRules.isWrong(reading, isStuck: isStuck, house: house) ? Palette.warning : Palette.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                if let current = reading.current {
                    Text("\(current)°")
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.text)
                        .contentTransition(.numericText(value: Double(current)))
                }
                Chevron()
            }
            .frame(minHeight: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.smooth, value: reading)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows its temperature control")
        .sheet(isPresented: $isOpen) { ClimateSheet(unit: unit) }
    }
}

/// The heating and cooling on a room's screen. Left out of rooms whose unit has no controller.
struct RoomClimateSection: View {
    @Environment(HomeStore.self) private var store
    let roomId: String

    var body: some View {
        if let unit = store.climateUnit(in: roomId), store.reading(unit).link != .none {
            SectionHeading(title: "Climate", small: true)
            // The row carries the unit's name, which says when it is shared ("Dining & Living Room").
            ClimateRow(unit: unit).card()
        }
    }
}

// MARK: - Home

/// The climate on Home in one row: how warm the house is and what is running. It opens the Climate tab.
struct ClimateCard: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        let states = store.climate, troubles = store.climateTroubles
        VStack(alignment: .leading, spacing: 14) {
            SectionHeading(title: "Climate")
            Button { router.open(.climate) } label: {
                HStack(spacing: 12) {
                    IconBadge(systemImage: "thermometer.medium")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ClimateRules.span(states.compactMap(\.reading.current)).map { "\($0) inside" } ?? "No reading")
                            .font(Typeface.title).foregroundStyle(Palette.text)
                            .contentTransition(.numericText())
                        Text(troubles.isEmpty ? ClimateRules.houseLine(states)
                             : troubles.count == 1 ? troubles[0].title : "\(troubles.count) rooms need a look")
                            .font(Typeface.detail)
                            .foregroundStyle(troubles.isEmpty ? Palette.secondary : Palette.warning)
                    }
                    Spacer(minLength: 8)
                    Chevron()
                }
                .frame(minHeight: 72)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the Climate tab")
            .card()
        }
    }
}

/// A tap of feedback for each change, and a word when the house didn't take one. On the app's root,
/// because a change can be made from Climate, from a room, or by voice.
struct ClimateFeedback: ViewModifier {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    /// On a room's sheet, which covers the root's own alert.
    var onSheet = false

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.selection, trigger: store.lastClimateCommand) { _, _ in !onSheet }
            .alert("Not changed", isPresented: Binding(get: { store.climateProblem != nil && router.showsClimateRoom == onSheet },
                                                       set: { if !$0 { store.climateProblem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(store.climateProblem ?? "")
            }
    }
}
