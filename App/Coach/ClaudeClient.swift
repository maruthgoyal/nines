import Foundation

enum StreamUpdate: Sendable {
    /// Everything written in this reply so far. A reply can come in many blocks, so never just the latest one.
    case text(String)
    /// The model began a tool call or a server tool such as web search.
    case tool(name: String)
    case thinking
}

struct ModelReply: Sendable {
    var content: [JSON]
    var stopReason: String
    var containerID: String?
    /// Everything the model read this turn, cached or not.
    var inputTokens = 0
    /// The usage numbers exactly as the API reported them.
    var usage: JSON?
    /// Tool calls whose streamed input wasn't valid JSON, by tool_use id, with the raw text.
    var invalidInputs: [String: String] = [:]
}

/// Anything that can take a Messages request and answer it. The real one talks to
/// Claude; demo mode and tests plug in here, so they exercise the same agent loop.
protocol ModelClient: Sendable {
    func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply
}

enum ClaudeError: LocalizedError, Equatable {
    case signedOut
    case http(status: Int, type: String, message: String)
    case stream(String)
    case incomplete

    var errorDescription: String? {
        switch self {
        case .signedOut, .http(401, _, _): "You've been signed out. Sign in again and I'm all yours."
        // Written by our server or by `ClaudeClient.plain`, for the person reading it.
        case .http(402, _, let m), .http(403, _, let m), .http(413, _, let m), .http(429, _, let m), .http(502, _, let m), .http(503, _, let m), .http(529, _, let m): m
        // Claude's own words are for us, not for them. Our log has the number.
        case .http: "Something went wrong on our side. Try again in a minute."
        case .stream: "The reply broke off. Try again?"
        case .incomplete: "The connection dropped before the reply finished."
        }
    }

    var isRetryable: Bool {
        switch self {
        case .http(let s, _, _): s == 408 || s == 409 || s == 429 || s >= 500
        case .stream, .incomplete: true
        case .signedOut: false
        }
    }

    /// What would get the coach going again, besides trying again.
    enum Fix { case signIn, plan, consent }
    var fix: Fix? {
        switch self {
        case .signedOut, .http(401, _, _): .signIn
        case .http(_, "plan_needed", _): .plan
        case .http(_, "consent_required", _): .consent
        default: nil
        }
    }
}

struct ClaudeClient: ModelClient {
    static let model = "claude-opus-5-6"
    /// Newer models want 30 days of retention in the account, and Claude has said that's missing when it's on. This one never asks for it.
    static let spare = "claude-opus-5-5"
    /// Until when not to ask for the newest one straight from the phone.
    private static let closed = Locked(Date.distantPast)
    static let version = "2026-10-21"
    /// If a safety classifier declines a turn by mistake, Anthropic retries it on another model.
    static let betas = "server-side-fallback-2026-07-01"

    /// Test runs add up token counts here.
    nonisolated(unsafe) static var onUsage: ((JSON?) -> Void)?

