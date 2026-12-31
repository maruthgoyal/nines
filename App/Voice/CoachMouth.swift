import AVFoundation
import OSLog
import UIKit

/// The coach's voice, made on this iPhone. The phone's own voice takes over while this one is still loading, or when it's late.
@MainActor final class CoachMouth: Mouth {
    private let spare: Mouth
    private let make: @Sendable () async throws -> Talker
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private var job: Task<Bool, Never>?

    private(set) var talker: Talker?
    private var loading: Task<Void, Never>?, loadingSince = Date.distantPast
    /// Someone may want it soon. Without that it's let go again.
    private var isWanted = false
    /// Loading it again takes seconds on this phone, so it's better kept.
    private var isSlow = false
    /// After trouble it isn't tried again for a while.
    private var offUntil = Date.distantPast
    /// The end of a countdown, made ahead of time, because a number has to come right on its second.
    private var numbers: [String: [Float]] = [:]
    private var watching: NSObjectProtocol?
    private var lines = 0, spares = 0

    init(spare: Mouth? = nil, make: @escaping @Sendable () async throws -> Talker = { try await Phonon() }) {
        self.spare = spare ?? PhoneMouth()
        self.make = make
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        #if DEBUG
        if Sound.isQuiet { engine.mainMixerNode.outputVolume = 0 }
        #endif
        watching = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.memoryIsLow() } }
    }
    isolated deinit { watching.map(NotificationCenter.default.removeObserver) }

    // MARK: Loading

    func prepare() { isWanted = true; load() }

    /// Lets iOS do its slow part, once after every update of the app or of iOS.
    func warmUp() {
        guard UserDefaults.standard.string(forKey: Self.key) != Self.version else { return }
        load()
    }

    func letGo() {
        isWanted = false
        if loading == nil, !isSlow { talker = nil }
    }

    private func memoryIsLow() {
        guard talker != nil else { return }
        talker = nil
        offUntil = .now.addingTimeInterval(60)
    }

    private func load() {
        guard talker == nil, loading == nil, offUntil < .now else { return }
        loadingSince = .now
        let isFirst = UserDefaults.standard.string(forKey: Self.key) != Self.version, make = make
        loading = Task(priority: isWanted ? .userInitiated : .utility) {
            let made = try? await make()
            loading = nil
            guard let made else { offUntil = .now.addingTimeInterval(120); Self.log.error("Didn't load"); return }
            let took = Date.now.timeIntervalSince(loadingSince)
            Self.log.notice("\(isFirst ? "First load" : "Load", privacy: .public) \(took, format: .fixed(precision: 2), privacy: .public) s")
            UserDefaults.standard.set(Self.version, forKey: Self.key)
            if !isFirst { isSlow = took > 2 }
            guard isWanted || isSlow else { return }
            talker = made
            for n in 1...5 where numbers["\(n)"] == nil { numbers["\(n)"] = await Self.number(n, made) }
        }
    }

    private static let key = "voiceReadyFor"
    private static let version = "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") \(ProcessInfo.processInfo.operatingSystemVersionString)"
    /// Times and counts only. Never the lines, which say what someone trained and cooked.
    private static let log = Logger(subsystem: "voice", category: "timing")

    private static func number(_ n: Int, _ talker: Talker) async -> [Float]? {
        var all: [Float] = []
        do { for try await piece in talker.say(Aloud.words("\(n)")) { all += piece } } catch { return nil }
        // Without the quiet before it.
        let start = all.firstIndex { abs($0) > 0.02 } ?? 0
        return all.isEmpty ? nil : Array(all[max(0, start - 480)...])
    }

    // MARK: Talking

    func say(_ text: String) async {
        hush()
        let j = Task { await speak(text) }
        job = j
        // A phone call can stop it halfway without a word. Nobody should wait for the rest.
        let limit = Task { [weak self] in try? await Task.sleep(for: .seconds(8 + Double(text.count) * 0.2)); if !Task.isCancelled, self?.job == j { self?.hush() } }
        let said = await j.value
        limit.cancel()
        guard !j.isCancelled, !Task.isCancelled else { return }
        lines += 1
        if !said {
            spares += 1
            Self.log.notice("The iPhone's voice said \(self.spares, privacy: .public) of \(self.lines, privacy: .public) lines")
            await spare.say(text)
        }
    }

    func hush() {
        job?.cancel(); job = nil
        silence()
        spare.hush()
    }
    private func silence() { if engine.isRunning { player.stop(); engine.stop() } }

    /// How long a line may take to start.
    private static let patience = 1.5

    /// False when nothing could be heard, so the other voice can say it.
    private func speak(_ text: String) async -> Bool {
        let asked = Date.now
        if let whole = numbers[text] { return begin() && play(whole) ? await finish() : false }
        prepare()
        // A number in a countdown can't wait.
        guard text.count > 2, offUntil < .now else { return false }
        // Loading it again is quick. The first time isn't, and then not every line has to find that out.
        while talker == nil, loading != nil, min(asked.timeIntervalSinceNow, loadingSince.timeIntervalSinceNow) > -Self.patience, !Task.isCancelled { try? await Task.sleep(for: .seconds(0.02)) }
        guard !Task.isCancelled else { return true }
        guard let talker else { return false }

        var started = false
        let make = Task {
            for try await piece in talker.say(Aloud.words(text)) {
                try Task.checkCancellation()
                if !started {
                    guard begin() else { throw CancellationError() }
                    started = true
                    Self.log.notice("Started after \(-asked.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public) s, phone \(UIApplication.shared.isProtectedDataAvailable ? "open" : "locked", privacy: .public)")
                }
                play(piece)
            }
        }
        let late = Task { try? await Task.sleep(for: .seconds(Self.patience + asked.timeIntervalSinceNow)); if !Task.isCancelled, !started { make.cancel(); offUntil = .now.addingTimeInterval(20) } }
        _ = await withTaskCancellationHandler { await make.result } onCancel: { make.cancel() }
        late.cancel()
        if Task.isCancelled { return true }
        return started ? await finish() : false
    }

    private func begin() -> Bool {
        PhoneMouth.takeSound()
        engine.prepare()
        do { try engine.start() } catch { return false }
        player.play()
        return true
    }
    @discardableResult private func play(_ samples: [Float]) -> Bool {
        guard engine.isRunning, !samples.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return false }
        b.frameLength = b.frameCapacity
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        player.scheduleBuffer(b, completionHandler: nil)
        return true
    }
    /// Waits until the last of it was heard. Stopping the player ends the wait too.
    private func finish() async -> Bool {
        if engine.isRunning, let end = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 2400) {
            end.frameLength = 2400
            end.floatChannelData![0].update(repeating: 0, count: 2400)
            _ = await player.scheduleBuffer(end, completionCallbackType: .dataPlayedBack)
        }
        if !Task.isCancelled { silence() }
        return true
    }
}
