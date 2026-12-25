import Foundation
import Observation

/// Keeps your Mac up to date, so the coach there can text first while the app is closed.
/// One way only: the phone sends how things stand and gets back texts and notes. Nothing here waits for the Mac.
@MainActor @Observable
final class MacLink {
    /// What the Mac said it can do, the last time it answered.
    struct Reach: Codable, Equatable { var at: Date; var push: Bool }
    /// A text the coach sent from the Mac.
    struct Text: Equatable, Sendable { var id: String; var at: Date; var text: String; var note: String? }

    private(set) var reach: Reach?

    @ObservationIgnored private let server: CoachServer
    @ObservationIgnored private let session: URLSession
    @ObservationIgnored private let saved: UserDefaults
    @ObservationIgnored var store: () -> Store? = { nil }
    @ObservationIgnored var onTexts: ([Text]) -> Void = { _ in }
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var lastSent: JSON?
    /// The app is in front right now.
    @ObservationIgnored var isOpen: () -> Bool = { false }
    /// This phone wants no texts any more.
    @ObservationIgnored var isOff: () -> Bool = { false }
    @ObservationIgnored private let delay: Double

    private static let reachKey = "macReach" + Sandbox.suffix, tokenKey = "pushToken" + Sandbox.suffix, seenKey = "macTexts" + Sandbox.suffix, usedKey = "lastUsed" + Sandbox.suffix, doneKey = "macDone" + Sandbox.suffix

    init(server: CoachServer = .shared, session: URLSession = URLSession(configuration: .ephemeral), saved: UserDefaults = .standard, delay: Double = 15) {
        self.delay = delay
        self.server = server; self.session = session; self.saved = saved
        reach = saved.data(forKey: Self.reachKey).flatMap { try? JSONDecoder().decode(Reach.self, from: $0) }
    }

    /// The Mac has heard from this phone lately and can text it, so the phone needn't look in by itself in the background.
    var isLookingAfterThem: Bool { server.address() != nil && pushToken != nil && reach?.push == true && reach!.at.timeIntervalSinceNow > -86400 }

    /// This phone's address at Apple. It can change, and comes again each time the app starts.
    var pushToken: String? {
        get { saved.string(forKey: Self.tokenKey) }
        set { if newValue != pushToken { saved.set(newValue, forKey: Self.tokenKey); changed() } }
    }
    /// They have the app open right now.
    func used() { saved.set(Date.now, forKey: Self.usedKey) }

    private var seen: [String] { saved.stringArray(forKey: Self.seenKey) ?? [] }
    /// True the first time only, whether it came as a notification or from the Mac.
    func isNew(_ id: String) -> Bool { !seen.contains(id) }
    func tookIn(_ id: String) { if isNew(id) { saved.set(Array((seen + [id]).suffix(60)), forKey: Self.seenKey) } }

    /// Taken over from the Mac completely, so it can let go of them. One that only came as a notification isn't: its note is still there.
    var done: [String] { saved.stringArray(forKey: Self.doneKey) ?? [] }
    private func finish(_ texts: [Text]) {
        let ids = texts.filter { !isNew($0.id) && ($0.note == nil || !isNew($0.id + "-note")) }.map(\.id).filter { !done.contains($0) }
        if !ids.isEmpty { saved.set(Array((done + ids).suffix(60)), forKey: Self.doneKey) }
    }

    // MARK: Sending

