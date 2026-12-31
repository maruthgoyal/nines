import AVFoundation
import CryptoKit

/// The coach's voice, which our server gets from a machine of ours. A line is kept on the phone after its first time, so it's
/// said at once from then on. The phone's own voice takes over with no signal, or when the other one is late.
@MainActor final class CoachMouth: Mouth {
    /// Nothing while nobody is signed in.
    var server: () -> Server? = { nil }

    private static let rate = 24_000.0
    /// A new version of the app starts over, in case the voice changed.
    nonisolated private static let folder = URL.cachesDirectory.appending(path: "voice-\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0")")
    private let spare: Mouth
    private let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
    private var job: Task<Bool, Never>?
    private var fetching: Task<Void, Never>?
    /// After trouble it isn't asked again for a while.
    private var offUntil = Date.distantPast
    /// The server may still be asleep before the first line.
    private var isAwake = false

    init(spare: Mouth? = nil) {
        self.spare = spare ?? PhoneMouth()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    /// Wakes the server, and gets the numbers that have to come right on the second.
    func prepare() {
        guard fetching == nil, let server = server() else { return }
        fetching = Task { [weak self] in
            Self.tidy()
            for n in 1...5 where Self.kept("\(n)") == nil {
                guard (try? await Self.fetch("\(n)", from: server) { _ in }) != nil else { break }
            }
            self?.fetching = nil
        }
    }

    func say(_ text: String) async {
        hush()
        let j = Task { await speak(text) }
        job = j
        // A phone call can stop it halfway without a word. Nobody should wait for the rest.
        let limit = Task { [weak self] in try? await Task.sleep(for: .seconds(8 + Double(text.count) * 0.2)); if !Task.isCancelled, self?.job == j { self?.hush() } }
        let said = await j.value
        limit.cancel()
        if !said, !j.isCancelled, !Task.isCancelled { await spare.say(text) }
    }

    func hush() {
        job?.cancel(); job = nil
        silence()
        spare.hush()
    }
    private func silence() { if engine.isRunning { player.stop(); engine.stop() } }

    /// False when nothing could be heard, so the other voice can say it.
    private func speak(_ text: String) async -> Bool {
        if let whole = Self.kept(text) {
            guard begin() else { return false }
            play(whole)
            return await finish()
        }
        // A number in a countdown can't wait.
        guard text.count > 2, offUntil < .now, let server = server() else { return false }
        var started = false, late = false
        let get = Task { [weak self] in
            try await Self.fetch(text, from: server) { piece in
                guard let self, !Task.isCancelled else { return }
                if !started { started = self.begin() }
                if started { self.play(piece) }
            }
        }
        let patience = Task { try? await Task.sleep(for: .seconds(isAwake ? 1.5 : 3)); if !Task.isCancelled, !started { late = true; get.cancel() } }
        let whole: Void? = await withTaskCancellationHandler { try? await get.value } onCancel: { get.cancel() }
        patience.cancel()
        if Task.isCancelled { return true }
        if whole != nil { isAwake = true } else { offUntil = .now.addingTimeInterval(late ? 20 : 120) }
        return started ? await finish() : false
    }

    private func begin() -> Bool {
        PhoneMouth.takeSound()
        engine.prepare()
        do { try engine.start() } catch { return false }
        player.play()
        return true
    }
    private func play(_ d: Data) { if engine.isRunning, let b = buffer(d) { player.scheduleBuffer(b, completionHandler: nil) } }
    /// Waits until the last of it was heard. Stopping the player ends the wait too.
    private func finish() async -> Bool {
        if engine.isRunning, let end = buffer(Data(count: 4800)) { _ = await player.scheduleBuffer(end, completionCallbackType: .dataPlayedBack) }
        if !Task.isCancelled { silence() }
        return true
    }

    /// Whole numbers from the server, 16 bits each, as the sound engine wants them.
    private func buffer(_ d: Data) -> AVAudioPCMBuffer? {
        let n = d.count / 2
        guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        b.frameLength = AVAudioFrameCount(n)
        let out = b.floatChannelData![0]
        d.withUnsafeBytes { raw in for i in 0..<n { out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768 } }
        return b
    }

    // MARK: Lines

    /// Hands over the sound as it comes in, and keeps the line once all of it is there.
    private static func fetch(_ text: String, from server: Server, piece: @MainActor (Data) -> Void) async throws {
        let (bytes, response) = try await server.session.bytes(for: server.request("POST", "/v1/voice", JSON.obj(["text": .string(text)]).data))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var whole = Data(), next = Data()
        // A fifth of a second at a time.
        for try await b in bytes {
            next.append(b)
            if next.count == 9600 { piece(next); whole += next; next.removeAll(keepingCapacity: true) }
        }
        if next.count > 1 { piece(next); whole += next }
        guard whole.count > 1 else { throw URLError(.zeroByteResource) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? whole.write(to: file(text), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    nonisolated private static func file(_ text: String) -> URL {
        folder.appending(path: SHA256.hash(data: Data(text.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() + ".pcm")
    }
    nonisolated static func kept(_ text: String) -> Data? { try? Data(contentsOf: file(text)) }

    /// Keeps the newest 300 lines, about 50 MB, and none from older versions of the app.
    nonisolated private static func tidy() {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: .cachesDirectory, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("voice-") && f.lastPathComponent != folder.lastPathComponent { try? fm.removeItem(at: f) }
        func age(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        let all = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []).sorted { age($0) > age($1) }
        for f in all.dropFirst(300) { try? fm.removeItem(at: f) }
    }
    /// The lines say what someone trained and cooked, so they go when the account leaves this phone.
    nonisolated static func forget() { try? FileManager.default.removeItem(at: folder) }
}
