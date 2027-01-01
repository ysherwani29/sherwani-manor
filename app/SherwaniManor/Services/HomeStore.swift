import UIKit
import Foundation
import LocalAuthentication
import Network
import Observation
import Security
import WidgetKit

/// App-wide state: the latest entity states plus helpers the screens use.
/// The house is shown only while its data is current. Demo mode (made-up data) is for testing and
/// runs only when the app is launched with "-demo".
@MainActor
@Observable
final class HomeStore {
    /// What the app can show right now.
    enum Connection: Equatable {
        /// Made-up data, for testing (launched with "-demo").
        case demo
        /// No Home Assistant address and token saved yet.
        case notSetUp
        /// Opening the connection; there is nothing current to show yet.
        case connecting
        /// Live: what is on screen is the house as it is now.
        case connected
        /// The connection dropped a moment ago. The house stays on screen for a few seconds while
        /// the app reconnects, then gives way to the not-connected screen.
        case reconnecting
        /// Home Assistant cannot be reached: not over the home network, and not over the internet
        /// either, or no remote address is saved and the phone is not on the home Wi-Fi.
        case unreachable
    }

    /// The saved addresses and token.
    struct Credentials {
        /// The address on the home network, tried first.
        var home: URL
        /// The remote address (Nabu Casa), used when the home address does not answer. Optional.
        var remote: URL?
        var token: String

        func url(for route: Route) -> URL? { route == .home ? home : remote }
    }

    private(set) var states: [String: EntityState] = [:]
    private(set) var status: HomeAssistantClient.Status = .disconnected
    private(set) var isDemo = false
    private(set) var connection: Connection = .connecting
    /// Whether the phone is on Wi-Fi, for the not-connected screen.
    private(set) var isOnWiFi = true
    /// Whether the phone has any network at all.
    private(set) var isOnline = true
    /// Which way the app reached Home Assistant, while it is connected.
    private(set) var route: Route?
    /// The newest still taken from each camera's live stream, by entity id.
    private(set) var cameraStills: [String: CameraStill] = [:]
    /// Whether a remote address is saved, so the app can work away from home.
    private(set) var hasRemoteAddress = false
    /// Why the connection needs setting up again, such as a refused token.
    private(set) var setupMessage: String?
    /// What happened in the house over `activityRange`, newest first.
    /// The signed-in Home Assistant user's name ("Robin Hale"), for the greeting on Home.
    private(set) var userName: String?
    private(set) var activity: [ActivityItem] = []
    private(set) var activityIsLoading = false
    private(set) var activityError: String?
    /// The dates `activity` covers. New events are added as they happen when the range reaches now.
    private(set) var activityRange: ActivityRange = .today
    /// What the litter box and the feeder did today, newest first, for their own screens. Loaded
    /// when one of those screens opens and added to as things happen.
    private(set) var petEvents: [ActivityItem] = []
    /// The alerts marked as read on the Alerts screen, which Home leaves out. Kept between launches
    /// for the house; demo mode starts with none and saves none.
    private(set) var readAlerts = ReadAlerts()
    /// The speaker music was last started on from the app, which the Music screen then follows.
    private(set) var musicFocus: String?
    /// Each speaker's model ("Sonos Era 100") from Home Assistant's device registry, read once per
    /// connection. Empty until it answers; the Music screen then uses `HouseConfig.speakerModels`.
    private(set) var speakerModels: [String: String] = [:]
    /// This phone's Spotify sign-in, used only to search (see `Services/Spotify.swift`).
    let spotify = SpotifyAccount()
    /// The shared shopping list, kept in step with Home Assistant's to-do list (see `ShoppingStore`).
    let shopping = ShoppingStore()
    /// What was just asked of each climate unit, by unit id, shown until Home Assistant reports it.
    private var climatePending: [String: ClimateChange] = [:]
    @ObservationIgnored private var climateTasks: [String: Task<Void, Never>] = [:]
    /// Units that have asked for heat or cooling for a long while and got none (see `ClimateRules.isStuck`).
    private(set) var climateStuck: Set<String> = []
    /// Why a change to the heating and cooling did not happen, to say so.
    var climateProblem: String?
    private(set) var climateMemory = ClimateMemory()
    @ObservationIgnored private var climateLearning: Task<Void, Never>?
    @ObservationIgnored private var demoClimateIsDeaf = false
    @ObservationIgnored private var demoClimateTask: Task<Void, Never>?
    @ObservationIgnored private var client: HomeAssistantClient?
    @ObservationIgnored private var demoLightTask: Task<Void, Never>?
    /// Demo mode's people walking round the house.
    @ObservationIgnored private var demoPeopleTask: Task<Void, Never>?
    /// Guests demo mode has let in with their own door code, and when (see `advanceDemoOthers`).
    @ObservationIgnored private var demoGuests: [(name: String, since: Date)] = []
    /// Demo mode's moving shades, by cover id.
    @ObservationIgnored private var demoShadeTasks: [String: Task<Void, Never>] = [:]
    /// The saved addresses and token. Set while the app should be connected, even between connections.
    @ObservationIgnored private var credentials: Credentials?
    /// The house as the widgets were last given it, and the short wait before they are given it again.
    @ObservationIgnored private var sharedWithWidgets: HouseSnapshot?
    @ObservationIgnored private var widgetShare: Task<Void, Never>?
    /// One connection attempt: which routes are being tried, and the connections opened for them.
    /// The first to sign in becomes `client`.
    @ObservationIgnored private var race: RouteRace?
    @ObservationIgnored private var candidates: [Route: HomeAssistantClient] = [:]
    @ObservationIgnored private var headStartTask: Task<Void, Never>?
    @ObservationIgnored private var lastFailure: String?
    /// A second connection, to the home address, opened while connected over the internet to see
    /// whether the phone is back on the home network.
    @ObservationIgnored private var homeProbe: HomeAssistantClient?
    @ObservationIgnored private var homeProbeTimeout: Task<Void, Never>?
    /// Wi-Fi or a cable: a network the home address could be on.
    @ObservationIgnored private var isOnLocalNetwork = true
    /// Live camera streams open on the current connection, which a change of route would cut.
    @ObservationIgnored private var openCameraStreams = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var isInBackground = false
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var graceTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundedAt: Date?
    /// How long the house stays on screen after the connection drops, while the app reconnects.
    private static let reconnectGrace: Duration = .seconds(8)
    /// Coming back to the app sooner than this counts as a drop; later, the app starts afresh.
    private static let quickReturn: TimeInterval = 30

    /// True when the house can be shown: its data is current, or the connection dropped only a moment ago.
    var showsHouse: Bool { [.demo, .connected, .reconnecting].contains(connection) }

    /// True when a command would reach the house now. The house can be on screen without that: for a
    /// moment after the app comes back to the front, it shows what it last saw while it reconnects.
    var canSendCommands: Bool { isDemo || (connection == .connected && status == .connected) }

    // MARK: - Connection

    func start() {
        // Demo data, switched on in Settings (or by launching with "-demo"), leaves the saved connection alone.
        watchNetwork()
        shopping.home = self
        if UserDefaults.standard.bool(forKey: Preference.demoMode) || ProcessInfo.processInfo.arguments.contains("-demo") {
            loadDemo()
            return
        }
        connectToSaved()
        #if DEBUG
        // Testing only: launching with "-simulateDrops" breaks the connection every 20 seconds,
        // to check that the app recovers by itself.
        if ProcessInfo.processInfo.arguments.contains("-simulateDrops") {
            Task { [weak self] in
                while true {
                    try? await Task.sleep(for: .seconds(20))
                    guard let self else { return }
                    if self.status == .connected { self.client?.simulateDrop() }
                }
            }
        }
        #endif
    }

    /// The Settings switch for demo data. Turning it on closes the connection, keeping the saved
    /// address and token; turning it off clears the demo data and connects to the house again.
    func setDemoMode(_ isOn: Bool) {
        UserDefaults.standard.set(isOn, forKey: Preference.demoMode)
        guard isOn != isDemo else { return }
        if isOn {
            credentials = nil
            cancelReconnect()
            closeConnection()
            clearHouse()
            loadDemo()
        } else {
            shopping.endDemo()
            demoLightTask?.cancel()
            demoLightTask = nil
            demoPeopleTask?.cancel()
            demoPeopleTask = nil
            stopDemoShades()
            clearHouse()
            userName = nil
            isDemo = false
            status = .disconnected
            connectToSaved()
        }
    }

