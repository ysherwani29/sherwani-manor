import Foundation

/// The places in the app a widget opens, as links: `sherwanimanor://shades` and so on.
enum AppLink: String, Equatable, CaseIterable {
    /// The Security tab, asking for Face ID straight away to unlock the front door.
    case unlockFrontDoor = "unlock"
    /// The Security tab, where the front door is.
    case frontDoor = "door"
    /// The Front Door camera's live view.
    case frontCamera = "camera"
    /// The Shades page.
    case shades
    /// The Security tab, with the arm sheet open on Home or Away. Arming still takes a tap there.
    case armHome = "arm-home"
    case armAway = "arm-away"
    /// The Security tab, turning the alarm off: the app asks for Face ID or the code first, or for
    /// neither while the alarm is still arming, as its own Cancel button does.
    case alarmOff = "alarm-off"
    /// The Climate tab.
    case climate
    /// The shopping list, and the list with the keyboard up to add to it.
    case shopping
    case shoppingAdd = "shopping-add"
    case home

    static let scheme = "sherwanimanor"

    /// The links that make the app ask for Face ID, or act for you: only these carry the key.
    var needsKey: Bool { self == .unlockFrontDoor || self == .alarmOff }

    /// The link's address. `key` is `SharedStore.linkKey`, which only the links in `needsKey` carry.
    func url(key: String) -> URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = rawValue
        if needsKey { parts.queryItems = [URLQueryItem(name: "key", value: key)] }
        // The scheme and host are fixed words, so this cannot fail.
        return parts.url ?? URL(string: "\(Self.scheme)://home")!
    }

    /// Reads a link. Any app or web page can open a `sherwanimanor://` address, so the unlock link and
    /// the alarm's turn-off link count only with the key the app shares with its own widgets, which
    /// nothing else on the phone can read. Without the right key they open the Security tab and ask
    /// for nothing: only a tap on a widget, or in the app, ever brings up the Face ID prompt or
    /// cancels arming.
    init?(url: URL, key: String) {
        guard url.scheme?.lowercased() == Self.scheme, let link = AppLink(rawValue: url.host()?.lowercased() ?? "") else {
            return nil
        }
        if link.needsKey {
            let given = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "key" }?.value
            self = (given == key && !key.isEmpty) ? link : .frontDoor
        } else {
            self = link
        }
    }
}
