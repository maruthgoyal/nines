import CryptoKit
import Foundation
import Observation

/// Runs the conversation with Claude: sends messages, executes tools, and keeps an
/// append-only transcript that is always replayed exactly as it happened.
@MainActor @Observable
final class CoachEngine {
    private(set) var isWorking = false
    /// Told each time a new text of the coach's is in the chat.
    @ObservationIgnored var onText: (() -> Void)?
    /// What the coach is up to, for the typing indicator.
    private(set) var status: String?
    /// Text still being written. Becomes real messages when the block is complete.
    /// What the coach is writing right now. It keeps its ids when it's done, so the chat doesn't have to redraw it.
    private(set) var writing: [ChatMessage] = []
    @ObservationIgnored private var written = ""
    @ObservationIgnored private var ids: [String] = []
    /// Counts replies, so an update that turns up late can't bring back text that's already been posted.
    @ObservationIgnored private var replies = 0
    private(set) var failure: String?
    /// What they can do about it, when trying again won't help.
    private(set) var fix: ClaudeError.Fix?

    @ObservationIgnored let store: Store
    @ObservationIgnored let client: ModelClient
    @ObservationIgnored var toolbox: Toolbox
    @ObservationIgnored private var thread: Thread
    @ObservationIgnored private var wire: [JSON]
    @ObservationIgnored private var queue: [Turn]
    @ObservationIgnored private var task: Task<Void, Never>?

    /// Past this many tokens the next turn starts a fresh thread, carried over by memory and a recap.
    static let rolloverTokens = 150_000
    /// After a break Claude has to load the whole thread again at full price, so a long one starts fresh sooner.
    /// About 56,000 of these are the prompt and tools, which any thread needs. RememberTests showed that the coach still knows what matters.
    static var tokensAfterBreak = 85_000
    /// How long Claude keeps a thread loaded.
    static let breakLength: TimeInterval = 5 * 60
    /// In a workout, how long after the last request Claude reads the thread again so it stays loaded. That costs a 25th of loading it.
    static var keepEvery: TimeInterval = 4 * 60 + 15
    /// Someone who put the phone down isn't coming back for this one.
    static let mostKept = 12
    /// Whether they're likely to be back soon: they're in a workout.
    @ObservationIgnored var isWorthKeeping: () -> Bool = { false }
    @ObservationIgnored private var keeping: Task<Void, Never>?
    /// When Claude was last sent the thread.
    @ObservationIgnored private var asked = Date.distantPast
    /// How many of the latest messages come along to a fresh thread.
    static let recapped = 60

    static func startsFresh(tokens: Int, last: Date?, now: Date = .now) -> Bool {
        tokens > rolloverTokens || (tokens > tokensAfterBreak && abs(now.timeIntervalSince(last ?? .distantPast)) > breakLength)
    }

    private struct Thread: Codable {
        var id = newID()
        /// Hash of model, prompt and tools. Editing any of them would invalidate the thinking in this thread.
        var fingerprint: String
        var container: String?
        var tokens = 0
        /// When the coach last answered in it.
        var last: Date?
        /// The app's state as the coach last heard it. After that it only hears what changed.
        var told: String?
    }
    struct WireRow: Codable { var thread: String; var index: Int; var message: JSON }

    struct Turn: Codable {
        var text: String
        var attachments: [Attachment] = []
        /// Set for things the app noticed rather than something the person said.
        var isEvent = false
        /// Extra content only the coach sees, e.g. form check angles.
        var hidden: String?
    }

    init(store: Store, client: ModelClient, services: ToolServices? = nil) {
        self.store = store
        self.client = client
        toolbox = Toolbox(store: store, services: services ?? ToolServices())
        // Said while the coach was busy, and never picked up before the app closed.
        queue = store.records.one(.queue, as: [Turn].self) ?? []
        let print = Self.fingerprint(toolbox)
        let saved = store.records.one(.thread, as: Thread.self), rows = store.records.all(.wire, as: WireRow.self).filter { $0.thread == saved?.id }.sorted { $0.index < $1.index }
        // A transcript with a hole in it can't be continued. The chat they see is separate, and a new thread gets a recap of it.
        let whole = !store.records.unreadable.contains { $0.hasPrefix("wire/\(saved?.id ?? "")-") } && rows.indices.allSatisfy { rows[$0].index == $0 }
        if let t = saved, t.fingerprint == print, whole {
            thread = t
            wire = rows.map(\.message)
        } else {
            thread = Thread(fingerprint: print)
            wire = []
            if !store.records.isUnreadable(.thread, key: "current") { store.records.deleteAll(.wire) }
            saveThread()
        }
        // The app closed while a reply was on its way.
        if !queue.isEmpty || unanswered != nil || isHalfDone { failure = "I got cut off before I could answer." }
    }

