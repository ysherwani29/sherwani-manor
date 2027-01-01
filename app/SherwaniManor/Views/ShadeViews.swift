import SwiftUI

// MARK: - One shade

/// One shade's own screen, opened from its room or the Shades screen: how far open it is, a window
/// to drag to any height, open, stop and close, preset heights, its battery, and what it has done
/// lately. When the battery is low the battery comes first.
struct ShadeView: View {
    @Environment(HomeStore.self) private var store
    let shade: Shade

    /// Where the finger is while dragging the window. The shade is sent there when the finger lifts.
    @State private var dragPosition: Int?
    /// The height last sent, shown while the shade moves toward it.
    @State private var sentTarget: Int?
    @State private var events: [ActivityItem] = []
    @State private var lastCharged: Date?
    @State private var historyLoaded = false

    /// Everything that decides when to load the history again: the connection, and each change of
    /// the shade's state (it has stopped somewhere new).
    private struct HistoryKey: Hashable {
        let isLive: Bool
        let state: String?
    }

    var body: some View {
        let reading = store.reading(shade)
        let battery = store.battery(shade)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Pill(title: [shade.roomName, shade.floor?.name].compactMap { $0 }.joined(separator: " · "))
                    Pill(title: reading.isAvailable ? "Connected" : "Not responding",
                         dot: reading.isAvailable ? Palette.good : Palette.secondary)
                }
                if battery.isLow { batterySection(battery) }
                controls(reading)
                presets(reading)
                if !battery.isLow { batterySection(battery) }
                details(reading)
                recent
                Text("SmartWings roller shade · Matter over Thread")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle(shade.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .sensoryFeedback(.selection, trigger: store.lastShadeCommand)
        .onChange(of: reading.isMoving) { _, isMoving in if !isMoving { sentTarget = nil } }
        .task(id: HistoryKey(isLive: store.isDemo || store.status == .connected, state: store.state(shade.id)?.state)) {
            let history = await store.shadeHistory(shade)
            events = history.events.map(withoutShadeName)
            lastCharged = history.lastCharged
            historyLoaded = true
        }
    }

    // MARK: Position

