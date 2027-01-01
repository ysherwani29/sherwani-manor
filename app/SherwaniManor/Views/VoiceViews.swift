import SwiftUI

/// The panel that comes up over the current screen when you talk to the house (the voice design
/// canvas, boards 2 to 7): your words as you say them, then the reply with the thing it changed
/// underneath, or the card you would have gone to. Unlock and Turn Off bring up Face ID through the
/// app's own buttons. On the iPhone Duo's cover it takes the whole screen; half open on a table, the
/// reply sits above the fold and a large microphone below it (boards 10 and 11).
struct VoicePanel: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(VoiceSession.self) private var voice
    @Environment(\.screenLayout) private var layout

    var body: some View {
        @Bindable var voice = voice
        NavigationStack {
            Group {
                if layout == .table {
                    FoldSplit(axis: .vertical) {
                        ScrollView { content.padding(20) }
                    } second: {
                        controls(large: true).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        ScrollView { content.padding(.horizontal, 20).padding(.top, 8) }
                            .scrollBounceBehavior(.basedOnSize)
                        controls(large: false).padding(.bottom, 12)
                    }
                }
            }
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { voice.showsTyping = true } label: { Image(systemName: "keyboard") }
                        .accessibilityLabel("Type instead")
                }
                ToolbarItem(placement: .principal) { roomLabel }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { voice.close() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Close")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $voice.showsTyping) { AskHouseView() }
        }
        .onAppear { voice.isOnTable = layout == .table }
        .onChange(of: voice.phase) { _, phase in follow(phase) }
    }

    // MARK: What it says

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch voice.phase {
            case .idle:
                prompt("Tap the microphone and talk.")
            case .preparing:
                prompt(voice.listener.isPreparing ? "Getting speech recognition ready. This happens once." : "Listening…")
            case .listening:
                if voice.listener.words.isEmpty {
                    prompt("Listening…")
                } else {
                    Text(voice.listener.words)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Palette.text)
                        .contentTransition(.opacity)
                        .animation(.smooth, value: voice.listener.words)
                }
            case .thinking(let said):
                said_(said)
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Asking the house…").font(Typeface.detail).foregroundStyle(Palette.secondary)
                }
            case .replied(let said, let reply):
                said_(said)
                VoiceReplyView(reply: reply)
            case .failed(let said, let message):
                if let said { said_(said) }
                Text(message).font(.system(size: 22, weight: .semibold)).foregroundStyle(Palette.text)
                examples
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func prompt(_ text: String) -> some View {
        Text(text).font(.system(size: 26, weight: .semibold)).foregroundStyle(Palette.secondary)
    }

    /// What you said, in quotes above the reply.
    private func said_(_ text: String) -> some View {
        Text("“\(text)”").font(Typeface.detail).foregroundStyle(Palette.secondary).lineLimit(3)
    }

    /// What it can do, when it couldn't.
    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try").font(Typeface.footnote).foregroundStyle(Palette.secondary)
            FlowChips(items: ["Close the blinds", "Who's home?", "Is the front door locked?", "Arm the alarm"]) { sentence in
                Task { await voice.send(sentence) }
            }
        }
    }

    /// "Office · you're here": the room "close the blinds" means.
    @ViewBuilder private var roomLabel: some View {
        if let room = store.voiceRoom {
            Text("\(room.name) · you're here")
                .font(Typeface.footnote)
                .foregroundStyle(Palette.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .overlay(Capsule().strokeBorder(Palette.border, lineWidth: 1))
        }
    }

    // MARK: The microphone

    private func controls(large: Bool) -> some View {
        let listening = voice.phase == .listening || voice.phase == .preparing
        let size: CGFloat = large ? 104 : 72
        return VStack(spacing: 10) {
            if listening { LevelBars(level: voice.listener.level).frame(height: 28) }
            Button {
                Task {
                    if listening { await voice.finishListening() } else { await voice.listen() }
                }
            } label: {
                Image(systemName: listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: large ? 38 : 26, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .frame(width: size, height: size)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(listening ? "Send" : "Talk")
            .disabled(isThinking)
        }
    }

    private var isThinking: Bool {
        if case .thinking = voice.phase { return true }
        return false
    }

    /// A reply that sends you somewhere: the camera opens at once.
    private func follow(_ phase: VoiceSession.Phase) {
        guard case .replied(_, let reply) = phase, reply.action == .frontCamera else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            voice.close()
            router.open(.frontCamera)
        }
    }
}

/// The reply: one short sentence, then what it changed or the card you would have gone to, and
/// the next likely steps.
struct VoiceReplyView: View {
    @Environment(HomeStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(VoiceSession.self) private var voice
    let reply: VoiceReply

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let model = reply.answeredBy {
                // A language model's answer can run to a paragraph or a list, so it is set as text to
                // read, and says who answered: these words left the house.
                Text(reply.styledText)
                    .font(.system(size: 19))
                    .foregroundStyle(Palette.text)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Answered by \(model), not the house", systemImage: "sparkles")
                    .font(Typeface.footnote)
                    .foregroundStyle(Palette.secondary)
            } else {
                Text(reply.text)
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(reply.action?.isProtected == true ? Palette.warning : Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action
            if reply.canUndo {
                Button { voice.undo() } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity)
                }
                .buttonStyle(OutlineButtonStyle())
            }
            card
            if !reply.choices.isEmpty {
                FlowChips(items: reply.choices.map(\.label)) { label in
                    if let choice = reply.choices.first(where: { $0.label == label }) {
                        Task { await voice.send(choice.say) }
                    }
                }
            }
            if !nextSteps.isEmpty {
                FlowChips(items: nextSteps) { sentence in Task { await voice.send(sentence) } }
            }
            if reply.notUnderstood {
                FlowChips(items: ["Close the blinds", "Who's home?", "Is the front door locked?"]) { sentence in
                    Task { await voice.send(sentence) }
                }
            }
        }
    }

    /// What only the app can finish. Unlocking uses the Front Door row's own Unlock button, the same
    /// one as on Security; turning the alarm off goes to Security, which asks for Face ID or the code.
    @ViewBuilder private var action: some View {
        switch reply.action {
        case .unlockFrontDoor:
            FrontDoorRow()
        case .alarmOff:
            Button {
                voice.close()
                router.run(.disarm)
            } label: {
                Label("Turn Off", systemImage: Biometry.current.systemImage).frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
        case .armHome, .armAway:
            Button {
                voice.close()
                router.run(.arm(reply.action == .armAway ? .away : .home))
            } label: {
                Label("Arm from the app", systemImage: "checkmark.shield").frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
        case .frontCamera, nil:
            EmptyView()
        }
    }

    @ViewBuilder private var card: some View {
        switch reply.card {
        case .frontDoor where reply.action != .unlockFrontDoor:
            FrontDoorRow()
        case .people:
            CardRows { ForEach(HouseConfig.people) { PersonRow(person: $0) } }
        case .shades:
            ForEach(shadeRooms, id: \.self) { room in
                RoomShadesSection(roomId: room, heading: HouseLayout.room(id: room)?.0.name ?? "Shades")
            }
        case .houseCheck:
            CardRows {
                if store.isFrontDoorOpen == true {
                    InfoRow(systemImage: "door.left.hand.open", title: "Front door") { Text("Open").foregroundStyle(Palette.warning) }
                }
                ForEach(store.openAlarmZones.filter { $0.entityId != HouseConfig.alarmFrontDoor }, id: \.entityId) { zone in
                    InfoRow(systemImage: "window.casement", title: zone.name) { Text("Open").foregroundStyle(Palette.warning) }
                }
                InfoRow(systemImage: store.frontDoorLock.systemImage, title: "Front door lock") {
                    Text(store.isFrontDoorLocked ? "Locked" : "Unlocked").foregroundStyle(Palette.secondary)
                }
            }
        case .pets:
            PetsCard()
        case .climate:
            CardRows { ForEach(climateUnits) { ClimateRow(unit: $0) } }
            Button {
                voice.close()
                router.open(.climate)
            } label: {
                Label("Show Climate", systemImage: "thermometer.medium").frame(maxWidth: .infinity)
            }
            .buttonStyle(OutlineButtonStyle())
        default:
            EmptyView()
        }
    }

    /// The rooms whose blinds the reply is about.
    private var shadeRooms: [String] {
        if let room = reply.room { return [room] }
        let rooms = reply.changed.compactMap { target in HouseConfig.shades.first { $0.id == target.id }?.room }
        var seen = Set<String>()
        return rooms.filter { seen.insert($0).inserted }
    }

    /// The climate units the reply is about: the ones it changed, or its room's.
    private var climateUnits: [ClimateUnit] {
        let changed = reply.changed.compactMap { ActivityFeed.climateUnit($0.id) }
        return changed.isEmpty ? reply.room.flatMap(store.climateUnit(in:)).map { [$0] } ?? [] : changed
    }

    private var nextSteps: [String] {
        switch reply.card {
        case .frontDoor where reply.action == nil:
            return ["Show the front door"]
        case .houseCheck where reply.action == nil:
            return ["Arm the alarm"]
        default:
            return []
        }
    }
}

/// Chips that wrap onto more lines.
struct FlowChips: View {
    let items: [String]
    let action: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                ChipButton(title: item, isOn: false) { action(item) }
            }
        }
    }
}

