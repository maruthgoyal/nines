import CryptoKit
import XCTest
@testable import KeyServer

/// The real server in front of a made-up Claude, both on this Mac.
final class KeyServerTests: XCTestCase {
    private let host = "mini.example.ts.net"
    private var servers: [HTTPServer] = []

    override func tearDown() { servers.forEach { $0.stop() }; servers = [] }

    private func serve(_ handler: @escaping HTTPServer.Handler) async throws -> URL {
        let s = try HTTPServer(port: 0, handler: handler)
        servers.append(s)
        return URL(string: "http://127.0.0.1:\(try await s.start())")!
    }

    private func keyServer(_ claude: URL, key: String? = "secret-key", log: @escaping @Sendable (String) -> Void = { _ in }) async throws -> URL {
        let k = KeyServer(access: Access(logins: ["Sam@example.com"], host: host), upstream: claude, key: { key }, log: log)
        return try await serve { k.handle($0, $1) }
    }

    private func request(_ base: URL, _ path: String = "v1/messages", _ method: String = "POST", headers: [String: String] = [:], body: Data? = Data("{}".utf8)) -> URLRequest {
        var r = URLRequest(url: URL(string: path, relativeTo: base)!)
        r.httpMethod = method
        if method != "GET" { r.httpBody = body }
        for (k, v) in ["host": host, "tailscale-user-login": "sam@example.com"].merging(headers, uniquingKeysWith: { $1 }) where !v.isEmpty { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    private func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (d, r) = try await URLSession(configuration: .ephemeral).data(for: r)
        return (d, r as! HTTPURLResponse)
    }

    func testAddsTheKeyAndPassesOnOnlyWhatClaudeNeeds() async throws {
        let seen = Box<HTTPRequest?>(nil), lines = Box<[String]>([])
        let claude = try await serve { r, reply in seen.value = r; reply.answer(200, ["content-type": "text/event-stream", "request-id": "r1", "set-cookie": "a=b"], Data("data: hi\n\n".utf8)) }
        let server = try await keyServer(claude, log: { lines.value.append($0) })
        let body = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let (data, response) = try await send(request(server, headers: ["x-api-key": "from-the-phone", "anthropic-version": "v", "anthropic-beta": "b", "cookie": "c=d"], body: body))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "data: hi\n\n")
        XCTAssertEqual(response.value(forHTTPHeaderField: "request-id"), "r1")
        XCTAssertNil(response.value(forHTTPHeaderField: "set-cookie"))
        XCTAssertNil(response.value(forHTTPHeaderField: KeyServer.ownAnswer))
        let r = try XCTUnwrap(seen.value)
        XCTAssertEqual(r.headers["x-api-key"], "secret-key")
        XCTAssertEqual(r.headers["anthropic-version"], "v")
        XCTAssertEqual(r.headers["anthropic-beta"], "b")
        XCTAssertNil(r.headers["tailscale-user-login"])
        XCTAssertNil(r.headers["cookie"])
        XCTAssertEqual(r.body, body)
        XCTAssertFalse(lines.value.joined().contains("secret-key"))
    }

    func testRepliesArriveInPieces() async throws {
        let held = Box<HTTPReply?>(nil)
        let claude = try await serve { _, reply in reply.begin(200, ["content-type": "text/event-stream"]); reply.send(Data("data: one\n".utf8)); held.value = reply }
        let (bytes, _) = try await URLSession(configuration: .ephemeral).bytes(for: request(try await keyServer(claude)))
        var lines = bytes.lines.makeAsyncIterator()
        let first = try await lines.next()
        XCTAssertEqual(first, "data: one")   // while the rest hasn't been written yet
        held.value?.send(Data("data: two\n".utf8)); held.value?.end()
        let second = try await lines.next(), last = try await lines.next()
        XCTAssertEqual(second, "data: two")
        XCTAssertNil(last)
    }