    /// Who's asking, for our server.
    var token: @Sendable () -> String?
    /// The way straight to Claude, so our server never sees what's said. A development copy goes through the server instead:
    /// a simulator can't prove that it's a phone. A released copy has no other way.
    var pass: ClaudePass? = {
        #if DEBUG
        nil
        #else
        .shared
        #endif
    }()
    var time = CoachTime.shared
    var closed = Self.closed
    /// Whether our server stays out of it whatever happens. Only the first copy that goes straight to Claude, for the one person who tries it,
    /// rather has the newest model through our server than an older one, or none.
    var isPrivate: Bool = {
        #if TRYOUT
        false
        #else
        true
        #endif
    }()
    var server = Server.usual
    var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120   // between bytes; keepalives arrive about once a second
        c.timeoutIntervalForResource = 900
        c.waitsForConnectivity = false
        #if DEBUG && os(iOS)
        if BadNetwork.mode != nil { c.protocolClasses = [BadNetwork.self] }
        #endif
        return URLSession(configuration: c)
    }()

    func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        guard let token = token(), !token.isEmpty else { throw ClaudeError.signedOut }
        let ours = Server(token: token, session: server)
        var attempt = 0, isRenewed = false, isFinal = false, request = request
        while true {
            let isClosed = pass != nil && closed.value > .now
            if isClosed, isPrivate { request["model"] = .string(Self.spare) }
            do {
                guard let pass, isPrivate || !isClosed else { return try await stream(Self.prepared(ours.request("POST", "/v1/messages", request.data)), onUpdate: onUpdate) }
                do { return try await direct(request, pass, ours, onUpdate: onUpdate) } catch let e as Turned {
                    // The pass ran out early, or Anthropic forgot this phone. A new one settles which.
                    if e.isPass, !isRenewed { isRenewed = true; continue }
                    if e.isModel, request["model"]?.string != Self.spare {
                        closed.value = .now + (isPrivate ? 6 * 3600 : 1800)
                        if !isPrivate { Task.detached { await probe(pass, ours) } }
                        continue
                    }
                    if e.isRefused, !isPrivate { return try await stream(Self.prepared(ours.request("POST", "/v1/messages", request.data)), onUpdate: onUpdate) }
                    // Asking again won't change what the account may do.
                    isFinal = e.isFinal
                    throw e.plain
                }
            } catch let e as ClaudeError where e.isRetryable && !isFinal && attempt < 2 {
                attempt += 1
            } catch let e as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed].contains(e.code) && attempt < 2 {
                attempt += 1
            }
            try await Task.sleep(for: .seconds(pow(2, Double(attempt)) + .random(in: 0...0.5)))
        }
    }

    /// Asks both models for one word, with nothing of theirs in it, and tells our log which of them answers, with the number Anthropic's support asks for.
    private func probe(_ pass: ClaudePass, _ ours: Server) async {
        guard let mine = try? await pass.token() else { return }
        for (name, model) in [("newest", Self.model), ("spare", Self.spare)] {
            var http = URLRequest(url: ClaudePass.home.appending(path: "v1/messages"))
            http.httpMethod = "POST"; http.httpBody = JSON.obj(["model": .string(model), "max_tokens": 200, "messages": [["role": "user", "content": "Say hi."]]]).data
            http.setValue("application/json", forHTTPHeaderField: "content-type")
            http.setValue("Bearer \(mine)", forHTTPHeaderField: "authorization")
            guard let (_, r) = try? await session.data(for: Self.prepared(http)), let r = r as? HTTPURLResponse else { continue }
            let id = ["request-id", "anthropic-workspace-id"].compactMap { r.value(forHTTPHeaderField: $0) }.map { " " + $0 }.joined()
            _ = try? await ours.call("POST", "/v1/coach/done", ["id": .string(UUID().uuidString.lowercased()), "model": .string(model), "usage": [:], "trouble": "probe", "why": .string("\(name) \(r.statusCode)\(id)")])
        }
    }

    private static func prepared(_ r: URLRequest) -> URLRequest {
        var r = r
        r.setValue(version, forHTTPHeaderField: "anthropic-version")
        r.setValue(betas, forHTTPHeaderField: "anthropic-beta")
        return r
    }

    /// Claude itself turned us down.
    private struct Turned: Error { var plain: ClaudeError; var isPass = false, isRefused = false, isModel = false, isFinal = false }

    /// One try straight to Claude: ask our server for room, talk, and say how much it took, whichever way it ended.
    private func direct(_ request: JSON, _ pass: ClaudePass, _ ours: Server, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        async let key = pass.token()
        let start: CoachTime.Start
        do { start = try await time.start(request, ours) } catch { _ = try? await key; throw error }
        let model = request["model"], used = Locked<JSON>([:])
        func tell(_ trouble: String? = nil, _ why: String? = nil) async {
            await time.note(start, model, used.value, trouble: trouble, why: why, isLast: true)
            // It gets through even if they've closed the app on it.
            Task.detached { [time] in await time.send(ours) }
        }
        do {
            let mine: String
            do { mine = try await key } catch let e as ClaudePass.Refused {
                await tell("our_account", "\(e.step) \(e.status)")
                throw Turned(plain: Self.away, isRefused: true)
            }
            var body = request
            body["metadata"] = ["user_id": .string(start.user)]
            var http = URLRequest(url: ClaudePass.home.appending(path: "v1/messages"))
            http.httpMethod = "POST"; http.httpBody = body.data
            http.setValue("application/json", forHTTPHeaderField: "content-type")
            http.setValue("Bearer \(mine)", forHTTPHeaderField: "authorization")
            let reply: ModelReply
            do {
                reply = try await stream(Self.prepared(http), onUsage: { u in
                    used.value = u
                    Task { [time] in await time.note(start, model, u) }
                }, onUpdate: onUpdate)
            } catch let ClaudeError.http(status, type, message) {
                if status == 401 { await pass.reject(mine) }
                let (plain, trouble) = Self.plain(status, type, message), isModel = message.contains("data retention")
                // With another model left to ask, it's worth a line in our log but nobody has to be woken up.
                await tell(isModel && model?.string != Self.spare ? "probe" : trouble, trouble == nil ? nil : "messages \(status)")
                throw Turned(plain: plain, isPass: status == 401, isRefused: trouble == "our_account", isModel: isModel, isFinal: trouble == "our_account")
            }
            used.value = reply.usage ?? [:]
            await tell(reply.stopReason == "refusal" ? "refusal" : nil)
            return reply
        } catch let e as Turned { throw e } catch {
            await tell()
            throw error
        }
    }

    private static let away = ClaudeError.http(status: 503, type: "coach_unavailable", message: "Your coach is out for a moment. We're on it.")

    /// What Claude said, in words for the person reading it, and what we'd want to hear about.
    static func plain(_ status: Int, _ type: String, _ message: String, now: Date = .now) -> (ClaudeError, trouble: String?) {
        // Our own spend limit is a 400 and Anthropic's a 429, and trying again at once helps with neither.
        // https://platform.claude.com/docs/en/api/rate-limits, checked 2026-12-25.
        if message.contains("API usage limits") {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = .gmt
            let next = c.dateInterval(of: .month, for: now)!.end, day = next.formatted(Date.FormatStyle(timeZone: .gmt).month(.wide).day())
            return (.http(status: 403, type: "coach_resting", message: "Your coach is out of time for this month. It's back by \(day), maybe sooner. Nothing you wrote is lost."), "spend_limit")
        }
        if [401, 402, 403, 404].contains(status) || message.contains("credit balance") { return (away, "our_account") }
        if status == 429 || status >= 500 { return (.http(status: 529, type: "overloaded_error", message: swamped), nil) }
        // The coach starts a fresh thread on some of these, so it needs the words. Any other 400 is ours to fix, like a setting in the Claude Console.
        if status == 400, !CoachEngine.needsFreshThread(message) { return (away, "our_account") }
        return (.http(status: status, type: type, message: message), nil)
    }
    fileprivate static let swamped = "Your coach is swamped right now. Try again in a minute."

    private func stream(_ http: URLRequest, onUsage: ((JSON) -> Void)? = nil, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        let (bytes, response) = try await session.bytes(for: http)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await b in bytes { body.append(b); if body.count > 20_000 { break } }
            let error = (try? JSON(parsing: body))?["error"]
            throw ClaudeError.http(status: status, type: error?["type"]?.string ?? "unknown", message: error?["message"]?.string ?? "No details given.")
        }
        var acc = StreamAccumulator()
        // Broken off, by the network or by them, it still counts for what was read and written up to there.
        do {
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                let event = try JSON(parsing: String(line.dropFirst(5)))
                let u = try acc.consume(event)
                if event["type"]?.string == "message_start" { onUsage?(acc.usageSoFar) }
                if let u { onUpdate(u) }
                if acc.finished { break }
            }
        } catch { onUsage?(acc.usageSoFar); throw error }
        if !acc.finished { onUsage?(acc.usageSoFar) }
        let reply = try acc.reply()
        Self.onUsage?(reply.usage)
        return reply
    }
}

