import Foundation

/// What the house said back to something said or typed to it: Assist's reply in Home Assistant
/// (`intent_output` from `assist_pipeline/run`), or demo mode's own (see `DemoVoice`).
///
/// The house's own sentences live in Home Assistant's `sherwani_voice` integration. Each of its
/// replies carries a mark in the speech's `extra_data`, under "sherwani" (see homeassistant/README.md,
/// "Voice"): something only the app can finish (unlocking, turning the alarm off, showing a camera),
/// the card to show under the reply, the room, where the blinds were before, or the choices when it
/// asks "which one?". Assist's reply does not say which sentence matched, so the mark is how the app
/// knows. A mark can do no more than bring up the same Face ID check as the app's own buttons.
struct VoiceReply: Equatable {
    enum Kind: Equatable {
        /// It did something (`action_done`).
        case done
        /// It answered a question (`query_answer`).
        case answer
        /// It did not understand, or could not do it (`error`).
        case failed
    }

    /// Things only the app can finish. Home Assistant did nothing.
    enum Action: String, Equatable {
        case unlockFrontDoor = "unlock_front_door"
        case alarmOff = "alarm_off"
        case frontCamera = "front_camera"
        case armHome = "arm_home"
        case armAway = "arm_away"

        /// Unlocking and turning the alarm off ask for Face ID (or the code) in the app, every time.
        var isProtected: Bool { self == .unlockFrontDoor || self == .alarmOff }
    }

    /// The card under the reply: what you would have gone to.
    enum Card: String, Equatable {
        case frontDoor = "front_door"
        case people
        case shades
        case houseCheck = "house_check"
        case pets
        case climate
    }

    /// One answer to "which one?": the chip's label, and the whole sentence a tap sends.
    struct Choice: Equatable, Hashable {
        let label: String
        let say: String
    }

    /// How a heating and cooling unit was set.
    struct ClimateSetting: Equatable {
        let mode: ClimateMode
        let target: Int?
    }

    /// Something it acted on (`response.data.success`).
    struct Target: Equatable, Hashable {
        let name: String
        let id: String
    }

    var speech: String
    var kind: Kind
    var action: Action?
    var card: Card?
    /// The app room id it acted on or answered about.
    var room: String?
    /// Where each blind it moved was before (cover id → position), for Undo.
    var undo: [String: Int] = [:]
    /// How each climate unit it changed was set before (unit id → setting), for Undo. The app fills
    /// this in itself, from what it last read before asking.
    var climateBefore: [String: ClimateSetting] = [:]
    var canUndo: Bool { !undo.isEmpty || !climateBefore.isEmpty }
    var choices: [Choice] = []
    var changed: [Target] = []
    /// Assist keeps a conversation for 5 minutes, which is how long "which blinds?" waits.
    var conversationId: String?
    /// Assist's error code when it failed ("no_intent_match", "no_valid_targets").
    var errorCode: String?
    /// The language model that answered ("Claude"), when the house's own sentences didn't match and
    /// the pipeline handed the words on. Nil when the house answered.
    var answeredBy: String?

    init(speech: String, kind: Kind, action: Action? = nil, card: Card? = nil, room: String? = nil,
         undo: [String: Int] = [:], climateBefore: [String: ClimateSetting] = [:], choices: [Choice] = [], changed: [Target] = [],
         conversationId: String? = nil, errorCode: String? = nil, answeredBy: String? = nil) {
        self.speech = speech
        self.kind = kind
        self.action = action
        self.card = card
        self.room = room
        self.undo = undo
        self.climateBefore = climateBefore
        self.choices = choices
        self.changed = changed
        self.conversationId = conversationId
        self.errorCode = errorCode
        self.answeredBy = answeredBy
    }

    /// Reads a pipeline's `intent-end` event. `processed_locally` is false when the house's own
    /// sentences didn't match and the pipeline's agent, a language model, answered instead; its
    /// name is `model`.
    init?(intentEnd data: [String: Any], model: String?) {
        guard let output = data["intent_output"] as? [String: Any], var reply = VoiceReply(intentOutput: output) else {
            return nil
        }
        if (data["processed_locally"] as? Bool) == false { reply.answeredBy = model ?? "A language model" }
        self = reply
    }

