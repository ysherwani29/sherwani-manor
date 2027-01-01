import Foundation
import Testing
@testable import SherwaniManor

/// The shared shopping list: reading what was typed, the aisles, the note kept with each item,
/// what the screens show, and how changes from two phones settle.
@Suite("Shopping list")
struct ShoppingTests {
    private static let now = Date(timeIntervalSince1970: 1_798_000_000)
    private var now: Date { Self.now }

    private func item(_ uid: String, _ summary: String, done: Bool = false, by: String? = "robin", added: TimeInterval = -3600,
                      times: Int = 0, bought: TimeInterval? = nil) -> ShoppingItem {
        let boughtAt = bought.map { now.addingTimeInterval($0) }
        return ShoppingItem(uid: uid, summary: summary, isDone: done, completedAt: done ? boughtAt ?? now : nil,
                            note: ShoppingNote(by: by, added: now.addingTimeInterval(added), timesBought: times, bought: boughtAt))
    }

    // MARK: What was typed

    @Test("A number at the start is how many", arguments: [
        ("4 lemons", "Lemons", "4"), ("2x milk", "Milk", "2"), ("2 x milk", "Milk", "2"), ("1.5 lb beef mince", "Beef mince", "1.5 lb"),
        ("a dozen eggs", "Eggs", "a dozen"), ("2 cans of tomatoes", "Tomatoes", "2 cans"), ("lemons x4", "Lemons", "4"),
        ("6 rolls", "Rolls", "6"),
    ])
    func readsAmounts(typed: String, name: String, amount: String) {
        let entry = ShoppingEntry(typed)
        #expect(entry.name == name)
        #expect(entry.amount == amount)
    }

    @Test("Names that only look like amounts are left alone", arguments: ["7up", "Milk", "a pineapple", "Vitamin B12", "2", "Coke Zero"])
    func leavesNamesAlone(typed: String) {
        let entry = ShoppingEntry(typed)
        #expect(entry.name == typed.prefix(1).uppercased() + typed.dropFirst())
        #expect(entry.amount == nil)
    }

    @Test func wordsInBracketsAreADetail() {
        let entry = ShoppingEntry("  avocados   (ripe ones) ")
        #expect(entry.name == "Avocados")
        #expect(entry.detail == "ripe ones")
        #expect(entry.label == "ripe ones")
        #expect(ShoppingEntry("2 avocados (ripe)").label == "2 · ripe")
        #expect(ShoppingEntry("Milk").label == nil)
    }

