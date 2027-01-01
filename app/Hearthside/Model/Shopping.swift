import Foundation

// The shared shopping list. It lives in Home Assistant as a Local To-do list (`todo.shopping`), so
// both phones, voice and Claude see the same items. Each item is a to-do: its name is the to-do's
// summary ("4 lemons"), ticked off means bought, and a short readable note in the to-do's
// description records who added it and how often it has been bought.
//
// Bought items stay in the list, ticked: they are the history behind Usuals and "Bought before",
// and adding one again unticks it rather than making a second item.
//
// This file is the list's rules, with nothing of the app's screens or connection in it, so the
// tests and the widgets can use it. The syncing is in `Services/ShoppingStore.swift`.

// MARK: - Aisles

/// Where in the supermarket an item is found. The list is shown in this order, which is roughly
/// the order of a walk round the store.
enum ShoppingAisle: String, CaseIterable, Codable, Identifiable {
    case produce, dairy, bakery, meat, pantry, frozen, household, other

    var id: String { rawValue }

    var name: String {
        switch self {
        case .produce: "Produce"
        case .dairy: "Dairy & Eggs"
        case .bakery: "Bakery"
        case .meat: "Meat & Fish"
        case .pantry: "Pantry"
        case .frozen: "Frozen"
        case .household: "Household"
        case .other: "Other"
        }
    }

    /// The aisle for an item's key (see `ShoppingEntry.key`), from the words in it. When several
    /// words are known the longest wins, so "peanut butter" is Pantry and "ice cream" is Frozen.
    static func guess(forKey key: String) -> ShoppingAisle {
        let words = key.split(separator: " ").map(String.init)
        var best: (aisle: ShoppingAisle, length: Int)?
        for (phrase, aisle) in table {
            guard phrase.count <= words.count else { continue }
            let found = (0...(words.count - phrase.count)).contains { Array(words[$0..<($0 + phrase.count)]) == phrase }
            let length = phrase.reduce(0) { $0 + $1.count } + phrase.count
            if found, length > (best?.length ?? 0) { best = (aisle, length) }
        }
        return best?.aisle ?? .other
    }

    /// Every known phrase as its stemmed words, with its aisle.
    private static let table: [(phrase: [String], aisle: ShoppingAisle)] = words.flatMap { aisle, list in
        list.split(separator: ",").map { phrase in
            (phrase.split(separator: " ").map { ShoppingEntry.stem(String($0)) }, aisle)
        }
    }

