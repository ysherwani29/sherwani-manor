import SwiftUI

@main
struct SherwaniManorApp: App {
    // iOS gives the push device token, and a tap that opened the app, to an app delegate only.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = HomeStore()
    @State private var router = AppRouter()
    @State private var push = PushService.shared
    @State private var voice = VoiceSession()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The pull-to-refresh spinner is a dim gray by default, which is hard to see on the dark ground.
        UIRefreshControl.appearance().tintColor = UIColor(Palette.text)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // The layout the window calls for: one column, two panels either side of the iPhone
                // Duo's fold, or its table layouts (see Views/FoldLayout.swift).
                .readsScreenLayout()
                .environment(store)
                .environment(router)
                .environment(push)
                .environment(voice)
                // A widget's button opened the app at one of its screens.
                .onOpenURL { router.open($0) }
                // The app is dark only, as in the designs (see Views/Theme.swift).
                .preferredColorScheme(.dark)
                .tint(Palette.text)
                .task {
                    store.start()
                    voice.attach(store)
                    // Siri, the Action button or a control asked to talk to the house.
                    VoiceRequests.handler = { request in voice.handle(request) }
                    // A tapped notification opens the app at a screen, as a widget's button does.
                    push.attach(store: store) { router.open($0) }
                    #if DEBUG
                    // Testing only: with "-demo", "-simulateDoorbell" rings the doorbell as the app opens
                    // and opens the app at the camera, as tapping the ring's notification does.
                    if ProcessInfo.processInfo.arguments.contains("-simulateDoorbell") { router.open(.frontCamera) }
                    #endif
                }
                // Each time the app reaches the house, Home Assistant is told about this phone again.
                .onChange(of: store.connection) { push.sync() }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: store.enterBackground()
            case .active:
                store.enterForeground()
                // Notifications may have been allowed or refused in the Settings app meanwhile.
                Task { await push.refresh() }
            default: break
            }
        }
    }
}

/// Four tabs in the floating Liquid Glass tab bar, and the microphone beside it, which opens the
/// voice panel over whichever tab is showing. Settings opens from Home.
/// The tabs show the house only while its data is current; otherwise the not-connected screen
/// takes their place, so nothing out of date or made up is ever shown as if it were live.
struct RootView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(VoiceSession.self) private var voice
    @Environment(\.hinge) private var hinge
    @Environment(\.screenLayout) private var layout

    var body: some View {
        @Bindable var router = router
        Group {
            if store.showsHouse {
                tabs
            } else {
                NavigationStack { NotConnectedView() }
            }
        }
        .animation(.smooth, value: store.showsHouse)
        .modifier(ClimateFeedback())
        // The voice panel: a sheet over the screen you were on, or the whole screen on the iPhone
        // Duo's cover and half open on a table.
        .sheet(isPresented: Binding(get: { voice.isPresented && !voiceFillsScreen },
                                    set: { if !$0 { voice.close() } })) {
            VoicePanel()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: Binding(get: { voice.isPresented && voiceFillsScreen },
                                              set: { if !$0 { voice.close() } })) { VoicePanel() }
        .onChange(of: store.showsHouse) { _, shows in if !shows { voice.close() } }
        // The shopping list sits over the tabs and the not-connected screen alike, so it stays up
        // when the signal goes in a store.
        .fullScreenCover(isPresented: $router.showsShopping) { ShoppingScreen() }
        .task(id: router.unlockRequest) { await unlockForWidget() }
        .task(id: router.frontCameraRequest) { await answerDoorbell() }
        // Only on a phone with a hinge, which may report a moment after the app opens.
        .fullScreenCover(isPresented: Binding(get: { router.showsDoorbell && hinge != .none },
                                              set: { router.showsDoorbell = $0 })) { DoorbellView() }
        .alert("Front door not unlocked", isPresented: Binding(get: { router.unlockProblem != nil },
                                                               set: { if !$0 { router.unlockProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(router.unlockProblem ?? "")
        }
    }

    /// The microphone sits apart from the tabs, at the end of the bar: iOS 27's prominent tab, or the
    /// search tab's place on iOS 26.
    private static var microphoneRole: TabRole {
        if #available(iOS 27, *) { .prominent } else { .search }
    }

    /// On the Duo's cover and half open on a table, talking takes the whole screen.
    private var voiceFillsScreen: Bool { layout == .short || layout == .table }

    private var tabs: some View {
        @Bindable var router = router
        // The microphone is a tab only to sit beside the bar: choosing it opens the voice panel over
        // the tab that is showing, which stays selected.
        let selection = Binding<AppRouter.Tab>(get: { router.tab }, set: { tab in
            if tab == .voice {
                if store.showsHouse { voice.open() }
            } else {
                router.tab = tab
            }
        })
        return TabView(selection: selection) {
            Tab("Home", systemImage: "house.fill", value: AppRouter.Tab.home) {
                NavigationStack {
                    HomeView()
                        .navigationDestination(isPresented: $router.showsShades) { ShadesView() }
                }
                .id(router.homeStart)
            }
            Tab("Security", systemImage: "lock.shield", value: AppRouter.Tab.security) {
                NavigationStack {
                    SecurityView()
                        .navigationDestination(isPresented: $router.showsFrontCamera) {
                            if let camera = HouseConfig.cameras.first {
                                CameraLiveView(entityId: camera, name: HouseConfig.cameraNames[camera] ?? "Front Door")
                            }
                        }
                }
                .id(router.securityStart)
            }
            Tab("Music", systemImage: "music.note", value: AppRouter.Tab.music) {
                NavigationStack { MusicView() }
            }
            Tab("Climate", systemImage: "thermometer.medium", value: AppRouter.Tab.climate) {
                NavigationStack { ClimateView() }
                    .id(router.climateStart)
            }
            Tab("Talk", systemImage: "mic.fill", value: AppRouter.Tab.voice, role: Self.microphoneRole) {
                Color.clear
            }
            .accessibilityLabel("Talk to the house")
        }
    }

    /// A widget's Unlock button opened the app. The widget itself can never unlock the door: this
    /// runs the same Face ID check as the Security screen's button, as soon as the app can reach the
    /// house (it may have only just come to the front), and only while the door is locked.
    private func unlockForWidget() async {
        guard let request = router.unlockRequest else { return }
        defer { if router.unlockRequest == request { router.unlockRequest = nil } }
        let deadline = ContinuousClock.now.advanced(by: AppRouter.unlockWait)
        while !store.canSendCommands {
            if store.connection == .notSetUp || Task.isCancelled { return }
            guard ContinuousClock.now < deadline else {
                router.unlockProblem = "The app could not reach the house."
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        guard store.isFrontDoorLocked, !Task.isCancelled else { return }
        if !(await store.unlockFrontDoor()) { router.unlockProblem = Biometry.current.failureMessage }
    }

    /// The app opened at the Front Door camera (a doorbell notification, or a widget) just after a
    /// ring: on a phone with a hinge, the doorbell screen comes up over the camera, laid out for how
    /// the phone is folded (see the `fullScreenCover`). Elsewhere the camera's live view stays as it is.
    private func answerDoorbell() async {
        guard router.frontCameraRequest > 0 else { return }
        // The house's state may not have arrived yet when a notification opened the app.
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !store.showsHouse {
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(150))
        }
        router.showsDoorbell = store.doorbellJustRang()
    }
}