    private static func fingerprint(_ t: Toolbox) -> String {
        let s = ClaudeClient.model + Prompt.system + toolDefinitions(t).text
        return SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func toolDefinitions(_ t: Toolbox) -> JSON { .array(t.tools.map(\.definition) + [Toolbox.webSearch]) }

    // MARK: Talking to the coach

    func send(_ text: String, attachments: [Attachment] = [], hidden: String? = nil, joints: [[String: CGPoint]]? = nil) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        if let q = store.chat.last(where: { $0.question != nil }), q.question?.answered == false {
            store.updateChat(q.id) { $0.question?.answered = true }
        }
        store.appendChat(ChatMessage(role: .user, text: text, attachments: attachments, joints: joints))
        enqueue(Turn(text: text, attachments: attachments, hidden: hidden))
    }

    /// Something happened that the coach may want to act on. It's allowed to say nothing.
    func notify(_ event: String) {
        guard store.prefs.proactive || !store.profile.onboarded else { return }
        enqueue(Turn(text: event, isEvent: true))
    }

    func retry() {
        guard failure != nil, !isWorking else { return }
        failure = nil; fix = nil
        if queue.isEmpty, wire.last?["role"]?.string != "user", let m = unanswered { queue.append(Turn(text: m.text, attachments: m.attachments)) }
        run()
    }

    private var unanswered: ChatMessage? {
        guard let m = store.chat.last(where: { $0.role != .activity }), m.role == .user else { return nil }
        return m
    }

    /// The coach had started on their message, or on saying hello, and still owes the rest.
    private var isHalfDone: Bool {
        guard wire.last?["role"]?.string == "user", store.openQuestion == nil else { return false }
        let began = wire.last { m in m["role"]?.string == "user" && !(m["content"]?.array?.contains { $0["type"]?.string == "tool_result" } ?? false) }
        return !(began.map(isEvent) ?? false) || !store.profile.onboarded
    }
    private func isEvent(_ m: JSON) -> Bool { m["content"]?.array?.last?["text"]?.string?.hasPrefix("<app_event>") ?? false }

    /// Whatever was on its way notices at its next step, and changes nothing here any more.
    func stop() {
        task?.cancel()
        task = nil
        keeping?.cancel()
        queue.removeAll()
        stopWriting()
        status = nil
        isWorking = false
    }

    /// Waits for everything queued to finish. Used by background check-ins and tests.
    func settle() async { while let t = task { await t.value; if task == t { break } } }

    private func enqueue(_ t: Turn) {
        queue.append(t)
        saveQueue()
        failure = nil; fix = nil
        if !isWorking { run() }
    }

    private func run() {
        isWorking = true
        keeping?.cancel()
        task = Task {
            while true {
                do {
                    if !queue.isEmpty { try absorbQueue() }
                    else if wire.last?["role"]?.string != "user" { break }
                    try await converse()
                    if queue.isEmpty { break }
                } catch is CancellationError {
                    break
                } catch let e as URLError where e.code == .cancelled {
                    break
                } catch {
                    if Task.isCancelled { break }
                    fix = (error as? ClaudeError)?.fix
                    failure = Self.describe(error)
                    break
                }
            }
            // Stopped, and maybe started again since.
            guard !Task.isCancelled else { return }
            stopWriting()
            status = nil
            isWorking = false
            task = nil
            if failure == nil { keepLoaded() }
        }
    }

