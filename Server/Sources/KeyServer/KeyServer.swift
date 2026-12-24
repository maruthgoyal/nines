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

/// Adds the Claude key to requests from the app and passes the replies back as they arrive.
/// Never saves or logs what's in them.
public final class KeyServer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    /// On answers that come from here instead of from Claude, with the reason.
    public static let ownAnswer = "x-nines-server"

    private let access: Access
    private let upstream: URL
    private let key: @Sendable () -> String?
    private let log: @Sendable (String) -> Void
    private var session: URLSession!
    private let lock = NSLock()
    private var calls: [Int: Call] = [:]

    private struct Call { var reply: HTTPReply; var began = false; let started = Date() }

    public init(access: Access, upstream: URL = URL(string: "https://api.anthropic.com")!, key: @escaping @Sendable () -> String?, log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.access = access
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
        // Nothing else of Anthropic's API is reachable with the key.
        guard ["GET /ready", "POST /v1/messages"].contains("\(r.method) \(r.path)") else { return own(reply, 404, "not-found", "There's nothing here.") }
        // Off the connection's queue, since macOS may stop to ask before it hands the key over.
        DispatchQueue.global().async { [self] in
            guard let key = key(), !key.isEmpty else { return own(reply, 503, "no-key", "The server has no Claude key yet.") }
            if r.path == "/ready" { return reply.answer(204, [Self.ownAnswer: "ready"]) }
            forward(r, key, reply)
        }
    }

    private func own(_ reply: HTTPReply, _ status: Int, _ reason: String, _ message: String) {
        log("\(status) \(reason)")
        let body = try? JSONSerialization.data(withJSONObject: ["type": "error", "error": ["type": reason, "message": message]])
        reply.answer(status, [Self.ownAnswer: reason, "content-type": "application/json"], body ?? Data())
    }

    private func forward(_ r: HTTPRequest, _ key: String, _ reply: HTTPReply) {
        var out = URLRequest(url: upstream.appending(path: "v1/messages"))
        out.httpMethod = "POST"
        out.httpBody = r.body
        for name in ["content-type", "anthropic-version", "anthropic-beta"] { out.setValue(r.headers[name], forHTTPHeaderField: name) }
        out.setValue("identity", forHTTPHeaderField: "accept-encoding")
        out.setValue(key, forHTTPHeaderField: "x-api-key")
        let task = session.dataTask(with: out)
        lock.withLock { calls[task.taskIdentifier] = Call(reply: reply) }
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