    /// Reads Assist's `intent_output`. Nil when it is not one.
    init?(intentOutput: [String: Any]) {
        guard let response = intentOutput["response"] as? [String: Any] else { return nil }
        let plain = (response["speech"] as? [String: Any])?["plain"] as? [String: Any]
        let data = response["data"] as? [String: Any] ?? [:]
        let mark = (plain?["extra_data"] as? [String: Any])?["sherwani"] as? [String: Any] ?? [:]

        speech = (plain?["speech"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch response["response_type"] as? String {
        case "query_answer": kind = .answer
        case "error": kind = .failed
        default: kind = .done
        }
        errorCode = kind == .failed ? data["code"] as? String : nil
        conversationId = intentOutput["conversation_id"] as? String
        changed = (data["success"] as? [[String: Any]] ?? []).compactMap { target in
            guard let id = target["id"] as? String else { return nil }
            return Target(name: target["name"] as? String ?? id, id: id)
        }
        action = (mark["action"] as? String).flatMap(Action.init(rawValue:))
        card = (mark["card"] as? String).flatMap(Card.init(rawValue:))
        room = mark["room"] as? String
        undo = (mark["undo"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
        choices = (mark["choices"] as? [[String: Any]] ?? []).compactMap { choice in
            guard let label = choice["label"] as? String, let say = choice["say"] as? String else { return nil }
            return Choice(label: label, say: say)
        }
        // A reply from Home Assistant's own sentences carries no mark: work out the card from what it moved.
        if card == nil, changed.contains(where: { $0.id.hasPrefix("cover.") }) { card = .shades }
        if card == nil, changed.contains(where: { ActivityFeed.climateUnit($0.id) != nil }) { card = .climate }
        if card == .shades, room == nil {
            let rooms = Set(changed.compactMap { target in HouseConfig.shades.first { $0.id == target.id }?.room })
            if rooms.count == 1 { room = rooms.first }
        }
    }

    /// What the panel says. A reply that leaves the app something to finish says so in the app's
    /// words, not the speakers' ("use the app").
    var text: String {
        switch action {
        case .unlockFrontDoor: return "Unlocking needs \(Biometry.current.name ?? "your passcode")."
        case .alarmOff: return "Turning the alarm off needs \(Biometry.current.name ?? "the code")."
        case .frontCamera: return "Here's the front door."
        case .armHome, .armAway:
            return speech.isEmpty ? "Something is open. Arm from the app?" : speech
        case nil:
            if !speech.isEmpty { return speech }
            return kind == .failed ? "Sorry, I couldn't do that." : "Done."
        }
    }

    /// Didn't understand, as opposed to understood but couldn't: no sentence matched, or one matched
    /// but named nothing in the house ("What is the capital of Australia" matches Home Assistant's
    /// "what is the {name}" and finds no device). The same two codes Home Assistant's own assistants
    /// hand on to their language model (`_MATCH_ERROR_CODES` in its default agent), so Siri's
    /// "Ask Sherwani Manor" passes on what the app's pipeline would.
    var notUnderstood: Bool { errorCode == "no_intent_match" || errorCode == "no_valid_targets" }

    /// A language model's answer can carry Markdown (**bold**, `code`): shown styled, never with
    /// its asterisks. The house's own replies are plain.
    var styledText: AttributedString {
        guard answeredBy != nil else { return AttributedString(text) }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// What is spoken: the words without Markdown, and without a list's or heading's marks.
    var spokenText: String {
        String(styledText.characters)
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { line in
                line.trimmingCharacters(in: .whitespaces)
                    .replacing(/^(#{1,6} |[-*•] |\d+[.)] )/, with: "")
            }
            .joined(separator: "\n")
    }
}

/// A text-to-speech voice in Home Assistant: an engine ("tts.home_assistant_cloud"), and the voice and
/// language it speaks in ("AmberNeural", "en-US"), as an Assist pipeline names them.
struct AssistVoice: Equatable {
    let engine: String
    var voice: String? = nil
    var language: String? = nil

    /// The pipeline's `tts_engine`, `tts_voice` and `tts_language`. Nil when it has no engine.
    init?(pipeline json: [String: Any]) {
        guard let engine = json["tts_engine"] as? String, !engine.isEmpty else { return nil }
        self.init(engine: engine, voice: json["tts_voice"] as? String, language: json["tts_language"] as? String)
    }

    init(engine: String, voice: String? = nil, language: String? = nil) {
        self.engine = engine
        self.voice = voice
        self.language = language
    }

    /// What `POST /api/tts_get_url` takes to speak `text` in this voice.
    func request(_ text: String) -> [String: Any] {
        var json: [String: Any] = ["engine_id": engine, "message": text, "cache": true]
        if let language, !language.isEmpty { json["language"] = language }
        if let voice, !voice.isEmpty { json["options"] = ["voice": voice] }
        return json
    }
}

/// The phone's own voice, for when Home Assistant's can't be had: demo mode, an assistant with no
/// voice, or the house out of reach. The best one installed for the language, never a novelty voice
/// or a Personal Voice.
enum PhoneVoice {
    struct Candidate: Equatable {
        let id: String
        /// "en-US"
        let language: String
        /// 1 default (compact), 2 enhanced, 3 premium: AVSpeechSynthesisVoiceQuality's raw values.
        let quality: Int
        var novelty = false
        var personal = false
    }

    /// The voice to use for `language` ("en-US"): the best quality in that exact language, else in the
    /// same language anywhere ("en-GB"). Nil when none is installed.
    static func pick(_ candidates: [Candidate], language: String) -> String? {
        let usable = candidates.filter { !$0.novelty && !$0.personal }
        let base = language.split(separator: "-").first.map(String.init) ?? language
        let exact = usable.filter { $0.language == language }
        let near = usable.filter { $0.language.split(separator: "-").first.map(String.init) == base }
        return (exact.isEmpty ? near : exact).max { $0.quality < $1.quality }?.id
    }
}

/// An Assist pipeline set up in Home Assistant, as Settings › Voice lists it
/// (`assist_pipeline/pipeline/list`).
struct AssistPipeline: Equatable, Identifiable {
    let id: String
    let name: String
    /// Its conversation agent: Home Assistant's own, or a language model's ("conversation.claude").
    let agent: String
    /// "Prefer handling commands locally": the house's own sentences are tried before the agent.
    let prefersLocal: Bool
    /// Its text-to-speech voice ("Amber" from Home Assistant Cloud), which the app speaks replies in.
    /// Nil when it has none.
    var voice: AssistVoice? = nil

    /// Home Assistant's own agent, under its name now and before 2024.
    static let houseAgents: Set<String> = ["conversation.home_assistant", "homeassistant"]

    init(id: String, name: String, agent: String, prefersLocal: Bool, voice: AssistVoice? = nil) {
        self.id = id
        self.name = name
        self.agent = agent
        self.prefersLocal = prefersLocal
        self.voice = voice
    }

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String else { return nil }
        self.init(id: id, name: json["name"] as? String ?? id,
                  agent: json["conversation_engine"] as? String ?? "conversation.home_assistant",
                  prefersLocal: json["prefer_local_intents"] as? Bool ?? false,
                  voice: AssistVoice(pipeline: json))
    }

    /// Its agent is a language model, not the house's own sentences.
    var usesModel: Bool { !Self.houseAgents.contains(agent) }

    /// The model that answers what the house's sentences don't match. Nil without one, and when the
    /// model takes every sentence.
    var fallbackAgent: String? { usesModel && prefersLocal ? agent : nil }

    /// A model that hears everything first: the house's own sentences, with their Face ID buttons
    /// and cards, never run. Settings › Voice warns about it.
    var skipsHouse: Bool { usesModel && !prefersLocal }

    /// The pipeline voice uses: the one chosen in Settings, or Home Assistant's preferred one.
    static func chosen(from pipelines: [AssistPipeline], saved: String?, preferred: String?) -> AssistPipeline? {
        pipelines.first { $0.id == saved } ?? pipelines.first { $0.id == preferred }
    }

    /// The pipeline id to send with `assist_pipeline/run`, from the saved choice. Nil (Home Assistant's
    /// preferred one) when nothing is saved, when the preferred one was chosen (saved as ""), and for
    /// demo mode's pipelines, which don't exist in Home Assistant.
    static func toSend(saved: String?) -> String? {
        guard let saved, !saved.isEmpty, !saved.hasPrefix("demo") else { return nil }
        return saved
    }

    /// "Claude" from an agent's name in Home Assistant ("Claude conversation").
    static func modelName(_ friendlyName: String?) -> String? {
        guard var name = friendlyName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        if name.lowercased().hasSuffix(" conversation") { name = String(name.dropLast(" conversation".count)) }
        return name
    }
}

/// The language model Siri's "Ask Sherwani Manor" passes on what the house doesn't understand.
/// Siri asks over REST, which has no pipelines, so the app remembers the chosen pipeline's model
/// whenever it connects or the choice changes.
enum VoiceFallback {
    static var agent: String? {
        get { UserDefaults.standard.string(forKey: Preference.voiceFallbackAgent) }
        set { UserDefaults.standard.set(newValue, forKey: Preference.voiceFallbackAgent) }
    }
}

/// How a request reached the app, which decides whether the reply is spoken (see `VoiceSpeaking`).
enum VoiceStart: Equatable {
    /// The microphone in the app: you are looking at the screen.
    case microphone
    /// Typed in Ask the house.
    case typed
    /// The Action button, a Lock Screen or Control Center control, or Siri: you may not be looking.
    case handsFree
}

/// What Siri, the Action button or a control asks of the app's voice panel.
enum VoiceRequest {
    /// Open the panel, listening.
    case listen(VoiceStart)
    /// Open the panel and ask this, as if it had been said.
    case ask(String)
    /// Open the panel on a reply Home Assistant already gave: Siri's "Ask Sherwani Manor", when the
    /// reply needs the app (unlocking, turning the alarm off, the camera).
    case show(said: String, reply: VoiceReply)
}

/// Asks the app to open the voice panel: from Siri, the Action button or a control
/// (`TalkToHouseIntent`, `AskHouseIntent`), which run in the app. A request that comes before the
/// app has set up its voice panel waits for it.
@MainActor
enum VoiceRequests {
    private static var pending: VoiceRequest?

    /// Set by the app once it can show the voice panel.
    static var handler: ((VoiceRequest) -> Void)? {
        didSet {
            if let handler, let request = pending {
                pending = nil
                handler(request)
            }
        }
    }

    static func request(_ request: VoiceRequest) {
        if let handler { handler(request) } else { pending = request }
    }
}

/// Whether replies are spoken, from Settings › Voice.
enum VoiceSpeaking: String, CaseIterable, Identifiable {
    /// Quiet when you tapped the microphone, spoken when you started hands-free, with headphones
    /// in, or with the iPhone Duo half open on a table.
    case auto
    case always
    case never

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "Auto"
        case .always: "Always"
        case .never: "Never"
        }
    }

    func speaks(start: VoiceStart, headphones: Bool, onTable: Bool) -> Bool {
        switch self {
        case .always: return start != .typed
        case .never: return false
        case .auto: return start == .handsFree || (start == .microphone && (headphones || onTable))
        }
    }
}

/// The words the phone's speech recognition is told to expect: the house's rooms, blinds, people
/// and routines, so "Guest En-suite" and "Morgan" come out right. At most 100.
enum VoiceHints {
    static let limit = 100

    static var all: [String] {
        let rooms = HouseLayout.floors.flatMap { floor in
            [floor.name] + HouseLayout.listedRooms(on: floor).flatMap { [$0.name] + $0.aliases }
        }
        let people = HouseConfig.people.map(\.name)
        let routines = HouseConfig.scenes.map(\.name)
        let words = ["blinds", "shades", "front door", "Morgan", "Sherwani Manor", "Litter-Robot", "en-suite"]
        var seen = Set<String>()
        return (people + rooms + routines + words).filter { seen.insert($0.lowercased()).inserted }.prefix(limit).map { $0 }
    }
}

/// Demo mode's stand-in for Assist and the `sherwani_voice` integration: the same sentences, over
/// the demo house, with the same replies and marks. Pure, so it can be tested.
enum DemoVoice {
    /// The demo house as the matcher needs it.
    struct House {
        var frontDoorLocked: Bool
        var frontDoorOpen: Bool?
        /// Each person's name and where they are: an app room id, "home" with no room, or "away".
        var people: [(name: String, place: String)]
        var othersHome: Int
        var shades: [(shade: Shade, position: Int?)]
        /// What is open, by name ("Back door").
        var openings: [String]
        /// The alarm's state ("disarmed", "armed_home").
        var alarm: String
        var autoBypass: Bool
        var litterDrawer: Double?
        /// The room the person asking is in, when known.
        var here: String?
        /// The weather now: Home Assistant's condition ("partlycloudy") and the temperature.
        var weather: (condition: String, temperature: Int)? = nil
        /// The heating and cooling units, and what the house as a whole is set to.
        var climate: [ClimateState] = []
        var climateMode: ClimateMode = .off
    }

    /// What the house should then do, which `HomeStore` acts out.
    enum Command: Equatable {
        case shades([String], position: Int)
        /// Sets a climate unit, by its id, to a mode and target.
        case climate(String, VoiceReply.ClimateSetting)
        case lock
        case arm(AlarmMode)
        case routine(String)
        case snack
        case pauseMusic
        /// Plays what demo mode's Spotify found on these speakers, the first one leading.
        case playMusic(MusicPick, speakers: [String])
    }

    struct Plan: Equatable {
        var reply: VoiceReply
        var commands: [Command] = []
    }

    static func answer(_ said: String, house: House) -> Plan {
        let text = normalize(said)
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        if has("unlock", "let me in") || (has("open") && has("front door") && !has("is the")) {
            return Plan(reply: VoiceReply(speech: "Use the app to unlock the front door.", kind: .done,
                                          action: .unlockFrontDoor, card: .frontDoor))
        }
        if has("disarm") || (has("alarm") && has(" off", "turn off")) {
            return Plan(reply: VoiceReply(speech: "Use the app to turn the alarm off.", kind: .done, action: .alarmOff))
        }
        if (has("show") && has("door", "camera")) || has("at the door") {
            return Plan(reply: VoiceReply(speech: "I can't show video here.", kind: .done, action: .frontCamera))
        }
        if has("lock") && has("door") && !has("is the", "locked") {
            let target = VoiceReply.Target(name: "Front Door", id: HouseConfig.frontDoor)
            return Plan(reply: VoiceReply(speech: "Locking the front door.", kind: .done, card: .frontDoor, changed: [target]),
                        commands: [.lock])
        }
        if has("door") && has("locked", "open", "closed") {
            return Plan(reply: VoiceReply(speech: doorStatus(house), kind: .answer, card: .frontDoor))
        }
        if has("who s home", "who is home", "anyone home", "anybody home", "who s in") {
            return Plan(reply: VoiceReply(speech: whosHome(house), kind: .answer, card: .people))
        }
        if has("where is", "where s") {
            if let person = house.people.first(where: { text.contains(normalize($0.name)) }) {
                return Plan(reply: VoiceReply(speech: whereIs(person), kind: .answer, card: .people))
            }
        }
        if has("blind") {
            return blinds(text, house: house)
        }
        if let plan = climate(text, house: house) { return plan }
        if has("anything open", "everything closed", "locked up", "house check", "anything unlocked") {
            return Plan(reply: VoiceReply(speech: houseCheck(house), kind: .answer, card: .houseCheck))
        }
        if has("arm") && !has("alarm off") {
            return arm(mode: has("away") ? .away : .home, house: house)
        }
        if has("snack") {
            return Plan(reply: VoiceReply(speech: "Giving the cat a snack.", kind: .done, card: .pets,
                                          changed: [.init(name: "Feeder", id: HouseConfig.feederSnack)]),
                        commands: [.snack])
        }
        if has("litter") {
            let speech = house.litterDrawer.map { "The litter box drawer is \(Int($0.rounded()))% full." }
                ?? "I can't tell how full the litter box is."
            return Plan(reply: VoiceReply(speech: speech, kind: .answer, card: .pets))
        }
        if has("weather", "forecast", "umbrella", "rain", "snow", "how cold", "how warm", "how hot", "temperature outside") {
            return Plan(reply: VoiceReply(speech: weather(text, house: house), kind: .answer))
        }
        if text.hasPrefix("play ") || text.contains(" you play ") || text.hasPrefix("please play ") {
            return music(text, house: house)
        }
        if has("pause", "stop the music") {
            return Plan(reply: VoiceReply(speech: "Paused.", kind: .done), commands: [.pauseMusic])
        }
        if let scene = routine(text) {
            return Plan(reply: VoiceReply(speech: "Running \(scene.name).", kind: .done,
                                          changed: [.init(name: scene.name, id: scene.id)]),
                        commands: [.routine(scene.id)])
        }
        return Plan(reply: VoiceReply(speech: "Sorry, I couldn't understand that.", kind: .failed,
                                      errorCode: "no_intent_match"))
    }

    /// The demo's id for its pipeline with Claude behind the house's sentences.
    static let claudePipeline = "demo_claude"

    /// The demo house's pipelines: the house alone, and the house with Claude behind it.
    static let pipelines = [
        AssistPipeline(id: "demo", name: "Home Assistant", agent: "conversation.home_assistant", prefersLocal: false),
        AssistPipeline(id: claudePipeline, name: "Home Assistant + Claude", agent: "conversation.claude", prefersLocal: true),
    ]

    /// Claude's stand-in in demo mode, for what the house's sentences didn't match. A few made-up
    /// answers, and otherwise a reply that says it is the demo.
    static func modelAnswer(_ said: String) -> VoiceReply {
        let text = normalize(said)
        func has(_ words: String...) -> Bool { words.allSatisfy { text.contains($0) } }
        let speech: String
        if has("roast", "chicken") {
            speech = "At 425°F, about 20 minutes a pound plus 15 minutes, so a 4-pound chicken takes about an hour and a half. It's done at 165°F in the thickest part of the thigh. Let it rest 10 minutes before carving."
        } else if has("cup") && (text.contains("ounce") || text.contains("oz")) {
            speech = "A US cup is 8 fluid ounces, about 240 milliliters."
        } else if text.contains("joke") {
            speech = "Why did the blinds go to therapy? They had too many ups and downs."
        } else if has("far", "moon") {
            speech = "About 239,000 miles, or 384,000 kilometers, on average. Light takes a little over a second to cross it."
        } else {
            speech = "This is the demo, so Claude isn't really here. With the app connected to the house, questions the house doesn't know go to Claude through Home Assistant, and its answer shows here."
        }
        return VoiceReply(speech: speech, kind: .answer, answeredBy: "Claude")
    }

    // MARK: Answers

    /// The demo's weather, as the house's SherwaniWeather says it: now and today, or tomorrow. The demo
    /// forecast is made up: today a high of 49° and a low of 40°, tomorrow sunny, 50° and 37°.
    /// "Play Harbor Lights in the kitchen", as the house's SherwaniPlayMusic does it: searched on
    /// (demo mode's) Spotify and played on the room's speakers; with no room said, the room you are in.
    private static func music(_ text: String, house: House) -> Plan {
        var words = text
        for lead in ["can you ", "could you ", "would you ", "will you ", "please ", "play ", "me "] where words.hasPrefix(lead) {
            words.removeFirst(lead.count)
        }
        for tail in [" on spotify", " from spotify"] where words.hasSuffix(tail) {
            words.removeLast(tail.count)
        }
        var room = house.here
        var everywhere = false
        var named = false
        for tail in [" everywhere", " in every room", " on every speaker", " all over the house"] where words.hasSuffix(tail) {
            words.removeLast(tail.count)
            everywhere = true
        }
        if !everywhere, let range = words.range(of: #" (in|on) (the )?[a-z ]+$"#, options: .regularExpression),
           let said = spokenRoom(String(words[range])) {
            room = said
            named = true
            words = String(words[..<range.lowerBound])
        }
        let rooms = speakerRooms
        if !everywhere && (room.map { rooms[$0] == nil } ?? true) {
            let lead = named ? room.map { "The \(roomName($0)) has no speaker. " } ?? "" : ""
            let choices = rooms.keys.sorted().map { id in
                VoiceReply.Choice(label: roomName(id), say: "play \(words) in the \(roomName(id).lowercased())")
            }
            return Plan(reply: VoiceReply(speech: "\(lead)Which room?", kind: .answer, choices: choices))
        }
        let speakers = everywhere ? HouseConfig.speakers : rooms[room!] ?? []
        let place = everywhere ? "everywhere" : "in the \(roomName(room!))"
        if ["music", "the music", "some music", "something"].contains(words) {
            return Plan(reply: VoiceReply(speech: "Playing \(place).", kind: .done, room: room),
                        commands: [.playMusic(MusicPick(item: MediaItem(title: "Sunday Kitchen", mediaClass: "playlist",
                                                                         contentType: "spotify://playlist",
                                                                         contentId: DemoMusic.startingPlaylist)),
                                             speakers: speakers)])
        }
        let found = DemoMusic.search(words)
        func exact(_ items: [MediaItem]) -> MediaItem? { items.first { normalize($0.title) == words } }
        let artist = exact(found.artists)
        let item = artist.flatMap { DemoMusic.artistPage($0.title).albums.first }
            ?? exact(found.songs) ?? exact(found.albums) ?? exact(found.playlists)
            ?? found.songs.first ?? found.albums.first ?? found.playlists.first
        guard let item else {
            return Plan(reply: VoiceReply(speech: "I couldn't find \(words) on Spotify.", kind: .done, room: room))
        }
        let what = switch item.mediaClass {
        case _ where artist != nil: "songs by \(artist!.title)"
        case "album": "the album \(item.title)"
        case "playlist": "the playlist \(item.title)"
        default: item.title + (item.subtitle.map { " by \($0)" } ?? "")
        }
        let changed = speakers.map { VoiceReply.Target(name: HouseConfig.displayNames[$0] ?? roomName(room ?? ""), id: $0) }
        return Plan(reply: VoiceReply(speech: "Playing \(what) \(place).", kind: .done, room: room, changed: everywhere ? [] : changed),
                    commands: [.playMusic(MusicPick(item: item), speakers: speakers)])
    }

    private static func roomName(_ id: String) -> String { HouseLayout.room(id: id)?.0.name ?? id }

    /// Each room's speakers, the first one leading, as sherwani_voice.yaml's `speakers` has them.
    static var speakerRooms: [String: [String]] {
        HouseConfig.placedDevices.filter { $0.device.kind == .speaker }
            .reduce(into: [:]) { rooms, placed in rooms[placed.room, default: []].append(placed.device.entityId) }
    }

    private static func weather(_ text: String, house: House) -> String {
        let wet = text.contains("snow") ? "snow" : (text.contains("rain") || text.contains("umbrella")) ? "rain" : nil
        if text.contains("tomorrow") {
            return "Tomorrow: sunny, with a high of 50° and a low of 37°." + (wet.map { " No \($0) is expected." } ?? "")
        }
        guard let now = house.weather, let words = WeatherSummary.condition(now.condition)?.lowercased() else {
            return "I can't reach the weather."
        }
        let falling = ["rain", "snow", "heavy rain", "sleet", "thunderstorms", "hail", "fog"].contains(words)
        var speech = falling ? "It's \(now.temperature)°, with \(words)." : "It's \(now.temperature)° and \(words)."
        speech += " Today's high is 49° and the low 40°."
        if let wet, !falling { speech += " No \(wet) is expected." }
        return speech
    }

    private static func doorStatus(_ house: House) -> String {
        let lock = house.frontDoorLocked ? "locked" : "unlocked"
        switch house.frontDoorOpen {
        case true?: return "The front door is \(lock) and open."
        case false?: return "The front door is \(lock) and closed."
        case nil: return "The front door is \(lock)."
        }
    }

    private static func whereIs(_ person: (name: String, place: String)) -> String {
        switch person.place {
        case "away": return "\(person.name) is away."
        case "home": return "\(person.name) is home."
        default:
            let room = HouseLayout.room(id: person.place)?.0.name ?? person.place
            return "\(person.name) is in the \(room)."
        }
    }

    private static func whosHome(_ house: House) -> String {
        let home = house.people.filter { $0.place != "away" }
        var lines = house.people.map(whereIs)
        if home.isEmpty && house.othersHome == 0 { return "Everyone is out." }
        if house.othersHome > 0 {
            lines.append(house.othersHome == 1 ? "Someone else is home too." : "\(house.othersHome) others are home too.")
        }
        return lines.joined(separator: " ")
    }

    private static func houseCheck(_ house: House) -> String {
        var open = house.openings
        if house.frontDoorOpen == true { open.insert("Front door", at: 0) }
        let lock = house.frontDoorLocked ? "The front door is locked." : "The front door is unlocked."
        if open.isEmpty { return "Everything is closed. \(lock)" }
        return "\(list(open)) \(open.count == 1 ? "is" : "are") open. \(lock)"
    }

    private static func arm(mode: AlarmMode, house: House) -> Plan {
        let name = mode == .home ? "Home" : "Away"
        if house.alarm.hasPrefix("armed") {
            return Plan(reply: VoiceReply(speech: "The alarm is already on.", kind: .answer))
        }
        var open = house.openings
        if house.frontDoorOpen == true { open.insert("Front door", at: 0) }
        if !open.isEmpty && !house.autoBypass {
            return Plan(reply: VoiceReply(speech: "\(list(open)) \(open.count == 1 ? "is" : "are") open. Close it or arm from the app.",
                                          kind: .done, action: mode == .home ? .armHome : .armAway, card: .houseCheck))
        }
        return Plan(reply: VoiceReply(speech: "Arming \(name).", kind: .done,
                                      changed: [.init(name: "Alarm", id: HouseConfig.alarm)]),
                    commands: [.arm(mode)])
    }

    private static func blinds(_ text: String, house: House) -> Plan {
        let verb: (word: String, position: Int)
        let words = Set(text.split(separator: " ").map(String.init))
        if let percent = text.firstMatch(of: #/(\d{1,3}) ?(percent|%)/#), let value = Int(percent.1) {
            verb = ("Setting", min(100, value))
        } else if text.contains("half") {
            verb = ("Setting", 50)
        } else if !words.isDisjoint(with: ["open", "raise"]) {
            verb = ("Opening", 100)
        } else if !words.isDisjoint(with: ["close", "lower", "shut"]) {
            verb = ("Closing", 0)
        } else if words.contains("up") {
            verb = ("Opening", 100)
        } else if words.contains("down") {
            verb = ("Closing", 0)
        } else {
            return Plan(reply: VoiceReply(speech: "Sorry, I couldn't understand that.", kind: .failed, errorCode: "no_intent_match"))
        }
        let rooms = Array(Set(house.shades.map(\.shade.room))).sorted()
        let all = text.contains("all the") || text.contains("every") || text.contains("all blinds")
        let room = all ? nil : spokenRoom(text) ?? house.here
        guard all || (room.map(rooms.contains) ?? false) else {
            let say = verb.position == 0 ? "close" : verb.position == 100 ? "open" : "set"
            let tail = verb.position == 0 || verb.position == 100 ? "" : " to \(verb.position) percent"
            let choices = rooms.compactMap { id -> VoiceReply.Choice? in
                guard let name = HouseLayout.room(id: id)?.0.name else { return nil }
                return .init(label: name, say: "\(say) the \(name.lowercased()) blinds\(tail)")
            }
            return Plan(reply: VoiceReply(speech: "Which blinds?", kind: .answer, card: .shades, choices: choices))
        }
        let moving = house.shades.filter { all || $0.shade.room == room }
        let undo = Dictionary(moving.compactMap { item in item.position.map { (item.shade.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let roomName = room.flatMap { HouseLayout.room(id: $0)?.0.name }
        let what = roomName.map { "the \(moving.count) \($0) blinds" } ?? "all \(moving.count) blinds"
        let speech = verb.word == "Setting" ? "Setting \(what) to \(verb.position)%." : "\(verb.word) \(what)."
        let changed = moving.map { item in
            VoiceReply.Target(name: "\(HouseLayout.room(id: item.shade.room)?.0.name ?? "") \(item.shade.name)", id: item.shade.id)
        }
        return Plan(reply: VoiceReply(speech: speech, kind: .done, card: .shades, room: room, undo: undo, changed: changed),
                    commands: [.shades(moving.map(\.shade.id), position: verb.position)])
    }

    /// "Set the Primary Bedroom to 66", "how warm is the Office", "turn off the heat in the Playroom":
    /// one unit at a time. Nil when the words are about something else; the whole house is switched
    /// in the app only, where it says what will change.
    private static func climate(_ text: String, house: House) -> Plan? {
        let words = Set(text.split(separator: " ").map(String.init))
        func has(_ any: String...) -> Bool { any.contains { text.contains($0) } }
        guard !house.climate.isEmpty, !has("outside", "tomorrow", "today") else { return nil }
        let named = spokenRoom(text)
        guard let room = named ?? (has("in here", "this room") ? house.here : nil) else { return nil }
        let asks = has("how warm", "how cold", "how hot") || (has("temperature") && has("what"))
        let degrees = text.firstMatch(of: #/ (\d{2})( degrees)?( |$)/#).flatMap { Int($0.1) }
        let sets = degrees != nil && !has("percent", "%", "volume", "alarm") && !words.isDisjoint(with: ["set", "make", "turn", "heat", "cool"])
        let switches = has("heat", "cooling", "air conditioning", "climate") && !words.isDisjoint(with: ["on", "off"])
        guard asks || sets || switches else { return nil }
        guard let (unit, reading) = house.climate.first(where: { $0.unit.rooms.contains(room) }) else {
            return Plan(reply: VoiceReply(speech: "The \(roomName(room)) has no heating or cooling of its own.", kind: .answer))
        }
        guard reading.isConnected else {
            return Plan(reply: VoiceReply(speech: "The \(unit.name) isn't responding.", kind: .answer, card: .climate, room: room))
        }
        let now = reading.current.map { "It's \($0)° there now." }
        if asks {
            return Plan(reply: VoiceReply(speech: reading.current.map { "It's \($0)° in the \(roomName(room))." } ?? "The \(unit.name) has no reading.",
                                          kind: .answer, card: .climate, room: room))
        }
        let before = VoiceReply.ClimateSetting(mode: reading.mode, target: reading.target)
        func done(_ speech: String, _ setting: VoiceReply.ClimateSetting) -> Plan {
            Plan(reply: VoiceReply(speech: speech, kind: .done, card: .climate, room: room, climateBefore: [unit.id: before],
                                   changed: [.init(name: unit.name, id: unit.demoEntityId)]),
                 commands: [.climate(unit.id, setting)])
        }
        if sets, let degrees {
            guard house.climateMode != .off else {
                return Plan(reply: VoiceReply(speech: "The house's heating and cooling is off. Choose Heat or Cool in the app first.",
                                              kind: .answer, card: .climate, room: room))
            }
            guard ClimateRules.range.contains(degrees) else {
                return Plan(reply: VoiceReply(speech: "I can set it from \(ClimateRules.range.lowerBound)° to \(ClimateRules.range.upperBound)°.",
                                              kind: .answer, card: .climate, room: room))
            }
            // Nothing puts it back in the morning, so "for tonight" is answered with what will happen.
            let stays = has("tonight") ? "It stays there until it's changed." : nil
            return done(["The \(unit.name) is set to \(degrees)°.", now, stays].compactMap { $0 }.joined(separator: " "),
                        .init(mode: house.climateMode, target: degrees))
        }
        if words.contains("off") { return done("The \(unit.name) is off.", .init(mode: .off, target: nil)) }
        guard house.climateMode != .off else {
            return Plan(reply: VoiceReply(speech: "The house's heating and cooling is off. Choose Heat or Cool in the app first.",
                                          kind: .answer, card: .climate, room: room))
        }
        return done("The \(unit.name) is on.", .init(mode: house.climateMode, target: nil))
    }

    private static func routine(_ text: String) -> HomeScene? {
        let scenes = HouseConfig.scenes.filter { $0.alarm == nil }
        if let scene = scenes.first(where: { text.contains(normalize($0.name)) }) { return scene }
        if text.contains("tv down") || text.contains("lower the tv") { return scenes.first { $0.tv?.lowers == true } }
        if text.contains("tv up") || text.contains("raise the tv") { return scenes.first { $0.tv?.lowers == false } }
        return nil
    }

    // MARK: Words

    /// The room a sentence names, by the app's names and aliases, plus what people say: "bedroom"
    /// and "master bedroom" are the Primary Bedroom, "the spare room" the Guest Bedroom.
    static func spokenRoom(_ text: String) -> String? {
        var names: [(String, String)] = HouseLayout.floors.flatMap(\.rooms).flatMap { room in
            ([room.name] + room.aliases).map { (normalize($0), room.id) }
        }
        names += [("master bedroom", "primary_bedroom"), ("spare room", "guest_bedroom"), ("guest bedroom", "guest_bedroom"),
                  ("kids room", "guest_bedroom"), ("bedroom", "primary_bedroom")]
        // The longest name first, so "guest bedroom" wins over "bedroom".
        for (name, id) in names.sorted(by: { $0.0.count > $1.0.count }) where text.contains(name) {
            return id
        }
        return nil
    }

    /// Lower case, apostrophes and punctuation gone, "shades" said as "blinds".
    static func normalize(_ text: String) -> String {
        var s = text.lowercased()
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "'", with: " ")
        s = s.replacingOccurrences(of: "shades", with: "blinds").replacingOccurrences(of: "shade", with: "blind")
        s = String(s.map { $0.isLetter || $0.isNumber || $0 == "%" ? $0 : " " })
        return s.split(separator: " ").joined(separator: " ")
    }

    private static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        default: return items.dropLast().joined(separator: ", ") + " and " + items.last!.lowercased()
        }
    }
}
