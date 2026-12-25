import Foundation

/// The small server on your Mac that keeps the Claude key (see docs/SERVER.md). The coach you chat with still runs here.
/// What the Mac needs to text first is MacLink's job.
final class CoachServer: @unchecked Sendable {
    static let shared = CoachServer(address: { CoachServer.host.flatMap { URL(string: "https://\($0)") } }, saved: .standard, loadPass: { Keychain.pass }, storePass: { Keychain.pass = $0 })

    enum Problem: Error, Equatable {
        case offline, unreachable, notAllowed, noKey, badKey, cantReachClaude

        var text: String {
            switch self {
            case .offline: "You're offline."
            case .unreachable: "Can't reach your Mac. Check it's on, and that Tailscale is connected on this phone."
            case .notAllowed: "Your Mac doesn't let this phone in. Both need the same Tailscale sign-in."
            case .noKey: "Your Mac has no Claude key yet. Run Tools/server.sh set-key there."
            case .badKey: "The Claude key on your Mac doesn't work any more. Run Tools/server.sh set-key there."
            case .cantReachClaude: "Your Mac is on, but it can't reach Claude."
            }
        }
    }

    /// How often it could be used, to see whether it can be relied on.
    struct Record: Equatable {
        var answered = 0, tried = 0
        var text: String? { tried == 0 ? nil : "Answered \(answered) of \(tried) times" }
    }

    let address: @Sendable () -> URL?
    private let saved: UserDefaults?
    private let lock = NSLock()
    private var restingUntil = Date.distantPast
    private var counts = Record()
    private let loadPass: @Sendable () -> Keychain.Pass?, storePass: @Sendable (Keychain.Pass?) -> Void
    private var held: Keychain.Pass??
    private var askedForPass = Date.distantPast

    init(address: @escaping @Sendable () -> URL?, saved: UserDefaults? = nil, loadPass: @escaping @Sendable () -> Keychain.Pass? = { nil }, storePass: @escaping @Sendable (Keychain.Pass?) -> Void = { _ in }) {
        self.loadPass = loadPass; self.storePass = storePass
        self.address = address
        self.saved = saved
        counts = Record(answered: saved?.integer(forKey: Self.answeredKey) ?? 0, tried: saved?.integer(forKey: Self.triedKey) ?? 0)
    }

    // MARK: Its name

    private static let hostKey = "coachServer" + Sandbox.suffix, answeredKey = "coachServerAnswered" + Sandbox.suffix, triedKey = "coachServerTried" + Sandbox.suffix

    /// What was entered in Settings, or else what this copy of the app was built with. An empty name means "stop using it".
    static var host: String? {
        get {
            if let s = UserDefaults.standard.string(forKey: hostKey) { return clean(s) }
            return Sandbox.hidesKey ? nil : (Bundle.main.object(forInfoDictionaryKey: "CoachServer") as? String).flatMap(clean)
        }
        set { UserDefaults.standard.set(newValue ?? "", forKey: hostKey); shared.reset() }
    }

    static func forget() { UserDefaults.standard.removeObject(forKey: hostKey); shared.reset() }

    /// Only names that Tailscale hands out, so what you tell your coach can't be sent somewhere else by a typo.
    static func clean(_ s: String) -> String? {
        var s = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("https://") { s.removeFirst(8) }
        while s.hasSuffix("/") || s.hasSuffix(".") { s.removeLast() }
        return s.wholeMatch(of: /[a-z0-9-]+\.[a-z0-9-]+\.ts\.net/) == nil ? nil : s
    }

    /// Checks that it can be used before keeping it.
    static func save(_ typed: String) async -> String? {
        guard let name = clean(typed) else { return "That should look like your-mac.your-tailnet.ts.net." }
        do {
            if let p = try await shared.check(URL(string: "https://\(name)")!, URLSession(configuration: .ephemeral)) { return p.text }
        } catch { return Problem.unreachable.text }
        host = name
        return nil
    }

    // MARK: Using it