    @Test func theSameItemHoweverItIsWritten() {
        let key = ShoppingEntry("Lemons").key
        for typed in ["4 lemons", "lemon", "LEMONS", " Lemons (unwaxed)"] { #expect(ShoppingEntry(typed).key == key) }
        #expect(ShoppingEntry("Berries").key == ShoppingEntry("berry").key)
        #expect(ShoppingEntry("Tomatoes").key == ShoppingEntry("tomato").key)
        #expect(ShoppingEntry("Cookies").key == ShoppingEntry("cookie").key)
        #expect(ShoppingEntry("Crème fraîche").key == ShoppingEntry("creme fraiche").key)
        #expect(ShoppingEntry("Lemons").key != ShoppingEntry("Limes").key)
        #expect(ShoppingEntry("Hummus").key == "hummus")
    }

    @Test func commasAddSeveral() {
        #expect(ShoppingEntry.split("milk, eggs ,  bread") == ["milk", "eggs", "bread"])
        #expect(ShoppingEntry.split("4 lemons") == ["4 lemons"])
        #expect(ShoppingEntry.split(" , ,") == [])
    }

    // MARK: Aisles

    @Test("Each item goes to its aisle", arguments: [
        ("Lemons", ShoppingAisle.produce), ("Spinach", .produce), ("Avocados (ripe ones)", .produce), ("Milk", .dairy),
        ("Eggs", .dairy), ("Greek yogurt", .dairy), ("Sourdough", .bakery), ("Salmon", .meat), ("Chicken thighs", .meat),
        ("Basmati rice", .pantry), ("Olive oil", .pantry), ("Peanut butter", .pantry), ("Coconut milk", .pantry),
        ("Saffron", .pantry), ("Peas", .frozen), ("Ice cream", .frozen), ("Dishwasher tablets", .household),
        ("Paper towels", .household), ("Birthday candles", .household), ("Zebra", .other),
    ])
    func guessesAisles(summary: String, aisle: ShoppingAisle) {
        #expect(ShoppingItem(uid: "1", summary: summary).aisle == aisle)
    }

    @Test func anAisleChosenByHandWins() {
        var item = ShoppingItem(uid: "1", summary: "Peas")
        item.note.aisle = .produce
        #expect(item.aisle == .produce)
    }

    // MARK: The note

    @Test func theNoteReadsBackAsItWasWritten() {
        var note = ShoppingNote(by: "morgan", added: now, timesBought: 3, bought: now.addingTimeInterval(-86_400), aisle: .pantry)
        note.canUntick = true
        note.boughtBefore = now.addingTimeInterval(-7 * 86_400)
        #expect(ShoppingNote(text: note.text) == note)
        #expect(note.text.hasPrefix("by=morgan; added=2026-"))
        // A tick with nothing bought before it still reads back as one that can be taken back.
        note.boughtBefore = nil
        #expect(ShoppingNote(text: note.text) == note)
    }

    @Test func anItemWithNoNoteStillReads() {
        #expect(ShoppingNote(text: nil) == ShoppingNote())
        #expect(ShoppingNote(text: "") == ShoppingNote())
        #expect(ShoppingNote().text == "")
    }

    @Test func whatSomeoneWroteByHandIsKept() {
        let note = ShoppingNote(text: "the big bag; n=2; brand=Tilda")
        #expect(note.timesBought == 2)
        #expect(note.rest == ["the big bag", "brand=Tilda"])
        #expect(note.text == "n=2; the big bag; brand=Tilda")
    }

    @Test func readsAnItemFromHomeAssistant() {
        let item = ShoppingItem(json: [
            "uid": "abc", "summary": "4 lemons", "status": "completed", "description": "by=morgan; n=2",
            "due": NSNull(), "completed": "2026-12-24T18:03:00+00:00",
        ])
        #expect(item?.name == "Lemons")
        #expect(item?.isDone == true)
        #expect(item?.note.by == "morgan")
        #expect(item?.completedAt != nil)
        // Added by voice: no description at all.
        let spoken = ShoppingItem(json: ["uid": "def", "summary": "Milk", "status": "needs_action", "description": NSNull()])
        #expect(spoken?.isDone == false)
        #expect(spoken?.note == ShoppingNote())
        #expect(ShoppingItem(json: ["summary": "No id"]) == nil)
    }

    // MARK: What the screens show

    @Test func theListIsInTheStoresOrder() {
        let items = [item("1", "Dishwasher tablets"), item("2", "Milk"), item("3", "Lemons"), item("4", "Eggs"),
                     item("5", "Bananas", done: true, times: 3, bought: -86_400)]
        let groups = ShoppingList.groups(items)
        #expect(groups.map(\.aisle) == [.produce, .dairy, .household])
        #expect(groups[1].items.map(\.name) == ["Milk", "Eggs"])
        #expect(ShoppingList.countText(items) == "4 to get")
        #expect(ShoppingList.countText([]) == "Nothing to get")
    }

    @Test func usualsAreWhatIsBoughtMost() {
        let items = [item("1", "Bananas", done: true, times: 9, bought: -86_400), item("2", "Saffron", done: true, times: 1, bought: -86_400),
                     item("3", "Coffee", done: true, times: 7, bought: -86_400), item("4", "Butter", times: 5),
                     item("5", "Coffee", done: true, times: 2, bought: -9 * 86_400)]
        // Bought once is not a usual, what is already on the list is left out, and a name shows once.
        #expect(ShoppingList.usuals(items, now: now).map(\.name) == ["Bananas", "Coffee"])
        // What was bought today is not offered again the same day.
        let today = items + [item("6", "Milk", done: true, times: 12, bought: -60)]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        #expect(ShoppingList.usuals(today, now: now, calendar: calendar).map(\.name) == ["Bananas", "Coffee"])
    }

    @Test func boughtBeforeOffersNamesThatStartWithWhatIsTypedFirst() {
        let items = [item("1", "Passata", done: true, times: 4, bought: -86_400), item("2", "Salt", done: true, times: 2, bought: -86_400),
                     item("3", "Saffron", done: true, times: 1, bought: -86_400), item("4", "Salmon", done: true, times: 3, bought: -86_400),
                     item("5", "Sausages"), item("6", "Smoked salmon", done: true, times: 9, bought: -86_400)]
        // Starts with "sa" (most bought first), then a word that starts with it, then one that contains it.
        #expect(ShoppingList.suggestions(for: "sa", in: items).map(\.name) == ["Salmon", "Salt", "Saffron", "Smoked salmon", "Passata"])
        #expect(ShoppingList.suggestions(for: "", in: items).isEmpty)
        #expect(ShoppingList.suggestions(for: "2 salm", in: items).map(\.name) == ["Salmon", "Smoked salmon"])
    }

    @Test func theHomeCardSaysWhatIsFirstAndHowMuchMore() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let items = [item("1", "Lemons", added: -3 * 86_400), item("2", "Spinach", added: -2 * 86_400), item("3", "Avocados", added: -60),
                     item("4", "Milk", added: -120), item("5", "Eggs", added: -4 * 86_400)]
        let lines = ShoppingList.cardLines(items, now: now, calendar: calendar)
        #expect(lines.title == "Lemons, Spinach, Avocados")
        #expect(lines.detail == "and 2 more · 2 added today")
        #expect(ShoppingList.cardLines(Array(items.prefix(2)), now: now, calendar: calendar).detail == "2 items")
        #expect(ShoppingList.cardLines([], now: now, calendar: calendar).title == "Nothing on the list")
    }

