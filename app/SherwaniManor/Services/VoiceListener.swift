import AVFoundation
import Foundation
import Observation
import Speech

/// Turns speech into words on the phone, as it is said, with Apple's on-device speech recognition
/// (`SpeechAnalyzer` with `DictationTranscriber`). No audio leaves the phone: only the words go on to
/// Home Assistant. The house's names are given as hints (`VoiceHints`), so "Guest En-suite" and
/// "Morgan" come out right. The speech model downloads once, the first time.
///
/// `onPause` is called once something has been said and then nothing new for a moment: the session
/// then sends the words. `stop()` sends them at once.
@MainActor
@Observable
final class VoiceListener {
    struct Problem: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }

        static let microphone = Problem(message: "Sherwani Manor can't use the microphone. Allow it in Settings, or type instead.")
        static let language = Problem(message: "Speech recognition on this phone doesn't support its language. Type instead.")
    }

    /// The words so far: the settled ones, then the ones still being worked out.
    private(set) var words = ""
    private(set) var isListening = false
    /// Downloading the speech model, the first time.
    private(set) var isPreparing = false
    /// How loud the microphone is, 0 to 1, for the bars.
    private(set) var level: Float = 0

    /// How long a pause after the last new word sends what was said.
    static let pause: Duration = .milliseconds(1400)
    /// How long it waits for the first word before giving up.
    static let firstWordWait: Duration = .seconds(8)

    var onPause: (() -> Void)?

    @ObservationIgnored private var settled = ""
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var analyzer: SpeechAnalyzer?
    @ObservationIgnored private var input: AsyncStream<AnalyzerInput>.Continuation?
    @ObservationIgnored private var resultsTask: Task<Void, Never>?
    @ObservationIgnored private var pauseTask: Task<Void, Never>?

    func start() async throws {
        guard !isListening else { return }
        words = ""
        settled = ""
        level = 0
        guard await AVAudioApplication.requestRecordPermission() else { throw Problem.microphone }
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale.current) else {
            throw Problem.language
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            isPreparing = true
            defer { isPreparing = false }
            try await download.downloadAndInstall()
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let context = AnalysisContext()
        context.contextualStrings = [.general: VoiceHints.all]
        try await analyzer.setContext(context)
        let engine = AVAudioEngine()
        let micFormat = engine.inputNode.outputFormat(forBus: 0)
        let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) ?? micFormat
        try await analyzer.prepareToAnalyze(in: format)

        let (stream, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let feed = AudioFeed(from: micFormat, to: format, input: input) { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: micFormat) { buffer, _ in
            feed.take(buffer)
        }
        engine.prepare()
        try engine.start()
        try await analyzer.start(inputSequence: stream)

        self.engine = engine
        self.analyzer = analyzer
        self.input = input
        isListening = true
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.take(result)
                }
            } catch {}
        }
        waitForPause(first: true)
    }

    /// Stops listening and returns everything said, settled.
    @discardableResult
    func stop() async -> String {
        guard isListening else { return words }
        isListening = false
        pauseTask?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        finishSession()
        return words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Stops listening and throws away what was said.
    func cancel() {
        guard isListening else { return }
        isListening = false
        pauseTask?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        input?.finish()
        let analyzer = analyzer
        Task { await analyzer?.cancelAndFinishNow() }
        resultsTask?.cancel()
        finishSession()
        words = ""
    }

    private func finishSession() {
        engine = nil
        analyzer = nil
        input = nil
        resultsTask = nil
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func take(_ result: DictationTranscriber.Result) {
        let text = String(result.text.characters)
        // A result is settled once the analyzer has finished with all of its audio.
        if CMTimeCompare(result.range.end, result.resultsFinalizationTime) <= 0 {
            settled += text
            words = settled
        } else {
            words = settled + text
        }
        waitForPause(first: false)
    }

    private func waitForPause(first: Bool) {
        pauseTask?.cancel()
        pauseTask = Task { [weak self] in
            try? await Task.sleep(for: first ? Self.firstWordWait : Self.pause)
            guard !Task.isCancelled, let self, self.isListening else { return }
            self.onPause?()
        }
    }
}

/// Hands the microphone's audio to the analyzer in the format it wants, on the audio thread.
private final class AudioFeed: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let format: AVAudioFormat
    private let input: AsyncStream<AnalyzerInput>.Continuation
    private let onLevel: (Float) -> Void

    init(from micFormat: AVAudioFormat, to format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation,
         onLevel: @escaping (Float) -> Void) {
        converter = micFormat == format ? nil : AVAudioConverter(from: micFormat, to: format)
        self.format = format
        self.input = input
        self.onLevel = onLevel
    }

    func take(_ buffer: AVAudioPCMBuffer) {
        onLevel(Self.level(of: buffer))
        guard let converter else {
            input.yield(AnalyzerInput(buffer: buffer))
            return
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: converted, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil, converted.frameLength > 0 { input.yield(AnalyzerInput(buffer: converted)) }
    }

    /// The buffer's loudness, 0 to 1, from its root mean square in decibels.
    private static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += samples[i] * samples[i] }
        let rms = (sum / Float(buffer.frameLength)).squareRoot()
        let decibels = 20 * log10(max(rms, 0.000_01))
        return max(0, min(1, (decibels + 50) / 45))
    }
}
