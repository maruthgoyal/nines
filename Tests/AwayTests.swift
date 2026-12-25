import XCTest
@testable import Coach

/// The coach texting first while the app is closed: what the phone tells the server, and what it does with the texts.
@MainActor
final class AwayTests: XCTestCase {
    private func contract() throws -> JSON {
        let url = Bundle(for: Self.self).url(forResource: "contract", withExtension: "json") ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "Fixtures/contract.json")
        return try XCTUnwrap(JSON(parsing: Data(contentsOf: url))["away"])
    }
    private final class Ear { var asked: [(method: String, body: JSON?)] = []; var answer = JSON.obj(["push": true, "texts": []]); var isDown = false }

    private func someone(on: Bool = true) throws -> Store {
        let store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.name = "Sam"; $0.onboarded = true }
        store.updatePrefs { $0.notifications = on }
        return store
    }
    private func away(_ store: Store, _ ear: Ear, delay: Double = 15, token: String? = "ab") -> Away {
        let name = "away-test", d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        let a = Away(saved: d, delay: delay) { method, path, body in
            XCTAssertEqual(path, "/v1/away")
            ear.asked.append((method, body))
            if ear.isDown { throw URLError(.notConnectedToInternet) }
            return ear.answer.data
        }
        a.pushToken = token
        a.store = { store }
        return a
    }

    func testSendsHowThingsStandAndTakesTexts() async throws {
        let store = try someone(), ear = Ear(), a = away(store, ear), c = try contract()
        _ = await Toolbox(store: store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        store.appendChat(ChatMessage(role: .user, text: "Knee's sore"))
        store.saveCheckIn(CheckIn(at: .now + 3600, message: "Shoes on"))
        ear.answer = c["answer"]!
        var got: [Away.Text] = []
        a.onTexts = { got += $0 }
        XCTAssertFalse(a.isLookingAfterThem)
        await a.send(); await a.send()
        XCTAssertTrue(a.isLookingAfterThem)
        XCTAssertEqual(ear.asked.map(\.method), ["PUT"], "Nothing changed the second time")
        XCTAssertEqual(got.map(\.text), ["Hey", "Hi"]); XCTAssertEqual(got.map(\.note), ["Shorten it", nil]); XCTAssertEqual(got[0].at.ISO8601Format(), "2027-01-01T00:00:00Z")

        a.finish("away1")
        await a.send()
        let letter = try XCTUnwrap(ear.asked.last?.body), text = try XCTUnwrap(letter["context"]?.string)
        XCTAssertEqual(letter["have"]?.array?.compactMap(\.string), ["away1"])
        for s in ["Sam", "Knee's sore", "Shoes on", "The coming week", "Due today"] { XCTAssertTrue(text.contains(s), s) }
        XCTAssertFalse(text.contains("Now:"))
        // The server reads exactly these.
        XCTAssertEqual(Set(letter.members!.map(\.key)), Set(c["letter"]!.members!.map(\.key)))
        XCTAssertEqual(Set(letter["push"]!.members!.map(\.key)), Set(c["letter"]!["push"]!.members!.map(\.key)))
        XCTAssertEqual(letter["version"]?.string?.count, 10)
    }

    func testSendsNothingUnlessTheyWantTexts() async throws {
        let ear = Ear()
        await away(try someone(on: false), ear).send()
        await away(try someone(), ear, token: nil).send()
        let demo = Store(records: try RecordStore(name: nil), isDemo: true)
        demo.updateProfile { $0.onboarded = true }; demo.updatePrefs { $0.notifications = true }
        await away(demo, ear).send()
        let new = Store(records: try RecordStore(name: nil))
        new.updatePrefs { $0.notifications = true }
        await away(new, ear).send()
        XCTAssertTrue(ear.asked.isEmpty)
    }

    func testTurningItOffErasesTheServersCopy() async throws {
        let store = try someone(), ear = Ear(), a = away(store, ear)
        await a.send()
        store.updatePrefs { $0.proactive = false }
        ear.isDown = true; await a.send()
        XCTAssertTrue(a.isLookingAfterThem, "It hasn't heard yet")
        ear.isDown = false; await a.send(); await a.send()
        XCTAssertEqual(ear.asked.map(\.method), ["PUT", "DELETE", "DELETE"])
        XCTAssertFalse(a.isLookingAfterThem)
    }

    func testAChangeIsSentByItselfAWhileLater() async throws {
        let ear = Ear(), a = away(try someone(), ear, delay: 0.1)
        a.changed(); a.changed()
        XCTAssertTrue(ear.asked.isEmpty)
        for _ in 0..<50 where ear.asked.isEmpty { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(ear.asked.count, 1)
    }

    func testATextGoesWhereItBelongsInTheChat() throws {
        let store = try someone(), start = Date.now
        store.appendChat(ChatMessage(role: .user, text: "one", at: start - 100))
        store.appendChat(ChatMessage(role: .user, text: "three", at: start))
        for _ in 0..<2 { store.insertChat(ChatMessage(id: "away1", role: .coach, text: "two", at: start - 50, fromMac: true)) }
        XCTAssertEqual(store.chat.map(\.text), ["one", "two", "three"])
        XCTAssertEqual(Store(records: store.records).chat.map(\.text), ["one", "two", "three"])
        XCTAssertTrue(Snapshot(store: store).brief.contains("Texts you sent them while the app was closed"))
    }
}
