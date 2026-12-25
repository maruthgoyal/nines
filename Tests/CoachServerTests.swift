import XCTest
@testable import Coach

/// Which way a request goes: through the Mac, or straight to Claude with this phone's key.
final class CoachServerTests: XCTestCase {
    private final class Net: URLProtocol {
        struct Answer { var status = 200, headers: [String: String] = [:], body = "", error: URLError.Code? }
        nonisolated(unsafe) static var answer: (URLRequest) -> Answer = { _ in Answer() }
        nonisolated(unsafe) static var asked: [URLRequest] = []
        private static let lock = NSLock()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let a = Self.lock.withLock { Self.asked.append(request); return Self.answer(request) }
            if let e = a.error { client?.urlProtocol(self, didFailWithError: URLError(e)); return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: a.status, httpVersion: nil, headerFields: a.headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(a.body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    private let hello = Net.Answer(body: [
        #"{"type":"message_start","message":{"usage":{"input_tokens":1}}}"#,
        #"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":"Hello"}}"#,
        #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#,
        #"{"type":"message_stop"}"#,
    ].map { "data: \($0)\n\n" }.joined())

    /// Leaves out the question for a token, which goes along on the side.
    private var paths: [String] { Net.asked.map { $0.url!.host()! + $0.url!.path() }.filter { !$0.hasSuffix("/nines/token") } }
    private let ready = "mini.example.ts.net/ready", viaMac = "mini.example.ts.net/v1/messages", direct = "api.anthropic.com/v1/messages"

    private func client(key: String?, pass: Keychain.Pass? = nil, host: String? = "mini.example.ts.net") -> ClaudeClient {
        Net.asked = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Net.self]
        return ClaudeClient(key: { key }, server: CoachServer(address: { host.flatMap { URL(string: "https://\($0)") } }, loadPass: { pass }), session: URLSession(configuration: c))
    }

    /// The Mac answers `/ready` and then a message like this; Claude itself always answers.
    private func mac(ready: Net.Answer = .init(status: 204), message: Net.Answer? = nil) {
        let hello = hello
        Net.answer = { r in r.url!.host() == "api.anthropic.com" ? hello : r.url!.path() == "/ready" ? ready : message ?? hello }
    }

    private func failure(_ c: ClaudeClient) async -> Error? {
        do { _ = try await c.send([:]) { _ in }; return nil } catch { return error }
    }

    func testGoesThroughTheMacWithoutSendingAKey() async throws {
        mac()
        let c = client(key: "phone-key")
        let reply = try await c.send([:]) { _ in }
        XCTAssertEqual(reply.content.first?["text"]?.string, "Hello")
        XCTAssertEqual(paths, [ready, viaMac])
        XCTAssertTrue(Net.asked.allSatisfy { $0.value(forHTTPHeaderField: "x-api-key") == nil })
        XCTAssertEqual(c.server?.record, .init(answered: 1, tried: 1))
    }

    /// Someone who had the app before there was a server: a saved key, and no Mac set up.
    func testASavedKeyWorksWithNoServer() async throws {
        mac()
        let c = client(key: "phone-key", host: nil)
        let reply = try await c.send([:]) { _ in }
        XCTAssertEqual(reply.content.first?["text"]?.string, "Hello")
        XCTAssertEqual(Net.asked.map { $0.url!.host() }, ["api.anthropic.com"], "nothing else is asked, not even for a token")
        XCTAssertEqual(Net.asked.first?.value(forHTTPHeaderField: "x-api-key"), "phone-key")
        XCTAssertEqual(c.server?.record, .init(answered: 0, tried: 0))
    }

    func testUsesThePhonesKeyWhenTheMacIsOffAndThenLetsItRest() async throws {
        mac(ready: .init(error: .timedOut))
        let c = client(key: "phone-key")
        _ = try await c.send([:]) { _ in }
        XCTAssertEqual(paths, [ready, direct])
        XCTAssertEqual(Net.asked.last { $0.url!.path() == "/v1/messages" }?.value(forHTTPHeaderField: "x-api-key"), "phone-key")
        _ = try await c.send([:]) { _ in }
        XCTAssertEqual(paths, [ready, direct, direct])
        XCTAssertEqual(c.server?.record, .init(answered: 0, tried: 1))
    }

    func testUsesThePhonesKeyWhenTheMacFailsPartway() async throws {
        for m in [Net.Answer(error: .networkConnectionLost), .init(status: 502), .init(status: 401, headers: ["request-id": "r"]), .init(status: 503, headers: ["x-nines-server": "no-key"])] {
            mac(message: m)
            _ = try await client(key: "phone-key").send([:]) { _ in }
            XCTAssertEqual(paths, [ready, viaMac, direct])
        }
    }

    func testSaysWhatsWrongWhenThereIsNoOtherKey() async {
        for (name, problem) in [("no-key", CoachServer.Problem.noKey), ("not-allowed", .notAllowed)] {
            mac(ready: .init(status: 503, headers: ["x-nines-server": name]))
            let e = await failure(client(key: nil))
            XCTAssertEqual(e as? ClaudeError, .server(problem))
        }
        mac(ready: .init(error: .notConnectedToInternet))
        let e = await failure(client(key: nil))
        XCTAssertEqual((e as? URLError)?.code, .notConnectedToInternet)
    }

    func testTriesTheMacAgainWhenThereIsNoOtherKey() async {
        mac(ready: .init(error: .cannotFindHost))
        let c = client(key: nil), e = await failure(c)
        XCTAssertEqual(e as? ClaudeError, .server(.unreachable))
        XCTAssertEqual(paths, [ready, ready, ready])
        XCTAssertEqual(c.server?.record, .init(answered: 0, tried: 1))
    }

    func testClaudesOwnErrorsAreNotTheMacsFault() async {
        mac(message: .init(status: 400, headers: ["request-id": "r"], body: #"{"error":{"type":"invalid_request_error","message":"Your credit balance is too low"}}"#))
        let c = client(key: "phone-key"), e = await failure(c)
        XCTAssertEqual(e as? ClaudeError, .http(status: 400, type: "invalid_request_error", message: "Your credit balance is too low"))
        XCTAssertEqual(paths, [ready, viaMac])
        XCTAssertEqual(c.server?.record, .init(answered: 1, tried: 1))
    }

    private var bearers: [String?] { Net.asked.filter { $0.url!.path() == "/v1/messages" }.map { $0.value(forHTTPHeaderField: "authorization") } }

    func testATokenGoesStraightToClaude() async throws {
        mac(ready: .init(error: .timedOut))
        _ = try await client(key: nil, pass: .init(token: "short", expires: .now + 3600)).send([:]) { _ in }
        XCTAssertEqual(paths, [direct])
        XCTAssertEqual(bearers, ["Bearer short"])
    }

    func testARefusedOrOldTokenGoesThroughTheMac() async throws {
        let hello = hello
        Net.answer = { r in r.url!.path() == "/ready" ? .init(status: 204) : r.value(forHTTPHeaderField: "authorization") != nil ? .init(status: 401, headers: ["request-id": "r"]) : r.url!.path() == "/nines/token" ? .init(status: 503) : hello }
        let c = client(key: nil, pass: .init(token: "revoked", expires: .now + 3600))
        _ = try await c.send([:]) { _ in }
        XCTAssertEqual(paths, [direct, ready, viaMac])
        XCTAssertNil(c.server?.pass)
        mac()
        _ = try await client(key: nil, pass: .init(token: "old", expires: .now + 60)).send([:]) { _ in }
        XCTAssertEqual(paths, [ready, viaMac])
    }

    func testRenewsATokenFromTheMac() async throws {
        Net.answer = { _ in .init(headers: ["x-nines-server": "ok"], body: #"{"token":"new","expires":"2099-01-01T00:00:00Z"}"#) }
        let c = client(key: nil), server = try XCTUnwrap(c.server)
        await server.renewPass(c.session); await server.renewPass(c.session)
        XCTAssertEqual(server.pass, "new")
        XCTAssertEqual(Net.asked.count, 1, "Not again for a while")
    }

    // MARK: What the Mac gets, for texting first

    @MainActor private func link(_ store: Store, delay: Double = 15) -> MacLink {
        Net.asked = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Net.self]
        let name = "mac-link-test", d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        let l = MacLink(server: CoachServer(address: { URL(string: "https://mini.example.ts.net") }), session: URLSession(configuration: c), saved: d, delay: delay)
        l.store = { store }
        return l
    }

    @MainActor func testSendsHowThingsStandAndTakesTexts() async throws {
        let store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.name = "Sam"; $0.onboarded = true }
        _ = await Toolbox(store: store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        store.appendChat(ChatMessage(role: .user, text: "Knee's sore"))
        store.saveCheckIn(CheckIn(at: .now + 3600, message: "Shoes on"))
        Net.answer = { r in r.url!.path() == "/nines/phone" ? .init(headers: ["x-nines-server": "ok"], body: #"{"push":true,"tokens":false,"texts":[{"id":"mac1","at":"2026-12-20T09:00:00Z","text":"Hey","note":"Shorten it"}]}"#) : .init(status: 503) }
        let l = link(store)
        var got: [MacLink.Text] = []
        l.onTexts = { got += $0 }
        await l.send(); await l.send()
        XCTAssertEqual(got.map(\.text), ["Hey"])
        XCTAssertEqual(got.first?.note, "Shorten it")
        XCTAssertFalse(l.isLookingAfterThem, "It has nowhere to send a text yet")
        l.pushToken = "ab"
        XCTAssertTrue(l.isLookingAfterThem)
        XCTAssertEqual(Net.asked.filter { $0.httpMethod == "PUT" }.count, 1, "Nothing changed the second time")

        let letter = MacLink.letter(store, used: .now, token: "ab", have: ["x"]), text = try XCTUnwrap(letter["context"]?.string)
        for s in ["Sam", "Knee's sore", "Shoes on", "The coming week", "Due today"] { XCTAssertTrue(text.contains(s), s) }
        XCTAssertFalse(text.contains("Now:"))
        XCTAssertEqual(letter["wanted"]?.bool, false, "Notifications are off")
        XCTAssertEqual(letter["push"]?["sandbox"]?.bool, true)
        XCTAssertFalse(letter.text.contains("sk-ant"))
    }

    @MainActor private func someone() throws -> Store {
        let store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.name = "Sam"; $0.onboarded = true }
        return store
    }
    private let taken = Net.Answer(headers: ["x-nines-server": "ok"], body: #"{"push":true,"tokens":false,"texts":[]}"#)
    private var letters: [URLRequest] { Net.asked.filter { $0.httpMethod == "PUT" } }

    @MainActor func testAChangeIsSentByItselfAWhileLater() async throws {
        let taken = taken
        Net.answer = { r in r.httpMethod == "PUT" ? taken : .init(status: 503) }
        let l = link(try someone(), delay: 0.1)
        l.changed(); l.changed()
        XCTAssertTrue(letters.isEmpty)
        for _ in 0..<50 where l.reach == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(l.reach, "It arrived")
        XCTAssertEqual(letters.count, 1)
    }

    @MainActor func testANoteStillComesAfterItsNotification() async throws {
        Net.answer = { r in r.httpMethod == "PUT" ? .init(headers: ["x-nines-server": "ok"], body: #"{"push":true,"texts":[{"id":"mac1","at":"2026-12-20T09:00:00Z","text":"Hey","note":"Shorten it"}]}"#) : .init(status: 503) }
        let store = try someone(), l = link(store)
        // The notification was seen first, without the note.
        l.tookIn("mac1")
        func have() -> [String] { MacLink.letter(store, used: .now, token: nil, have: l.done)["have"]?.array?.compactMap(\.string) ?? [] }
        var notes = 0
        l.onTexts = { (t: [MacLink.Text]) in notes += t.filter { $0.note != nil }.count; l.tookIn("mac1-note") }
        XCTAssertEqual(have(), [], "The Mac keeps it until the note is here")
        await l.send()
        XCTAssertEqual(notes, 1)
        XCTAssertEqual(have(), ["mac1"])
    }

    @MainActor func testForgettingComesLastAndTextsStayKnown() async throws {
        let taken = taken
        Net.answer = { r in r.httpMethod == "PUT" ? taken : .init(status: 204) }
        let l = link(try someone())
        l.pushToken = "ab"
        await l.send()
        XCTAssertTrue(l.isLookingAfterThem)
        l.tookIn("mac1")
        l.forget()
        for _ in 0..<50 where Net.asked.last?.httpMethod != "DELETE" { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(Net.asked.last?.httpMethod, "DELETE")
        XCTAssertFalse(l.isLookingAfterThem)
        XCTAssertFalse(l.isNew("mac1"), "It may still be on the Lock Screen")
    }

    @MainActor func testSendsNothingFromTheDemoOrBeforeSetup() async throws {
        for (demo, ready) in [(true, true), (false, false)] {
            let store = Store(records: try RecordStore(name: nil), isDemo: demo)
            store.updateProfile { $0.onboarded = ready }
            Net.answer = { _ in .init(status: 200) }
            await link(store).send()
            XCTAssertTrue(Net.asked.allSatisfy { $0.httpMethod != "PUT" })
        }
    }

    @MainActor func testATextGoesWhereItBelongsInTheChat() throws {
        let store = Store(records: try RecordStore(name: nil))
        let start = Date.now
        store.appendChat(ChatMessage(role: .user, text: "one", at: start - 100))
        store.appendChat(ChatMessage(role: .user, text: "three", at: start))
        store.insertChat(ChatMessage(id: "mac1", role: .coach, text: "two", at: start - 50, fromMac: true))
        store.insertChat(ChatMessage(id: "mac1", role: .coach, text: "two", at: start - 50, fromMac: true))
        XCTAssertEqual(store.chat.map(\.text), ["one", "two", "three"])
        XCTAssertEqual(Store(records: store.records).chat.map(\.text), ["one", "two", "three"])
        XCTAssertTrue(Snapshot(store: store).brief.contains("Texts you sent them while the app was closed"))
    }

    func testOnlyTakesTailscaleNames() {
        XCTAssertEqual(CoachServer.clean(" https://Mini.tail1234.ts.net/ "), "mini.tail1234.ts.net")
        for bad in ["", "mini", "mini.local", "192.168.1.2", "mini.tail1234.ts.net.evil.com", "evil.com/mini.tail1234.ts.net", "mini.tail1234.ts.net:8080", "a@mini.tail1234.ts.net"] {
            XCTAssertNil(CoachServer.clean(bad), bad)
        }
    }
}
