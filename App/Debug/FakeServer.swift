#if DEBUG
import Foundation

/// Nines' server, made up, for tests that tap through the app. `Tests/Fixtures/contract.json` holds both to the same shapes.
///
/// `-cloud new|newout|trial|low|out|given|apple|free|locked|unlocked|expired|broken` is how the account stands. Leave it out for a trial that's just begun.
/// `given` is a used-up trial the first time the app asks, and a free plan after that.
/// The coach's own replies come from `BadNetwork`.
final class FakeServer: URLProtocol {
    static let state = UserDefaults.standard.string(forKey: "cloud") ?? "trial"
    static var isOn: Bool { UserDefaults.standard.string(forKey: "server") == nil && UserDefaults.standard.bool(forKey: "fakekey") }

    static func set(_ me: inout Me) {
        me.consented = !state.hasPrefix("new")
        switch state {
        case "low": me.usage.used = 0.85
        case "out", "newout", "given": me.usage.used = 1
        case "apple":
            me.plan = .init(source: "apple", product: "com.maruthgoyal.nines.monthly", valid_until: .now.addingTimeInterval(20 * 86400), renews: true)
            me.usage = .init(used: 0.35, resets_at: .now.addingTimeInterval(9 * 86400))
        case "free": give(&me)
        // Locked by a phone that's gone. The code is 0000-0000-0000-0000-0000-0000-00VM.
        // From before backups were locked.
        case "unlocked": me.rev = 3
        case "locked": me.lock = Lock(secret: Data(count: 16)).id; me.rev = 3
        default: break
        }
    }

    private static func give(_ me: inout Me) {
        me.plan = .init(source: "free", valid_until: .now.addingTimeInterval(365 * 86400), renews: false)
        me.usage = .init(used: 0.1, resets_at: .now.addingTimeInterval(9 * 86400))
    }

    nonisolated(unsafe) private static var me: Me = {
        var m = Me(id: "3f6c1d1e-0000-4000-8000-000000000001", email: "sam@example.com", plan: .init(source: "trial", renews: false), usage: .init(used: 0.2), consented: true, rev: 0)
        set(&m)
        return m
    }()
    private static let lock = NSLock()

    /// What the phone that's gone had saved.
    private static let kept: [JSON] = {
        let l = Lock(secret: Data(count: 16))
        var them = Profile(), wants = Prefs()
        them.name = "Sam"; them.onboarded = true; them.committed = true; them.toured = true
        wants.proactive = false; wants.calendarConnected = true
        func box(_ kind: RecordStore.Kind, _ key: String, _ d: Data?) -> JSON? {
            guard let d else { return nil }
            let c = RecordStore.Change(kind: kind, key: key, order: 0, payload: d, stamp: 0)
            if state == "unlocked" { return ["kind": .string(kind.rawValue), "key": .string(key), "order": 0, "payload": (try? JSON(parsing: d)) ?? .null] }
            return (try? l.seal(c)).map { ["kind": .string(Lock.kind), "key": .string(l.name(c)), "order": 0, "payload": .string($0.base64EncodedString())] }
        }
        return [box(.profile, "me", try? JSON.encoder.encode(them)), box(.prefs, "me", try? JSON.encoder.encode(wants)),
                box(.chat, "hello", try? JSON.encoder.encode(ChatMessage(id: "hello", role: .coach, text: "Good session today")))].compactMap { $0 }
    }()

    override class func canInit(with request: URLRequest) -> Bool { isOn }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, body) = Self.lock.withLock { Self.answer(request) }
        guard status > 0 else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func answer(_ r: URLRequest) -> (Int, Data) {
        func fail(_ status: Int, _ type: String, _ message: String) -> (Int, Data) { (status, JSON.obj(["type": "error", "error": .obj(["type": .string(type), "message": .string(message)])]).data) }
        func account() -> (Int, Data) { (200, (try? JSON.encoder.encode(me)) ?? Data()) }
        if BadNetwork.mode == "offline" { return (0, Data()) }
        if state == "broken" { return fail(500, "api_error", "Something went wrong on our side. Try again in a minute.") }
        let path = r.url?.path() ?? "", body = (try? JSON(parsing: r.sentBody)) ?? .null
        if path.hasPrefix("/v1/auth/"), path != "/v1/auth/signout" { return (200, (try? JSON.encoder.encode(SignedIn(token: "nines_made-up", account: me))) ?? Data()) }
        guard state != "expired", r.value(forHTTPHeaderField: "authorization") == "Bearer nines_made-up" else { return fail(401, "authentication_error", "Sign in again.") }
        switch (r.httpMethod ?? "", path) {
        case ("GET", "/v1/account"):
            defer { if state == "given" { give(&me) } }
            return account()
        case ("POST", "/v1/account/consent"): me.consented = true; return account()
        case ("GET", "/v1/account/export"): return (200, Data(#"{"account":{},"records":[]}"#.utf8))
        case ("POST", "/v1/billing/apple"):
            me.plan = .init(source: "apple", product: "com.maruthgoyal.nines.monthly", valid_until: .now.addingTimeInterval(30 * 86400), renews: true)
            me.usage = .init(used: 0, resets_at: .now.addingTimeInterval(9 * 86400))
            return account()
        case ("POST", "/v1/sync/push"): me.rev += body["changes"]?.array?.count ?? 0; me.lock = me.lock ?? body["lock"]?.string; return (200, JSON.obj(["rev": .num(me.rev)]).data)
        case ("GET", "/v1/sync/pull") where state == "locked" && me.lock == Lock(secret: Data(count: 16)).id: return (200, JSON.obj(["changes": .array(Self.kept), "rev": .num(me.rev), "more": false]).data)
        case ("GET", "/v1/sync/pull") where state == "unlocked" && me.lock == nil && me.rev == 3: return (200, JSON.obj(["changes": .array(Self.kept), "rev": .num(me.rev), "more": false]).data)
        case ("GET", "/v1/sync/pull"): return (200, JSON.obj(["changes": [], "rev": .num(me.rev), "more": false]).data)
        case ("DELETE", "/v1/sync"): me.lock = nil; me.rev = 0; return account()
        case ("PUT", "/v1/nudge"): return (200, JSON.obj(["push": true]).data)
        case ("POST", "/v1/coach/start"): return (200, JSON.obj(["id": .string(UUID().uuidString), "user": "ab"]).data)
        case ("POST", "/v1/coach/done"): return (204, Data())
        case ("DELETE", _), ("POST", "/v1/auth/signout"), ("POST", "/v1/crashes"): return (204, Data())
        default: return fail(404, "not_found", "There's nothing here.")
        }
    }
}

extension URLRequest {
    /// A session hands the body over as a stream.
    var sentBody: Data {
        var data = httpBody ?? Data()
        guard let s = httpBodyStream else { return data }
        s.open(); defer { s.close() }
        var buffer = [UInt8](repeating: 0, count: 65536)
        while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[0..<n]) }
        return data
    }
}
#endif
