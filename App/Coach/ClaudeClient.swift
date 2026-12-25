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
/// Claude through our server; demo mode and tests plug in here, so they exercise the same agent loop.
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
        // Written by our server, for the person reading it.
        case .http(402, _, let m), .http(403, _, let m), .http(413, _, let m), .http(429, _, let m), .http(502, _, let m), .http(503, _, let m), .http(529, _, let m): m
        case .http(let s, _, let m): "Something went wrong on our side (\(s)): \(m)"
        case .stream(let m): "The reply broke off: \(m)"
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
    static let version = "2026-10-21"
    /// If a safety classifier declines a turn by mistake, Anthropic retries it on another model.
    static let betas = "server-side-fallback-2026-07-01"

    /// Test runs add up token counts here.
    nonisolated(unsafe) static var onUsage: ((JSON?) -> Void)?

    /// Who's asking. Our server adds the Claude key, so there isn't one in the app.
    var token: @Sendable () -> String?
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
        var http = Server(token: token).request("POST", "/v1/messages", request.data)
        http.setValue(Self.version, forHTTPHeaderField: "anthropic-version")
        http.setValue(Self.betas, forHTTPHeaderField: "anthropic-beta")

        var attempt = 0
        while true {
            do {
                return try await stream(http, onUpdate: onUpdate)
            } catch let e as ClaudeError where e.isRetryable && attempt < 2 {
                attempt += 1
            } catch let e as URLError where [.networkConnectionLost, .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .secureConnectionFailed].contains(e.code) && attempt < 2 {
                attempt += 1
            }
            try await Task.sleep(for: .seconds(pow(2, Double(attempt)) + .random(in: 0...0.5)))
        }
    }

    private func stream(_ http: URLRequest, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        let (bytes, response) = try await session.bytes(for: http)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var body = Data()
            for try await b in bytes { body.append(b); if body.count > 20_000 { break } }
            let error = (try? JSON(parsing: body))?["error"]
            throw ClaudeError.http(status: status, type: error?["type"]?.string ?? "unknown", message: error?["message"]?.string ?? "No details given.")
        }
        var acc = StreamAccumulator()
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let event = try JSON(parsing: String(line.dropFirst(5)))
            if let u = try acc.consume(event) { onUpdate(u) }
            if acc.finished { break }
        }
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
            throw type == "overloaded_error" ? ClaudeError.http(status: 529, type: type, message: message) : ClaudeError.stream(message)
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

    func reply() throws -> ModelReply {
        guard finished, let stopReason else { throw ClaudeError.incomplete }
        return ModelReply(content: blocks.keys.sorted().map { blocks[$0]! }, stopReason: stopReason, containerID: container, inputTokens: tokens, usage: usage, invalidInputs: invalid)
    }
}
