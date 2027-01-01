import AVFoundation
import OSLog
import UIKit

/// The coach's voice, made on this iPhone. Kokoro talks. When it can't, or is late, Phonon does, and after that the phone's own voice.
@MainActor final class CoachMouth: Mouth {
    private let spare: Mouth
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private var job: Task<Bool, Never>?

    /// One way to talk. They're tried in order, and normally only one is in memory.
    private final class Voice {
        let make: @Sendable () async throws -> Talker
        var talker: Talker?, loading: Task<Void, Never>?, since = Date.distantPast
        /// After trouble it isn't tried again for a while, and longer each time.
        var offUntil = Date.distantPast, troubles = 0
        init(_ make: @escaping @Sendable () async throws -> Talker) { self.make = make }
    }
    private let voices: [Voice]
    var talker: Talker? { voices.lazy.compactMap(\.talker).first }
    /// Someone may want it soon. Without that it's let go again.
    private var isWanted = false, warming: Task<Void, Never>?
    /// The end of a countdown, made ahead of time, because a number has to come right on its second.
    private var numbers: [String: [Float]] = [:], numbersBy = Int.max
    private var watching: NSObjectProtocol?
    private var lines = 0, spares = 0

    init(spare: Mouth? = nil, voices: [@Sendable () async throws -> Talker] = [{ try await Kokoro() }, { try await Phonon() }]) {
        self.spare = spare ?? PhoneMouth()
        self.voices = voices.map { Voice($0) }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        #if DEBUG
        if Sound.isQuiet { engine.mainMixerNode.outputVolume = 0 }
        #endif
        watching = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.memoryIsLow() } }
    }
    isolated deinit { watching.map(NotificationCenter.default.removeObserver) }

    // MARK: Loading

    func prepare() {
        isWanted = true
        if let i = voices.firstIndex(where: { $0.offUntil < .now }) { load(i) }
    }

    /// Lets iOS do its slow part, once after every update of the app or of iOS. One after the other, and neither stays.
    func warmUp() {
        guard warming == nil, UserDefaults.standard.string(forKey: Self.key) != Self.version else { return }
        warming = Task(priority: .utility) {
            defer { warming = nil }
            for i in voices.indices {
                load(i)
                await voices[i].loading?.value
                if isWanted { return }
            }
            UserDefaults.standard.set(Self.version, forKey: Self.key)
        }
    }

    func letGo() {
        isWanted = false
        voices.forEach { $0.talker = nil }
    }

    private func memoryIsLow() {
        guard voices.contains(where: { $0.talker != nil || $0.loading != nil }) else { return }
        for v in voices { v.talker = nil; v.offUntil = .now.addingTimeInterval(60) }
    }

    private func load(_ i: Int) {
        let v = voices[i]
        guard v.talker == nil, v.loading == nil, v.offUntil < .now else { return }
        v.since = .now
        v.loading = Task(priority: isWanted ? .userInitiated : .utility) {
            let made = try? await v.make()
            v.loading = nil
            guard let made else {
                v.offUntil = .now.addingTimeInterval(120)
                Self.log.error("Voice \(i + 1, privacy: .public) didn't load")
                if isWanted { prepare() }
                return
            }
            Self.log.notice("Voice \(i + 1, privacy: .public) loaded in \(-v.since.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public) s")
            // Nobody waits for it now, the phone ran out of memory, or a better one came first.
            guard isWanted, v.offUntil < .now, !voices[..<i].contains(where: { $0.talker != nil }) else { return }
            v.talker = made
            voices[(i + 1)...].forEach { $0.talker = nil }
            guard numbersBy > i else { return }
            numbersBy = i
            for n in 1...5 { if let s = await Self.number(n, made), numbersBy == i { numbers["\(n)"] = s } }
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

    /// False when nothing could be heard, so the phone's voice can say it.
    private func speak(_ text: String) async -> Bool {
        let asked = Date.now
        if let whole = numbers[text] { return begin() && play(whole) ? await finish() : false }
        while !Task.isCancelled {
            prepare()
            // A number in a countdown can't wait.
            guard text.count > 2 else { return false }
            // Loading again is quick. The first time may not be, and then not every line has to find that out.
            while talker == nil, let since = voices.filter({ $0.loading != nil }).map(\.since).min(), min(asked, since).timeIntervalSinceNow > -Self.patience, !Task.isCancelled { try? await Task.sleep(for: .seconds(0.02)) }
            guard !Task.isCancelled else { return true }
            guard let i = voices.firstIndex(where: { $0.talker != nil }), let talker = voices[i].talker else {
                // The next one gets ready for the lines after this.
                if let stuck = voices.firstIndex(where: { $0.loading != nil }), stuck + 1 < voices.count { load(stuck + 1) }
                return false
            }
            // One that only just loaded still gets a fair try.
            switch await speak(text, talker, asked, within: max(1, Self.patience + asked.timeIntervalSinceNow)) {
            case .said: voices[i].troubles = 0; return Task.isCancelled ? true : await finish()
            case .late: turnOff(i)
            case .broke: if i + 1 < voices.count { turnOff(i) } else { return false }
            }
        }
        return true
    }
    private func turnOff(_ i: Int) {
        voices[i].troubles += 1
        voices[i].talker = nil
        voices[i].offUntil = .now.addingTimeInterval(20 * Double(min(30, voices[i].troubles * voices[i].troubles)))
        Self.log.error("Voice \(i + 1, privacy: .public) is off for a while")
    }

    private enum Try { case said, late, broke }
    private func speak(_ text: String, _ talker: Talker, _ asked: Date, within limit: Double) async -> Try {
        var started = false, isLate = false
        let make = Task {
            for try await piece in talker.say(Aloud.words(text)) where !piece.isEmpty {
                try Task.checkCancellation()
                if !started {
                    guard begin() else { throw CancellationError() }
                    started = true
                    Self.log.notice("Started after \(-asked.timeIntervalSinceNow, format: .fixed(precision: 2), privacy: .public) s, phone \(UIApplication.shared.isProtectedDataAvailable ? "open" : "locked", privacy: .public)")
                }
                play(piece)
            }
        }
        let late = Task { try? await Task.sleep(for: .seconds(limit)); if !Task.isCancelled, !started { isLate = true; make.cancel() } }
        _ = await withTaskCancellationHandler { await make.result } onCancel: { make.cancel() }
        late.cancel()
        return started || Task.isCancelled ? .said : isLate ? .late : .broke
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
