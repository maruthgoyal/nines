import Foundation

/// Asks Claude one thing and returns the whole answer. Separate so tests can stand in for it.
public protocol Asking: Sendable {
    func ask(_ request: [String: Any], version: String, betas: String?) async throws -> Data
}

/// The coach while the app is closed. It keeps the last thing the phone sent, looks at it now and then,
/// and texts first when there's a reason to. It changes nothing: the plan and the log live on the phone.
public actor Watch {
    /// What the phone sends. The words are the app's, so a new version of the app needs no new server.
    public struct Phone: Codable, Sendable, Equatable {
        /// When they last had the app open.
        public var used: Date
        public var zone: String
        /// They want the coach to text first, and notifications are on.
        public var wanted: Bool
        public var model: String
        public var effort: String
        public var version: String
        public var betas: String?
        public var system: String
        /// How things stand, in words.
        public var context: String
        /// In the middle of a workout or cooking.
        public var busy: Bool
        public var push: Push.Phone?
        /// Texts from here that are in the chat already.
        public var have: [String]
    }
    public struct Text: Codable, Sendable, Equatable {
        public var id: String
        public var at: Date
        public var text: String
        /// For the coach in the app, not for the person.
        public var note: String?
    }
    struct Book: Codable, Equatable {
        var phone: Phone?
        var heard = Date.distantPast
        var next: Date?
        var looks: [Date] = []
        /// Not in the app's chat yet.
        var waiting: [Text] = []
        /// What went out lately, so it doesn't repeat itself.
        var sent: [Text] = []
        var failures = 0
    }

    static let firstHour = 7, lastHour = 22, looksADay = 6, textsADay = 3
    static let betweenTexts = 90 * 60.0, betweenLooks = 45 * 60.0, afterUse = 20 * 60.0
    static let giveUpAfter = 14 * 86400.0

    private var book = Book()
    private let load: @Sendable () throws -> Data?
    private let save: @Sendable (Data?) throws -> Void
    private let claude: Asking
    private let push: Push?
    private let now: @Sendable () -> Date
    private let wait: Double
    private let log: @Sendable (String) -> Void
    private var isLooking = false

    public init(load: @escaping @Sendable () throws -> Data?, save: @escaping @Sendable (Data?) throws -> Void, claude: Asking, push: Push?, wait: Double = 45, now: @escaping @Sendable () -> Date = { .now }, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.load = load; self.save = save; self.claude = claude; self.push = push; self.wait = wait; self.now = now; self.log = log
        if let d = try? load(), let b = try? Self.decoder.decode(Book.self, from: d) { book = b }
    }

    public static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    public static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()

    private func keep() { do { try save(Self.encoder.encode(book)) } catch { log("couldn't save: \(error)") } }

    // MARK: The phone

    public var canText: Bool { push != nil }
    var state: Book { book }

    public func receive(_ p: Phone) throws -> [Text] {
        guard TimeZone(identifier: p.zone) != nil, p.push?.isSound ?? true, p.system.utf8.count + p.context.utf8.count < 1_000_000 else { throw CocoaError(.coderInvalidValue) }
        // The app may be a moment ahead of or behind this Mac's clock.
        var p = p
        p.used = min(p.used, now())
        book.waiting.removeAll { p.have.contains($0.id) }
        let wasOff = !isOn
        book.phone = p
        book.heard = now()
        if !isOn { book.next = nil } else if wasOff || book.next == nil { book.next = allowed(now() + 3 * 3600) }
        keep()
        return book.waiting
    }

    /// They erased everything, or stopped using this Mac.
    public func forget() {
        book = Book()
        do { try save(nil) } catch { log("couldn't erase: \(error)") }
    }

    private var isOn: Bool { push != nil && book.phone?.wanted == true && book.phone?.push != nil }

    // MARK: When

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = book.phone.flatMap { TimeZone(identifier: $0.zone) } ?? .current
        return c
    }
    /// Never at night, on the phone's clock.
    func allowed(_ d: Date) -> Date {
        let c = calendar, h = c.component(.hour, from: d)
        if h >= Self.firstHour, h < Self.lastHour { return d }
        let day = h >= Self.lastHour ? c.date(byAdding: .day, value: 1, to: d)! : d
        return c.date(bySettingHour: Self.firstHour, minute: 30, second: 0, of: day)!
    }
    private func tomorrow() -> Date { calendar.date(bySettingHour: Self.firstHour, minute: 30, second: 0, of: calendar.date(byAdding: .day, value: 1, to: now())!)! }
    private func today(_ d: Date) -> Bool { calendar.isDate(d, inSameDayAs: now()) }
    private func put(off d: Date) {
        // Told to forget while it was looking: nothing gets written again.
        guard book.phone != nil else { return }
        book.next = allowed(d); keep()
    }

    /// Called about twice a minute. Picks up where it was after this Mac slept or restarted.
    public func tick() async {
        guard !isLooking, isOn, let due = book.next, due <= now(), let p = book.phone else { return }
        isLooking = true
        defer { isLooking = false }
        // One reading of the clock: two are never equal.
        let at = now()
        if allowed(at) != at { return put(off: at) }
        // They have it in their hands.
        if now().timeIntervalSince(p.used) < Self.afterUse { return put(off: p.used + Self.afterUse) }
        // Someone who hasn't opened it for two weeks has heard enough. Opening the app starts it again.
        if now().timeIntervalSince(p.used) > Self.giveUpAfter { book.next = nil; return keep() }
        let looks = book.looks.filter(today).count
        if looks >= (now().timeIntervalSince(p.used) > 2 * 86400 ? 1 : Self.looksADay) { return put(off: tomorrow()) }
        await look()
    }

    // MARK: Looking

    private func look() async {
        // Ask the phone for what's new first. It may not answer, and then what's here has to do.
        if now().timeIntervalSince(book.heard) > 600, let push, let phone = book.phone?.push {
            let before = book.heard
            if await push.nudge(phone) == .gone { return lost(phone) }
            let until = Date.now + wait
            while book.heard == before, Date.now < until { try? await Task.sleep(for: .milliseconds(250)) }
        }
        guard isOn, let p = book.phone, let push, let phone = p.push else { return }
        if now().timeIntervalSince(p.used) < Self.afterUse { return put(off: p.used + Self.afterUse) }
        if p.busy, now().timeIntervalSince(book.heard) < 3 * 3600 { return put(off: now() + Self.betweenLooks) }

        let answer: Answer
        do {
            answer = try Self.read(await claude.ask(request(p), version: p.version, betas: p.betas))
        } catch {
            log("couldn't look: \(error)")
            guard book.phone != nil else { return }
            book.failures += 1
            // Soon at first, then less and less often.
            return put(off: now() + min(900 * pow(2, Double(book.failures - 1)), 6 * 3600))
        }
        guard book.phone != nil else { return }
        book.failures = 0
        book.looks = book.looks.filter { now().timeIntervalSince($0) < 2 * 86400 } + [now()]
        // They may have opened the app, or turned this off, while it was thinking.
        guard isOn, let after = book.phone, after.used == p.used else { return put(off: now() + Self.betweenLooks) }
        let wanted = answer.next.flatMap { time($0) } ?? now() + 3 * 3600
        book.next = allowed(min(max(wanted, now() + Self.betweenLooks), now() + 86400))

        let words = maySay ? Self.clean(answer.text) : "", note = Self.clean(answer.note)
        guard !words.isEmpty || !note.isEmpty else { log("looked, nothing to say"); return keep() }
        let t = Text(id: "mac" + UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(12), at: now(), text: words, note: note.isEmpty ? nil : note)
        // Kept before it's sent, so the app has it even if the notification gets lost.
        book.waiting = (book.waiting + [t]).suffix(20)
        if !words.isEmpty { book.sent = (book.sent + [t]).suffix(12) }
        keep()
        guard !words.isEmpty else { return log("looked, left a note for the app") }
        var outcome = await push.text(words, id: t.id, at: t.at, to: phone)
        if outcome == .unreachable { try? await Task.sleep(for: .seconds(min(wait, 20))); outcome = await push.text(words, id: t.id, at: t.at, to: phone) }
        log("texted: \(outcome)")
        if outcome == .gone { lost(phone) }
    }

    /// Without somewhere to send a text there's no point in paying to think of one. The app sends its new address when it opens.
    private func lost(_ phone: Push.Phone) {
        log("that phone is gone")
        guard book.phone?.push == phone else { return }
        book.phone?.push = nil; book.next = nil
        keep()
    }

    private var maySay: Bool {
        let texts = book.sent.map(\.at)
        return texts.filter(today).count < Self.textsADay && now().timeIntervalSince(texts.last ?? .distantPast) > Self.betweenTexts
    }

    /// What it would say right now, without sending or keeping any of it.
    public func rehearse() async throws -> String {
        guard let p = book.phone else { return "The phone hasn't sent anything yet. Open the app with this Mac chosen in Settings." }
        let a = try Self.read(await claude.ask(request(p), version: p.version, betas: p.betas))
        return "Text: \(a.text.isEmpty ? "(stays quiet)" : a.text)\nLooks again: \(a.next ?? "?")\nNote for the app: \(a.note.isEmpty ? "(none)" : a.note)"
    }
    /// A made-up text, to see it arrive.
    public func sendTest() async -> String {
        guard let push else { return "Push isn't set up. Run Tools/server.sh set-push." }
        guard let phone = book.phone?.push else { return "No phone yet. Open the app with this Mac chosen in Settings and notifications on." }
        return switch await push.text("Test from your Mac. If you can read this, I can text you first.", id: "test" + UUID().uuidString.lowercased().prefix(8), at: now(), to: phone) {
        case .sent: "Apple took it. It should be on your phone in a moment."
        case .gone: "Apple says that phone doesn't have the app any more. Open the app once and try again."
        case .refused(let why): "Apple turned it down (\(why))."
        case .unreachable: "Couldn't reach Apple."
        }
    }

    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "[quiet]", with: "").replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func clock(_ format: String, _ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = format
        return f.string(from: d)
    }
    private func time(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = calendar.timeZone; f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f.date(from: String(s.prefix(16)))
    }

    // MARK: Claude

    struct Answer: Decodable, Equatable {
        var text: String, next: String?, note: String
        enum CodingKeys: String, CodingKey { case text, next = "look_again_at", note = "note_for_the_app" }
    }
    enum Trouble: Error { case stopped(String), unreadable }

    static func read(_ d: Data) throws -> Answer {
        struct Reply: Decodable {
            struct Block: Decodable { var type: String; var text: String? }
            var content: [Block]; var stop_reason: String?
        }
        guard let r = try? JSONDecoder().decode(Reply.self, from: d) else { throw Trouble.unreadable }
        guard r.stop_reason == "end_turn" else { throw Trouble.stopped(r.stop_reason ?? "nothing") }
        guard let a = try? JSONDecoder().decode(Answer.self, from: Data(r.content.filter { $0.type == "text" }.compactMap(\.text).joined().utf8)) else { throw Trouble.unreadable }
        return a
    }

    private func request(_ p: Phone) -> [String: Any] {
        let string = ["type": "string"]
        return [
            "model": p.model, "max_tokens": 16000, "thinking": ["type": "adaptive"], "fallbacks": "default",
            "system": p.system + "\n\n" + Self.role,
            "output_config": ["effort": p.effort, "format": ["type": "json_schema", "schema": [
                "type": "object", "additionalProperties": false, "required": ["text", "look_again_at", "note_for_the_app"],
                "properties": ["text": string, "look_again_at": string, "note_for_the_app": string],
            ] as [String: Any]]] as [String: Any],
            "messages": [["role": "user", "content": event(p)]],
        ]
    }

    private func event(_ p: Phone) -> String {
        let old = now().timeIntervalSince(book.heard)
        var s = "<app_snapshot>\n\(p.context)\n</app_snapshot>\n<app_event>\nThe app is closed and you're looking in from their Mac.\nNow: \(clock("EEEE d MMMM yyyy, HH:mm", now())), their time.\n"
        s += "The snapshot is from \(clock("EEEE d MMMM, HH:mm", book.heard)). They last had the app open \(clock("EEEE d MMMM, HH:mm", p.used)).\n"
        if old > 1800 { s += "The phone hasn't sent anything since, so things may be done that you can't see. Never say or hint that they missed something because of that.\n" }
        let recent = book.sent.filter { now().timeIntervalSince($0.at) < 3 * 86400 }
        s += recent.isEmpty ? "You haven't texted them from here lately.\n" : "Texts you sent from here lately:\n" + recent.map { "- \(clock("EEE HH:mm", $0.at)): \($0.text.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n") + "\n"
        let left = max(0, Self.textsADay - book.sent.map(\.at).filter(today).count)
        s += maySay ? "You can send at most \(left) more today.\n" : "You can't text now: it's too soon after the last one, or today's are used up. Leave text empty.\n"
        return s + "</app_event>"
    }

    static let role = """
    # When the app is closed
    When an <app_event> says you're looking in from their Mac, the app is closed. You have no tools here and can't change, log or schedule anything, so never say you did or will. You only choose whether to text them, as a notification on their phone.
    Text when this moment is a good one and it helps them keep a promise or feel seen: before something they tend to skip, late enough that an open promise needs a push but early enough to still do it, the morning after a miss, a streak worth a word. Most looks end without a text. Don't repeat a check-in that's already set, something you said lately, or what they already told you.
    Answer with these fields:
    - text: the text, or empty to stay quiet. One or two short sentences in your usual voice, clear without opening the app. It can show on a locked phone that others see, so leave out weight, medical and other private things.
    - look_again_at: when to look in again, in their time, like 2026-01-31T17:30. Pick a moment that matters for today's or tomorrow's promises. Looks happen between 7:00 and 22:00, at least 45 minutes apart, and at most \(looksADay) a day, so spend them well.
    - note_for_the_app: empty, or something you'd want to change or check with your tools once they open the app, such as making a promise easier. Only when it's really worth it.
    """
}
