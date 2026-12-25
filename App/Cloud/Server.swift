import Foundation

/// Nines' own server: accounts, plans, backup, and the way to Claude. `Backend/` has the other side.
struct Server: Sendable {
    /// Set in Config/App.xcconfig. `-server http://localhost:8080` in debug builds.
    static let home: URL = {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "server"), let u = URL(string: s) { return u }
        #endif
        return (Bundle.main.object(forInfoDictionaryKey: "NinesServer") as? String).flatMap { URL(string: $0) } ?? URL(string: "http://localhost:8080")!
    }()
    static let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    var home = Server.home
    var token: String?
    var session = Server.usual

    static let usual: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        #if DEBUG && os(iOS)
        if FakeServer.isOn { c.protocolClasses = [FakeServer.self] }
        #endif
        return URLSession(configuration: c)
    }()

    func request(_ method: String, _ path: String, _ body: Data? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: home)!)
        r.httpMethod = method
        r.httpBody = body
        if body != nil { r.setValue("application/json", forHTTPHeaderField: "content-type") }
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "authorization") }
        r.setValue(Self.appVersion, forHTTPHeaderField: "x-nines-app")
        return r
    }

    @discardableResult
    func call(_ method: String, _ path: String, _ body: JSON? = nil) async throws -> Data { try await call(method, path, raw: body?.data) }

    @discardableResult
    func call(_ method: String, _ path: String, raw body: Data?) async throws -> Data {
        let (data, response) = try await session.data(for: request(method, path, body))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ServerError(status: status, body: data) }
        return data
    }
}

/// What went wrong, in the words the server chose for the person reading them.
struct ServerError: LocalizedError, Equatable {
    var status: Int
    var type: String
    var message: String

    init(status: Int, type: String, message: String) { self.status = status; self.type = type; self.message = message }
    init(status: Int, body: Data) {
        let e = (try? JSON(parsing: body))?["error"]
        self.init(status: status, type: e?["type"]?.string ?? "unknown", message: e?["message"]?.string ?? "Something went wrong on our side. Try again in a minute.")
    }
    var errorDescription: String? { message }
}

/// The account as the server last described it.
struct Me: Codable, Equatable {
    struct Plan: Codable, Equatable {
        /// "apple", "trial", or "free" when we gave it to them.
        var source: String
        var product: String?
        var valid_until: Date?
        var renews: Bool

        /// Has a full plan, bought or given.
        var isPaid: Bool { source != "trial" }
        var isFree: Bool { source == "free" }
    }
    struct Usage: Codable, Equatable {
        /// From 0 to 1.
        var used: Double
        var resets_at: Date?
    }

    var id: String
    var email: String?
    var plan: Plan
    var usage: Usage
    var consented: Bool
    /// The newest change in the backup. Zero means there is none.
    var rev: Int
    /// Which key the backup is locked with (`Lock.id`). Nothing until the first locked change arrives.
    var lock: String?
    /// Whether chats go straight to Claude instead of through our server.
    var direct: Bool?

    var isOut: Bool { usage.used >= 1 }
    /// Most of the free trial is gone, but not all of it.
    var isNearlyOut: Bool { !plan.isPaid && usage.used >= 0.8 && !isOut }
}

struct SignedIn: Codable, Equatable {
    var token: String
    var account: Me
}

extension Error {
    /// For showing to someone: no codes, no jargon.
    var spoken: String {
        guard let e = self as? URLError else { return localizedDescription }
        return switch e.code {
        case .notConnectedToInternet, .dataNotAllowed: "You're offline. Try again when you're back."
        default: "Couldn't reach Nines. Check your connection and try again."
        }
    }
}