/// Lays its views out left to right, wrapping onto new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

/// Five bars that rise and fall with the microphone's level.
struct LevelBars: View {
    let level: Float
    private let shape: [CGFloat] = [0.45, 0.8, 1, 0.7, 0.4]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(shape.indices, id: \.self) { index in
                Capsule()
                    .fill(Palette.text)
                    .frame(width: 5, height: max(5, 28 * shape[index] * CGFloat(level)))
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }
}

/// Ask the house (board 8): typing instead of talking, and what was asked while the app has been
/// open. Nothing is kept after the app closes.
struct AskHouseView: View {
    @Environment(VoiceSession.self) private var voice
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    TextField("Ask the house", text: $text)
                        .font(Typeface.title)
                        .foregroundStyle(Palette.text)
                        .focused($focused)
                        .submitLabel(.send)
                        .onSubmit(send)
                    Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)) }
                        .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityLabel("Send")
                }
                .frame(minHeight: 52)
                .card()

                if case .replied(_, let reply) = voice.phase {
                    VoiceReplyView(reply: reply)
                } else if case .thinking = voice.phase {
                    ProgressView()
                } else if case .failed(_, let message) = voice.phase {
                    Text(message).font(Typeface.title).foregroundStyle(Palette.text)
                }

                if voice.history.count > 1 || (voice.history.count == 1 && !isShowingNewest) {
                    SectionHeading(title: "Asked while the app was open", small: true)
                    CardRows {
                        ForEach(voice.history.dropFirst(isShowingNewest ? 1 : 0)) { exchange in
                            Button { Task { await voice.send(exchange.said, typed: true) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exchange.said).font(Typeface.title).foregroundStyle(Palette.text)
                                    Text("\(shortTime(exchange.date)) · \(exchange.reply?.text ?? "No answer")")
                                        .font(Typeface.detail).foregroundStyle(Palette.secondary).lineLimit(2)
                                }
                                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .screenBackground()
        .navigationTitle("Ask the House")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            voice.listener.cancel()
            focused = true
        }
    }

    private var isShowingNewest: Bool {
        switch voice.phase {
        case .replied, .thinking: true
        default: false
        }
    }

    private func send() {
        let sentence = text
        text = ""
        Task { await voice.send(sentence, typed: true) }
    }
}

