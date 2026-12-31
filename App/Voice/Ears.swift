import AVFoundation
import Speech

/// Why the microphone can't be used.
enum MicTrouble: Equatable {
    /// They can turn it on in Settings.
    case refused
    /// This iPhone, or its language, can only do it by sending the sound to Apple. So it doesn't.
    case notOnThisPhone
    /// A call, or another app has it.
    case busy
}

@MainActor protocol Ears: AnyObject {
    /// Whether sound is coming in right now, asked of the microphone itself.
    var isOn: Bool { get }
    /// What was said, once they pause.
    var heard: (String) -> Void { get set }
    /// Someone is talking, or stopped.
    var voice: (Bool) -> Void { get set }
    /// It went off by itself, or could work again.
    var changed: () -> Void { get set }
    func open() async -> MicTrouble?
    func close()
    /// Gives the sound back to other apps.
    func rest()
}

@MainActor protocol Mouth: AnyObject {
    /// Returns when it's been said, or cut off.
    func say(_ text: String) async
    func hush()
    /// It may soon be needed.
    func prepare()
    /// It isn't needed for now.
    func letGo()
    /// Nobody needs it yet, and the phone has time.
    func warmUp()
}
extension Mouth {
    func prepare() {}
    func letGo() {}
    func warmUp() {}
}

/// The microphone and Apple's speech recognition, which runs on this iPhone or not at all. The sound goes
/// straight into it and nowhere else: neither the sound nor the words are ever saved.
@MainActor final class PhoneEars: Ears {
    var heard: (String) -> Void = { _ in }
    var voice: (Bool) -> Void = { _ in }
    var changed: () -> Void = {}
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var pause: Task<Void, Never>?
    private var words = ""
    /// Counts the sentences, so a late answer about the last one is ignored.
    private var turn = 0
    private var opening = 0, tapped = false
    /// Recognition that ends as soon as it starts, over and over, isn't working.
    private var began = Date.distantPast, failures = 0
    private var watching: [NSObjectProtocol] = []

    var isOn: Bool { engine.isRunning && request != nil }

    static var canListenHere: Bool { SFSpeechRecognizer()?.supportsOnDeviceRecognition == true }

