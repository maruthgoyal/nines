import UserNotifications
import XCTest
@testable import Coach

/// Alerts end up as the newest state says, however late iOS answers.
@MainActor
final class ReminderTests: XCTestCase {
    final class Center: AlertCenter {
        var booked: [String: UNNotificationRequest] = [:], shown: Set<String> = [], held: [CheckedContinuation<Void, Never>] = [], isSlow = false, adds = 0
        /// Answers with what was there when it was asked, like iOS does.
        private func answer(_ ids: [String]) async -> [String] { if isSlow { await withCheckedContinuation { held.append($0) } }; return ids }
        func pending() async -> [String] { await answer(Array(booked.keys)) }
        func delivered() async -> [String] { await answer(Array(shown)) }
        func add(_ r: UNNotificationRequest) async throws { adds += 1; booked[r.identifier] = r }
        func removePending(_ ids: [String]) { ids.forEach { booked[$0] = nil } }
        func removeDelivered(_ ids: [String]) { shown.subtract(ids) }
        func letGo() { isSlow = false; held.forEach { $0.resume() }; held = [] }
    }
    private let center = Center()
    private lazy var reminders = Reminders(alerts: center)
    private func pause() async { for _ in 0..<50 { await Task.yield() } }
    private func prep(_ timers: [PrepSession.Timer]) -> PrepSession { var s = PrepSession(title: "Prep", day: .today, steps: [.init(id: "a", title: "Chicken in"), .init(id: "b", title: "Chili on")]); s.timers = timers; return s }
    private func timer(_ id: String, _ left: Double = 600, seen: Bool? = nil) -> PrepSession.Timer { var t = PrepSession.Timer(id: id, title: "Timer \(id)", startedAt: .now, endsAt: .now.addingTimeInterval(left)); t.seen = seen; return t }

    /// This one failed before: the older answer took the new alert away.
    func testALateAnswerKeepsANewTimer() async {
        center.isSlow = true
        reminders.syncPrep(prep([])); await pause()
        XCTAssertFalse(center.held.isEmpty, "the first run should be waiting for its answer")
        reminders.syncPrep(prep([timer("a")])); await pause()
        center.letGo(); await reminders.settle()
        XCTAssertEqual(Set(center.booked.keys), ["prep-a"])
    }

    func testALateAnswerKeepsAnAlertThatRangAgain() async {
        center.shown = ["prep-a"]; center.isSlow = true
        reminders.syncPrep(prep([timer("a", -5, seen: true)])); await pause()
        reminders.syncPrep(prep([timer("a", -5)])); await pause()
        // The answers come one after the other.
        center.letGo(); await reminders.settle()
        center.shown = ["prep-a"]; reminders.syncPrep(prep([timer("a", -5)])); await reminders.settle()
        XCTAssertEqual(center.shown, ["prep-a"])
        reminders.syncPrep(prep([timer("a", -5, seen: true)])); await reminders.settle()
        XCTAssertEqual(center.shown, [])
    }

    func testTheNewestStateWins() async {
        center.isSlow = true
        reminders.syncPrep(prep([timer("a"), timer("b")])); await pause()
        reminders.syncPrep(prep([timer("b")])); reminders.syncPrep(prep([])); reminders.syncPrep(prep([timer("a")]))
        center.letGo(); await reminders.settle()
        XCTAssertEqual(Set(center.booked.keys), ["prep-a"])
        XCTAssertEqual(center.adds, 3, "the ones in between needn't run")
    }

    /// Signed out, or back from the demo: texts meant for whoever was here don't turn up on this phone any more.
    func testLeavingTakesTheTextsToCome() async {
        let app = AppModel(reminders: reminders)
        app.start(.live)
        app.coach.stop()
        app.store.saveCheckIn(CheckIn(at: .now.addingTimeInterval(86400), message: "How's the knee?")); await reminders.settle()
        XCTAssertEqual(center.booked.keys.filter { $0.hasPrefix("checkin-") }.count, 1)
        app.leave(); await reminders.settle()
        XCTAssertTrue(center.booked.isEmpty)
    }

    func testTwoTimersAreNeverStacked() async {
        reminders.syncPrep(prep([timer("a"), timer("b")])); await reminders.settle()
        XCTAssertEqual(Set(center.booked.values.map(\.content.threadIdentifier)).count, 2)
    }