    /// A quick question first, so a Mac that's off costs seconds and not minutes.
    func check(_ address: URL, _ session: URLSession) async throws -> Problem? {
        var r = URLRequest(url: address.appending(path: "ready"))
        r.timeoutInterval = 4
        r.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (_, response) = try await session.data(for: r)
            return (response as? HTTPURLResponse)?.statusCode == 204 ? nil : Self.problem(in: response) ?? .unreachable
        } catch let e as URLError {
            if e.code == .cancelled { throw e }
            return [.notConnectedToInternet, .dataNotAllowed].contains(e.code) ? .offline : .unreachable
        }
    }

    /// What's wrong with the server itself, or nil if the answer is Claude's own.
    static func problem(in response: URLResponse) -> Problem? {
        guard let r = response as? HTTPURLResponse else { return .unreachable }
        switch r.value(forHTTPHeaderField: "x-nines-server") {
        case "not-allowed": return .notAllowed
        case "no-key": return .noKey
        case "unreachable": return .cantReachClaude
        case .some: return .unreachable
        case nil: break
        }
        if r.statusCode == 401 { return .badKey }
        // Tailscale answers by itself when the server isn't running. Claude's answers carry an ID.
        return r.value(forHTTPHeaderField: "request-id") == nil ? .unreachable : nil
    }

    /// After it failed, the key on this phone is used for a minute without asking again, so a chat at the gym isn't slowed down.
    var isResting: Bool { lock.withLock { restingUntil > .now } }
    var record: Record { lock.withLock { counts } }

    func note(_ problem: Problem?) {
        // No connection at all says nothing about the Mac.
        if problem == .offline { return }
        lock.withLock {
            restingUntil = problem == nil ? .distantPast : .now + 60
            counts.tried += 1
            if problem == nil { counts.answered += 1 }
            saved?.set(counts.tried, forKey: Self.triedKey)
            saved?.set(counts.answered, forKey: Self.answeredKey)
        }
    }

    // MARK: Short-lived tokens

    /// Lets this phone ask Claude directly, also while the Mac can't be reached. Nil once there's too little left for a long answer.
    var pass: String? {
        lock.withLock {
            if held == nil { held = .some(loadPass()) }
            guard let p = held ?? nil, p.expires.timeIntervalSinceNow > 300 else { return nil }
            return p.token
        }
    }
    func keep(_ p: Keychain.Pass?) { lock.withLock { held = .some(p); storePass(p) } }
    /// Claude turned it down.
    func dropPass(_ token: String) { lock.withLock { if (held ?? nil)?.token == token { held = .some(nil); storePass(nil); askedForPass = .distantPast } } }

    /// Gets a new one while the Mac is in reach, at most every ten minutes. The Mac hands back the same one until a quarter of it is used.
    func renewPass(_ session: URLSession) async {
        guard let address = address(), lock.withLock({
            guard askedForPass.timeIntervalSinceNow < -600 else { return false }
            askedForPass = .now
            return true
        }) else { return }
        var r = URLRequest(url: address.appending(path: "nines/token"))
        r.httpMethod = "POST"
        r.timeoutInterval = 20
        guard let (d, response) = try? await session.data(for: r), let http = response as? HTTPURLResponse else { return }
        // Tokens were taken away on the Mac. What's here runs out by itself.
        guard http.statusCode == 200, http.value(forHTTPHeaderField: "x-nines-server") == "ok", let j = try? JSON(parsing: d), let t = j["token"]?.string, let e = j["expires"]?.string.flatMap(Dates.parse) else { return }
        // Not if they stopped using this Mac in the meantime.
        if self.address() == address { keep(.init(token: t, expires: e)) }
    }

    private func reset() {
        lock.withLock {
            held = .some(nil)
            storePass(nil)
            askedForPass = .distantPast
            restingUntil = .distantPast
            counts = Record()
            saved?.removeObject(forKey: Self.triedKey)
            saved?.removeObject(forKey: Self.answeredKey)
        }
    }
}
