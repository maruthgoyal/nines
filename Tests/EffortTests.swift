import XCTest
@testable import Coach

/// What a watch recorded, and which promise it keeps.
@MainActor
final class EffortTests: XCTestCase {
    var store: Store!
    private let today = Day("2027-01-08")!

    override func setUp() async throws {
        store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.distanceUnit = .km }
    }

    private func plan(_ sessions: [PlannedSession], weekly: [Commitment] = [], workouts: [Workout] = []) {
        let start = today.adding(-20)
        var p = Plan(title: "T", summary: "s", commitments: Set(sessions.map(\.promiseID)).sorted().map { id in
            var c = Commitment(id: id, title: id.capitalized, kind: "workout", phases: [.init(from: start, schedule: .dates([]))])
            c.plannedFrom = start
            return c
        } + weekly, workouts: workouts, nutrition: nil)
        p.sessions = sessions
        p.settleSessions(today: start)
        store.changePlan(reason: "test") { $0 = p }
    }
    private func ask(_ id: String, _ n: Int = 0, _ sport: String = "running", meters: Double? = nil, seconds: Int? = nil) -> PlannedSession { PlannedSession(id: "\(id)\(n)", promiseID: id, day: today.adding(n), title: id, sport: sport, meters: meters, seconds: seconds) }
    /// Hours count from the start of the app's day, which is 3 in the morning.
    private func did(_ hour: Double, _ minutes: Double, _ meters: Double?, _ sport: String = "running", day n: Int = 0, from: String = "Apple Watch", ours: Bool = false) -> Effort {
        let s = today.adding(n).start.addingTimeInterval(hour * 3600)
        return Effort(id: newID(), sport: sport, start: s, end: s.addingTimeInterval(minutes * 60), seconds: minutes * 60, meters: meters, source: from, ours: ours)
    }
    private func entry(_ id: String, _ n: Int = 0) -> LogEntry? { store.entry(id, on: today.adding(n)) }

    func testARunKeepsItsPromiseAndSaysWhereItCameFrom() {
        plan([ask("run", meters: 12000)])
        XCTAssertEqual(store.keep([did(4, 65.5, 12080)], today: today).count, 1)
        let e = entry("run")
        XCTAssertEqual(e?.status, .kept); XCTAssertEqual(e?.source, "health"); XCTAssertEqual(e?.note, "12.1 km in 1:05:30, Apple Watch")
        XCTAssertEqual(e?.seconds, 3930); XCTAssertEqual(e?.meters, 12080)
        XCTAssertEqual(store.keep([did(4, 65.5, 12080)], today: today).count, 0, "nothing new, nothing written")
    }

    func testLessIsPartlyKeptWithItsTrueShareAndNeverAMiss() {
        plan([ask("run", meters: 10000), ask("ride", 0, "cycling", seconds: 3600), ask("yoga", 0, "yoga")])
        store.keep([did(4, 40, 6000), did(6, 45, nil, "cycling"), did(8, 5, nil, "yoga")], today: today)
        XCTAssertEqual(entry("run")?.status, .partial); XCTAssertEqual(entry("run")!.credit, 0.6, accuracy: 0.001)
        XCTAssertEqual(entry("ride")!.credit, 0.75, accuracy: 0.001)
        XCTAssertEqual(entry("yoga")?.status, .kept, "no amount planned, so any of it is it")
        plan([ask("run", -1, meters: 10000)])
        store.keep([], today: today)
        XCTAssertNil(entry("run", -1))
    }

    func testTheSameRunFromTwoAppsCountsOnceAndTwoRunsAddUp() {
        plan([ask("run", meters: 12000)])
        store.keep([did(4, 30, 6000), did(4.02, 29, nil, from: "Strava")], today: today)
        XCTAssertEqual(entry("run")!.credit, 0.5, accuracy: 0.001); XCTAssertEqual(entry("run")?.note, "6 km in 30:00, Apple Watch")
        // The second one arrives later.
        store.keep([did(4, 30, 6000), did(4.02, 29, nil, from: "Strava"), did(14, 28, 5500, from: "Strava")], today: today)
        XCTAssertEqual(entry("run")?.status, .kept); XCTAssertEqual(entry("run")?.meters, 11500); XCTAssertEqual(entry("run")?.note, "11.5 km in 58:00, Apple Watch and Strava")
    }

    func testOtherSportsAndOurOwnWorkoutsKeepNothing() {
        plan([ask("run", meters: 5000)])
        store.keep([did(4, 40, 5000, "walking"), did(6, 40, 20000, "cycling"), did(8, 30, 5000, ours: true)], today: today)
        XCTAssertNil(entry("run"))
        store.keep([did(4, 30, 5000, day: 1)], today: today)
        XCTAssertNil(entry("run", 1))
    }

    func testWhatWasSaidByHandStays() {
        plan([ask("run", meters: 5000), ask("run", -1, meters: 5000), ask("run", -2, meters: 5000)])
        store.log("run", on: today, .missed); store.log("run", on: today.adding(-1), .partial, fraction: 0.3, source: "coach"); store.log("run", on: today.adding(-2), .excused)
        XCTAssertEqual(store.keep((-2...0).map { did(4, 30, 5000, day: $0) }, today: today).count, 0)
        XCTAssertEqual(entry("run")?.status, .missed)
    }

    func testTakenBackMeansTakenBack() {
        plan([ask("run", meters: 5000)])
        let run = did(4, 30, 5000)
        store.keep([run], today: today); XCTAssertNotNil(entry("run"))
        store.clearLog("run", on: today)
        store.keep([run], today: today); XCTAssertNil(entry("run"))
    }

    func testTwoPromisesOfOneSportEachGetTheirOwn() {
        plan([ask("easy", meters: 5000), ask("long", meters: 16000)])
        store.keep([did(4, 85, 15800)], today: today)
        XCTAssertNil(entry("easy")); XCTAssertEqual(entry("long")?.status, .kept, "it goes to the one it fits")
        store.keep([did(4, 85, 15800), did(14, 28, 5100)], today: today)
        XCTAssertEqual(entry("easy")?.meters, 5100); XCTAssertEqual(entry("long")?.meters, 15800)
        // One logged by hand was one of the runs, so it can't keep the other promise as well.
        plan([ask("easy", -1, meters: 5000), ask("long", -1, meters: 16000)])
        store.log("easy", on: today.adding(-1), .kept)
        store.keep([did(4, 28, 5000, day: -1)], today: today)
        XCTAssertNil(entry("long", -1))
    }

    func testAWorkoutDoneInHereIsntCountedTwice() throws {
        plan([ask("easy", meters: 5000), ask("long", meters: 5000)])
        var s = Session(workout: store.workout(for: store.commitment("easy")!, on: today)!, day: today, now: today.start.addingTimeInterval(4 * 3600))
        s.promiseID = "easy"; s.endedAt = s.startedAt.addingTimeInterval(1900)
        store.importSession(s); store.log("easy", on: today, .kept, source: "workout")
        store.keep([did(4.01, 30, 5000)], today: today)
        XCTAssertNil(entry("long")); XCTAssertEqual(entry("easy")?.source, "workout")
    }

    func testJustAfterMidnightIsStillThatDay() {
        plan([ask("run", meters: 5000)])
        // 1 in the morning on the calendar's next day.
        store.keep([did(22, 30, 5000)], today: today)
        XCTAssertEqual(entry("run")?.status, .kept)
    }

    func testATriathlonIsOnePromiseOrThree() {
        var race = did(4, 150, nil, "triathlon")
        race.parts = [did(4, 30, 1500, "swimming"), did(4.6, 70, 40000, "cycling"), did(5.8, 48, 10000)]
        plan([ask("swim", 0, "swimming", meters: 1500), ask("ride", 0, "cycling", meters: 40000), ask("run", meters: 10000), ask("race", 0, "triathlon")])
        store.keep([race], today: today)
        XCTAssertEqual(["swim", "ride", "run", "race"].map { entry($0)?.status }, [.kept, .kept, .kept, .kept])
        XCTAssertEqual(entry("swim")?.note, "1.5 km in 30:00, Apple Watch")
    }

    func testOrdinarySchedulesTakeTheSportFromTheirWorkout() {
        let run = Workout(id: "w", title: "Easy run", blocks: [Block(title: "Run", role: "main", exercises: [Exercise(name: "Run", sets: [WorkSet(meters: 5000)], sport: "running")])])
        func c(_ id: String, _ s: Schedule) -> Commitment { var c = Commitment(id: id, title: id, kind: "workout", phases: [.init(from: today.adding(-10), schedule: s)]); c.workoutID = "w"; return c }
        plan([], weekly: [c("free", .timesPerWeek(3))], workouts: [run])
        store.keep([did(4, 30, 3000), did(4, 30, 5000, day: -1)], today: today)
        XCTAssertEqual(entry("free")!.credit, 0.6, accuracy: 0.001); XCTAssertEqual(entry("free", -1)?.status, .kept)
        plan([], weekly: [c("fixed", .weekdays([today.adding(1).weekday]))], workouts: [run])
        store.keep([did(4, 30, 5000)], today: today)
        XCTAssertNil(entry("fixed"), "it wasn't due that day")
    }

    func testPace() {
        XCTAssertEqual(Pace.text("running", meters: 10000, seconds: 3240, home: .km), "5:24 /km"); XCTAssertEqual(Pace.text("walking", meters: 1609.344, seconds: 1200, home: .mi), "20:00 /mi")
        XCTAssertEqual(Pace.text("cycling", meters: 40000, seconds: 5000, home: .km), "28.8 km/h"); XCTAssertEqual(Pace.text("swimming", meters: 1500, seconds: 1680, home: .mi), "1:52 /100 m")
        XCTAssertEqual(Pace.text("swimming", meters: 914.4, seconds: 900, home: .mi, unit: .yd), "1:30 /100 yd")
        XCTAssertNil(Pace.text("running", meters: 1e-300, seconds: 7200, home: .km)); XCTAssertNil(Pace.text("running", meters: 5000, seconds: 1e300, home: .km))
        XCTAssertNil(Pace.text("rowing", meters: 2000, seconds: 480, home: .km)); XCTAssertNil(Pace.text("running", meters: nil, seconds: 1, home: .km)); XCTAssertNil(Pace.text(nil, meters: 1, seconds: 1, home: .km))
    }

    func testTheCoachReadsTheWholeWorkout() {
        var e = did(4, 65.5, 12080)
        e.heart = 148.4; e.topHeart = 171; e.climb = 84.2; e.laps = [.init(seconds: 330.2, meters: nil)]
        let j = HealthService.json(e, home: .km)
        XCTAssertEqual(j["sport"]?.string, "running"); XCTAssertEqual(j["pace"]?.string, "5:25 /km"); XCTAssertEqual(j["heart_average"]?.int, 148); XCTAssertEqual(j["lap_count"]?.int, 1); XCTAssertNil(j["parts"]); XCTAssertNil(j["saved_by_this_app"])
    }
}
