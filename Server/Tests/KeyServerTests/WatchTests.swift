import CryptoKit
import XCTest
@testable import KeyServer

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var v: T
    init(_ v: T) { self.v = v }
    var value: T { get { lock.withLock { v } } set { lock.withLock { v = newValue } } }
    func change(_ f: (inout T) -> Void) { lock.withLock { f(&v) } }
}

/// The coach on this Mac, with a made-up clock, Claude and Apple.
final class WatchTests: XCTestCase {
    private var servers: [HTTPServer] = []
    override func tearDown() { servers.forEach { $0.stop() }; servers = [] }

    private func serve(_ handler: @escaping HTTPServer.Handler) async throws -> URL {
        let s = try HTTPServer(port: 0, handler: handler)
        servers.append(s)
        return URL(string: "http://127.0.0.1:\(try await s.start())")!
    }

    private struct Fake: Asking {
        var reply: @Sendable ([String: Any]) throws -> Data
        func ask(_ request: [String: Any], version: String, betas: String?) async throws -> Data { try reply(request) }
    }
    /// Something happens while Claude is thinking.
    private struct Slow: Asking {
        var reply: @Sendable () async throws -> Data
        func ask(_ request: [String: Any], version: String, betas: String?) async throws -> Data { try await reply() }
    }
    private static func says(_ text: String = "", next: String = "", note: String = "", stop: String = "end_turn") -> Data {
        let inner = String(decoding: try! JSONSerialization.data(withJSONObject: ["text": text, "look_again_at": next, "note_for_the_app": note]), as: UTF8.self)
        return try! JSONSerialization.data(withJSONObject: ["stop_reason": stop, "content": [["type": "thinking", "thinking": ""], ["type": "text", "text": inner]]])
    }