    @Test func saysWhoAddedTodayWhenItIsOneOtherPerson() {
        let calendar = Calendar.current
        let name: (String) -> String? = { ["robin": "Robin", "morgan": "Morgan"][$0] }
        let hers = [item("1", "Avocados", by: "morgan", added: -60), item("2", "Rice", by: "morgan", added: -30),
                    item("3", "Milk", added: -5 * 86_400)]
        #expect(ShoppingList.addedLine(hers, me: "robin", name: name, now: now, calendar: calendar) == "Morgan added 2 today")
        #expect(ShoppingList.addedLine(hers, me: "morgan", name: name, now: now, calendar: calendar) == "2 added today")
        let both = hers + [item("4", "Bread", by: "robin", added: -10)]
        #expect(ShoppingList.addedLine(both, me: "robin", name: name, now: now, calendar: calendar) == "3 added today")
        #expect(ShoppingList.addedLine([hers[2]], me: "robin", name: name, now: now, calendar: calendar) == nil)
    }

    @Test func theCartIsWhatWasTickedSinceTheShopStarted() {
        let start = now.addingTimeInterval(-1800)
        let items = [item("1", "Milk", done: true, times: 3, bought: -600), item("2", "Eggs", done: true, times: 2, bought: -7 * 86_400),
                     item("3", "Bread"), item("4", "Lemons", done: true, times: 1, bought: -900)]
        #expect(ShoppingList.cart(items, since: start).map(\.name) == ["Lemons", "Milk"])
    }

    @Test func theOldestHistoryGoesOnceThereIsTooMuch() {
        let items = (0..<10).map { item("\($0)", "Thing \($0)", done: true, times: 1, bought: -Double($0) * 86_400) } + [item("x", "Milk")]
        #expect(ShoppingList.overflow(items, limit: 8).map(\.uid) == ["8", "9"])
        #expect(ShoppingList.overflow(items, limit: 150).isEmpty)
    }

    // MARK: Changes

    @Test func addingSendsTheItemWithWhoAndWhen() {
        let change = ShoppingChange(.add(summary: "4 lemons", by: "morgan"), key: "lemon", date: now)
        let call = ShoppingSync.call(for: change, in: [])
        #expect(call?.service == "add_item")
        #expect(call?.item == "4 lemons")
        #expect(call?.fields["description"]?.hasPrefix("by=morgan; added=") == true)
        // Until Home Assistant has it, it shows with an id of this phone's.
        let shown = ShoppingSync.replay([change], on: [])
        #expect(shown.count == 1)
        #expect(shown[0].isLocal)
        #expect(shown[0].note.by == "morgan")
    }

    @Test func addingSomethingBoughtBeforeBringsItBack() {
        let server = [item("u1", "Saffron", done: true, by: "robin", times: 1, bought: -73 * 86_400)]
        let change = ShoppingChange(.add(summary: "Saffron", by: "morgan"), key: "saffron", date: now)
        let call = ShoppingSync.call(for: change, in: server)
        #expect(call?.service == "update_item")
        #expect(call?.item == "u1")
        #expect(call?.fields["status"] == "needs_action")
        #expect(call?.fields["rename"] == nil)
        let shown = ShoppingSync.replay([change], on: server)
        #expect(shown.count == 1)
        #expect(!shown[0].isDone)
        #expect(shown[0].note.by == "morgan")
        #expect(shown[0].note.timesBought == 1)
        #expect(shown[0].note.bought == server[0].note.bought)
    }