    private func controls(_ reading: ShadeReading) -> some View {
        let shown = dragPosition ?? reading.position
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Shade").font(Typeface.key).foregroundStyle(Palette.secondary)
                    readout(shown, isAvailable: reading.isAvailable)
                }
                Spacer(minLength: 8)
                if reading.isMoving, dragPosition == nil {
                    Pill(title: movingText(reading), dot: Palette.text)
                        .padding(.bottom, 6)
                        .transition(.opacity)
                }
            }
            .frame(minHeight: 68, alignment: .bottom)
            .animation(.smooth, value: reading.isMoving)

            HStack(alignment: .top, spacing: 16) {
                window(reading, shown: shown)
                VStack(spacing: 12) {
                    Button { store.openShades([shade]) } label: { Label("Open", systemImage: "arrow.up.to.line") }
                        .buttonStyle(ShadeButtonStyle())
                    Button { store.stopShades([shade]) } label: { Label("Stop", systemImage: "stop.fill") }
                        .buttonStyle(ShadeButtonStyle(isOn: reading.isMoving))
                    Button { store.closeShades([shade]) } label: { Label("Close", systemImage: "arrow.down.to.line") }
                        .buttonStyle(ShadeButtonStyle())
                }
                .disabled(!reading.isAvailable)
            }
            footnote("Drag the window up or down to set any height.")
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 18, trailing: 18))
        .card(padding: EdgeInsets())
    }

    /// "65% open", "Closed", or why there is no number.
    private func readout(_ position: Int?, isAvailable: Bool) -> some View {
        Group {
            if !isAvailable || position == nil {
                Text(isAvailable ? "No reading" : "Not responding")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .frame(minHeight: 48, alignment: .bottom)
            } else if let position {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(position == 0 ? "Closed" : "\(position)%")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .contentTransition(.numericText(value: Double(position)))
                    if position > 0 { Text(" open").font(Typeface.key).foregroundStyle(Palette.secondary) }
                }
                .animation(.smooth, value: position)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func movingText(_ reading: ShadeReading) -> String {
        let verb = reading.motion == .opening ? "Opening" : "Closing"
        guard let sentTarget, ![0, 100].contains(sentTarget) else { return "\(verb)…" }
        return "\(verb) to \(sentTarget)%…"
    }

    /// The window, which follows the finger: drag its bottom edge to any height.
    private func window(_ reading: ShadeReading, shown: Int?) -> some View {
        WindowGlyph(position: Double(shown ?? 0), size: .large, isOffline: !reading.isAvailable)
            .animation(dragPosition == nil ? .smooth : nil, value: shown)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard reading.isAvailable else { return }
                        // The glass runs from 20 to 220 points down the picture.
                        dragPosition = ShadeRules.position(atY: value.location.y, top: 20, bottom: 220)
                    }
                    .onEnded { _ in
                        if let target = dragPosition { send(target) }
                        dragPosition = nil
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(shade.title) shade height")
            .accessibilityValue(reading.text)
            .accessibilityHint(reading.isAvailable ? "Swipe up or down to raise or lower it by a tenth" : "")
            .accessibilityAdjustableAction { direction in
                guard reading.isAvailable, let position = reading.position else { return }
                switch direction {
                case .increment: send(min(100, (position / 10 + 1) * 10))
                case .decrement: send(max(0, ((position + 9) / 10 - 1) * 10))
                @unknown default: break
                }
            }
    }

    private func send(_ position: Int) {
        sentTarget = position
        store.setShades([shade], position: position)
    }

    private func presets(_ reading: ShadeReading) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeading(title: "Set to", small: true)
            HStack(spacing: 6) {
                ForEach(ShadeRules.presets, id: \.self) { position in
                    ChipButton(title: ShadeRules.presetTitle(position),
                               isOn: !reading.isMoving && reading.position == position) {
                        send(position)
                    }
                }
            }
            .disabled(!reading.isAvailable)
        }
    }

    // MARK: Battery

    @ViewBuilder private func batterySection(_ battery: ShadeBattery) -> some View {
        SectionHeading(title: "Battery", small: true)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .bottom) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(battery.text)
                        .font(.system(size: battery.level == nil ? 22 : 44, weight: .semibold))
                        .foregroundStyle(battery.level == nil ? Palette.secondary : battery.isLow ? Palette.warning : Palette.text)
                    if battery.level != nil {
                        Text(battery.isLow ? " left" : " charged").font(Typeface.key).foregroundStyle(Palette.secondary)
                    }
                }
                Spacer(minLength: 8)
                Pill(title: battery.isLow ? "Charge soon" : battery.status, dot: batteryDot(battery))
                    .padding(.bottom, 6)
            }
            LevelBar(fraction: (battery.level ?? 0) / 100, tint: battery.isLow ? Palette.warning : Palette.text)
            Rectangle().fill(Palette.divider).frame(height: 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("Last charged").font(Typeface.detail).foregroundStyle(Palette.secondary)
                Text(lastChargedText(battery))
                    .font(Typeface.value)
                    .foregroundStyle(lastCharged == nil && !battery.isCharging ? Palette.secondary : Palette.text)
            }
            .accessibilityElement(children: .combine)
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 18, trailing: 18))
        .card(border: battery.isLow ? Palette.warningBorder : Palette.border, padding: EdgeInsets())
        .accessibilityElement(children: .combine)
        footnote("Charge it from the port on the motor end of the roller. The app warns you below \(Int(ShadeRules.lowBattery))%.")
    }

    private func batteryDot(_ battery: ShadeBattery) -> Color {
        if battery.isLow { return Palette.warning }
        return battery.level == nil && !battery.isCharging ? Palette.secondary : Palette.good
    }

    private func lastChargedText(_ battery: ShadeBattery) -> String {
        if battery.isCharging { return "Charging now" }
        guard historyLoaded else { return "…" }
        guard let lastCharged else { return "Not in the last 10 days" }
        if Calendar.current.isDateInToday(lastCharged) { return "Today" }
        if Calendar.current.isDateInYesterday(lastCharged) { return "Yesterday" }
        return lastCharged.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: Details and history

    @ViewBuilder private func details(_ reading: ShadeReading) -> some View {
        SectionHeading(title: "Details", small: true)
        CardRows {
            ValueRow(key: "Room", value: shade.roomName)
            if let floor = shade.floor { ValueRow(key: "Floor", value: floor.name) }
            ValueRow(key: "Connection", value: reading.isAvailable ? "Thread" : "Not responding",
                     valueColor: reading.isAvailable ? Palette.text : Palette.secondary)
        }
    }

    @ViewBuilder private var recent: some View {
        SectionHeading(title: "Recent", small: true)
        if events.isEmpty {
            Text(historyLoaded ? "Nothing in the last 10 days." : "Loading…")
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
                .card()
        } else {
            CardRows {
                ForEach(events.prefix(6)) { ActivityRow(item: $0) }
            }
        }
    }

    /// On the shade's own screen its lines need no name: "Opened", with the day when it was not today.
    private func withoutShadeName(_ item: ActivityItem) -> ActivityItem {
        var title = item.title
        if title.hasPrefix(shade.fullName + " ") {
            let rest = title.dropFirst(shade.fullName.count + 1)
            title = rest.prefix(1).uppercased() + rest.dropFirst()
        }
        let calendar = Calendar.current
        let day: String? = calendar.isDateInToday(item.date) ? nil
            : calendar.isDateInYesterday(item.date) ? "Yesterday"
            : item.date.formatted(.dateTime.weekday(.wide))
        return ActivityItem(id: item.id, date: item.date, kind: item.kind, title: title,
                            detail: day ?? item.detail, systemImage: item.systemImage)
    }
}

