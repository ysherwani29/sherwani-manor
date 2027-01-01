import SwiftUI

// The shared shopping list: the card on Home, the list through the week, adding to it, and store
// mode with its Finish sheet. The list's rules are in `Model/Shopping.swift` and the syncing in
// `Services/ShoppingStore.swift`.

// MARK: - The card on Home

/// Home's Shopping card: the first three things to get, how many more, how many were added today,
/// and a plus that opens the list with the keyboard up. During a shop it shows the cart instead.
struct ShoppingCard: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router

    var body: some View {
        let shopping = store.shopping
        let lines = lines(shopping)
        VStack(alignment: .leading, spacing: 14) {
            Button { router.open(.shopping) } label: {
                SectionHeading(title: "Shopping", note: ShoppingList.countText(shopping.items), chevron: true)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint("Shows the shopping list")
            HStack(spacing: 12) {
                Button { router.open(.shopping) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(lines.title).font(Typeface.title).foregroundStyle(Palette.text).lineLimit(1)
                        Text(lines.detail).font(Typeface.detail).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the shopping list")
                Button { router.open(.shoppingAdd) } label: { Image(systemName: "plus") }
                    .buttonStyle(RoundButtonStyle())
                    .accessibilityLabel("Add to the shopping list")
            }
            .card(padding: EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 10))
        }
    }

    private func lines(_ shopping: ShoppingStore) -> (title: String, detail: String) {
        guard let start = shopping.shopStartedAt else { return ShoppingList.cardLines(shopping.items) }
        let cart = ShoppingList.cart(shopping.items, since: start).count
        return ("Shopping now", "\(cart) of \(cart + ShoppingList.toGet(shopping.items).count) in the cart")
    }
}

// MARK: - The screen

/// The shopping list, shown over the whole app: the list, with adding and store mode pushed on it.
/// It is a cover rather than a page of Home so that it stays up when the connection drops and the
/// not-connected screen takes the tabs' place behind it, as happens in a store.
struct ShoppingScreen: View {
    enum Route: Hashable { case add, shop }

    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var path: [Route] = []
    /// What this phone had seen before the list opened: anything another person added since is New.
    @State private var newSince: Date?
    @State private var isOpen = false

    var body: some View {
        NavigationStack(path: $path) {
            ShoppingListView(path: $path, newSince: newSince)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .add: ShoppingAddView()
                    case .shop: ShoppingShopView(path: $path, newSince: newSince)
                    }
                }
        }
        .onAppear {
            guard !isOpen else { return }
            isOpen = true
            newSince = store.shopping.seenAt
            // A shop under way opens straight back at the store.
            if store.shopping.isShopping { path = [.shop] }
            openAddIfAsked()
        }
        // A link asked to add while the list was already open.
        .onChange(of: router.shoppingOpensAdd) { openAddIfAsked() }
        .onDisappear { store.shopping.markSeen() }
        .task { await store.shopping.demoArrival() }
    }

    private func openAddIfAsked() {
        guard router.shoppingOpensAdd else { return }
        router.shoppingOpensAdd = false
        if path.last != .add { path.append(.add) }
    }
}

// MARK: - The list through the week