    /// Claude forgets a thread after five minutes, and loading a long one again costs more than anything it says.
    private func keepLoaded() {
        keeping = Task { [weak self] in
            for _ in 0..<Self.mostKept {
                guard let next = self?.asked.addingTimeInterval(Self.keepEvery) else { return }
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)))
                // After a sleep that lasted too long, this would load it again for nothing.
                guard let self, !Task.isCancelled, !isWorking, isWorthKeeping(), Date.now.timeIntervalSince(asked) < Self.breakLength - 10,
                      !Self.startsFresh(tokens: thread.tokens, last: .now), let last = wire.lastIndex(where: { $0["role"]?.string == "user" }) else { return }
                // Exactly what Claude read last time, so without its answer.
                let same = await self.request(Array(wire[...last]))
                asked = .now
                guard !Task.isCancelled, await client.keepLoaded(same) else { return }
            }
        }
    }

    private static func describe(_ e: Error) -> String {
        if let e = e as? URLError {
            return switch e.code {
            case .notConnectedToInternet, .dataNotAllowed: "You're offline. Try again when you're back."
            case .networkConnectionLost, .timedOut: "The connection dropped before the reply finished."
            default: "Couldn't reach your coach. Check your connection and try again."
            }
        }
        return e.localizedDescription
    }

    // MARK: Transcript

    private func append(_ message: JSON) {
        store.records.put(.wire, key: "\(thread.id)-\(wire.count)", order: Double(wire.count), WireRow(thread: thread.id, index: wire.count, message: message))
        wire.append(message)
    }

    private func replace(_ i: Int, with message: JSON) {
        store.records.put(.wire, key: "\(thread.id)-\(i)", order: Double(i), WireRow(thread: thread.id, index: i, message: message))
        wire[i] = message
    }

    private func truncate(to count: Int) {
        while wire.count > count {
            wire.removeLast()
            store.records.delete(.wire, key: "\(thread.id)-\(wire.count)")
        }
        // What they were told may have gone with it.
        thread.told = nil
        saveThread()
    }

    private func newThread() {
        store.records.deleteAll(.wire)
        thread = Thread(fingerprint: Self.fingerprint(toolbox))
        wire = []
        saveThread()
    }
    private func saveThread() { store.records.put(.thread, key: "current", thread) }

    #if DEBUG
    /// For tests: when the coach last answered, and when Claude was last sent the thread.
    func pretend(answered: Date, asked: Date) { thread.last = answered; self.asked = asked }
    #endif

    /// Only their own words are worth keeping for later. An event would be stale by then.
    private func saveQueue() {
        let theirs = queue.filter { !$0.isEvent }
        if theirs.isEmpty { store.records.delete(.queue, key: "current") } else { store.records.put(.queue, key: "current", theirs) }
    }

    private func absorbQueue() throws {
        // A thread that was kept loaded had no break.
        if Self.startsFresh(tokens: thread.tokens, last: max(asked, thread.last ?? .distantPast)) { newThread() }
        let turns = queue
        queue.removeAll()
        append(["role": "user", "content": .array(content(for: turns, recap: wire.isEmpty))])
        saveQueue()
    }

    private func content(for turns: [Turn], recap: Bool) -> [JSON] {
        var blocks: [JSON] = []
        for t in turns {
            for a in t.attachments { blocks += Self.reference(a) }
        }
        let state = Snapshot(store: store).brief
        // The scripted coach only looks at the last message.
        let news = client is DemoModel ? nil : recap ? nil : thread.told.flatMap { Snapshot.changes(from: $0, to: state) }
        var preface = "<app_snapshot>\n\(news ?? state)\n</app_snapshot>"
        thread.told = state
        saveThread()
        if recap {
            // The current message is already in the chat, so leave it out of the recap.
            let said = store.chat.filter { $0.role == .user || $0.role == .coach }.dropLast(turns.filter { !$0.isEvent }.count).suffix(Self.recapped)
            if !said.isEmpty {
                preface += "\n<earlier_chat>\n" + said.map(Self.recap).joined(separator: "\n") + "\n</earlier_chat>"
            }
        }
        blocks.append(["type": "text", "text": .string(preface)])
        for t in turns {
            if let h = t.hidden { blocks.append(["type": "text", "text": .string(h)]) }
            let text = t.isEvent ? "<app_event>\n\(t.text)\n</app_event>" : t.text
            if !text.isEmpty { blocks.append(["type": "text", "text": .string(text)]) }
        }
        return blocks
    }

    private static func recap(_ m: ChatMessage) -> String {
        var line = "\(m.role == .user ? "Them" : "You"): \(m.text.isEmpty ? "(attachment or card)" : String(m.text.prefix(2000)))"
        if let q = m.question, !q.options.isEmpty { line += " [choices: \(q.options.joined(separator: " / "))]" }
        return line
    }

    /// Files are stored once on disk and referenced in the transcript, then filled in when sending.
    private static func reference(_ a: Attachment) -> [JSON] {
        let label: JSON = ["type": "text", "text": .string("Attached: \(a.name)")]
        switch a.kind {
        case .image: return [["type": "image", "source": ["type": "base64", "media_type": .string(a.mime), "data": .string("@file:\(a.id)")]]]
        case .pdf: return [["type": "document", "source": ["type": "base64", "media_type": "application/pdf", "data": .string("@file:\(a.id)")], "title": .string(a.name)]]
        case .text: return [label, ["type": "document", "source": ["type": "text", "media_type": "text/plain", "data": .string("@text:\(a.id)")], "title": .string(a.name)]]
        }
    }

    nonisolated static func hydrate(_ message: JSON) -> JSON {
        guard message["role"]?.string == "user", let content = message["content"]?.array else { return message }
        var message = message
        message["content"] = .array(content.map { block in
            guard var source = block["source"], let ref = source["data"]?.string else { return block }
            var block = block
            if ref.hasPrefix("@file:"), let d = AttachmentFiles.data(String(ref.dropFirst(6))) {
                source["data"] = .string(d.base64EncodedString())
            } else if ref.hasPrefix("@text:"), let d = AttachmentFiles.data(String(ref.dropFirst(6))) {
                source["data"] = .string(String(decoding: d, as: UTF8.self))
            } else {
                return ["type": "text", "text": "(This attachment is no longer on the phone.)"]
            }
            block["source"] = source
            return block
        })
        return message
    }

    private func request(_ messages: [JSON]) async -> JSON {
        let system = Prompt.system, tools = Self.toolDefinitions(toolbox), effort = store.prefs.effort
        let container = thread.container
        return await Task.detached(priority: .userInitiated) {
            .obj([
                "model": .string(ClaudeClient.model),
                "max_tokens": 32000,
                "stream": true,
                "thinking": ["type": "adaptive"],
                "output_config": ["effort": .string(effort)],
                "fallbacks": "default",
                "cache_control": ["type": "ephemeral"],
                "container": container.map(JSON.string),
                // Marked by itself, so a fresh conversation doesn't pay for all of this again.
                "system": [["type": "text", "text": .string(system), "cache_control": ["type": "ephemeral"]]],
                "tools": tools,
                "messages": .array(messages.map(Self.hydrate)),
            ])
        }.value
    }

    // MARK: The loop

    private func converse() async throws {
        // A retry can resume after tool results, so find where this turn really began.
        var turnStart = wire.lastIndex { m in m["role"]?.string == "user" && !(m["content"]?.array?.contains { $0["type"]?.string == "tool_result" } ?? false) } ?? 0
        var rounds = 0, pauses = 0, restarted = false
        /// The last thing a tool did was turn the coach down.
        var stuck = false

        while true {
            try Task.checkCancellation()
            stopWriting()
            status = status ?? "Thinking"
            let reply: ModelReply
            // One at a time and in order, up to the moment the reply is complete.
            let (updates, feed) = AsyncStream.makeStream(of: StreamUpdate.self)
            let current = replies
            let watching = Task { for await u in updates { if current == replies { show(u) } } }
            defer { feed.finish(); watching.cancel() }
            do {
                let whole = await self.request(wire)
                asked = .now
                reply = try await client.send(whole) { feed.yield($0) }
            } catch let e as ClaudeError where Self.isAboutTheRequest(e) {
                try Task.checkCancellation()
                // Everything sent stays in the thread, so what's turned down now is turned down with every message after it.
                // What has to go is a transcript that can't be continued, or else a file.
                let last = wire[turnStart], isKnown = if case .http(let s, _, let m) = e { s == 413 || Self.needsFreshThread(m) } else { false }
                guard !restarted, isKnown || (!Self.hasFiles(last) && wire.contains(where: Self.hasFiles)) else {
                    guard Self.hasFiles(last) else { throw e }
                    replace(turnStart, with: Self.withoutFiles(last))
                    continue
                }
                // Start clean: state, memory and a recap carry over.
                restarted = true
                newThread()
                turnStart = 0
                let blocks = last["content"]?.array?.filter { !($0["text"]?.string?.hasPrefix("<app_snapshot>") ?? false) } ?? []
                append(["role": "user", "content": .array(content(for: [], recap: true) + blocks)])
                continue
            }
            try Task.checkCancellation()
            replies += 1
            if let c = reply.containerID { thread.container = c }
            thread.tokens = reply.inputTokens
            thread.last = .now
            saveThread()

            switch reply.stopReason {
            case "refusal":
                truncate(to: min(turnStart, wire.count))
                notice("I can't help with that one. Try putting it another way, or ask me something else.")
                return
            case "max_tokens", "model_context_window_exceeded":
                truncate(to: min(turnStart, wire.count))
                if reply.stopReason != "max_tokens" { newThread() }
                notice("That one ran long and got cut off. Ask me again, maybe in smaller pieces.")
                return
            case "pause_turn":
                append(["role": "assistant", "content": .array(reply.content)])
                post(reply.content)
                pauses += 1
                if pauses > 8 { throw ClaudeError.stream("a search took too long") }
            case "tool_use":
                rounds += 1
                post(reply.content)
                let results = await runTools(reply)
                // Stopped in the meantime: this isn't its transcript any more.
                try Task.checkCancellation()
                stuck = results.last?["is_error"]?.bool == true
                status = nil   // that's done, whatever comes next
                append(["role": "assistant", "content": .array(reply.content)])
                append(["role": "user", "content": .array(results)])
                // Once a question is up it's their turn. Another text would only bury it.
                let asked = reply.content.contains { $0["type"]?.string == "tool_use" && $0["name"]?.string == "ask" }
                if asked, store.openQuestion != nil, !results.contains(where: { $0["is_error"]?.bool == true }) { return }
                if rounds >= 30 { throw ClaudeError.stream("I got stuck in a loop") }
            default:
                // Having nothing to add after using tools is a normal ending: keep the turn.
                if reply.content.isEmpty { if rounds == 0, pauses == 0 { truncate(to: min(turnStart, wire.count)) } } else { append(["role": "assistant", "content": .array(reply.content)]) }
                post(reply.content)
                // Turned down by a tool and then silent, they'd be left with nothing at all.
                if stuck, !isEvent(wire[min(turnStart, wire.count - 1)]), Self.bubbles(StreamAccumulator.text(of: reply.content)).isEmpty { notice("That didn't go through. Ask me again?") }
                return
            }
        }
    }

    /// Turned down for what's in it, so sending the same again won't help.
    private static func isAboutTheRequest(_ e: ClaudeError) -> Bool { if case .http(let s, _, _) = e { s == 400 || s == 413 } else { false } }

    private static func isFile(_ block: JSON) -> Bool { block["source"]?["data"]?.string?.hasPrefix("@") ?? false }
    private static func hasFiles(_ m: JSON) -> Bool { m["content"]?.array?.contains(where: isFile) ?? false }
    /// The coach says so itself, so they know to send it another way.
    private static func withoutFiles(_ m: JSON) -> JSON {
        var m = m
        m["content"] = .array((m["content"]?.array ?? []).map { b in
            guard isFile(b) else { return b }
            let what = b["type"]?.string == "image" ? "photo" : b["title"]?.string.map { "file \"\($0)\"" } ?? "file"
            return ["type": "text", "text": .string("(They sent a \(what) here, but it couldn't be opened or was too much at once. You can't see it. Tell them, and ask for another copy or fewer at a time.)")]
        })
        return m
    }

    nonisolated static func needsFreshThread(_ m: String) -> Bool {
        let m = m.lowercased()
        return ["thinking", "too long", "container", "tool_result", "tool_use", "exceed"].contains { m.contains($0) }
    }

    private func runTools(_ reply: ModelReply) async -> [JSON] {
        var results: [JSON] = []
        for block in reply.content where block["type"]?.string == "tool_use" {
            let id = block["id"]?.string ?? "", name = block["name"]?.string ?? ""
            if let raw = reply.invalidInputs[id] {
                results.append(["type": "tool_result", "tool_use_id": .string(id), "is_error": true, "content": .string((["INVALID_JSON": .string(raw)] as JSON).text)])
                continue
            }
            status = Self.label(for: name)
            let (o, isError) = await toolbox.call(name, block["input"] ?? [:])
            // Stopped while it was reading something. The chat may be someone else's by now, and nothing more is done for this one.
            if Task.isCancelled { return results }
            if let a = o.activity, !isError { store.appendChat(ChatMessage(role: .activity, text: a.text, symbol: a.symbol, commitmentID: o.about)) }
            if let m = o.message { store.appendChat(m) }
            let text = o.result.string ?? o.result.text
            results.append(.obj(["type": "tool_result", "tool_use_id": .string(id), "is_error": isError ? true : nil, "content": .string(text)]))
        }
        return results
    }

    // MARK: Showing it

    #if DEBUG
    var shownCharacters: Int { writing.reduce(0) { $0 + $1.text.count } }
    #endif

    private func stopWriting() {
        replies += 1
        written = ""
        ids = []
        if !writing.isEmpty { writing = [] }
    }

    private func id(_ i: Int) -> String {
        while ids.count <= i { ids.append(newID()) }
        return ids[i]
    }

    private func show(_ u: StreamUpdate) {
        guard isWorking else { return }
        switch u {
        case .text(let t):
            // After a dropped connection the reply starts over. What's on screen stays until the new one has caught up.
            guard t.count > written.count, !"[quiet]".hasPrefix(t) else { return }
            written = t
            // Half of a bold mark would show for a moment and then go.
            let plain = t.replacingOccurrences(of: "**", with: ""), now = Self.bubbles(plain.hasSuffix("*") ? String(plain.dropLast()) : plain)
            guard now != writing.map(\.text), !now.isEmpty else { return }
            let at = writing.first?.at ?? .now
            writing = now.enumerated().map { ChatMessage(id: id($0), role: .coach, text: $1, at: at) }
            status = nil
        case .tool(let name): say(Self.label(for: name))
        case .thinking: say("Thinking")
        }
    }

    /// Thinking arrives in hundreds of pieces. Only a change is worth telling the screen about.
    private func say(_ s: String) { if status != s { status = s } }

    private static func label(for tool: String) -> String {
        switch tool {
        case "web_search", "code_execution", "bash_code_execution": "Looking that up"
        case "set_plan": "Writing your plan"
        case "edit_workout", "save_workout": "Changing your workout"
        case "read_health": "Checking Apple Health"
        case "read_data": "Looking back"
        case "log_food": "Working out the numbers"
        case "read_calendar": "Checking your calendar"
        default: "On it"
        }
    }

    private func notice(_ text: String) { store.appendChat(ChatMessage(role: .notice, text: text)) }

    /// Text split over blank lines becomes separate bubbles, the way people text.
    private func post(_ content: [JSON]) {
        let texts = content.filter { $0["type"]?.string == "text" }
        var sources: [ChatMessage.Source] = []
        for c in texts.flatMap({ $0["citations"]?.array ?? [] }) {
            if let url = c["url"]?.string, !sources.contains(where: { $0.url == url }) { sources.append(.init(title: c["title"]?.string ?? url, url: url)) }
        }
        let bubbles = Self.bubbles(StreamAccumulator.text(of: content))
        for (i, b) in bubbles.enumerated() {
            store.appendChat(ChatMessage(id: id(i), role: .coach, text: b, at: .now.addingTimeInterval(Double(i) / 1000), sources: i == bubbles.count - 1 && !sources.isEmpty ? sources : nil))
        }
        stopWriting()
        if !bubbles.isEmpty { onText?() }
    }

    nonisolated static func bubbles(_ text: String) -> [String] {
        text.replacingOccurrences(of: "[quiet]", with: "").replacingOccurrences(of: "**", with: "")
            .components(separatedBy: "\n\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// Forget the conversation but keep the plan, logs and memory.
    func startOver() {
        stop()
        saveQueue()
        newThread()
        store.chat.forEach { store.removeChat($0.id) }
    }
}
