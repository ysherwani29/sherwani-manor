import Foundation
import Observation

/// The shared shopping list, kept in step with Home Assistant's to-do list (`Shopping.entity`).
///
/// Home Assistant sends the whole list when the app subscribes and again after every change, by
/// either phone or by voice. A change made here shows at once and is sent in order; with no signal
/// it waits, and the list on screen is Home Assistant's last answer with the waiting changes on top
/// (see `ShoppingSync`). That last answer and the waiting changes are kept on the phone, so the list
/// opens in a store with no signal: the one thing of the house's the phone keeps a copy of.
///
/// `HomeStore` owns this and hands it each connection. In demo mode the list is made up and changes
/// apply to it directly.
@MainActor
@Observable
final class ShoppingStore {
    /// The list to show: Home Assistant's last answer with this phone's waiting changes applied.
    private(set) var items: [ShoppingItem] = []
    /// Changes made on this phone that Home Assistant does not have yet.
    private(set) var pending: [ShoppingChange] = []
    /// True while the list is in step with Home Assistant: subscribed, on a live connection.
    private(set) var isLive = false
    /// When the list was last in step with Home Assistant.
    private(set) var syncedAt: Date?
    /// True once there is a list to show: Home Assistant has answered, or the phone has a copy.
    private(set) var hasList = false
    /// When this phone's shop started, while one is under way. Kept per phone, between launches.
    private(set) var shopStartedAt: Date?
    /// When this phone last showed the list, which decides what is marked New.
    private(set) var seenAt: Date?
    private(set) var isDemo = false

    /// The person using the app, for "added by".
    @ObservationIgnored weak var home: HomeStore?
    /// Home Assistant's last answer.
    @ObservationIgnored private var server: [ShoppingItem] = []
    @ObservationIgnored private var client: HomeAssistantClient?
    @ObservationIgnored private var subscription: Int?
    @ObservationIgnored private var sender: Task<Void, Never>?
    /// Counted up with each answer from Home Assistant.
    @ObservationIgnored private var answers = 0
    /// Items with no note that this phone has already stamped, by id.
    @ObservationIgnored private var stamped = Set<String>()
    @ObservationIgnored private var demoArrived = false

    /// The to-do list's entity id. Launching with "-shoppingList todo.shopping_test" uses the test
    /// list, so the simulator never touches the real one.
    static var entity: String {
        UserDefaults.standard.string(forKey: Preference.shoppingList) ?? "todo.shopping"
    }

    // MARK: - What the screens ask

    var isShopping: Bool { shopStartedAt != nil }

    /// The key of the person using the app. Remembered, so that it is known with no signal too.
    var me: String? {
        if let key = home?.voiceAsker?.key {
            if !isDemo { UserDefaults.standard.set(key, forKey: Preference.shoppingMe) }
            return key
        }
        return isDemo ? nil : UserDefaults.standard.string(forKey: Preference.shoppingMe)
    }

    /// True for an item with a change that has not reached Home Assistant yet.
    func isWaiting(_ item: ShoppingItem) -> Bool {
        pending.contains { !$0.isSent && ($0.uid == item.uid || $0.key == item.key) }
    }

    /// How many changes are waiting to be sent.
    var waitingCount: Int { pending.filter { !$0.isSent && $0.kind != .stamp }.count }

    // MARK: - Changes

    /// Adds what was typed: one item, or several separated by commas. Returns how many were new to
    /// the list (something already on it is not added twice).
    @discardableResult
    func add(_ typed: String) -> Int {
        let wanted = Set(ShoppingList.toGet(items).map(\.key))
        var added = 0
        for text in ShoppingEntry.split(typed) {
            let key = ShoppingEntry(text).key
            guard !key.isEmpty else { continue }
            if !wanted.contains(key) { added += 1 }
            make(ShoppingChange(.add(summary: text, by: me), key: key))
        }
        return added
    }

    /// Puts something bought before back on the list, as it was last time.
    func addAgain(_ item: ShoppingItem) {
        make(ShoppingChange(.add(summary: item.summary, by: me), key: item.key))
    }

    /// Ticks an item off, or puts a ticked one back.
    func toggle(_ item: ShoppingItem) {
        make(ShoppingChange(item.isDone ? .untick : .tick, item: item))
    }

