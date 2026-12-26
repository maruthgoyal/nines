import AVFoundation
import Observation
@preconcurrency import Speech

/// What push to talk listens with. Tests put in one that fails, or never touches the Mac's microphone.
@MainActor protocol Mic: AnyObject {
    func allowed() async -> Bool
    /// What's said so far, and whether that was the end of it. Throws when it can't start.
    func open(_ heard: @escaping @MainActor (_ text: String?, _ ended: Bool) -> Void) throws
    /// Safe to call at any time, also after a failed start.
    func close()
}

/// Push to talk, for when your hands are chalky.
@MainActor @Observable
final class Voice {
    private(set) var isListening = false
    private(set) var text = ""
    private(set) var problem: String?

    @ObservationIgnored private let mic: Mic
    /// iOS may still be asking for permission. Another tap then changes nothing.
    @ObservationIgnored private var isStarting = false
    /// Counts starts and stops, so an answer that comes after they left the screen opens nothing.
    @ObservationIgnored private var turn = 0

    init(mic: Mic? = nil) { self.mic = mic ?? PhoneMic() }

    func start() async {
        guard !isStarting, !isListening else { return }
        isStarting = true
        turn += 1
        let mine = turn
        defer { if mine == turn { isStarting = false } }
        problem = nil
        text = ""
        let allowed = await mic.allowed()
        guard mine == turn else { return }
        guard allowed else {
            problem = "Turn on the microphone and speech recognition for \(Brand.name) in Settings."
            return
        }
        do {
            try mic.open { [weak self] heard, ended in
                guard let self, isListening else { return }
                if let heard { text = heard }
                if ended { finish() }
            }
            isListening = true
        } catch {
            // A listener left behind ends the app the next time one is added.
            mic.close()
            problem = (error as? StoreError)?.errorDescription ?? "Couldn't start listening."
        }
    }

    @discardableResult
    func stop() -> String {
        let said = text
        if isStarting { isStarting = false; turn += 1 }
        finish()
        return said
    }

    private func finish() {
        guard isListening else { return }
        isListening = false
        mic.close()
    }
}

@MainActor final class PhoneMic: Mic {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var isTapped = false
    private var hasSound = false { didSet { Self.isOpen = hasSound } }
    /// Something else that plays keeps its hands off the sound meanwhile.
    private(set) static var isOpen = false

    func allowed() async -> Bool {
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) } }
        guard speech == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    func open(_ heard: @escaping @MainActor (String?, Bool) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { throw StoreError("Speech recognition isn't available right now.") }
        let audio = AVAudioSession.sharedInstance()
        // Music keeps playing, just quieter.
        try audio.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .allowBluetoothHFP, .defaultToSpeaker])
        try audio.setActive(true)
        hasSound = true
        let r = SFSpeechAudioBufferRecognitionRequest()
        r.shouldReportPartialResults = true
        r.addsPunctuation = true
        r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw StoreError("No microphone found.") }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable b, _ in r.append(b) }
        isTapped = true
        engine.prepare()
        try engine.start()
        request = r
        task = recognizer.recognitionTask(with: r) { @Sendable result, error in
            let said = result?.bestTranscription.formattedString, ended = error != nil || result?.isFinal == true
            Task { @MainActor in heard(said, ended) }
        }
    }

    func close() {
        if isTapped { engine.stop(); engine.inputNode.removeTap(onBus: 0); isTapped = false }
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        if hasSound { hasSound = false; try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
}