    init() {
        let n = NotificationCenter.default
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification, .AVAudioEngineConfigurationChange] {
            watching.append(n.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    // The microphone was unplugged, or a call came in.
                    if self.request != nil, !self.engine.isRunning || name != .AVAudioEngineConfigurationChange { self.close() }
                    self.changed()
                }
            })
        }
    }
    /// The last one to let go may not be on the main thread.
    isolated deinit { watching.forEach(NotificationCenter.default.removeObserver) }

    func open() async -> MicTrouble? {
        if isOn { return nil }
        opening += 1
        let mine = opening
        guard let recognizer, recognizer.supportsOnDeviceRecognition else { return .notOnThisPhone }
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) } }
        guard speech == .authorized, await AVAudioApplication.requestRecordPermission() else { return .refused }
        // Stop was tapped while iOS asked.
        guard mine == opening else { return nil }
        do {
            // Music keeps playing. It's only turned down while the app talks.
            try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothHFP, .defaultToSpeaker])
            try AVAudioSession.sharedInstance().setActive(true)
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return .busy }
            begin()
            let sink = sink
            tapped = true
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable b, _ in sink.take(b) }
            engine.prepare()
            try engine.start()
            return nil
        } catch {
            close()
            return .busy
        }
    }

    private let sink = Sink()
    /// The tap runs on the sound's own thread, so what it writes to is behind a lock.
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var current: SFSpeechAudioBufferRecognitionRequest?
        var request: SFSpeechAudioBufferRecognitionRequest? {
            get { lock.withLock { current } }
            set { lock.withLock { current = newValue } }
        }
        func take(_ b: AVAudioPCMBuffer) { lock.withLock { current?.append(b) } }
    }

    private func begin() {
        turn += 1
        words = ""
        let mine = turn, r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true
        r.shouldReportPartialResults = true
        r.taskHint = .confirmation
        r.contextualStrings = ["done", "missed", "reps", "skip rest", "undo", "8 reps", "10 reps", "12 reps", "start", "stop"]
        request = r
        sink.request = r
        began = .now
        task = recognizer?.recognitionTask(with: r) { @Sendable [weak self] result, error in
            let said = result?.bestTranscription.formattedString, over = error != nil || result?.isFinal == true
            Task { @MainActor in self?.got(said, over: over, turn: mine) }
        }
    }

    private func got(_ said: String?, over: Bool, turn mine: Int) {
        guard mine == turn, request != nil else { return }
        if let said, !said.isEmpty, said != words {
            words = said
            voice(true)
            pause?.cancel()
            pause = Task { [weak self] in
                try? await Task.sleep(for: .seconds(0.8))
                if !Task.isCancelled { self?.finishSentence() }
            }
        } else if over {
            failures = words.isEmpty && Date.now.timeIntervalSince(began) < 0.5 ? failures + 1 : 0
            if failures > 3 { failures = 0; close(); changed() } else { finishSentence() }
        }
    }

    private func finishSentence() {
        let said = words
        pause?.cancel()
        endSentence()
        voice(false)
        if engine.isRunning { begin() }
        if !said.isEmpty { heard(said) }
    }

    private func endSentence() {
        turn += 1
        request?.endAudio()
        task?.cancel()
        request = nil; task = nil; sink.request = nil
        words = ""
    }

    func close() {
        opening += 1
        pause?.cancel()
        endSentence()
        // Asking for the input wakes the microphone's hardware, so not without need.
        if tapped { engine.stop(); engine.inputNode.removeTap(onBus: 0); tapped = false }
        voice(false)
    }

    func rest() {
        close()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Apple's own voice, made on the phone.
@MainActor final class PhoneMouth: NSObject, Mouth, AVSpeechSynthesizerDelegate {
    private let talker = AVSpeechSynthesizer()
    private var waiting: CheckedContinuation<Void, Never>?

    override init() {
        super.init()
        talker.delegate = self
    }

    func say(_ text: String) async {
        hush()
        Self.takeSound()
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.best
        // A phone call can stop it halfway without a word. Nobody should wait for the rest.
        let limit = Task { [weak self] in try? await Task.sleep(for: .seconds(8 + Double(text.count) * 0.2)); if !Task.isCancelled { self?.hush() } }
        await withCheckedContinuation { waiting = $0; talker.speak(u) }
        limit.cancel()
    }

    static func takeSound() {
        // Music goes down while it talks. Keeping the same kind of session avoids a gap in headphones.
        let audio = AVAudioSession.sharedInstance()
        if audio.category == .playAndRecord { try? audio.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .allowBluetoothHFP, .defaultToSpeaker]) }
        else { try? audio.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers]) }
        try? audio.setActive(true)
    }

    /// The best one they've downloaded in Settings. A new iPhone only has the plain one.
    private static var best: AVSpeechSynthesisVoice? {
        let plain = AVSpeechSynthesisVoice(language: "en-US")
        let better = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "en-US" && $0.quality.rawValue > (plain?.quality.rawValue ?? 0) }
        return better.max { $0.quality.rawValue < $1.quality.rawValue } ?? plain
    }

    func hush() {
        if talker.isSpeaking { talker.stopSpeaking(at: .immediate) }
        done()
    }
    private func done() { let w = waiting; waiting = nil; w?.resume() }

    nonisolated func speechSynthesizer(_: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { let said = u.speechString; Task { @MainActor in self.finished(said) } }
    private func finished(_ said: String) { if !talker.isSpeaking { done() } }
}

#if DEBUG
/// `-ears script`: hears the phrases in `HEARD`, one each time it starts listening, so tests never open the Mac's own microphone.
/// `""` is silence. `-ears refused`, `busy` and `none` are the three ways it can fail.
@MainActor final class ScriptedEars: Ears {
    var heard: (String) -> Void = { _ in }
    var voice: (Bool) -> Void = { _ in }
    var changed: () -> Void = {}
    private(set) var isOn = false
    private var job: Task<Void, Never>?
    private var phrases = ProcessInfo.processInfo.environment["HEARD"].flatMap { try? JSON(parsing: $0) }?.array?.compactMap(\.string) ?? []
    private let kind: String

    init(_ kind: String) { self.kind = kind }

    func open() async -> MicTrouble? {
        switch kind { case "refused": return .refused; case "busy": return .busy; case "none": return .notOnThisPhone; default: break }
        guard !isOn else { return nil }
        isOn = true
        listen()
        return nil
    }
    private func listen() {
        guard !phrases.isEmpty else { return }
        job = Task {
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, isOn else { return }
            let said = phrases.removeFirst()
            if !said.isEmpty { voice(true); try? await Task.sleep(for: .seconds(0.6)); voice(false); if Task.isCancelled { return }; heard(said) }
            if isOn { listen() }
        }
    }
    func close() { job?.cancel(); isOn = false }
    func rest() { close() }
}
#endif

/// Takes as long as talking would, without a sound.
@MainActor final class SilentMouth: Mouth {
    private var job: Task<Void, Never>?
    func say(_ text: String) async {
        hush()
        let j = Task { _ = try? await Task.sleep(for: .seconds(max(2, 0.5 + Double(text.count) * 0.05))) }
        job = j
        await j.value
    }
    func hush() { job?.cancel() }
}