    @Test func addingWhatIsAlreadyOnTheListChangesNothingButTheAmount() {
        let server = [item("u1", "Lemons")]
        #expect(ShoppingSync.call(for: ShoppingChange(.add(summary: "lemon", by: "robin"), key: "lemon", date: now), in: server) == nil)
        let more = ShoppingSync.call(for: ShoppingChange(.add(summary: "6 lemons", by: "robin"), key: "lemon", date: now), in: server)
        #expect(more == ShoppingCall(service: "update_item", item: "u1", fields: ["rename": "6 lemons"]))
    }

    @Test func tickingCountsItAsBoughtAndUntickingTakesThatBack() {
        let before = now.addingTimeInterval(-7 * 86_400)
        let server = [item("u1", "Milk", times: 3, bought: -7 * 86_400)]
        let tick = ShoppingChange(.tick, item: server[0], date: now)
        let call = ShoppingSync.call(for: tick, in: server)
        #expect(call?.fields["status"] == "completed")
        let ticked = ShoppingSync.replay([tick], on: server)
        #expect(ticked[0].isDone)
        #expect(ticked[0].note.timesBought == 4)
        #expect(ticked[0].lastBought == now)
        // Home Assistant's copy of the tick, read back from the note it was sent.
        var echoed = ticked[0]
        echoed.note = ShoppingNote(text: call?.fields["description"])
        let untick = ShoppingChange(.untick, item: echoed, date: now.addingTimeInterval(5))
        let back = ShoppingSync.replay([untick], on: [echoed])
        #expect(!back[0].isDone)
        #expect(back[0].note.timesBought == 3)
        #expect(back[0].note.bought == before)
        #expect(!back[0].note.canUntick)
    }

    @Test func untickingSomethingTickedByVoiceLeavesItsCountAlone() {
        // Voice ticks without touching the note, so there is no count to take back.
        let server = [ShoppingItem(uid: "u1", summary: "Milk", isDone: true, completedAt: now, note: ShoppingNote(timesBought: 3))]
        let back = ShoppingSync.replay([ShoppingChange(.untick, item: server[0], date: now)], on: server)
        #expect(!back[0].isDone)
        #expect(back[0].note.timesBought == 3)
    }

    @Test func theSameItemTickedOnBothPhonesIsBoughtOnce() {
        let mine = item("u1", "Milk", times: 3)
        let tick = ShoppingChange(.tick, item: mine, date: now)
        // The other phone's tick reached Home Assistant first.
        var theirs = mine
        theirs.isDone = true
        theirs.completedAt = now.addingTimeInterval(-20)
        theirs.note.timesBought = 4
        theirs.note.bought = now.addingTimeInterval(-20)
        #expect(ShoppingSync.call(for: tick, in: [theirs]) == nil)
        #expect(ShoppingSync.replay([tick], on: [theirs]) == [theirs])
    }

    @Test func tickingSomethingTheOtherPhoneRemovedDoesNothing() {
        let mine = item("u1", "Milk")
        let tick = ShoppingChange(.tick, item: mine, date: now)
        let server = [item("u2", "Eggs")]
        #expect(ShoppingSync.call(for: tick, in: server) == nil)
        #expect(ShoppingSync.replay([tick], on: server) == server)
        // And removing what is already gone.
        #expect(ShoppingSync.call(for: ShoppingChange(.remove, item: mine, date: now), in: server) == nil)
    }

    @Test func anItemAddedWithNoSignalThatTheOtherPhoneAlsoAddedIsOneItem() {
        let add = ShoppingChange(.add(summary: "Limes", by: "robin"), key: "lime", date: now)
        let server = [item("u9", "limes", by: "morgan")]
        #expect(ShoppingSync.call(for: add, in: server) == nil)
        #expect(ShoppingSync.replay([add], on: server) == server)
    }

    @Test func anItemAddedAndTickedWithNoSignalIsFoundOnceHomeAssistantHasIt() {
        let add = ShoppingChange(.add(summary: "Limes", by: "robin"), key: "lime", date: now)
        let local = ShoppingSync.replay([add], on: [])[0]
        let tick = ShoppingChange(.tick, item: local, date: now.addingTimeInterval(60))
        let shown = ShoppingSync.replay([add, tick], on: [])
        #expect(shown.count == 1)
        #expect(shown[0].isDone)
        // The add has been sent and come back with Home Assistant's id: the tick finds it by name.
        let server = [item("u7", "Limes")]
        let call = ShoppingSync.call(for: tick, in: server)
        #expect(call?.item == "u7")
        #expect(call?.fields["status"] == "completed")
    }