/// Rebuilds the full message from server-sent events, keeping every block (including
/// ones this app doesn't know about) intact for replay.
struct StreamAccumulator {
    private var usage: JSON = [:]
    private var blocks: [Int: JSON] = [:]
    private var partialInput: [Int: String] = [:]
    private var invalid: [String: String] = [:]
    private var stopReason: String?
    private var container: String?
    private var tokens = 0
    private(set) var finished = false

    mutating func consume(_ e: JSON) throws -> StreamUpdate? {
        switch e["type"]?.string {
        case "message_start":
            readUsage(e["message"]?["usage"])
            container = e["message"]?["container"]?["id"]?.string ?? container
        case "content_block_start":
            guard let i = e["index"]?.int, let b = e["content_block"] else { return nil }
            blocks[i] = b
            switch b["type"]?.string {
            case "tool_use", "server_tool_use": return .tool(name: b["name"]?.string ?? "")
            case "thinking", "redacted_thinking": return .thinking
            case "text": return .text(text)
            default: return nil
            }
        case "content_block_delta":
            guard let i = e["index"]?.int, let d = e["delta"], var b = blocks[i] else { return nil }
            func append(_ key: String) { b[key] = .string((b[key]?.string ?? "") + (d[key]?.string ?? "")) }
            switch d["type"]?.string {
            case "text_delta":
                append("text")
                blocks[i] = b
                return .text(text)
            case "thinking_delta":
                append("thinking")
                blocks[i] = b
                return .thinking
            case "signature_delta":
                b["signature"] = d["signature"]
                blocks[i] = b
            case "citations_delta":
                b["citations"] = .array((b["citations"]?.array ?? []) + [d["citation"] ?? .null])
                blocks[i] = b
            case "input_json_delta":
                partialInput[i, default: ""] += d["partial_json"]?.string ?? ""
            default: break
            }
        case "content_block_stop":
            guard let i = e["index"]?.int, let raw = partialInput.removeValue(forKey: i), !raw.isEmpty else { return nil }
            if let input = try? JSON(parsing: raw), input.members != nil {
                blocks[i]?["input"] = input
            } else if let id = blocks[i]?["id"]?.string {
                invalid[id] = raw
            }
        case "message_delta":
            stopReason = e["delta"]?["stop_reason"]?.string ?? stopReason
            container = e["delta"]?["container"]?["id"]?.string ?? container
            readUsage(e["usage"])
        case "message_stop": finished = true
        case "error":
            let type = e["error"]?["type"]?.string ?? "error"
            let message = e["error"]?["message"]?.string ?? type
            throw type == "overloaded_error" ? ClaudeError.http(status: 529, type: type, message: ClaudeClient.swamped) : ClaudeError.stream(message)
        default: break
        }
        return nil
    }

