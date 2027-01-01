import AppIntents
import Foundation

/// Siri's phrases for the house. The two questions asked most are
/// answered without opening the app; anything else goes to Home Assistant's Assist, as the app's
/// microphone does. Unlocking and turning the alarm off are never done here: their replies continue
/// in the app, which asks for Face ID.
struct SherwaniShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FrontDoorStatusIntent(),
                    phrases: ["Is the front door locked in \(.applicationName)",
                              "Check the front door in \(.applicationName)",
                              "\(.applicationName) front door"],
                    shortTitle: "Front Door", systemImageName: "lock")
        AppShortcut(intent: WhosHomeIntent(),
                    phrases: ["Who's home in \(.applicationName)",
                              "Who is home in \(.applicationName)",
                              "\(.applicationName) who's home"],
                    shortTitle: "Who's Home", systemImageName: "person.2")
        AppShortcut(intent: AskHouseIntent(),
                    phrases: ["Ask \(.applicationName)",
                              "Tell \(.applicationName)"],
                    shortTitle: "Ask the House", systemImageName: "bubble.left")
        AppShortcut(intent: TalkToHouseIntent(),
                    phrases: ["Talk to \(.applicationName)",
                              "Talk to the house in \(.applicationName)"],
                    shortTitle: "Talk to the House", systemImageName: "mic")
    }
}

/// Why Siri couldn't answer.
enum HouseIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notConnected
    case unreachable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConnected: "Sherwani Manor isn't connected to the house yet. Open the app to connect."
        case .unreachable: "Sherwani Manor can't reach the house right now."
        }
    }
}

/// The house as Siri reads it: from Home Assistant when connected, or the app's demo house.
enum SiriHouse {
    static func read() async throws -> HouseSnapshot {
        if SharedStore.isDemo {
            return SharedStore.loadSnapshot().flatMap { $0.isDemo ? $0 : nil } ?? .sample()
        }
        guard let api = HouseAPI.saved() else { throw HouseIntentError.notConnected }
        guard let states = await api.states() else { throw HouseIntentError.unreachable }
        return HouseSnapshot.make(state: { states[$0] })
    }

    /// "The front door is locked and closed."
    static func doorSentence(_ house: HouseSnapshot) -> String {
        let door = house.door
        let shut = switch door.isOpen {
        case true?: " and open"
        case false?: " and closed"
        case nil: ""
        }
        guard door.lock != .unknown else {
            return switch door.isOpen {
            case true?: "The front door is open, and its lock isn't reporting."
            case false?: "The front door is closed, but its lock isn't reporting."
            case nil: "The front door isn't reporting."
            }
        }
        return "The front door is \(door.lock.title.lowercased().replacingOccurrences(of: "…", with: ""))\(shut)."
    }

    /// "Robin is in the Office. Morgan is away."
    static func peopleSentence(_ house: HouseSnapshot) -> String {
        house.people.map { person in
            guard person.isHome else { return "\(person.name) is away." }
            if person.roomId != nil { return "\(person.name) is in the \(person.placeText)." }
            if person.floorId != nil { return "\(person.name) is on the \(person.placeText)." }
            return "\(person.name) is home."
        }
        .joined(separator: " ")
    }
}

/// "Is the front door locked?", answered without opening the app.
struct FrontDoorStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Is the Front Door Locked?"
    static let description = IntentDescription("Says whether the front door is locked and closed.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let sentence = SiriHouse.doorSentence(try await SiriHouse.read())
        return .result(value: sentence, dialog: "\(sentence)")
    }
}

/// "Who's home?", answered without opening the app.
struct WhosHomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Who's Home?"
    static let description = IntentDescription("Says who is home, and in which room.")
    static var supportedModes: IntentModes { .background }

    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        let sentence = SiriHouse.peopleSentence(try await SiriHouse.read())
        return .result(value: sentence, dialog: "\(sentence)")
    }
}

/// "Ask Sherwani Manor": anything else, sent to Home Assistant's Assist. A reply that needs the app
/// (unlocking the front door, turning the alarm off, the camera, arming with something open)
/// continues there, in the voice panel, where Face ID is asked for. What the house doesn't
/// understand goes on to the language model behind the app's pipeline, when it has one.
struct AskHouseIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask the House"
    static let description = IntentDescription("Asks the house something or tells it what to do, as the app's microphone does. Unlocking the front door and turning the alarm off still need Face ID in the app.")
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @Parameter(title: "Request", requestValueDialog: "What should I ask the house?")
    var request: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let said = request.trimmingCharacters(in: .whitespacesAndNewlines)
        // Demo mode's house lives in the app, so it is asked there.
        if SharedStore.isDemo {
            guard systemContext.currentMode.canContinueInForeground else {
                return .result(dialog: "Open Sherwani Manor to ask the demo house.")
            }
            try await continueInForeground(nil, alwaysConfirm: false)
            await MainActor.run { VoiceRequests.request(.ask(said)) }
            return .result(dialog: "Asking the demo house.")
        }
        guard let api = HouseAPI.saved() else { throw HouseIntentError.notConnected }
        guard let output = await api.converse(said), let reply = VoiceReply(intentOutput: output) else {
            throw HouseIntentError.unreachable
        }
        // What the house's sentences don't match goes to the language model behind the app's
        // pipeline, as the pipeline itself does for the app and the speakers (Phase 4).
        if reply.notUnderstood, let agent = await MainActor.run(body: { VoiceFallback.agent }) {
            guard let output = await api.converse(said, agent: agent), let answer = VoiceReply(intentOutput: output) else {
                throw HouseIntentError.unreachable
            }
            return .result(dialog: "\(answer.spokenText)")
        }
        guard reply.action != nil else { return .result(dialog: "\(reply.text)") }
        guard systemContext.currentMode.canContinueInForeground else {
            return .result(dialog: "\(reply.text) Open Sherwani Manor to finish.")
        }
        try await continueInForeground("\(reply.text) Open Sherwani Manor?", alwaysConfirm: false)
        await MainActor.run { VoiceRequests.request(.show(said: said, reply: reply)) }
        return .result(dialog: "\(reply.text)")
    }
}
