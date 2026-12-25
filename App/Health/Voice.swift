import AVFoundation
import Observation
import Speech

/// Push to talk, for when your hands are chalky.
@MainActor @Observable
final class Voice {
    private(set) var isListening = false
    private(set) var text = ""
    private(set) var problem: String?

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    func start() async {
        problem = nil
        text = ""
        let speech = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { @Sendable in c.resume(returning: $0) } }
        guard speech == .authorized, await AVAudioApplication.requestRecordPermission() else {
            problem = "Turn on the microphone and speech recognition for \(Brand.name) in Settings."
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { problem = "Speech recognition isn't available right now."; return }
        do {
            let audio = AVAudioSession.sharedInstance()
            // Music keeps playing, just quieter.
            try audio.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .allowBluetoothHFP, .defaultToSpeaker])
            try audio.setActive(true)
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.shouldReportPartialResults = true
            r.addsPunctuation = true
            r.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            let input = engine.inputNode, format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { problem = "No microphone found."; return }
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { b, _ in r.append(b) }
            engine.prepare()
            try engine.start()
            request = r
            isListening = true
            task = recognizer.recognitionTask(with: r) { @Sendable [weak self] result, error in
                let heard = result?.bestTranscription.formattedString
                let ended = error != nil || result?.isFinal == true
                Task { @MainActor in
                    if let heard { self?.text = heard }
                    if ended { self?.finish() }
                }
            }
        } catch {
            finish()
            problem = "Couldn't start listening."
        }
    }

    @discardableResult
    func stop() -> String {
        let said = text
        finish()
        return said
    }

    private func finish() {
        guard isListening || engine.isRunning else { return }
        isListening = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