/// The tall outlined buttons beside the window. `isOn` fills it white, for Stop while the shade moves.
private struct ShadeButtonStyle: ButtonStyle {
    var isOn = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isOn ? Palette.background : Palette.control)
            // Three of these, 12 apart, stand as tall as the window beside them.
            .frame(maxWidth: .infinity, minHeight: 69)
            .background(isOn ? Palette.text : configuration.isPressed ? Palette.divider : .clear, in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isOn ? Palette.text : Palette.border, lineWidth: 1))
            .contentShape(.rect(cornerRadius: 12))
            .opacity(isEnabled ? (configuration.isPressed && isOn ? 0.75 : 1) : 0.4)
            .animation(.smooth, value: isOn)
    }
}

/// A shade's battery: a battery symbol filled to about its level, and the percentage. Amber when low.
struct BatteryLabel: View {
    let battery: ShadeBattery

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: battery.systemImage).font(.system(size: 13, weight: .medium))
            Text(battery.text).font(Typeface.detail).monospacedDigit()
        }
        .foregroundStyle(battery.isLow ? Palette.warning : Palette.secondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(battery.text)\(battery.isLow ? ", low" : battery.isCharging ? ", charging" : "")")
    }
}

// MARK: - A room's shades

/// A room's shades: buttons to set them all to one height, then a card for each window with its
/// picture, state and battery (opening the shade's screen), a slider and close and open buttons.
/// On the room screen and on the screen for one room's shades.
struct RoomShadesSection: View {
    @Environment(HomeStore.self) private var store
    let roomId: String
    var heading = "Shades"

    var body: some View {
        let shades = store.shades(in: roomId)
        if !shades.isEmpty {
            if shades.count > 1 { setAll(shades) }
            SectionHeading(title: heading, note: shades.count == 1 ? "1 window" : "\(shades.count) windows", small: true)
            ForEach(shades) { ShadeCard(shade: $0) }
        }
    }

    private func setAll(_ shades: [Shade]) -> some View {
        let readings = shades.map { store.reading($0) }
        let isAvailable = readings.contains(where: \.isAvailable)
        return VStack(alignment: .leading, spacing: 12) {
            Text(shades.count == 2 ? "Set both shades" : "Set all \(shades.count) shades")
                .font(Typeface.key).foregroundStyle(Palette.secondary)
            HStack(spacing: 6) {
                ForEach(ShadeRules.presets, id: \.self) { position in
                    ChipButton(title: ShadeRules.presetTitle(position),
                               isOn: readings.allSatisfy { !$0.isMoving && $0.position == position }) {
                        store.setShades(shades, position: position)
                    }
                    .accessibilityLabel("\(ShadeRules.presetTitle(position)), every shade in the room")
                }
            }
            .disabled(!isAvailable)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .card(padding: EdgeInsets())
    }
}

/// One window in a room: its picture, state and battery (tap for the shade's screen), then a
/// slider that sends the height when the finger lifts, between close and open buttons that turn
/// into Stop while the shade moves that way.
private struct ShadeCard: View {
    @Environment(HomeStore.self) private var store
    let shade: Shade

    @State private var sliderValue: Double?
    @State private var isSliding = false

