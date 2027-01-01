import Observation
import UIKit
import UserNotifications

/// Receives the iOS callbacks that only an app delegate gets: the device token for push, and the
/// moment to take over notifications before a tap that opened the app is handed across.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        PushService.shared.prepare()
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushService.shared.didRegister(deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushService.shared.didFailToRegister(error)
    }

    /// Upright only on a phone-sized screen, every orientation on a bigger one: the iPhone Duo's inner
    /// screen (landscape when open flat, portrait when half open on a table) and an iPad. The Info.plist
    /// lists every orientation so that this can choose; the Duo's cover screen is phone-sized.
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let screen = window?.windowScene?.screen else { return .portrait }
        return Self.orientations(on: screen)
    }

    private static func orientations(on screen: UIScreen) -> UIInterfaceOrientationMask {
        if min(screen.bounds.width, screen.bounds.height) >= largeScreenSide { return .all }
        return .portrait
    }

    /// The short side, in points, from which a screen counts as bigger than a phone's. The largest
    /// iPhone is 440 points across and the Duo's cover 466; the Duo's inner screen is 669 and the
    /// smallest iPad 744.
    private static let largeScreenSide: CGFloat = 600
}

/// Push notifications on this phone: asking iOS for permission and a device token, telling Home
/// Assistant's push integration (`hearthside_push`, in `homeassistant/`) about the phone, and opening
/// the right screen when a notification is tapped.
///
/// Home Assistant decides what is sent and when; the app only says which kinds this phone wants.
/// A notification never does anything to the house by itself: its Unlock button opens the app, which
/// asks for Face ID exactly as its own Unlock button does.
@MainActor
@Observable
final class PushService: NSObject {
    static let shared = PushService()

    /// Whether Home Assistant knows this phone.
    enum Registration: Equatable {
        /// Not yet: waiting for iOS's token or for a connection to Home Assistant.
        case waiting
        /// Home Assistant sends this phone the notifications meant for this person (their key).
        case registered(person: String)
        /// Home Assistant cannot tell whose phone this is from the signed-in user: Settings asks.
        case needsOwner
        case failed(String)
    }

    /// What iOS allows. `.notDetermined` until the owner has been asked.
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var registration: Registration = .waiting
    /// The kinds turned off on this phone.
    private(set) var muted = MutedPushKinds(stored: UserDefaults.standard.stringArray(forKey: Preference.mutedPushKinds) ?? [])
    /// Whose phone this is, when it was chosen here and not left to Home Assistant.
    private(set) var owner = UserDefaults.standard.string(forKey: Preference.pushOwner)
    /// What the last test did, in words, for the Notifications screen.
    private(set) var testResult: String?

    @ObservationIgnored private var token: String?
    @ObservationIgnored private weak var store: HomeStore?
    @ObservationIgnored private var open: ((AppLink) -> Void)?
    /// A tap that arrived before the app was ready to show anything.
    @ObservationIgnored private var pendingLink: AppLink?
    @ObservationIgnored private var registering: Task<Void, Never>?

    /// True when iOS shows this app's notifications.
    var isAllowed: Bool { [.authorized, .provisional, .ephemeral].contains(authorization) }

    /// Which of Apple's push services this build's token belongs to.
    static let environment: PushEnvironment = {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
        return .detect(profile: profile, isSimulator: isSimulator)
    }()

    /// The buttons each kind of notification carries (`PushKind.actions`): a doorbell ring's View
    /// Live and Unlock, an alarm's Turn Off, the arm reminder's Arm Home and Arm Away. Every button
    /// opens the app; none does anything to the house from the notification.
    static var categories: Set<UNNotificationCategory> {
        Set(PushKind.allCases.filter { !$0.actions.isEmpty }.map { kind in
            let actions = kind.actions.map { button in
                // Unlock and Turn Off open the app on an unlocked phone only. The app then asks for
                // Face ID (or the alarm's code) before doing either.
                UNNotificationAction(
                    identifier: button.rawValue, title: button.title,
                    options: button.needsUnlockedPhone ? [.foreground, .authenticationRequired] : [.foreground],
                    icon: UNNotificationActionIcon(systemImageName: button.systemImage))
            }
            return UNNotificationCategory(identifier: kind.rawValue, actions: actions, intentIdentifiers: [])
        })
    }

    // MARK: - Setting up

