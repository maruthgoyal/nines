import Foundation

/// The small server on your Mac that keeps the Claude key (see docs/SERVER.md). The coach itself still runs here.
final class CoachServer: @unchecked Sendable {
    static let shared = CoachServer(address: { CoachServer.host.flatMap { URL(string: "https://\($0)") } }, saved: .standard)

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

    init(address: @escaping @Sendable () -> URL?, saved: UserDefaults? = nil) {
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

    private func reset() {
        lock.withLock {
            restingUntil = .distantPast
            counts = Record()
            saved?.removeObject(forKey: Self.triedKey)
            saved?.removeObject(forKey: Self.answeredKey)
        }
    }
}