    /// Closing the app before iOS answers anything: the alert is already with it.
    func testATimerIsBookedBeforeWaitingForAnything() async {
        center.isSlow = true
        reminders.syncPrep(prep([timer("a")])); await pause()
        XCTAssertNotNil(center.booked["prep-a"]); center.letGo(); await reminders.settle()
    }

    func testCheckInsStayBookedWhileOthersChange() async {
        let a = CheckIn(at: .now.addingTimeInterval(3600), message: "How was it?"), b = CheckIn(at: .now.addingTimeInterval(7200), message: "Slept?")
        reminders.sync([a, b]); await reminders.settle(); XCTAssertEqual(center.booked.count, 2)
        center.isSlow = true; reminders.sync([b]); await pause()
        XCTAssertEqual(center.booked.count, 2, "nothing is taken out before it's known what goes")
        center.letGo(); await reminders.settle()
        XCTAssertEqual(center.booked.values.map(\.content.body), ["Slept?"])
        reminders.sync([]); await reminders.settle(); XCTAssertTrue(center.booked.isEmpty)
    }

    /// "Rest's up" goes once they've moved on, and never while it's about the rest they're on.
    func testAnOldRestAlertGoesAway() async {
        var s = Session(workout: Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Squat", sets: [WorkSet(reps: 5), WorkSet(reps: 5), WorkSet(seconds: 40)])])]))
        func left(after change: (inout Session) -> Void) async -> Bool {
            center.shown = ["timer", "checkin-a", "prep-a"]
            change(&s); reminders.syncTimer(s); await reminders.settle()
            XCTAssertTrue(center.shown.isSuperset(of: ["checkin-a", "prep-a"]), "Only its own alert")
            return center.shown.contains("timer")
        }
        s.startRest(seconds: 90); s.timer?.endsAt = .now.addingTimeInterval(-5)
        var stays = await left { _ in }; XCTAssertTrue(stays, "It has just rung, and they're still resting")
        stays = await left { $0.adjust($0.current!.id, reps: 6) }; XCTAssertTrue(stays, "Changing a number isn't moving on")
        let over = s
        stays = await left { $0.timer = nil }; XCTAssertFalse(stays, "Skipped")
        s = over
        stays = await left { $0.mark($0.current!.id, .done); $0.startRest(seconds: 60) }; XCTAssertFalse(stays, "The set is done and the next rest runs")
        XCTAssertNotNil(center.booked["timer"], "The new rest still rings")
        stays = await left { $0.mark($0.current!.id, .done); $0.timer = nil; $0.startHold() }; XCTAssertFalse(stays, "The next set has started")
        // The app is still awake with the phone locked, and its own clock settles the rest a moment after the alert.
        s = over
        reminders.timerRang()
        stays = await left { XCTAssertEqual($0.settle(), .rest) }; XCTAssertTrue(stays, "It rang this second, and they haven't seen it")
        stays = await left { $0.mark($0.current!.id, .done) }; XCTAssertFalse(stays, "Now they've gone on")
        center.shown = ["timer"]; reminders.syncTimer(nil); await reminders.settle()
        XCTAssertEqual(center.shown, [], "The workout is over")
    }

    func testRestTimersComeAndGoInOrder() async {
        var s = Session(workout: Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Squat", sets: [WorkSet(reps: 5), WorkSet(reps: 5)])])]))
        s.startRest(seconds: 90); reminders.syncTimer(s); s.timer = nil; reminders.syncTimer(s); await reminders.settle()
        XCTAssertNil(center.booked["timer"])
        reminders.syncTimer(s); s.startRest(seconds: 90); reminders.syncTimer(s); await reminders.settle()
        XCTAssertNotNil(center.booked["timer"]); XCTAssertNotNil(center.booked["timer"]?.content.sound)
        reminders.syncTimer(s, silently: true); await reminders.settle()
        XCTAssertNotNil(center.booked["timer"]); XCTAssertNil(center.booked["timer"]?.content.sound, "The app rings over their music")
        s.extendTimer(by: 15); reminders.syncTimer(s); await reminders.settle()
        XCTAssertNotNil(center.booked["timer"]?.content.sound, "A longer rest rings by itself again")
    }
}
