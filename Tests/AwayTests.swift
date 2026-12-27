import XCTest
@testable import Coach

/// The coach texting first while the app is closed: when the phone lets it look, what it's told, and what it does with the answer.
@MainActor
final class AwayTests: XCTestCase {
    private final class Ear { var asked: [(method: String, body: JSON?)] = []; var isDown = false, isStuck = false }
    private final class Mind: ModelClient, @unchecked Sendable {
        var heard: [JSON] = [], answer = #"{"text":"Shoes on?","look_again_at":"","note_for_the_app":""}"#, during: (@MainActor () -> Void)?, isDown = false
        func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
            heard.append(request)
            await during?()
            if isDown { throw URLError(.cancelled) }
            return ModelReply(content: [["type": "text", "text": .string(answer)]], stopReason: "end_turn")
        }
    }
    /// Noon today, so none of this depends on when the tests run.
    private let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!

    private func someone(on: Bool = true) throws -> Store {
        let store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.name = "Sam"; $0.onboarded = true }
        store.updatePrefs { $0.notifications = on }
        return store
    }
    private var saved: UserDefaults { UserDefaults(suiteName: "away-test")! }
    private func away(_ store: Store, _ ear: Ear = Ear(), _ mind: Mind = Mind(), token: String? = "ab", used: Date? = nil) -> Away {
        saved.removePersistentDomain(forName: "away-test")
        saved.set(used ?? noon - 4 * 3600, forKey: "lastUsed" + Sandbox.suffix)
        let a = Away(saved: saved) { method, path, body in
            XCTAssertEqual(path, "/v1/nudge")
            ear.asked.append((method, body))
            if ear.isStuck { try await Task.sleep(for: .seconds(60)) }
            if ear.isDown { throw URLError(.notConnectedToInternet) }
            return JSON.obj(["push": true]).data
        }
        if let token { saved.set(token, forKey: "pushToken" + Sandbox.suffix) }
        a.store = { store }; a.client = mind; a.mayThink = { true }
        return a
    }

    // MARK: The server

    func testTheServerOnlyHearsWhereAndWhen() async throws {
        let ear = Ear(), store = try someone(), a = away(store, ear)
        store.appendChat(ChatMessage(role: .user, text: "Knee's sore"))
        XCTAssertFalse(a.isLookingAfterThem)
        await a.send(); await a.send()
        XCTAssertTrue(a.isLookingAfterThem); XCTAssertEqual(ear.asked.map(\.method), ["PUT"], "Nothing changed the second time")
        let word = try XCTUnwrap(ear.asked[0].body)
        XCTAssertEqual(Set(word.members!.map(\.key)), ["token", "sandbox", "zone"]); XCTAssertEqual(word["zone"]?.string, TimeZone.current.identifier)
    }

    func testTellsTheServerNothingUnlessTheyWantTexts() async throws {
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

    func testTurningItOffIsToldUntilItsHeard() async throws {
        let store = try someone(), ear = Ear(), a = away(store, ear)
        await a.send()
        store.updatePrefs { $0.proactive = false }
        ear.isDown = true; await a.send()
        XCTAssertTrue(a.isLookingAfterThem, "It hasn't heard yet")
        ear.isDown = false; await a.send(); await a.send()
        XCTAssertEqual(ear.asked.map(\.method), ["PUT", "DELETE", "DELETE"])
        XCTAssertFalse(a.isLookingAfterThem)
    }

    // MARK: Looking in

    func testATextGoesInTheChatAndOnTheLockScreen() async throws {
        let store = try someone(), ear = Ear(), mind = Mind(), a = away(store, ear, mind)
        var shown: [String] = []
        a.post = { shown.append($0) }
        _ = await Toolbox(store: store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        store.appendChat(ChatMessage(role: .user, text: "Knee's sore", at: noon - 5 * 3600))
        store.saveCheckIn(CheckIn(at: .now + 90000, message: "Shoes on"))
        // Tomorrow, so it's still ahead whatever time the test runs.
        let next = noon + 23 * 3600
        mind.answer = #"{"text":"Walk before it rains?\n\nTen minutes **counts**.","look_again_at":"\#(next.formatted(Date.ISO8601FormatStyle(timeZone: .current)))","note_for_the_app":"Shorten Friday"}"#
        await a.look(now: noon)
        XCTAssertEqual(shown, ["Walk before it rains?\n\nTen minutes counts."])
        XCTAssertEqual(store.chat.filter { $0.fromMac == true }.map(\.text), ["Walk before it rains?", "Ten minutes counts."])
        XCTAssertEqual(a.takeNote(), "Shorten Friday"); XCTAssertNil(a.takeNote(), "It's said once")

        let r = try XCTUnwrap(mind.heard.first), text = try XCTUnwrap(r["messages"]?.array?.first?["content"]?.string)
        for s in ["Sam", "Knee's sore", "Shoes on", "The coming week", "Due today", "You haven't texted them this way lately", "at most 3 more today"] { XCTAssertTrue(text.contains(s), s) }
        XCTAssertNil(r["tools"]); XCTAssertEqual(r["output_config"]?["format"]?["type"]?.string, "json_schema")
        // And the server hears when to knock next, which is all it hears.
        await a.send()
        XCTAssertEqual(ear.asked.last?.body?["next"]?.string.flatMap(Dates.parse), next)

        await a.look(now: noon + 3600); XCTAssertEqual(mind.heard.count, 1, "Too soon after the last text")
        mind.answer = #"{"text":"","look_again_at":"","note_for_the_app":""}"#
        await a.look(now: noon + 2 * 3600)
        XCTAssertEqual(mind.heard.count, 2); XCTAssertEqual(shown.count, 1, "Nothing to say is fine")
        let again = try XCTUnwrap(mind.heard.last?["messages"]?.array?.first?["content"]?.string)
        XCTAssertTrue(again.contains("Walk before it rains? Ten minutes counts.")); XCTAssertTrue(again.contains("at most 2 more today"))
        XCTAssertTrue(again.contains(" 14:00, their time"), "The time, whatever the phone's own way of writing it")
    }

    func testWhenItDoesntLook() async throws {
        let store = try someone()
        XCTAssertTrue(away(store).isDue(noon))
        XCTAssertFalse(away(store).isDue(noon - 6 * 3600), "At night"); XCTAssertFalse(away(store).isDue(noon + 10 * 3600))
        XCTAssertFalse(away(store, used: noon - 600).isDue(noon), "Just had it open"); XCTAssertFalse(away(store, used: noon - 15 * 86400).isDue(noon), "Gone for good")
        let open = away(store); open.isOpen = { true }; XCTAssertFalse(open.isDue(noon))
        let out = away(store); out.mayThink = { false }; XCTAssertFalse(out.isDue(noon))
        XCTAssertFalse(away(try someone(on: false)).isDue(noon))

        // Eight looks a day, or one once they've been gone two days.
        for (used, most) in [(noon - 4 * 3600, 8), (noon - 3 * 86400, 1)] {
            let mind = Mind(), a = away(store, Ear(), mind, used: used)
            mind.answer = #"{"text":"","look_again_at":"","note_for_the_app":""}"#
            for n in 0..<9 { await a.look(now: noon + Double(n) * 3600) }
            XCTAssertEqual(mind.heard.count, most)
        }
    }

    func testThreeTextsADayAtMost() async throws {
        let store = try someone(), mind = Mind(), a = away(store, Ear(), mind)
        for n in 0..<5 { await a.look(now: noon + Double(n) * 2 * 3600) }
        XCTAssertEqual(store.chat.count, 3); XCTAssertEqual(mind.heard.count, 3)
    }

    func testOpeningTheAppWhileItThinksKeepsItQuiet() async throws {
        let store = try someone(), mind = Mind(), a = away(store, Ear(), mind)
        a.post = { _ in XCTFail("They're looking at the app") }
        mind.during = { a.isOpen = { true } }
        await a.look(now: noon)
        XCTAssertTrue(store.chat.isEmpty)
        // Or they signed out, and someone else is in now.
        let b = away(store, Ear(), mind), other = try someone()
        b.post = { _ in XCTFail("That wasn't meant for them") }
        mind.during = { b.store = { other } }
        await b.look(now: noon)
        XCTAssertTrue(store.chat.isEmpty); XCTAssertTrue(other.chat.isEmpty)
    }

    // MARK: Texts that wait with iOS

    private func answer(_ ahead: [(Date, String, String)], text: String = "") -> String {
        JSON.obj(["text": .string(text), "look_again_at": "", "note_for_the_app": "", "texts_ahead": .array(ahead.map { at, text, promise in
            .obj(["at": .string(at.formatted(Date.ISO8601FormatStyle(timeZone: .current))), "text": .string(text), "promise": .string(promise)])
        })]).text
    }

    func testClosingTheAppLeavesTextsThatShowByThemselves() async throws {
        let store = try someone(), ear = Ear(), mind = Mind(), a = away(store, ear, mind, used: noon)
        a.post = { _ in XCTFail("They only just put it away") }
        let four = noon + 4 * 3600
        // The second is too close to the first, and the third is at night.
        mind.answer = answer([(four, "Shoes **on**?", ""), (four + 1800, "Too soon", ""), (noon + 11 * 3600, "Night", "")], text: "Bye")
        await a.look(now: noon, closing: true)
        XCTAssertEqual(store.checkIns.map(\.message), ["Shoes on?"]); XCTAssertEqual(store.checkIns.map(\.at), [four]); XCTAssertTrue(store.chat.isEmpty)
        XCTAssertTrue(try XCTUnwrap(mind.heard[0]["messages"]?.array?.first?["content"]?.string).contains("They just put the app away"))

        // A quick visit changes nothing. Something they said does.
        await a.look(now: noon + 600, closing: true); XCTAssertEqual(mind.heard.count, 1)
        store.appendChat(ChatMessage(role: .user, text: "I'm sick", at: noon + 700))
        mind.answer = answer([(four, "Rest well.", "")])
        await a.look(now: noon + 1200, closing: true)
        XCTAssertEqual(mind.heard.count, 2); XCTAssertEqual(store.checkIns.map(\.message), ["Rest well."])
        // Even while there can't be a look, nothing from before they said it still shows.
        store.appendChat(ChatMessage(role: .user, text: "Better now", at: noon + 1300)); a.mayThink = { false }
        await a.look(now: noon + 1400, closing: true)
        XCTAssertEqual(mind.heard.count, 2); XCTAssertTrue(store.checkIns.isEmpty)
        a.mayThink = { true }
        await a.look(now: noon + 1500, closing: true)
        XCTAssertEqual(store.checkIns.map(\.message), ["Rest well."])

        // iOS cut the last one short, so the next time the app is put away there's another, however soon.
        store.appendChat(ChatMessage(role: .user, text: "Tired", at: noon + 1600))
        mind.isDown = true; await a.look(now: noon + 1700, closing: true); XCTAssertTrue(store.checkIns.isEmpty)
        mind.isDown = false; await a.look(now: noon + 1800, closing: true)
        XCTAssertEqual(store.checkIns.map(\.message), ["Rest well."])

        // Once it has shown, it's a text like any other.
        a.tidy(four + 60)
        XCTAssertTrue(store.checkIns.isEmpty); XCTAssertEqual(store.chat.last?.text, "Rest well."); XCTAssertEqual(store.chat.last?.fromMac, true)
    }

    func testABusyDayOfTalkStillLeavesTextsWaiting() async throws {
        let mind = Mind(), store = try someone(), a = away(store, Ear(), mind)
        mind.answer = answer([(noon + 20 * 3600, "Morning. Shoes on?", "")])
        for n in 0..<10 {
            let now = noon + Double(n) * 300
            store.appendChat(ChatMessage(role: .user, text: "And another thing", at: now - 60))
            await a.look(now: now, closing: true)
            XCTAssertEqual(store.checkIns.count, 1, "after look \(n + 1)")
        }
        // Without news it's still eight a day.
        await a.look(now: noon + 3 * 3600, closing: true); XCTAssertEqual(mind.heard.count, 10)
    }

    func testALookTakesBackWhatWasWaiting() async throws {
        let store = try someone(), mind = Mind(), a = away(store, Ear(), mind)
        store.saveCheckIn(CheckIn(id: "theirs", at: noon + 5 * 3600, message: "Set in the chat"))
        mind.answer = answer([(noon + 6 * 3600, "Old", "")])
        await a.look(now: noon)
        mind.answer = "not an answer"
        await a.look(now: noon + 3600); XCTAssertEqual(store.checkIns.map(\.message), ["Set in the chat", "Old"], "A failed look leaves it")
        mind.answer = answer([])
        await a.look(now: noon + 2 * 3600)
        XCTAssertTrue(try XCTUnwrap(mind.heard.last?["messages"]?.array?.first?["content"]?.string).contains("Old"))
        XCTAssertEqual(store.checkIns.map(\.message), ["Set in the chat"])
    }

    func testNoTextAboutAPromiseThatsSettled() async throws {
        let store = try someone(), a = away(store)
        _ = await Toolbox(store: store, services: ToolServices(open: { _ in })).call("set_plan", DemoData.plan)
        let tomorrow = Day.today.adding(1), at = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: tomorrow.date)!
        let promise = try XCTUnwrap(store.due(on: tomorrow).first { $0.outcome == .pending }).commitment
        store.saveCheckIn(CheckIn(id: Away.ahead + "1", at: at, message: "Ready?", about: promise.title))
        a.tidy(); XCTAssertEqual(store.checkIns.count, 1)
        store.log(promise.id, on: tomorrow, .excused, source: "user")
        a.tidy(); XCTAssertTrue(store.checkIns.isEmpty)
        store.saveCheckIn(CheckIn(id: Away.ahead + "2", at: at, message: "Ready?"))
        store.updatePrefs { $0.proactive = false }
        a.tidy(); XCTAssertTrue(store.checkIns.isEmpty, "They don't want texts any more")
    }

    /// Test phones are American. Told 08:27 for 20:27, the coach booked its texts for hours that had passed.
    func testEveryTimeTheCoachReadsIsIn24Hours() async throws {
        let store = try someone(), mind = Mind(), at = noon + 8 * 3600 + 27 * 60
        XCTAssertTrue(at.formatted(.dateTime.hour().minute()).contains("PM"), "This proves nothing on a phone with a 24-hour clock")
        for role in [ChatMessage.Role.user, .coach] { store.appendChat(ChatMessage(role: role, text: "Hi", at: at - 86400, fromMac: role == .coach)) }
        store.saveCheckIn(CheckIn(at: at + 2 * 86400, message: "Shoes on"))
        store.saveCheckIn(CheckIn(id: Away.ahead + "1", at: at + 86400, message: "Early night?"))
        let away = Away.request(store, used: at - 86400, now: at)["messages"]?.array?.first?["content"]?.string ?? ""
        let brief = Snapshot(store: store, now: at).brief
        for (text, times) in [(away, 8), (brief, 2)] {
            XCTAssertGreaterThanOrEqual(text.matches(of: /20:27/).count, times, text)
            XCTAssertNil(text.firstMatch(of: /08:27|8:27|\d\s?[AP]M\b/), text)
        }
    }

    func testWhenItLooksAgain() {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        XCTAssertEqual(Away.next(f.string(from: noon + 5 * 3600) + ":00Z", now: noon), noon + 5 * 3600)
        XCTAssertEqual(Away.next(f.string(from: noon + 60), now: noon), noon + 45 * 60); XCTAssertEqual(Away.next(f.string(from: noon + 9 * 86400), now: noon), noon + 86400)
        XCTAssertEqual(Away.next("later", now: noon), noon + 3 * 3600); XCTAssertEqual(Away.next(nil, now: noon), noon + 3 * 3600)
    }

    // MARK: The ways the app gets to look

    /// The app put away on a phone where it's noon, whatever time the tests run.
    private func atNoon(_ ear: Ear, _ mind: Mind, _ body: (AppModel) async throws -> Void) async throws {
        let usual = NSTimeZone.default
        let hour = Calendar(identifier: .gregorian).dateComponents(in: .gmt, from: .now).hour!
        NSTimeZone.default = TimeZone(secondsFromGMT: (12 - hour) * 3600)!
        defer { NSTimeZone.default = usual }
        XCTAssertEqual(Calendar.current.component(.hour, from: .now), 12)
        let store = try someone(), a = away(store, ear, mind, used: .now - 4 * 3600)
        mind.answer = answer([])
        let app = AppModel(reminders: Reminders(alerts: ReminderTests.Center()), away: a)
        let records = try RecordStore(name: nil)
        Store(records: records).updateProfile { $0.name = "Sam"; $0.onboarded = true }
        app.start(.live, (records, nil))
        defer { app.leave() }
        a.store = { store }; a.client = mind; a.mayThink = { true }; a.isOpen = { false }
        try await body(app)
    }
    private func nexts(_ ear: Ear) -> [Bool] { ear.asked.map { $0.body?["next"]?.string != nil } }

    /// iOS woke the app by itself, and the server never heard when the coach wanted to look next.
    func testTheServerHearsWhenToKnockAfterEveryLook() async throws {
        let woken = Ear(), mind = Mind()
        try await atNoon(woken, mind) { await $0.wake(background: true) }
        XCTAssertEqual(mind.heard.count, 1)
        XCTAssertEqual(nexts(woken), [false, true], "Once before the look, in case that's cut short, and once after")
        let nudged = Ear()
        try await atNoon(nudged, Mind()) { await $0.nudged() }
        XCTAssertEqual(nexts(nudged), [true])
        let closed = Ear()
        try await atNoon(closed, Mind()) { await $0.away.send(); await $0.lookIn(closing: true) }
        XCTAssertEqual(nexts(closed), [false, true])
        XCTAssertNotNil(woken.asked.last?.body?["next"]?.string.flatMap(Dates.parse))
    }

    func testRunningOutOfTimeWhileTellingTheServerEndsCleanly() async throws {
        let ear = Ear(), mind = Mind()
        try await atNoon(ear, mind) { app in
            mind.during = { ear.isStuck = true }
            let work = Task { await app.wake(background: true) }
            for _ in 0..<200 where ear.asked.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(nexts(ear), [false, true])
            let called = ContinuousClock.now
            work.cancel(); await work.value
            XCTAssertLessThan(called.duration(to: .now), .seconds(5))
            // It didn't get through, so the next chance tells it again.
            ear.isStuck = false; await app.away.send()
            XCTAssertEqual(nexts(ear), [false, true, true])
        }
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
