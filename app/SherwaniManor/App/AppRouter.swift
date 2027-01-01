import SwiftUI

/// Where the app is showing, so a link from a widget can open it at a screen (see `AppLink`).
@MainActor
@Observable
final class AppRouter {
    /// `voice` is the microphone beside the tab bar. It is never the tab showing: choosing it opens
    /// the voice panel (see `RootView`).
    enum Tab: Hashable { case home, security, music, climate, voice }

    /// How long a widget's Unlock waits for the app to reach the house before giving up.
    static let unlockWait: Duration = .seconds(15)

    var tab: Tab = .home
    /// The Shades page, over Home.
    var showsShades = false
    /// The Front Door camera's live view, over Security.
    var showsFrontCamera = false
    /// The shopping list, over everything: it stays up when the connection drops, as it does in a
    /// store (see `RootView`).
    var showsShopping = false
    /// Set when a link opened the shopping list to add to it: the list opens with the keyboard up.
    var shoppingOpensAdd = false
    /// The doorbell screen, over everything, for answering a ring (see `RootView`).
    var showsDoorbell = false
    /// Counted up each time a link opens the Front Door camera, so `RootView` can check whether the
    /// doorbell just rang.
    private(set) var frontCameraRequest = 0
    /// Counted up to start a tab again at its first screen, whatever was open in it.
    private(set) var homeStart = 0
    private(set) var securityStart = 0
    private(set) var climateStart = 0
    /// A room's climate sheet is up, so a refused change is told there rather than behind it.
    var showsClimateRoom = false
    /// Set when a widget's Unlock button opened the app: the app asks for Face ID once it can reach
    /// the house (see `RootView`).
    var unlockRequest: UUID?
    /// Why a widget's Unlock did not unlock the door, to say so.
    var unlockProblem: String?

    /// What a widget's alarm button asked the app to do (see `AlarmSection`).
    struct AlarmRequest: Equatable {
        enum Kind: Equatable {
            /// Open the arm sheet on this mode.
            case arm(AlarmMode)
            /// Arm in this mode at once, or open the arm sheet when a door or window is open. Only a
            /// routine's button in the app asks for this: no link from outside does.
            case armNow(AlarmMode)
            /// Turn the alarm off, or cancel arming.
            case turnOff
        }

        let id = UUID()
        let kind: Kind
        let date = Date()

        /// A request is acted on only this soon after the tap, so a Face ID prompt never appears
        /// long afterwards, when the app next happens to reach the house.
        static let goodFor: TimeInterval = 20
        var isFresh: Bool { Date().timeIntervalSince(date) < Self.goodFor }
    }
    var alarmRequest: AlarmRequest?

    /// Runs an alarm routine from Home or the Routines screen: shows Security, where the alarm
    /// arms (and can be cancelled) or asks for Face ID or the code before it turns off.
    func run(_ routine: AlarmRoutine) {
        securityStart += 1
        showsFrontCamera = false
        tab = .security
        switch routine {
        case .arm(let mode): alarmRequest = AlarmRequest(kind: .armNow(mode))
        case .disarm: alarmRequest = AlarmRequest(kind: .turnOff)
        }
    }

    func open(_ url: URL) {
        guard let link = AppLink(url: url, key: SharedStore.linkKey) else { return }
        open(link)
    }

    func open(_ link: AppLink) {
        switch link {
        case .home:
            break
        case .shades:
            homeStart += 1
            showsShades = true
            tab = .home
        case .climate:
            climateStart += 1
            tab = .climate
        case .shopping, .shoppingAdd:
            shoppingOpensAdd = link == .shoppingAdd
            showsShopping = true
        case .frontCamera:
            securityStart += 1
            showsFrontCamera = true
            tab = .security
            frontCameraRequest += 1
        case .frontDoor, .unlockFrontDoor:
            securityStart += 1
            showsFrontCamera = false
            tab = .security
            if link == .unlockFrontDoor { unlockRequest = UUID() }
        case .armHome, .armAway, .alarmOff:
            securityStart += 1
            showsFrontCamera = false
            tab = .security
            alarmRequest = AlarmRequest(kind: link == .alarmOff ? .turnOff : .arm(link == .armHome ? .home : .away))
        }
    }
}