    var body: some View {
        let reading = store.reading(shade)
        let battery = store.battery(shade)
        let shown = sliderValue.map { Int($0.rounded()) } ?? reading.position
        VStack(spacing: 12) {
            NavigationLink { ShadeView(shade: shade) } label: {
                HStack(spacing: 14) {
                    WindowGlyph(position: Double(shown ?? 0), size: .card,
                                frame: battery.isLow ? Palette.warning : nil, isOffline: !reading.isAvailable)
                        .animation(.smooth, value: shown)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shade.title).font(Typeface.title).foregroundStyle(Palette.text)
                        Text(sliderValue != nil ? ShadeReading(position: shown).text : reading.detail)
                            .font(Typeface.detail)
                            .foregroundStyle(reading.isMoving ? Palette.text : Palette.secondary)
                            .contentTransition(.numericText())
                    }
                    Spacer(minLength: 8)
                    BatteryLabel(battery: battery)
                    Chevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the shade")

            HStack(spacing: 10) {
                let closing = reading.motion == .closing, opening = reading.motion == .opening
                Button {
                    if closing { store.stopShades([shade]) } else { store.closeShades([shade]) }
                } label: {
                    Image(systemName: closing ? "stop.fill" : "arrow.down.to.line")
                }
                .buttonStyle(RoundButtonStyle(isOn: closing))
                .accessibilityLabel(closing ? "Stop the \(shade.title) shade" : "Close the \(shade.title) shade")

                Slider(value: Binding(get: { sliderValue ?? Double(reading.position ?? 0) },
                                      set: { value in
                                          sliderValue = value
                                          // VoiceOver moves the slider without a drag: send each step.
                                          if !isSliding { commit() }
                                      }),
                       // No step: iOS draws a tick line under a stepped slider. The value is rounded when sent.
                       in: 0...100) {
                    Text("\(shade.title) shade height")
                } onEditingChanged: { editing in
                    isSliding = editing
                    if !editing { commit() }
                }
                .tint(Palette.text)
                .accessibilityValue(sliderValue.map { "\(Int($0)) percent open" } ?? reading.text)

                Button {
                    if opening { store.stopShades([shade]) } else { store.openShades([shade]) }
                } label: {
                    Image(systemName: opening ? "stop.fill" : "arrow.up.to.line")
                }
                .buttonStyle(RoundButtonStyle(isOn: opening))
                .accessibilityLabel(opening ? "Stop the \(shade.title) shade" : "Open the \(shade.title) shade")
            }
            .disabled(!reading.isAvailable)
            .opacity(reading.isAvailable ? 1 : 0.4)
        }
        .padding(14)
        .card(border: battery.isLow ? Palette.warningBorder : Palette.border, padding: EdgeInsets())
        .sensoryFeedback(.selection, trigger: store.lastShadeCommand)
    }

    private func commit() {
        guard let value = sliderValue else { return }
        sliderValue = nil
        let position = Int(value.rounded())
        if position != store.reading(shade).position { store.setShades([shade], position: position) }
    }
}

/// One room's shades on their own screen, opened from the Shades screen.
struct ShadesRoomView: View {
    @Environment(HomeStore.self) private var store
    let roomId: String