private struct ShoppingListView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Binding var path: [ShoppingScreen.Route]
    let newSince: Date?

    var body: some View {
        let shopping = store.shopping
        let items = shopping.items
        let groups = ShoppingList.groups(items)
        let usuals = ShoppingList.usuals(items)
        let bought = ShoppingList.boughtToday(items)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ShoppingSignalNote()
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ShoppingList.countText(items)).font(Typeface.section).foregroundStyle(Palette.text)
                        if let line = ShoppingList.addedLine(items, me: shopping.me, name: ShoppingText.name) {
                            Text(line).font(Typeface.detail).foregroundStyle(Palette.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        if !shopping.isShopping { shopping.startShopping() }
                        path.append(.shop)
                    } label: {
                        Label(shopping.isShopping ? "Back to the shop" : "Start shopping", systemImage: "cart")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Palette.background)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .background(Palette.text, in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(groups.isEmpty && !shopping.isShopping)
                    .opacity(groups.isEmpty && !shopping.isShopping ? 0.4 : 1)
                }
                .padding(.top, 6)
                Button { path.append(.add) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "plus").font(.system(size: 14, weight: .semibold))
                        Text("Add an item").font(.system(size: 15))
                        Spacer()
                    }
                    .foregroundStyle(Palette.placeholder)
                    .frame(minHeight: 48)
                    .card()
                }
                .buttonStyle(.plain)
                if !usuals.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Text("Usuals").font(Typeface.detail).foregroundStyle(Palette.secondary)
                            ForEach(usuals) { item in
                                ChipButton(title: item.name, systemImage: "plus", isOn: false) {
                                    withAnimation(.snappy) { shopping.addAgain(item) }
                                }
                                .accessibilityLabel("Add \(item.name)")
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                if groups.isEmpty {
                    VStack(spacing: 6) {
                        Text("Nothing on the list").font(Typeface.title).foregroundStyle(Palette.text)
                        Text("Add what you need through the week. It shows on both phones as you add it.")
                            .font(Typeface.detail).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
                    }
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                }
                ForEach(groups, id: \.aisle) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(title: group.aisle.name, small: true)
                        CardRows {
                            ForEach(group.items) { item in
                                ShoppingRow(item: item, isNew: ShoppingText.isNew(item, since: newSince, me: shopping.me))
                            }
                        }
                    }
                }
                if !bought.isEmpty {
                    SectionHeading(title: "Bought today · tap to put back", small: true)
                    FlowLayout(spacing: 8) {
                        ForEach(bought) { item in ShoppingBoughtChip(item: item) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Shopping")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { router.showsShopping = false } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Close")
            }
        }
    }
}

/// One thing to get: a circle to tick, its name with the amount in grey, New when another person
/// added it since this phone last looked, and who added it. Tapping ticks it off; holding it offers
/// rename, move and remove.
private struct ShoppingRow: View {
    @Environment(HomeStore.self) private var store
    let item: ShoppingItem
    var isNew = false
    /// The taller row of store mode, each in its own outline.
    var big = false
    @State private var isRenaming = false
    @State private var newName = ""

    var body: some View {
        let entry = item.entry
        let who = item.note.by.flatMap(ShoppingText.name)
        Button {
            withAnimation(.snappy) { store.shopping.toggle(item) }
        } label: {
            HStack(spacing: 12) {
                Circle()
                    .strokeBorder(Palette.placeholder, lineWidth: 1.5)
                    .frame(width: big ? 28 : 24, height: big ? 28 : 24)
                (Text(entry.name).font(.system(size: big ? 17 : 15, weight: .semibold)).foregroundStyle(Palette.text)
                 + Text(entry.label.map { "  \($0)" } ?? "").font(Typeface.detail).foregroundStyle(Palette.secondary))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isNew {
                    Text("New")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.background)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Palette.text, in: .capsule)
                }
                if let who {
                    Text(Avatar.initials(who))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Palette.control)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().strokeBorder(Palette.dimBorder, lineWidth: 1))
                }
            }
            .frame(minHeight: big ? 56 : 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(BigRowOutline(isOn: big))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([entry.name, entry.label, isNew ? "new" : nil, who.map { "added by \($0)" }]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Ticks it off")
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button {
                newName = item.summary
                isRenaming = true
            } label: { Label("Rename", systemImage: "pencil") }
            Menu {
                ForEach(ShoppingAisle.allCases) { aisle in
                    Button {
                        withAnimation(.snappy) { store.shopping.move(item, to: aisle) }
                    } label: {
                        if aisle == item.aisle { Label(aisle.name, systemImage: "checkmark") } else { Text(aisle.name) }
                    }
                }
            } label: { Label("Move to", systemImage: "arrow.up.arrow.down") }
            Button(role: .destructive) {
                withAnimation(.snappy) { store.shopping.remove(item) }
            } label: { Label("Remove", systemImage: "trash") }
        }
        .alert("Rename", isPresented: $isRenaming) {
            TextField("Name", text: $newName)
            Button("Save") { store.shopping.rename(item, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A number at the start is kept as how many.")
        }
    }
}

private struct BigRowOutline: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.card() } else { content }
    }
}

