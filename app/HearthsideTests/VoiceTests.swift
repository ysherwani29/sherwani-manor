import Foundation
import Testing
@testable import Hearthside

/// Assist's reply, as Home Assistant's `hearthside_voice` sends it (homeassistant/README.md, "Voice").
struct VoiceReplyTests {
    @Test func readsTheMarkForSomethingOnlyTheAppCanDo() throws {
        let reply = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "Use the app to unlock the front door.",
                                     "extra_data": ["hearthside": ["action": "unlock_front_door", "card": "front_door"]]]],
                "response_type": "action_done",
                "data": ["success": [], "failed": []],
            ],
            "conversation_id": "01J",
        ]))
        #expect(reply.action == .unlockFrontDoor)
        #expect(reply.action?.isProtected == true)
        #expect(reply.card == .frontDoor)
        #expect(reply.conversationId == "01J")
        // The app says it in its own words, not the speakers' "use the app".
        #expect(reply.text.hasPrefix("Unlocking needs"))
    }

    @Test func blindsItMovedWithWhereTheyWere() throws {
        let reply = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "Closing the 2 Office blinds.",
                                     "extra_data": ["hearthside": ["card": "shades", "room": "office",
                                                                 "undo": ["cover.office_left_blind": 100,
                                                                          "cover.office_right_blind": 80]]]]],
                "response_type": "action_done",
                "data": ["success": [["type": "entity", "name": "Office Left", "id": "cover.office_left_blind"],
                                     ["type": "entity", "name": "Office Right", "id": "cover.office_right_blind"]],
                         "failed": []],
            ],
        ]))
        #expect(reply.kind == .done)
        #expect(reply.room == "office")
        #expect(reply.undo == ["cover.office_left_blind": 100, "cover.office_right_blind": 80])
        #expect(reply.changed.map(\.id) == ["cover.office_left_blind", "cover.office_right_blind"])
        #expect(reply.text == "Closing the 2 Office blinds.")
    }

    @Test func homeAssistantsOwnSentencesGetTheShadesCardFromWhatMoved() throws {
        let reply = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "Closed", "extra_data": NSNull()]],
                "response_type": "action_done",
                "data": ["success": [["type": "entity", "name": "Bedroom Left", "id": "cover.primary_bedroom_left_blind"]]],
            ],
        ]))
        #expect(reply.card == .shades)
        #expect(reply.room == "primary_bedroom")
    }

    @Test func notUnderstood() throws {
        let reply = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "Sorry, I couldn't understand that"]],
                "response_type": "error",
                "data": ["code": "no_intent_match"],
            ],
        ]))
        #expect(reply.kind == .failed)
        #expect(reply.notUnderstood)
    }

    /// A general question can match one of Home Assistant's own sentences and name no device. Siri
    /// must pass it on to the model, as the pipeline does.
    @Test func namingNothingIsNotUnderstood() throws {
        let reply = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "Sorry, I am not aware of any device called capital of Australia"]],
                "response_type": "error",
                "data": ["code": "no_valid_targets"],
            ],
        ]))
        #expect(reply.notUnderstood)
        let failed = try #require(VoiceReply(intentOutput: [
            "response": [
                "speech": ["plain": ["speech": "The lock didn't answer"]],
                "response_type": "error",
                "data": ["code": "failed_to_handle"],
            ],
        ]))
        #expect(!failed.notUnderstood)
    }

    @Test func notAnIntentOutput() {
        #expect(VoiceReply(intentOutput: ["something": "else"]) == nil)
    }
}

/// Demo mode answers the house's own sentences without Home Assistant.
struct DemoVoiceTests {
    private func house(here: String? = "office", openings: [String] = [], alarm: String = "disarmed",
                       locked: Bool = true) -> DemoVoice.House {
        DemoVoice.House(
            frontDoorLocked: locked, frontDoorOpen: false,
            people: [("Robin", "office"), ("Morgan", "away")], othersHome: 0,
            shades: HouseConfig.shades.map { ($0, 100) },
            openings: openings, alarm: alarm, autoBypass: false, litterDrawer: 42, here: here)
    }

    private func answer(_ said: String, _ house: DemoVoice.House? = nil) -> DemoVoice.Plan {
        DemoVoice.answer(said, house: house ?? self.house())
    }

