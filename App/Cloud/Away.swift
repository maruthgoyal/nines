import Foundation

/// The coach texting first while the app is closed. All of it happens on this phone: a few times a day our server wakes the app
/// with an empty nudge (`Backend/internal/nines/away.go`), the coach looks at how things stand, and texts if there's a reason to.
/// iOS hands nudges over when it likes, an hour late or never. So each look also leaves texts with iOS that show by themselves at
/// their time, unless a later look takes them back. There's a look when the app is put away too, so some are always waiting.
/// The server only knows where to knock and when. With texts or notifications off, it doesn't even know that.
@MainActor
final class Away {
    var store: () -> Store? = { nil }
    /// The app is in front right now.
    var isOpen: () -> Bool = { false }
    /// There's coach time left, and someone's signed in.
    var mayThink: () -> Bool = { false }
    var client: ModelClient?
    /// Shows it as a notification.
    var post: (String) -> Void = { _ in }

    private let call: (String, String, JSON?) async throws -> Data
    private let saved: UserDefaults
    private var sending: Task<Void, Never>?
    private var isLooking = false

    private enum Key: String {
        case token = "pushToken", used = "lastUsed", heard = "awayOn", told = "awayTold", looks = "awayLooks", next = "awayNext", note = "awayNote"
        var name: String { rawValue + Sandbox.suffix }
    }
    private func date(_ k: Key) -> Date? { saved.object(forKey: k.name) as? Date }

    init(saved: UserDefaults = .standard, call: @escaping (String, String, JSON?) async throws -> Data) { self.saved = saved; self.call = call }

    /// This phone's address at Apple. It can change, and comes again each time the app starts.
    var pushToken: String? {
        get { saved.string(forKey: Key.token.name) }
        set { if newValue != pushToken { saved.set(newValue, forKey: Key.token.name); Task { await send() } } }
    }
    /// The server said lately that it wakes this phone.
    var isLookingAfterThem: Bool { (date(.heard) ?? .distantPast).timeIntervalSinceNow > -86400 }

    static let ahead = "ahead-"
    /// Texts waiting with iOS. They're check-ins, which already show with the app closed and end up in the chat.
    private static func waiting(_ store: Store) -> [CheckIn] { store.checkIns.filter { $0.id.hasPrefix(ahead) && !$0.delivered } }

    /// They said something since the last look, which can change what's worth saying.
    private func hasNews(_ store: Store) -> Bool {
        let last = (saved.array(forKey: Key.looks.name) as? [Date])?.last ?? .distantPast
        return store.chat.last { $0.role == .user }.map { $0.at > last } ?? false
    }

    /// Moves the ones that have shown into the chat, and takes back those that are out of date: about a promise that's settled by
    /// now, or from before the last thing they said.
    func tidy(_ now: Date = .now) {
        guard let store = store() else { return }
        let stale = hasNews(store)
        for c in Self.waiting(store) {
            if c.at <= now { store.insertChat(ChatMessage(role: .coach, text: c.message, at: c.at, fromMac: true)) }
            else if isWanted, !stale, !store.due(on: Day(containing: c.at), today: Day(containing: now)).contains(where: { $0.commitment.title == c.about && $0.outcome != .pending }) { continue }
            store.deleteCheckIn(c.id)
        }
    }

    func used() { saved.set(Date.now, forKey: Key.used.name) }

    /// Signed out. Whoever comes next starts clean.
    func forget() { for k in [Key.heard, .told, .looks, .next, .note] { saved.removeObject(forKey: k.name) } }

    // MARK: Being woken

    private var isWanted: Bool {
        guard let s = store(), !s.isDemo, s.profile.onboarded else { return false }
        return s.prefs.proactive && s.prefs.notifications
    }

    /// Tells the server where and when to knock, or not to any more. Returns once it knows, can't be reached, or iOS calls time.
    func send() async {
        if let sending { await sending.value }
        let t = Task { await sendOnce() }
        sending = t
        await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        sending = nil
    }

