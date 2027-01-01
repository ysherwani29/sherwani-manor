import Foundation

/// A way to reach Home Assistant: straight over the home network, or through the remote address
/// (Nabu Casa) over the internet.
enum Route: String, Equatable, Sendable {
    case home, internet

    /// How Settings names the route in use.
    var title: String {
        switch self {
        case .home: "Home network"
        case .internet: "Internet"
        }
    }
}

/// Decides which route one connection attempt uses. The home address is always preferred: on a local
/// network (Wi-Fi or a cable) it gets a head start, and the remote address is tried alongside it only
/// once that is over or the home address has failed. Off a local network both start together, as the
/// home address can hardly answer there. Whichever signs in first is used and the other is dropped.
///
/// It holds no connections and does no waiting itself, so it can be tested without a network:
/// `HomeStore` opens what `startNow` and each `Action` say, and feeds back what happened.
struct RouteRace: Equatable {
    enum Event: Equatable {
        case signedIn(Route)
        case failed(Route, tokenRefused: Bool)
        /// The home address's head start is over.
        case headStartOver
    }

    enum Action: Equatable {
        case none
        /// Open a connection on this route as well.
        case start(Route)
        /// This route signed in first: use it and drop the other.
        case use(Route)
        /// Every route failed. `tokenRefused` is true only when Home Assistant itself turned the token down.
        case giveUp(tokenRefused: Bool)
    }

    /// How long the home address has to itself on a local network. It answers there in well under a
    /// second; away from home on someone else's Wi-Fi this is all the fallback costs, which keeps a
    /// cold launch over the internet inside the 3 seconds the requirements allow.
    static let headStart: Duration = .seconds(1)

    /// The routes to open at once.
    let startNow: [Route]
    /// Set when the remote address is being held back: after this long, send `.headStartOver`.
    let wait: Duration?

    private let hasRemote: Bool
    private var held: Set<Route> = []
    private var running: Set<Route>
    private var refused: Set<Route> = []
    private var winner: Route?

    init(hasRemote: Bool, isOnLocalNetwork: Bool) {
        self.hasRemote = hasRemote
        if hasRemote && isOnLocalNetwork {
            startNow = [.home]
            held = [.internet]
            wait = Self.headStart
        } else {
            startNow = hasRemote ? [.home, .internet] : [.home]
            wait = nil
        }
        running = Set(startNow)
    }

    mutating func handle(_ event: Event) -> Action {
        guard winner == nil else { return .none }
        switch event {
        case .signedIn(let route):
            winner = route
            return .use(route)
        case .headStartOver:
            return releaseHeld()
        case .failed(let route, let tokenRefused):
            guard running.remove(route) != nil else { return .none }
            if tokenRefused { refused.insert(route) }
            // No point sitting out the head start once the home address has failed.
            if case .start(let next) = releaseHeld() { return .start(next) }
            guard running.isEmpty else { return .none }
            // With a remote address saved, only its refusal counts: whatever answers at the home
            // address on someone else's network is not this house, and must not cost the saved token.
            return .giveUp(tokenRefused: hasRemote ? refused.contains(.internet) : refused.contains(.home))
        }
    }

    private mutating func releaseHeld() -> Action {
        guard let route = held.popFirst() else { return .none }
        running.insert(route)
        return .start(route)
    }

    /// True when a connection over the internet should look for the home address again: the network
    /// has changed and the phone is on a local network, which may be the home one.
    static func shouldLookForHome(using route: Route?, isOnLocalNetwork: Bool) -> Bool {
        route == .internet && isOnLocalNetwork
    }
}