    @Test func theAssistantsVoice() {
        let pipeline = AssistPipeline(json: ["id": "01maan", "name": "Home Assistant + Claude",
                                             "conversation_engine": "conversation.claude_conversation",
                                             "prefer_local_intents": true, "tts_engine": "tts.home_assistant_cloud",
                                             "tts_voice": "AmberNeural", "tts_language": "en-US"])
        let voice = pipeline?.voice
        #expect(voice == AssistVoice(engine: "tts.home_assistant_cloud", voice: "AmberNeural", language: "en-US"))
        let request = voice?.request("The front door is locked.")
        #expect(request?["engine_id"] as? String == "tts.home_assistant_cloud")
        #expect(request?["message"] as? String == "The front door is locked.")
        #expect(request?["language"] as? String == "en-US")
        #expect((request?["options"] as? [String: String])?["voice"] == "AmberNeural")
        // An assistant with no voice: the phone speaks.
        #expect(AssistPipeline(json: ["id": "x", "tts_engine": NSNull()])?.voice == nil)
        #expect(AssistPipeline(json: ["id": "x"])?.voice == nil)
        #expect(AssistVoice(engine: "tts.google").request("Hi")["options"] == nil)
    }

    @Test func thePhonesBestVoice() {
        let voices = [
            PhoneVoice.Candidate(id: "samantha", language: "en-US", quality: 1),
            PhoneVoice.Candidate(id: "ava-enhanced", language: "en-US", quality: 2),
            PhoneVoice.Candidate(id: "zoe-premium", language: "en-US", quality: 3),
            PhoneVoice.Candidate(id: "daniel-premium", language: "en-GB", quality: 3),
            PhoneVoice.Candidate(id: "bubbles", language: "en-US", quality: 3, novelty: true),
            PhoneVoice.Candidate(id: "mine", language: "en-US", quality: 3, personal: true),
        ]
        #expect(PhoneVoice.pick(voices, language: "en-US") == "zoe-premium")
        #expect(PhoneVoice.pick(Array(voices.prefix(2)), language: "en-US") == "ava-enhanced")
        // Another English when the phone's own has none.
        #expect(PhoneVoice.pick([voices[3]], language: "en-US") == "daniel-premium")
        #expect(PhoneVoice.pick([voices[4], voices[5]], language: "en-US") == nil)
        #expect(PhoneVoice.pick(voices, language: "fr-FR") == nil)
    }

