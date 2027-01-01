import UIKit

/// What the app and its widgets share, in the App Group's container: the last snapshot of the house,
/// the Front Door camera's last still, whether demo data is on, and the key that marks a link as
/// coming from one of the app's own widgets.
///
/// The Home Assistant token is not here. It stays in the Keychain, which the widget extension reads
/// through the Keychain group it shares with the app (see `project.yml`).
enum SharedStore {
    static let group = "group.com.example.sherwanimanor"

    private static var defaults: UserDefaults? { UserDefaults(suiteName: group) }
    private static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
    private static var snapshotFile: URL? { folder?.appendingPathComponent("house.json") }
    private static var stillFile: URL? { folder?.appendingPathComponent("front-door.jpg") }
    private static var shoppingFile: URL? { folder?.appendingPathComponent("shopping.json") }

    // MARK: - The house

    static func save(_ snapshot: HouseSnapshot) {
        guard let snapshotFile, let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: snapshotFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func loadSnapshot() -> HouseSnapshot? {
        guard let snapshotFile, let data = try? Data(contentsOf: snapshotFile) else { return nil }
        return try? JSONDecoder().decode(HouseSnapshot.self, from: data)
    }

    // MARK: - The shopping list

    /// Keeps the shopping list on the phone, so it opens with no signal (see `ShoppingCopy`).
    static func save(_ copy: ShoppingCopy) {
        guard let shoppingFile, let data = try? JSONEncoder().encode(copy) else { return }
        try? data.write(to: shoppingFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func loadShopping() -> ShoppingCopy? {
        guard let shoppingFile, let data = try? Data(contentsOf: shoppingFile) else { return nil }
        return try? JSONDecoder().decode(ShoppingCopy.self, from: data)
    }

    static func deleteShopping() {
        if let shoppingFile { try? FileManager.default.removeItem(at: shoppingFile) }
    }

    // MARK: - The Front Door camera's still

    /// The longest side of the shared still, in pixels. iOS refuses to draw a widget whose pictures
    /// are much larger than the widget itself.
    static let stillSide: CGFloat = 800

    /// Keeps a picture from the Front Door camera's live view for the widgets, scaled down.
    static func saveStill(_ still: CameraStill) {
        guard let stillFile else { return }
        let size = still.image.size
        let scale = min(1, stillSide / max(size.width, size.height, 1))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            still.image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let data = small.jpegData(compressionQuality: 0.8) else { return }
        try? data.write(to: stillFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? FileManager.default.setAttributes([.modificationDate: still.date], ofItemAtPath: stillFile.path)
    }

    /// The last still kept, however old: a widget shows when it was taken.
    static func loadStill() -> CameraStill? {
        guard let stillFile,
              let date = (try? stillFile.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              let data = try? Data(contentsOf: stillFile), let image = UIImage(data: data) else { return nil }
        return CameraStill(image: image, date: date)
    }

    /// Forgets the house: on signing out, so a widget shows nothing of it afterwards.
    static func deleteAll() {
        for file in [snapshotFile, stillFile, shoppingFile].compactMap({ $0 }) { try? FileManager.default.removeItem(at: file) }
        for key in [Key.demoLock, Key.demoArm, Key.alarmCode] { defaults?.removeObject(forKey: key) }
    }

    // MARK: - Demo data

    private enum Key {
        static let demo = "demoMode"
        static let demoLock = "demoLockRequested"
        static let demoArm = "demoArmRequested"
        static let alarmCode = "alarmCodeIsKept"
        static let link = "linkKey"
    }

    /// Whether the app is showing demo data, which the widgets then show too instead of the house.
    static var isDemo: Bool {
        get { defaults?.bool(forKey: Key.demo) ?? false }
        set { defaults?.set(newValue, forKey: Key.demo) }
    }

    /// Set when a widget's Lock button is pressed in demo mode: the app locks its made-up door when
    /// it is next on screen.
    static var demoLockRequested: Bool {
        get { defaults?.bool(forKey: Key.demoLock) ?? false }
        set { defaults?.set(newValue, forKey: Key.demoLock) }
    }

    /// Set when a widget's Arm button is pressed in demo mode, to the mode ("home" or "away"): the
    /// app arms its made-up alarm when it is next on screen.
    static var demoArmRequested: String? {
        get { defaults?.string(forKey: Key.demoArm) }
        set { defaults?.set(newValue, forKey: Key.demoArm) }
    }

    // MARK: - The alarm

    /// Whether the app keeps the alarm's code on this phone, so a widget's Turn Off button can say
    /// "with Face ID". Only this yes or no is shared: the code itself stays in the Keychain and the
    /// widgets never read it.
    static var alarmCodeIsKept: Bool {
        get { defaults?.bool(forKey: Key.alarmCode) ?? false }
        set { defaults?.set(newValue, forKey: Key.alarmCode) }
    }

    // MARK: - Links

    /// A random key made once and kept in the App Group, where only the app and its widgets can read
    /// it. A widget puts it in its unlock link, so the app can tell that link from one another app or
    /// a web page made up (see `AppLink`).
    static var linkKey: String {
        if let key = defaults?.string(forKey: Key.link), !key.isEmpty { return key }
        let key = UUID().uuidString
        defaults?.set(key, forKey: Key.link)
        return key
    }
}