    private func sendOnce() async {
        tidy()
        guard let store = store(), !store.isDemo, store.profile.onboarded else { return }
        guard isWanted, let pushToken else {
            guard date(.heard) != nil, (try? await call("DELETE", "/v1/nudge", nil)) != nil else { return }
            for k in [Key.heard, .told] { saved.removeObject(forKey: k.name) }
            return
        }
        let next = date(.next).flatMap { $0 > .now ? $0 : nil }
        let word = JSON.obj(["token": .string(pushToken), "sandbox": .bool(Self.isTestService), "zone": .string(TimeZone.current.identifier), "next": next.map { .string($0.formatted(.iso8601)) }])
        // Each time it hears from here it starts over with counting the hours, so not on every little visit.
        if saved.string(forKey: Key.told.name) == word.text, let h = date(.heard), h.timeIntervalSinceNow > -3600 { return }
        guard let d = try? await call("PUT", "/v1/nudge", word), let j = try? JSON(parsing: d) else { return }
        if j["push"]?.bool == true { saved.set(Date.now, forKey: Key.heard.name); saved.set(word.text, forKey: Key.told.name) } else { saved.removeObject(forKey: Key.heard.name) }
    }

    // MARK: Looking in

    static let textsADay = 3, looksADay = 8
    static let betweenTexts = 90 * 60.0, betweenLooks = 45 * 60.0, afterUse = 20 * 60.0, givesUpAfter = 14 * 86400.0

    /// Whether this is a moment to spend a look on. Costs nothing, so it's asked first.
    func isDue(_ now: Date) -> Bool {
        guard isWanted, mayThink(), !isOpen(), !isLooking, let store = store(), store.activeSession == nil, store.activePrep == nil else { return false }
        guard (7..<22).contains(Calendar.current.component(.hour, from: now)) else { return false }
        // Texts are for people who are around. After two quiet days there's one a day, and after two weeks none.
        let quiet = now.timeIntervalSince(date(.used) ?? .distantPast)
        guard quiet > Self.afterUse, quiet < Self.givesUpAfter else { return false }
        let looks = self.looks(now), texts = Self.texts(store).filter { Calendar.current.isDate($0.at, inSameDayAs: now) }
        guard looks.count < (quiet > 2 * 86400 ? 1 : Self.looksADay), now.timeIntervalSince(looks.last ?? .distantPast) > Self.betweenLooks else { return false }
        return texts.count < Self.textsADay && now.timeIntervalSince(Self.texts(store).last?.at ?? .distantPast) > Self.betweenTexts
    }
    /// They're putting the app away. After something they said there's always a new look, since that took back what was waiting.
    private func isDueAtClose(_ now: Date) -> Bool {
        guard isWanted, mayThink(), !isOpen(), !isLooking, let store = store(), store.activeSession == nil, store.activePrep == nil else { return false }
        let looks = self.looks(now)
        // On a day with a lot of talk the last look would otherwise leave nothing waiting until the next day.
        return hasNews(store) || (looks.count < Self.looksADay && now.timeIntervalSince(looks.last ?? .distantPast) > Self.betweenLooks)
    }
    private func looks(_ now: Date) -> [Date] { (saved.array(forKey: Key.looks.name) as? [Date] ?? []).filter { Calendar.current.isDate($0, inSameDayAs: now) } }

    /// What the coach sent this way. A long one is several bubbles, all from the same moment.
    private static func texts(_ store: Store) -> [ChatMessage] {
        store.chat.filter { $0.fromMac == true }.reduce(into: []) { all, m in
            if let l = all.last, m.at.timeIntervalSince(l.at) < 1 { all[all.count - 1].text += "\n" + m.text } else { all.append(m) }
        }
    }