    @Test func theWeather() {
        var house = self.house()
        house.weather = ("partlycloudy", 46)
        let now = answer("What's the weather like?", house)
        #expect(now.reply.kind == .answer)
        #expect(now.reply.speech == "It's 46° and partly cloudy. Today's high is 49° and the low 40°.")
        #expect(now.commands.isEmpty)
        #expect(answer("what's the weather tomorrow", house).reply.speech
                == "Tomorrow: sunny, with a high of 50° and a low of 37°.")
        #expect(answer("will it rain tomorrow", house).reply.speech.hasSuffix("No rain is expected."))
        house.weather = ("rainy", 41)
        #expect(answer("do I need an umbrella", house).reply.speech
                == "It's 41°, with rain. Today's high is 49° and the low 40°.")
        // The weather is the house's to answer, so it never reaches Claude.
        #expect(!answer("What's the weather like tomorrow?", house).reply.notUnderstood)
    }

    @Test func frontDoorStatus() {
        let plan = answer("Is the front door locked?")
        #expect(plan.reply.kind == .answer)
        #expect(plan.reply.card == .frontDoor)
        #expect(plan.reply.speech == "The front door is locked and closed.")
        #expect(plan.commands.isEmpty)
    }

    @Test("Unlocking is never done by voice", arguments: ["Unlock the front door", "open the front door", "let me in", "unlock the door please"])
    func unlockOnlyAsksForFaceID(said: String) {
        let plan = answer(said)
        #expect(plan.reply.action == .unlockFrontDoor)
        #expect(plan.commands.isEmpty)
    }

    @Test("Turning the alarm off is never done by voice", arguments: ["Turn the alarm off", "turn off the alarm", "disarm", "Disarm the alarm"])
    func alarmOffOnlyAsks(said: String) {
        let plan = answer(said, house(alarm: "armed_away"))
        #expect(plan.reply.action == .alarmOff)
        #expect(plan.commands.isEmpty)
    }

    @Test func lockTheFrontDoor() {
        let plan = answer("Lock the front door", house(locked: false))
        #expect(plan.commands == [.lock])
    }

    @Test func showTheFrontDoor() {
        #expect(answer("Show the front door").reply.action == .frontCamera)
    }

    @Test func closeTheBlindsMeansTheRoomYouAreIn() {
        let plan = answer("Close the blinds")
        let office = HouseConfig.shades.filter { $0.room == "office" }.map(\.id)
        #expect(plan.commands == [.shades(office, position: 0)])
        #expect(plan.reply.room == "office")
        #expect(plan.reply.undo == Dictionary(uniqueKeysWithValues: office.map { ($0, 100) }))
        #expect(plan.reply.speech == "Closing the 2 Office blinds.")
    }

    @Test func aRoomSaidWinsOverHere() {
        let plan = answer("open the bedroom shades halfway")
        let bedroom = HouseConfig.shades.filter { $0.room == "primary_bedroom" }.map(\.id)
        #expect(plan.commands == [.shades(bedroom, position: 50)])
        #expect(answer("close the spare room blinds").reply.room == "guest_bedroom")
        #expect(answer("set the office blinds to 30 percent").commands == [.shades(HouseConfig.shades.filter { $0.room == "office" }.map(\.id), position: 30)])
    }

    @Test func asksWhichWhereThereAreNoBlinds() {
        let plan = answer("close the blinds", house(here: "kitchen"))
        #expect(plan.commands.isEmpty)
        #expect(plan.reply.speech == "Which blinds?")
        #expect(plan.reply.choices.map(\.label).sorted() == ["Guest Bedroom", "Office", "Primary Bedroom"])
        #expect(plan.reply.choices.first { $0.label == "Office" }?.say == "close the office blinds")
        // The chip's sentence is understood on its own.
        #expect(answer("close the office blinds", house(here: "kitchen")).commands.count == 1)
    }

    @Test func whosHome() {
        let plan = answer("Who's home?")
        #expect(plan.reply.speech == "Robin is in the Office. Morgan is away.")
        #expect(plan.reply.card == .people)
        #expect(answer("where is Morgan").reply.speech == "Morgan is away.")
    }

    @Test func houseCheck() {
        #expect(answer("Is anything open?", house(openings: ["Back door"])).reply.speech
                == "Back door is open. The front door is locked.")
        #expect(answer("is everything closed").reply.speech == "Everything is closed. The front door is locked.")
    }

    @Test func armsOnlyWhenEverythingIsClosed() {
        #expect(answer("Arm the alarm").commands == [.arm(.home)])
        #expect(answer("arm away").commands == [.arm(.away)])
        let open = answer("arm away", house(openings: ["Back door"]))
        #expect(open.commands.isEmpty)
        #expect(open.reply.action == .armAway)
        #expect(answer("arm the alarm", house(alarm: "armed_home")).commands.isEmpty)
    }

    @Test func routinesAndPets() {
        #expect(answer("Good night").commands == [.routine("scene.good_night")])
        #expect(answer("TV down").commands == [.routine("script.living_room_tv_down")])
        #expect(answer("feed the cat a snack").commands == [.snack])
        #expect(answer("is the litter box full").reply.speech == "The litter box drawer is 42% full.")
    }

    @Test func somethingElse() {
        let plan = answer("what's the meaning of life")
        #expect(plan.reply.notUnderstood)
        #expect(plan.commands.isEmpty)
    }
}

struct VoiceSettingsTests {
    @Test func autoSpeaksOnlyWhenYouMayNotBeLooking() {
        #expect(!VoiceSpeaking.auto.speaks(start: .microphone, headphones: false, onTable: false))
        #expect(VoiceSpeaking.auto.speaks(start: .microphone, headphones: true, onTable: false))
        #expect(VoiceSpeaking.auto.speaks(start: .microphone, headphones: false, onTable: true))
        #expect(VoiceSpeaking.auto.speaks(start: .handsFree, headphones: false, onTable: false))
        #expect(!VoiceSpeaking.auto.speaks(start: .typed, headphones: true, onTable: true))
        #expect(VoiceSpeaking.always.speaks(start: .microphone, headphones: false, onTable: false))
        #expect(!VoiceSpeaking.never.speaks(start: .handsFree, headphones: true, onTable: true))
    }