/// Something ticked off, struck through in a capsule: tapping puts it back. Its outline is dashed
/// while the tick has not reached Home Assistant yet.
private struct ShoppingBoughtChip: View {
    @Environment(HomeStore.self) private var store
    let item: ShoppingItem

    var body: some View {
        let waiting = store.shopping.isWaiting(item)
        Button {
            withAnimation(.snappy) { store.shopping.toggle(item) }
        } label: {
            Text(item.name)
                .font(.system(size: 14, weight: .semibold))
                .strikethrough()
                .foregroundStyle(Palette.placeholder)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .overlay(Capsule().strokeBorder(Palette.border, style: StrokeStyle(lineWidth: 1, dash: waiting ? [4, 3] : [])))
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(waiting ? "\(item.name), ticked off, not sent yet" : "\(item.name), ticked off")
        .accessibilityHint("Puts it back on the list")
    }
}

/// Says so when the list is not in step with Home Assistant: changes are kept and sent later. It
/// waits a few seconds first, so the moment of reconnecting each time the app opens does not flash it.
private struct ShoppingSignalNote: View {
    @Environment(HomeStore.self) private var store
    @State private var hasWaited = false

    var body: some View {
        let shopping = store.shopping
        Group {
            if !shopping.isLive, hasWaited || store.connection == .unreachable {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "wifi.slash")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Palette.warning)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No signal").font(Typeface.title).foregroundStyle(Palette.text)
                        Text(text(shopping)).font(Typeface.detail).lineSpacing(2).foregroundStyle(Palette.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 12)
                .card(border: Palette.dimBorder)
                .accessibilityElement(children: .combine)
            }
        }
        .task(id: shopping.isLive) {
            hasWaited = false
            guard !shopping.isLive else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { hasWaited = true }
        }
        .animation(.smooth, value: hasWaited)
    }

    private func text(_ shopping: ShoppingStore) -> String {
        let waiting = shopping.waitingCount
        if waiting > 0 {
            return "Keep going. Your \(waiting == 1 ? "change is" : "\(waiting) changes are") kept on this \(UIDevice.spokenName) and sent when the signal is back."
        }
        let asOf = shopping.syncedAt.map { " This is the list \(ShoppingText.asOf($0))." } ?? ""
        return "Keep going.\(asOf) What you change is kept on this \(UIDevice.spokenName) and sent when the signal is back."
    }
}

// MARK: - Adding