    var body: some View {
        let place = HouseLayout.room(id: roomId)
        let count = store.shades(in: roomId).count
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    if let floor = place?.1 { Pill(title: floor.name) }
                    Pill(title: count == 1 ? "1 shade" : "\(count) shades")
                }
                RoomShadesSection(roomId: roomId, heading: "Windows")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle(place?.0.name ?? "Shades")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

// MARK: - Every shade

/// Every shade in the house: how many are open, Open All, Close All and Stop, any battery that needs
/// charging, and each room's shades by floor with open and close buttons.
struct ShadesView: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        let shades = HouseConfig.shades
        let low = shades.filter { store.battery($0).isLow && store.reading($0).isAvailable }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Pill(title: ShadeRules.countSummary(shades.map { store.reading($0) }))
                    if !low.isEmpty {
                        Pill(title: low.count == 1 ? "1 battery low" : "\(low.count) batteries low",
                             systemImage: "exclamationmark.triangle", iconTint: Palette.warning)
                    }
                }
                OpenCloseAllButtons(showsStop: true)
                ForEach(low) { shade in
                    NavigationLink { ShadeView(shade: shade) } label: { LowBatteryRow(shade: shade) }
                        .buttonStyle(.plain)
                }
                ForEach(ShadeFloors.floors) { floor in
                    let rooms = ShadeFloors.rooms(on: floor)
                    let count = rooms.reduce(0) { $0 + store.shades(in: $1.id).count }
                    SectionHeading(title: floor.name, note: count == 1 ? "1 shade" : "\(count) shades", small: true)
                    CardRows {
                        ForEach(rooms) { room in RoomShadesRow(room: room) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Shades")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

/// The floors and rooms that have shades, in the house's order.
enum ShadeFloors {
    static var floors: [Floor] { HouseLayout.floors.filter { !rooms(on: $0).isEmpty } }

    /// Every room with shades, floor by floor.
    static var rooms: [Room] { floors.flatMap { rooms(on: $0) } }

    static func rooms(on floor: Floor) -> [Room] {
        HouseLayout.listedRooms(on: floor).filter { room in HouseConfig.shades.contains { $0.room == room.id } }
    }
}

/// A room on the Shades screen: its name and its shades in a few words (opening its own screen),
/// and buttons that open or close all of them.
private struct RoomShadesRow: View {
    @Environment(HomeStore.self) private var store
    let room: Room

    var body: some View {
        let shades = store.shades(in: room.id)
        HStack(spacing: 8) {
            NavigationLink { ShadesRoomView(roomId: room.id) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(room.name).font(Typeface.title).foregroundStyle(Palette.text)
                    Text(ShadeRules.roomSummary(shades.map { ($0, store.reading($0)) }))
                        .font(Typeface.detail).foregroundStyle(Palette.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the room's shades")
            Button { store.openShades(shades) } label: { Image(systemName: "arrow.up.to.line") }
                .buttonStyle(RoundButtonStyle())
                .accessibilityLabel("Open the \(room.name) shades")
            Button { store.closeShades(shades) } label: { Image(systemName: "arrow.down.to.line") }
                .buttonStyle(RoundButtonStyle())
                .accessibilityLabel("Close the \(room.name) shades")
        }
        .frame(minHeight: 64)
        .sensoryFeedback(.selection, trigger: store.lastShadeCommand)
    }
}

/// "Shade battery low · Primary Bedroom · Middle · 9%", in amber, opening the shade.
private struct LowBatteryRow: View {
    @Environment(HomeStore.self) private var store
    let shade: Shade

    var body: some View {
        let battery = store.battery(shade)
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Palette.warning)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text("Shade battery low").font(Typeface.title).foregroundStyle(Palette.text)
                Text([shade.place, battery.level.map { "\(Int($0.rounded()))%" }].compactMap { $0 }.joined(separator: " · "))
                    .font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            Chevron()
        }
        .padding(.vertical, 12)
        .card(border: Palette.warningBorder)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the shade")
    }
}

/// Open All and Close All, side by side, and on the Shades screen a Stop that halts every shade.
/// Stop is always enabled: a shade can start moving before Home Assistant reports it. Shades that
/// are not responding are left out.
private struct OpenCloseAllButtons: View {
    @Environment(HomeStore.self) private var store
    var showsStop = false

    var body: some View {
        HStack(spacing: 10) {
            Button { store.openShades(HouseConfig.shades) } label: { Label("Open All", systemImage: "arrow.up.to.line") }
            Button { store.closeShades(HouseConfig.shades) } label: { Label("Close All", systemImage: "arrow.down.to.line") }
            if showsStop {
                Button { store.stopShades(HouseConfig.shades) } label: { Label("Stop", systemImage: "stop.fill") }
                    .accessibilityLabel("Stop all shades")
            }
        }
        .buttonStyle(OutlineButtonStyle())
        .sensoryFeedback(.selection, trigger: store.lastShadeCommand)
    }
}

// MARK: - Home

/// The shades on Home: a heading that opens the Shades screen, each room's shades in a few words
/// with a small picture of each window (opening the room's shades), then Open All and Close All.
/// Low batteries are on their own alert cards at the top of Home.
struct ShadesCard: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        let shades = HouseConfig.shades
        let open = shades.filter { store.reading($0).isOpen }.count
        VStack(alignment: .leading, spacing: 14) {
            NavigationLink { ShadesView() } label: {
                SectionHeading(title: "Shades", note: "\(open) of \(shades.count) open", chevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Shows every shade and battery")
            CardRows {
                ForEach(ShadeFloors.rooms) { room in
                    let inRoom = store.shades(in: room.id)
                    NavigationLink { ShadesRoomView(roomId: room.id) } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(room.name).font(Typeface.title).foregroundStyle(Palette.text)
                                Text(ShadeRules.roomSummary(inRoom.map { ($0, store.reading($0)) }))
                                    .font(Typeface.detail).foregroundStyle(Palette.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 4) {
                                ForEach(inRoom) { shade in
                                    let reading = store.reading(shade)
                                    WindowGlyph(position: Double(reading.position ?? 0), size: .mini,
                                                frame: store.battery(shade).isLow ? Palette.warning : nil,
                                                isOffline: !reading.isAvailable)
                                }
                            }
                            Chevron()
                        }
                        .frame(minHeight: 56)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Shows the room's shades")
                }
            }
            OpenCloseAllButtons()
        }
    }
}
