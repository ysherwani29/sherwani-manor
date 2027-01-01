import SwiftUI

/// Home: a greeting, the house in 3D (tap it for the rooms), the weather, anything that needs
/// doing (every low battery on its own card), who is home, the routines, the shades, the climate and the pets. Pulling down reloads it all from Home
/// Assistant.
struct HomeView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.screenLayout) private var layout
    @Environment(\.hinge) private var hinge
    @Environment(\.windowSize) private var window
    private var unfoldedDuo: Bool { layout == .wide && hinge == .fullyOpen }
    // All entries into the house share one route, so Home can release its
    // RealityKit view before the destination starts drawing.
    @State private var house: HouseFocus?
    @State private var canvas = HouseCanvas()
    /// The routines hidden from Home, chosen on the Routines screen.
    @AppStorage(Routines.hiddenKey) private var hiddenRoutines = ""

    var body: some View {
        if #available(iOS 27.0, *) {
            // Both panels share the navigation bar. Collapsing it on a right-side
            // scroll would also move the house and resize the gaps below it.
            content.toolbarMinimizationBehavior(unfoldedDuo ? .never : .automatic, for: .navigationBar)
        } else {
            content
        }
    }

    private var content: some View {
        Group {
            switch layout {
            case .wide:
                // Only the unfolded Duo replaces the door control under the house.
                FoldSplit {
                    GeometryReader { panel in
                        FoldPanel(minimumHeight: unfoldedDuo || hinge == .none ? panel.size.height : nil) {
                            statusPill
                            // An iPad gives the house all the height the door leaves.
                            hero(height: 380, grows: hinge == .none)
                            if unfoldedDuo {
                                // Share the space below the fixed house between the reading
                                // and the alarm, even when the connection pill appears.
                                if store.weatherLine != nil {
                                    Spacer(minLength: 0)
                                    weather.frame(maxWidth: .infinity)
                                }
                                Spacer(minLength: 0)
                                AlarmSection(compact: true)
                                Spacer(minLength: 0)
                            } else {
                                FrontDoorRow()
                            }
                        }
                    }
                } second: {
                    FoldPanel {
                        whoIsHome
                        alerts
                        routines
                        if !HouseConfig.shades.isEmpty { ShadesCard() }
                        if store.hasClimate { ClimateCard() }
                        ShoppingCard()
                        SectionHeading(title: "Pets")
                        PetsCard()
                    }
                }
            case .tall:
                // An iPad held upright: the house across the top, and what is used most in two columns
                // under it, so the door, the alerts and the routines are all in reach without scrolling.
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        statusPill
                        hero(height: min(max(window.height * 0.36, 340), 520))
                        TwoColumns {
                            FrontDoorRow(compact: true)
                            whoIsHome
                            if !HouseConfig.shades.isEmpty { ShadesCard() }
                            if store.hasClimate { ClimateCard() }
                            ShoppingCard()
                        } second: {
                            alerts
                            routines
                            SectionHeading(title: "Pets")
                            PetsCard()
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            case .short:
                // A short screen, such as the iPhone Duo's cover: what is used most comes first, the
                // front door and its camera and who is home, and there is no room for the big house.
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        statusPill
                        weather
                        FrontDoorRow(compact: true)
                        HStack(alignment: .top, spacing: 10) {
                            frontCameraTile
                            WhoIsHomeTile()
                        }
                        alerts
                        routines
                        if !HouseConfig.shades.isEmpty { ShadesCard() }
                        if store.hasClimate { ClimateCard() }
                        ShoppingCard()
                        SectionHeading(title: "Pets")
                        PetsCard()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            case .table:
                // The iPhone Duo half open on a table: the house stands above the fold, and the rest
                // scrolls below it.
                FoldSplit(axis: .vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        statusPill
                        hero(height: nil)
                    }
                    .padding(.horizontal, 20)
                } second: {
                    FoldPanel {
                        FrontDoorRow()
                        alerts
                        whoIsHome
                        routines
                        if !HouseConfig.shades.isEmpty { ShadesCard() }
                        if store.hasClimate { ClimateCard() }
                        ShoppingCard()
                        SectionHeading(title: "Pets")
                        PetsCard()
                    }
                    .padding(.top, 4)
                }
            case .compact:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        statusPill
                        hero(height: 303)
                        alerts
                        whoIsHome
                        routines
                        if !HouseConfig.shades.isEmpty { ShadesCard() }
                        if store.hasClimate { ClimateCard() }
                        ShoppingCard()
                        SectionHeading(title: "Pets")
                        PetsCard()
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 28)
                }
            }
        }
        // Pull down for the house as it is this second; the spinner shows while Home Assistant answers.
        .refreshable { await store.refresh() }
        .screenBackground()
        .navigationDestination(item: $house) { HouseView(focus: $0, canvas: canvas) }
        .navigationTitle(greeting)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { SettingsView() } label: {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Settings")
            }
        }
    }

    private var greeting: String {
        Greeting.text(hour: Calendar.current.component(.hour, from: Date()), name: store.userName)
    }

    /// Only when what is shown is not plainly live: demo data, or a moment after a drop.
    @ViewBuilder private var statusPill: some View {
        switch store.connection {
        case .demo:
            Pill(title: "Demo Data", dot: .purple).frame(maxWidth: .infinity)
                .accessibilityLabel("Showing demo data")
        case .reconnecting:
            Pill(title: "Reconnecting…", dot: Palette.warning).frame(maxWidth: .infinity)
        default:
            EmptyView()
        }
    }

    /// Each low battery on its own card, the other alerts on one. Alerts marked as read on the Alerts
    /// screen are left out here.
    private var alerts: some View {
        ForEach(AlertRules.homeCards(store.unreadAlerts), id: \.alert.id) { card in
            NavigationLink { AlertsView() } label: {
                AlertCard(alert: card.alert, more: card.more)
            }
            .buttonStyle(.plain)
        }
    }

    /// The reading stays separate from the animated weather and its edge fade.
    @ViewBuilder private var weather: some View {
        if let line = store.weatherLine {
            HStack(spacing: 6) {
                Image(systemName: WeatherSummary.systemImage(store.weatherCondition))
                    .font(.system(size: 12, weight: .medium))
                Text(line).font(unfoldedDuo ? Typeface.detail : Typeface.footnote)
            }
            .foregroundStyle(Palette.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Weather: \(line)")
        }
    }

    /// The front door camera's tile, which opens its live view.
    private var frontCameraTile: some View {
        let camera = HouseConfig.cameras.first ?? ""
        let name = HouseConfig.cameraNames[camera] ?? "Front Door"
        return NavigationLink {
            CameraLiveView(entityId: camera, name: name)
        } label: {
            CameraTile(entityId: camera, name: name, height: 132)
        }
        .buttonStyle(.plain)
    }

    /// Leave gestures to the model, even when the weather is moving in front of it.
    /// `grows` lets it take any spare height as well.
    private func hero(height: CGFloat?, grows: Bool = false) -> some View {
        HomeHouse(canvas: canvas, showModel: house == nil, openRooms: { house = $0 })
            .frame(minHeight: height, maxHeight: grows ? .infinity : height ?? .infinity)
            .overlay {
                if let effect = WeatherSummary.effect(store.weatherCondition) {
                    WeatherView(effect: effect, fadeEdges: unfoldedDuo).id(effect)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !unfoldedDuo {
                    weather
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Palette.background.opacity(0.92), in: Capsule())
                        .padding(.leading, 12)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, -20)
            .padding(.top, -6)
    }

    private var whoIsHome: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The heading opens the house in 3D, as tapping the model does.
            Button { house = .wholeHouse } label: {
                SectionHeading(title: "Who's home", note: "\(store.peopleHome) of \(HouseConfig.people.count)", chevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Opens the house in 3D")
            CardRows {
                ForEach(HouseConfig.people) { person in
                    // Someone in the house opens it on their floor.
                    if let floorId = store.placement(of: person)?.floorId {
                        Button { house = HouseFocus(floorId: floorId) } label: { PersonRow(person: person, opens: true) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Shows their floor of the house")
                    } else {
                        PersonRow(person: person)
                    }
                }
            }
            // Everyone else: "Someone else in the Kitchen", "Cleaner home since 9:02 AM".
            if let others = Presence.othersLine(store.othersHome, time: { shortTime($0) }) {
                Label(others, systemImage: "person.fill.questionmark")
                    .font(Typeface.detail)
                    .foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            if !store.presenceIsRunning {
                footnote("Rooms aren't shown: Home Assistant's presence integration isn't running, so home or away comes from Bluetooth alone.")
            }
        }
    }

    /// The routines chosen for Home that can run now, two by two: the house's, then the Living Room
    /// TV's Down beside Up and each room's blinds, Open beside Close, with the blinds icon, and the
    /// alarm's at the bottom. One that cannot run is left out, not greyed out: a routine not set up in Home Assistant
    /// yet, Arm while the alarm is on, Disarm while it is off. The heading opens the Routines
    /// screen, which lists them all and chooses which show here.
    private var routines: some View {
        let hidden = Routines.hidden(from: hiddenRoutines)
        let all = Routines.sections.flatMap(\.scenes)
        let onHome = { (scenes: [HomeScene]) in
            Routines.onHome(scenes, hidden: hidden, alarm: store.alarm, isAvailable: store.isAvailable)
        }
        // A grid each, so an odd number in one never parts a Down from its Up or an Open from its Close.
        let singles = onHome(Routines.house)
        let pairs = onHome(Routines.tv + Routines.blinds)
        let alarm = onHome(Routines.alarm)
        let shown = singles + pairs + alarm
        let grid = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 14) {
            NavigationLink { RoutinesView() } label: {
                SectionHeading(title: "Routines", chevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Shows every routine, and chooses which show here")
            if shown.isEmpty {
                footnote(all.allSatisfy { hidden.contains($0.id) }
                         ? "No routines on Home. Open Routines and tap Edit to choose some."
                         : "None of the routines chosen for Home can run right now. Routines lists them all.")
            } else {
                VStack(spacing: 10) {
                    ForEach([singles, pairs, alarm].filter { !$0.isEmpty }, id: \.self) { group in
                        LazyVGrid(columns: grid, spacing: 10) {
                            ForEach(group) { scene in routineButton(scene) }
                        }
                    }
                }
            }
        }
        // Arm Home and Arm Away give way to Disarm as the alarm changes.
        .animation(.smooth, value: shown.map(\.id))
        .sensoryFeedback(.success, trigger: store.lastActivatedScene)
    }

    private func routineButton(_ scene: HomeScene) -> some View {
        // Each icon sits in a column of its own at the start of the button, so the icons line up
        // down each column of buttons, centred against one line of text or two.
        Button {
            // The alarm's routines run on Security, where Disarm asks for Face ID or the code.
            if let alarm = scene.alarm { router.run(alarm) } else { store.activate(scene) }
        } label: {
            HStack(spacing: 10) {
                RoutineIcon(scene: scene)
                    .frame(width: 22)
                Text(scene.buttonTitle)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, 6)
        }
        .buttonStyle(OutlineButtonStyle())
        .accessibilityLabel(scene.name)
        // Home only shows routines that can run, so this only matters for the moment before the
        // button leaves.
        .disabled(!Routines.canRun(scene, alarm: store.alarm, isAvailable: store.isAvailable))
    }
}

/// The front door in a row, with its Unlock button: Unlock asks for Face ID or Touch ID (or the
/// passcode) first, every time, as on the Security screen. Lock once it is unlocked.
struct FrontDoorRow: View {
    @Environment(HomeStore.self) private var store
    /// Just "Unlock" on the button, for a narrow screen.
    var compact = false
    @State private var unlockFailed = false
    @State private var biometry = Biometry.current

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(systemImage: store.frontDoorLock.systemImage)
            VStack(alignment: .leading, spacing: 1) {
                Text("Front Door").font(Typeface.title).foregroundStyle(Palette.text)
                Text(state).font(Typeface.detail).foregroundStyle(Palette.secondary)
                    .contentTransition(.opacity)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            if store.isFrontDoorLocked {
                Button {
                    Task { unlockFailed = !(await store.unlockFrontDoor()) }
                } label: {
                    Label(compact ? "Unlock" : biometry.unlockTitle, systemImage: biometry.systemImage)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(OutlineButtonStyle(minHeight: 44))
                .fixedSize()
                .accessibilityLabel(biometry.unlockTitle)
            } else {
                Button { store.lockFrontDoor() } label: {
                    Label("Lock", systemImage: "lock").padding(.horizontal, 6)
                }
                .buttonStyle(OutlineButtonStyle(minHeight: 44))
                .fixedSize()
                // Locking with the door open would throw the bolt into thin air.
                .disabled(store.isFrontDoorOpen == true)
            }
        }
        .padding(.vertical, 12)
        .card()
        .animation(.smooth, value: store.frontDoorLock)
        .alert("Front door not unlocked", isPresented: $unlockFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(biometry.failureMessage)
        }
    }

    /// "Locked · Closed".
    private var state: String {
        let door = switch store.isFrontDoorOpen {
        case true?: "Open"
        case false?: "Closed"
        case nil: "Door sensor unavailable"
        }
        return "\(store.frontDoorLock.title) · \(door)"
    }
}

/// Who is home, in a tile beside the front door camera on a short screen. Opens the People screen.
private struct WhoIsHomeTile: View {
    @Environment(HomeStore.self) private var store

    var body: some View {
        NavigationLink { PeopleView() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(HouseConfig.people) { person in
                        Avatar(name: person.name, isAway: !store.isHome(person))
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(store.peopleHome) of \(HouseConfig.people.count) home")
                        .font(Typeface.title).foregroundStyle(Palette.text)
                    ForEach(HouseConfig.people.filter(store.isHome)) { person in
                        Text(line(for: person)).font(Typeface.detail).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 12)
            .frame(height: 132 + 8 + 20, alignment: .topLeading)
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the household")
    }

    /// "Robin · Office", or just the name when the room is not known.
    private func line(for person: Person) -> String {
        guard let room = store.placement(of: person)?.room?.name else { return person.name }
        return "\(person.name) · \(room)"
    }
}

/// One person: their initials, name, and where they are or since when they have been away.
struct PersonRow: View {
    @Environment(HomeStore.self) private var store
    let person: Person
    var tall = false
    /// Shows a chevron, for a row that opens the house.
    var opens = false

    var body: some View {
        let home = store.isHome(person)
        HStack(spacing: 12) {
            Avatar(name: person.name, isAway: !home)
            if tall {
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).font(Typeface.title).foregroundStyle(home ? Palette.text : Palette.secondary)
                    Text(whereabouts(short: true)).font(Typeface.detail).foregroundStyle(Palette.secondary)
                    if let gotHome = store.gotHome(person) {
                        Text("Got home \(shortTime(gotHome, at: true))").font(Typeface.detail)
                            .foregroundStyle(Palette.secondary)
                    }
                }
                Spacer()
            } else {
                Text(person.name).font(Typeface.title).foregroundStyle(home ? Palette.text : Palette.secondary)
                Spacer(minLength: 8)
                Text(whereabouts(short: false)).font(Typeface.detail).foregroundStyle(Palette.secondary)
                    .contentTransition(.opacity)
            }
            if opens { Chevron() }
        }
        .frame(minHeight: tall ? 64 : 52)
        .padding(.vertical, tall ? 4 : 0)
        .contentShape(Rectangle())
        .animation(.smooth, value: store.placement(of: person))
        .accessibilityElement(children: .combine)
    }

    /// "Office · Third Floor", "Third Floor" or "Home"; the tall row adds "since 5:10 PM" when known.
    /// Away: "Away since 5:10 PM", or the day as well when it was before today.
    private func whereabouts(short: Bool) -> String {
        if let placement = store.placement(of: person) {
            guard tall, let since = store.placedSince(person) else { return placement.text }
            return "\(placement.text) · since \(shortTime(since))"
        }
        if !short, let since = store.awaySince(person) { return "Away since \(shortTime(since))" }
        return "Away"
    }

    /// "5:10 PM" today (with `at`, "at 5:10 PM"), "Mon 5:10 PM" in the last week, "Nov 28" before.
}

/// The card for the most serious alert, with a count of the others.
struct AlertCard: View {
    let alert: HomeAlert
    var more = 0

    var body: some View {
        let tint = alert.severity == .critical ? Palette.alarm : Palette.warning
        HStack(spacing: 12) {
            Image(systemName: alert.systemImage)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(alert.title).font(Typeface.title).foregroundStyle(Palette.text)
                Text(more > 0 ? "\(alert.detail) · +\(more) more" : alert.detail)
                    .font(Typeface.detail).foregroundStyle(Palette.secondary)
            }
            Spacer(minLength: 8)
            Chevron()
        }
        .padding(.vertical, 12)
        .card(border: alert.severity == .critical ? Palette.alarmBorder : Palette.warningBorder)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows every alert")
    }
}

/// One alert on the Alerts screen, with the button that marks it as read or as unread again.
private struct AlertRow: View {
    let alert: HomeAlert
    let isRead: Bool
    /// Follows the alert's own link ("Open Security", "Arm Home").
    let open: (AppLink) -> Void
    let toggle: () -> Void

    var body: some View {
        let tint = alert.severity == .critical ? Palette.alarm : Palette.warning
        // The button sits under the words, so a long alert keeps the row's full width.
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: alert.systemImage)
                    .foregroundStyle(isRead ? Palette.secondary : tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(alert.title).font(Typeface.title).foregroundStyle(isRead ? Palette.secondary : Palette.text)
                    Text(alert.detail).font(Typeface.detail).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) {
                if let action = alert.action {
                    Button(action.title) { open(action.link) }
                        .buttonStyle(OutlineButtonStyle(minHeight: 44))
                }
                Button(isRead ? "Mark as Unread" : "Mark as Read", action: toggle)
                    .buttonStyle(OutlineButtonStyle(minHeight: 44))
                    .accessibilityHint(isRead ? "Shows this alert on Home again" : "Takes this alert off Home")
            }
        }
        .padding(.vertical, 14)
    }
}

/// Every alert, opened from the card on Home or from Settings. An alert marked as read here leaves
/// Home and moves under "Read", where it stays until it is over.
struct AlertsView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                let alerts = store.alerts
                let unread = store.readAlerts.unread(alerts), read = store.readAlerts.read(alerts)
                if unread.isEmpty {
                    InfoRow(systemImage: "checkmark", title: alerts.isEmpty ? "All set" : "No new alerts")
                        .card()
                } else {
                    CardRows {
                        ForEach(unread) { alert in
                            AlertRow(alert: alert, isRead: false, open: { router.open($0) }) { store.markRead(alert) }
                        }
                    }
                }
                if !read.isEmpty {
                    SectionHeading(title: "Read", small: true)
                    CardRows {
                        ForEach(read) { alert in
                            AlertRow(alert: alert, isRead: true, open: { router.open($0) }) { store.markUnread(alert) }
                        }
                    }
                }
                if !alerts.isEmpty {
                    footnote("An alert marked as read no longer shows on Home. It stays here until it is over, and shows on Home again if it gets more serious.")
                }
            }
            .padding(20)
            .readableWidth()
            .animation(.default, value: store.readAlerts)
        }
        .screenBackground()
        .navigationTitle("Alerts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
    }
}