    /// Called as the app launches, before iOS hands over a tap that opened it.
    func prepare() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories(Self.categories)
    }

    /// Joins the service to the house and to the screens, once both exist.
    func attach(store: HomeStore, open: @escaping (AppLink) -> Void) {
        self.store = store
        self.open = open
        store.onSignOut = { [weak self] in self?.forgetThisPhone() }
        if let link = pendingLink {
            pendingLink = nil
            open(link)
        }
        Task { await refresh() }
    }

    /// Reads what iOS allows, which can change in the Settings app at any time, and asks for the
    /// device token while notifications are allowed. iOS answers through the app delegate.
    func refresh() async {
        authorization = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if isAllowed {
            UIApplication.shared.registerForRemoteNotifications()
            // Demo mode needs no token.
            sync()
        }
    }

    /// Asks the owner to allow notifications. iOS shows its question once; after a "Don't Allow"
    /// only the Settings app can change it.
    func enable() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    func didRegister(_ deviceToken: Data) {
        token = deviceToken.pushTokenHex
        sync()
    }

    func didFailToRegister(_ error: Error) {
        guard token == nil else { return }
        registration = .failed("iOS could not set up notifications: \(error.localizedDescription)")
    }

    // MARK: - Home Assistant

    /// Tells Home Assistant about this phone and its choices. Called whenever one of them changes
    /// and each time the app connects, so a phone Home Assistant forgot is soon known again.
    func sync() {
        guard let store, isAllowed, store.canSendCommands else { return }
        guard store.isDemo || token != nil else { return }
        registering?.cancel()
        registering = Task { [token, muted, owner] in
            let result: Registration
            do {
                let person = try await store.registerForPush(
                    token: token ?? "", environment: Self.environment, name: UIDevice.current.name,
                    muted: muted.stored, person: owner)
                result = .registered(person: person)
            } catch {
                result = Self.problem(error.localizedDescription)
            }
            guard !Task.isCancelled else { return }
            registration = result
        }
    }

    /// What went wrong registering, from Home Assistant's own words.
    static func problem(_ message: String) -> Registration {
        if message.contains("say whose phone") { return .needsOwner }
        // Home Assistant has no such action: the integration is not installed or not turned on.
        if message.localizedCaseInsensitiveContains("not found") {
            return .failed("Home Assistant's push integration is not set up.")
        }
        return .failed(message)
    }

    func setOn(_ kind: PushKind, _ isOn: Bool) {
        muted.set(kind, on: isOn)
        UserDefaults.standard.set(muted.stored, forKey: Preference.mutedPushKinds)
        sync()
    }

    /// Says whose phone this is. Nil leaves it to Home Assistant again.
    func setOwner(_ person: String?) {
        owner = person
        UserDefaults.standard.set(person, forKey: Preference.pushOwner)
        sync()
    }

    /// On signing out: asks Home Assistant to forget this phone. It goes over a request of its own,
    /// since the app's connection is about to close.
    private func forgetThisPhone() {
        registering?.cancel()
        registration = .waiting
        guard let token, let api = HouseAPI.saved() else { return }
        Task { _ = await api.call(domain: "hearthside_push", service: "unregister", data: ["token": token]) }
    }

    // MARK: - Trying it out

    /// Asks Home Assistant to send this person a test notification, all the way through Apple.
    func sendTest() async {
        guard let store, case .registered(let person) = registration else { return }
        do {
            let sent = try await store.sendTestPush(to: person)
            testResult = switch sent {
            case 0: "Home Assistant has no phone to send it to. Close the app and open it again."
            case 1: "Sent. It should arrive in a moment."
            default: "Sent to \(sent) of your devices."
            }
        } catch {
            testResult = "Not sent: \(error.localizedDescription)"
        }
    }

    /// Demo mode: posts a made-up notification of one kind from the phone itself, carrying what
    /// Home Assistant's would, so its buttons and taps can be tried without the house.
    func postDemo(_ kind: PushKind) {
        let content = UNMutableNotificationContent()
        content.title = kind.demo.title
        content.body = kind.demo.message
        content.sound = .default
        content.categoryIdentifier = kind.rawValue
        content.threadIdentifier = kind.rawValue
        content.userInfo = PushPayload(kind: kind).userInfo
        if kind.isTimeSensitive { content.interruptionLevel = .timeSensitive }
        // A moment's wait, time enough to leave the app and see it arrive on the Lock Screen.
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "demo-\(kind.rawValue)", content: content, trigger: trigger))
    }

    // MARK: - Taps

    private func handle(_ link: AppLink) {
        if let open {
            open(link)
        } else {
            pendingLink = link
        }
    }
}

extension PushService: UNUserNotificationCenterDelegate {
    // These are the completion-handler forms on purpose. With the `async` forms Swift calls
    // Apple's completion handler from a background thread, and UIKit stops the app for it
    // (it did, on the Unlock button).

    /// A notification that arrives while the app is open is shown all the same.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    /// A notification or one of its buttons was tapped.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link: AppLink? = response.actionIdentifier == UNNotificationDismissActionIdentifier
            ? nil
            : PushPayload(userInfo: response.notification.request.content.userInfo)
                .destination(action: response.actionIdentifier)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if let link { self.handle(link) }
            }
            completionHandler()
        }
    }
}
