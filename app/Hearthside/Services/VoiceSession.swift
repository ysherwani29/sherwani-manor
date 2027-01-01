import AVFoundation
import Foundation
import Observation

/// Talking to the house from the app: listening, asking Assist, the reply, and what was asked while
/// the app has been open. The panel over the current screen (`VoicePanel`) shows it.
///
/// What the reply means stays in Home Assistant. This only listens, asks and shows. The two things
/// voice can never do by itself, unlock the front door and turn the alarm off, come back as a mark
/// (`VoiceReply.Action`), and the panel offers the same Face ID check as the app's own buttons:
/// nothing here calls the lock or the alarm.
@MainActor
@Observable
final class VoiceSession {
    enum Phase: Equatable {
        /// Waiting for a tap on the microphone, or for typing.
        case idle
        /// Downloading the speech model the first time.
        case preparing
        case listening
        /// The words went to the house; waiting for its reply.
        case thinking(String)
        case replied(said: String, reply: VoiceReply)
        /// Listening or asking went wrong.
        case failed(said: String?, message: String)
    }

    /// One thing asked and its reply, for Ask the house.
    struct Exchange: Identifiable, Equatable {
        let id = UUID()
        let said: String
        var reply: VoiceReply?
        let date: Date
    }

    private(set) var phase: Phase = .idle
    var isPresented = false
    /// Ask the house, for typing.
    var showsTyping = false
    /// What was asked while the app has been open, newest first. Never saved.
    private(set) var history: [Exchange] = []
    let listener = VoiceListener()

    @ObservationIgnored private var store: HomeStore?
    @ObservationIgnored private var start: VoiceStart = .microphone
    @ObservationIgnored private var conversationId: String?
    @ObservationIgnored private var conversationAt: Date?
    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    /// Plays a reply in Home Assistant's voice (Amber).
    @ObservationIgnored private var player: AVAudioPlayer?
    /// Fetching the reply's audio: cancelled by the next question, listening again, or closing.
    @ObservationIgnored private var speaking: Task<Void, Never>?
    /// Lets other audio (music on the phone) come back up when a reply has been said.
    @ObservationIgnored private let finished = SpeechFinished()
    /// Set by the panel: the iPhone Duo half open on a table, where replies are spoken.
    @ObservationIgnored var isOnTable = false

    /// Assist forgets a conversation after 5 minutes.
    static let conversationLife: TimeInterval = 5 * 60

    init() {
        speaker.delegate = finished
        listener.onPause = { [weak self] in
            Task { await self?.finishListening() }
        }
    }

    func attach(_ store: HomeStore) { self.store = store }

    /// Opens the panel and starts listening: the microphone beside the tab bar, the Action button,
    /// a control or Siri.
    func open(start: VoiceStart = .microphone) {
        self.start = start
        isPresented = true
        Task { await listen() }
    }

    /// Does what Siri, the Action button or a control asked for.
    func handle(_ request: VoiceRequest) {
        switch request {
        case .listen(let start):
            open(start: start)
        case .ask(let text):
            start = .handsFree
            isPresented = true
            Task { await send(text) }
        case .show(let said, let reply):
            listener.cancel()
            start = .handsFree
            isPresented = true
            conversationId = reply.conversationId
            conversationAt = Date()
            history.insert(Exchange(said: said, reply: reply, date: Date()), at: 0)
            phase = .replied(said: said, reply: reply)
        }
    }

    func listen() async {
        stopSpeaking()
        phase = .preparing
        do {
            try await listener.start()
            phase = .listening
        } catch {
            phase = .failed(said: nil, message: error.localizedDescription)
        }
    }

    /// Sends what was said so far (the stop button, or a pause).
    func finishListening() async {
        guard phase == .listening || phase == .preparing else { return }
        let said = await listener.stop()
        guard !said.isEmpty else {
            phase = .failed(said: nil, message: "I didn't hear anything.")
            return
        }
        await send(said)
    }