    private static let words: [(ShoppingAisle, String)] = [
        (.produce, "apple,banana,lemon,lime,orange,clementine,grapefruit,grape,berry,strawberry,blueberry,raspberry,avocado,tomato,potato,sweet potato,onion,spring onion,garlic,ginger,spinach,lettuce,kale,arugula,carrot,cucumber,pepper,bell pepper,celery,broccoli,cauliflower,zucchini,eggplant,mushroom,cilantro,parsley,basil,mint,herb,scallion,shallot,squash,pumpkin,cabbage,corn,mango,pineapple,melon,watermelon,peach,pear,plum,cherry,kiwi,pomegranate,date,fig,salad,chili,okra,beet,radish,asparagus,leek,fruit,vegetable,green bean"),
        (.dairy, "milk,egg,butter,cheese,yogurt,yoghurt,cream,paneer,ghee,feta,mozzarella,cheddar,parmesan,halloumi,labneh,kefir,creamer,sour cream,cream cheese,oat milk,almond milk"),
        (.bakery, "bread,sourdough,bagel,baguette,croissant,roll,bun,burger bun,hot dog bun,pita,naan,tortilla,muffin,cake,pastry,roti,chapati,brioche,loaf,donut,wrap"),
        (.meat, "chicken,beef,lamb,steak,mince,salmon,fish,shrimp,prawn,turkey,sausage,bacon,tuna,cod,ham,meat,mutton,goat,keema,tilapia,halibut,sea bass,burger,hot dog,kebab,meatball"),
        (.pantry, "rice,pasta,flour,sugar,salt,oil,olive oil,vinegar,spice,saffron,cumin,turmeric,cardamom,cinnamon,chili powder,masala,lentil,dal,daal,bean,chickpea,cereal,oat,granola,coffee,tea,chai,honey,jam,peanut butter,almond butter,nut,almond,cashew,pistachio,walnut,raisin,sauce,ketchup,mustard,mayo,mayonnaise,soy sauce,hot sauce,stock,chicken stock,chicken broth,broth,soup,noodle,cracker,chip,crisp,cookie,biscuit,chocolate,candy,snack,popcorn,juice,soda,water,seltzer,coconut milk,tomato paste,tomato sauce,canned tomato,tahini,hummus,black pepper,baking powder,baking soda,yeast,vanilla,maple syrup,syrup,quinoa,couscous,breadcrumb,olive,pickle,salsa,protein bar,granola bar,baby food,formula"),
        (.frozen, "frozen,ice cream,ice,pea,pizza,fries,waffle,popsicle,gelato,sorbet,edamame,dumpling,nugget,fish finger,fish stick"),
        (.household, "dishwasher,detergent,soap,dish soap,hand wash,shampoo,conditioner,toothpaste,toothbrush,paper towel,toilet paper,tissue,trash bag,bin bag,garbage bag,sponge,foil,cling film,plastic wrap,parchment,bleach,cleaner,laundry,napkin,diaper,wipe,battery,bulb,light bulb,candle,deodorant,razor,lotion,sunscreen,floss,mouthwash,cat food,cat litter,litter,pet food,dog food,vitamin,medicine"),
    ]
}

// MARK: - What was typed

/// One item as typed or said: "4 lemons", "2 lb chicken thighs", "avocados (ripe ones)".
/// A number at the start is kept as how many, and words in brackets at the end as a detail.
struct ShoppingEntry: Equatable {
    /// "Lemons".
    let name: String
    /// "4", "2 lb", "a dozen".
    let amount: String?
    /// "ripe ones".
    let detail: String?