    func remove(_ item: ShoppingItem) { make(ShoppingChange(.remove, item: item)) }

    func rename(_ item: ShoppingItem, to summary: String) {
        let summary = summary.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !summary.isEmpty else { return }
        make(ShoppingChange(.rename(summary), item: item))
    }

    func move(_ item: ShoppingItem, to aisle: ShoppingAisle) { make(ShoppingChange(.move(aisle), item: item)) }

    // MARK: - A shop

    func startShopping() {
        shopStartedAt = .now
        if !isDemo { UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: Preference.shoppingStartedAt) }
    }

    /// Ends the shop. What is in the cart stays ticked, as history. Of what was not ticked, the
    /// items in `keeping` stay on the list for next time; the rest come off it, kept in the history
    /// if they have been bought before and removed if not.
    func finishShopping(keeping: Set<String>) {
        for item in ShoppingList.toGet(items) where !keeping.contains(item.uid) {
            make(ShoppingChange(item.note.timesBought > 0 ? .shelve : .remove, item: item))
        }
        for item in ShoppingList.overflow(items) { make(ShoppingChange(.remove, item: item)) }
        endShopping()
    }

    private func endShopping() {
        shopStartedAt = nil
        if !isDemo { UserDefaults.standard.removeObject(forKey: Preference.shoppingStartedAt) }
    }

    /// The list has been looked at: nothing on it now is New next time.
    func markSeen() {
        seenAt = .now
        if !isDemo { UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: Preference.shoppingSeenAt) }
    }

    // MARK: - Home Assistant

    /// Reads the phone's copy as the app opens, so the list is there before, or without, a connection.
    func loadCopy() {
        guard !isDemo else { return }
        let defaults = UserDefaults.standard
        let started = defaults.double(forKey: Preference.shoppingStartedAt)
        shopStartedAt = started > 0 && Date.now.timeIntervalSince1970 - started < ShoppingList.shopLasts
            ? Date(timeIntervalSince1970: started) : nil
        let seen = defaults.double(forKey: Preference.shoppingSeenAt)
        seenAt = seen > 0 ? Date(timeIntervalSince1970: seen) : nil
        guard let copy = SharedStore.loadShopping(), copy.entity == Self.entity else { return }
        server = copy.items
        pending = copy.pending
        syncedAt = copy.syncedAt
        hasList = true
        rebuild()
    }

    /// Follows the list on a connection that has just signed in. Home Assistant answers with the
    /// whole list straight away, and again after every change.
    func attach(_ client: HomeAssistantClient) {
        guard !isDemo, self.client !== client else { return }
        self.client = client
        subscription = nil
        isLive = false
        let entity = Self.entity
        Task { [weak self] in
            do {
                let id = try await client.subscribe(["type": "todo/item/subscribe", "entity_id": entity]) { [weak self, weak client] event in
                    guard let self, let client, self.client === client else { return }
                    self.receive(event)
                }
                guard let self, self.client === client else { return }
                self.subscription = id
            } catch {
                // The connection dropped, or Home Assistant has no such list: the phone's copy
                // stays on screen, and the next connection tries again.
                guard let self, self.client === client else { return }
                self.client = nil
            }
        }
    }

    /// The connection has gone. What is on screen stays, and changes wait.
    func detach() {
        client = nil
        subscription = nil
        isLive = false
        sender?.cancel()
        sender = nil
        // Whatever was sent and not seen to come back is sent again; doing a change twice is safe.
        for index in pending.indices { pending[index].isSent = false }
    }

    /// Signing out: the phone forgets the list.
    func forget() {
        detach()
        server = []
        pending = []
        items = []
        syncedAt = nil
        hasList = false
        stamped = []
        endShopping()
        for key in [Preference.shoppingSeenAt, Preference.shoppingMe] { UserDefaults.standard.removeObject(forKey: key) }
        seenAt = nil
        SharedStore.deleteShopping()
    }

    private func receive(_ event: [String: Any]) {
        guard let list = event["items"] as? [[String: Any]] else { return }
        server = list.compactMap(ShoppingItem.init(json:))
        syncedAt = .now
        hasList = true
        isLive = true
        answers += 1
        // What was sent is in this answer, or the one that came while it was being sent.
        pending.removeAll(where: \.isSent)
        stampNewcomers()
        rebuild()
        save()
        send()
    }

    /// Items added by voice or in Home Assistant carry no note. The first phone to see one notes
    /// when, so "added today" and New work for it too.
    private func stampNewcomers() {
        for item in server where !item.isDone && item.note.added == nil && stamped.insert(item.uid).inserted {
            pending.append(ShoppingChange(.stamp, item: item))
        }
    }

    private func make(_ change: ShoppingChange) {
        if isDemo {
            ShoppingSync.apply(change, to: &server)
            rebuild()
            return
        }
        pending.append(change)
        rebuild()
        save()
        send()
    }

    private func rebuild() {
        items = ShoppingSync.replay(pending, on: server)
    }

    private func save() {
        guard !isDemo else { return }
        var waiting = pending
        for index in waiting.indices { waiting[index].isSent = false }
        SharedStore.save(ShoppingCopy(entity: Self.entity, items: server, pending: waiting, syncedAt: syncedAt))
    }

    /// Sends the waiting changes, one at a time and in order, while the list is live.
    private func send() {
        guard sender == nil, isLive, let client, pending.contains(where: { !$0.isSent }) else { return }
        sender = Task { [weak self] in
            await self?.sendAll(to: client)
            guard let self, !Task.isCancelled else { return }
            self.sender = nil
            // A change made as the last one finished.
            self.send()
        }
    }

    private func sendAll(to client: HomeAssistantClient) async {
        while isLive, self.client === client, !Task.isCancelled {
            // A change still on its way back may be what the next one is about (an item added and
            // ticked at once), so wait for Home Assistant's answer before going on.
            if pending.contains(where: \.isSent) {
                await waitForAnswer(after: answers)
                pending.removeAll(where: \.isSent)
                rebuild()
                continue
            }
            guard let change = pending.first else { return }
            guard let call = ShoppingSync.call(for: change, in: server) else {
                // Nothing to send: the item has gone, or is already as the change wants it.
                drop(change)
                continue
            }
            let before = answers
            do {
                _ = try await client.request([
                    "type": "call_service", "domain": "todo", "service": call.service,
                    "target": ["entity_id": Self.entity], "service_data": call.data,
                ])
            } catch {
                // Still connected, so Home Assistant refused it: give it up rather than block the
                // changes behind it. Otherwise the connection dropped, and the change waits.
                guard isLive, self.client === client, home?.status == .connected, !Task.isCancelled else { return }
                drop(change)
                continue
            }
            if answers != before {
                // Home Assistant's answer, with this change in it, came before the reply did.
                drop(change)
            } else if let index = pending.firstIndex(where: { $0.id == change.id }) {
                pending[index].isSent = true
            }
        }
    }

    private func drop(_ change: ShoppingChange) {
        pending.removeAll { $0.id == change.id }
        rebuild()
        save()
    }

    /// Waits for Home Assistant's next answer, for two seconds at most.
    private func waitForAnswer(after count: Int) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while answers == count, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    // MARK: - Demo mode

    /// A made-up list, which acts as if it were live. Nothing of it is saved.
    func startDemo() {
        detach()
        isDemo = true
        server = ShoppingDemo.items()
        pending = []
        syncedAt = .now
        hasList = true
        isLive = true
        shopStartedAt = nil
        // Whatever was added in the last three hours shows as New.
        seenAt = Date.now.addingTimeInterval(-3 * 3600)
        demoArrived = false
        rebuild()
    }

    /// Leaves demo mode with nothing on screen; the phone's copy of the real list comes back.
    func endDemo() {
        guard isDemo else { return }
        isDemo = false
        isLive = false
        server = []
        pending = []
        items = []
        syncedAt = nil
        hasList = false
        loadCopy()
    }

    /// Demo mode's other person adds something a moment after the list opens, once.
    func demoArrival() async {
        guard isDemo, !demoArrived else { return }
        demoArrived = true
        try? await Task.sleep(for: .seconds(4))
        guard isDemo, !Task.isCancelled else { return }
        make(ShoppingChange(ShoppingDemo.arrival, key: "saffron"))
    }
}
