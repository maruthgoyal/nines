import XCTest
@testable import Coach

/// Talking to Claude without our server in between: the pass, the question before each reply, and the count after it.
final class DirectTests: XCTestCase {
    /// Stands in for Anthropic and for our server, and writes down who was told what.
    private final class Wire: URLProtocol {
        struct Said { var host: String, path: String, body: String, pass: String? }
        nonisolated(unsafe) static var said: [Said] = [], answer: (Said) -> (Int, String) = { _ in (500, "") }
        /// Who this test is to our server. Reports go out by themselves, so one from the test before can still turn up.
        nonisolated(unsafe) static var me = ""
        static let lock = NSLock()
        static var session: URLSession { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Wire.self]; return URLSession(configuration: c) }
        static func paths(_ host: String? = nil) -> [String] { lock.withLock { said.filter { host == nil || $0.host == host }.map(\.path) } }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let s = Said(host: request.url!.host()!, path: request.url!.path(), body: String(decoding: request.sentBody, as: UTF8.self), pass: request.value(forHTTPHeaderField: "authorization"))
            let (status, body) = Self.lock.withLock {
                if s.host != DirectTests.claude, s.pass != "Bearer " + Self.me { return (204, "") }
                Self.said.append(s)
                return Self.answer(s)
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["content-type": s.path == "/v1/messages" ? "text/event-stream" : "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            // What arrived before the line went dead has to be read first, or the error overtakes it. Without a content type,
            // the first 512 bytes would be held back to guess one.
            if body.hasSuffix("CUT") { Thread.sleep(forTimeInterval: 0.3); client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) } else { client?.urlProtocolDidFinishLoading(self) }
        }
    }

    private static let claude = "api.anthropic.com"
    private static let reply = """
    data: {"type":"message_start","message":{"usage":{"input_tokens":7,"cache_read_input_tokens":5000,"output_tokens":1}}}

    data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}

    data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"hey there you"}}

    """
    private static let end = """
    data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":9}}

    data: {"type":"message_stop"}

    """
    private static let request: JSON = ["model": .string(ClaudeClient.model), "max_tokens": 32000, "stream": true, "messages": [["role": "user", "content": "my secret knee"]]]

    /// Everything goes well, unless `odd` has another answer.
    private func client(_ odd: @escaping (Wire.Said) -> (Int, String)? = { _ in nil }) -> (ClaudeClient, CoachTime, UserDefaults) {
        var n = 0
        let me = "nines_" + UUID().uuidString
        Wire.lock.withLock {
            Wire.said = []; Wire.me = me
            Wire.answer = { s in
                if let o = odd(s) { return o }
                switch s.path {
                case "/v1/oauth/app-attest/challenge": return (200, #"{"challenge":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","expires_in":300}"#)
                case "/v1/oauth/app-attest/register", "/v1/oauth/token": n += 1; return (200, #"{"access_token":"pass\#(n)","expires_in":3600}"#)
                case "/v1/coach/start": return (200, #"{"id":"\#(UUID().uuidString)","user":"ab"}"#)
                case "/v1/coach/done": return (204, "")
                case "/v1/messages": return (200, Self.reply + Self.end)
                default: return (404, "")
                }
            }
        }
        let name = "direct-test-" + UUID().uuidString, d = UserDefaults(suiteName: name)!
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
        let time = CoachTime(saved: d)
        return (ClaudeClient(token: { me }, pass: pass(), time: time, closed: Locked(.distantPast), server: Wire.session, session: Wire.session), time, d)
    }
    private func pass(_ kept: Locked<ClaudePass.Saved?> = Locked(nil)) -> ClaudePass {
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        return ClaudePass(phone: .init(makeKey: { key }, vouch: { _, h in h }, sign: { _, h in h }, read: { kept.value }, write: { kept.value = $0 }), session: Wire.session)
    }
    private func done(_ n: Int) async throws -> [JSON] {
        for _ in 0..<100 where Wire.paths().count(where: { $0 == "/v1/coach/done" }) < n { try await Task.sleep(for: .milliseconds(30)) }
        return try Wire.lock.withLock { try Wire.said.filter { $0.path == "/v1/coach/done" }.map { try JSON(parsing: $0.body) } }
    }

    func testOurServerNeverHearsWhatsSaid() async throws {
        let (c, _, _) = client()
        let r = try await c.send(Self.request) { _ in }
        XCTAssertEqual(StreamAccumulator.text(of: r.content), "hey there you")
        let told = try await done(1)
        XCTAssertEqual(told.count, 1); XCTAssertEqual(told[0]["usage"]?["output_tokens"]?.int, 9); XCTAssertEqual(told[0]["usage"]?["cache_read_input_tokens"]?.int, 5000); XCTAssertNil(told[0]["trouble"])
        for s in Wire.said where s.host != Self.claude { XCTAssertFalse(s.body.contains("knee")); XCTAssertFalse(s.body.contains("hey")); XCTAssertEqual(s.pass, "Bearer " + Wire.me) }
        let asked = try XCTUnwrap(Wire.said.first { $0.path == "/v1/messages" })
        XCTAssertEqual(asked.host, Self.claude); XCTAssertEqual(asked.pass, "Bearer pass1", "And Claude never hears who they are to us")
        XCTAssertEqual(try JSON(parsing: asked.body)["metadata"]?["user_id"]?.string, "ab")
        // The pass is good for an hour.
        _ = try await c.send(Self.request) { _ in }
        XCTAssertEqual(Wire.paths().count { $0.contains("oauth") }, 2)
    }

    /// The same shapes the server's tests hold it to.
    func testTheServerUnderstandsIt() async throws {
        let url = Bundle(for: Self.self).url(forResource: "contract", withExtension: "json") ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/contract.json")
        let contract = try JSON(parsing: Data(contentsOf: url)), (c, _, _) = client()
        _ = try await c.send(Self.request) { _ in }
        let start = try JSON(parsing: XCTUnwrap(Wire.said.first { $0.path == "/v1/coach/start" }).body)
        XCTAssertEqual(Set(start.members!.map(\.key)), Set(contract["start"]!.members!.map(\.key))); XCTAssertEqual(Set(contract["started"]!.members!.map(\.key)), ["id", "user"])
    }

    func testNoCoachTimeLeftMeansNothingIsSent() async throws {
        let (c, _, _) = client { $0.path == "/v1/coach/start" ? (402, #"{"error":{"type":"plan_needed","message":"Pick a plan."}}"#) : nil }
        do { _ = try await c.send(Self.request) { _ in }; XCTFail() } catch let e as ClaudeError { XCTAssertEqual(e.fix, .plan); XCTAssertEqual(e.localizedDescription, "Pick a plan.") }
        XCTAssertFalse(Wire.paths().contains("/v1/messages"))
    }

    func testAnOldPassIsReplacedOnce() async throws {
        let (c, _, _) = client { $0.path == "/v1/messages" && $0.pass == "Bearer pass1" ? (401, #"{"error":{"type":"authentication_error","message":"expired"}}"#) : nil }
        _ = try await c.send(Self.request) { _ in }
        XCTAssertEqual(Wire.said.filter { $0.path == "/v1/messages" }.map(\.pass), ["Bearer pass1", "Bearer pass2"])
        XCTAssertEqual(Wire.paths(Self.claude).count { $0 == "/v1/oauth/token" }, 1)
    }

    func testABrokenReplyStillCounts() async throws {
        var first = true
        let (c, _, _) = client { s in
            guard s.path == "/v1/messages", first else { return nil }
            first = false
            return (200, Self.reply + String(repeating: "\ndata: {\"type\":\"ping\"}\n", count: 40) + "\nCUT")
        }
        _ = try await c.send(Self.request) { _ in }
        let told = try await done(2)
        XCTAssertEqual(told.count, 2); XCTAssertNotEqual(told[0]["id"], told[1]["id"])
        XCTAssertEqual(told[0]["usage"]?["cache_read_input_tokens"]?.int, 5000); XCTAssertGreaterThan(told[0]["usage"]?["output_tokens"]?.int ?? 0, 1)
    }

    func testWhatCouldntBeToldIsToldLater() async throws {
        let isDown = Locked(true)
        let (c, time, saved) = client { $0.path == "/v1/coach/done" && isDown.value ? (500, "") : nil }
        _ = try await c.send(Self.request) { _ in }
        _ = try await done(1)
        // The app was closed and opened in between.
        isDown.value = false
        // Until it's heard, since the first tries may only wait for the one that failed.
        for _ in 0..<100 where Wire.paths().count(where: { $0 == "/v1/coach/done" }) < 2 { await time.send(Server(token: Wire.me, session: Wire.session)); try await Task.sleep(for: .milliseconds(5)) }
        let again = CoachTime(saved: saved), before = Wire.paths().count
        await again.send(Server(token: Wire.me, session: Wire.session))
        XCTAssertEqual(Wire.paths().count, before, "Once it's heard, it isn't said again")
        let told = try await done(2)
        XCTAssertEqual(Set(told.map { $0["id"]!.string! }).count, 1)
    }

    func testAPhoneThatCantProveItself() async throws {
        var (c, _, _) = client { $0.path == "/v1/oauth/app-attest/register" ? (403, "{}") : nil }
        c.isPrivate = true
        do { _ = try await c.send(Self.request) { _ in }; XCTFail() } catch let e as ClaudeError { XCTAssertEqual(e.localizedDescription, "Your coach is out for a moment. We're on it."); XCTAssertNil(e.fix) }
        XCTAssertFalse(Wire.paths().contains("/v1/messages"))
        let told = try await done(1)
        XCTAssertEqual(told[0]["trouble"]?.string, "our_account"); XCTAssertEqual(told[0]["why"]?.string, "register 403")
        XCTAssertEqual(Wire.paths().count { $0.hasSuffix("register") }, 1, "Apple and Anthropic count these, so it waits before the next")

        // The trial copy asks our server instead.
        (c, _, _) = client { $0.path == "/v1/oauth/app-attest/register" ? (403, "{}") : nil }
        c.isPrivate = false
        _ = try await c.send(Self.request) { _ in }
        XCTAssertEqual(Wire.said.filter { $0.path == "/v1/messages" }.map(\.pass), ["Bearer " + Wire.me])
    }

    func testOnlyTheTrialCopyMayUseOurServer() {
        #if TRYOUT
        XCTAssertFalse(ClaudeClient(token: { nil }).isPrivate)
        #else
        XCTAssertTrue(ClaudeClient(token: { nil }).isPrivate)
        #endif
    }

    /// It happened with standard retention switched on. The answer still comes straight from Claude, from the model before.
    func testAModelThatIsTurnedDown() async throws {
        let no = #"{"type":"error","error":{"type":"invalid_request_error","message":"In order to access this model, your organization or workspace must have data retention enabled."}}"#
        var (c, _, _) = client { $0.host == Self.claude && $0.path == "/v1/messages" && $0.body.contains("opus-5-6") ? (400, no) : nil }
        c.isPrivate = true
        _ = try await c.send(Self.request) { _ in }
        _ = try await c.send(Self.request) { _ in }
        let asked = Wire.said.filter { $0.path == "/v1/messages" }
        XCTAssertEqual(asked.map(\.pass), ["Bearer pass1", "Bearer pass1", "Bearer pass1"], "Nothing goes through our server")
        XCTAssertEqual(asked.map { $0.body.contains(ClaudeClient.spare) }, [false, true, true], "It doesn't ask again each time")
        let heard = try await done(3).compactMap { $0["trouble"]?.string }
        XCTAssertEqual(heard, ["probe"], "It's no alarm while the other one answers")

        // The trial copy keeps the newest model, through our server, and tries both with a word of its own.
        (c, _, _) = client { $0.host == Self.claude && $0.path == "/v1/messages" && $0.body.contains("opus-5-6") ? (400, no) : nil }
        c.isPrivate = false
        _ = try await c.send(Self.request) { _ in }
        _ = try await c.send(Self.request) { _ in }
        let told = try await done(3), real = Wire.said.filter { $0.path == "/v1/messages" && $0.body.contains("knee") }
        XCTAssertEqual(real.map(\.pass), ["Bearer pass1", "Bearer " + Wire.me, "Bearer " + Wire.me]); XCTAssertFalse(real.contains { $0.body.contains(ClaudeClient.spare) })
        XCTAssertEqual(told.filter { $0["trouble"]?.string == "probe" }.compactMap { $0["why"]?.string }.filter { !$0.hasPrefix("messages") }, ["newest 400", "spare 200"])
    }

    /// The pass is fine but the account isn't: Claude turns down the message itself, whichever model is asked.
    func testAnAccountThatCantAnswer() async throws {
        let no = #"{"type":"error","error":{"type":"invalid_request_error","message":"This account can't do that."}}"#
        var (c, _, _) = client { $0.host == Self.claude && $0.path == "/v1/messages" ? (400, no) : nil }
        c.isPrivate = true
        do { _ = try await c.send(Self.request) { _ in }; XCTFail() } catch let e as ClaudeError { XCTAssertEqual(e.localizedDescription, "Your coach is out for a moment. We're on it.") }
        XCTAssertEqual(Wire.said.filter { $0.path == "/v1/messages" }.map(\.pass), ["Bearer pass1"])
        let told = try await done(1)
        XCTAssertEqual(told[0]["trouble"]?.string, "our_account"); XCTAssertEqual(told[0]["why"]?.string, "messages 400")

        (c, _, _) = client { $0.host == Self.claude && $0.path == "/v1/messages" ? (400, no) : nil }
        c.isPrivate = false
        _ = try await c.send(Self.request) { _ in }
        XCTAssertEqual(Wire.said.filter { $0.path == "/v1/messages" }.map(\.pass), ["Bearer pass1", "Bearer " + Wire.me])
    }

    func testThePassIsKeptAndRenewedWithTheSameKey() async throws {
        _ = client()
        let kept = Locked<ClaudePass.Saved?>(nil)
        var t = try await pass(kept).token(); XCTAssertEqual(t, "pass1")
        t = try await pass(kept).token(); XCTAssertEqual(t, "pass1", "It's still good after a restart")
        kept.value?.ends = .now + 30
        let p = pass(kept)
        async let a = p.token(), b = p.token()
        let both = try await [a, b]
        XCTAssertEqual(both, ["pass2", "pass2"]); XCTAssertEqual(Wire.paths().count { $0.hasSuffix("token") }, 1)
        // What's signed is exactly what Anthropic checks, worked out by hand for this key and challenge.
        let form = try XCTUnwrap(Wire.said.last { $0.path.hasSuffix("token") }).body
        XCTAssertTrue(form.contains("grant_type=urn%3Aanthropic%3Aparams%3Aoauth%3Agrant-type%3Aapp-attest")); XCTAssertTrue(form.contains("assertion=ZiSQCmsHw%2Fi0mCSyQ%2FIHt5Ne0ehaOTdDvsxzVw%2FWZfw%3D"), form)
    }

    func testClaudesWordsForPeople() {
        let day = Dates.parse("2026-12-25T12:00:00Z")!
        let limit = ClaudeClient.plain(400, "invalid_request_error", "You have reached your specified API usage limits.", now: day)
        XCTAssertEqual(limit.trouble, "spend_limit"); XCTAssertTrue(limit.0.localizedDescription.contains("January 1"), limit.0.localizedDescription); XCTAssertFalse(limit.0.isRetryable)
        for s in [401, 402, 403, 404] { let e = ClaudeClient.plain(s, "x", "x"); XCTAssertEqual(e.trouble, "our_account"); XCTAssertNil(e.0.fix, "Signing in again wouldn't help") }
        XCTAssertEqual(ClaudeClient.plain(529, "overloaded_error", "Overloaded").0.localizedDescription, "Your coach is swamped right now. Try again in a minute.")
        XCTAssertEqual(ClaudeClient.plain(400, "invalid_request_error", "thinking blocks").0, .http(status: 400, type: "invalid_request_error", message: "thinking blocks"))
        XCTAssertFalse(ClaudeError.http(status: 400, type: "x", message: "raw").localizedDescription.contains("raw")); XCTAssertFalse(ClaudeError.stream("raw").localizedDescription.contains("raw"))
    }

    func testGuessingHowMuchThereIsToRead() {
        XCTAssertEqual(CoachTime.tokens("abcdef"), 3)
        XCTAssertEqual(CoachTime.tokens(["type": "base64", "media_type": "image/jpeg", "data": .string(String(repeating: "A", count: 900_000))]), 5000)
        XCTAssertGreaterThan(CoachTime.tokens(["messages": [["content": .string(String(repeating: "a", count: 3000))]]]), 1000)
    }
}