    /// The coach looks at how things stand, and may text. iOS gives this half a minute. When the app was just put away, it only
    /// leaves texts for later.
    func look(now: Date = .now, closing: Bool = false) async {
        tidy(now)
        guard closing ? isDueAtClose(now) : isDue(now), let store = store(), let client else { return }
        isLooking = true
        defer { isLooking = false }
        saved.set(looks(now) + [now], forKey: Key.looks.name)
        guard let reply = try? await client.send(Self.request(store, used: date(.used) ?? now, now: now, closing: closing), onUpdate: { _ in }) else {
            // iOS ran out of patience, or there's no connection. The next time the app is put away there's another.
            if closing { saved.set(Array(looks(now).dropLast()), forKey: Key.looks.name) }
            return
        }
        guard reply.stopReason == "end_turn",
              let j = try? JSON(parsing: StreamAccumulator.text(of: reply.content)) else { return }
        // Turned off or signed out in the meantime, or they have the app in their hands by now.
        guard isWanted, self.store() === store else { return }
        let text = closing || isOpen() ? "" : j["text"]?.string.map(Self.clean) ?? ""
        let ahead = Self.booked(j["texts_ahead"]?.array ?? [], sent: Self.texts(store).map(\.at) + (text.isEmpty ? [] : [now]), now: now)
        Self.waiting(store).forEach { store.deleteCheckIn($0.id) }
        for c in ahead { store.saveCheckIn(c) }
        // A little before the first of them, so a look can still find something better to say.
        let next = Self.next(j["look_again_at"]?.string, now: now)
        saved.set(ahead.first.map { max(now + Self.betweenLooks, min(next, $0.at - 1800)) } ?? next, forKey: Key.next.name)
        if let n = j["note_for_the_app"]?.string.map(Self.clean), !n.isEmpty { saved.set(n, forKey: Key.note.name) }
        guard !text.isEmpty else { return }
        for (i, b) in CoachEngine.bubbles(text).enumerated() { store.insertChat(ChatMessage(role: .coach, text: b, at: now.addingTimeInterval(Double(i) / 1000), fromMac: true)) }
        post(text)
    }

    /// What the coach wanted to do once they open the app, where it has its tools.
    func takeNote() -> String? {
        defer { saved.removeObject(forKey: Key.note.name) }
        return saved.string(forKey: Key.note.name)
    }

    private static func clean(_ s: String) -> String { s.replacing("[quiet]", with: "").replacing("**", with: "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private static func time(_ said: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return said.flatMap { f.date(from: String($0.prefix(16))) }
    }

    /// The texts to leave with iOS, within the same limits as the ones sent right away.
    private static func booked(_ said: [JSON], sent: [Date], now: Date) -> [CheckIn] {
        var all: [CheckIn] = []
        for j in said.sorted(by: { ($0["at"]?.string ?? "") < ($1["at"]?.string ?? "") }) {
            guard let at = time(j["at"]?.string), let text = j["text"]?.string.map(clean), !text.isEmpty else { continue }
            guard at > now + betweenLooks, at < now + 36 * 3600, (7..<22).contains(Calendar.current.component(.hour, from: at)) else { continue }
            let others = sent + all.map(\.at)
            guard others.allSatisfy({ abs(at.timeIntervalSince($0)) > betweenTexts }), others.count(where: { Calendar.current.isDate($0, inSameDayAs: at) }) < textsADay else { continue }
            all.append(CheckIn(id: Self.ahead + newID(), at: at, message: text, about: j["promise"]?.string))
        }
        return all
    }

    static func next(_ said: String?, now: Date) -> Date {
        let t = time(said) ?? now + 3 * 3600
        return min(max(t, now + betweenLooks), now + 86400)
    }

    static func request(_ store: Store, used: Date, now: Date, closing: Bool = false) -> JSON {
        let clock = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).year()
        let short = Date.FormatStyle.dateTime.weekday(.abbreviated)
        let recent = texts(store).filter { now.timeIntervalSince($0.at) < 72 * 3600 }, left = textsADay - recent.count { Calendar.current.isDate($0.at, inSameDayAs: now) }
        let waiting = Self.waiting(store)
        let event = """
        <app_snapshot>
        \(Snapshot(store: store).away)
        </app_snapshot>
        <app_event>
        \(closing ? "They just put the app away. Leave text empty: this is only for texts_ahead and look_again_at." : "The app is closed and you're looking in.")
        Now: \(Dates.forCoach(now, clock)), their time.
        They last had the app open \(Dates.forCoach(used, clock)). Things may be done that they haven't told you about. Never say or hint that they missed something they may have done.
        \(recent.isEmpty ? "You haven't texted them this way lately." : "Texts you sent this way lately:\n" + recent.map { "- \(Dates.forCoach($0.at, short)): \($0.text.replacing("\n", with: " "))" }.joined(separator: "\n"))
        \(waiting.isEmpty ? "No texts are waiting to show." : "Texts waiting to show, which your texts_ahead replaces. Repeat the ones that should stay:\n" + waiting.map { "- \(Dates.forCoach($0.at, short)): \($0.message)" }.joined(separator: "\n"))
        You can send at most \(left) more today.
        </app_event>
        """
        let text: JSON = ["type": "string"]
        return .obj([
            "model": .string(ClaudeClient.model), "max_tokens": 8000, "stream": true, "thinking": ["type": "adaptive"], "fallbacks": "default",
            "system": [["type": "text", "text": .string(Prompt.system + "\n\n" + role)]],
            // Half a minute isn't enough for long thoughts.
            "output_config": .obj(["effort": store.prefs.effort == "low" ? "low" : "medium", "format": ["type": "json_schema", "schema": [
                "type": "object", "additionalProperties": false, "required": ["text", "texts_ahead", "look_again_at", "note_for_the_app"],
                "properties": ["text": text, "texts_ahead": ["type": "array", "items": [
                    "type": "object", "additionalProperties": false, "required": ["at", "text", "promise"], "properties": ["at": text, "text": text, "promise": text],
                ]], "look_again_at": text, "note_for_the_app": text],
            ]]]),
            "messages": [["role": "user", "content": .string(event)]],
        ])
    }