    @Test func changesWaitingWhenTheAppClosesAreStillThereWhenItOpens() throws {
        let server = [item("u1", "Milk", times: 3), item("u2", "Eggs")]
        var sent = ShoppingChange(.tick, item: server[0], date: now)
        sent.isSent = true
        let pending = [sent, ShoppingChange(.add(summary: "Limes", by: "robin"), key: "lime", date: now),
                       ShoppingChange(.move(.produce), item: server[1], date: now), ShoppingChange(.rename("12 eggs"), item: server[1], date: now)]
        let copy = ShoppingCopy(entity: "todo.shopping", items: server, pending: pending, syncedAt: now)
        let read = try JSONDecoder().decode(ShoppingCopy.self, from: JSONEncoder().encode(copy))
        #expect(read == copy)
        let shown = ShoppingSync.replay(read.pending, on: read.items)
        #expect(shown.map(\.summary) == ["Milk", "12 eggs", "Limes"])
        #expect(shown[0].isDone)
        #expect(shown[1].aisle == .produce)
        // Sending them again after the app was closed mid-way does no harm: applied twice is the same.
        #expect(ShoppingSync.replay(read.pending, on: shown).map(\.note.timesBought) == shown.map(\.note.timesBought))
    }

    @Test func finishingTakesSomethingOffTheListWithoutCountingItBought() {
        let server = [item("u1", "Saffron", times: 2, bought: -30 * 86_400)]
        let shelve = ShoppingChange(.shelve, item: server[0], date: now)
        #expect(ShoppingSync.call(for: shelve, in: server) == ShoppingCall(service: "update_item", item: "u1", fields: ["status": "completed"]))
        let shown = ShoppingSync.replay([shelve], on: server)
        #expect(shown[0].isDone)
        #expect(shown[0].note.timesBought == 2)
        // Not in the cart, and still offered as a usual.
        #expect(ShoppingList.cart(shown, since: now.addingTimeInterval(-3600)).isEmpty)
        #expect(ShoppingList.usuals(shown, now: now).map(\.name) == ["Saffron"])
    }

    @Test func anItemAddedByVoiceIsStampedOnce() {
        let spoken = ShoppingItem(uid: "u1", summary: "Milk")
        let stamp = ShoppingChange(.stamp, item: spoken, date: now)
        #expect(ShoppingSync.call(for: stamp, in: [spoken])?.fields.keys.sorted() == ["description"])
        let stamped = ShoppingSync.replay([stamp], on: [spoken])
        #expect(stamped[0].note.added == now)
        #expect(ShoppingSync.call(for: stamp, in: stamped) == nil)
    }

    @Test func removingAsksForTheItemByItsIdInAList() {
        let server = [item("u1", "Milk")]
        let call = ShoppingSync.call(for: ShoppingChange(.remove, item: server[0], date: now), in: server)
        #expect(call?.service == "remove_item")
        #expect(call?.data["item"] as? [String] == ["u1"])
        #expect(ShoppingCall(service: "update_item", item: "u1", fields: ["status": "completed"]).data["item"] as? String == "u1")
    }

    // MARK: Demo data and links

    @Test func theDemoListHasTwelveToGetFromBothPeople() {
        let items = ShoppingDemo.items(now: now)
        #expect(ShoppingList.toGet(items).count == 12)
        #expect(Set(ShoppingList.toGet(items).compactMap(\.note.by)) == ["robin", "morgan"])
        #expect(ShoppingList.groups(items).count >= 6)
        #expect(ShoppingList.usuals(items, now: now).map(\.name).prefix(3) == ["Bananas", "Coffee", "Butter"])
        // The other person's Saffron comes back from the history rather than being added twice.
        let arrival = ShoppingChange(ShoppingDemo.arrival, key: "saffron", date: now)
        let after = ShoppingSync.replay([arrival], on: items)
        #expect(after.count == items.count)
        #expect(ShoppingList.toGet(after).count == 13)
    }

    @Test func theLinksOpenTheList() {
        #expect(AppLink(url: URL(string: "sherwanimanor://shopping")!, key: "k") == .shopping)
        #expect(AppLink(url: URL(string: "sherwanimanor://shopping-add")!, key: "k") == .shoppingAdd)
        #expect(!AppLink.shopping.needsKey)
    }
}
