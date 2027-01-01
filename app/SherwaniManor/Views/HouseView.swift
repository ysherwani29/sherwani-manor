import SwiftUI

/// The house in 3D with its rooms listed by floor. Choosing a floor opens its cutaway.
/// Choosing a room (from the list, or by tapping it on the open floor) flies to it and lists its
/// devices. Back returns from a room to the list it came from; reset returns to the whole house.
struct HouseView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.screenLayout) private var layout
    @AppStorage(Preference.showPresenceSensors) private var showsSensors = false
    @AppStorage(Preference.parlorFurniture) private var furniture = true
    @AppStorage(Preference.parlorPendants) private var pendants = true
    @State private var overhead = false
    @State private var nook = false
    @State private var showsFeeder = false
    @State private var focus: HouseFocus
    /// The floor (or the whole house) that was open before a room was chosen.
    @State private var cameFrom: String?
    @State private var resetCount = 0
    @State private var showsHint = true

    @State private var canvas: HouseCanvas

    /// A marker on Home can open a room or a floor directly.
    init(focus: HouseFocus = .wholeHouse, canvas: HouseCanvas? = nil) {
        _canvas = State(initialValue: canvas ?? HouseCanvas())
        _focus = State(initialValue: focus)
    }

    private var room: (Room, Floor)? { focus.roomId.flatMap(HouseLayout.room(id:)) }

    private var isParlor: Bool { focus.floorId == HouseLayout.parlor.id }
    private var interiorOptions: InteriorOptions {
        InteriorOptions(furniture: furniture, pendants: pendants, overhead: focus.floorId != nil && overhead,
                             nook: focus.roomId == "kitchen" && nook)
    }

    var body: some View {
        Group {
            if layout == .wide {
                // The iPhone Duo open, or an iPad: the house and its floors left of the fold, the rooms
                // and the chosen room's devices right of it.
                FoldSplit {
                    VStack(spacing: 12) {
                        scene
                        floorChips.padding(.horizontal, 20)
                    }
                    .padding(.bottom, 20)
                } second: {
                    FoldPanel(spacing: 12) {
                        if let (room, floor) = room {
                            roomList(floors: [floor], chosen: room.id)
                            SectionHeading(title: room.name, small: true)
                            RoomDetail(room: room, floor: floor)
                        } else {
                            roomList(floors: shownFloors, chosen: nil)
                        }
                    }
                    .padding(.top, 12)
                }
            } else {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        scene
                            .frame(height: max(220, proxy.size.height * 0.46))

                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                if let (room, floor) = room {
                                    RoomDetail(room: room, floor: floor)
                                } else {
                                    floorChips
                                    roomList(floors: shownFloors, chosen: nil)
                                }
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 22)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
        }
        .screenBackground()
        .navigationDestination(isPresented: $showsFeeder) { FeederView() }
        .onChange(of: focus) { _, _ in
            nook = false
            overhead = false
        }
        .navigationTitle(interiorOptions.nook ? "Breakfast Nook" : room?.0.name ?? "Sherwani Manor")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(focus.roomId != nil)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            if focus.roomId != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        if interiorOptions.nook { nook = false }
                        else { withAnimation(.smooth) { focus = HouseFocus(floorId: cameFrom, roomId: nil) } }
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .accessibilityLabel(interiorOptions.nook ? "Back to the kitchen" : "Back to the rooms")
                }
            }
            if let floor = HouseLayout.floors.first(where: { $0.id == focus.floorId }) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Furniture", systemImage: "sofa", isOn: $furniture)
                        if isParlor || focus.roomId != nil {
                            Toggle(isParlor ? "Hanging lights" : "Ceiling details",
                                   systemImage: "lightbulb", isOn: $pendants)
                                .disabled(overhead)
                        }
                        Divider()
                        Toggle("Top view", systemImage: "square.grid.2x2", isOn: $overhead)
                        if focus.roomId == "kitchen" {
                            Toggle("Breakfast nook", systemImage: "cup.and.saucer", isOn: $nook)
                        }
                        Button("Recenter", systemImage: "scope") { resetCount += 1 }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel(isParlor ? "Parlor view options" : "\(floor.name) view options")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    cameFrom = nil
                    resetCount += 1
                    withAnimation(.smooth) { focus = .wholeHouse }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .accessibilityLabel("Reset the view")
            }
        }
    }

    /// The house in 3D, with how to move it until it is first touched.
    private var scene: some View {
        ZStack(alignment: .bottom) {
            HouseSceneView(canvas: canvas, focus: focus, resetCount: resetCount, showsSensors: showsSensors,
                           presence: HousePresence(store: store), interiorOptions: interiorOptions,
                           parlorReadings: ParlorReadings(store: store),
                           onTapNook: { nook = true },
                           onTapFeeder: { showsFeeder = true },
                           onTapRoom: { roomId in choose(roomId: roomId) },
                           onTapFloor: { floorId in
                               cameFrom = nil
                               withAnimation(.smooth) { focus = HouseFocus(floorId: floorId, roomId: nil) }
                           },
                           onInteract: { withAnimation { showsHint = false } })
            if showsHint && focus.roomId == nil {
                Text(focus.floorId != nil ? "Tap a room · drag to rotate · pinch to zoom" :
                        "Drag to rotate · two fingers to pan · pinch to zoom")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.secondary)
                    .padding(.bottom, 8)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
    }

    private func choose(roomId: String) {
        guard let (_, floor) = HouseLayout.room(id: roomId) else { return }
        if focus.roomId == nil { cameFrom = focus.floorId }
        withAnimation { showsHint = false }
        withAnimation(.smooth) { focus = HouseFocus(floorId: floor.id, roomId: roomId) }
    }

    private var floorChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ChipButton(title: "All", isOn: focus.floorId == nil) {
                    withAnimation(.smooth) { focus = .wholeHouse }
                }
                ForEach(HouseLayout.floors) { floor in
                    ChipButton(title: floor.name, isOn: focus.floorId == floor.id) {
                        withAnimation { showsHint = false }
                        withAnimation(.smooth) { focus = HouseFocus(floorId: floor.id, roomId: nil) }
                    }
                }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    /// The floor chosen, or every floor.
    private var shownFloors: [Floor] {
        focus.floorId.map { id in HouseLayout.floors.filter { $0.id == id } } ?? HouseLayout.floors
    }

    /// Each floor's rooms; `chosen` is the room shown beside the list, which is marked.
    private func roomList(floors: [Floor], chosen: String?) -> some View {
        ForEach(floors) { floor in
            let rooms = HouseLayout.listedRooms(on: floor)
            SectionHeading(title: floor.name, note: "\(rooms.count) rooms", small: true)
            CardRows {
                ForEach(rooms) { room in
                    Button { choose(roomId: room.id) } label: {
                        HStack(spacing: 10) {
                            Text(room.name).font(Typeface.title).foregroundStyle(Palette.text)
                            Spacer(minLength: 8)
                            Text(roomSummary(room)).font(Typeface.detail).foregroundStyle(Palette.secondary)
                            Chevron()
                        }
                        .frame(minHeight: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .background {
                        if room.id == chosen { Palette.divider.padding(.horizontal, -14) }
                    }
                    .accessibilityAddTraits(room.id == chosen ? .isSelected : [])
                    .accessibilityHint("Shows the room and its devices")
                }
            }
            // The chosen room's shading stays inside the card's corners.
            .clipShape(.rect(cornerRadius: 12))
        }
    }

    /// "Robin · 1 device", "Someone · 2 devices", "No devices".
    private func roomSummary(_ room: Room) -> String {
        var people = store.people(in: room.id).map(\.name)
        if people.isEmpty, let sensor = HouseConfig.presence[room.id], store.isOn(sensor) { people = ["Someone"] }
        let devices = RoomDevices.countText(RoomDevices.devices(in: room.id).count)
        return people.isEmpty ? devices : "\(people.joined(separator: ", ")) · \(devices)"
    }
}

/// A room: where it is, who is in it, its light level, its heating and cooling, its shades, and its devices with their states.
private struct RoomDetail: View {
    @Environment(HomeStore.self) private var store
    let room: Room
    let floor: Floor

    var body: some View {
        // The shades have their own section, with their controls.
        let devices = RoomDevices.devices(in: room.id).filter { $0.kind != .shade }
        let people = store.people(in: room.id).map(\.name)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Pill(title: floor.name)
                Pill(title: people.isEmpty ? occupancyWithoutPeople : "\(people.joined(separator: ", ")) here")
                if room.id == "living_room", let lowered = ParlorReadings(store: store).loweredTV {
                    Pill(title: lowered ? "Last TV command · Lower" : "Last TV command · Raise")
                }
                if let lux = store.illuminance(in: room.id) {
                    Pill(title: "\(Int(lux.rounded())) lux")
                }
                // The model shows the Matic's dock empty while it is out; this says why.
                if room.id == "kitchen", MaticStatus(store: store).isDocked == false {
                    Pill(title: "Matic · \(MaticStatus(store: store).title)")
                }
            }
        }

        if room.id == "vestibule", let note = store.silentLockNote {
            Text(note).font(Typeface.footnote).foregroundStyle(Palette.secondary)
        }

        RoomClimateSection(roomId: room.id)

        RoomShadesSection(roomId: room.id)

        SectionHeading(title: "Devices", note: devices.isEmpty ? nil : "\(devices.count)", small: true)
            .padding(.top, -8)
        if devices.isEmpty {
            Text("No devices in this room yet.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.secondary)
                .padding(.vertical, 16)
                .card()
        } else {
            CardRows {
                ForEach(devices) { device in
                    if device.kind == .camera {
                        NavigationLink {
                            CameraLiveView(entityId: device.entityId, name: cameraName(device))
                        } label: {
                            row(device, opens: true)
                        }
                        .buttonStyle(.plain)
                    } else if device.kind == .litterRobot {
                        NavigationLink { LitterRobotView() } label: { row(device, opens: true) }
                            .buttonStyle(.plain)
                    } else if device.kind == .feeder {
                        NavigationLink { FeederView() } label: { row(device, opens: true) }
                            .buttonStyle(.plain)
                    } else {
                        row(device, opens: false)
                    }
                }
            }
        }
    }

    /// "Nobody here", or "Someone here" when the sensor sees a person no phone accounts for.
    private var occupancyWithoutPeople: String {
        if let sensor = HouseConfig.presence[room.id], store.isOn(sensor) { return "Someone here" }
        return "Nobody here"
    }

    private func cameraName(_ device: RoomDevice) -> String {
        HouseConfig.cameraNames[device.entityId] ?? store.state(device.entityId)?.friendlyName ?? "Camera"
    }

    private func row(_ device: RoomDevice, opens: Bool) -> some View {
        let name = device.name ?? store.displayName(device.entityId)
        return InfoRow(systemImage: device.systemImage, title: name, subtitle: device.detail, minHeight: 60) {
            HStack(spacing: 8) {
                if device.kind == .speaker && store.canSendCommands && store.reading(device.entityId)?.state == "playing" {
                    Image(systemName: "waveform")
                        .foregroundStyle(Palette.secondary)
                        .accessibilityHidden(true)
                }
                Text(DeviceStateText.text(for: device, store: store))
                    .font(Typeface.value)
                    .foregroundStyle(Palette.text)
                    .contentTransition(.opacity)
                if opens { Chevron() }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension MaticStatus {
    @MainActor
    init(store: HomeStore) {
        self.init(state: store.reading(HouseConfig.matic)?.state, error: store.reading(HouseConfig.maticError)?.state)
    }
}

/// A device's state in a word or two, for the room screen.
@MainActor
enum DeviceStateText {
    static func text(for device: RoomDevice, store: HomeStore) -> String {
        guard let state = store.reading(device.entityId)?.state else { return "No reading" }
        if state == "unavailable" { return "Offline" }
        switch device.kind {
        case .presence:
            let base = state == "on" ? "Occupied" : "Clear"
            guard let roomId = HouseConfig.presence.first(where: { $0.value == device.entityId })?.key,
                  let lux = store.illuminance(in: roomId) else { return base }
            return "\(base) · \(Int(lux.rounded())) lux"
        case .speaker:
            return state == "on" ? "On" : state.capitalized
        case .vacuum:
            if device.entityId == HouseConfig.matic { return MaticStatus(store: store).title }
            switch state {
            case "error": return "Needs attention"
            case "returning": return "Returning"
            default: return state.capitalized
            }
        case .lock:
            return LockState(state).title
        case .doorSensor:
            return state == "on" ? "Open" : state == "off" ? "Closed" : "No reading"
        case .camera:
            return "Live"
        case .litterRobot:
            return PetStatus.litterRobot(code: store.state(HouseConfig.litterRobotStatus)?.state).title
        case .feeder:
            return store.percentage(device.entityId).map { "\(Int($0.rounded()))% food" } ?? "No reading"
        case .shade:
            return ShadeReading(store.state(device.entityId)).detail
        }
    }
}
