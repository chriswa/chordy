import AVFoundation
import Speech

/// Streams the microphone through the on-device SpeechTranscriber and hands
/// each result (volatile or final) to `onResult` on the main actor.
@MainActor @Observable
final class SpeechListener {
    enum State: Equatable {
        case off
        case preparing(String)
        case listening
        case failed(String)
    }

    private(set) var state: State = .off
    /// Voice processing: Apple's echo cancellation and noise suppression on
    /// the mic. It tends to push the guitar down relative to the voice.
    var voiceIsolation: Bool = UserDefaults.standard.object(forKey: "voiceIsolation") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceIsolation, forKey: "voiceIsolation") }
    }

    @ObservationIgnored var onResult: ((String, Bool) -> Void)?
    @ObservationIgnored private var session: Session?
    @ObservationIgnored private var generation = 0

    func start(contextualStrings: [String]) {
        stop()
        let gen = generation
        let isolate = voiceIsolation
        state = .preparing("Starting")
        Task {
            do {
                let s = try await Session.make(contextualStrings: contextualStrings, voiceIsolation: isolate) { message in
                    Task { @MainActor in if self.generation == gen { self.state = .preparing(message) } }
                }
                guard gen == generation else { await s.stop(); return }
                session = s
                state = .listening
                for try await result in s.transcriber.results {
                    guard gen == generation else { break }
                    onResult?(String(result.text.characters), result.isFinal)
                }
            } catch {
                if gen == generation { state = .failed(error.localizedDescription) }
            }
        }
    }

    func stop() {
        generation += 1
        if let s = session {
            session = nil
            Task { await s.stop() }
        }
        state = .off
    }
}

private struct ListenError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// One run of mic → converter → analyzer. Not main-actor: the tap block runs
/// on the audio thread.
private final class Session: @unchecked Sendable {
    let engine = AVAudioEngine()
    let analyzer: SpeechAnalyzer
    let transcriber: SpeechTranscriber
    let input: AsyncStream<AnalyzerInput>.Continuation

    private init(analyzer: SpeechAnalyzer, transcriber: SpeechTranscriber, input: AsyncStream<AnalyzerInput>.Continuation) {
        self.analyzer = analyzer
        self.transcriber = transcriber
        self.input = input
    }

    static func make(contextualStrings: [String], voiceIsolation: Bool,
                     status: @escaping @Sendable (String) -> Void) async throws -> Session {
        status("Asking for the microphone")
        guard await AVAudioApplication.requestRecordPermission() else {
            throw ListenError("Microphone access is off. Turn it on in Settings › Chordy.")
        }
        _ = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
        guard SpeechTranscriber.isAvailable else { throw ListenError("Speech recognition isn't available on this phone.") }

        let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
            ?? Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            status("Downloading the speech model")
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw ListenError("No audio format for the speech model.")
        }

        status("Loading the speech model")
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        let context = AnalysisContext()
        context.contextualStrings[.general] = contextualStrings
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)

        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers])
        try audio.setActive(true)

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        let s = Session(analyzer: analyzer, transcriber: transcriber, input: continuation)
        let mic = s.engine.inputNode
        if voiceIsolation { try mic.setVoiceProcessingEnabled(true) }
        let converter = AnalyzerInputConverter(analyzerFormat: format)
        mic.installTap(onBus: 0, bufferSize: 2048, format: mic.outputFormat(forBus: 0),
                       block: tap(converter: converter, into: continuation))
        s.engine.prepare()
        try s.engine.start()
        try await analyzer.start(inputSequence: stream)
        return s
    }

    private static func tap(converter: AnalyzerInputConverter,
                            into continuation: AsyncStream<AnalyzerInput>.Continuation) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let inputs = try? converter.convert(buffer, at: nil) else { return }
            for input in inputs { continuation.yield(input) }
        }
    }

    func stop() async {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        input.finish()
        await analyzer.cancelAndFinishNow()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
