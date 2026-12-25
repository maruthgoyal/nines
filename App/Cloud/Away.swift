import Foundation

/// Tells the server how things stand, so the coach there can text first while the app is closed (`Backend/internal/nines/away.go`).
/// Only when they want that: with it off, or without notifications, nothing is sent and the server's copy is erased.
@MainActor
final class Away {
    /// Something the coach wrote while the app was closed.
    struct Text: Equatable, Sendable { var id: String; var at: Date; var text: String; var note: String? }

    var store: () -> Store? = { nil }
    var onTexts: ([Text]) -> Void = { _ in }
    /// The app is in front right now.
    var isOpen: () -> Bool = { false }

    private let call: (String, String, JSON?) async throws -> Data
    private let saved: UserDefaults
    private let delay: Double
    private var waiting: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var again = false
    private var last: (letter: JSON, at: Date)?

    private static let tokenKey = "pushToken" + Sandbox.suffix, usedKey = "lastUsed" + Sandbox.suffix, doneKey = "awayDone" + Sandbox.suffix, onKey = "awayOn" + Sandbox.suffix

    init(saved: UserDefaults = .standard, delay: Double = 15, call: @escaping (String, String, JSON?) async throws -> Data) { self.saved = saved; self.delay = delay; self.call = call }

    /// This phone's address at Apple. It can change, and comes again each time the app starts.
    var pushToken: String? {
        get { saved.string(forKey: Self.tokenKey) }
        set { if newValue != pushToken { saved.set(newValue, forKey: Self.tokenKey); changed() } }
    }
    /// When the server last said it can text this phone. The phone then needn't look in by itself in the background.
    private var heard: Date? { get { saved.object(forKey: Self.onKey) as? Date } set { saved.set(newValue, forKey: Self.onKey) } }
    var isLookingAfterThem: Bool { (heard ?? .distantPast).timeIntervalSinceNow > -86400 }

    func used() { saved.set(Date.now, forKey: Self.usedKey) }

    /// In the chat, and what the coach noted for itself has been passed on. The server can let go of these.
    private(set) var done: [String] {
        get { saved.stringArray(forKey: Self.doneKey) ?? [] }
        set { saved.set(Array(newValue.suffix(60)), forKey: Self.doneKey) }
    }
    func finish(_ id: String) { if !done.contains(id) { done.append(id) } }

    /// Signed out, which erases the server's copy as well.
    func forget() {
        waiting?.cancel()
        waiting = nil; heard = nil; last = nil
    }

    /// Something was saved. Sent a little later, so a set logged every minute doesn't mean a message every second.
    func changed() {
        waiting?.cancel()
        waiting = Task { [weak self, delay] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            waiting = nil
            await send()
        }
    }

    /// Returns once what's here now has been sent, or couldn't be.
    func send() async {
        waiting?.cancel()
        waiting = nil
        again = true
        if sending == nil {
            sending = Task {
                while again { again = false; await sendOnce() }
                sending = nil
            }
        }
        await sending?.value
    }

    private func sendOnce() async {
        guard let store = store(), !store.isDemo, store.profile.onboarded else { return }
        if isOpen() { used() }
        guard store.prefs.proactive, store.prefs.notifications, let pushToken else {
            guard heard != nil, (try? await call("DELETE", "/v1/away", nil)) != nil else { return }
            heard = nil; last = nil
            return
        }
        let letter = Self.letter(store, used: saved.object(forKey: Self.usedKey) as? Date ?? .distantPast, token: pushToken, have: done)
        if let last, last.letter == letter, last.at.timeIntervalSinceNow > -600 { return }
        guard let d = try? await call("PUT", "/v1/away", letter), let j = try? JSON(parsing: d) else { return }
        last = (letter, .now)
        heard = j["push"]?.bool == true ? .now : nil
        let texts = Self.texts(j)
        if !texts.isEmpty { onTexts(texts) }
    }

    static func texts(_ j: JSON) -> [Text] {
        (j["texts"]?.array ?? []).compactMap { t in
            guard let id = t["id"]?.string, let at = t["at"]?.string.flatMap(Dates.parse) else { return nil }
            return Text(id: id, at: at, text: t["text"]?.string ?? "", note: t["note"]?.string)
        }
    }

    /// Everything the coach gets to know while the app is closed.
    static func letter(_ store: Store, used: Date, token: String, have: [String], zone: TimeZone = .current) -> JSON {
        let p = store.prefs
        return .obj([
            "used": .string(used.formatted(.iso8601)), "zone": .string(zone.identifier), "wanted": .bool(true),
            "model": .string(ClaudeClient.model), "effort": .string(p.effort), "version": .string(ClaudeClient.version), "betas": .string(ClaudeClient.betas),
            "system": .string(Prompt.system), "context": .string(Snapshot(store: store).away), "busy": .bool(store.activeSession != nil || store.activePrep != nil),
            "push": .obj(["token": .string(token), "sandbox": .bool(isTestService), "sound": p.playsMessageSound ? "message.caf" : nil]), "have": .array(have.map(JSON.string)),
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

extension Snapshot {
    /// For the coach while the app is closed, who can't look anything up: what it would have asked for, written out. Says nothing about the time now.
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
