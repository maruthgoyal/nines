import Foundation

/// Who may use the key.
public struct Access: Sendable {
    /// Tailscale sign-ins, such as an email address.
    public var logins: Set<String>
    /// This Mac's name on the tailnet.
    public var host: String

    public init(logins: Set<String>, host: String) {
        self.logins = Set(logins.map { $0.lowercased() })
        self.host = host.lowercased()
    }

    /// Tailscale Serve writes the sign-in itself, and removes one that a caller made up.
    func allows(_ r: HTTPRequest) -> Bool {
        // Funnel would open this to the whole internet.
        guard r.headers["tailscale-funnel-request"] == nil else { return false }
        // Stops a web page open on this Mac from getting here through a name of its own.
        guard let name = r.headers["host"]?.lowercased(), name == host || name == host + ":443" else { return false }
        guard let login = r.headers["tailscale-user-login"]?.lowercased() else { return false }
        return logins.contains(login)
    }
}

/// Answers the app. Adds a Claude token or key to its requests and passes the replies back as they arrive, without saving
/// or logging what's in them. Also takes what the coach needs for while the app is closed, and hands out short-lived tokens.
public final class KeyServer: NSObject, URLSessionDataDelegate, Asking, @unchecked Sendable {
    /// On answers that come from here instead of from Claude, with the reason.
    public static let ownAnswer = "x-nines-server"

    private let access: Access
    private let upstream: URL
    private let key: @Sendable () -> String?
    private let passes: Passes?
    /// Set once, before the first request.
    public var watch: Watch?
    private let log: @Sendable (String) -> Void
    private var session: URLSession!
    private let asking = URLSession(configuration: .ephemeral)
    private let lock = NSLock()
    private var calls: [Int: Call] = [:]

    private struct Call { var reply: HTTPReply; var pass: String?; var began = false; let started = Date() }

