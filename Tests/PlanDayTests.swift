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

    // MARK: A day's own page

    private func rows(_ n: Int) -> [String] { store.dayPlan(day(n), today: monday).rows.map(\.id) }
    private func page(_ promise: String, _ n: Int) -> PlanPage? { store.dayPlan(day(n), today: monday).rows.first { $0.id == promise }?.page }

    func testWhatADayListsAndWhereItLeads() async throws {
        // Food comes first in the plan and last on the page, right above the meals.
        try await plan([protein, walk, promise("train", "workout", .weekdays([1, 3, 5]), workout: "gym")])
        XCTAssertEqual(rows(2), ["train", "walk", "protein"]); XCTAssertEqual(rows(1), ["walk", "protein"]); XCTAssertEqual(rows(5), ["protein"])
        XCTAssertEqual(page("train", 2), .workout("gym", promise: "train", day: day(2)))
        XCTAssertEqual(page("walk", 2), .promise("walk", day: day(2))); XCTAssertEqual(page("protein", 2), .food)
        for n in 1...7 { XCTAssertEqual(Set(rows(n)), Set(store.planDay(day(n), today: monday).pieces.map(\.id)), "the row on Plan and its page agree") }
        store.changePlan(reason: "no food plan") { $0.nutrition = nil }
        XCTAssertEqual(page("protein", 1), .promise("protein", day: day(1)))
    }

    func testARestDayHasNothing() async throws {
        try await plan([promise("train", "workout", .weekdays([1, 3, 5]), workout: "gym")])
        let d = store.dayPlan(day(1), today: monday)
        XCTAssertTrue(d.rows.isEmpty && d.weekly.isEmpty && d.meals.isEmpty && d.ahead.isRest)
    }

    func testEachWorkoutOpensItsOwnAndTheDaysOwnVersion() async throws {
        try await plan([promise("train", "workout", .weekdays([1, 3]), workout: "gym"), promise("run", "workout", .dates([])), protein])
        store.changePlan(reason: "days") { p in
            p.workouts.append(Workout(id: "short", title: "Short gym", minutes: 20, blocks: self.gym.blocks))
            for i in 0...1 { p.commitments[i].plannedFrom = self.monday; p.commitments[i].setSchedule(.dates([]), from: self.monday) }
            p.sessions = [PlannedSession(id: "a", promiseID: "train", day: self.day(1), title: "Travel day", note: "Hotel gym only.", workoutID: "short"), PlannedSession(id: "b", promiseID: "run", day: self.day(1), title: "Long run", sport: "running", meters: 16000, distanceUnit: .km),
                          PlannedSession(id: "c", promiseID: "run", day: self.day(2), title: "Drills")]
            p.settleSessions(today: self.monday)
        }
        let d = store.dayPlan(day(1), today: monday)
        XCTAssertEqual(d.rows.map(\.id), ["train", "run", "protein"]); XCTAssertEqual(d.rows.map(\.title), ["Travel day", "Long run", "Protein"])
        XCTAssertEqual(d.rows[0].page, .workout("short", promise: "train", day: day(1)), "never the usual one"); XCTAssertEqual(d.rows[0].line, "1 exercise, about 20 min")
        XCTAssertEqual(d.rows[1].page, .workout("planned-b", promise: "run", day: day(1))); XCTAssertEqual(d.rows[1].line, "16 km")
        // A session with nothing in it to start has a small page instead.
        XCTAssertEqual(page("run", 2), .promise("run", day: day(2))); XCTAssertNil(store.dayPlan(day(2), today: monday).rows.first { $0.id == "run" }?.line)
    }

    func testAWeeklyPromiseStandsInForTheWorkout() async throws {
        try await plan([promise("train", "workout", .timesPerWeek(3), workout: "gym"), promise("lift", "workout", .weekdays([3]), workout: "gym"), walk])
        store.log("train", on: day(0), .kept)
        let tuesday = store.dayPlan(day(1), today: monday), wednesday = store.dayPlan(day(2), today: monday)
        XCTAssertEqual(tuesday.rows.map(\.id), ["walk"], "it isn't due on any one day"); XCTAssertEqual(tuesday.weekly.map(\.text), ["Train 2 more times, any days"]); XCTAssertTrue(tuesday.weeklyFirst)
        XCTAssertEqual(wednesday.rows.map(\.id), ["lift", "walk"]); XCTAssertEqual(wednesday.weekly.count, 1); XCTAssertFalse(wednesday.weeklyFirst)
    }

    /// Lines come from the plan's numbers, never from the coach's note.
    func testTheLineIsANumberOrNothing() async throws {
        var steps = promise("steps", "habit", .weekdays([1, 2, 3, 4, 5])), sleep = promise("sleep", "whatever", .weekdays([1, 2, 3, 4, 5])), food = protein, quiet = walk
        steps.check = AutoCheck(source: "health", metric: "steps", min: 8000); sleep.check = AutoCheck(source: "health", metric: "sleep_hours", min: 7.5)
        food.check = AutoCheck(source: "food", metric: "protein_g", min: 150); quiet.detail = "Ten minutes, phone away"
        try await plan([steps, sleep, food, quiet])
        XCTAssertEqual(store.dayPlan(day(1), today: monday).rows.map(\.line), ["8,000 steps or more", "7 h 30 or more", nil, "150 g protein"])
        XCTAssertEqual(store.target(of: { var c = steps; c.check = AutoCheck(source: "health", metric: "steps", max: 500); return c }(), on: day(1)), "up to 500 steps")
    }

    func testMealsOfTheDayArentPromises() async throws {
        try await plan([walk])
        store.mealPlans = [MealPlan(title: "Week", state: .active, meals: [PlannedMeal(day: day(1), label: "Lunch", title: "Chili"), PlannedMeal(day: day(2), title: "Soup")])]
        let d = store.dayPlan(day(1), today: monday)
        XCTAssertEqual(d.meals.map(\.title), ["Chili"]); XCTAssertEqual(d.rows.count, 1); XCTAssertEqual(store.planDay(day(1), today: monday).pieces.count, 1)
        store.mealPlans[0].state = .suggested; XCTAssertTrue(store.dayPlan(day(1), today: monday).meals.isEmpty, "not in use yet")
    }

    /// The coach swaps the workout of one day in a plan with fixed days, which first has to be written down day by day.
    func testOneDayTheCoachChanged() async throws {
        let today = Day.today, box = Toolbox(store: store)
        func at(_ n: Int) -> Day { today.adding(n) }
        var train = promise("train", "workout", .weekdays(Set(1...7)), workout: "gym"); train.phases = [.init(from: at(-14), schedule: .weekdays(Set(1...7)))]
        var steps = walk; steps.phases = [.init(from: at(-14), schedule: .weekdays(Set(1...7)))]
        let r = await box.call("set_plan", DemoData.plan); XCTAssertFalse(r.isError)
        let gym = gym; store = Store(records: try RecordStore(name: nil)); store.changePlan(reason: "First") { $0.commitments = [train, steps]; $0.workouts = [gym, Workout(id: "short", title: "Short gym", blocks: gym.blocks)]; $0.sessions = nil }
        store.changePlan(reason: "One day") { p in
            p.commitments[0].plannedFrom = today; p.commitments[0].setSchedule(.dates([]), from: today)
            p.sessions = (0..<14).map { PlannedSession(promiseID: "train", day: at($0), title: $0 == 2 ? "Short gym" : "Gym", workoutID: $0 == 2 ? "short" : "gym") }
            p.settleSessions(today: today)
        }
        XCTAssertEqual((1...7).map { store.isChanged(at($0)) }, [false, true, false, false, false, false, false])
        XCTAssertEqual(store.dayPlan(at(2)).rows.map(\.id), ["train", "walk"], "it keeps its other promises")
        XCTAssertEqual(store.dayPlan(at(2)).rows[0].page, .workout("short", promise: "train", day: at(2)))
    }

    /// The quilt starts where the first promise came due. Days before it aren't gaps.
    func testWhereTheQuiltStarts() async throws {
        XCTAssertNil(store.quiltStart(today: monday), "no plan yet")
        // The plan began on a Wednesday, and nothing was due before Friday.
        let wednesday = day(-5), friday = day(-3)
        var walk = promise("walk", "habit", .weekdays([5])); walk.phases = [.init(from: wednesday, schedule: .weekdays([5]))]
        try await plan([walk])
        XCTAssertNil(store.quiltStart(today: day(-4)), "nothing has come due")
        XCTAssertEqual(store.quiltStart(today: friday), friday, "due today counts")
        XCTAssertEqual(store.quiltStart(today: monday), friday)
        // A new plan retires it. Their quilt still starts where it did.
        store.changePlan(reason: "New plan") { p in
            p.commitments[0].setSchedule(nil, from: self.monday)
            var run = self.promise("run", "workout", .weekdays([1])); run.phases = [.init(from: self.monday, schedule: .weekdays([1]))]
            p.commitments.append(run)
        }
        XCTAssertEqual(store.quiltStart(today: day(1)), friday)
    }

    func testAPercentSignStandsAgainstItsNumber() {
        XCTAssertEqual(Fmt.amount(20.9, "%"), "20.9%"); XCTAssertEqual(Fmt.amount(82, "kg"), "82 kg"); XCTAssertEqual(Fmt.amount(3, ""), "3")
        XCTAssertEqual("Down 0.9 % since May".tied, "Down 0.9% since May")
    }

    func testACommaTakesOnlyOrdinaryCapitals() {
        XCTAssertEqual(["Squat, push, pull", "RDL and rows", "Romanian deadlifts", "I pick", "Full-body", "5 rounds", ""].map(\.midSentence), ["squat, push, pull", "RDL and rows", "Romanian deadlifts", "I pick", "full-body", "5 rounds", ""])
        XCTAssertEqual(Workout(title: "A", focus: "Legs", minutes: 40, blocks: []).outline, "40 min, legs"); XCTAssertEqual(Workout(title: "A", focus: "Legs", blocks: []).outline, "Legs")
    }

    func testNoScoreUntilSomethingCameDue() async throws {
        try await plan([promise("walk", "habit", .weekdays([2]), from: 0)])
        XCTAssertNil(store.engine(today: monday).reliability().rate)
        XCTAssertNil(store.engine(today: day(1)).reliability().rate, "due today, and the day isn't over")
        XCTAssertEqual(store.engine(today: day(2)).reliability().rate, 0, "missed is a real 0%")
    }

    func testWhichDayIsMeant() {
        XCTAssertEqual(day(0).said(from: monday), "today"); XCTAssertEqual(day(6).said(from: monday), "on Sunday"); XCTAssertEqual(day(7).said(from: monday), "on Monday, Jan 11")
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
        for (s, h) in [(0.0, 0.0), (1.25, 3), (2.5, 6), (5, 0)] { XCTAssertEqual(c.height(t + s), h, accuracy: 0.001) }
        c.run(false, now: t + 1.25); XCTAssertEqual(c.height(t + 60), 3, accuracy: 0.001)
        c.run(true, now: t + 90); XCTAssertEqual(c.height(t + 90), 3, accuracy: 0.001); XCTAssertEqual(c.height(t + 91.25), 6, accuracy: 0.001)
        // Only the chest: the knees and the feet stay where they are.
        XCTAssertGreaterThan(SleeperArt.at(0.17, 0, 0).y - SleeperArt.at(0.17, 0, 6).y, 5)
        XCTAssertGreaterThan((0...20).map { SleeperArt.at(Double($0) / 20, 0, 6).y }.min()!, SleeperArt.air, "cut off in the low drawing")
        XCTAssertEqual(SleeperArt.at(0.8, 0, 0).y, SleeperArt.at(0.8, 0, 6).y, accuracy: 0.05)
    }
}
