import XCTest
@testable import Coach

/// The coach's voice comes from our server. Whatever goes wrong there, the phone's own voice says the line, once.
@MainActor final class CoachMouthTests: XCTestCase {
    private final class Spare: Mouth {
        var said: [String] = []
        func say(_ text: String) async { said.append(text) }
        func hush() {}
    }
    private final class Wire: URLProtocol {
        nonisolated(unsafe) static var status = 204, sound = Data(), wait = 0.0, asked = 0
        static var server: Server { let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [Wire.self]; return Server(home: URL(string: "https://nines.test")!, token: "made-up", session: URLSession(configuration: c)) }
        private var stopped = false
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() { stopped = true }
        override func startLoading() {
            Self.asked += 1
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.wait) { [self] in
                if stopped { return }
                client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: ["content-type": "audio/pcm"])!, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Self.sound)
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
    private var spare: Spare!, mouth: CoachMouth!
    override func setUp() async throws {
        Wire.status = 204; Wire.sound = Data(); Wire.wait = 0; Wire.asked = 0
        spare = Spare(); mouth = CoachMouth(spare: spare)
        mouth.server = { Wire.server }
    }
    override func tearDown() async throws { mouth.hush(); CoachMouth.forget() }

    private func seconds(_ work: () async -> Void) async -> Double { let t = Date.now; await work(); return Date.now.timeIntervalSince(t) }

    /// A server without a voice says 204. It isn't asked again for every line.
    func testAServerWithoutAVoice() async {
        await mouth.say("Rest's up. Row, ten reps.")
        await mouth.say("Last set.")
        XCTAssertEqual(spare.said, ["Rest's up. Row, ten reps.", "Last set."]); XCTAssertEqual(Wire.asked, 1)
    }

    func testAnErrorFromTheServer() async {
        Wire.status = 529; Wire.sound = Data("{}".utf8)
        await mouth.say("Next, squats.")
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertNil(CoachMouth.kept("Next, squats."), "An error isn't kept as sound")
    }

    func testNoServerAtAll() async {
        mouth.server = { Server(home: URL(string: "http://127.0.0.1:9")!, token: "made-up", session: URLSession(configuration: .ephemeral)) }
        let took = await seconds { await mouth.say("Next, squats.") }
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertLessThan(took, 4)
        mouth.server = { nil }
        await mouth.say("Signed out.")
        XCTAssertEqual(spare.said.last, "Signed out.")
    }

    func testAServerThatTakesTooLong() async {
        Wire.status = 200; Wire.sound = Data(count: 9600); Wire.wait = 10
        let took = await seconds { await mouth.say("Next, squats.") }
        XCTAssertEqual(spare.said, ["Next, squats."]); XCTAssertGreaterThan(took, 2.5); XCTAssertLessThan(took, 6)
        XCTAssertNil(CoachMouth.kept("Next, squats."))
    }

    /// The spare stays quiet, and the same line isn't asked for twice.
    func testALineIsFetchedOnce() async throws {
        Wire.status = 200; Wire.sound = Data(count: 14400)
        await mouth.say("Next, squats.")
        XCTAssertEqual(CoachMouth.kept("Next, squats.")?.count, 14400)
        await mouth.say("Next, squats.")
        XCTAssertEqual(Wire.asked, 1); XCTAssertEqual(spare.said, [])
        CoachMouth.forget()
        XCTAssertNil(CoachMouth.kept("Next, squats."), "Gone with the account")
    }

    /// Cut off on purpose, the other voice doesn't start the line over.
    func testHushedMeansQuiet() async {
        Wire.status = 200; Wire.sound = Data(count: 9600); Wire.wait = 2
        let talking = Task { await mouth.say("Next, squats.") }
        try? await Task.sleep(for: .seconds(0.3))
        mouth.hush(); await talking.value
        XCTAssertEqual(spare.said, [])
    }
}