    private static let role = """
    # When the app is closed
    When an <app_event> says you're looking in while the app is closed, you have no tools and can't change, log or schedule anything, so never say you did or will. You only choose whether to text them, as a notification on their phone.
    They turned this on because they want to hear from you. On a day with something planned they should get one to three texts from you, counting the ones waiting to show, and on a day with nothing planned, one now and then. A day of silence feels like you forgot them. Good moments: before something they've planned, late enough that an open promise needs a push but early enough to still do it, the morning after a miss, a streak worth a word. Once today's promises are settled or you've already texted enough, stay quiet. Don't repeat a check-in that's already set, something you said lately in other words, or what they already told you.
    Answer with these fields:
    - text: the text, or empty to stay quiet. One or two short sentences in your usual voice, clear without opening the app. It can show on a locked phone that others see, so leave out private things: weight, anything medical, being ill, injured or in pain, and nights of bad sleep.
    - texts_ahead: texts the phone shows by itself at a set time. The phone often wakes you late or not at all, so when you want to be sure to reach them at a moment in the next day or so, put it here. Unless today and tomorrow have nothing planned, there should always be at least one waiting, so leave one or two each time. Cover what comes first: for something early tomorrow, that's this evening or shortly before it, never after its time. Make each text its own, with a different thought than the ones before it, not the same tip again. Times are like look_again_at, between 7:00 and 21:55, at least 45 minutes from now and 90 minutes from any other text. You won't know by then what they've done, so write what's true and kind either way, and never ask why something isn't done. The same private things stay out. In promise, put the exact title of the promise it's about, and it won't show once that's settled. Leave it empty if it's about none.
    - look_again_at: when to look in again, in their time, like 2026-01-31T17:30. Pick a moment that matters for today's or tomorrow's promises. Looks happen between 7:00 and 22:00, and there may be only two or three in a day, so spend them well.
    - note_for_the_app: empty, or something you'd want to change or check with your tools once they open the app, such as making a promise easier. Only when it's really worth it.
    """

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
    /// For the coach while the app is closed, which has no tools then: what it would have asked for, written out.
    var away: String {
        // Its first line is the clock.
        var lines = ["How things stand on \(today.key):"] + brief.split(separator: "\n").dropFirst().map(String.init)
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
        let set = store.checkIns.filter { !$0.delivered && !$0.id.hasPrefix(Away.ahead) }.sorted { $0.at < $1.at }.prefix(12)
        if !set.isEmpty { lines.append("\nCheck-ins the phone will show by itself:\n" + set.map { "- \(Self.time($0.at)): \($0.message)" + ($0.repeatDays.map { " (every \($0) days)" } ?? "") }.joined(separator: "\n")) }
        let talk = store.chat.filter { $0.role == .user || $0.role == .coach }.suffix(30)
        if !talk.isEmpty { lines.append("\nThe latest in the chat, oldest first:\n" + talk.map { "- \(Self.time($0.at)) \($0.role == .user ? "Them" : "You"): \($0.text.isEmpty ? "(sent a file)" : String($0.text.prefix(600)))" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    private static func weekday(_ d: Day) -> String { d.date.formatted(.dateTime.weekday(.abbreviated)) }
    private static func time(_ d: Date) -> String { Dates.forCoach(d, .dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}