    public init(access: Access, upstream: URL = URL(string: "https://api.anthropic.com")!, key: @escaping @Sendable () -> String?, passes: Passes? = nil, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.access = access
        self.passes = passes
        self.upstream = upstream
        self.key = key
        self.log = log
        super.init()
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120
        c.timeoutIntervalForResource = 900
        c.httpMaximumConnectionsPerHost = 20
        c.httpShouldSetCookies = false
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    public func handle(_ r: HTTPRequest, _ reply: HTTPReply) {
        guard access.allows(r) else { return own(reply, 403, "not-allowed", "This device isn't signed in to Tailscale as someone who may use this server.") }
        let ask = "\(r.method) \(r.path)"
        // Nothing else of Anthropic's API is reachable from here.
        guard ["GET /ready", "POST /v1/messages", "POST /nines/token", "PUT /nines/phone", "DELETE /nines/phone"].contains(ask) else { return own(reply, 404, "not-found", "There's nothing here.") }
        // Off the connection's queue, since these can wait for the network.
        Task.detached { [self] in
            switch ask {
            case "PUT /nines/phone":
                guard let watch else { return own(reply, 404, "not-found", "There's nothing here.") }
                do {
                    let texts = try await watch.receive(Watch.decoder.decode(Watch.Phone.self, from: r.body))
                    try answer(reply, PhoneAnswer(texts: texts, push: await watch.canText, tokens: passes != nil))
                } catch { own(reply, 400, "unreadable", "The server couldn't read that.") }
            case "DELETE /nines/phone":
                await watch?.forget()
                reply.answer(204, [Self.ownAnswer: "forgotten"])
            case "POST /nines/token":
                guard let passes else { return own(reply, 503, "no-tokens", "Short-lived tokens aren't set up.") }
                do { try answer(reply, await passes.fresh()) } catch {
                    log("no token: \(error)")
                    own(reply, 502, "no-token", "Anthropic didn't give the server a token.")
                }
            default:
                guard let c = await credential() else { return own(reply, 503, "no-key", "The server has no Claude key yet.") }
                if r.path == "/ready" { return reply.answer(204, [Self.ownAnswer: "ready"]) }
                forward(r, c, reply)
            }
        }
    }

    private struct PhoneAnswer: Encodable { var texts: [Watch.Text]; var push: Bool; var tokens: Bool }

    private func answer(_ reply: HTTPReply, _ value: some Encodable) throws {
        reply.answer(200, [Self.ownAnswer: "ok", "content-type": "application/json", "cache-control": "no-store"], try Watch.encoder.encode(value))
    }

    private enum Credential {
        case pass(String), key(String)
        func add(to r: inout URLRequest) {
            switch self {
            case .pass(let t): r.setValue("Bearer \(t)", forHTTPHeaderField: "authorization")
            case .key(let k): r.setValue(k, forHTTPHeaderField: "x-api-key")
            }
        }
        var token: String? { if case .pass(let t) = self { t } else { nil } }
    }

    /// A short-lived token when they're set up, or else the key.
    private func credential() async -> Credential? {
        if let passes {
            do { return .pass(try await passes.usable().token) } catch { log("no token: \(error)") }
        }
        return key().flatMap { $0.isEmpty ? nil : .key($0) }
    }

    // MARK: For the coach on this Mac

    public struct Refused: Error { public var status: Int, kind: String }

    public func ask(_ request: [String: Any], version: String, betas: String?) async throws -> Data {
        guard let c = await credential() else { throw Refused(status: 0, kind: "no key") }
        var r = URLRequest(url: upstream.appending(path: "v1/messages"))
        r.httpMethod = "POST"
        r.timeoutInterval = 600   // nothing arrives until the answer is complete
        r.httpBody = try JSONSerialization.data(withJSONObject: request, options: .sortedKeys)
        r.setValue("application/json", forHTTPHeaderField: "content-type")
        r.setValue(version, forHTTPHeaderField: "anthropic-version")
        r.setValue(betas, forHTTPHeaderField: "anthropic-beta")
        c.add(to: &r)
        let (d, response) = try await asking.data(for: r, delegate: StaysPut())
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, let t = c.token { await passes?.drop(t) }
        guard status == 200 else {
            struct Problem: Decodable { struct Inner: Decodable { var type: String }; var error: Inner }
            throw Refused(status: status, kind: (try? JSONDecoder().decode(Problem.self, from: d))?.error.type ?? "unknown")
        }
        struct Used: Decodable { struct Usage: Decodable { var input_tokens: Int?, output_tokens: Int? }; var usage: Usage? }
        if let u = (try? JSONDecoder().decode(Used.self, from: d))?.usage { log("looked with \(u.input_tokens ?? 0) tokens in, \(u.output_tokens ?? 0) out") }
        return d
    }

    private func own(_ reply: HTTPReply, _ status: Int, _ reason: String, _ message: String) {
        log("\(status) \(reason)")
        let body = try? JSONSerialization.data(withJSONObject: ["type": "error", "error": ["type": reason, "message": message]])
        reply.answer(status, [Self.ownAnswer: reason, "content-type": "application/json"], body ?? Data())
    }

    private func forward(_ r: HTTPRequest, _ c: Credential, _ reply: HTTPReply) {
        var out = URLRequest(url: upstream.appending(path: "v1/messages"))
        out.httpMethod = "POST"
        out.httpBody = r.body
        for name in ["content-type", "anthropic-version", "anthropic-beta"] { out.setValue(r.headers[name], forHTTPHeaderField: name) }
        out.setValue("identity", forHTTPHeaderField: "accept-encoding")
        c.add(to: &out)
        let task = session.dataTask(with: out)
        lock.withLock { calls[task.taskIdentifier] = Call(reply: reply, pass: c.token) }
        // Nobody is left to read it, so don't pay for the rest.
        reply.onClose { task.cancel() }
        task.resume()
    }

    // MARK: Claude's side

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        let reply = lock.withLock { calls[dataTask.taskIdentifier]?.began = true; return calls[dataTask.taskIdentifier]?.reply }
        var headers: [String: String] = [:]
        for name in ["content-type", "request-id", "retry-after"] { headers[name] = http?.value(forHTTPHeaderField: name) }
        reply?.begin(http?.statusCode ?? 502, headers)
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { calls[dataTask.taskIdentifier]?.reply }?.send(data)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let call = lock.withLock({ calls.removeValue(forKey: task.taskIdentifier) }) else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401, let pass = call.pass { Task { await passes?.drop(pass) } }
        let seconds = String(format: "%.1fs", Date().timeIntervalSince(call.started))
        guard let error else { log("\(status) in \(seconds)"); return call.reply.end() }
        if call.began {
            log("\(status) broke off after \(seconds), code \((error as NSError).code)")
            call.reply.abort()
        } else {
            log("couldn't reach Claude, code \((error as NSError).code)")
            own(call.reply, 502, "unreachable", "The server couldn't reach Claude.")
        }
    }

    /// The key goes to Anthropic's address and nowhere it might point to.
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Keys and tokens go to the address they're meant for, and nowhere it might point to.
final class StaysPut: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