/// Adding to the list. Return adds what is typed and keeps the keyboard up for the next one; things
/// bought before are offered as you type.
private struct ShoppingAddView: View {
    @Environment(HomeStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    /// What the last add did, said under the field.
    @State private var said: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        let shopping = store.shopping
        let typed = text.trimmingCharacters(in: .whitespaces)
        let suggestions = ShoppingList.suggestions(for: typed, in: shopping.items)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    TextField("", text: $text, prompt: Text("Add an item").foregroundStyle(Palette.placeholder))
                        .font(.system(size: 17))
                        .foregroundStyle(Palette.text)
                        .focused($isTyping)
                        .submitLabel(.done)
                        .autocorrectionDisabled(false)
                        .onSubmit {
                            addTyped()
                            isTyping = true
                        }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(Palette.placeholder)
                            .accessibilityLabel("Clear")
                    }
                }
                .frame(minHeight: 52)
                .card()
                .padding(.top, 6)
                if let said {
                    Text(said).font(Typeface.detail).foregroundStyle(Palette.secondary)
                }
                if !suggestions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(title: "Bought before", small: true)
                        CardRows {
                            ForEach(suggestions) { item in
                                Button {
                                    shopping.addAgain(item)
                                    added(item.name)
                                } label: {
                                    InfoRow(systemImage: "clock.arrow.circlepath", title: item.name, subtitle: subtitle(item))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                if !typed.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(title: suggestions.isEmpty ? "Add as typed" : "Or add as typed", small: true)
                        CardRows {
                            Button { addTyped() } label: {
                                InfoRow(systemImage: "plus", title: "“\(typed)”", subtitle: typedSubtitle(typed, in: shopping.items))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Text("Return adds it and keeps the keyboard up for the next one. A number is kept as how many: “4 lemons”. Commas add several at once: “milk, eggs, bread”.")
                    .font(Typeface.footnote)
                    .lineSpacing(2)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Add")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
            }
        }
        .onAppear { isTyping = true }
    }

    private func addTyped() {
        let parts = ShoppingEntry.split(text)
        guard !parts.isEmpty else { return }
        let new = store.shopping.add(text)
        let names = parts.map { ShoppingEntry($0).name }
        if parts.count == 1 {
            said = new == 1 ? "Added \(names[0])." : "\(names[0]) is already on the list."
        } else {
            said = new == parts.count ? "Added \(parts.count) items." : "Added \(new) of \(parts.count); the rest were already on the list."
        }
        text = ""
    }

    private func added(_ name: String) {
        said = "Added \(name)."
        text = ""
    }

    private func subtitle(_ item: ShoppingItem) -> String {
        guard let bought = item.lastBought else { return item.aisle.name }
        return "\(item.aisle.name) · last bought \(bought.formatted(.dateTime.month(.abbreviated).day()))"
    }

    /// Where a typed item will go, for a single one.
    private func typedSubtitle(_ typed: String, in items: [ShoppingItem]) -> String {
        let parts = ShoppingEntry.split(typed)
        guard parts.count == 1 else { return "Adds \(parts.count) items" }
        let key = ShoppingEntry(parts[0]).key
        if ShoppingList.toGet(items).contains(where: { $0.key == key }) { return "Already on the list" }
        if let before = items.first(where: { $0.key == key }) { return "Goes under \(before.aisle.name)" }
        let aisle = ShoppingAisle.guess(forKey: key)
        return aisle == .other ? "Goes under Other until you move it" : "Goes under \(aisle.name)"
    }
}

// MARK: - At the store

/// Store mode: what is left to get in large rows by aisle, what is in the cart below, and the
/// screen kept on. Ticks work with no signal and are sent when it is back.
private struct ShoppingShopView: View {
    @Environment(HomeStore.self) private var store
    @Binding var path: [ShoppingScreen.Route]
    let newSince: Date?
    @State private var isFinishing = false

    var body: some View {
        let shopping = store.shopping
        let items = shopping.items
        let start = shopping.shopStartedAt ?? .now
        let groups = ShoppingList.groups(items)
        let cart = ShoppingList.cart(items, since: start)
        let total = cart.count + ShoppingList.toGet(items).count
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(cart.count) of \(total) in the cart").font(Typeface.section).foregroundStyle(Palette.text)
                        Spacer(minLength: 8)
                        Text("Screen stays on").font(Typeface.detail).foregroundStyle(Palette.secondary)
                    }
                    LevelBar(fraction: total == 0 ? 0 : Double(cart.count) / Double(total))
                }
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
                ShoppingSignalNote()
                if let newcomer = newcomer(items, since: start, me: shopping.me), let who = newcomer.note.by.flatMap(ShoppingText.name),
                   let added = newcomer.note.added {
                    HStack(spacing: 8) {
                        Text(Avatar.initials(who))
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Palette.control)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Palette.dimBorder, lineWidth: 1))
                        Text("\(who) added \(newcomer.name) · \(added.formatted(.relative(presentation: .named)))")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .overlay(Capsule().strokeBorder(Palette.border, lineWidth: 1))
                    .accessibilityElement(children: .combine)
                }
                ForEach(groups, id: \.aisle) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        SectionHeading(title: group.aisle.name, small: true)
                        ForEach(group.items) { item in
                            ShoppingRow(item: item, isNew: ShoppingText.isNew(item, since: max(start, newSince ?? start), me: shopping.me),
                                        big: true)
                        }
                    }
                }
                if groups.isEmpty {
                    Text(cart.isEmpty ? "Nothing on the list." : "Everything is in the cart.")
                        .font(Typeface.title)
                        .foregroundStyle(Palette.text)
                        .padding(.vertical, 12)
                }
                if !cart.isEmpty {
                    SectionHeading(title: cart.contains(where: shopping.isWaiting) ? "In the cart · dashed ones not sent yet"
                                                                                   : "In the cart · tap to put back", small: true)
                    FlowLayout(spacing: 8) {
                        ForEach(cart) { item in ShoppingBoughtChip(item: item) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 20)
            .readableWidth()
        }
        .safeAreaInset(edge: .bottom) {
            Button("Finish shopping") { isFinishing = true }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .readableWidth()
                .background(Palette.background)
        }
        .screenBackground()
        .navigationTitle("At the store")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { path.append(.add) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add an item")
            }
        }
        .sheet(isPresented: $isFinishing) {
            ShoppingFinishSheet(inCart: cart.count, left: groups.flatMap(\.items)) { keeping in
                isFinishing = false
                withAnimation(.snappy) { shopping.finishShopping(keeping: keeping) }
                path = []
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(Palette.background)
        }
        // The phone stays awake in the store, and only there.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /// The newest thing another person added during the shop, in the last ten minutes.
    private func newcomer(_ items: [ShoppingItem], since start: Date, me: String?) -> ShoppingItem? {
        let cutoff = max(start, Date.now.addingTimeInterval(-600))
        return ShoppingList.toGet(items)
            .filter { $0.note.by != nil && $0.note.by != me && ($0.note.added ?? .distantPast) > cutoff }
            .max { ($0.note.added ?? .distantPast) < ($1.note.added ?? .distantPast) }
    }
}