    /// Sends words to the house: what was heard, a chip's sentence, or typing.
    func send(_ text: String, typed: Bool = false) async {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty, let store else { return }
        if typed { start = .typed }
        listener.cancel()
        stopSpeaking()
        phase = .thinking(said)
        history.insert(Exchange(said: said, reply: nil, date: Date()), at: 0)
        let fresh = conversationAt.map { Date().timeIntervalSince($0) < Self.conversationLife } ?? false
        do {
            let reply = try await store.ask(said, conversationId: fresh ? conversationId : nil)
            conversationId = reply.conversationId
            conversationAt = Date()
            history[0].reply = reply
            phase = .replied(said: said, reply: reply)
            speak(reply.spokenText)
        } catch {
            history.removeFirst()
            phase = .failed(said: said, message: error.localizedDescription)
        }
    }

    /// Puts back what the last reply moved.
    func undo() {
        guard case .replied(let said, let reply) = phase, reply.canUndo else { return }
        store?.undo(reply)
        var undone = reply
        undone.undo = [:]
        undone.climateBefore = [:]
        undone.speech = "Put back."
        undone.changed = reply.changed
        phase = .replied(said: said, reply: undone)
    }

    func close() {
        listener.cancel()
        stopSpeaking()
        isPresented = false
        showsTyping = false
        phase = .idle
        start = .microphone
    }

    // MARK: Speaking

    /// Speaks a reply when Settings › Voice says to: in the assistant's own voice from Home Assistant
    /// (Amber), the same the Voice speakers use, else in the phone's best voice. The words show at once;
    /// the voice follows when its audio has come, a second or two the first time a sentence is said.
    private func speak(_ text: String) {
        let setting = VoiceSpeaking(rawValue: UserDefaults.standard.string(forKey: Preference.voiceSpeaking) ?? "") ?? .auto
        guard setting.speaks(start: start, headphones: Self.headphonesIn, onTable: isOnTable) else { return }
        stopSpeaking()
        speaking = Task { [weak self] in
            let audio = await self?.store?.spokenAudio(text)
            guard let self, !Task.isCancelled else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try? AVAudioSession.sharedInstance().setActive(true)
            if let audio, let player = try? AVAudioPlayer(data: audio) {
                player.delegate = finished
                guard player.play() else { return speakOnPhone(text) }
                self.player = player
            } else {
                speakOnPhone(text)
            }
        }
    }

    private func speakOnPhone(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.phoneVoice
        speaker.speak(utterance)
    }

    private func stopSpeaking() {
        speaking?.cancel()
        speaking = nil
        player?.stop()
        player = nil
        speaker.stopSpeaking(at: .immediate)
    }

    /// The best voice installed on the phone for its language (Premium, then Enhanced, then the basic
    /// one). Better ones are downloaded in iOS Settings › Accessibility › Read & Speak › Voices.
    private static var phoneVoice: AVSpeechSynthesisVoice? {
        let language = Locale.current.identifier(.bcp47)
        let voices = AVSpeechSynthesisVoice.speechVoices()
        let candidates = voices.map {
            PhoneVoice.Candidate(id: $0.identifier, language: $0.language, quality: $0.quality.rawValue,
                                 novelty: $0.voiceTraits.contains(.isNoveltyVoice),
                                 personal: $0.voiceTraits.contains(.isPersonalVoice))
        }
        if let id = PhoneVoice.pick(candidates, language: language) { return AVSpeechSynthesisVoice(identifier: id) }
        return AVSpeechSynthesisVoice(language: language)
    }

    private static var headphonesIn: Bool {
        let ports: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothHFP, .bluetoothLE, .airPlay, .carAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { ports.contains($0.portType) }
    }
}

/// Ends the audio session when a reply has been said, in either voice, so music the speaking ducked
/// comes back up.
private final class SpeechFinished: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) { release() }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { release() }

    private func release() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
