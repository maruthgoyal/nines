import XCTest
@testable import Coach

/// The seven days on Plan: what belongs to a day, and what only belongs to its week.
@MainActor
final class PlanDayTests: XCTestCase {
    var store: Store!
    /// A Monday, so weeks are easy to count.
    private let monday = Day("2027-01-04")!
    private let gym = Workout(id: "gym", title: "Gym", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Squat", sets: [WorkSet(reps: 8)])])])

    override func setUp() async throws { store = Store(records: try RecordStore(name: nil)) }

    private func day(_ n: Int) -> Day { monday.adding(n) }
    private func promise(_ id: String, _ kind: String, _ s: Schedule, workout: String? = nil, from: Int = -14) -> Commitment {
        Commitment(id: id, title: id.capitalized, detail: nil, kind: kind, workoutID: workout, phases: [.init(from: day(from), schedule: s)])
    }
    private func plan(_ c: [Commitment]) async throws {
        let r = await Toolbox(store: store, today: { [monday] in monday }).call("set_plan", DemoData.plan)
        XCTAssertFalse(r.isError)
        store.changePlan(reason: "test") { $0.commitments = c; $0.workouts = [gym]; $0.sessions = nil }
    }
    private var protein: Commitment { promise("protein", "nutrition", .weekdays([1, 2, 3, 4, 5, 6, 7])) }
    private var walk: Commitment { promise("walk", "habit", .weekdays([1, 2, 3, 4, 5])) }
    private func lines(_ today: Int) -> [Int: [String]] {
        let shown = (1..<8).map { day(today + $0) }
        return Dictionary(uniqueKeysWithValues: shown.compactMap { d in
            let l = store.weekLines(above: d, in: shown, today: day(today)).map(\.text)
            return l.isEmpty ? nil : (monday.days(until: d), l)
        })
    }

    func testAWeeklyPromiseIsNoDaysBusiness() async throws {
        try await plan([promise("train", "workout", .timesPerWeek(4), workout: "gym"), protein, walk])
        for n in 1...7 {
            let d = store.planDay(day(n), today: monday)
            XCTAssertEqual(d.title, "No workout set", "\(n)"); XCTAssertNil(d.workout); XCTAssertTrue(d.set.isEmpty)
            XCTAssertEqual(d.pieces.map(\.id), [5, 6].contains(n) ? ["protein"] : ["protein", "walk"], "\(n)")
            XCTAssertEqual(d.detail, [5, 6].contains(n) ? "1 promise" : "2 promises")
        }
        // Tuesday to next Monday is two weeks, each with a line of its own.
        XCTAssertEqual(lines(0), [1: ["Train 4 times, any days"], 7: ["Train 4 times, any days"]])
        XCTAssertEqual(lines(6), [7: ["Train 4 times, any days"]], "from a Sunday it's all one week")
        // Today and the numbers still count it.
        XCTAssertTrue(store.pieces(on: monday, today: monday).contains { $0.id == "train" })
        XCTAssertEqual(store.engine(today: monday).occurrences(in: day(0)...day(6)).count { $0.commitmentID == "train" }, 4)
    }

    func testTheLineCountsDownAndThenGoes() async throws {
        try await plan([promise("train", "workout", .timesPerWeek(3), workout: "gym"), protein])
        store.log("train", on: day(0), .kept)
        XCTAssertEqual(lines(0)[1], ["Train 2 more times, any days"])
        store.log("train", on: day(1), .kept)
        XCTAssertEqual(lines(1)[2], ["Train 1 more time, any day"])
        XCTAssertEqual(store.planDay(day(3), today: day(1)).title, "No workout set")
        store.log("train", on: day(2), .kept)
        XCTAssertNil(lines(2)[3]); XCTAssertEqual(lines(2)[7], ["Train 3 times, any days"])
        XCTAssertEqual(store.planDay(day(3), today: day(2)).title, "Rest day"); XCTAssertEqual(store.planDay(day(3), today: day(2)).detail, "1 promise")
        XCTAssertEqual(store.planDay(day(7), today: day(2)).title, "No workout set")
    }

    func testOnceAWeekAndWhatATapAsks() async throws {
        try await plan([promise("stretch", "habit", .timesPerWeek(1)), promise("train", "workout", .timesPerWeek(2))])
        XCTAssertEqual(lines(0)[1], ["Train 2 times, any days", "Stretch once, any day"])
        let l = store.weekLines(above: day(1), in: [day(1)], today: monday)
        XCTAssertEqual(l.map(\.ask), ["pick days for my workouts: ", "pick days for Stretch: "])
    }

    func testFixedDays() async throws {
        try await plan([promise("train", "workout", .weekdays([1, 3, 5]), workout: "gym"), walk])
        let wednesday = store.planDay(day(2), today: monday)
        XCTAssertEqual([wednesday.title, wednesday.detail], ["Gym", "2 promises"]); XCTAssertEqual(wednesday.set, ["train"]); XCTAssertEqual(wednesday.workout?.id, "gym")
        let tuesday = store.planDay(day(1), today: monday), sunday = store.planDay(day(6), today: monday)
        XCTAssertEqual([tuesday.title, tuesday.detail], ["Rest day", "1 promise"]); XCTAssertTrue(tuesday.set.isEmpty)
        XCTAssertEqual([sunday.title, sunday.detail], ["Rest day", "Nothing due"])
        XCTAssertEqual(lines(0), [:])
    }

    /// Weekly until today, then the coach gives the workouts their days.
    func testOnceEveryWorkoutHasItsDay() async throws {
        try await plan([promise("train", "workout", .timesPerWeek(2), workout: "gym"), protein, walk])
        store.changePlan(reason: "days") { p in
            p.commitments[0].plannedFrom = self.monday; p.commitments[0].setSchedule(.dates([]), from: self.monday)
            p.sessions = [PlannedSession(promiseID: "train", day: self.day(1), title: "Legs", workoutID: "gym"), PlannedSession(promiseID: "train", day: self.day(3), title: "Push", workoutID: "gym")]
            p.settleSessions(today: self.monday)
        }
        XCTAssertEqual(lines(0), [:])
        XCTAssertEqual((1...7).map { store.planDay(day($0), today: monday).title }, ["Legs", "Rest day", "Push", "Rest day", "Rest day", "Rest day", "No workout set"], "next week has no days yet")
        // A day the coach changed holds everything that's due.
        XCTAssertEqual(store.planDay(day(1), today: monday).pieces.map(\.id), ["train", "protein", "walk"])
        XCTAssertEqual(store.planDay(day(1), today: monday).set, ["train"])
    }

    func testSomeoneWhoDoesntTrain() async throws {
        try await plan([protein, walk])
        let tuesday = store.planDay(day(1), today: monday), saturday = store.planDay(day(5), today: monday)
        XCTAssertEqual([tuesday.title, tuesday.detail], ["2 promises", "Protein and 1 more"])
        XCTAssertEqual([saturday.title, saturday.detail], ["Protein", "1 promise"])
        try await plan([walk])
        XCTAssertEqual(store.planDay(day(5), today: monday).title, "Rest day")
    }

    // MARK: Nothing due today

    func testTheQuiltIsWhatWasKept() async throws {
        try await plan([promise("train", "workout", .weekdays([1, 3, 5]), workout: "gym"), protein, walk])
        store.changePlan(reason: "cloths") { p in for (i, c) in [Cloth.crimson, .navy, .pink].enumerated() { p.commitments[i].cloth = c } }
        XCTAssertEqual(store.restCloths(today: monday), [[.crimson, .navy, .pink]], "nothing kept yet")
        store.log("walk", on: day(-3), .missed); store.log("protein", on: day(-3), .excused)
        XCTAssertEqual(store.restCloths(today: monday), [[.crimson, .navy, .pink]], "a miss sews nothing")
        store.log("protein", on: day(-2), .kept); store.log("walk", on: day(-7), .kept); store.log("train", on: day(-7), .kept); store.log("protein", on: day(-7), .missed)
        store.log("protein", on: day(-28), .kept)
        XCTAssertEqual(store.restCloths(today: monday), [[.navy], [.crimson, .pink]], "newest first, and only four weeks")
    }

    func testAQuiltOfOnePromiseAndOfNone() async throws {
        try await plan([walk]); store.changePlan(reason: "cloth") { $0.commitments[0].cloth = .sky }
        XCTAssertEqual(store.restCloths(today: monday), [[.sky]])
        let one = SleeperArt.patches([[.sky]]); XCTAssertEqual(one.count, 24); XCTAssertTrue(one.allSatisfy { $0.cloth == .sky })
        XCTAssertEqual(SleeperArt.patches([[.sky, .navy], [.pink]]).count, 36, "repeated to fill it")
        XCTAssertTrue(SleeperArt.patches([]).isEmpty)
        let empty = Store(records: try RecordStore(name: nil)); XCTAssertFalse(empty.restCloths(today: monday).joined().isEmpty)
    }

    func testWhatComesAfterRest() async throws {
        try await plan([promise("train", "workout", .weekdays([2]), workout: "gym")])
        XCTAssertEqual(store.restLine(today: monday), "Rest up. Gym is next, tomorrow.")
        XCTAssertEqual(store.restLine(today: day(2)), "Rest up. Gym is next, on Tuesday.")
        XCTAssertNil(store.dayLine(on: day(2)), "so nothing is said twice")
        XCTAssertEqual(store.restLine(today: day(1)), "Rest up. Gym is next, in a week.")
        // A run with no workout attached is still next, by the name Plan gives that day.
        try await plan([promise("run", "workout", .weekdays([2]))])
        XCTAssertEqual(store.restLine(today: monday), "Rest up. Run is next, tomorrow."); XCTAssertEqual(store.planDay(day(1), today: monday).title, "Run")
        // One with no day of its own isn't next, and neither is a promise that's no workout.
        for c in [promise("train", "workout", .timesPerWeek(3), workout: "gym"), protein] {
            try await plan([c]); XCTAssertEqual(store.restLine(today: monday), "Rest is part of it.")
        }
    }

    func testRestOnPlanIsNothingDueAndNothingToPlan() async throws {
        try await plan([promise("train", "workout", .weekdays([1, 3, 5]), workout: "gym"), walk])
        XCTAssertEqual((1...7).map { store.planDay(day($0), today: monday).isRest }, [false, false, false, false, true, true, false])
        try await plan([promise("train", "workout", .timesPerWeek(4), workout: "gym")])
        XCTAssertFalse(store.planDay(day(5), today: monday).isRest)
        XCTAssertEqual(store.planStart, day(-14))
    }

    func testItOnlyBreathesWhenSomeoneCanSeeIt() {
        func b(_ shown: Bool = true, _ on: Bool = true, _ active: Bool = true, motion: Bool = false, saving: Bool = false, quiet: Bool = false) -> Bool {
            Sleeper.breathes(shown: shown, onScreen: on, active: active, reduceMotion: motion, saving: saving, quiet: quiet)
        }
        XCTAssertTrue(b())
        for still in [b(false), b(true, false), b(true, true, false), b(motion: true), b(saving: true), b(quiet: true)] { XCTAssertFalse(still) }
        // From rest, up and back. Stopped, it stays where it is, however long that takes.
        let t = Date(timeIntervalSinceReferenceDate: 12_345.6); var c = Breath()
        XCTAssertEqual(c.height(t), 0); c.run(true, now: t)
        for (s, h) in [(0.0, 0.0), (1, 1.25), (2, 2.5), (4, 0)] { XCTAssertEqual(c.height(t + s), h, accuracy: 0.001) }
        c.run(false, now: t + 1); XCTAssertEqual(c.height(t + 60), 1.25, accuracy: 0.001)
        c.run(true, now: t + 90); XCTAssertEqual(c.height(t + 90), 1.25, accuracy: 0.001); XCTAssertEqual(c.height(t + 91), 2.5, accuracy: 0.001)
        // Only the chest: the knees and the feet stay where they are.
        XCTAssertGreaterThan(SleeperArt.at(0.17, 0, 0).y - SleeperArt.at(0.17, 0, 2.5).y, 2)
        XCTAssertEqual(SleeperArt.at(0.8, 0, 0).y, SleeperArt.at(0.8, 0, 2.5).y, accuracy: 0.05)
    }
}