/// Settings › Voice (board 9).
struct VoiceSettingsView: View {
    @Environment(HomeStore.self) private var store
    @AppStorage(Preference.voiceSpeaking) private var speaking = VoiceSpeaking.auto.rawValue
    @AppStorage(Preference.voicePipeline) private var pipeline = ""
    @State private var pipelines: [AssistPipeline] = []
    @State private var preferred: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SectionHeading(title: "Spoken Replies", small: true).padding(.top, -8)
                SegmentedChoice(options: VoiceSpeaking.allCases.map { ($0.title, $0.rawValue) }, selection: $speaking)
                footnote("Auto speaks when you start hands-free (the Action button, a control or Siri), with headphones in, or with the iPhone Duo half open on a table. Quiet when you tap the microphone and can see the screen.")

                SectionHeading(title: "Assistant", small: true)
                CardRows {
                    if pipelines.isEmpty {
                        ValueRow(key: "Assist", value: store.canSendCommands ? "Loading" : "Not connected")
                    }
                    ForEach(pipelines) { item in
                        Button {
                            pipeline = item.id == preferred ? "" : item.id
                            if !store.isDemo { VoiceFallback.agent = item.fallbackAgent }
                        } label: {
                            InfoRow(systemImage: item.usesModel ? "sparkles" : "bubble.left.and.text.bubble.right",
                                    title: item.name, subtitle: subtitle(item)) {
                                if item.id == chosen?.id { Image(systemName: "checkmark").foregroundStyle(Palette.text) }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                footnote(assistantNote)

                SectionHeading(title: "This Room", small: true)
                CardRows {
                    ValueRow(key: "“Close the blinds” means", value: store.voiceRoom?.name ?? "Asks which")
                }
                footnote("With no room said, it uses the room you are in, from who's home.")

                SectionHeading(title: "Always Asks First", small: true)
                CardRows {
                    ValueRow(key: "Unlocking the front door", value: Biometry.current.name ?? "Passcode")
                    ValueRow(key: "Turning the alarm off", value: "\(Biometry.current.name ?? "Passcode") or code")
                }
                footnote("Voice never does these by itself. A Voice speaker says to use the app.")

                SectionHeading(title: "Hands-Free", small: true)
                CardRows {
                    ValueRow(key: "Action Button", value: "Talk to the House")
                    ValueRow(key: "Lock Screen & Control Center", value: "Talk to the House")
                    ValueRow(key: "Siri", value: "“Is the front door locked?”")
                }
                footnote("Choose Talk to the House in Settings › Action Button › Controls, or add it to the Lock Screen or Control Center. The app opens listening once the phone is unlocked. Siri also answers “Who's home in Sherwani Manor?” and “Ask Sherwani Manor”.")

                SectionHeading(title: "Speakers", small: true)
                CardRows {
                    if store.voiceSpeakers.isEmpty {
                        InfoRow(systemImage: "homepod", title: "No Voice speakers yet")
                    }
                    ForEach(store.voiceSpeakers, id: \.entityId) { speaker in
                        InfoRow(systemImage: "homepod", title: speaker.attributes["friendly_name"] as? String ?? speaker.entityId) {
                            Text(speakerState(speaker.state)).font(Typeface.detail).foregroundStyle(Palette.secondary)
                        }
                    }
                }
                footnote("Home Assistant Voice speakers in the rooms answer the same sentences. They can't unlock the door or turn the alarm off.")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task {
            let answer = await store.assistPipelines()
            pipelines = answer.pipelines
            preferred = answer.preferred
        }
    }

    private var chosen: AssistPipeline? {
        AssistPipeline.chosen(from: pipelines, saved: pipeline.isEmpty ? nil : pipeline, preferred: preferred)
    }

    private func subtitle(_ item: AssistPipeline) -> String? {
        guard item.usesModel else { return nil }
        let model = item.id.hasPrefix("demo") ? "Claude" : modelName(item)
        return item.prefersLocal ? "The house first, then \(model)" : "\(model) hears everything"
    }

    private func modelName(_ item: AssistPipeline) -> String {
        AssistPipeline.modelName(store.states[item.agent]?.attributes["friendly_name"] as? String) ?? "a language model"
    }

    private var assistantNote: String {
        let words = "What you say is turned into words on this \(UIDevice.spokenName); only the words go to Home Assistant's Assist, the same assistant the Voice speakers use."
        guard let chosen, chosen.usesModel else { return words }
        let model = chosen.id.hasPrefix("demo") ? "Claude" : modelName(chosen)
        if chosen.skipsHouse {
            return "\(model) hears everything first, so the house's own sentences, cards and Face ID buttons never run. In Home Assistant, turn on “Prefer handling commands locally” for this assistant."
        }
        if hasControl(chosen) {
            return words + " What the house's own sentences don't match goes on to \(model), which can also run what is shared with voice, never the front door or the alarm. Its maker sees those words and the shared devices' states, and its answer is marked."
        }
        return words + " What the house's own sentences don't match goes on to \(model), which can only answer: its maker sees those words, and its answer is marked."
    }

    /// Home Assistant marks an agent that was given tools for the house (`ConversationEntityFeature.CONTROL`).
    /// Claude needs "Device control", which the demo's has.
    private func hasControl(_ item: AssistPipeline) -> Bool {
        if item.id == DemoVoice.claudePipeline { return true }
        guard !item.id.hasPrefix("demo"), let features = store.states[item.agent]?.attributes["supported_features"] as? NSNumber
        else { return false }
        return features.intValue & 1 != 0
    }

    private func speakerState(_ state: String) -> String {
        switch state {
        case "idle": "Ready"
        case "listening": "Listening"
        case "processing": "Thinking"
        case "responding": "Answering"
        case "unavailable": "Offline"
        default: state.capitalized
        }
    }
}