    func testClaudesErrorsComeThroughAsTheyAre() async throws {
        let claude = try await serve { _, reply in reply.answer(429, ["retry-after": "7", "request-id": "r2"], Data("slow down".utf8)) }
        let (data, response) = try await send(request(try await keyServer(claude)))
        XCTAssertEqual(response.statusCode, 429)
        XCTAssertEqual(response.value(forHTTPHeaderField: "retry-after"), "7")
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "slow down")
    }

    func testABrokenReplyIsNotPassedOffAsWhole() async throws {
        // Without a content type, URLSession holds the first bytes back and nothing would be on its way when it breaks off.
        let claude = try await serve { _, reply in reply.begin(200, ["content-type": "text/event-stream"]); reply.send(Data("half".utf8)); DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { reply.abort() } }
        do { _ = try await send(request(try await keyServer(claude))); XCTFail("Should have failed") } catch is URLError {}
    }

    func testLeavingStopsTheReply() async throws {
        let stopped = expectation(description: "Claude's side was closed"), begun = expectation(description: "begun")
        let claude = try await serve { _, reply in reply.onClose { stopped.fulfill() }; reply.begin(200, [:]); reply.send(Data("a\n".utf8)); begun.fulfill() }
        let r = request(try await keyServer(claude))
        let t = Task { for try await _ in try await URLSession(configuration: .ephemeral).bytes(for: r).0 {} }
        await fulfillment(of: [begun], timeout: 5)
        t.cancel()
        await fulfillment(of: [stopped], timeout: 5)
    }

    func testOnlyTheRightPersonGetsIn() async throws {
        let reached = Box(false)
        let server = try await keyServer(try await serve { _, reply in reached.value = true; reply.answer(200) })
        for headers in [["tailscale-user-login": ""], ["tailscale-user-login": "someone@example.com"], ["host": "evil.example.com"], ["host": "127.0.0.1"], ["tailscale-funnel-request": "?1"]] {
            let (_, response) = try await send(request(server, headers: headers))
            XCTAssertEqual(response.statusCode, 403, "\(headers)")
            XCTAssertEqual(response.value(forHTTPHeaderField: KeyServer.ownAnswer), "not-allowed")
        }
        XCTAssertFalse(reached.value)
    }

    func testNothingElseOfTheAPIIsReachable() async throws {
        let reached = Box(false)
        let server = try await keyServer(try await serve { _, reply in reached.value = true; reply.answer(200) })
        for (method, path) in [("GET", "v1/models"), ("GET", "v1/messages"), ("POST", "v1/messages/batches"), ("POST", "v1/files"), ("POST", "v1/messages?x=1"), ("DELETE", "ready")] {
            let (_, response) = try await send(request(server, path, method))
            XCTAssertEqual(response.statusCode, 404, "\(method) \(path)")
        }
        XCTAssertFalse(reached.value)
    }

    func testReadySaysWhetherThereIsAKey() async throws {
        let claude = try await serve { _, reply in reply.answer(200) }
        let (_, with) = try await send(request(try await keyServer(claude), "ready", "GET"))
        XCTAssertEqual(with.statusCode, 204)
        let without = try await keyServer(claude, key: nil)
        for r in [request(without, "ready", "GET"), request(without)] {
            let (_, response) = try await send(r)
            XCTAssertEqual(response.statusCode, 503)
            XCTAssertEqual(response.value(forHTTPHeaderField: KeyServer.ownAnswer), "no-key")
        }
    }

    func testTheAppsOwnRequests() async throws {
        let signer = P256.Signing.PrivateKey(), seen = Box<[HTTPRequest]>([])
        let claude = try await serve { r, reply in
            seen.change { $0.append(r) }
            if r.path == "/v1/oauth/token" { return reply.answer(200, [:], Data(#"{"access_token":"short","expires_in":3600}"#.utf8)) }
            reply.answer(401, ["request-id": "r"])
        }
        let passes = Passes(.init(rule: "r", organization: "o", issuer: "i", noteSeconds: 3600), signer: .init(publicKey: signer.publicKey) { try signer.signature(for: $0).rawRepresentation }, upstream: claude)
        let k = KeyServer(access: Access(logins: ["sam@example.com"], host: host), upstream: claude, key: { nil }, passes: passes)
        let disk = Box<Data?>(nil)
        k.watch = Watch(load: { disk.value }, save: { disk.value = $0 }, claude: k, push: nil)
        let server = try await serve { k.handle($0, $1) }

        let (token, _) = try await send(request(server, "nines/token"))
        XCTAssertEqual((try JSONSerialization.jsonObject(with: token) as? [String: Any])?["token"] as? String, "short")
        // One Claude turns down isn't used again.
        _ = try await send(request(server)); try await Task.sleep(for: .milliseconds(200)); _ = try await send(request(server))
        XCTAssertEqual(seen.value.filter { $0.path == "/v1/messages" }.map { $0.headers["authorization"] }, ["Bearer short", "Bearer short"])
        XCTAssertEqual(seen.value.filter { $0.path == "/v1/oauth/token" }.count, 2)

        let phone = Data(#"{"used":"2026-12-20T09:00:00Z","zone":"UTC","wanted":true,"model":"m","effort":"low","version":"v","system":"s","context":"c","busy":false,"have":[]}"#.utf8)
        let (d, r) = try await send(request(server, "nines/phone", "PUT", body: phone))
        XCTAssertEqual(r.statusCode, 200)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: d) as? [String: Any])?["push"] as? Bool, false)
        XCTAssertNotNil(disk.value)
        let (_, bad) = try await send(request(server, "nines/phone", "PUT", body: Data("{}".utf8)))
        XCTAssertEqual(bad.statusCode, 400)
        let (_, stranger) = try await send(request(server, "nines/phone", "DELETE", headers: ["tailscale-user-login": "someone@example.com"]))
        XCTAssertEqual(stranger.statusCode, 403)
        XCTAssertNotNil(disk.value)
        let (_, gone) = try await send(request(server, "nines/phone", "DELETE"))
        XCTAssertEqual(gone.statusCode, 204)
        XCTAssertNil(disk.value)
    }

    func testSaysWhenClaudeCantBeReached() async throws {
        let (_, response) = try await send(request(try await keyServer(URL(string: "http://127.0.0.1:1")!)))
        XCTAssertEqual(response.statusCode, 502)
        XCTAssertEqual(response.value(forHTTPHeaderField: KeyServer.ownAnswer), "unreachable")
    }

    func testRefusesRequestsItCantReadSafely() {
        func parse(_ s: String) -> HTTPRequest? { HTTPReply.parseHead(Data(s.utf8)) }
        XCTAssertEqual(parse("GET /ready HTTP/1.1\r\nHost:  a ")?.headers["host"], "a")
        for bad in ["", "GET /ready", "GET http://a/ HTTP/1.1", "GET / HTTP/2", "GET / HTTP/1.1\r\nHost: a\r\nhost: b", "GET / HTTP/1.1\r\nHost : a", "GET / HTTP/1.1\r\nnonsense"] {
            XCTAssertNil(parse(bad), bad)
        }
    }

    func testKeyIsReadOnceItsThereAndThenKept() {
        let reads = Box(0), key = Box<String?>(nil)
        let cache = KeyCache { reads.value += 1; return key.value }
        XCTAssertNil(cache.get())
        key.value = "k"
        XCTAssertEqual(cache.get(), "k"); XCTAssertEqual(cache.get(), "k")
        XCTAssertEqual(reads.value, 2)
    }
}