    /// What the list shows in grey after the name: the amount, the detail, or both.
    var label: String? {
        let parts = [amount, detail].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What makes two entries the same item: the name's words in lower case with their plurals
    /// taken off, so "4 lemons", "Lemons" and "lemon" are one item.
    var key: String {
        name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { Self.stem(String($0)) }
            .joined(separator: " ")
    }

    init(_ text: String) {
        var rest = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var detail: String?
        if rest.hasSuffix(")"), let open = rest.lastIndex(of: "("), open > rest.startIndex {
            let inside = rest[rest.index(after: open)..<rest.index(before: rest.endIndex)].trimmingCharacters(in: .whitespaces)
            if !inside.isEmpty { detail = inside }
            rest = rest[..<open].trimmingCharacters(in: .whitespaces)
        }
        var words = rest.split(separator: " ").map(String.init)
        var amount: [String] = []
        if let first = words.first, words.count > 1 {
            let lower = first.lowercased()
            if let number = Self.number(lower) {
                amount = [number]
                words.removeFirst()
                if words.count > 1, ["x", "×"].contains(words[0].lowercased()) { words.removeFirst() }
            } else if ["a", "an"].contains(lower), words.count > 2, Self.units.contains(words[1].lowercased()) {
                amount = [lower]
                words.removeFirst()
            }
            // "2 lb beef", "a dozen eggs", "2 cans of tomatoes": the unit goes with the number,
            // unless it is all there is ("6 rolls").
            if !amount.isEmpty, words.count > 1, Self.units.contains(words[0].lowercased()) {
                amount.append(words.removeFirst().lowercased())
                if words.count > 1, words[0].lowercased() == "of" { words.removeFirst() }
            }
        }
        // "lemons x4".
        if amount.isEmpty, words.count > 1, let last = words.last?.lowercased(),
           let mark = last.first, mark == "x" || mark == "×", last.count > 1, last.dropFirst().allSatisfy(\.isNumber) {
            amount = [String(last.dropFirst())]
            words.removeLast()
        }
        let name = words.joined(separator: " ")
        self.name = name.prefix(1).uppercased() + name.dropFirst()
        self.amount = amount.isEmpty ? nil : amount.joined(separator: " ")
        self.detail = detail
    }

    /// Splits what was typed into items: commas and new lines add several at once.
    static func split(_ typed: String) -> [String] {
        typed.split(whereSeparator: { $0 == "," || $0.isNewline })
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    /// "4", "1.5", "1/2", or "2x" as "2"; nil for anything else, such as "7up".
    private static func number(_ word: String) -> String? {
        var digits = Substring(word)
        if digits.hasSuffix("x") || digits.hasSuffix("×") { digits = digits.dropLast() }
        guard let first = digits.first, first.isNumber, let last = digits.last, last.isNumber,
              digits.allSatisfy({ $0.isNumber || ".,/".contains($0) }) else { return nil }
        return String(digits)
    }

    private static let units: Set<String> = [
        "lb", "lbs", "kg", "g", "oz", "l", "ml", "pack", "packs", "packet", "packets", "bag", "bags", "bottle",
        "bottles", "can", "cans", "tin", "tins", "box", "boxes", "dozen", "bunch", "bunches", "jar", "jars",
        "carton", "cartons", "loaf", "loaves", "pint", "pints", "gallon", "gallons", "tub", "tubs", "punnet",
        "punnets", "head", "heads", "stick", "sticks", "slice", "slices", "piece", "pieces",
    ]

    /// A word with its plural taken off, only ever used to compare: "berries" and "berry" both
    /// become "berri".
    static func stem(_ word: String) -> String {
        var w = word
        if w.count > 4, w.hasSuffix("ies") {
            w = String(w.dropLast(3)) + "i"
        } else if w.count > 4, ["oes", "ches", "shes", "sses", "xes"].contains(where: w.hasSuffix) {
            w = String(w.dropLast(2))
        } else if w.count > 3, w.hasSuffix("s"), !w.hasSuffix("ss"), !w.hasSuffix("us") {
            w = String(w.dropLast())
        }
        if w.count > 3, w.hasSuffix("ie") {
            w = String(w.dropLast())
        } else if w.count > 3, w.hasSuffix("y"), let before = w.dropLast().last, !"aeiou".contains(before) {
            w = String(w.dropLast()) + "i"
        }
        return w
    }
}

// MARK: - The note

/// What the app keeps in a to-do's description, as readable text: "by=morgan; added=2026-12-24T18:03:00Z; n=3".
/// Items added by voice or in Home Assistant have none, and anything written there by hand is kept.
struct ShoppingNote: Equatable, Codable {
    /// Who added it, by their key in `HouseConfig.people`.
    var by: String?
    var added: Date?
    /// How many times it has been bought.
    var timesBought = 0
    /// When it was last ticked off in the app.
    var bought: Date?
    /// Set by a tick so that unticking can take it back: `boughtBefore` is what `bought` was.
    var canUntick = false
    var boughtBefore: Date?
    /// The aisle, when it was moved by hand.
    var aisle: ShoppingAisle?
    /// Parts the app did not write, kept as they are.
    var rest: [String] = []

    init(by: String? = nil, added: Date? = nil, timesBought: Int = 0, bought: Date? = nil, aisle: ShoppingAisle? = nil) {
        self.by = by
        self.added = added
        self.timesBought = timesBought
        self.bought = bought
        self.aisle = aisle
    }

    init(text: String?) {
        for part in (text ?? "").split(separator: ";") {
            let part = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { continue }
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let value = pair.count == 2 ? pair[1] : ""
            switch pair.count == 2 ? pair[0] : "" {
            case "by" where !value.isEmpty: by = value
            case "added": added = ISO8601DateFormatter.haDate(value)
            case "n": timesBought = max(0, Int(value) ?? 0)
            case "bought": bought = ISO8601DateFormatter.haDate(value)
            case "was":
                canUntick = true
                boughtBefore = ISO8601DateFormatter.haDate(value)
            case "aisle": aisle = ShoppingAisle(rawValue: value)
            default: rest.append(part)
            }
        }
    }

    var text: String {
        var parts: [String] = []
        if let by { parts.append("by=\(by)") }
        if let added { parts.append("added=\(Self.format(added))") }
        if timesBought > 0 { parts.append("n=\(timesBought)") }
        if let bought { parts.append("bought=\(Self.format(bought))") }
        if canUntick { parts.append("was=\(boughtBefore.map(Self.format) ?? "-")") }
        if let aisle { parts.append("aisle=\(aisle.rawValue)") }
        return (parts + rest).joined(separator: "; ")
    }

    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static func format(_ date: Date) -> String { formatter.string(from: date) }
}

// MARK: - An item

struct ShoppingItem: Identifiable, Equatable, Codable {
    /// Home Assistant's id for the to-do, or "local-…" for one added on this phone and not sent yet.
    var uid: String
    /// The to-do's name, as typed or said: "4 lemons".
    var summary: String
    /// Ticked off: bought.
    var isDone = false
    /// When Home Assistant saw it ticked.
    var completedAt: Date?
    var note = ShoppingNote()

    var id: String { uid }
    var entry: ShoppingEntry { ShoppingEntry(summary) }
    var name: String { entry.name }
    var key: String { entry.key }
    var aisle: ShoppingAisle { note.aisle ?? ShoppingAisle.guess(forKey: key) }
    /// Not sent to Home Assistant yet.
    var isLocal: Bool { uid.hasPrefix(Self.localPrefix) }
    /// When it was last bought: the app's tick, or Home Assistant's for one ticked by voice.
    var lastBought: Date? { note.bought ?? (isDone ? completedAt : nil) }

    static let localPrefix = "local-"

    init(uid: String, summary: String, isDone: Bool = false, completedAt: Date? = nil, note: ShoppingNote = ShoppingNote()) {
        self.uid = uid
        self.summary = summary
        self.isDone = isDone
        self.completedAt = completedAt
        self.note = note
    }

    /// One to-do as Home Assistant's `todo/item/subscribe` sends it.
    init?(json: [String: Any]) {
        guard let uid = json["uid"] as? String, let summary = json["summary"] as? String else { return nil }
        self.uid = uid
        self.summary = summary
        isDone = json["status"] as? String == "completed"
        completedAt = (json["completed"] as? String).flatMap(ISO8601DateFormatter.haDate)
        note = ShoppingNote(text: json["description"] as? String)
    }
}

// MARK: - Reading the list

/// What the screens show, worked out from the items.
enum ShoppingList {
    /// The most ticked-off items kept as history. A change to the list sends every item to each
    /// phone, which stays quick up to a few hundred items.
    static let historyLimit = 150
    /// A shop left unfinished is forgotten after this long.
    static let shopLasts: TimeInterval = 12 * 3600

    static func toGet(_ items: [ShoppingItem]) -> [ShoppingItem] { items.filter { !$0.isDone } }

    /// What is still to get, by aisle in the store's order. Aisles with nothing are left out.
    static func groups(_ items: [ShoppingItem]) -> [(aisle: ShoppingAisle, items: [ShoppingItem])] {
        let byAisle = Dictionary(grouping: toGet(items), by: \.aisle)
        return ShoppingAisle.allCases.compactMap { aisle in byAisle[aisle].map { (aisle, $0) } }
    }

    /// What has been bought and is not on the list now, one per name: the history behind Usuals
    /// and "Bought before".
    static func history(_ items: [ShoppingItem]) -> [ShoppingItem] {
        let wanted = Set(toGet(items).map(\.key))
        var seen = Set<String>()
        return items.filter { $0.isDone && !wanted.contains($0.key) }
            .sorted { ($0.note.timesBought, $0.lastBought ?? .distantPast) > ($1.note.timesBought, $1.lastBought ?? .distantPast) }
            .filter { seen.insert($0.key).inserted }
    }

    /// What is bought most, for the one-tap chips: at least twice, most often first. What was
    /// bought today is left out: nobody wants it again the same day, and it has its own place.
    static func usuals(_ items: [ShoppingItem], limit: Int = 6, now: Date = .now, calendar: Calendar = .current) -> [ShoppingItem] {
        Array(history(items).filter { item in
            item.note.timesBought >= 2 && item.lastBought.map { calendar.isDate($0, inSameDayAs: now) } != true
        }.prefix(limit))
    }

    /// "Bought before" for what has been typed so far: names that start with it first, then names
    /// with a word that starts with it, then names that contain it; most bought first within each.
    static func suggestions(for typed: String, in items: [ShoppingItem], limit: Int = 5) -> [ShoppingItem] {
        let typed = ShoppingEntry(typed).name.lowercased()
        guard !typed.isEmpty else { return [] }
        func rank(_ item: ShoppingItem) -> Int? {
            let name = item.name.lowercased()
            if name.hasPrefix(typed) { return 0 }
            if name.split(separator: " ").contains(where: { $0.hasPrefix(typed) }) { return 1 }
            return name.contains(typed) ? 2 : nil
        }
        // `history` is already most bought first: keep that order within a rank.
        let ranked = history(items).enumerated().compactMap { place, item in rank(item).map { (item: item, rank: $0, place: place) } }
        return Array(ranked.sorted { ($0.rank, $0.place) < ($1.rank, $1.place) }.map(\.item).prefix(limit))
    }

    /// What is in the cart: ticked off since the shop started.
    static func cart(_ items: [ShoppingItem], since start: Date) -> [ShoppingItem] {
        items.filter { $0.isDone && ($0.lastBought ?? .distantPast) >= start }
            .sorted { ($0.lastBought ?? .distantPast) < ($1.lastBought ?? .distantPast) }
    }

    /// What was ticked off today, for putting back.
    static func boughtToday(_ items: [ShoppingItem], now: Date = .now, calendar: Calendar = .current) -> [ShoppingItem] {
        items.filter { item in item.isDone && item.lastBought.map { calendar.isDate($0, inSameDayAs: now) } == true }
            .sorted { ($0.lastBought ?? .distantPast) < ($1.lastBought ?? .distantPast) }
    }

    /// What is still to get and was added today.
    static func addedToday(_ items: [ShoppingItem], now: Date = .now, calendar: Calendar = .current) -> [ShoppingItem] {
        toGet(items).filter { item in item.note.added.map { calendar.isDate($0, inSameDayAs: now) } == true }
    }

    /// "9 to get", "1 to get", "Nothing to get".
    static func countText(_ items: [ShoppingItem]) -> String {
        let count = toGet(items).count
        return count == 0 ? "Nothing to get" : "\(count) to get"
    }

    /// The Home card's two lines: "Lemons, Spinach, Avocados" and "and 6 more · 2 added today".
    static func cardLines(_ items: [ShoppingItem], now: Date = .now, calendar: Calendar = .current) -> (title: String, detail: String) {
        let wanted = toGet(items)
        guard !wanted.isEmpty else { return ("Nothing on the list", "Add what you need through the week") }
        let more = wanted.count - 3
        let today = addedToday(items, now: now, calendar: calendar).count
        var parts: [String] = []
        if more > 0 { parts.append("and \(more) more") }
        if today > 0 { parts.append("\(today) added today") }
        if parts.isEmpty { parts.append(wanted.count == 1 ? "1 item" : "\(wanted.count) items") }
        return (wanted.prefix(3).map(\.name).joined(separator: ", "), parts.joined(separator: " · "))
    }

    /// The list screen's second line: "Morgan added 2 today" when everything added today is one
    /// other person's, otherwise "3 added today"; nil when nothing was.
    static func addedLine(_ items: [ShoppingItem], me: String?, name: (String) -> String?,
                          now: Date = .now, calendar: Calendar = .current) -> String? {
        let today = addedToday(items, now: now, calendar: calendar)
        guard !today.isEmpty else { return nil }
        let people = Set(today.map(\.note.by))
        if people.count == 1, let by = today[0].note.by, by != me, let who = name(by) {
            return "\(who) added \(today.count) today"
        }
        return "\(today.count) added today"
    }

    /// The oldest history beyond `historyLimit`, to remove when a shop is finished.
    static func overflow(_ items: [ShoppingItem], limit: Int = historyLimit) -> [ShoppingItem] {
        let bought = items.filter(\.isDone).sorted { ($0.lastBought ?? .distantPast) > ($1.lastBought ?? .distantPast) }
        return Array(bought.dropFirst(limit))
    }
}

// MARK: - Changes

/// One change made on this phone, kept until Home Assistant has it. With no signal the changes wait
/// here, in order, and the list on screen is Home Assistant's last answer with them applied on top.
struct ShoppingChange: Codable, Equatable, Identifiable {
    enum Kind: Codable, Equatable {
        /// Put this on the list. Something bought before comes back rather than being added twice.
        case add(summary: String, by: String?)
        case tick
        case untick
        case remove
        case rename(String)
        case move(ShoppingAisle)
        /// Take it off the list without counting it as bought: not wanted next time after all, but
        /// kept in the history.
        case shelve
        /// Note when an item with no note (added by voice or in Home Assistant) was first seen.
        case stamp
    }

    var id = UUID()
    var kind: Kind
    /// The item's id when the change was made; nil for an `add`.
    var uid: String?
    /// The item's key, which finds it when the id has changed: an item added with no signal gets
    /// its real id only once Home Assistant has it.
    var key: String
    var date: Date
    /// Sent, and waiting to come back in Home Assistant's next answer. Never saved as true.
    var isSent = false

    init(_ kind: Kind, item: ShoppingItem? = nil, key: String? = nil, date: Date = .now) {
        self.kind = kind
        uid = item?.uid
        self.key = key ?? item?.key ?? ""
        self.date = date
    }
}

/// What to ask of Home Assistant's `todo` services for one change.
struct ShoppingCall: Equatable {
    /// "add_item", "update_item" or "remove_item".
    let service: String
    /// The new item's name for `add_item`; otherwise the to-do's id.
    let item: String
    /// `description` for `add_item`; `rename`, `status` and `description` for `update_item`.
    var fields: [String: String] = [:]

    /// The service's data. `remove_item` takes a list of ids.
    var data: [String: Any] {
        var data: [String: Any] = fields
        data["item"] = service == "remove_item" ? [item] as Any : item
        return data
    }
}

/// How changes apply. The same rule decides what the list on screen looks like before a change has
/// been sent and what is sent for it, so the two cannot disagree. Every change is safe to apply
/// twice, and one whose item has gone, or is already as wanted, does nothing: that is what settles
/// two phones changing the same item.
enum ShoppingSync {
    enum Effect: Equatable {
        case nothing
        case insert(ShoppingItem)
        case update(Int, ShoppingItem)
        case remove(Int)
    }

    static func effect(of change: ShoppingChange, on items: [ShoppingItem]) -> Effect {
        switch change.kind {
        case .add(let summary, let by):
            let entry = ShoppingEntry(summary)
            guard !entry.key.isEmpty else { return .nothing }
            guard let index = find(key: entry.key, in: items, done: false) else {
                let note = ShoppingNote(by: by, added: change.date)
                return .insert(ShoppingItem(uid: ShoppingItem.localPrefix + change.id.uuidString, summary: summary, note: note))
            }
            var item = items[index]
            if item.isDone {
                // Bought before: it comes back, with its history.
                item.isDone = false
                item.completedAt = nil
                item.summary = summary
                item.note.by = by
                item.note.added = change.date
                item.note.canUntick = false
                item.note.boughtBefore = nil
            } else if entry.label != nil, item.summary != summary {
                // Already on the list: only a new amount or detail changes it.
                item.summary = summary
            } else {
                return .nothing
            }
            return .update(index, item)
        case .tick:
            guard let index = find(change, in: items, done: false), !items[index].isDone else { return .nothing }
            var item = items[index]
            item.isDone = true
            item.completedAt = change.date
            item.note.boughtBefore = item.note.bought
            item.note.canUntick = true
            item.note.bought = change.date
            item.note.timesBought += 1
            return .update(index, item)
        case .untick:
            guard let index = find(change, in: items, done: true), items[index].isDone else { return .nothing }
            var item = items[index]
            item.isDone = false
            item.completedAt = nil
            if item.note.canUntick {
                item.note.timesBought = max(0, item.note.timesBought - 1)
                item.note.bought = item.note.boughtBefore
                item.note.boughtBefore = nil
                item.note.canUntick = false
            }
            return .update(index, item)
        case .remove:
            return find(change, in: items, done: nil).map { .remove($0) } ?? .nothing
        case .rename(let summary):
            guard let index = find(change, in: items, done: nil), !ShoppingEntry(summary).key.isEmpty,
                  items[index].summary != summary else { return .nothing }
            var item = items[index]
            item.summary = summary
            return .update(index, item)
        case .move(let aisle):
            guard let index = find(change, in: items, done: nil), items[index].aisle != aisle else { return .nothing }
            var item = items[index]
            item.note.aisle = aisle
            return .update(index, item)
        case .shelve:
            guard let index = find(change, in: items, done: false), !items[index].isDone else { return .nothing }
            var item = items[index]
            item.isDone = true
            item.completedAt = change.date
            return .update(index, item)
        case .stamp:
            guard let index = find(change, in: items, done: false), items[index].note.added == nil else { return .nothing }
            var item = items[index]
            item.note.added = change.date
            return .update(index, item)
        }
    }

    static func apply(_ change: ShoppingChange, to items: inout [ShoppingItem]) {
        switch effect(of: change, on: items) {
        case .nothing: break
        case .insert(let item): items.append(item)
        case .update(let index, let item): items[index] = item
        case .remove(let index): items.remove(at: index)
        }
    }

    /// The list to show: Home Assistant's last answer with the changes still waiting applied in order.
    static func replay(_ changes: [ShoppingChange], on server: [ShoppingItem]) -> [ShoppingItem] {
        var items = server
        for change in changes { apply(change, to: &items) }
        return items
    }

    /// What to send for a change, given the list as Home Assistant has it now; nil when there is
    /// nothing to send, because the item has gone or is already as the change wants it.
    static func call(for change: ShoppingChange, in server: [ShoppingItem]) -> ShoppingCall? {
        switch effect(of: change, on: server) {
        case .nothing:
            return nil
        case .insert(let item):
            return ShoppingCall(service: "add_item", item: item.summary, fields: ["description": item.note.text])
        case .remove(let index):
            return ShoppingCall(service: "remove_item", item: server[index].uid)
        case .update(let index, let new):
            let old = server[index]
            var fields: [String: String] = [:]
            if new.summary != old.summary { fields["rename"] = new.summary }
            if new.isDone != old.isDone { fields["status"] = new.isDone ? "completed" : "needs_action" }
            if new.note.text != old.note.text { fields["description"] = new.note.text }
            return fields.isEmpty ? nil : ShoppingCall(service: "update_item", item: old.uid, fields: fields)
        }
    }

    /// The item a change is about: by its id while that is known, otherwise by its key, taking the
    /// one in the state the change expects first (a tick looks for the one still to get).
    private static func find(_ change: ShoppingChange, in items: [ShoppingItem], done: Bool?) -> Int? {
        if let uid = change.uid, let index = items.firstIndex(where: { $0.uid == uid }) { return index }
        return find(key: change.key, in: items, done: done)
    }

    private static func find(key: String, in items: [ShoppingItem], done: Bool?) -> Int? {
        guard !key.isEmpty else { return nil }
        if let done, let index = items.firstIndex(where: { $0.key == key && $0.isDone == done }) { return index }
        return items.firstIndex { $0.key == key }
    }
}

// MARK: - The phone's copy

/// The list as this phone last had it, kept on the phone so it opens in a store with no signal:
/// Home Assistant's last answer, the changes not sent yet, and when the two were last in step.
/// It is the one thing of the house's the phone keeps a copy of.
struct ShoppingCopy: Codable, Equatable {
    /// The list's entity id, so a copy of one list is never shown as another.
    var entity: String
    var items: [ShoppingItem]
    var pending: [ShoppingChange]
    var syncedAt: Date?
}

// MARK: - Demo data

enum ShoppingDemo {
    /// Twelve things to get across the aisles, from both people, and a history of things bought before.
    static func items(now: Date = .now) -> [ShoppingItem] {
        let day: TimeInterval = 86_400
        var count = 0
        func item(_ summary: String, by: String, added: TimeInterval, bought: Int = 0) -> ShoppingItem {
            count += 1
            return ShoppingItem(uid: "demo-\(count)", summary: summary,
                                note: ShoppingNote(by: by, added: now.addingTimeInterval(-added), timesBought: bought,
                                                   bought: bought > 0 ? now.addingTimeInterval(-7 * day) : nil))
        }
        func past(_ summary: String, times: Int, ago days: Double) -> ShoppingItem {
            count += 1
            let date = now.addingTimeInterval(-days * day)
            return ShoppingItem(uid: "demo-\(count)", summary: summary, isDone: true, completedAt: date,
                                note: ShoppingNote(by: "robin", added: date.addingTimeInterval(-day), timesBought: times, bought: date))
        }
        return [
            item("4 lemons", by: "morgan", added: 3 * day, bought: 5),
            item("Spinach", by: "robin", added: 2 * day, bought: 8),
            item("Avocados (ripe ones)", by: "morgan", added: 2 * 3600),
            item("Milk", by: "robin", added: 4 * day, bought: 12),
            item("Eggs (a dozen)", by: "morgan", added: 3 * day, bought: 9),
            item("Greek yogurt", by: "morgan", added: 2 * day, bought: 4),
            item("Sourdough", by: "robin", added: day, bought: 6),
            item("Salmon", by: "robin", added: day, bought: 3),
            item("Basmati rice", by: "morgan", added: 3600),
            item("Olive oil", by: "robin", added: 5 * day, bought: 2),
            item("Peas", by: "robin", added: 2 * day, bought: 2),
            item("Dishwasher tablets", by: "robin", added: 4 * day, bought: 3),
            past("Bananas", times: 9, ago: 7),
            past("Coffee", times: 7, ago: 7),
            past("Butter", times: 5, ago: 14),
            past("Paper towels", times: 3, ago: 21),
            past("Chicken thighs", times: 3, ago: 14),
            past("Tomatoes", times: 2, ago: 7),
            past("Saffron", times: 1, ago: 73),
            past("Salt", times: 2, ago: 112),
        ]
    }

    /// What the other person adds a moment after the list opens.
    static let arrival = ShoppingChange.Kind.add(summary: "Saffron", by: "morgan")
}