    /// Connects with the addresses and token saved in the Keychain, or asks for them if there are none.
    private func connectToSaved() {
        setWidgetsDemo(false)
        // The phone's copy of the shopping list, there before the connection and without one.
        shopping.loadCopy()
        var saved = Keychain.load("ha_url").flatMap(URL.init(string:)).flatMap { url in
            Keychain.load("ha_token").map {
                Credentials(home: url, remote: Keychain.load("ha_remote_url").flatMap(URL.init(string:)), token: $0)
            }
        }
        #if DEBUG
        // Testing only, leaving the saved connection alone. "-notSetUp" acts as if none were saved.
        // "-simulateAway" swaps the home address for one that never answers, as when away from home,
        // so the remote address has to carry the app. "-simulateReturn" does the same, then comes home
        // after 15 seconds, to check the move back to the home address. "-simulateOffline" leaves no
        // way through at all.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-notSetUp") { saved = nil }
        if let nowhere = URL(string: "http://192.0.2.1:8123") {
            if arguments.contains("-simulateAway") { saved?.home = nowhere }
            if arguments.contains("-simulateReturn"), let home = saved?.home {
                saved?.home = nowhere
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(15))
                    self?.credentials?.home = home
                    self?.networkChanged()
                }
            }
            if arguments.contains("-simulateOffline") {
                saved?.home = nowhere
                if saved?.remote != nil { saved?.remote = nowhere }
            }
        }
        #endif
        if let saved {
            begin(with: saved)
        } else {
            connection = .notSetUp
        }
    }

    /// Saves what was entered in Settings and connects with it. With no token given, the one already
    /// saved is kept, so an address can be added or changed without typing the token again.
    /// Returns false when there is no token to use.
    @discardableResult
    func connect(home: URL, remote: URL?, token: String?) -> Bool {
        guard let token = token ?? Keychain.load("ha_token") else { return false }
        Keychain.save(home.absoluteString, for: "ha_url")
        Keychain.save(token, for: "ha_token")
        if let remote {
            Keychain.save(remote.absoluteString, for: "ha_remote_url")
        } else {
            Keychain.delete("ha_remote_url")
        }
        begin(with: Credentials(home: home, remote: remote, token: token))
        return true
    }

    private func begin(with credentials: Credentials) {
        UserDefaults.standard.set(false, forKey: Preference.demoMode)
        demoLightTask?.cancel()
        demoLightTask = nil
        demoPeopleTask?.cancel()
        demoPeopleTask = nil
        stopDemoShades()
        // Start from nothing, so made-up or old states never mix with the real house.
        clearHouse()
        isDemo = false
        shopping.endDemo()
        readAlerts = ReadAlerts(marks: UserDefaults.standard.dictionary(forKey: Preference.readAlerts) as? [String: Int] ?? [:])
        loadClimateMemory()
        setupMessage = nil
        connection = .connecting
        self.credentials = credentials
        hasRemoteAddress = credentials.remote != nil
        cameraStills = Dictionary(uniqueKeysWithValues: HouseConfig.cameras.compactMap { id in
            CameraStillFiles.load(id).map { (id, $0) }
        })
        // The widgets show the Front Door camera's last still: give them the one already kept.
        if let camera = HouseConfig.cameras.first, let still = cameraStills[camera], SharedStore.loadStill() == nil {
            SharedStore.saveStill(still)
        }
        reconnectAttempt = 0
        openConnection()
    }

    func signOut() {
        // While the address and token are still saved: lets this phone ask to be forgotten.
        onSignOut()
        credentials = nil
        userName = nil
        cancelReconnect()
        closeConnection()
        Keychain.delete("ha_url")
        Keychain.delete("ha_remote_url")
        Keychain.delete("ha_token")
        hasRemoteAddress = false
        cameraStills = [:]
        CameraStillFiles.deleteAll()
        clearHouse()
        isDemo = false
        shopping.endDemo()
        shopping.forget()
        connection = .notSetUp
        // The widgets forget the house too.
        SharedStore.deleteAll()
        sharedWithWidgets = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Forgets the house's data, so nothing out of date is ever shown.
    private func clearHouse() {
        graceTask?.cancel()
        graceTask = nil
        clearClimate()
        states = [:]
        activity = []
        petEvents = []
        musicFocus = nil
        speakerModels = [:]
    }

    /// The connection is lost and the house is no longer current.
    private func becomeUnreachable() {
        clearHouse()
        connection = .unreachable
    }

    /// Keeps the house on screen for a few seconds after a drop; if the app has not reconnected by
    /// then, the not-connected screen takes over.
    private func startGrace() {
        graceTask?.cancel()
        graceTask = Task { [weak self] in
            try? await Task.sleep(for: Self.reconnectGrace)
            guard let self, !Task.isCancelled, self.connection == .reconnecting else { return }
            self.becomeUnreachable()
        }
    }

    /// The app went to the background: iOS will cut the connection within seconds anyway, so close it
    /// cleanly and keep what is on screen.
    func enterBackground() {
        isInBackground = true
        guard credentials != nil, !isDemo else { return }
        backgroundedAt = Date()
        graceTask?.cancel()
        graceTask = nil
        cancelReconnect()
        closeConnection()
        status = .disconnected
    }

    /// The app is back on screen: reconnect at once. After a short time away the house stays on screen
    /// while it reconnects; after longer, the app starts afresh rather than show what it saw before.
    func enterForeground() {
        isInBackground = false
        takeDemoLockFromWidget()
        takeDemoArmFromWidget()
        guard credentials != nil, !isDemo, let away = backgroundedAt else { return }
        backgroundedAt = nil
        if Date().timeIntervalSince(away) < Self.quickReturn, [.connected, .reconnecting].contains(connection) {
            connection = .reconnecting
            startGrace()
        } else if connection != .unreachable {
            clearHouse()
            connection = .connecting
        }
        reconnectNow()
    }

    /// Reconnects straight away, skipping any wait, unless already connected or connecting.
    func reconnectNow() {
        guard credentials != nil, !isDemo, !isInBackground else { return }
        // Leave a connection that is up or still being opened.
        if client?.isActive == true || !candidates.isEmpty { return }
        cancelReconnect()
        reconnectAttempt = 0
        openConnection()
    }

    /// Starts a fresh connection attempt with the saved credentials, replacing any old one: the home
    /// address first, and the remote address alongside it if that does not answer (see `RouteRace`).
    private func openConnection() {
        guard let credentials else { return }
        closeConnection()
        let race = RouteRace(hasRemote: credentials.remote != nil, isOnLocalNetwork: isOnLocalNetwork)
        self.race = race
        lastFailure = nil
        status = .connecting
        for route in race.startNow { open(route) }
        if let wait = race.wait {
            headStartTask = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                self.advanceRace(.headStartOver)
            }
        }
    }

    /// Opens one route's connection as part of the current attempt.
    private func open(_ route: Route) {
        guard let credentials, let url = credentials.url(for: route) else { return }
        let candidate = HomeAssistantClient(baseURL: url, token: credentials.token)
        wire(candidate, route: route)
        candidates[route] = candidate
        candidate.connect()
    }

    /// Hooks a connection up to the store. What its news means depends on what the connection is at
    /// that moment: the one in use, one still racing to sign in, or the look for the home address.
    /// News from a connection that has been replaced is ignored.
    private func wire(_ connection: HomeAssistantClient, route: Route) {
        connection.onStatus = { [weak self, weak connection] s in
            Task { @MainActor in
                guard let self, let connection else { return }
                if self.client === connection {
                    self.clientStatusChanged(s)
                } else if self.candidates[route] === connection {
                    switch s {
                    case .connected:
                        self.advanceRace(.signedIn(route))
                    case .failed(let reason):
                        self.lastFailure = reason
                        self.advanceRace(.failed(route, tokenRefused: reason == HomeAssistantClient.tokenRefused))
                    case .connecting, .disconnected:
                        break
                    }
                } else if self.homeProbe === connection, case .failed = s {
                    self.stopLookingForHome()
                }
            }
        }
        connection.onAllStates = { [weak self, weak connection] list in
            Task { @MainActor in
                guard let self, let connection else { return }
                if self.homeProbe === connection {
                    // The home address answered: move over to it, unless that would cut a live camera.
                    guard self.connection == .connected, self.openCameraStreams == 0 else {
                        self.stopLookingForHome()
                        return
                    }
                    let old = self.client
                    self.homeProbe = nil
                    self.homeProbeTimeout?.cancel()
                    self.homeProbeTimeout = nil
                    self.client = connection
                    self.route = .home
                    old?.disconnect()
                }
                guard self.client === connection else { return }
                self.states = Dictionary(list.map { ($0.entityId, $0) }, uniquingKeysWith: { _, new in new })
                self.shareWithWidgets()
                // Every state is current now, so the house can be shown.
                self.graceTask?.cancel()
                self.graceTask = nil
                self.connection = .connected
                self.shopping.attach(connection)
                self.forgetEndedAlerts()
                self.learnClimateSoon()
                if self.userName == nil { self.loadUserName(connection) }
                if self.speakerModels.isEmpty { self.loadSpeakerModels(connection) }
            }
        }
        connection.onStateChanged = { [weak self, weak connection] s in
            Task { @MainActor in
                guard let self, let connection, self.client === connection else { return }
                self.apply(s)
            }
        }
    }

    /// Moves the current attempt on with what just happened on one of its routes.
    private func advanceRace(_ event: RouteRace.Event) {
        guard var race else { return }
        let action = race.handle(event)
        self.race = race
        switch action {
        case .none:
            break
        case .start(let route):
            open(route)
        case .use(let route):
            // The house appears once its states arrive, just after this.
            let winner = candidates.removeValue(forKey: route)
            endRace()
            client = winner
            self.route = route
            status = .connected
            reconnectAttempt = 0
            Task { await rememberVoiceFallback() }
        case .giveUp(let tokenRefused):
            endRace()
            if tokenRefused {
                // A refused token is useless, so do not keep it or keep retrying it.
                status = .failed(HomeAssistantClient.tokenRefused)
                Keychain.delete("ha_token")
                credentials = nil
                clearHouse()
                connection = .notSetUp
                setupMessage = "Home Assistant did not accept the access token. Enter a new one."
            } else {
                status = .failed(lastFailure ?? "Could not reach Home Assistant")
                connectionFailed()
            }
        }
    }

    /// Ends the current attempt, dropping every connection still trying to sign in.
    private func endRace() {
        headStartTask?.cancel()
        headStartTask = nil
        race = nil
        let losers = candidates.values
        candidates = [:]
        for loser in losers { loser.disconnect() }
    }

    /// News from the connection in use.
    private func clientStatusChanged(_ s: HomeAssistantClient.Status) {
        status = s
        switch s {
        case .connected:
            reconnectAttempt = 0
        case .failed, .disconnected:
            route = nil
            shopping.detach()
            stopLookingForHome()
            connectionFailed()
        case .connecting:
            break
        }
    }

    /// The connection dropped, or an attempt to open one failed on every route.
    private func connectionFailed() {
        switch connection {
        case .connected:
            connection = .reconnecting
            startGrace()
        case .connecting where reconnectAttempt >= 1:
            // Give up on the first connection only after the quick retry fails too,
            // so one blip at launch does not flash the not-connected screen.
            becomeUnreachable()
        default:
            break
        }
        scheduleReconnect()
    }

    /// Asks Home Assistant who the access token belongs to, for the greeting.
    private func loadUserName(_ client: HomeAssistantClient) {
        Task { [weak self] in
            guard let result = try? await client.request(["type": "auth/current_user"]) as? [String: Any] else { return }
            self?.userName = result["name"] as? String
        }
    }

    /// Asks Home Assistant's registries what each speaker is: the entity registry gives each
    /// speaker's device, and the device registry that device's maker and model.
    private func loadSpeakerModels(_ client: HomeAssistantClient) {
        Task { [weak self] in
            guard let entries = try? await client.request([
                      "type": "config/entity_registry/get_entries", "entity_ids": HouseConfig.speakers,
                  ]) as? [String: Any],
                  let devices = try? await client.request(["type": "config/device_registry/list"]) as? [[String: Any]],
                  let self, self.client === client else { return }
            self.speakerModels = Music.speakerModels(entries: entries, devices: devices)
        }
    }

    /// Closes the current connection, and any attempt under way, without it counting as a drop.
    private func closeConnection() {
        endRace()
        stopLookingForHome()
        let old = client
        client = nil
        route = nil
        openCameraStreams = 0
        shopping.detach()
        old?.disconnect()
    }

    // MARK: Back to the home network

    /// While connected over the internet, quietly tries the home address. If it answers, the app moves
    /// over to it with the house still on screen; if not, nothing changes.
    private func lookForHome() {
        guard let credentials, connection == .connected, route == .internet,
              homeProbe == nil, openCameraStreams == 0 else { return }
        let probe = HomeAssistantClient(baseURL: credentials.home, token: credentials.token)
        wire(probe, route: .home)
        homeProbe = probe
        probe.connect()
        homeProbeTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled, self.homeProbe === probe else { return }
            self.stopLookingForHome()
        }
    }

    private func stopLookingForHome() {
        homeProbeTimeout?.cancel()
        homeProbeTimeout = nil
        let probe = homeProbe
        homeProbe = nil
        probe?.disconnect()
    }

    /// Tries again after a wait that doubles each time (1, 2, 4… seconds, up to 30).
    private func scheduleReconnect() {
        guard credentials != nil, !isDemo, !isInBackground, reconnectTask == nil else { return }
        let wait = min(30, pow(2, Double(reconnectAttempt)))
        reconnectAttempt += 1
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            self.openConnection()
        }
    }

    private func cancelReconnect() {
        reconnectTask?.cancel()
        reconnectTask = nil
    }

    /// Reconnects as soon as the phone has a network again, or moves to a different one.
    private func watchNetwork() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let isUp = path.status == .satisfied
            let isOnWiFi = isUp && path.usesInterfaceType(.wifi)
            let isOnLocalNetwork = isOnWiFi || (isUp && path.usesInterfaceType(.wiredEthernet))
            Task { @MainActor in
                guard let self else { return }
                self.isOnWiFi = isOnWiFi
                self.isOnline = isUp
                self.isOnLocalNetwork = isOnLocalNetwork
                if isUp { self.networkChanged() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "SherwaniManor.network"))
        pathMonitor = monitor
    }

    /// The phone moved to a different network, or got one back.
    private func networkChanged() {
        guard credentials != nil, !isDemo, !isInBackground else { return }
        if connection == .connected, let client {
            // The connection may not have survived the move, and iOS can take a long time to say so.
            client.checkAlive()
            if RouteRace.shouldLookForHome(using: route, isOnLocalNetwork: isOnLocalNetwork) { lookForHome() }
        } else {
            reconnectNow()
        }
    }

    // MARK: - Refreshing

    /// How long the pull-to-refresh spinner stays up at the least, so a pull is seen to do something
    /// even when Home Assistant answers at once.
    private static let shortestRefresh: Duration = .milliseconds(700)

    /// Pulling down on Home: asks Home Assistant for every state afresh, rather than trust that no
    /// change was missed. If the connection has gone, this is also what finds out and reconnects.
    /// Returns when the house is up to date, or after a few seconds if it cannot be reached.
    func refresh() async {
        let started = ContinuousClock.now
        if !isDemo, credentials != nil {
            if connection == .connected, let client {
                // A dead connection is found out within 3 seconds, which also ends the request.
                client.checkAlive()
                if let reply = try? await client.request(["type": "get_states"]) as? [[String: Any]],
                   self.client === client {
                    let list = reply.compactMap(EntityState.init(json:))
                    states = Dictionary(list.map { ($0.entityId, $0) }, uniquingKeysWith: { _, new in new })
                    forgetEndedAlerts()
                    shareWithWidgets()
                }
                // A good moment to check whether the phone is back on the home network, too.
                if RouteRace.shouldLookForHome(using: route, isOnLocalNetwork: isOnLocalNetwork) { lookForHome() }
            } else {
                reconnectNow()
                var waited = 0
                while connection != .connected, waited < 25, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                    waited += 1
                }
            }
        }
        let elapsed = ContinuousClock.now - started
        if elapsed < Self.shortestRefresh { try? await Task.sleep(for: Self.shortestRefresh - elapsed) }
    }

    // MARK: - Reading state

    func state(_ id: String) -> EntityState? { states[id] }

    /// What a device is called in the app: its name in `HouseConfig.displayNames`, else Home Assistant's.
    func displayName(_ id: String) -> String {
        HouseConfig.displayNames[id] ?? states[id]?.friendlyName ?? id
    }

    func isOn(_ id: String) -> Bool {
        guard let s = states[id]?.state else { return false }
        return ["on", "open", "opening", "playing", "cleaning", "unlocked"].contains(s)
    }

    /// Occupied when its presence sensor is on or someone is placed there.
    func isOccupied(_ roomId: String) -> Bool {
        if let sensor = HouseConfig.presence[roomId], isOn(sensor) { return true }
        return !people(in: roomId).isEmpty
    }

    /// A person's home or away and place, from Home Assistant's presence integration (see `Presence`).
    func presence(of person: Person) -> PersonPresence { Presence.person(person, state: state) }

    /// Whether Home Assistant's presence integration is placing people. While it isn't, the app shows
    /// home or away from Bluetooth alone, with no rooms, and says so. Always true in demo mode.
    var presenceIsRunning: Bool { isDemo || states.isEmpty || Presence.isRunning(state: state) }

    /// Where a person who is home is; nil while they are away.
    func placement(of person: Person) -> Placement? { presence(of: person).placement }

    /// When a person got to where they are, when known.
    func placedSince(_ person: Person) -> Date? { presence(of: person).roomSince }

    /// The room and floor a person is in, when they are placed in a room.
    func location(of person: Person) -> (room: Room, floor: Floor)? {
        guard let roomId = placement(of: person)?.roomId else { return nil }
        return HouseLayout.room(id: roomId).map { ($0.0, $0.1) }
    }

    /// Light level in lux from the room's sensor, or nil when it has no sensor or no reading.
    func illuminance(in roomId: String) -> Double? {
        guard let sensor = HouseConfig.illuminance[roomId], let text = states[sensor]?.state else { return nil }
        return Double(text)
    }

    var peopleHome: Int { HouseConfig.people.filter(isHome).count }

    /// Home, as Home Assistant's presence integration says: by Bluetooth and the front door.
    func isHome(_ person: Person) -> Bool { presence(of: person).isHome }

    /// When someone who is home got home, when known.
    func gotHome(_ person: Person) -> Date? {
        let p = presence(of: person)
        return p.isHome ? p.since : nil
    }

    /// When an away person left, when known.
    func awaySince(_ person: Person) -> Date? {
        let p = presence(of: person)
        return p.isHome ? nil : p.since
    }

    /// Everyone home the house can't name: rooms a sensor sees someone in with nobody placed there,
    /// and guests in with their own door code.
    var othersHome: OthersHome {
        if let others = Presence.others(state: state) { return others }
        let rooms = HouseLayout.floors.flatMap(\.rooms).map(\.id).filter { room in
            guard let sensor = HouseConfig.presence[room], isOn(sensor) else { return false }
            return people(in: room).isEmpty
        }
        return OthersHome(rooms: rooms, guests: [])
    }

    /// The people placed in a room.
    func people(in roomId: String) -> [Person] {
        HouseConfig.people.filter { placement(of: $0)?.roomId == roomId }
    }

    /// The people known to be on a floor but not in which room.
    func peopleOnFloorOnly(_ floorId: String) -> [Person] {
        HouseConfig.people.filter { placement(of: $0).map { $0.floorId == floorId && $0.roomId == nil } ?? false }
    }

    /// Anything in the house that needs doing, the most serious first.
    var alerts: [HomeAlert] { AlertRules.alerts(state: state) }

    /// The alerts Home shows: those not marked as read.
    var unreadAlerts: [HomeAlert] { readAlerts.unread(alerts) }

    /// Marks an alert as read, which takes it off Home until it is over or gets more serious.
    func markRead(_ alert: HomeAlert) {
        readAlerts.markRead(alert)
        saveReadAlerts()
    }

    func markUnread(_ alert: HomeAlert) {
        readAlerts.markUnread(alert)
        saveReadAlerts()
    }

    /// Forgets the read marks of alerts that are over, so one that comes back shows on Home again.
    /// Only while the house is current: with no states there are no alerts, which says nothing.
    private func forgetEndedAlerts() {
        guard !readAlerts.isEmpty, connection == .connected || connection == .demo else { return }
        let before = readAlerts
        readAlerts.forgetEnded(current: alerts)
        if readAlerts != before { saveReadAlerts() }
    }

    private func saveReadAlerts() {
        guard !isDemo else { return }
        UserDefaults.standard.set(readAlerts.marks, forKey: Preference.readAlerts)
    }

    /// "46° · Partly cloudy · Springfield", or nil without a reading.
    var weatherLine: String? {
        let weather = states[HouseConfig.weather]
        let temperature = (weather?.attributes["temperature"] as? NSNumber)?.doubleValue
        return WeatherSummary.line(state: weather?.state, temperature: temperature)
    }

    var weatherCondition: String? { states[HouseConfig.weather]?.state }

    /// An entity's reading, with the front door's lock and door sensor taken from whichever of Yale's
    /// cloud and Bluetooth heard a change last, and the lock's battery from Bluetooth (see `Readings`).
    func reading(_ id: String) -> EntityState? { Readings.reading(id) { states[$0] } }

    var isFrontDoorLocked: Bool { reading(HouseConfig.frontDoor)?.state == "locked" }

    var frontDoorLock: LockState { LockState(reading(HouseConfig.frontDoor)?.state) }

    /// True when nothing is heard from the front door's lock, so what the app shows for it is its last
    /// reading and the door's open or closed comes from the alarm (see `Readings`).
    var isFrontDoorLockSilent: Bool { Readings.lockIsSilent { states[$0] } }

    /// What the Front Door card says while the lock is silent; nil while the lock is heard.
    var silentLockNote: String? {
        guard isFrontDoorLockSilent else { return nil }
        return Readings.silentLockNote(lock: frontDoorLock, doorIsOpen: isFrontDoorOpen,
                                       doorIsFromAlarm: Readings.isFromAlarm(HouseConfig.frontDoorContact) { states[$0] })
    }

    /// True when the front door is open, false when closed, nil when its sensor has no reading.
    var isFrontDoorOpen: Bool? { isDoorOpen("front_door") }

    /// Whether a door on the floor plan is open, from its contact sensor. Nil when there is no sensor or no reading.
    func isDoorOpen(_ doorId: String) -> Bool? {
        guard let sensor = HouseConfig.doorContacts[doorId] else { return nil }
        switch reading(sensor)?.state {
        case "on": return true
        case "off": return false
        default: return nil
        }
    }

    /// The state of the lock on a door on the floor plan, or nil when that door has no lock.
    func lockState(forDoor doorId: String) -> LockState? {
        HouseConfig.doorLocks[doorId].map { LockState(reading($0)?.state) }
    }

    var lightsOn: Int { HouseConfig.lights.values.filter(isOn).count }

    // MARK: - Actions

    func toggle(_ entityId: String) {
        call(entityId.components(separatedBy: ".").first ?? "homeassistant", "toggle", entityId)
    }

    /// Counts the routines run, for a tap of feedback each time.
    private(set) var lastActivatedScene = 0

    func activate(_ scene: HomeScene) {
        lastActivatedScene += 1
        let domain = scene.id.hasPrefix("script.") ? "script" : "scene"
        call(domain, "turn_on", scene.id)
    }

    /// When a routine last ran, from Home Assistant: a script keeps it in its attributes, a scene as its state.
    func lastRun(_ scene: HomeScene) -> Date? {
        guard let state = states[scene.id] else { return nil }
        let text = scene.id.hasPrefix("script.") ? state.attributes["last_triggered"] as? String : state.state
        return text.flatMap(ISO8601DateFormatter.haDate)
    }

    func playPause(_ speaker: String) { call("media_player", "media_play_pause", speaker) }
    func nextTrack(_ speaker: String) { call("media_player", "media_next_track", speaker) }
    func previousTrack(_ speaker: String) { call("media_player", "media_previous_track", speaker) }

    /// Turns shuffle on or off for the group `speaker` leads.
    func setShuffle(_ isOn: Bool, on speaker: String) {
        call("media_player", "shuffle_set", [speaker], data: ["shuffle": isOn])
    }

    /// Sets how the group `speaker` leads repeats: off, all, or one song.
    func setRepeat(_ mode: RepeatMode, on speaker: String) {
        call("media_player", "repeat_set", [speaker], data: ["repeat": mode.rawValue])
    }

    /// The speaker the Music screen shows and controls (see `Music.coordinator`).
    var musicCoordinator: String? { Music.coordinator(preferred: musicFocus, state: state) }

    /// Sets one speaker's volume, 0 to 100.
    func setVolume(_ percent: Int, on speaker: String) {
        guard isAvailable(speaker) else { return }
        call("media_player", "volume_set", [speaker], data: ["volume_level": Double(min(max(percent, 0), 100)) / 100])
    }

    /// Adds a speaker to what is playing, or takes it out.
    func setMusic(on speaker: String, _ isOn: Bool) {
        guard let lead = musicCoordinator else { return }
        let members = Music.group(of: lead, state: state)
        if isOn {
            guard isAvailable(speaker), !members.contains(speaker) else { return }
            call("media_player", "join", [lead], data: ["group_members": [speaker]])
        } else if members.contains(speaker) {
            call("media_player", "unjoin", [speaker])
        }
    }

    /// The address of a speaker's artwork or a media browser thumbnail. Home Assistant gives its own
    /// as a path, which carries a key for that one picture and nothing else.
    func artworkURL(_ picture: String?) -> URL? {
        guard let picture, !picture.isEmpty else { return nil }
        if picture.hasPrefix("/") {
            guard let base = credentials?.url(for: route ?? .home),
                  var parts = URLComponents(url: base, resolvingAgainstBaseURL: false),
                  let path = URLComponents(string: picture) else { return nil }
            parts.percentEncodedPath = path.percentEncodedPath
            parts.percentEncodedQuery = path.percentEncodedQuery
            return parts.url
        }
        return URL(string: picture)
    }

    /// What a speaker's media browser holds at `item`; its top level for nil. Nil when Home
    /// Assistant does not answer.
    func browseMedia(_ item: MediaItem?) async -> [MediaItem]? {
        if isDemo { return DemoMusic.children(of: item) }
        guard let client, let speaker = musicCoordinator else { return nil }
        var payload: [String: Any] = ["type": "media_player/browse_media", "entity_id": speaker]
        if let item {
            payload["media_content_type"] = item.contentType
            payload["media_content_id"] = item.contentId
        }
        guard let reply = try? await client.request(payload) as? [String: Any] else { return nil }
        return MediaItem(json: reply)?.children
    }

    /// Whether the Choose music screen can search: signed in to Spotify on this phone, or demo mode.
    var canSearchSpotify: Bool { isDemo || spotify.isSignedIn }

    /// Searches Spotify; demo mode searches its made-up library. `library` is Spotify's place in
    /// Home Assistant's media browser, so that albums and playlists found open through it.
    func searchSpotify(_ query: String, library: String?) async throws -> SpotifyResults {
        if isDemo { return DemoMusic.search(query) }
        return try await spotify.search(query, library: library)
    }

    /// True for a Spotify artist. Home Assistant 2026.12.1 cannot open one (it asks Spotify for the
    /// artist's top songs, which Spotify stopped giving in February 2026), so the app asks Spotify.
    func isSpotifyArtist(_ item: MediaItem) -> Bool {
        item.mediaClass == "artist" && (isDemo || SpotifySearch.artistId(item.contentId) != nil)
    }

    /// A Spotify artist's songs and albums. Demo mode makes them up.
    func spotifyArtist(_ item: MediaItem, library: String?) async throws -> SpotifyResults {
        if isDemo { return DemoMusic.artistPage(item.title) }
        guard let id = SpotifySearch.artistId(item.contentId) else { return SpotifyResults() }
        return try await spotify.artist(id: id, name: item.title, library: library)
    }

    /// Starts `pick` on `speakers`, grouping them first. Returns whether Home Assistant took it.
    ///
    /// A song picked inside a playlist or album starts the whole of it from that song: the playlist
    /// replaces the Sonos queue, then `sonos.play_queue` jumps to the song's place. If either step
    /// fails, or the speaker is not on that song a few seconds later (the queue and Spotify's list
    /// can differ, such as a song Spotify cannot play here), it plays the song alone instead.
    func play(_ pick: MusicPick, on speakers: [String]) async -> Bool {
        guard let change = Music.change(to: speakers, state: state) else { return false }
        musicFocus = change.coordinator
        let lead = [change.coordinator]
        guard await send("media_player", "unjoin", change.unjoin) else { return false }
        if !change.join.isEmpty {
            guard await send("media_player", "join", lead, data: ["group_members": change.join]) else { return false }
        }
        if let container = pick.container,
           await send("media_player", "play_media", lead, data: Self.mediaData(container, enqueue: "replace")) {
            if pick.position == 0 { return true }
            if await send("sonos", "play_queue", lead, data: ["queue_position": pick.position]),
               await isPlaying(title: pick.item.title, on: change.coordinator) {
                return true
            }
        }
        return await send("media_player", "play_media", lead, data: Self.mediaData(pick.item, enqueue: "replace"))
    }

    private static func mediaData(_ item: MediaItem, enqueue: String) -> [String: Any] {
        ["media_content_id": item.contentId, "media_content_type": item.contentType, "enqueue": enqueue]
    }

    /// Waits up to four seconds for `speaker` to report that it plays `title`.
    private func isPlaying(title: String, on speaker: String) async -> Bool {
        for _ in 0..<16 {
            if Music.isPlaying(title: title, on: states[speaker]) { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }

    /// Calls a service and waits for Home Assistant's answer, so that steps happen in order.
    private func send(_ domain: String, _ service: String, _ entityIds: [String], data: [String: Any] = [:]) async -> Bool {
        guard !entityIds.isEmpty else { return true }
        if isDemo {
            for id in entityIds { simulate(domain: domain, service: service, entityId: id, data: data) }
            return true
        }
        guard let client else { return false }
        let reply = try? await client.request([
            "type": "call_service", "domain": domain, "service": service,
            "target": ["entity_id": entityIds], "service_data": data,
        ])
        return reply != nil
    }

    // MARK: - Pets

    /// A reading from 0 to 100, such as the litter drawer or the food level. Nil when there is none.
    func percentage(_ entityId: String) -> Double? {
        Double(states[entityId]?.state ?? "")
    }

    /// False when Home Assistant has no such entity or cannot reach the device behind it.
    func isAvailable(_ entityId: String) -> Bool {
        guard let state = states[entityId]?.state else { return false }
        return state != "unavailable"
    }

    /// Has the feeder dispense one snack portion.
    func giveSnack() { call("button", "press", HouseConfig.feederSnack) }

    /// Starts a clean cycle on the litter box.
    func startLitterCleanCycle() { call("vacuum", "start", HouseConfig.litterRobot) }

    /// Presses the litter box's reset, which clears a fault and may start a cycle.
    func resetLitterBox() { call("button", "press", HouseConfig.litterRobotReset) }

    /// The choices a setting offers (a Home Assistant select), in its own order.
    func options(_ entityId: String) -> [String] {
        (states[entityId]?.attributes["options"] as? [Any] ?? []).map { $0 as? String ?? "\($0)" }
    }

    /// Sets a setting to one of its choices.
    func choose(_ option: String, for entityId: String) {
        if isDemo {
            setDemo(entityId, option)
        } else {
            client?.callService(domain: "select", service: "select_option", entityId: entityId, data: ["option": option])
        }
    }

    /// A reading that is a time, such as the feeder's next feeding. Nil when there is none.
    func date(_ entityId: String) -> Date? {
        states[entityId].flatMap { ISO8601DateFormatter.haDate($0.state) }
    }

    /// A reading that is a number in some unit, such as the cat's weight.
    func number(_ entityId: String) -> (value: Double, unit: String?)? {
        guard let state = states[entityId], let value = Double(state.state) else { return nil }
        return (value, state.attributes["unit_of_measurement"] as? String)
    }

    /// Today's lines for one pet device, newest first.
    func petEvents(for entityId: String, now: Date = Date()) -> [ActivityItem] {
        petEvents.filter { $0.id.hasPrefix("\(entityId)@") && Calendar.current.isDate($0.date, inSameDayAs: now) }
    }

    /// Loads what the litter box and the feeder have done since midnight.
    func loadPetEvents() async {
        let interval = ActivityRange.today.interval()
        let ids = [HouseConfig.litterRobotStatus, HouseConfig.feederLastFeeding]
        var loaded: [ActivityItem]
        if isDemo {
            loaded = demoActivity(in: interval).filter { $0.kind == .pets }
        } else {
            guard let client,
                  let reply = try? await client.request([
                    "type": "logbook/get_events",
                    "start_time": ISO8601DateFormatter.ha.string(from: interval.start),
                    "end_time": ISO8601DateFormatter.ha.string(from: interval.end),
                    "entity_ids": ids,
                  ]) as? [[String: Any]] else { return }
            loaded = ActivityFeed.items(fromLogbook: reply).items
        }
        // Keep anything that happened while the request was out.
        let known = Set(loaded.map(\.id))
        loaded += petEvents.filter { !known.contains($0.id) && interval.contains($0.date) }
        petEvents = loaded.sorted { $0.date > $1.date }
    }

    // MARK: - Shades

    /// Where a shade is and whether it is moving.
    func reading(_ shade: Shade) -> ShadeReading { ShadeReading(states[shade.id]) }

    func battery(_ shade: Shade) -> ShadeBattery {
        ShadeBattery(level: percentage(shade.battery), saysLow: states[shade.batteryLow]?.state == "on",
                     isCharging: states[shade.chargeState]?.state == "charging")
    }

    func shades(in roomId: String) -> [Shade] { HouseConfig.shades.filter { $0.room == roomId } }

    /// Counts the commands sent to shades, for a tap of feedback each time.
    private(set) var lastShadeCommand = 0

    func openShades(_ shades: [Shade]) { sendToShades(shades, "open_cover") }
    func closeShades(_ shades: [Shade]) { sendToShades(shades, "close_cover") }
    func stopShades(_ shades: [Shade]) { sendToShades(shades, "stop_cover") }

    /// Moves shades to a height, from 0 (closed) to 100 (open).
    func setShades(_ shades: [Shade], position: Int) {
        sendToShades(shades, "set_cover_position", data: ["position": min(max(position, 0), 100)])
    }

    /// One request for all the shades given, leaving out any that are not responding.
    private func sendToShades(_ shades: [Shade], _ service: String, data: [String: Any] = [:]) {
        let ids = ShadeRules.targets(shades.map { ($0, reading($0)) })
        guard !ids.isEmpty else { return }
        lastShadeCommand += 1
        call("cover", service, ids, data: data)
    }

    // MARK: - Climate

    /// Something asked of a climate unit. Nil for what it leaves alone.
    private struct ClimateChange {
        var mode: ClimateMode?
        var target: Int?
        var fan: ClimateFan?

        /// Home Assistant reports everything that was asked for.
        func isDone(_ reading: ClimateReading) -> Bool {
            (mode == nil || reading.mode == mode) && (target == nil || reading.target == target)
                && (fan == nil || reading.fan == fan?.rawValue)
        }
    }

    /// Taps on plus and minus this close together go to the house as one change.
    private static let climateSettle: Duration = .milliseconds(700)
    /// How long the house has to report a change before the app shows the old setting again.
    private static let climateAnswer: TimeInterval = 15

    private func climateEntity(_ unit: ClimateUnit) -> String? { isDemo ? unit.demoEntityId : unit.entityId }

    /// A unit as Home Assistant last reported it.
    private func reported(_ unit: ClimateUnit) -> ClimateReading {
        ClimateReading(climateEntity(unit).flatMap { states[$0] })
    }

    /// A unit as it is, with what was just asked of it.
    func reading(_ unit: ClimateUnit) -> ClimateReading {
        var reading = reported(unit)
        guard reading.isConnected, let change = climatePending[unit.id] else { return reading }
        if let mode = change.mode, mode != reading.mode {
            reading.mode = mode
            reading.isRunning = false
        }
        if let target = change.target {
            reading.target = target
            // Past its new target it stops; whether it starts is for the house to say.
            if let now = reading.current, reading.mode == .cool ? now <= target : now >= target { reading.isRunning = false }
        }
        if let fan = change.fan { reading.fan = fan.rawValue }
        return reading
    }

    var climate: [ClimateState] { HouseConfig.climateUnits.map { ($0, reading($0)) } }
    /// Off, Heat or Cool, for the whole house.
    var climateMode: ClimateMode { ClimateRules.houseMode(climate.map(\.reading)) }
    /// True once Home Assistant knows any unit's controller, even one it cannot reach just now.
    var hasClimate: Bool { climate.contains { $0.reading.link != .none } }
    func climateUnit(in roomId: String) -> ClimateUnit? { HouseConfig.climateUnits.first { $0.rooms.contains(roomId) } }

    var climateTroubles: [ClimateRules.Trouble] {
        ClimateRules.troubles(climate, stuck: climateStuck, house: climateMode) { shortTime($0, at: true) }
    }

    /// Counts the changes made to the heating and cooling, for a tap of feedback each time.
    private(set) var lastClimateCommand = 0

    /// Sets one unit's target, within the app's limits.
    func setTarget(_ unit: ClimateUnit, to target: Int) {
        let target = ClimateRules.clamp(target)
        guard reading(unit).hasTarget, reading(unit).target != target else { return }
        ask(unit, ClimateChange(target: target), after: Self.climateSettle)
    }

    /// Turns one unit on in the house's mode, or off. With the house off it comes on alone, in the
    /// mode the house was last in.
    func setClimate(_ unit: ClimateUnit, on: Bool) {
        guard reading(unit).isConnected else { return }
        if on {
            var mode = climateMode
            if mode == .off {
                mode = climateMemory.lastMode
                climateMemory.on = []
            }
            climateMemory.keptOff.remove(unit.id)
            ask(unit, ClimateChange(mode: mode, target: climateMemory.target(for: unit.id, mode: mode)))
        } else {
            // Turning off the last one on turns the house off, which says nothing about this unit.
            if climate.contains(where: { $0.unit.id != unit.id && $0.reading.isOn }) { climateMemory.keptOff.insert(unit.id) }
            ask(unit, ClimateChange(mode: .off))
        }
        saveClimateMemory()
    }

    func setFan(_ unit: ClimateUnit, to fan: ClimateFan) {
        guard reading(unit).isConnected else { return }
        ask(unit, ClimateChange(fan: fan))
    }

    /// What switching the house would ask of each unit.
    func climateOrders(for mode: ClimateMode) -> [ClimateRules.Order] {
        var memory = climateMemory
        memory.learn(climate)
        return ClimateRules.orders(for: mode, states: climate, memory: memory)
    }

    /// Switches the whole house to Off, Heat or Cool.
    func setClimateMode(_ mode: ClimateMode) {
        let orders = climateOrders(for: mode)
        climateMemory.learn(climate)
        // Every unit goes off together, so none was turned off on its own.
        if mode == .off { climateMemory.on = [] }
        saveClimateMemory()
        for order in orders { ask(order.unit, ClimateChange(mode: order.mode, target: order.target)) }
    }

    /// Shows a change at once and sends it, after a pause that further taps restart. If the house
    /// doesn't take it, the old setting comes back and `climateProblem` says so.
    private func ask(_ unit: ClimateUnit, _ change: ClimateChange, after pause: Duration = .zero) {
        guard canSendCommands, let entityId = climateEntity(unit) else { return }
        var wanted = climatePending[unit.id] ?? ClimateChange()
        if let mode = change.mode {
            wanted.mode = mode
            wanted.target = change.target
        } else if let target = change.target {
            wanted.target = target
        }
        if let fan = change.fan { wanted.fan = fan }
        climatePending[unit.id] = wanted
        lastClimateCommand += 1
        climateTasks[unit.id]?.cancel()
        climateTasks[unit.id] = Task { [weak self] in
            try? await Task.sleep(for: pause)
            guard let self, !Task.isCancelled else { return }
            let taken = await self.sendClimate(entityId, wanted)
            let deadline = Date().addingTimeInterval(taken ? Self.climateAnswer : 0)
            while !Task.isCancelled, !wanted.isDone(self.reported(unit)), Date() < deadline {
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled else { return }
            if !wanted.isDone(self.reported(unit)) {
                self.climateProblem = "The \(unit.name) didn't take the change. It is showing what it is set to now."
            }
            self.climatePending[unit.id] = nil
            self.climateTasks[unit.id] = nil
        }
    }

    /// Sends one change to one unit. False when Home Assistant refuses it.
    private func sendClimate(_ entityId: String, _ change: ClimateChange) async -> Bool {
        var calls: [(service: String, data: [String: Any])] = []
        if change.mode == .off {
            calls.append(("set_hvac_mode", ["hvac_mode": "off"]))
        } else if let target = change.target {
            var data: [String: Any] = ["temperature": target]
            if let mode = change.mode { data["hvac_mode"] = mode.service }
            calls.append(("set_temperature", data))
        } else if let mode = change.mode {
            calls.append(("set_hvac_mode", ["hvac_mode": mode.service]))
        }
        if let fan = change.fan { calls.append(("set_fan_mode", ["fan_mode": fan.rawValue])) }
        for (service, data) in calls {
            if isDemo {
                simulate(domain: "climate", service: service, entityId: entityId, data: data)
                continue
            }
            guard let client, canSendCommands,
                  (try? await client.request(["type": "call_service", "domain": "climate", "service": service,
                                              "target": ["entity_id": entityId], "service_data": data])) != nil
            else { return false }
        }
        return true
    }

    /// Drops changes on their way and starts from nothing, when the house goes or changes.
    private func clearClimate() {
        climateTasks.values.forEach { $0.cancel() }
        climateTasks = [:]
        climatePending = [:]
        climateLearning?.cancel()
        climateLearning = nil
        demoClimateTask?.cancel()
        demoClimateTask = nil
        climateStuck = []
        climateProblem = nil
    }

    /// Learns the units' targets a few seconds after they last changed: while the house is being
    /// switched its units change one by one, and halfway through they would teach the wrong thing.
    private func learnClimateSoon() {
        climateLearning?.cancel()
        climateLearning = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !Task.isCancelled, self.climatePending.isEmpty, self.showsHouse else { return }
            self.climateMemory.learn(HouseConfig.climateUnits.map { ($0, self.reported($0)) })
            self.saveClimateMemory()
        }
    }

    private func saveClimateMemory() {
        guard !isDemo, let data = try? JSONEncoder().encode(climateMemory) else { return }
        UserDefaults.standard.set(data, forKey: Preference.climateMemory)
    }

    private func loadClimateMemory() {
        climateMemory = UserDefaults.standard.data(forKey: Preference.climateMemory)
            .flatMap { try? JSONDecoder().decode(ClimateMemory.self, from: $0) } ?? ClimateMemory()
    }

    /// Looks at the last hour of each unit that is far from its target, for one that is getting
    /// nowhere. Only Home Assistant's history can say; the app sees no further back than it was opened.
    func checkClimate() async {
        guard !isDemo else { return }
        let far = climate.filter { state in
            guard state.reading.isOn, let current = state.reading.current, let target = state.reading.target else { return false }
            return Double(state.reading.mode == .cool ? current - target : target - current) >= ClimateRules.stuckGap
        }
        let ids = far.compactMap(\.unit.entityId)
        guard !ids.isEmpty else {
            climateStuck = []
            return
        }
        let now = Date()
        guard let history = await climateHistory(ids, from: now.addingTimeInterval(-3600), to: now) else { return }
        climateStuck = Set(far.filter { state in
            ClimateRules.isStuck(ClimateRules.samples(fromHistory: history[state.unit.entityId ?? ""] ?? []), now: now)
        }.map(\.unit.id))
    }

    private func climateHistory(_ ids: [String], from start: Date, to end: Date) async -> [String: [[String: Any]]]? {
        guard let client, !ids.isEmpty else { return nil }
        return try? await client.request([
            "type": "history/history_during_period",
            "start_time": ISO8601DateFormatter.ha.string(from: start),
            "end_time": ISO8601DateFormatter.ha.string(from: end),
            "entity_ids": ids, "minimal_response": false, "no_attributes": false, "significant_changes_only": true,
        ]) as? [String: [[String: Any]]]
    }

    // MARK: - Shades' history

    /// What a shade has done over the last ten days (about as far back as Home Assistant keeps),
    /// newest first, and when its battery was last charged: nil when no charge is on record.
    func shadeHistory(_ shade: Shade) async -> (events: [ActivityItem], lastCharged: Date?) {
        let now = Date()
        let interval = DateInterval(start: now.addingTimeInterval(-10 * 24 * 3600), end: now)
        if isDemo {
            let events = demoActivity(in: interval).filter { $0.id.hasPrefix("\(shade.id)@") }
            let days = Self.demoDaysSinceCharged[shade.id]
            return (events, days.map { now.addingTimeInterval(-Double($0) * 24 * 3600) })
        }
        guard let client,
              let reply = try? await client.request([
                "type": "logbook/get_events",
                "start_time": ISO8601DateFormatter.ha.string(from: interval.start),
                "end_time": ISO8601DateFormatter.ha.string(from: interval.end),
                "entity_ids": [shade.id, shade.batteryLow, shade.chargeState],
              ]) as? [[String: Any]] else { return ([], nil) }
        let events = ActivityFeed.items(fromLogbook: reply).items.sorted { $0.date > $1.date }
        return (events, ShadeRules.lastCharged(fromLogbook: reply, chargeState: shade.chargeState))
    }

    /// Rooms where a presence sensor sees someone and nobody is placed: "Someone". The sensors
    /// can't count, so a room with a person placed in it never also shows someone unknown.
    func unidentifiedRooms(on floor: Floor? = nil) -> [Room] {
        let rooms = Set(othersHome.rooms)
        let floors = floor.map { [$0] } ?? HouseLayout.floors
        return floors.flatMap(\.rooms).filter { rooms.contains($0.id) }
    }

    // MARK: - Alarm

    var alarm: AlarmStatus { AlarmStatus(states[HouseConfig.alarm]?.state) }
    /// When the alarm's state last changed, such as when the exit delay began.
    var alarmChanged: Date? { states[HouseConfig.alarm]?.lastChanged }
    /// Doors and windows the alarm sees open.
    var openAlarmZones: [AlarmZone] { AlarmRules.open { self.states[$0]?.state } }
    /// Flood sensors that feel water.
    var wetAlarmZones: [AlarmZone] { AlarmRules.zones(.water).filter { states[$0.entityId]?.state == "on" } }
    func alarmDetectors(_ kind: AlarmZone.Kind) -> AlarmRules.Detectors { AlarmRules.detectors(kind) { self.states[$0]?.state } }
    /// Whether the panel bypasses open doors and windows by itself when armed. Taken to be on without a reading.
    var alarmAutoBypass: Bool { states[HouseConfig.alarmAutoBypass]?.state != "off" }
    /// The mode the app last armed, so the exit delay can say "Arming Away": Home Assistant says only "arming".
    private(set) var armingMode: AlarmMode?

    /// What set the alarm off, when it is going off: "Smoke detected", or nil when the panel doesn't say.
    var alarmCause: String? { AlarmRules.cause { self.states[$0]?.state } }

    /// Arms the alarm. Arming needs no code. The four arming switches are set first, every time, from
    /// the arm sheet's choices: Home Assistant sends their values with the arm.
    func armAlarm(_ mode: AlarmMode, silent: Bool, noEntryDelay: Bool) async throws {
        armingMode = mode
        let bypass = !openAlarmZones.isEmpty && !alarmAutoBypass
        if isDemo {
            simulateArm(mode)
            return
        }
        for item in AlarmRules.armingSwitches(silent: silent, noEntryDelay: noEntryDelay, bypass: bypass) {
            try await alarmService("switch", item.on ? "turn_on" : "turn_off", item.entityId)
        }
        try await alarmService("alarm_control_panel", mode.service, HouseConfig.alarm)
    }

    /// Disarms the alarm with the code, which Home Assistant checks. Throws `AlarmError.wrongCode` when
    /// it refuses the code. The caller confirms it is the owner first (see `confirmOwner`), except to
    /// cancel arming during the exit delay.
    func disarmAlarm(code: String) async throws {
        if isDemo {
            guard code == Self.demoAlarmCode else { throw AlarmError.wrongCode }
            demoArmTask?.cancel()
            setDemo(HouseConfig.alarm, "disarmed")
            return
        }
        try await alarmService("alarm_control_panel", "alarm_disarm", HouseConfig.alarm, data: ["code": code])
    }

    /// Calls a service and waits for Home Assistant's answer, so a refusal (a wrong code, open zones,
    /// a panel that does not answer) reaches the screen instead of vanishing.
    private func alarmService(_ domain: String, _ service: String, _ entityId: String, data: [String: Any] = [:]) async throws {
        guard let client else { throw AlarmError.notConnected }
        do {
            _ = try await client.request([
                "type": "call_service", "domain": domain, "service": service,
                "target": ["entity_id": entityId], "service_data": data,
            ])
        } catch let error as HomeAssistantClient.RequestError {
            throw AlarmError(message: error.message)
        }
    }

    /// The disarm code kept on this phone, if you chose to keep it. In the Keychain, on this device
    /// only, readable while the phone is unlocked. The app asks for Face ID or Touch ID before it uses
    /// it, except to cancel arming. Demo mode keeps its own, in memory.
    var savedAlarmCode: String? { isDemo ? demoSavedAlarmCode : Keychain.load(Self.alarmCodeKey) }
    func saveAlarmCode(_ code: String) {
        if isDemo { demoSavedAlarmCode = code } else { Keychain.save(code, for: Self.alarmCodeKey, accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly) }
        tellWidgetsAboutAlarmCode()
    }
    func forgetAlarmCode() {
        if isDemo { demoSavedAlarmCode = nil } else { Keychain.delete(Self.alarmCodeKey) }
        tellWidgetsAboutAlarmCode()
    }
    private static let alarmCodeKey = "alarmCode"
    /// Demo mode's disarm code, which its keypad shows.
    static let demoAlarmCode = "1234"
    @ObservationIgnored private var demoSavedAlarmCode: String?
    @ObservationIgnored private var demoArmTask: Task<Void, Never>?

    /// Face ID or Touch ID alone, without the passcode: when it fails, the app offers its keypad for
    /// the alarm code instead.
    func confirmOwner(_ reason: String) async -> Bool {
        let context = LAContext()
        context.localizedFallbackTitle = "Enter Alarm Code"
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)) ?? false
    }

    /// Demo mode's exit delay: ten seconds, then armed, unless disarmed first.
    private func simulateArm(_ mode: AlarmMode) {
        demoArmTask?.cancel()
        setDemo(HouseConfig.alarm, "arming")
        demoArmTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard !Task.isCancelled, let self, self.isDemo, self.alarm == .arming else { return }
            self.setDemo(HouseConfig.alarm, mode == .home ? "armed_home" : "armed_away")
        }
    }

    /// Unlock only after Face ID (or the device passcode) succeeds.
    func unlockFrontDoor() async -> Bool {
        let context = LAContext()
        do {
            let ok = try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                                      localizedReason: "Unlock the front door")
            if ok { call("lock", "unlock", HouseConfig.frontDoor) }
            return ok
        } catch {
            return false
        }
    }

    func lockFrontDoor() { call("lock", "lock", HouseConfig.frontDoor) }

    private func call(_ domain: String, _ service: String, _ entityId: String) {
        call(domain, service, [entityId])
    }

    /// Calls a service on several entities in one request, or acts it out in demo mode.
    private func call(_ domain: String, _ service: String, _ entityIds: [String], data: [String: Any] = [:]) {
        guard !entityIds.isEmpty else { return }
        if isDemo {
            for id in entityIds { simulate(domain: domain, service: service, entityId: id, data: data) }
        } else {
            client?.callService(domain: domain, service: service, entityIds: entityIds, data: data)
        }
    }

    /// Takes a new state. `quietly` leaves it out of Activity (demo mode's walk round the house, which
    /// would otherwise bury its believable day).
    private func apply(_ new: EntityState, quietly: Bool = false) {
        let old = states[new.entityId]
        states[new.entityId] = new
        shareWithWidgets()
        if old?.state != new.state { forgetEndedAlerts() }
        // A unit's new target leaves its state as it was, so this comes before the check for a change.
        if let unit = ActivityFeed.climateUnit(new.entityId) {
            learnClimateSoon()
            guard !quietly, activityRange.includesNow(),
                  let item = ActivityFeed.climateItem(unit, from: ClimateReading(old), to: ClimateReading(new), date: Date())
            else { return }
            activity = ActivityFeed.foldingClimate([item] + activity)
            return
        }
        if quietly { return }
        guard let old, old.state != new.state else { return }
        let now = Date()
        if new.entityId == HouseConfig.frontDoorOperator {
            guard activityRange.includesNow() else { return }
            // The lock says who worked it a few seconds after it changes: add that to the newest lock line.
            if let index = activity.firstIndex(where: { $0.systemImage.hasPrefix("lock") }),
               now.timeIntervalSince(activity[index].date) < 15,
               !ActivityFeed.contradicts(new.state, locked: activity[index].systemImage == "lock.fill") {
                activity[index].detail = ActivityFeed.operatorDetail(new.state)
            }
            return
        }
        if let item = ActivityFeed.item(entityId: new.entityId, state: new.state, attributes: new.attributes,
                                        date: now, friendlyName: displayName(new.entityId), previous: old.state) {
            if activityRange.includesNow() {
                activity.insert(item, at: 0)
                if item.kind == .alarm, item.title == ActivityFeed.alarmOffTitle {
                    activity = ActivityFeed.droppingBriefEntryDelays(activity)
                }
                // The lock's sensor and the alarm's contact both report the front door: show it once.
                if [HouseConfig.frontDoorContact, HouseConfig.alarmFrontDoor].contains(new.entityId) {
                    activity = ActivityFeed.droppingDoubledFrontDoor(activity)
                }
            }
            if item.kind == .pets { petEvents.insert(item, at: 0) }
        }
    }

    // MARK: - Voice

    /// Why a request to Assist got no reply.
    struct VoiceProblem: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Sends what was said or typed to Assist in Home Assistant, the same assistant the Voice speakers
    /// use, and returns its reply. The words go as text over the connection the app already has
    /// (`assist_pipeline/run`, from the intent stage to the intent stage): the phone turned speech into
    /// words itself, and speaks the reply itself. Home Assistant works out "here" from the signed-in
    /// user's room. Demo mode answers with its own matcher over the demo house (`DemoVoice`).
    func ask(_ text: String, conversationId: String? = nil) async throws -> VoiceReply {
        if isDemo { return await askDemo(text) }
        guard let client, canSendCommands else { throw VoiceProblem(message: "The app can't reach the house.") }
        // How the heating and cooling is set now, for Undo.
        let climateBefore = climate
        var payload: [String: Any] = ["type": "assist_pipeline/run", "start_stage": "intent", "end_stage": "intent",
                                      "input": ["text": text], "timeout": 30]
        if let conversationId { payload["conversation_id"] = conversationId }
        if let pipeline = AssistPipeline.toSend(saved: UserDefaults.standard.string(forKey: Preference.voicePipeline)) {
            payload["pipeline"] = pipeline
        }
        var model: String?
        let (events, sink) = AsyncStream.makeStream(of: [String: Any].self)
        let id = try await client.subscribe(payload) { sink.yield($0) }
        let timeout = Task { try? await Task.sleep(for: .seconds(30)); sink.finish() }
        defer {
            timeout.cancel()
            client.unsubscribe(id)
        }
        for await event in events {
            let data = event["data"] as? [String: Any] ?? [:]
            switch event["type"] as? String {
            case "intent-start":
                // The pipeline's agent, named in case it answers instead of the house.
                if let engine = data["engine"] as? String, !AssistPipeline.houseAgents.contains(engine) {
                    model = AssistPipeline.modelName(states[engine]?.attributes["friendly_name"] as? String)
                }
            case "intent-end":
                if var reply = VoiceReply(intentEnd: data, model: model) {
                    if reply.kind == .done {
                        let changed = reply.changed.compactMap { ActivityFeed.climateUnit($0.id)?.id }
                        for (unit, before) in climateBefore where changed.contains(unit.id) && before.isConnected {
                            reply.climateBefore[unit.id] = .init(mode: before.mode, target: before.target)
                        }
                    }
                    return reply
                }
            case "error":
                throw VoiceProblem(message: data["message"] as? String ?? "Home Assistant could not answer.")
            case "run-end":
                sink.finish()
            default:
                break
            }
        }
        throw VoiceProblem(message: "Home Assistant didn't answer.")
    }

    /// The Assist pipelines set up in Home Assistant, for Settings › Voice, and the one it prefers.
    /// Demo mode has two: the house alone, and the house with Claude behind it, which it prefers.
    func assistPipelines() async -> (pipelines: [AssistPipeline], preferred: String?) {
        if isDemo { return (DemoVoice.pipelines, DemoVoice.claudePipeline) }
        guard let client, let reply = try? await client.request(["type": "assist_pipeline/pipeline/list"]) as? [String: Any]
        else { return ([], nil) }
        let pipelines = (reply["pipelines"] as? [[String: Any]] ?? []).compactMap(AssistPipeline.init(json:))
        return (pipelines, reply["preferred_pipeline"] as? String)
    }

    /// `text` spoken in the voice of the assistant voice uses (Amber, from Home Assistant Cloud), as
    /// audio. Nil in demo mode, when that assistant has no voice, and when Home Assistant can't make
    /// it: the phone's own voice speaks instead.
    func spokenAudio(_ text: String) async -> Data? {
        guard !isDemo, let api = HouseAPI.saved() else { return nil }
        let answer = await assistPipelines()
        let saved = UserDefaults.standard.string(forKey: Preference.voicePipeline)
        guard let voice = AssistPipeline.chosen(from: answer.pipelines, saved: saved, preferred: answer.preferred)?.voice
        else { return nil }
        return await api.speech(text, voice: voice)
    }

    /// Remembers the language model behind the pipeline voice uses, for Siri (`VoiceFallback`).
    /// Run on connecting; Settings › Voice does the same when the choice changes.
    func rememberVoiceFallback() async {
        guard !isDemo else { return }
        let answer = await assistPipelines()
        guard !answer.pipelines.isEmpty else { return }
        let saved = UserDefaults.standard.string(forKey: Preference.voicePipeline)
        VoiceFallback.agent = AssistPipeline.chosen(from: answer.pipelines, saved: saved, preferred: answer.preferred)?.fallbackAgent
    }

    /// Puts the blinds a reply moved, and the heating and cooling it changed, back as they were.
    func undo(_ reply: VoiceReply) {
        let byPosition = Dictionary(grouping: reply.undo, by: \.value)
        for (position, entries) in byPosition {
            let shades = HouseConfig.shades.filter { shade in entries.contains { $0.key == shade.id } }
            setShades(shades, position: position)
        }
        for (id, before) in reply.climateBefore { set(id, before) }
    }

    /// Sets a climate unit as it was before, or as voice asks in demo mode.
    private func set(_ unitId: String, _ setting: VoiceReply.ClimateSetting) {
        guard let unit = HouseConfig.climateUnits.first(where: { $0.id == unitId }) else { return }
        switch setting.mode {
        case .off:
            setClimate(unit, on: false)
        case .heat, .cool:
            let target = setting.target ?? climateMemory.target(for: unitId, mode: setting.mode)
            climateMemory.keptOff.remove(unitId)
            ask(unit, ClimateChange(mode: setting.mode, target: ClimateRules.clamp(target)))
        case .other:
            // A mode only the wall thermostat sets: the target is all the app can put back.
            if let target = setting.target { setTarget(unit, to: target) }
        }
    }

    /// The person using the app: the Home Assistant user it is signed in as, or the phone's owner
    /// chosen in Settings. In demo mode, the first person.
    var voiceAsker: Person? {
        if isDemo { return HouseConfig.people.first }
        if let first = userName?.split(separator: " ").first.map(String.init),
           let person = HouseConfig.people.first(where: { $0.name == first }) { return person }
        let owner = UserDefaults.standard.string(forKey: Preference.pushOwner)
        return HouseConfig.people.first { $0.key == owner }
    }

    /// The room the person using the app is in, which "close the blinds" means with no room said.
    var voiceRoom: Room? { voiceAsker.flatMap { placement(of: $0)?.room } }

    /// True when Home Assistant reports the lock or the alarm exposed to Assist, which voice must
    /// never reach (see `AlertRules`).
    var voiceExposureProblem: Bool { states[HouseConfig.voiceExposed]?.state == "on" }

    /// The Voice speakers (Assist satellites) Home Assistant knows, for Settings › Voice.
    var voiceSpeakers: [EntityState] {
        states.values.filter { $0.entityId.hasPrefix("assist_satellite.") }.sorted { $0.entityId < $1.entityId }
    }

    /// Demo mode's answer, acted out on the demo house.
    private func askDemo(_ text: String) async -> VoiceReply {
        try? await Task.sleep(for: .milliseconds(450))
        let house = DemoVoice.House(
            frontDoorLocked: isFrontDoorLocked,
            frontDoorOpen: isFrontDoorOpen,
            people: HouseConfig.people.map { person in
                let place = placement(of: person)
                return (person.name, place?.roomId ?? (place == nil ? "away" : "home"))
            },
            othersHome: othersHome.rooms.count + othersHome.guests.count,
            shades: HouseConfig.shades.map { ($0, reading($0).position) },
            openings: openAlarmZones.filter { $0.entityId != HouseConfig.alarmFrontDoor }.map(\.name),
            alarm: states[HouseConfig.alarm]?.state ?? "disarmed",
            autoBypass: alarmAutoBypass,
            litterDrawer: percentage(HouseConfig.litterRobotDrawer),
            here: voiceRoom?.id,
            weather: states[HouseConfig.weather].flatMap { weather in
                (weather.attributes["temperature"] as? NSNumber).map { (weather.state, Int($0.doubleValue.rounded())) }
            },
            climate: climate, climateMode: climateMode)
        let plan = DemoVoice.answer(text, house: house)
        // What the demo house doesn't know goes to its stand-in for Claude, as Home Assistant's
        // pipeline would hand it on.
        let saved = UserDefaults.standard.string(forKey: Preference.voicePipeline)
        if plan.reply.notUnderstood,
           AssistPipeline.chosen(from: DemoVoice.pipelines, saved: saved, preferred: DemoVoice.claudePipeline)?.fallbackAgent != nil {
            try? await Task.sleep(for: .milliseconds(700))
            return DemoVoice.modelAnswer(text)
        }
        for command in plan.commands {
            switch command {
            case .shades(let ids, let position):
                setShades(HouseConfig.shades.filter { ids.contains($0.id) }, position: position)
            case .climate(let unit, let setting): set(unit, setting)
            case .lock: lockFrontDoor()
            case .arm(let mode): try? await armAlarm(mode, silent: false, noEntryDelay: false)
            case .routine(let id):
                if let scene = HouseConfig.scenes.first(where: { $0.id == id }) { activate(scene) }
            case .snack: giveSnack()
            case .pauseMusic:
                if let speaker = HouseConfig.speakers.first(where: { states[$0]?.state == "playing" }) { playPause(speaker) }
            case .playMusic(let pick, let speakers):
                _ = await play(pick, on: speakers)
            }
        }
        return plan.reply
    }

    // MARK: - Notifications

    /// Run at the start of signing out, while the address and token are still in the Keychain, so
    /// the phone can ask Home Assistant to stop sending it notifications (see `PushService`).
    @ObservationIgnored var onSignOut: () -> Void = {}

    /// Tells Home Assistant's push integration (`sherwani_push`, in `homeassistant/`) about this
    /// phone: its device token, which of Apple's push services the token is for, and the kinds of
    /// notification turned off on it. `person` says whose phone it is; without it Home Assistant
    /// goes by the signed-in user. Returns the key of the person the phone now belongs to.
    /// Demo mode tells nobody, and the phone is the first person's.
    func registerForPush(token: String, environment: PushEnvironment, name: String, muted: [String],
                         person: String?) async throws -> String {
        if isDemo { return person ?? HouseConfig.people.first?.key ?? "" }
        var data: [String: Any] = ["token": token, "environment": environment.rawValue, "name": name, "muted": muted]
        if let person { data["person"] = person }
        let answer = try await pushAction("register", data)
        guard let owner = answer["person"] as? String else {
            throw HomeAssistantClient.RequestError(message: "Home Assistant did not say whose phone this is")
        }
        return owner
    }

    /// Asks Home Assistant to send a test notification to every phone of one person. Returns how
    /// many phones Apple took it for.
    func sendTestPush(to person: String) async throws -> Int {
        let answer = try await pushAction("send", [
            "to": [person], "title": "Sherwani Manor", "message": "Notifications are working on this phone.",
            "link": AppLink.home.rawValue, "expires": 60,
        ])
        return answer["sent"] as? Int ?? 0
    }

    /// Calls one of the push integration's actions and waits for what it answers.
    private func pushAction(_ service: String, _ data: [String: Any]) async throws -> [String: Any] {
        guard let client, canSendCommands else {
            throw HomeAssistantClient.RequestError(message: "Not connected to Home Assistant")
        }
        let reply = try await client.request([
            "type": "call_service", "domain": "sherwani_push", "service": service,
            "service_data": data, "return_response": true,
        ])
        return (reply as? [String: Any])?["response"] as? [String: Any] ?? [:]
    }

    // MARK: - Activity

    /// Loads what happened over `range`: from Home Assistant's logbook, or made up in demo mode.
    func loadActivity(_ range: ActivityRange) async {
        activityRange = range
        let interval = range.interval()
        if isDemo {
            activity = demoActivity(in: interval)
            activityError = nil
            return
        }
        guard let client else { return }
        activityIsLoading = true
        defer { activityIsLoading = false }
        do {
            let reply = try await client.request([
                "type": "logbook/get_events",
                "start_time": ISO8601DateFormatter.ha.string(from: interval.start),
                "end_time": ISO8601DateFormatter.ha.string(from: interval.end),
                // The voice speakers too, for what they were asked.
                "entity_ids": ActivityFeed.entityIds + voiceSpeakers.map(\.entityId),
            ])
            // A newer request for other dates may have started while this one was waiting.
            guard activityRange == range else { return }
            var (items, operators) = ActivityFeed.items(fromLogbook: reply as? [[String: Any]] ?? [],
                                                        friendlyName: { self.displayName($0) })
            ActivityFeed.attachOperators(operators, to: &items)
            // The logbook leaves out the heating and cooling's targets, so those come from the history.
            // Activity is still shown without them.
            let climate = await climateHistory(HouseConfig.climateUnits.compactMap(\.entityId), from: interval.start, to: interval.end)
            guard activityRange == range else { return }
            items += ActivityFeed.climateItems(fromHistory: climate ?? [:])
            activity = items.sorted { $0.date > $1.date }
            activityError = nil
        } catch {
            guard activityRange == range else { return }
            activityError = "Could not load activity: \(error.localizedDescription)"
        }
    }

    // MARK: - Energy

    /// The house's electricity, day by day, as far back as Home Assistant has it. Unlike the
    /// logbook, these statistics are kept for good.
    func energyHistory() async throws -> EnergyHistory {
        if isDemo { return .demo() }
        guard let client else { throw HomeAssistantClient.RequestError(message: "Not connected to Home Assistant") }
        let reply = try await client.request([
            "type": "recorder/statistics_during_period",
            "start_time": "2020-01-01T00:00:00Z",
            "period": "day",
            "statistic_ids": [HouseConfig.energyUsage, HouseConfig.energyCost],
            "units": ["energy": "kWh"],
            "types": ["change"],
        ])
        return EnergyHistory(statistics: reply as? [String: Any] ?? [:],
                             usage: HouseConfig.energyUsage, cost: HouseConfig.energyCost)
    }

    // MARK: - Cameras

    /// A camera's events over the last day, newest first: motion, people seen, and for the front
    /// door the doorbell.
    func recentCameraEvents(_ cameraId: String, limit: Int = 10) async -> [ActivityItem] {
        let ids = HouseConfig.cameraEvents[cameraId] ?? []
        let now = Date()
        let interval = DateInterval(start: now.addingTimeInterval(-24 * 3600), end: now)
        if isDemo {
            let items = demoActivity(in: interval).filter { item in
                ids.contains { item.id.hasPrefix("\($0)@") } && interval.contains(item.date)
            }
            return Array(items.sorted { $0.date > $1.date }.prefix(limit))
        }
        guard let client, !ids.isEmpty,
              let reply = try? await client.request([
                "type": "logbook/get_events",
                "start_time": ISO8601DateFormatter.ha.string(from: interval.start),
                "end_time": ISO8601DateFormatter.ha.string(from: interval.end),
                "entity_ids": ids,
              ]) as? [[String: Any]] else { return [] }
        let items = reply.compactMap { event -> ActivityItem? in
            guard let entityId = event["entity_id"] as? String, let state = event["state"] as? String,
                  let when = event["when"] as? Double else { return nil }
            return ActivityFeed.item(entityId: entityId, state: state,
                                     attributes: event["attributes"] as? [String: Any] ?? [:],
                                     date: Date(timeIntervalSince1970: when))
        }
        return Array(items.sorted { $0.date > $1.date }.prefix(limit))
    }

    /// The newest still kept for a camera, if it is recent enough to show (see `CameraStill.maxAge`).
    func recentCameraStill(_ entityId: String, now: Date = Date()) -> CameraStill? {
        guard !isDemo, let still = cameraStills[entityId], CameraStill.isRecent(still.date, now: now) else { return nil }
        return still
    }

    /// Keeps a picture just taken from a camera's live stream, for its tile on the Security screen.
    /// A frame that is all but black (the stream had not started drawing) is not kept; returns
    /// whether it was.
    @discardableResult
    func keepCameraStill(_ image: UIImage, for entityId: String) -> Bool {
        guard !isDemo, Self.averageBrightness(of: image) >= 0.02 else { return false }
        let still = CameraStill(image: image, date: Date())
        cameraStills[entityId] = still
        CameraStillFiles.save(still, for: entityId)
        // The widgets show the Front Door camera's last still.
        if entityId == HouseConfig.cameras.first {
            SharedStore.saveStill(still)
            WidgetCenter.shared.reloadAllTimelines()
        }
        return true
    }

    /// The image's average brightness, from 0 (black) to 1, by drawing it into one pixel.
    static func averageBrightness(of image: UIImage) -> Double {
        guard let cgImage = image.cgImage else { return 0 }
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])) / 255
    }

    /// What a camera needs from the viewer to start a live stream (ICE servers, and whether it wants a data channel).
    func cameraClientConfig(_ entityId: String) async throws -> [String: Any] {
        guard let client else { throw HomeAssistantClient.RequestError(message: "Not connected to Home Assistant") }
        let reply = try await client.request(["type": "camera/webrtc/get_client_config", "entity_id": entityId])
        return reply as? [String: Any] ?? [:]
    }

    /// Offers a live (WebRTC) session to a camera. Home Assistant answers through `onEvent`.
    /// Returns the id to pass to `stopCameraStream`.
    func startCameraStream(_ entityId: String, offer: String, onEvent: @escaping ([String: Any]) -> Void) async throws -> Int {
        guard let client else { throw HomeAssistantClient.RequestError(message: "Not connected to Home Assistant") }
        let id = try await client.subscribe(["type": "camera/webrtc/offer", "entity_id": entityId, "offer": offer], onEvent: onEvent)
        if self.client === client { openCameraStreams += 1 }
        return id
    }

    func sendCameraCandidate(_ entityId: String, sessionId: String, candidate: [String: Any]) {
        guard let client else { return }
        Task {
            _ = try? await client.request(["type": "camera/webrtc/candidate", "entity_id": entityId,
                                           "session_id": sessionId, "candidate": candidate])
        }
    }

    func stopCameraStream(_ subscription: Int) {
        client?.unsubscribe(subscription)
        openCameraStreams = max(0, openCameraStreams - 1)
    }

    // MARK: - Widgets

    /// The house as the widgets show it: the front door, everyone as the app has placed them, and the shades.
    func widgetSnapshot(now: Date = .now) -> HouseSnapshot {
        let people = HouseConfig.people.map { person in
            let place = placement(of: person)
            return HouseSnapshot.PersonPlace(id: person.id, name: person.name, isHome: place != nil,
                                             roomId: place?.roomId, floorId: place?.floorId)
        }
        return HouseSnapshot.make(state: { self.states[$0] }, people: people, now: now, isDemo: isDemo,
                                  armingMode: armingMode)
    }

    /// Gives the widgets the house as it is now, a moment after it changes, and has them redraw.
    /// Away from the app they read Home Assistant themselves, when iOS lets them (see `HouseReader`
    /// in the widget extension).
    private func shareWithWidgets() {
        guard widgetShare == nil else { return }
        widgetShare = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self else { return }
            self.widgetShare = nil
            guard self.isDemo || self.connection == .connected, !self.states.isEmpty else { return }
            self.tellWidgetsAboutAlarmCode()
            let snapshot = self.widgetSnapshot()
            if let last = self.sharedWithWidgets, last.hasSameHouse(as: snapshot) { return }
            self.sharedWithWidgets = snapshot
            SharedStore.save(snapshot)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Tells the widgets whether to show demo data in place of the house.
    private func setWidgetsDemo(_ isOn: Bool) {
        guard SharedStore.isDemo != isOn else { return }
        SharedStore.isDemo = isOn
        sharedWithWidgets = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// A widget's Lock button pressed in demo mode: the widget cannot reach the made-up door, so the
    /// app locks it when it is next on screen.
    private func takeDemoLockFromWidget() {
        guard isDemo, SharedStore.demoLockRequested else { return }
        SharedStore.demoLockRequested = false
        lockFrontDoor()
    }

    /// A widget's Arm button pressed in demo mode. The widget shows the made-up alarm armed at once,
    /// with no exit delay, and the app's follows when it is next on screen.
    private func takeDemoArmFromWidget() {
        guard isDemo, let mode = SharedStore.demoArmRequested.flatMap(AlarmMode.init(rawValue:)) else { return }
        SharedStore.demoArmRequested = nil
        guard alarm == .disarmed else { return }
        demoArmTask?.cancel()
        setDemo(HouseConfig.alarm, mode == .home ? "armed_home" : "armed_away")
    }

    /// Tells the widgets whether the alarm's code is kept on this phone, and so whether Turn Off will
    /// ask for Face ID or the code. They are told only yes or no, never the code.
    private func tellWidgetsAboutAlarmCode() {
        let isKept = savedAlarmCode != nil
        guard SharedStore.alarmCodeIsKept != isKept else { return }
        SharedStore.alarmCodeIsKept = isKept
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Demo mode

    private func loadDemo() {
        isDemo = true
        connection = .demo
        setWidgetsDemo(true)
        SharedStore.demoLockRequested = false
        SharedStore.demoArmRequested = nil
        readAlerts = ReadAlerts()
        status = .disconnected
        // A made-up shopping list: twelve things to get, and a history of things bought before.
        shopping.startDemo()
        var s: [String: EntityState] = [:]
        func set(_ id: String, _ state: String, _ name: String? = nil) {
            s[id] = EntityState(entityId: id, state: state, attributes: name.map { ["friendly_name": $0] } ?? [:])
        }
        // Everyone is home: Robin in the Kitchen, Morgan in the Living Room, and someone without a phone
        // in the Playroom. Robin got home two hours ago and Morgan forty minutes ago, each with their
        // fingerprint. `startDemoPeople` walks them round, out of the house and back in through the front door.
        let settledAt = Date().addingTimeInterval(-25 * 60)
        for (person, ago) in zip(HouseConfig.people, [2 * 60 * 60, 40 * 60] as [TimeInterval]) {
            set(person.id, "home", person.name)
            for device in person.devices { set(device.tracker, "home") }
            s[person.homeSensor] = EntityState(entityId: person.homeSensor, state: "on", attributes: [
                "friendly_name": "\(person.name) home", "by_door": true,
                "since": ISO8601DateFormatter.ha.string(from: Date().addingTimeInterval(-ago))])
        }
        for sensor in HouseConfig.presence.values { set(sensor, "off") }
        for change in Self.demoWalk.first ?? [] {
            var attributes = change.attributes
            if HouseConfig.people.contains(where: { $0.placeSensor == change.id }) {
                attributes["room_since"] = ISO8601DateFormatter.ha.string(from: settledAt)
            }
            s[change.id] = EntityState(entityId: change.id, state: change.state, attributes: attributes, lastChanged: settledAt)
        }
        set(HouseConfig.frontDoor, "locked", "Front Door")
        for sensor in HouseConfig.doorContacts.values { set(sensor, "off") }
        // The lock reports over Bluetooth too (see `Readings`); the demo's twins say the same.
        for (cloud, twin) in HouseConfig.bluetoothTwins {
            s[twin] = s[cloud].map { EntityState(entityId: twin, state: $0.state, attributes: $0.attributes) }
        }
        set(HouseConfig.frontDoorOperator, "Keypad")
        // The battery reads over both links too; the app shows the Bluetooth figure.
        set(HouseConfig.frontDoorBattery, "86")
        set(HouseConfig.frontDoorBatteryBluetooth, "82")
        // The doorbell rang 40 minutes ago (an event entity's state is the time of its last event), or
        // just now when launched with "-simulateDoorbell", to try the doorbell screen.
        let ringAgo: TimeInterval = ProcessInfo.processInfo.arguments.contains("-simulateDoorbell") ? 5 : 40 * 60
        set(HouseConfig.doorbell, ISO8601DateFormatter.ha.string(from: Date().addingTimeInterval(-ringAgo)))
        // The alarm is off and every zone quiet, or as the launch arguments say: "-demoAlarm armed_away"
        // (or any state) to start there, "-demoWindowOpen" to leave the Kitchen right window open,
        // "-demoLeak" to have the Laundry's leak sensor wet.
        let arguments = ProcessInfo.processInfo.arguments
        let alarmState = arguments.firstIndex(of: "-demoAlarm").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        s[HouseConfig.alarm] = EntityState(entityId: HouseConfig.alarm, state: alarmState ?? "disarmed",
                                           attributes: ["friendly_name": "Alarm"], lastChanged: Date().addingTimeInterval(-3 * 3600))
        for zone in HouseConfig.alarmZones { set(zone.entityId, "off", zone.name) }
        if arguments.contains("-demoWindowOpen") { set("binary_sensor.zone7_kitchen_right_window", "on", "Kitchen right window") }
        if arguments.contains("-demoLeak") { set("binary_sensor.zone17_laundry_leak", "on", "Laundry") }
        if alarmState == "triggered" { set("binary_sensor.zone20_second_floor_smoke", "on", "2nd floor smoke detector") }
        set(HouseConfig.alarmAutoBypass, "on")
        for id in [HouseConfig.alarmExitSounds, HouseConfig.alarmEntryDelay, HouseConfig.alarmArmStayInstant, HouseConfig.alarmForceArm] {
            set(id, "off")
        }
        for (room, id) in HouseConfig.lights {
            set(id, ["kitchen", "living_room", "playroom"].contains(room) ? "on" : "off")
        }
        // The guest bedroom's shades are three-quarters up, the office's are up, and the primary bedroom's are
        // down, its middle one needing a charge.
        for (index, shade) in HouseConfig.shades.enumerated() {
            let (position, battery) = index < Self.demoShades.count ? Self.demoShades[index] : (100, 80)
            s[shade.id] = EntityState(entityId: shade.id, state: position == 0 ? "closed" : "open",
                                      attributes: ["current_position": position, "friendly_name": shade.fullName])
            set(shade.battery, String(battery))
            set(shade.batteryLow, battery < 10 ? "on" : "off")
            set(shade.chargeState, "not_charging")
        }
        // The Living Room and the Kitchen's Amp play a playlist together, a minute and a half into a
        // song; the Kitchen's Era 100 and the bedroom's speaker are quiet. Each is named as in Sonos, where
        // both Kitchen speakers are "Kitchen".
        let speakerNames = ["Living Room", "Kitchen", "Kitchen", "Bedroom"]
        let together = Array(HouseConfig.speakers.prefix(2))
        for (index, id) in HouseConfig.speakers.enumerated() {
            let plays = together.contains(id)
            var attributes: [String: Any] = [
                "volume_level": index < DemoMusic.volumes.count ? DemoMusic.volumes[index] : 0.25,
                "group_members": plays ? together : [id],
                "shuffle": false, "repeat": RepeatMode.all.rawValue,
            ]
            if index < speakerNames.count { attributes["friendly_name"] = speakerNames[index] }
            if plays { attributes.merge(DemoMusic.media(queue: DemoMusic.startingPlaylist, seconds: 84)) { $1 } }
            s[id] = EntityState(entityId: id, state: plays ? "playing" : "idle", attributes: attributes)
        }
        speakerModels = DemoMusic.models
        let cameraNames = ["Front door doorbell", "Backyard camera"]
        for (index, id) in HouseConfig.cameras.enumerated() {
            set(id, "streaming", index < cameraNames.count ? cameraNames[index] : nil)
        }
        seedDemoClimate(&s)
        set(HouseConfig.vacuum, "docked", "Vacuum")
        // The Matic is on its dock, or as the launch arguments say: "-demoMatic cleaning" (or returning,
        // paused, idle) to have it out, "-demoMatic stuck" (or any of Matter's error names) for a fault.
        let maticStates = ["docked", "cleaning", "returning", "paused", "idle"]
        let maticSays = arguments.firstIndex(of: "-demoMatic").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "docked"
        set(HouseConfig.matic, maticStates.contains(maticSays) ? maticSays : "error", "Matic")
        set(HouseConfig.maticError, maticStates.contains(maticSays) ? "no_error" : maticSays)
        set(HouseConfig.litterRobotDrawer, "86")
        set(HouseConfig.feederFood, "64")
        set(HouseConfig.litterRobotLitterLevel, "90")
        set(HouseConfig.litterRobot, "docked", "Litter box")
        set(HouseConfig.litterRobotStatus, "rdy")
        set(HouseConfig.litterRobotReset, "unknown")
        set(HouseConfig.feederSnack, "unknown")
        let meals = Self.demoMeals()
        set(HouseConfig.feederLastFeeding, ISO8601DateFormatter.ha.string(from: meals.last))
        // The rest of the pet screens: readings, settings with their choices, and switches.
        func choice(_ id: String, _ state: String, _ options: [String]) {
            s[id] = EntityState(entityId: id, state: state, attributes: ["options": options])
        }
        s[HouseConfig.litterRobotPetWeight] = EntityState(entityId: HouseConfig.litterRobotPetWeight, state: "10.4",
                                                         attributes: ["unit_of_measurement": "lb"])
        choice(HouseConfig.litterRobotWaitTime, "7", ["3", "7", "15", "25", "30"])
        choice(HouseConfig.litterRobotGlobeLight, "auto", ["off", "on", "auto"])
        choice(HouseConfig.litterRobotGlobeBrightness, "medium", ["low", "medium", "high"])
        choice(HouseConfig.litterRobotPanelBrightness, "high", ["low", "medium", "high"])
        set(HouseConfig.litterRobotPanelLock, "off")
        set(HouseConfig.litterRobotSleepStart, "unknown")
        set(HouseConfig.litterRobotSleepEnd, "unknown")
        set(HouseConfig.litterRobotLaserDirty, "off")
        set(HouseConfig.litterRobotHopper, "enabled")
        set(HouseConfig.litterRobotFirmware, "off")
        set(HouseConfig.feederNextFeeding, ISO8601DateFormatter.ha.string(from: meals.next))
        set(HouseConfig.feederDispensedToday, String(0.25 * Double(meals.today)))
        choice(HouseConfig.feederMealSize, "0.25", ["0.25", "0.125"])
        set(HouseConfig.feederGravityMode, "off")
        set(HouseConfig.feederNightLight, "on")
        set(HouseConfig.feederPanelLock, "off")
        for (room, sensor) in HouseConfig.illuminance {
            set(sensor, String(Int(Self.demoLux[room] ?? 100)))
        }
        // Partly cloudy, unless launched with "-demoWeather rainy" (or pouring, lightning-rainy,
        // snowy-rainy, or any other condition) to see the house in that weather.
        let demoWeather = UserDefaults.standard.string(forKey: "demoWeather")
            .flatMap { WeatherSummary.condition($0) == nil ? nil : $0 } ?? "partlycloudy"
        s[HouseConfig.weather] = EntityState(entityId: HouseConfig.weather, state: demoWeather,
                                             attributes: ["temperature": 46, "temperature_unit": "°F", "friendly_name": "Home"])
        // In demo mode every routine's button works, including those not set up in Home Assistant yet.
        // The Primary Bedroom blinds were closed last night and opened this morning.
        let ranAgo: [String: TimeInterval] = ["script.close_primary_bedroom_blinds": 22 * 3600,
                                              "script.open_primary_bedroom_blinds": 12 * 3600,
                                              "script.open_office_blinds": 11 * 3600]
        // The alarm's routines are the app's own, with no script behind them.
        for scene in HouseConfig.scenes where scene.alarm == nil {
            set(scene.id, "unknown", scene.name)
            if let ago = ranAgo[scene.id], let seeded = s[scene.id] {
                var attributes = seeded.attributes
                attributes["last_triggered"] = ISO8601DateFormatter.ha.string(from: Date().addingTimeInterval(-ago))
                s[scene.id] = EntityState(entityId: scene.id, state: seeded.state, attributes: attributes)
            }
        }
        userName = "Robin Hale"
        states = s
        demoGuests = []
        updateDemoOthers(at: Date())
        startDemoLight()
        startDemoPeople()
        startDemoClimate()
        activityError = nil
        activity = demoActivity(in: activityRange.interval())
        petEvents = []
        shareWithWidgets()
    }

    /// A believable day in the house, repeated for every day in the interval, for demo mode.
    private func demoActivity(in interval: DateInterval) -> [ActivityItem] {
        let calendar = Calendar.current
        let now = Date()
        let person = HouseConfig.people.first
        let frontMotion = "event.front_doorbell_motion"
        let backyardMotion = "event.backyard_camera_motion"
        let speaker = HouseConfig.speakers.first ?? ""
        let presence = HouseConfig.presence
        let contact = HouseConfig.doorContacts["front_door"] ?? ""
        // hour, minute, entity, state, event type
        var day: [(Int, Int, String, String, String?)] = [
            (7, 5, HouseConfig.litterRobotStatus, "cd", nil),
            (7, 12, HouseConfig.litterRobotStatus, "ccp", nil),
            (7, 30, presence["kitchen"] ?? "", "on", nil),
            (8, 2, HouseConfig.frontDoor, "unlocked", nil),
            (8, 2, HouseConfig.frontDoorOperator, "Manual Unlock", nil),
            (8, 3, contact, "on", nil),
            (8, 4, contact, "off", nil),
            (8, 5, HouseConfig.frontDoor, "locked", nil),
            (8, 5, HouseConfig.frontDoorOperator, "Auto Lock", nil),
            (8, 6, person?.homeSensor ?? "", "off", nil),
            (8, 20, presence["kitchen"] ?? "", "off", nil),
            (7, 0, HouseConfig.feederLastFeeding, "fed", nil),
            (12, 0, HouseConfig.feederLastFeeding, "fed again", nil),
            (18, 0, HouseConfig.feederLastFeeding, "fed a third time", nil),
            (13, 30, HouseConfig.litterRobotStatus, "cd", nil),
            (13, 37, HouseConfig.litterRobotStatus, "ccp", nil),
            (10, 0, HouseConfig.vacuum, "cleaning", nil),
            (10, 48, HouseConfig.vacuum, "returning", nil),
            (10, 50, HouseConfig.vacuum, "docked", nil),
            (14, 0, HouseConfig.matic, "cleaning", nil),
            (14, 35, HouseConfig.matic, "returning", nil),
            (14, 37, HouseConfig.matic, "docked", nil),
            (11, 19, frontMotion, "event", "camera_person"),
            (11, 20, HouseConfig.doorbell, "event", "ring"),
            (15, 2, backyardMotion, "event", "camera_motion"),
            (18, 28, frontMotion, "event", "camera_person"),
            (18, 30, HouseConfig.frontDoor, "unlocked", nil),
            (18, 30, HouseConfig.frontDoorOperator, person?.name ?? "Keypad", nil),
            (18, 31, contact, "on", nil),
            (18, 32, contact, "off", nil),
            (18, 33, HouseConfig.frontDoor, "locked", nil),
            (18, 33, HouseConfig.frontDoorOperator, "Manual Lock", nil),
            (18, 33, person?.homeSensor ?? "", "on", nil),
            (18, 40, presence["kitchen"] ?? "", "on", nil),
            (19, 5, speaker, "playing", nil),
            (19, 20, presence["dining_room"] ?? "", "on", nil),
            (20, 10, presence["kitchen"] ?? "", "off", nil),
            (21, 30, speaker, "idle", nil),
            (22, 15, presence["primary_bedroom"] ?? "", "on", nil),
            (6, 55, HouseConfig.alarm, "disarmed", nil),
            (8, 7, HouseConfig.alarm, "arming", nil),
            (8, 8, HouseConfig.alarm, "armed_away", nil),
            (12, 30, "binary_sensor.zone6_kitchen_left_window", "on", nil),
            (12, 55, "binary_sensor.zone6_kitchen_left_window", "off", nil),
            (18, 30, HouseConfig.alarm, "pending", nil),
            (18, 31, HouseConfig.alarm, "disarmed", nil),
            (22, 40, HouseConfig.alarm, "armed_home", nil),
        ]
        // The shades: up in the morning (the guest bedroom's three-quarters), the primary bedroom's down again
        // for the afternoon sun, and one office shade halfway at lunch. For a shade the last field is
        // the height it stopped at.
        let shades = HouseConfig.shades
        let guest = shades.filter { $0.room == "guest_bedroom" }.map(\.id)
        let bedroom = shades.filter { $0.room == "primary_bedroom" }.map(\.id)
        let office = shades.filter { $0.room == "office" }.map(\.id)
        day += guest.map { (7, 15, $0, "open", "75") }
        day += bedroom.map { (7, 30, $0, "open", nil) }
        day += office.map { (7, 45, $0, "open", nil) }
        day += office.suffix(1).map { (12, 10, $0, "open", "50") }
        day += bedroom.map { (14, 0, $0, "closed", nil) }
        var items: [ActivityItem] = []
        var operators: [(date: Date, name: String)] = []
        var dayStart = calendar.startOfDay(for: interval.start)
        while dayStart < interval.end {
            for (hour, minute, entityId, state, eventType) in day where !entityId.isEmpty {
                guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart),
                      date >= interval.start, date < interval.end, date <= now else { continue }
                if entityId == HouseConfig.frontDoorOperator {
                    operators.append((date, state))
                } else if let item = ActivityFeed.item(entityId: entityId, state: state,
                                                       attributes: demoAttributes(entityId, eventType),
                                                       date: date, friendlyName: displayName(entityId)) {
                    items.append(item)
                }
            }
            // What the voice speakers were asked, as Home Assistant logs it.
            for (hour, minute, message) in Self.demoVoiceRequests {
                guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart),
                      date >= interval.start, date < interval.end, date <= now,
                      let item = ActivityFeed.voiceItem(message: message, date: date) else { continue }
                items.append(item)
            }
            for (hour, minute, unitId, before, after) in Self.demoClimateDay {
                guard let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: dayStart),
                      date >= interval.start, date < interval.end, date <= now,
                      let unit = HouseConfig.climateUnits.first(where: { $0.id == unitId }),
                      let item = ActivityFeed.climateItem(unit, from: before, to: after, date: date) else { continue }
                items.append(item)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: dayStart) else { break }
            dayStart = next
        }
        ActivityFeed.attachOperators(operators, to: &items)
        return items.sorted { $0.date > $1.date }
    }

    /// Demo mode's voice speakers' requests each day: hour, minute, and the logbook's message.
    private static let demoVoiceRequests: [(Int, Int, String)] = [
        (7, 25, "Kitchen: is the front door locked \u{2014} The front door is locked and closed."),
        (17, 45, "Living Room: tv down \u{2014} TV down."),
        (22, 10, "Primary Bedroom: close the blinds \u{2014} Closing the 3 Primary Bedroom blinds."),
    ]

    /// The attributes of a demo line: a camera event's type, or the height a shade stopped at.
    private func demoAttributes(_ entityId: String, _ extra: String?) -> [String: Any] {
        guard let extra else { return [:] }
        if entityId.hasPrefix("cover."), let position = Int(extra) { return ["current_position": position] }
        return ["event_type": extra]
    }

    /// Demo mode's feeder gives a meal at 7 am, noon and 6 pm, the times `demoActivity` lists. This
    /// is the last one given, the next one due, and how many have been given today.
    private static func demoMeals(now: Date = Date(), calendar: Calendar = .current) -> (last: Date, next: Date, today: Int) {
        let start = calendar.startOfDay(for: now)
        let times = (-1...1).flatMap { day in
            [7, 12, 18].compactMap { hour in
                calendar.date(byAdding: .day, value: day, to: start).flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
            }
        }
        let given = times.filter { $0 <= now }
        return (given.last ?? now, times.first { $0 > now } ?? now, given.filter { $0 >= start }.count)
    }

    /// Each demo shade's position and battery, in the order of `HouseConfig.shades`.
    private static let demoShades: [(position: Int, battery: Int)] = [(75, 63), (75, 66), (0, 46), (0, 9), (0, 41), (100, 93), (50, 90)]

    /// How many days ago each demo shade was last charged. The low one has not been charged in
    /// the ten days Home Assistant remembers.
    private static let demoDaysSinceCharged: [String: Int] = {
        var days: [String: Int] = [:]
        for (shade, ago) in zip(HouseConfig.shades, [3, 3, 6, nil, 9, 2, 4]) { days[shade.id] = ago }
        return days
    }()

    /// Typical daytime light per room, in lux, for demo mode.
    private static let demoLux: [String: Double] = [
        "kitchen": 320, "dining_room": 180, "entry_hall": 45, "primary_bedroom": 6,
        "hall_2": 14, "office": 650, "hall_3": 90, "playroom": 240,
    ]

    /// In demo mode the light in each room slowly rises and falls, a little out of step with the
    /// others, so the floor plan's colors can be seen changing. The front door also opens now and then.
    private func startDemoLight() {
        demoLightTask?.cancel()
        demoLightTask = Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.isDemo, !Task.isCancelled else { return }
                step += 1
                self.advanceDemoFrontDoor(step: step)
                self.advanceDemoMusic()
                let rooms = HouseConfig.illuminance.sorted { $0.key < $1.key }
                for (index, entry) in rooms.enumerated() {
                    let base = Self.demoLux[entry.key] ?? 100
                    // Swings between about a thirtieth of the typical level and three times it.
                    let swing = sin(Double(step) * 0.5 + Double(index) * 0.9)
                    let lux = base * pow(10, swing - 0.5)
                    self.apply(EntityState(entityId: entry.value, state: String(Int(lux.rounded())),
                                           attributes: self.states[entry.value]?.attributes ?? [:]))
                }
            }
        }
    }

    /// One change in demo mode's walk: an entity's new state, and attributes to set with it.
    private typealias DemoChange = (id: String, state: String, attributes: [String: Any])

    /// Demo mode's walk round the house, one step every four seconds and then round again, written as
    /// Home Assistant's presence integration would report it (see `Presence`). Robin goes from the
    /// Kitchen up to the Office and Morgan from the Living Room up to the Primary Bedroom, then both come
    /// back down. Someone without a phone stays in the Playroom. They go out, locking the door from
    /// outside; the cleaner comes in with her own code and leaves; then Morgan opens the door with her
    /// fingerprint and Robin comes in with her. Each step lists what changes.
    private static let demoWalk: [[DemoChange]] = {
        let people = HouseConfig.people
        let robin = people[0], morgan = people[1]
        func place(_ person: Person, _ roomId: String) -> [DemoChange] {
            [(person.placeSensor, roomId, ["floor_id": HouseLayout.room(id: roomId)?.1.id ?? "", "source": "bluetooth"])]
        }
        func onFloor(_ person: Person, _ floorId: String) -> [DemoChange] {
            [(person.placeSensor, "home", ["floor_id": floorId, "source": "bluetooth"])]
        }
        func away(_ person: Person) -> [DemoChange] {
            [(person.homeSensor, "off", ["by_door": false]), (person.placeSensor, "away", ["floor_id": NSNull(), "source": NSNull()])]
        }
        func inByDoor(_ person: Person) -> [DemoChange] {
            [(person.homeSensor, "on", ["by_door": true]),
             (person.placeSensor, "entry_hall", ["floor_id": "parlor", "source": "door"])]
        }
        func on(_ rooms: String...) -> [DemoChange] { rooms.compactMap { HouseConfig.presence[$0].map { ($0, "on", [:]) } } }
        func off(_ rooms: String...) -> [DemoChange] { rooms.compactMap { HouseConfig.presence[$0].map { ($0, "off", [:]) } } }
        func door(_ name: String) -> [DemoChange] { [(HouseConfig.frontDoorOperator, name, ["method": "keypad"])] }
        return [
            place(robin, "kitchen") + place(morgan, "living_room") + on("kitchen", "living_room", "playroom"),
            // Robin goes up through the Entry Hallway, the Hallway and the Landing to the Office.
            on("entry_hall"), place(robin, "entry_hall") + off("kitchen"),
            on("hall_2") + place(robin, "hall_2") + off("entry_hall"),
            on("hall_3") + place(robin, "hall_3") + off("hall_2"),
            on("office"), place(robin, "office") + off("hall_3"),
            // Morgan goes up to the Primary Bedroom.
            on("hall_2") + place(morgan, "hall_2") + off("living_room"),
            on("primary_bedroom"), place(morgan, "primary_bedroom") + off("hall_2"),
            [], [],
            // Robin comes back down; between the Landing and the Hallway he is on the Third Floor only.
            on("hall_3") + off("office"), onFloor(robin, "top"), place(robin, "hall_3"),
            on("hall_2") + place(robin, "hall_2") + off("hall_3"),
            on("entry_hall") + place(robin, "entry_hall") + off("hall_2"),
            on("kitchen"), place(robin, "kitchen") + off("entry_hall"),
            // And so does Morgan, back to the Living Room.
            on("hall_2") + place(morgan, "hall_2") + off("primary_bedroom"),
            on("entry_hall") + place(morgan, "entry_hall") + off("hall_2"),
            on("living_room"), place(morgan, "living_room") + off("entry_hall"),
            [],
            // They go out together, locking the door from outside.
            on("entry_hall") + place(robin, "entry_hall") + place(morgan, "entry_hall") + off("kitchen", "living_room"),
            away(robin) + away(morgan) + door("One-Touch Lock") + off("entry_hall"),
            [],
            // The cleaner lets herself in with her own code, works in the Kitchen, and leaves.
            door("Cleaner") + on("entry_hall"), on("kitchen") + off("entry_hall"), [], [],
            on("entry_hall") + off("kitchen"), door("One-Touch Lock") + off("entry_hall"),
            [],
            // Morgan opens the door with her fingerprint, and Robin comes in with her.
            door(morgan.lockName ?? "") + on("entry_hall") + inByDoor(morgan) + inByDoor(robin),
            [],
            on("kitchen") + place(robin, "kitchen"),
            on("living_room") + place(morgan, "living_room") + off("entry_hall"),
            [],
        ]
    }()

    private func startDemoPeople() {
        demoPeopleTask?.cancel()
        demoPeopleTask = Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, self.isDemo, !Task.isCancelled else { return }
                step = (step + 1) % Self.demoWalk.count
                self.applyDemo(Self.demoWalk[step], at: Date())
            }
        }
    }

    /// Takes one step of the walk, then works out everyone else home, as the integration would.
    private func applyDemo(_ changes: [DemoChange], at now: Date, quietly: Bool = true) {
        let stamp = ISO8601DateFormatter.ha.string(from: now)
        let homeSensors = Set(HouseConfig.people.map(\.homeSensor))
        let placeSensors = Set(HouseConfig.people.map(\.placeSensor))
        for change in changes {
            let old = states[change.id]
            var attributes = old?.attributes ?? [:]
            for (key, value) in change.attributes { attributes[key] = value is NSNull ? nil : value }
            guard old?.state != change.state else {
                states[change.id] = EntityState(entityId: change.id, state: change.state, attributes: attributes,
                                                lastChanged: old?.lastChanged)
                continue
            }
            if homeSensors.contains(change.id) { attributes["since"] = stamp }
            if placeSensors.contains(change.id) { attributes["room_since"] = change.state == "away" ? nil : stamp }
            if change.id == HouseConfig.frontDoorOperator { noteDemoDoor(change.state, at: now) }
            apply(EntityState(entityId: change.id, state: change.state, attributes: attributes, lastChanged: now),
                  quietly: quietly)
        }
        updateDemoOthers(at: now)
    }

    /// A guest coming in with their own code, or the door locked from outside behind them.
    private func noteDemoDoor(_ name: String, at now: Date) {
        if name == "One-Touch Lock" {
            demoGuests = []
        } else if !HouseConfig.people.contains(where: { $0.lockName == name }), !demoGuests.contains(where: { $0.name == name }) {
            demoGuests.append((name, now))
        }
    }

    /// sensor.others_home as the integration works it out: rooms a sensor sees someone in with nobody
    /// placed there, and guests.
    private func updateDemoOthers(at now: Date) {
        let placed = Set(HouseConfig.people.compactMap { person -> String? in
            guard states[person.homeSensor]?.state == "on" else { return nil }
            return states[person.placeSensor]?.state
        })
        let rooms = HouseLayout.floors.flatMap(\.rooms).map(\.id).filter { room in
            guard let sensor = HouseConfig.presence[room] else { return false }
            return states[sensor]?.state == "on" && !placed.contains(room)
        }
        let since = Dictionary(demoGuests.map { ($0.name, ISO8601DateFormatter.ha.string(from: $0.since) as Any) },
                               uniquingKeysWith: { a, _ in a })
        let attributes: [String: Any] = ["rooms": rooms, "guests": demoGuests.map(\.name), "guest_since": since]
        let state = String(rooms.count + demoGuests.count)
        let old = states[HouseConfig.othersHome]
        if old?.state == state, (old?.attributes["rooms"] as? [String]) == rooms,
           (old?.attributes["guests"] as? [String]) == demoGuests.map(\.name) { return }
        apply(EntityState(entityId: HouseConfig.othersHome, state: state, attributes: attributes, lastChanged: now),
              quietly: true)
    }

    /// In demo mode someone comes in every half minute: the front door unlocks, opens, closes and locks again.
    private func advanceDemoFrontDoor(step: Int) {
        func set(_ id: String, _ state: String) {
            guard let old = states[id] else { return }
            applyDemo(EntityState(entityId: id, state: state, attributes: old.attributes))
        }
        guard let contact = HouseConfig.doorContacts["front_door"] else { return }
        // The alarm has its own contact on the door, which opens and closes with it (see `Readings`).
        let alarmContact = HouseConfig.alarmContacts[contact]
        switch step % 10 {
        case 6: set(HouseConfig.frontDoor, "unlocked")
        case 7: alarmContact.map { set($0, "on") }; set(contact, "on")
        case 9: alarmContact.map { set($0, "off") }; set(contact, "off")
        case 0: set(HouseConfig.frontDoor, "locked")
        default: break
        }
    }

    /// Applies a demo change, and for the front door's lock and door sensor the same change to its
    /// Bluetooth twin, as the real lock reports through both links (see `Readings`).
    private func applyDemo(_ new: EntityState) {
        apply(new)
        guard let twin = HouseConfig.bluetoothTwins[new.entityId] else { return }
        apply(EntityState(entityId: twin, state: new.state, attributes: states[twin]?.attributes ?? new.attributes,
                          lastChanged: new.lastChanged))
    }

    /// Changes one demo reading, the way a state change from Home Assistant would.
    private func setDemo(_ entityId: String, _ state: String) {
        // As Home Assistant does, the time of the change is kept only when the state really changes.
        let old = states[entityId]
        apply(EntityState(entityId: entityId, state: state, attributes: old?.attributes ?? [:],
                          lastChanged: old?.state == state ? old?.lastChanged : Date()))
    }

    /// Demo mode's stand-in for the pet devices: a snack lowers the food level, and a clean cycle
    /// runs for a few seconds and adds a little to the waste drawer.
    private func simulatePetAction(service: String, entityId: String) -> Bool {
        switch (entityId, service) {
        case (HouseConfig.feederSnack, "press"):
            setDemo(HouseConfig.feederFood, String(Int(max(0, (percentage(HouseConfig.feederFood) ?? 0) - 2))))
            setDemo(HouseConfig.feederLastFeeding, ISO8601DateFormatter.ha.string(from: Date()))
            let portion = Double(states[HouseConfig.feederMealSize]?.state ?? "") ?? 0.125
            setDemo(HouseConfig.feederDispensedToday, String((number(HouseConfig.feederDispensedToday)?.value ?? 0) + portion))
        case (HouseConfig.litterRobot, "start"):
            guard states[HouseConfig.litterRobot]?.state != "cleaning" else { return true }
            setDemo(HouseConfig.litterRobotStatus, "ccp")
            setDemo(HouseConfig.litterRobot, "cleaning")
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, self.isDemo else { return }
                self.setDemo(HouseConfig.litterRobotStatus, "rdy")
                self.setDemo(HouseConfig.litterRobot, "docked")
                self.setDemo(HouseConfig.litterRobotDrawer,
                             String(Int(min(100, (self.percentage(HouseConfig.litterRobotDrawer) ?? 0) + 3))))
            }
        case (HouseConfig.litterRobotReset, "press"):
            setDemo(HouseConfig.litterRobotStatus, "rdy")
            setDemo(HouseConfig.litterRobot, "docked")
        default:
            return false
        }
        return true
    }

    /// Demo mode's shades move a few percent at a time, as the real ones report while they run,
    /// taking about four seconds from open to closed. Stop leaves a shade where it is.
    private func simulateShade(service: String, entityId: String, data: [String: Any]) {
        guard let start = ShadeReading(states[entityId]).position else { return }
        demoShadeTasks[entityId]?.cancel()
        demoShadeTasks[entityId] = nil
        let target: Int
        switch service {
        case "open_cover": target = 100
        case "close_cover": target = 0
        case "set_cover_position": target = data["position"] as? Int ?? start
        default:
            // "stop_cover", or anything else: stay put.
            setDemoShade(entityId, position: start, motion: nil)
            return
        }
        guard target != start else {
            setDemoShade(entityId, position: start, motion: nil)
            return
        }
        let step = target > start ? 4 : -4
        let motion = step > 0 ? "opening" : "closing"
        setDemoShade(entityId, position: start, motion: motion)
        demoShadeTasks[entityId] = Task { [weak self] in
            var position = start
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard let self, self.isDemo, !Task.isCancelled else { return }
                position = step > 0 ? min(position + step, target) : max(position + step, target)
                let arrived = position == target
                self.setDemoShade(entityId, position: position, motion: arrived ? nil : motion)
                if arrived {
                    self.demoShadeTasks[entityId] = nil
                    return
                }
            }
        }
    }

    private func stopDemoShades() {
        demoShadeTasks.values.forEach { $0.cancel() }
        demoShadeTasks = [:]
    }

    /// Sets a demo shade's position, and "opening" or "closing" while it moves.
    private func setDemoShade(_ entityId: String, position: Int, motion: String?) {
        var attributes = states[entityId]?.attributes ?? [:]
        attributes["current_position"] = position
        apply(EntityState(entityId: entityId, state: motion ?? (position == 0 ? "closed" : "open"), attributes: attributes))
    }

    // MARK: - Demo climate

    /// Each unit's demo temperature, its targets for heating and cooling, and whether it is on.
    private static let demoClimate: [String: (now: Int, heat: Int, cool: Int, isOn: Bool)] = [
        "kitchen": (70, 70, 74, true), "dining_living": (68, 70, 74, true),
        "guest_bedroom": (69, 69, 73, true), "primary_bedroom": (67, 68, 72, true),
        "office": (69, 70, 74, true), "playroom_studio": (66, 68, 75, false),
    ]

    /// What happens to the heating each demo day: hour, minute, unit, and its reading before and after.
    private static let demoClimateDay: [(Int, Int, String, ClimateReading, ClimateReading)] = {
        func heat(_ target: Int) -> ClimateReading { ClimateReading(link: .connected, mode: .heat, target: target) }
        let off = ClimateReading(link: .connected, mode: .off)
        return [(7, 0, "primary_bedroom", heat(66), heat(68)), (9, 10, "office", heat(68), heat(70)),
                (15, 20, "playroom_studio", off, heat(68)), (18, 45, "playroom_studio", heat(68), off),
                (21, 50, "primary_bedroom", heat(68), heat(66))]
    }()

    /// The house is heating, or as the launch arguments say: "-demoClimate cool" or "off" to start
    /// there, "fan" for a house with only its fans running, "trouble" for an Office that is not responding and a Kitchen that isn't warming up,
    /// "wall" for an Office set to Cool on its wall thermostat, "one" for a house where only the
    /// Office has its controller, "two" for the Third Floor's two, "deaf" for a house that takes no changes.
    private func seedDemoClimate(_ s: inout [String: EntityState]) {
        clearClimate()
        let arguments = ProcessInfo.processInfo.arguments
        let says = arguments.firstIndex(of: "-demoClimate").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil } ?? "heat"
        climateMemory = ClimateMemory()
        for unit in HouseConfig.climateUnits {
            guard let demo = Self.demoClimate[unit.id], says != "one" || unit.id == "office",
                  says != "two" || ["office", "playroom_studio"].contains(unit.id) else { continue }
            climateMemory.heat[unit.id] = demo.heat
            climateMemory.cool[unit.id] = demo.cool
            if !demo.isOn { climateMemory.keptOff.insert(unit.id) }
            var mode: ClimateMode = says == "off" || !demo.isOn ? .off : says == "cool" ? .cool : .heat
            var now = says == "cool" ? demo.cool + (demo.heat - demo.now) : demo.now
            if says == "trouble", unit.id == "kitchen" { now = 66 }
            if says == "fan", demo.isOn { mode = .other("Fan only") }
            if says == "wall", unit.id == "office" { mode = .cool }
            if says == "trouble", unit.id == "office" {
                s[unit.demoEntityId] = EntityState(entityId: unit.demoEntityId, state: "unavailable", lastChanged: Date().addingTimeInterval(-25 * 60))
                continue
            }
            s[unit.demoEntityId] = Self.demoClimateState(unit.demoEntityId, mode: mode, now: Double(now),
                                                         target: mode == .cool ? demo.cool : demo.heat, fan: "auto")
        }
        climateMemory.wasCooling = says == "cool"
        demoClimateIsDeaf = says == "deaf"
        if says == "trouble" { climateStuck = ["kitchen"] }
    }

    private static func demoClimateState(_ entityId: String, mode: ClimateMode, now: Double, target: Int, fan: String) -> EntityState {
        // A unit runs until its room, in whole degrees, is where it was asked to be.
        let shown = Int(now.rounded())
        if case .other = mode {
            return EntityState(entityId: entityId, state: "fan_only", attributes: [
                "current_temperature": now, "temperature": target, "hvac_action": "fan", "fan_mode": fan,
            ])
        }
        let action = mode == .heat && shown < target ? "heating" : mode == .cool && shown > target ? "cooling" : mode == .off ? "off" : "idle"
        return EntityState(entityId: entityId, state: mode.service, attributes: [
            "current_temperature": now, "temperature": target, "hvac_action": action, "fan_mode": fan,
            "fan_modes": ["auto", "low", "medium", "high", "middle", "quiet"], "friendly_name": ActivityFeed.climateUnit(entityId)?.name ?? "",
        ])
    }

    private func simulateClimate(service: String, entityId: String, data: [String: Any]) {
        guard !demoClimateIsDeaf, let old = states[entityId], ClimateReading(old).isConnected else { return }
        let reading = ClimateReading(old)
        let mode = (data["hvac_mode"] as? String).map(ClimateMode.init) ?? reading.mode
        apply(Self.demoClimateState(entityId, mode: mode, now: old.attributes["current_temperature"] as? Double ?? 68,
                                    target: data["temperature"] as? Int ?? reading.target ?? ClimateRules.usualHeat,
                                    fan: data["fan_mode"] as? String ?? reading.fan ?? "auto"))
    }

    /// Demo rooms warm or cool half a degree every half minute while their unit runs.
    private func startDemoClimate() {
        demoClimateTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, self.isDemo, !Task.isCancelled else { return }
                for unit in HouseConfig.climateUnits where !self.climateStuck.contains(unit.id) {
                    let id = unit.demoEntityId, reading = self.reported(unit)
                    guard reading.isRunning, let now = self.states[id]?.attributes["current_temperature"] as? Double,
                          let target = reading.target else { continue }
                    self.apply(Self.demoClimateState(id, mode: reading.mode, now: now + (reading.mode == .heat ? 0.5 : -0.5),
                                                     target: target, fan: reading.fan ?? "auto"), quietly: true)
                }
            }
        }
    }

    private func simulate(domain: String, service: String, entityId: String, data: [String: Any] = [:]) {
        if simulatePetAction(service: service, entityId: entityId) { return }
        if domain == "cover" {
            simulateShade(service: service, entityId: entityId, data: data)
            return
        }
        if domain == "climate" {
            simulateClimate(service: service, entityId: entityId, data: data)
            return
        }
        // Home Assistant notes when a routine runs: a script in its attributes, a scene as its state.
        if domain == "script" || domain == "scene", let old = states[entityId] {
            let now = ISO8601DateFormatter.ha.string(from: Date())
            var attributes = old.attributes
            if domain == "script" { attributes["last_triggered"] = now }
            apply(EntityState(entityId: entityId, state: domain == "scene" ? now : old.state, attributes: attributes),
                  quietly: true)
        }
        // The blinds scripts do in demo mode what they do in Home Assistant.
        if domain == "script", let blinds = HouseConfig.scenes.first(where: { $0.id == entityId })?.blinds {
            for shade in shades(in: blinds.room) {
                simulateShade(service: blinds.opens ? "open_cover" : "close_cover", entityId: shade.id, data: [:])
            }
            return
        }
        if domain == "media_player" || domain == "sonos" {
            simulateMusic(service: service, entityId: entityId, data: data)
            return
        }
        guard let old = states[entityId] else { return }
        let newState: String
        switch (domain, service) {
        case ("lock", "unlock"): newState = "unlocked"
        case ("lock", "lock"): newState = "locked"
        case (_, "toggle"): newState = old.state == "on" ? "off" : "on"
        default: return
        }
        applyDemo(EntityState(entityId: entityId, state: newState, attributes: old.attributes))
    }

    // MARK: - Demo music

    /// Acts out a speaker service the way Sonos does: speakers in a group share what is playing and
    /// how it shuffles and repeats, and a call to any of them goes to the one that leads.
    private func simulateMusic(service: String, entityId: String, data: [String: Any]) {
        guard let old = states[entityId] else { return }
        let members = Music.group(of: entityId, state: state)
        guard let lead = members.first, let leader = states[lead] else { return }
        let place = DemoMusic.place(leader.attributes)
        switch service {
        case "volume_set":
            guard let level = (data["volume_level"] as? NSNumber)?.doubleValue else { return }
            var attributes = old.attributes
            attributes["volume_level"] = level
            apply(EntityState(entityId: entityId, state: old.state, attributes: attributes), quietly: true)
        case "media_play_pause", "media_play", "media_pause":
            // A speaker with nothing lined up has nothing to start.
            guard let place else { return }
            let plays = service == "media_play" || (service == "media_play_pause" && leader.state != "playing")
            let seconds = Music.nowPlaying(leader).position(at: Date()) ?? 0
            setDemoMusic(members, state: plays ? "playing" : "paused",
                         media: DemoMusic.media(queue: place.queue, position: place.position, seconds: seconds))
        case "media_next_track", "media_previous_track":
            guard let place else { return }
            let playing = Music.nowPlaying(leader)
            let next = DemoMusic.nextPosition(from: place.position, count: DemoMusic.tracks(of: place.queue).count,
                                              step: service == "media_next_track" ? 1 : -1,
                                              shuffle: playing.shuffle ?? false) ?? 0
            setDemoMusic(members, state: leader.state == "paused" ? "paused" : "playing",
                         media: DemoMusic.media(queue: place.queue, position: next))
        case "play_media":
            let id = data["media_content_id"] as? String ?? ""
            setDemoMusic(members, state: "playing", media: DemoMusic.media(queue: id))
        case "play_queue":
            guard let place else { return }
            let position = (data["queue_position"] as? NSNumber)?.intValue ?? 0
            setDemoMusic(members, state: "playing", media: DemoMusic.media(queue: place.queue, position: position))
        case "shuffle_set", "repeat_set":
            var mode: [String: Any] = [:]
            if service == "shuffle_set", let isOn = data["shuffle"] as? Bool { mode["shuffle"] = isOn }
            if service == "repeat_set", let repeatMode = (data["repeat"] as? String).flatMap(RepeatMode.init(rawValue:)) {
                mode["repeat"] = repeatMode.rawValue
            }
            for id in members {
                guard let current = states[id] else { continue }
                apply(EntityState(entityId: id, state: current.state, attributes: current.attributes.merging(mode) { $1 }),
                      quietly: true)
            }
        case "join":
            let joining = (data["group_members"] as? [String] ?? []).filter { !members.contains($0) }
            for speaker in joining { leaveDemoGroup(speaker) }
            let media = leader.attributes.filter { DemoMusic.mediaKeys.contains($0.key) }
            setDemoMusic(members + joining, state: leader.state, media: media)
        case "unjoin":
            leaveDemoGroup(entityId)
        default:
            return
        }
    }

    /// Writes what a demo group plays to each of its speakers, which also take on the leader's
    /// shuffle and repeat. Only the leader's change goes to Activity.
    private func setDemoMusic(_ members: [String], state: String, media: [String: Any]) {
        let mode = members.first.flatMap { states[$0] }?.attributes.filter { ["shuffle", "repeat"].contains($0.key) } ?? [:]
        for (index, id) in members.enumerated() {
            guard let old = states[id] else { continue }
            var attributes = old.attributes.filter { !DemoMusic.mediaKeys.contains($0.key) }
            attributes.merge(media) { $1 }
            attributes.merge(mode) { $1 }
            attributes["group_members"] = members
            apply(EntityState(entityId: id, state: state, attributes: attributes), quietly: index > 0)
        }
    }

    /// Takes a demo speaker out of its group. It goes quiet; the others carry on, the next of them leading.
    private func leaveDemoGroup(_ speaker: String) {
        let members = Music.group(of: speaker, state: state)
        guard members.count > 1, let leader = members.first.flatMap({ states[$0] }) else { return }
        let media = leader.attributes.filter { DemoMusic.mediaKeys.contains($0.key) }
        setDemoMusic(members.filter { $0 != speaker }, state: leader.state, media: media)
        setDemoMusic([speaker], state: "idle", media: [:])
    }

    /// Moves each demo group on when its song ends, as its shuffle and repeat say. With repeat off
    /// it stops after the last song, paused at the first.
    private func advanceDemoMusic() {
        for speaker in HouseConfig.speakers {
            guard let current = states[speaker], current.state == "playing",
                  Music.group(of: speaker, state: state).first == speaker,
                  let place = DemoMusic.place(current.attributes),
                  let fraction = Music.nowPlaying(current).fraction(at: Date()), fraction >= 1 else { continue }
            let playing = Music.nowPlaying(current)
            let next = DemoMusic.nextPosition(from: place.position, count: DemoMusic.tracks(of: place.queue).count,
                                              shuffle: playing.shuffle ?? false, repeatMode: playing.repeatMode ?? .all,
                                              ended: true)
            setDemoMusic(Music.group(of: speaker, state: state), state: next == nil ? "paused" : "playing",
                         media: DemoMusic.media(queue: place.queue, position: next ?? 0))
        }
    }
}