    @Test func hintsHoldTheHousesNames() {
        let hints = VoiceHints.all
        #expect(hints.count <= VoiceHints.limit)
        #expect(hints.contains("Guest En-suite"))
        #expect(hints.contains("Morgan"))
        #expect(hints.contains("Primary Bedroom"))
        #expect(Set(hints.map { $0.lowercased() }).count == hints.count)
    }
}

/// Voice has no way of its own to unlock the front door or turn the alarm off: the voice code never
/// calls the lock's unlock or the alarm's disarm. Unlocking goes through the Front Door row's own
/// button (Face ID), and turning the alarm off through Security (Face ID or the code).
struct VoiceSafetyTests {
    private static let app = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Hearthside")

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.app.appending(path: path), encoding: .utf8)
    }

    @Test(arguments: ["Model/Voice.swift", "Services/VoiceSession.swift", "Services/VoiceListener.swift", "Views/VoiceViews.swift",
                      "Intents/VoiceShortcuts.swift"])
    func voiceFilesNeverUnlockOrDisarm(path: String) throws {
        let text = try source(path)
        #expect(!text.contains("unlockFrontDoor("))
        #expect(!text.contains("disarmAlarm("))
        #expect(!text.contains("\"lock\", \"unlock\""))
        #expect(!text.contains("\"lock\", \"open\""))
        #expect(!text.contains("alarm_disarm"))
    }

    @Test func homeStoresVoiceSectionNeverUnlocksOrDisarms() throws {
        let text = try source("Services/HomeStore.swift")
        let start = try #require(text.range(of: "// MARK: - Voice"))
        let end = try #require(text.range(of: "// MARK: - Notifications"))
        let section = text[start.upperBound..<end.lowerBound]
        #expect(!section.contains("unlockFrontDoor("))
        #expect(!section.contains("disarmAlarm("))
        #expect(!section.contains("\"lock\", \"unlock\""))
        #expect(!section.contains("alarm_disarm"))
    }
}

/// What Siri says for "Is the front door locked?" and "Who's home?", without opening the app.
struct SiriHouseTests {
    @Test func frontDoor() {
        var house = HouseSnapshot.sample()
        #expect(SiriHouse.doorSentence(house) == "The front door is locked and closed.")
        house.lock = "unlocked"
        house.doorIsOpen = true
        #expect(SiriHouse.doorSentence(house) == "The front door is unlocked and open.")
        house.lock = "locking"
        house.doorIsOpen = nil
        #expect(SiriHouse.doorSentence(house) == "The front door is locking.")
        house.lock = nil
        house.doorIsOpen = false
        #expect(SiriHouse.doorSentence(house) == "The front door is closed, but its lock isn't reporting.")
    }

    @Test func whosHome() {
        var house = HouseSnapshot.sample()
        #expect(SiriHouse.peopleSentence(house) == "Robin is in the Office. Morgan is in the Kitchen.")
        house.people[0].roomId = nil
        house.people[1].isHome = false
        #expect(SiriHouse.peopleSentence(house) == "Robin is on the Third Floor. Morgan is away.")
    }
}

/// What a voice speaker was asked, from Home Assistant's logbook, as a line in Activity.
struct VoiceActivityTests {
    @Test func aSpeakersRequest() throws {
        let events: [[String: Any]] = [[
            "when": 1_800_000_000.0, "name": "Voice", "domain": "hearthside_voice",
            "entity_id": "assist_satellite.kitchen_voice",
            "message": "Kitchen: close the blinds \u{2014} Which blinds?",
        ]]
        let item = try #require(ActivityFeed.items(fromLogbook: events).items.first)
        #expect(item.kind == .voice)
        #expect(item.title == "\u{201C}Close the blinds\u{201D}")
        #expect(item.detail == "Kitchen · Which blinds?")
    }