    /// Something was saved. Sent a little later, so a set logged every minute doesn't mean a message every second.
    func changed() {
        guard server.address() != nil else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            guard let delay = self?.delay else { return }
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            // Sending is no longer something the next change may cancel.
            waiting = nil
            await send()
        }
    }

    /// Returns once what's here now has been sent, or couldn't be. `seconds` is how long the Mac gets to answer.
    func send(within seconds: Double = 20) async {
        waiting?.cancel()
        waiting = nil
        again = true
        if sending == nil {
            sending = Task {
                var reached = true
                while again, !Task.isCancelled { again = false; reached = await sendOnce(seconds) }
                if reached, !Task.isCancelled { await server.renewPass(session) }
                sending = nil
            }
        }
        await sending?.value
    }

    /// False when the Mac didn't answer.
    private func sendOnce(_ seconds: Double) async -> Bool {
        guard let address = server.address(), let store = store(), !store.isDemo, store.profile.onboarded else { return true }
        // Or the Mac would think the app had been closed since it was opened.
        if isOpen() { used() }
        let body = Self.letter(store, used: saved.object(forKey: Self.usedKey) as? Date ?? .distantPast, token: pushToken, have: done, off: isOff())
        guard body != lastSent || (reach?.at ?? .distantPast).timeIntervalSinceNow < -600 else { return true }
        var r = URLRequest(url: address.appending(path: "nines/phone"))
        r.httpMethod = "PUT"
        r.timeoutInterval = seconds
        r.httpBody = body.data
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        guard let (d, response) = try? await session.data(for: r), let http = response as? HTTPURLResponse else { return false }
        // Not if they stopped using this Mac, or erased everything, in the meantime.
        guard !Task.isCancelled, http.statusCode == 200, http.value(forHTTPHeaderField: "x-nines-server") == "ok", let j = try? JSON(parsing: d), server.address() == address else { return true }
        lastSent = body
        reach = Reach(at: .now, push: j["push"]?.bool ?? false)
        saved.set(try? JSONEncoder().encode(reach), forKey: Self.reachKey)
        let texts = (j["texts"]?.array ?? []).compactMap { t -> Text? in
            guard let id = t["id"]?.string, let text = t["text"]?.string, let at = t["at"]?.string.flatMap(Dates.parse) else { return nil }
            return Text(id: id, at: at, text: text, note: t["note"]?.string)
        }
        if !texts.isEmpty { onTexts(texts); finish(texts) }
        return true
    }

    /// Erases the Mac's copy. Called before its name is forgotten, or with the old name once there's a new one.
    /// Which texts were taken in stays known: they may still be on the Lock Screen, and would land in the chat again.
    func forget(at old: URL? = nil) {
        waiting?.cancel()
        waiting = nil
        lastSent = nil; reach = nil
        saved.removeObject(forKey: Self.reachKey)
        // What's on its way must not arrive after this.
        let last = sending
        last?.cancel()
        guard let address = old ?? server.address() else { return }
        var r = URLRequest(url: address.appending(path: "nines/phone"))
        r.httpMethod = "DELETE"
        r.timeoutInterval = 20
        Task { [session] in
            await last?.value
            _ = try? await session.data(for: r)
        }
    }

    /// Everything the coach on the Mac gets to know.
    static func letter(_ store: Store, used: Date, token: String?, have: [String], off: Bool = false, zone: TimeZone = .current) -> JSON {
        let p = store.prefs
        return .obj([
            "used": .string(used.formatted(.iso8601)), "zone": .string(zone.identifier), "wanted": .bool(p.proactive && p.notifications && !off),
            "model": .string(ClaudeClient.model), "effort": .string(p.effort), "version": .string(ClaudeClient.version), "betas": .string(ClaudeClient.betas),
            "system": .string(Prompt.system), "context": .string(Snapshot(store: store).away), "busy": .bool(store.activeSession != nil || store.activePrep != nil),
            "push": token.map { JSON.obj(["token": .string($0), "topic": .string(Bundle.main.bundleIdentifier ?? ""), "sandbox": .bool(isTestService)]).with("sound", p.playsMessageSound ? "message.caf" : nil) },
            "have": .array(have.map(JSON.string)),
        ])
    }

    /// Copies from Xcode get their pushes from Apple's test service, and TestFlight and the App Store from the real one.
    static let isTestService: Bool = {
        #if targetEnvironment(simulator)
        true
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: url) else { return false }
        return String(decoding: d, as: UTF8.self).contains(/<key>aps-environment<\/key>\s*<string>development/)
        #endif
    }()
}

private extension JSON {
    func with(_ key: String, _ value: JSON?) -> JSON { var j = self; j[key] = value; return j }
}

extension Snapshot {
    /// For the coach on the Mac, which can't look anything up: what it would have asked for, written out. Says nothing about the time now.
    var away: String {
        // Its first line is the clock.
        var lines = ["How things stood on \(today.key):"] + brief.split(separator: "\n").dropFirst().map(String.init)
        if store.plan != nil {
            lines.append("\nThe coming week:")
            for n in 0..<7 {
                let day = today.adding(n), due = store.due(on: day, today: today)
                lines.append("- \(Self.weekday(day)) \(day.key): " + (due.isEmpty ? "nothing" : due.map { $0.commitment.title + ($0.commitment.detail.map { " (\($0))" } ?? "") + (n == 0 ? " - \(Self.word($0.outcome))" : "") }.joined(separator: "; ")))
            }
            lines.append("\nThe last two weeks:")
            for n in 1...14 {
                let day = today.adding(-n), due = store.due(on: day, today: today)
                if !due.isEmpty { lines.append("- \(Self.weekday(day)) \(day.key): " + due.map { d in "\(d.commitment.title) \(Self.word(d.outcome))" + (store.entry(d.commitment.id, on: day)?.note.map { " (\($0))" } ?? "") }.joined(separator: "; ")) }
            }
        }
        let set = store.checkIns.filter { !$0.delivered }.sorted { $0.at < $1.at }.prefix(12)
        if !set.isEmpty { lines.append("\nCheck-ins the phone will show by itself:\n" + set.map { "- \(Self.time($0.at)): \($0.message)" + ($0.repeatDays.map { " (every \($0) days)" } ?? "") }.joined(separator: "\n")) }
        let talk = store.chat.filter { $0.role == .user || $0.role == .coach }.suffix(30)
        if !talk.isEmpty { lines.append("\nThe latest in the chat, oldest first:\n" + talk.map { "- \(Self.time($0.at)) \($0.role == .user ? "Them" : "You"): \($0.text.isEmpty ? "(sent a file)" : String($0.text.prefix(600)))" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    private static func weekday(_ d: Day) -> String { d.date.formatted(.dateTime.weekday(.abbreviated)) }
    private static func time(_ d: Date) -> String { d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour(.twoDigits(amPM: .omitted)).minute()) }
}