/// Keep the live renderer on screen only while Home is visible. The room
/// browser has its own camera and takes over rendering when pushed.
private struct HomeHouse: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @AppStorage(Preference.parlorFurniture) private var furniture = true
    @AppStorage(Preference.parlorPendants) private var pendants = true
    @State private var visible = false
    @State private var moved = false
    @State private var resetCount = 0
    let canvas: HouseCanvas
    let showModel: Bool
    let openRooms: (HouseFocus) -> Void

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            if visible && showModel {
                let presence = HousePresence(store: store)
                HouseSceneView(canvas: canvas, resetCount: resetCount, presence: presence,
                               interiorOptions: InteriorOptions(furniture: furniture, pendants: pendants),
                               parlorReadings: ParlorReadings(store: store),
                               onInteract: { moved = true },
                               onOpenHouse: openRooms)
                    .transition(.identity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("The house in 3D")
                    .accessibilityValue(presence.locationSummary(for: .wholeHouse))
                    .accessibilityHint("Opens the rooms. Pinch to see the furnished floors, drag to rotate, or pan with two fingers.")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { openRooms(.wholeHouse) }
                    .accessibilityActions {
                        ForEach(presence.markers) { marker in
                            Button("Show \(marker.description)") { openRooms(marker.focus) }
                        }
                    }
            }
            if moved {
                Button {
                    moved = false
                    resetCount += 1
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(Typeface.title)
                        .foregroundStyle(Palette.text)
                        .frame(width: 34, height: 34)
                        .background(.thinMaterial, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 15)
                .accessibilityLabel("Reset house view")
            }
        }
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            moved = false
        }
    }
}