    private static let utc = TimeZone(identifier: "UTC")!
    private func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: "2026-12-\(s):00Z")! }
    private func phone(used: Date, wanted: Bool = true, zone: String = "UTC", token: String? = String(repeating: "ab", count: 32), busy: Bool = false, have: [String] = []) -> Watch.Phone {
        .init(used: used, zone: zone, wanted: wanted, model: "m", effort: "medium", version: "v", betas: "b", system: "You are a coach.", context: "Due today: Walk", busy: busy, push: token.map { .init(token: $0, topic: "com.example.app", sandbox: false, sound: "message.caf") }, have: have)
    }

    /// Everything a test needs to look at afterwards.
    private struct Scene {
        let clock: Box<Date>, asked = Box<[[String: Any]]>([]), pushed = Box<[HTTPRequest]>([]), disk = Box<Data?>(nil)
        let answer = Box<Data>(WatchTests.says()), status = Box((200, "{}"))
        var watch: Watch!
        var texts: [HTTPRequest] { pushed.value.filter { $0.headers["apns-push-type"] == "alert" } }
    }
    private func scene(_ start: String) async throws -> Scene {
        var s = Scene(clock: Box(at(start)))
        let pushed = s.pushed, status = s.status
        let apple = try await serve { r, reply in pushed.change { $0.append(r) }; reply.answer(status.value.0, [:], Data(status.value.1.utf8)) }
        s.watch = try watch(s, apple)
        return s
    }
    private func watch(_ s: Scene, _ apple: URL) throws -> Watch {
        let clock = s.clock, asked = s.asked, answer = s.answer, disk = s.disk
        let push = try Push(.init(key: P256.Signing.PrivateKey().pemRepresentation, keyID: "KEY1234567", team: "TEAM123456"), service: { _ in apple }, now: { clock.value })
        return Watch(load: { disk.value }, save: { disk.value = $0 }, claude: Fake { r in asked.change { $0.append(r) }; return answer.value }, push: push, wait: 0.3, now: { clock.value })
    }

    func testTextsWhenItsTimeAndTheAppGetsItToo() async throws {
        let s = try await scene("20T09:00")
        _ = try await s.watch.receive(phone(used: at("20T09:00")))
        await s.watch.tick()
        XCTAssertTrue(s.asked.value.isEmpty, "Too early")
        s.clock.value = at("20T12:01")
        s.answer.value = Self.says("Walk's still open. 10 minutes?", next: "2026-12-20T18:00", note: "Shorten the walk")
        await s.watch.tick()
        XCTAssertEqual(s.asked.value.count, 1)
        XCTAssertEqual(s.pushed.value.map { $0.headers["apns-push-type"] }, ["background", "alert"], "Asks the phone for news first")
        let p = try XCTUnwrap(s.texts.first)
        XCTAssertEqual(p.path, "/3/device/" + String(repeating: "ab", count: 32))
        XCTAssertEqual(p.headers["apns-topic"], "com.example.app")
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: p.body) as? [String: [String: Any]])
        XCTAssertEqual((payload["aps"]?["alert"] as? [String: String])?["body"], "Walk's still open. 10 minutes?")
        XCTAssertFalse(String(decoding: p.body, as: UTF8.self).contains("Shorten"), "The note is not for Apple")
        let waiting = try await s.watch.receive(phone(used: at("20T12:05")))
        XCTAssertEqual(waiting.map(\.text), ["Walk's still open. 10 minutes?"])
        XCTAssertEqual(waiting.first?.note, "Shorten the walk")
        XCTAssertEqual(waiting.first?.id, payload["coach"]?["id"] as? String)
        let after = try await s.watch.receive(phone(used: at("20T12:05"), have: waiting.map(\.id)))
        XCTAssertTrue(after.isEmpty)
        let next = await s.watch.state.next
        XCTAssertEqual(next, at("20T18:00"))
    }

    func testLooksWithAClockThatMoves() async throws {
        let s = try await scene("20T09:00")
        let clock = s.clock, asked = s.asked, answer = s.answer
        let apple = try await serve { _, reply in reply.answer(200) }
        // Every reading is a little later than the one before, like a real one.
        let w = Watch(load: { nil }, save: { _ in }, claude: Fake { r in asked.change { $0.append(r) }; return answer.value }, push: try Push(.init(key: P256.Signing.PrivateKey().pemRepresentation, keyID: "K", team: "T"), service: { _ in apple }), wait: 0.1, now: { clock.change { $0 += 0.001 }; return clock.value })
        _ = try await w.receive(phone(used: at("20T09:00")))
        clock.value = at("20T12:01")
        await w.tick()
        XCTAssertEqual(asked.value.count, 1)
    }

    func testWritesNothingOnceToldToForget() async throws {
        let s = try await scene("20T09:00"), watch = Box<Watch?>(nil), disk = s.disk, clock = s.clock
        for fails in [false, true] {
            let slow = Slow { await watch.value?.forget(); if fails { throw CancellationError() }; return Self.says("Hi") }
            let apple = try await serve { _, reply in reply.answer(200) }
            let w = Watch(load: { nil }, save: { disk.value = $0 }, claude: slow, push: try Push(.init(key: P256.Signing.PrivateKey().pemRepresentation, keyID: "K", team: "T"), service: { _ in apple }), wait: 0.1, now: { clock.value })
            watch.value = w
            clock.value = at("20T09:00")
            _ = try await w.receive(phone(used: at("20T09:00")))
            XCTAssertNotNil(disk.value)
            clock.value = at("20T12:01")
            await w.tick()
            XCTAssertNil(disk.value)
        }
    }

    func testStaysQuietWithoutPushing() async throws {
        let s = try await scene("20T09:00")
        _ = try await s.watch.receive(phone(used: at("20T09:00")))
        s.clock.value = at("20T12:01")
        s.answer.value = Self.says("[quiet]", next: "nonsense")
        await s.watch.tick()
        XCTAssertTrue(s.texts.isEmpty)
        let state = await s.watch.state
        XCTAssertTrue(state.waiting.isEmpty)
        XCTAssertEqual(state.next, at("20T15:01"), "An answer it can't read means later, not never")
    }

    func testNeverAtNightOnThePhonesClock() async throws {
        let s = try await scene("20T09:00")
        _ = try await s.watch.receive(phone(used: at("20T09:00"), zone: "America/Los_Angeles"))   // 1 am there
        var next = await s.watch.state.next
        XCTAssertEqual(next, at("20T15:30"))
        s.clock.value = at("21T07:00")   // 11 pm there, after this Mac slept through its look
        await s.watch.tick()
        XCTAssertTrue(s.asked.value.isEmpty)
        next = await s.watch.state.next
        XCTAssertEqual(next, at("21T15:30"))
        s.clock.value = at("21T15:31")
        s.answer.value = Self.says("Hi", next: "2026-12-21T23:30")
        await s.watch.tick()
        next = await s.watch.state.next
        XCTAssertEqual(next, at("22T15:30"))
    }

    func testLeavesThemAloneWhileTheyUseTheAppOrTrain() async throws {
        let s = try await scene("20T12:00")
        _ = try await s.watch.receive(phone(used: at("20T12:00")))
        s.clock.value = at("20T15:01")
        _ = try await s.watch.receive(phone(used: at("20T14:55")))
        await s.watch.tick()
        XCTAssertTrue(s.asked.value.isEmpty)
        s.clock.value = at("20T15:16")
        _ = try await s.watch.receive(phone(used: at("20T14:55"), busy: true))
        await s.watch.tick()
        XCTAssertTrue(s.asked.value.isEmpty)
        XCTAssertTrue(s.pushed.value.isEmpty)
    }

    func testAtMostThreeTextsAndSixLooksADay() async throws {
        let s = try await scene("20T04:00")
        _ = try await s.watch.receive(phone(used: at("20T04:00")))
        s.answer.value = Self.says("Hey", next: "2026-12-20T00:00")   // always wants to be back at once
        for m in stride(from: 0, to: 24 * 60, by: 10) { s.clock.value = at("20T04:00") + Double(m * 60); await s.watch.tick() }
        let day = Calendar(identifier: .gregorian).with(Self.utc)
        XCTAssertEqual(s.asked.value.count, 6)
        XCTAssertEqual(s.texts.count, 3)
        let state = await s.watch.state
        XCTAssertTrue(state.looks.allSatisfy { (7..<22).contains(day.component(.hour, from: $0)) })
        let gaps = zip(state.sent, state.sent.dropFirst()).map { $1.at.timeIntervalSince($0.at) }
        XCTAssertTrue(gaps.allSatisfy { $0 > 90 * 60 }, "\(gaps)")
    }

    func testLooksLessOftenWhenTheyStayAwayAndThenStops() async throws {
        let s = try await scene("01T09:00")
        _ = try await s.watch.receive(phone(used: at("01T09:00")))
        s.answer.value = Self.says("", next: "2026-12-01T00:00")
        var looks: [Int] = []
        for d in 0..<20 {
            let before = s.asked.value.count
            for h in 0..<24 { s.clock.value = at("01T09:00") + Double(d * 24 + h) * 3600; await s.watch.tick() }
            looks.append(s.asked.value.count - before)
        }
        XCTAssertEqual(Set(looks[3..<13]), [1], "\(looks)")
        XCTAssertEqual(looks[15...].reduce(0, +), 0, "\(looks)")
        _ = try await s.watch.receive(phone(used: s.clock.value))
        let next = await s.watch.state.next
        XCTAssertNotNil(next, "Opening the app starts it again")
    }

    func testDoesNothingUnlessWantedAndReachable() async throws {
        let s = try await scene("20T09:00")
        for p in [phone(used: at("20T09:00"), wanted: false), phone(used: at("20T09:00"), token: nil)] {
            _ = try await s.watch.receive(p)
            s.clock.value = at("20T20:00")
            await s.watch.tick()
        }
        XCTAssertTrue(s.asked.value.isEmpty)
        s.clock.value = at("21T09:00")
        _ = try await s.watch.receive(phone(used: at("21T09:00")))
        s.clock.value = at("21T12:01"); s.status.value = (410, #"{"reason":"Unregistered"}"#)
        await s.watch.tick()
        s.clock.value = at("21T20:01")
        await s.watch.tick()
        XCTAssertTrue(s.asked.value.isEmpty, "No paying Claude for a phone that's gone")
        XCTAssertEqual(s.pushed.value.count, 1)
    }

    func testTriesAgainLaterWhenClaudeFails() async throws {
        let s = try await scene("20T09:00")
        _ = try await s.watch.receive(phone(used: at("20T09:00")))
        s.clock.value = at("20T12:01")
        for (stop, minutes) in [("refusal", 15.0), ("max_tokens", 30), ("schema_enforcement_failed", 60)] {
            s.answer.value = Self.says("Half a", stop: stop)
            let before = s.clock.value
            await s.watch.tick()
            let next = await s.watch.state.next
            XCTAssertEqual(next, before + minutes * 60, stop)
            s.clock.value = next!
        }
        XCTAssertTrue(s.texts.isEmpty)
    }

    func testRemembersAfterARestartAndForgetsWhenTold() async throws {
        let s = try await scene("20T09:00")
        _ = try await s.watch.receive(phone(used: at("20T09:00")))
        let again = try watch(s, URL(string: "http://127.0.0.1:1")!)
        let a = await s.watch.state, b = await again.state
        XCTAssertEqual(a, b)
        await again.forget()
        XCTAssertNil(s.disk.value)
        let empty = await again.state
        XCTAssertNil(empty.phone)
    }

    func testRefusesAPhoneThatMakesNoSense() async throws {
        let s = try await scene("20T09:00")
        var bad = [phone(used: .now, zone: "Mars/Base"), phone(used: .now, token: "../../evil"), phone(used: .now)]
        bad[2].push?.topic = "a/b"
        for p in bad { do { _ = try await s.watch.receive(p); XCTFail("\(p)") } catch {} }
    }

    // MARK: Tokens, push key and what's on disk

    func testTokensAreExchangedKeptAndRenewed() async throws {
        let pen = P256.Signing.PrivateKey(), signer = Vault.Signer(publicKey: pen.publicKey) { try pen.signature(for: $0).rawRepresentation }
        let notes = Box<[[String: Any]]>([]), clock = Box(at("20T09:00"))
        let claude = try await serve { r, reply in
            let b = try! JSONSerialization.jsonObject(with: r.body) as! [String: Any]
            notes.change { $0.append(b) }
            reply.answer(200, [:], Data(#"{"access_token":"t\#(notes.value.count)","token_type":"Bearer","expires_in":86400}"#.utf8))
        }
        let p = Passes(.init(rule: "fdrl_1", organization: "org", issuer: "https://mini.example.ts.net", noteSeconds: 43200), signer: signer, upstream: claude, now: { clock.value })
        let first = try await p.fresh(), same = try await p.fresh()
        XCTAssertEqual(first, same)
        XCTAssertEqual(first.expires, at("21T09:00"))
        clock.value = at("20T16:00")
        let second = try await p.fresh(), used = try await p.usable()
        XCTAssertEqual([second.token, used.token], ["t2", "t2"])
        await p.drop("t2")
        let third = try await p.usable()
        XCTAssertEqual(third.token, "t3")

        let parts = (notes.value[0]["assertion"] as! String).split(separator: ".").map(String.init)
        func data(_ s: String) -> Data { Data(base64Encoded: s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - s.count % 4) % 4))! }
        XCTAssertTrue(pen.publicKey.isValidSignature(try .init(rawRepresentation: data(parts[2])), for: Data("\(parts[0]).\(parts[1])".utf8)))
        let head = try JSONSerialization.jsonObject(with: data(parts[0])) as! [String: Any], claims = try JSONSerialization.jsonObject(with: data(parts[1])) as! [String: Any]
        XCTAssertEqual(head["kid"] as? String, Passes.publicKey(signer)["kid"])
        XCTAssertEqual(claims["iss"] as? String, "https://mini.example.ts.net")
        XCTAssertEqual((claims["exp"] as! Int) - (claims["iat"] as! Int), 43200)
        let ids = notes.value.map { String(($0["assertion"] as! String).split(separator: ".")[1]) }
        XCTAssertEqual(Set(ids).count, 3, "Each note is used once")
    }

    func testVaultOpensOnlyWhatItSealed() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let v = try Vault(folder: folder)
        XCTAssertNil(try v.read(.push))
        try v.save(Data("secret".utf8), .push); try v.save(Data("newer".utf8), .push)
        // A later build of the server is just another reader.
        XCTAssertEqual(try Vault(folder: folder).read(.push), Data("newer".utf8))
        let file = folder.appending(path: "push.sealed"), d = try Data(contentsOf: file)
        XCTAssertNil(d.range(of: Data("newer".utf8)))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        try d.write(to: folder.appending(path: "tokens.sealed"))
        XCTAssertThrowsError(try v.read(.tokens), "One file can't stand in for another")
        v.remove(.push)
        XCTAssertNil(try v.read(.push))
    }

    func testChecksAPushKeyWithoutAPhone() async throws {
        func check(_ production: String, _ sandbox: String) async throws -> String? {
            let real = try await serve { _, r in r.answer(production == "BadDeviceToken" ? 400 : 403, [:], Data(#"{"reason":"\#(production)"}"#.utf8)) }
            let test = try await serve { _, r in r.answer(sandbox == "BadDeviceToken" ? 400 : 403, [:], Data(#"{"reason":"\#(sandbox)"}"#.utf8)) }
            return await (try Push(.init(key: P256.Signing.PrivateKey().pemRepresentation, keyID: "K", team: "T"), service: { $0 ? test : real })).check(topic: "a.b")
        }
        let good = try await check("BadDeviceToken", "BadEnvironmentKeyInToken"), wrong = try await check("InvalidProviderToken", "InvalidProviderToken"), test = try await check("BadEnvironmentKeyInToken", "BadDeviceToken")
        XCTAssertNil(good)
        XCTAssertEqual(wrong, "Apple turned the key down (InvalidProviderToken).")
        XCTAssertTrue(test?.contains("Production") == true)
    }
}

private extension Calendar {
    func with(_ z: TimeZone) -> Calendar { var c = self; c.timeZone = z; return c }
}