/// Finishing the shop: how much is in the cart, and for each thing not ticked, whether to keep it
/// for next time.
private struct ShoppingFinishSheet: View {
    let inCart: Int
    let left: [ShoppingItem]
    let finish: (Set<String>) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var keeping: Set<String>

    init(inCart: Int, left: [ShoppingItem], finish: @escaping (Set<String>) -> Void) {
        self.inCart = inCart
        self.left = left
        self.finish = finish
        _keeping = State(initialValue: Set(left.map(\.uid)))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("\(inCart) of \(inCart + left.count) in the cart.")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .padding(.top, 28)
                Text(question)
                    .font(.system(size: 15))
                    .foregroundStyle(Palette.secondary)
                if !left.isEmpty {
                    CardRows {
                        ForEach(left) { item in
                            Toggle(isOn: Binding(get: { keeping.contains(item.uid) }, set: { isOn in
                                if isOn { keeping.insert(item.uid) } else { keeping.remove(item.uid) }
                            })) {
                                Text(item.name).font(Typeface.title).foregroundStyle(Palette.text)
                            }
                            .toggleStyle(OutlineToggleStyle())
                            .frame(minHeight: 52)
                            .accessibilityLabel("Keep \(item.name) on the list")
                        }
                    }
                }
                Text(inCart == 0 ? "Nothing was ticked, so nothing is counted as bought."
                                 : "What you bought leaves the list and stays in Usuals, ready to add again.")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .scrollBounceBehavior(.basedOnSize)
        // Under the list rather than at its end, so they are in reach however much was not ticked.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                Button("Finish") { finish(keeping) }
                    .buttonStyle(PrimaryButtonStyle())
                Button("Keep shopping") { dismiss() }
                    .buttonStyle(OutlineButtonStyle(minHeight: 48))
            }
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(Palette.background)
        }
    }

    private var question: String {
        switch left.count {
        case 0: "Everything on the list is ticked."
        case 1: "1 thing wasn't ticked. Keep it for next time?"
        default: "\(left.count) things weren't ticked. Keep them for next time?"
        }
    }
}

// MARK: - Small parts

enum ShoppingText {
    /// A person's name from their key ("morgan" → "Morgan").
    static func name(_ key: String) -> String? {
        HouseConfig.people.first { $0.key == key }?.name
    }

    /// True for something another person added since this phone last showed the list.
    static func isNew(_ item: ShoppingItem, since: Date?, me: String?) -> Bool {
        guard let since, let added = item.note.added, added > since else { return false }
        return item.note.by != me
    }

    /// "as it was at 4:12 PM", or "as it was on Dec 22" for another day.
    static func asOf(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now)
            ? "as it was at \(date.formatted(date: .omitted, time: .shortened))"
            : "as it was on \(date.formatted(.dateTime.month(.abbreviated).day()))"
    }
}