    @Test func withoutAnArea() throws {
        let item = try #require(ActivityFeed.voiceItem(message: "who's home \u{2014} Robin is in the Office.", date: .now))
        #expect(item.detail == "Robin is in the Office.")
        #expect(ActivityFeed.voiceItem(message: "", date: .now) == nil)
    }
}

/// Phase 4: what the house's own sentences don't match goes to a language model behind the
/// pipeline.
struct VoiceModelTests {
    private func output(_ speech: String, type: String = "action_done") -> [String: Any] {
        ["response": ["speech": ["plain": ["speech": speech]], "response_type": type, "data": [:]],
         "conversation_id": "01K"]
    }

    @Test func readsPipelines() throws {
        let claude = try #require(AssistPipeline(json: [
            "id": "01A", "name": "Claude", "conversation_engine": "conversation.claude_conversation",
            "prefer_local_intents": true,
        ]))
        #expect(claude.usesModel)
        #expect(claude.fallbackAgent == "conversation.claude_conversation")
        #expect(!claude.skipsHouse)

        let house = try #require(AssistPipeline(json: ["id": "01B", "name": "Home Assistant",
                                                       "conversation_engine": "conversation.home_assistant"]))
        #expect(!house.usesModel)
        #expect(house.fallbackAgent == nil)

        // A model that hears everything first is not a fallback: the house's sentences never run.
        let greedy = try #require(AssistPipeline(json: ["id": "01C", "name": "Claude only",
                                                        "conversation_engine": "conversation.claude_conversation"]))
        #expect(greedy.skipsHouse)
        #expect(greedy.fallbackAgent == nil)
        #expect(AssistPipeline(json: ["name": "No id"]) == nil)
    }

    @Test func theChosenPipeline() {
        let pipelines = DemoVoice.pipelines
        #expect(AssistPipeline.chosen(from: pipelines, saved: nil, preferred: "demo")?.id == "demo")
        #expect(AssistPipeline.chosen(from: pipelines, saved: DemoVoice.claudePipeline, preferred: "demo")?.id == DemoVoice.claudePipeline)
        // A choice that no longer exists falls back to Home Assistant's preferred one.
        #expect(AssistPipeline.chosen(from: pipelines, saved: "gone", preferred: "demo")?.id == "demo")
    }

    /// Choosing Home Assistant's preferred assistant in Settings saves "". Sending that as the pipeline
    /// got "Pipeline not found: id=" from Home Assistant; it must be left out, as demo ids are.
    @Test func thePipelineSent() {
        #expect(AssistPipeline.toSend(saved: nil) == nil)
        #expect(AssistPipeline.toSend(saved: "") == nil)
        #expect(AssistPipeline.toSend(saved: DemoVoice.claudePipeline) == nil)
        #expect(AssistPipeline.toSend(saved: "01maan4wc9p740r0xvn8brxknk") == "01maan4wc9p740r0xvn8brxknk")
    }

    @Test func modelNames() {
        #expect(AssistPipeline.modelName("Claude conversation") == "Claude")
        #expect(AssistPipeline.modelName("Claude") == "Claude")
        #expect(AssistPipeline.modelName("  ") == nil)
        #expect(AssistPipeline.modelName(nil) == nil)
    }

    @Test func aReplyFromTheModelSaysSo() throws {
        let answer = try #require(VoiceReply(intentEnd: ["processed_locally": false,
                                                         "intent_output": output("About an hour and a half.")],
                                             model: "Claude"))
        #expect(answer.answeredBy == "Claude")
        #expect(answer.text == "About an hour and a half.")

        let house = try #require(VoiceReply(intentEnd: ["processed_locally": true,
                                                        "intent_output": output("The front door is locked.", type: "query_answer")],
                                            model: "Claude"))
        #expect(house.answeredBy == nil)

        // An older Home Assistant that doesn't say is taken as the house.
        let older = try #require(VoiceReply(intentEnd: ["intent_output": output("Done.")], model: "Claude"))
        #expect(older.answeredBy == nil)

        let unnamed = try #require(VoiceReply(intentEnd: ["processed_locally": false, "intent_output": output("Yes.")], model: nil))
        #expect(unnamed.answeredBy == "A language model")
        #expect(VoiceReply(intentEnd: ["processed_locally": false], model: "Claude") == nil)
    }

    @Test func markdownIsShownStyledAndSpokenPlain() {
        let reply = VoiceReply(speech: "Roast it at **425°F**:\n- 20 minutes a pound\n1. Rest it", kind: .answer, answeredBy: "Claude")
        #expect(String(reply.styledText.characters).contains("425°F") && !String(reply.styledText.characters).contains("**"))
        #expect(reply.spokenText == "Roast it at 425°F:\n20 minutes a pound\nRest it")
        // The house's own replies are left as they are.
        let house = VoiceReply(speech: "Closing the **blinds**.", kind: .done)
        #expect(house.spokenText == "Closing the **blinds**.")
    }

    private func music(_ said: String) -> DemoVoice.Plan {
        let house = DemoVoice.House(frontDoorLocked: true, frontDoorOpen: false, people: [("Robin", "office")],
                                    othersHome: 0, shades: HouseConfig.shades.map { ($0, 100) }, openings: [],
                                    alarm: "disarmed", autoBypass: false, litterDrawer: 42, here: "office")
        return DemoVoice.answer(said, house: house)
    }

    @Test func theDemoPlaysMusicInTheRoomSaid() {
        let plan = music("Play Harbor Lights in the kitchen")
        #expect(plan.reply.speech == "Playing Harbor Lights by The Low Tides in the Kitchen.")
        #expect(plan.reply.room == "kitchen")
        guard case .playMusic(let pick, let speakers) = plan.commands.first else {
            Issue.record("nothing played")
            return
        }
        #expect(pick.item.contentId == DemoMusic.trackId(0))
        #expect(speakers == ["media_player.kitchen", "media_player.kitchen_2"])
        #expect(!plan.reply.notUnderstood)
    }

    @Test func theDemoPlaysAnArtistAlbumOrEverywhere() {
        #expect(music("can you play the low tides in the living room").reply.speech
                == "Playing songs by The Low Tides in the Living Room.")
        #expect(music("play Road Trip in the bedroom").reply.speech == "Playing the playlist Road Trip in the Primary Bedroom.")
        let everywhere = music("play maps everywhere")
        #expect(everywhere.reply.speech == "Playing the album Maps everywhere.")
        guard case .playMusic(_, let speakers) = everywhere.commands.first else {
            Issue.record("nothing played")
            return
        }
        #expect(speakers == HouseConfig.speakers)
    }

    @Test func theDemoAsksWhichRoomWhereThereIsNoSpeaker() {
        // Robin is in the Office, which has no speaker.
        let plan = music("play harbor lights")
        #expect(plan.reply.speech == "Which room?")
        #expect(plan.reply.choices.contains(VoiceReply.Choice(label: "Kitchen", say: "play harbor lights in the kitchen")))
        #expect(plan.commands.isEmpty)
        #expect(music("play nothing like this in the kitchen").reply.speech == "I couldn't find nothing like this on Spotify.")
    }

    @Test func theDemoHandsOnWhatTheHouseDoesNotKnow() {
        let house = DemoVoice.House(frontDoorLocked: true, frontDoorOpen: false, people: [("Robin", "office")],
                                    othersHome: 0, shades: HouseConfig.shades.map { ($0, 100) }, openings: [],
                                    alarm: "disarmed", autoBypass: false, litterDrawer: 42, here: "office")
        let plan = DemoVoice.answer("How long do I roast a chicken?", house: house)
        #expect(plan.reply.notUnderstood)
        #expect(plan.commands.isEmpty)

        let answer = DemoVoice.modelAnswer("How long do I roast a chicken?")
        #expect(answer.answeredBy == "Claude")
        #expect(answer.speech.contains("165°F"))
        #expect(DemoVoice.modelAnswer("What's the capital of Peru?").speech.hasPrefix("This is the demo"))
        // The house still answers its own sentences first: those never reach the model.
        #expect(!DemoVoice.answer("Unlock the front door", house: house).reply.notUnderstood)
    }

    @Test func theDemoPrefersTheHouseWithClaudeBehindIt() {
        let chosen = AssistPipeline.chosen(from: DemoVoice.pipelines, saved: nil, preferred: DemoVoice.claudePipeline)
        #expect(chosen?.fallbackAgent != nil)
        #expect(DemoVoice.pipelines.contains { $0.fallbackAgent == nil })
    }
}