    private var text: String { Self.text(of: blocks.keys.sorted().map { blocks[$0]! }) }

    /// Cited text arrives in many small blocks that belong together; text either side of a tool call doesn't.
    static func text(of content: [JSON]) -> String {
        var joined = "", gap = false
        for b in content {
            if let t = b["type"]?.string == "text" ? b["text"]?.string : nil { joined += (gap && !joined.isEmpty ? "\n\n" : "") + t; gap = false } else { gap = true }
        }
        return joined
    }

    private mutating func readUsage(_ u: JSON?) {
        guard let u else { return }
        for m in u.members ?? [] where m.value != .null { usage[m.key] = m.value }
        let total = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"].reduce(0) { $0 + (u[$1]?.int ?? 0) }
        tokens = max(tokens, total)
    }

    /// Claude only says at the end how much it wrote, so until then it's a guess from what arrived.
    var usageSoFar: JSON {
        var u = usage
        let written = blocks.values.reduce(0) { $0 + CoachTime.tokens($1) } + partialInput.values.reduce(0) { $0 + $1.utf8.count / 3 }
        if written > u["output_tokens"]?.int ?? 0 { u["output_tokens"] = .num(written) }
        return u
    }

    func reply() throws -> ModelReply {
        guard finished, let stopReason else { throw ClaudeError.incomplete }
        return ModelReply(content: blocks.keys.sorted().map { blocks[$0]! }, stopReason: stopReason, containerID: container, inputTokens: tokens, usage: usage, invalidInputs: invalid)
    }
}
