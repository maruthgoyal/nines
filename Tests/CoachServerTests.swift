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

    private var paths: [String] { Net.asked.map { $0.url!.host()! + $0.url!.path() } }
    private let ready = "mini.example.ts.net/ready", viaMac = "mini.example.ts.net/v1/messages", direct = "api.anthropic.com/v1/messages"

    private func client(key: String?) -> ClaudeClient {
        Net.asked = []
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Net.self]
        return ClaudeClient(key: { key }, server: CoachServer(address: { URL(string: "https://mini.example.ts.net") }), session: URLSession(configuration: c))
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

    func testUsesThePhonesKeyWhenTheMacIsOffAndThenLetsItRest() async throws {
        mac(ready: .init(error: .timedOut))
        let c = client(key: "phone-key")
        _ = try await c.send([:]) { _ in }
        XCTAssertEqual(paths, [ready, direct])
        XCTAssertEqual(Net.asked.last?.value(forHTTPHeaderField: "x-api-key"), "phone-key")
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

    func testOnlyTakesTailscaleNames() {
        XCTAssertEqual(CoachServer.clean(" https://Mini.tail1234.ts.net/ "), "mini.tail1234.ts.net")
        for bad in ["", "mini", "mini.local", "192.168.1.2", "mini.tail1234.ts.net.evil.com", "evil.com/mini.tail1234.ts.net", "mini.tail1234.ts.net:8080", "a@mini.tail1234.ts.net"] {
            XCTAssertNil(CoachServer.clean(bad), bad)
        }
    }
}
