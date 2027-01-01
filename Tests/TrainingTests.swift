import XCTest
@testable import Coach

/// The general pieces: a road, days planned one by one, distances, other versions of an exercise, and how it felt.
@MainActor
final class TrainingTests: XCTestCase {
    var store: Store!, box: Toolbox!
    /// A Monday, so weeks are easy to count.
    private var now = Day("2027-01-04")!

    override func setUp() async throws {
        store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.distanceUnit = .km }
        now = Day("2027-01-04")!
        box = Toolbox(store: store, today: { [unowned self] in self.now })
    }

    @discardableResult
    private func ok(_ name: String, _ input: JSON, line: UInt = #line) async -> JSON {
        let r = await box.call(name, input)
        XCTAssertFalse(r.isError, r.outcome.result.string ?? r.outcome.result.text, line: line)
        return r.outcome.result
    }
    @discardableResult
    private func fails(_ name: String, _ input: JSON, _ saying: String = "", line: UInt = #line) async -> String {
        let before = store.plan, r = await box.call(name, input), said = r.outcome.result.string ?? r.outcome.result.text
        XCTAssertTrue(r.isError, "expected \(name) to fail", line: line)
        XCTAssertTrue(saying.isEmpty || said.contains(saying), said, line: line)
        XCTAssertEqual(store.plan, before, "a call that fails changes nothing", line: line)
        return said
    }
    private func d(_ n: Int) -> JSON { .string(now.adding(n).key) }
    private func day(_ n: Int) -> Day { now.adding(n) }

    /// Running planned day by day, and lifting twice a week.
    private func runner() async {
        await ok("set_plan", ["title": "Marathon", "summary": "Run more", "promises": [
            ["id": "run", "title": "Run", "kind": "workout", "schedule": ["type": "planned"]],
            ["id": "lift", "title": "Lift", "kind": "workout", "workout_id": "gym", "schedule": ["type": "weekdays", "weekdays": [2, 5]]],
        ], "workouts": [["id": "gym", "title": "Gym", "minutes": 40, "blocks": [["title": "Main", "role": "main", "exercises": [["name": "Goblet squat", "sets": [["count": 3, "reps": 8]]]]]]]]])
    }
    private func plan(_ n: Int, _ title: String = "Easy run", meters: Double? = 8000, seconds: Int? = nil, sport: String? = "running", target: String? = nil) -> JSON {
        plan("run", n, title, meters: meters, seconds: seconds, sport: sport, target: target)
    }
    private func plan(_ promise: String, _ n: Int, _ title: String = "Easy run", meters: Double? = 8000, seconds: Int? = nil, sport: String? = "running", target: String? = nil) -> JSON {
        .obj(["promise_id": .string(promise), "day": d(n), "title": .string(title), "sport": sport.map(JSON.string), "meters": meters.map { .num($0) }, "seconds": seconds.map { .num($0) }, "target": target.map(JSON.string)])
    }
    /// Days from now on which running is due.
    private func due(_ days: ClosedRange<Int>) -> [Int] {
        guard let run = store.commitment("run") else { return [] }
        return days.filter { !store.engine(today: now).occurrences(of: run, in: day($0)...day($0)).isEmpty }
    }
    private func outcomes(_ to: Int) -> [String] { store.engine(today: now).occurrences(in: day(-60)...day(to)).map { "\($0.commitmentID) \($0.day.key) \(Snapshot.word($0.outcome))" }.sorted() }

    /// The plan as it reads back from disk, where times are kept to the millisecond.
    private func saved() throws -> Plan { try JSON.decoder.decode(Plan.self, from: JSON.encoder.encode(try XCTUnwrap(store.plan))) }

    // MARK: Road

    func testARoadIsKeptInPartsAndRefusesNonsense() async {
        await runner()
        await ok("set_road", ["events": [["title": "Race", "day": d(100)], ["title": "Tune-up", "day": d(50)]], "stretches": [["title": "Build", "from": d(28), "to": d(69)], ["title": "Base", "from": d(0), "to": d(27)]]])
        XCTAssertEqual(store.plan?.road?.events.map(\.title), ["Tune-up", "Race"])
        XCTAssertEqual(store.plan?.road?.stretches.map(\.title), ["Base", "Build"])
        XCTAssertEqual(store.plan?.road?.stretch(on: day(10))?.week(on: day(10)), 2)
        XCTAssertEqual(store.plan?.road?.stretches[1].weeks, 6)
        await ok("set_road", ["events": [["title": "Race", "day": d(101)]]])
        XCTAssertEqual(store.plan?.road?.stretches.count, 2, "what's left out stays")
        await fails("set_road", ["stretches": [["title": "Base", "from": d(0), "to": d(27)], ["title": "Build", "from": d(27), "to": d(60)]]], "overlap")
        await fails("set_road", ["stretches": [["title": "Base", "from": d(9), "to": d(2)]]], "ends before")
        await fails("set_road", ["events": [["title": .string(String(repeating: "a", count: 29)), "day": d(3)]]], "room for 28")
        await fails("set_road", [:])
        await ok("set_road", ["events": [], "stretches": []])
        XCTAssertNil(store.plan?.road)
    }

    // MARK: Planned days

    func testAPromiseIsDueExactlyOnItsPlannedDays() async throws {
        await runner()
        XCTAssertEqual(due(0...30), [])
        await ok("plan_sessions", ["sessions": [plan(1), plan(3), plan(5, "Long run", meters: 16000, target: "easy")]])
        XCTAssertEqual(due(0...30), [1, 3, 5])
        XCTAssertEqual(store.plan?.planned("run", on: day(5))?.outline, "16 km, easy")
        // Moved by its id, everything else about it stays.
        let id = store.plan!.planned("run", on: day(5))!.id
        await ok("plan_sessions", ["sessions": [["id": .string(id), "day": d(6)]]])
        XCTAssertEqual(due(0...30), [1, 3, 6])
        XCTAssertEqual(store.plan?.planned("run", on: day(6))?.title, "Long run")
        await ok("plan_sessions", ["sessions": [["id": .string(id), "seconds": 5400, "target": ""]]])
        XCTAssertEqual(store.plan?.planned("run", on: day(6))?.outline, "1 h 30", "a new amount takes the old one's place, and empty text clears")
        await ok("plan_sessions", ["remove_ids": [.string(id)]])
        XCTAssertEqual(due(0...30), [1, 3])
        // It's all on disk, days with nothing planned included.
        await ok("plan_sessions", ["remove_ids": .array(store.plan!.sessions!.map { .string($0.id) })])
        XCTAssertNil(store.plan?.sessions)
        let again = Store(records: store.records)
        XCTAssertEqual(again.plan, try saved()); XCTAssertNil(again.readProblem)
    }

    func testPlanningRefusesWhatCantBe() async {
        await runner()
        await ok("plan_sessions", ["sessions": [plan(0), plan(2)]])
        await fails("plan_sessions", ["sessions": [plan(-1)]], "is over")
        await fails("plan_sessions", ["sessions": [plan(4), plan(4, "Track")]], "same promise")
        await fails("plan_sessions", ["sessions": [plan(5), plan(2, "Track")]], "same promise")
        await fails("plan_sessions", ["sessions": [plan("lift", 4)]], "isn't planned day by day")
        await fails("plan_sessions", ["sessions": [plan(4, sport: "joggling")]], "joggling")
        await fails("plan_sessions", ["sessions": [["promise_id": "run", "day": d(4)]]], "title")
        await fails("plan_sessions", ["sessions": [["id": "nope", "title": "X"]]], "No planned session")
        await fails("plan_sessions", ["sessions": [["promise_id": "run", "day": d(4), "title": "X", "workout_id": "nope"]]], "nope")
        await fails("save_promise", ["promise": ["title": "X", "kind": "habit", "schedule": ["type": "dates", "dates": []]]], "at least one day")
        // Once today is settled, it stays as it was.
        store.log("run", on: now, .kept)
        await fails("plan_sessions", ["remove_ids": [.string(store.plan!.planned("run", on: now)!.id)]], "settled")
        await fails("plan_sessions", ["sessions": [["id": .string(store.plan!.planned("run", on: now)!.id), "day": d(3)]]], "settled")
    }

    func testChangingWhatsAheadNeverTouchesThePast() async throws {
        await runner()
        await ok("plan_sessions", ["sessions": [plan(0), plan(1), plan(2), plan(4), plan(8), plan(10)]])
        let first = store.planVersions.count
        store.log("run", on: day(0), .kept); store.log("run", on: day(1), .missed)
        now = day(3)
        let before = outcomes(-1)
        XCTAssertEqual(before.filter { $0.hasPrefix("run") }.count, 3)
        // Day by day, a lot of changes.
        for n in 0..<5 {
            var one = plan(n * 2, meters: Double(5000 + n * 1000))
            if let there = store.plan?.planned("run", on: day(n * 2)) { one = ["id": .string(there.id), "meters": 4000] }
            await ok("plan_sessions", ["sessions": [one]])
            XCTAssertEqual(outcomes(-1), before)
        }
        await ok("save_promise", ["promise": ["id": "run", "title": "Running", "kind": "workout", "schedule": ["type": "planned"]]])
        XCTAssertEqual(due(0...20), Set((store.plan?.sessions ?? []).filter { $0.day >= now }.map { now.days(until: $0.day) }).sorted(), "saved again, it keeps its days")
        XCTAssertEqual(outcomes(-1), before)
        // Going back to an earlier plan brings back what was ahead, and leaves what's been.
        let old = store.planVersions[first + 1]
        try store.restorePlan(old.id, today: now)
        XCTAssertEqual(outcomes(-1), before)
        XCTAssertEqual((store.plan?.sessions ?? []).filter { $0.day < now }.count, 3)
        XCTAssertEqual(Set(due(0...20)), Set((old.plan.sessions ?? []).filter { $0.day >= now }.map { now.days(until: $0.day) }))
        // A new plan that leaves it out ends it. Its past is still there.
        await ok("set_plan", ["title": "Less", "summary": "Just lift", "promises": [["id": "lift", "title": "Lift", "kind": "workout", "schedule": ["type": "weekdays", "weekdays": [2, 5]]]]])
        XCTAssertEqual(outcomes(-1), before)
        XCTAssertEqual(due(0...30), [])
        XCTAssertFalse((store.plan?.sessions ?? []).contains { $0.day >= now })
    }

    func testAPauseSkipsWhatsInItAndSaysSo() async {
        await runner()
        await ok("plan_sessions", ["sessions": [plan(1), plan(4), plan(6), plan(9)]])
        let r = await ok("pause_promises", ["promise_ids": ["run"], "from": d(3), "resume_on": d(8)])
        XCTAssertEqual(r["sessions_skipped"]?.array?.compactMap { $0["day"]?.string }, [day(4).key, day(6).key])
        XCTAssertEqual(due(0...20), [1, 9])
        // Moving things while it's paused leaves the pause alone.
        let s = await ok("plan_sessions", ["sessions": [plan(5), plan(11)]])
        XCTAssertEqual(s["skipped_by_a_pause"]?.array?.count, 1)
        XCTAssertEqual(due(0...20), [1, 9, 11])
        await ok("resume_promises", ["promise_ids": ["run"]])
        XCTAssertEqual(due(0...20), [1, 4, 5, 6, 9, 11])
        now = day(5)
        await ok("pause_promises", ["promise_ids": ["run"], "resume_on": d(3)])
        await ok("plan_sessions", ["sessions": [plan(7)]])
        XCTAssertEqual(due(-5...20), [-4, -1, 4, 6, 7])
    }

    func testAnOutlineIsAWorkoutAndFinishingItKeepsThatPromise() async throws {
        // Real time here: starting a workout is always now.
        now = .today
        await ok("set_plan", ["title": "Tri", "summary": "Three sports", "promises": [
            ["id": "swim", "title": "Swim", "kind": "workout", "schedule": ["type": "planned"]], ["id": "ride", "title": "Ride", "kind": "workout", "schedule": ["type": "planned"]],
            ["id": "tidy", "title": "Pack the bag", "kind": "habit", "schedule": ["type": "planned"]],
        ]])
        await ok("plan_sessions", ["sessions": [plan("swim", 0, "Swim", meters: 2000, sport: "swimming"), plan("ride", 0, "Endurance ride", meters: 40000, sport: "cycling", target: "zone 2"), ["promise_id": "tidy", "day": d(0), "title": "Pack the bag"]]])
        let w = try XCTUnwrap(store.workout(for: store.commitment("ride")!))
        XCTAssertEqual(w, store.workout(for: store.commitment("ride")!), "the same each time it's asked for")
        XCTAssertEqual(w.exercises.map(\.name), ["Cycling"]); XCTAssertEqual(w.exercises[0].sets[0].summary, "40 km, zone 2")
        XCTAssertNil(store.workout(for: store.commitment("tidy")!), "nothing to start, just something to tick off")
        await ok("start_workout", ["session_id": .string(store.plan!.planned("ride", on: now)!.id)])
        XCTAssertTrue(store.isRunning(store.commitment("ride")!)); XCTAssertFalse(store.isRunning(store.commitment("swim")!))
        // 30 of 40 km is three quarters, and says so.
        await ok("mark_set", ["status": "done", "meters": 30000, "seconds": 4000])
        try store.finishSession()
        XCTAssertNil(store.entry("swim", on: now))
        let e = try XCTUnwrap(store.entry("ride", on: now))
        XCTAssertEqual(e.status, .partial); XCTAssertEqual(e.credit, 0.75, accuracy: 0.001); XCTAssertEqual(e.meters, 30000); XCTAssertEqual(e.seconds, 4000)
        // "Not sure" is never less.
        try store.startWorkout(store.workout(for: store.commitment("swim")!)!)
        await ok("mark_set", ["status": "done", "seconds": 1500, "distance_unknown": true])
        try store.finishSession()
        XCTAssertEqual(store.entry("swim", on: now)?.status, .kept); XCTAssertNil(store.entry("swim", on: now)?.meters)
        XCTAssertEqual(store.sessions.last?.steps[0].set.summary, "25 min")
    }

    func testNineTenthsIsTheWholeThing() {
        let s = PlannedSession(promiseID: "r", day: now, title: "Run", meters: 10000, seconds: 3000)
        for (m, status) in [(9000.0, LogEntry.Status.kept), (12000, .kept), (8999, .partial), (0, .missed)] { XCTAssertEqual(PlannedSession.credit(s.fraction(meters: m, seconds: 10)).status, status) }
        XCTAssertEqual(PlannedSession.credit(s.fraction(meters: 6000, seconds: nil)).fraction!, 0.6, accuracy: 0.0001)
        XCTAssertEqual(PlannedSession.credit(nil).status, .kept)
        XCTAssertEqual(PlannedSession.credit(PlannedSession(promiseID: "r", day: now, title: "Yoga", seconds: 1800).fraction(meters: nil, seconds: 900)).fraction, 0.5)
    }

    // MARK: Sets

    func testHowSetsRead() {
        XCTAssertEqual(WorkSet(reps: 8).summary, "8 reps")
        XCTAssertEqual(WorkSet(reps: 10, weight: 20, side: "left").summary, "10 × 20 kg left")
        XCTAssertEqual(WorkSet(seconds: 45).summary, "45\u{A0}s")
        XCTAssertEqual(WorkSet(meters: 400).summary, "400 m")
        XCTAssertEqual(WorkSet(label: "AMRAP").summary, "AMRAP")
        XCTAssertEqual(WorkSet(reps: 8, label: "tempo 3-1-1").summary, "8 reps, tempo 3-1-1")
        XCTAssertEqual(WorkSet(reps: 12, load: "red band").summary, "12 reps, red band")
        XCTAssertEqual(WorkSet(seconds: 1500, meters: 5000, label: "zone 2").summary, "5 km, 25 min, zone 2")
        XCTAssertEqual(WorkSet(meters: 42164.8, distanceUnit: .mi).summary, "26.2 mi")
        XCTAssertEqual(WorkSet(meters: 91.44, distanceUnit: .yd).summary, "100 yd")
        XCTAssertEqual([45, 90, 125, 3540, 3600, 5400, 5405].map(Fmt.duration), ["45\u{A0}s", "1:30", "2:05", "59 min", "1 h", "1 h 30", "1:30:05"])
        XCTAssertEqual([5, 60, 62, 121, 166].map(Fmt.minutes), ["5 min", "1 h", "1 h 02", "2 h 01", "2 h 46"])
        XCTAssertEqual([59, 600, 5400].map(Fmt.clock), ["0:59", "10:00", "1:30:00"])
        // A percentage moves by points, a weight by what it's measured in.
        XCTAssertEqual(Fmt.change(0.9, "%"), "0.9\u{A0}points"); XCTAssertEqual(Fmt.change(1, "%"), "1\u{A0}point"); XCTAssertEqual(Fmt.change(2.5, "kg"), "2.5 kg")
        XCTAssertEqual([Fmt.precise(0.875), Fmt.precise(0.88), Fmt.precise(0.9996)], ["87.5%", "88%", "99.9%"])
        // The big number leaves its seconds out when there are none.
        func parts(_ s: Int) -> [String] { WorkSet(seconds: s).timeParts.map { [$0.0, $0.1] } ?? [] }
        XCTAssertEqual([5400, 5405, 1500, 208, 40].map(parts), [["1:30", "hours"], ["1:30:05", "hours"], ["25", "min"], ["3:28", "min"], ["40", "seconds"]])
    }

    /// "Next: …" and the alert after a rest: the name, then what it doesn't say already.
    func testASetAfterItsName() {
        XCTAssertEqual(WorkSet(reps: 8, weight: 20).named("Goblet squat"), "Goblet squat, 8 × 20 kg")
        XCTAssertEqual(WorkSet(seconds: 208, meters: 800, label: "4:20 /km").named("800 m repeats"), "800 m repeats, 4:20 /km")
        XCTAssertEqual(WorkSet(seconds: 208, meters: 800).named("800 m repeats"), "800 m repeats, 3:28")
        XCTAssertEqual(WorkSet(meters: 800).named("800 m repeats"), "800 m repeats")
        XCTAssertEqual(WorkSet(seconds: 1500, meters: 5000, label: "zone 2").named("Easy run"), "Easy run, 5 km, 25 min, zone 2")
        XCTAssertEqual(WorkSet(seconds: 40).named("Plank"), "Plank, 40\u{A0}s")
    }

    /// Marked afterwards, a run took as long as they say, not as long as marking it.
    func testTheEndOfAWorkoutSaysWhatWasLogged() {
        let one = { (sets: [WorkSet]) in Session(workout: Workout(title: "Run", blocks: [.init(title: "Main", role: "main", exercises: [Exercise(name: "Long run", sets: sets, sport: "running")])])) }
        var s = one([WorkSet(meters: 26000)])
        XCTAssertNil(s.distance)
        _ = s.mark(s.current!.id, .done); s.setEffort(s.steps[0].id, meters: 26000, seconds: 2485)
        XCTAssertEqual(s.distance, "26\u{A0}km in 41:25"); XCTAssertEqual(s.minutes, 41)
        s = one([WorkSet(meters: 800), WorkSet(meters: 800)])
        let first = s.current!.id
        _ = s.mark(first, .done); s.setEffort(first, meters: 800, seconds: 200)
        XCTAssertNil(s.distance); XCTAssertEqual(s.minutes, 3)
    }
    /// On the Lock Screen a long name may be cut. How much of it may not, and never breaks in two.
    func testTheLoadAfterARestStaysWhole() {
        let w = Workout(title: "Legs", blocks: [.init(title: "Main", role: "main", exercises: [Exercise(name: "Goblet squat", sets: [WorkSet(reps: 8, weight: 20), WorkSet(reps: 8, weight: 20)])])])
        var s = Session(workout: w)
        _ = s.mark(s.current!.id, .done); s.startRest(seconds: 60)
        let parts = LiveActivityController.state(s).nextParts
        XCTAssertEqual(parts?.name, "Goblet squat"); XCTAssertEqual(parts?.amount, "8\u{A0}×\u{A0}20\u{A0}kg")
    }

    /// A label that only repeats the reps takes the room the load needs.
    func testALabelDoesntRepeatTheReps() {
        XCTAssertEqual(WorkSet(reps: 8, weight: 20, label: "Aim for 8").summary, WorkSet(reps: 8, weight: 20).summary)
        XCTAssertTrue(WorkSet(reps: 6, weight: 20, label: "Aim for 8").summary.hasSuffix("Aim for 8"))
        XCTAssertTrue(WorkSet(reps: 8, weight: 20, label: "Aim for 8 to 10").summary.hasSuffix("Aim for 8 to 10"))
    }

    /// The Lock Screen and the island don't count to one, and show who's moving when the block has a single piece.
    func testOneSetOutsideTheApp() async {
        func state(_ e: Exercise, more: [Exercise] = []) async -> SessionActivityAttributes.ContentState {
            await LiveActivityController.state(Session(workout: Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [e] + more)])))
        }
        let hold = await state(Exercise(name: "Plank", sets: [WorkSet(seconds: 40)]))
        XCTAssertEqual([hold.position, hold.target, hold.figure], ["Hold for 40\u{A0}s", "", "plank"])
        let run = await state(Exercise(name: "Easy run", sets: [WorkSet(seconds: 1500, meters: 5000)], sport: "running"))
        XCTAssertEqual([run.position, run.figure], ["", "running"])
        let two = await state(Exercise(name: "Plank", sets: [WorkSet(seconds: 40), WorkSet(seconds: 40)]))
        XCTAssertEqual([two.position, two.target, two.figure], ["Set 1 of 2", "40\u{A0}s", nil])
        let first = await state(Exercise(name: "Plank", sets: [WorkSet(seconds: 40)]), more: [Exercise(name: "Goblet squat", sets: [WorkSet(reps: 8)])])
        XCTAssertNil(first.figure, "a block of two pieces says enough by itself")
    }

    func testOnlyDaysThatWerePlannedCanBeChanged() async throws {
        now = .today
        await runner()
        await ok("plan_sessions", ["sessions": [plan(1), plan(3)]])
        XCTAssertFalse(store.isChanged(day(1)), "planned for the first time")
        // Once that's the plan they know, moving a day is a change.
        let known = try XCTUnwrap(store.plan)
        store = Store(records: try RecordStore(name: nil)); store.changePlan(reason: "First") { $0 = known }
        box = Toolbox(store: store, today: { [unowned self] in self.now })
        await ok("plan_sessions", ["sessions": [["id": .string(store.plan!.planned("run", on: day(3))!.id), "day": d(4)]]])
        XCTAssertFalse(store.isChanged(day(1))); XCTAssertTrue(store.isChanged(day(3))); XCTAssertTrue(store.isChanged(day(4)))
    }

    func testDistancesFollowTheirUnitAndLapsStayInMeters() async {
        await runner()
        store.updateProfile { $0.distanceUnit = .mi }
        await ok("plan_sessions", ["sessions": [plan(1, meters: 16093.44), plan(2, meters: 400), plan(3, meters: 1200)]])
        XCTAssertEqual((1...3).map { store.plan?.planned("run", on: day($0))?.outline }, ["10 mi", "400 m", "1,200 m"])
        await ok("save_workout", ["workout": ["id": "track", "title": "Track", "blocks": [["title": "Main", "role": "main", "exercises": [["name": "Run", "sport": "running", "sets": [["count": 2, "meters": 3218.69], ["meters": 100, "distance_unit": "yd"]]]]]]]])
        XCTAssertEqual(store.workout("track")?.exercises[0].sets.map(\.headline), ["2 mi", "2 mi", "109.4 yd"])
        XCTAssertEqual(DistanceUnit.usual("US"), .mi); XCTAssertEqual(DistanceUnit.usual("GB"), .mi); XCTAssertEqual(DistanceUnit.usual("DE"), .km); XCTAssertEqual(DistanceUnit.usual(nil), .km)
    }

    func testCountingUpSurvivesAnything() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var s = Session(workout: PlannedSession(promiseID: "r", day: now, title: "Run", sport: "running", meters: 5000).outlineWorkout!, day: now, now: start)
        s.startCount(now: start)
        // Saved and opened again an hour later.
        s = try JSON.decoder.decode(Session.self, from: JSON.encoder.encode(s))
        XCTAssertNil(s.settle(now: start.addingTimeInterval(3600)), "it never runs out")
        s.pauseTimer(now: start.addingTimeInterval(600)); s.pauseTimer(now: start.addingTimeInterval(700))
        XCTAssertEqual(s.timer!.elapsed(at: start.addingTimeInterval(5000)), 600, accuracy: 0.01)
        s.resumeTimer(now: start.addingTimeInterval(1000))
        s.stopCount(now: start.addingTimeInterval(1900))
        XCTAssertEqual(s.steps[0].set.actualSeconds, 1500); XCTAssertNil(s.timer); XCTAssertTrue(s.isComplete)
        XCTAssertEqual(s.effort.meters, 5000, "the plan's distance until they say otherwise")
    }

    // MARK: Versions

    private var gentle: Workout {
        func e(_ name: String, _ n: Int, _ reps: Int, load: String? = nil) -> Exercise { Exercise(name: name, sets: (0..<n).map { _ in WorkSet(reps: reps, load: load, rest: 30) }) }
        var press = e("Band chest press", 3, 12, load: "red band")
        press.options = [.init(id: "easy", label: "Easier", when: "For days the shoulder is sore.", exercise: e("Wall push-up", 3, 8)), .init(id: "chair", label: "With a chair", exercise: e("Seated band press", 2, 10, load: "yellow band"))]
        return Workout(title: "Gentle", blocks: [Block(title: "Main", role: "main", alternate: true, exercises: [press, e("Seated row", 3, 12, load: "red band")])])
    }

    func testSwitchingVersionsKeepsWhatsDone() throws {
        var s = Session(workout: gentle, day: now)
        let cloth = s.blocks[0].exercises[0].cloth
        XCTAssertFalse(s.use("nope", for: s.current!.exercise.id)); XCTAssertFalse(s.use(ExerciseOption.planned, for: s.current!.exercise.id), "already on it")
        s.mark(s.current!.id, .done, reps: 11)   // press 1
        s.mark(s.current!.id, .done)             // row 1
        XCTAssertTrue(s.use("easy", for: s.current!.exercise.id))
        XCTAssertEqual(s.current?.exercise.name, "Wall push-up")
        XCTAssertEqual(s.steps.map(\.exercise.name), ["Band chest press", "Seated row", "Wall push-up", "Seated row", "Wall push-up", "Seated row"], "they take turns as one exercise")
        XCTAssertEqual(s.steps[0].set.actualReps, 11)
        XCTAssertEqual(s.current?.exercise.cloth, cloth)
        XCTAssertEqual(s.current?.exercise.options?.map(\.label), ["As planned", "Easier", "With a chair"])
        XCTAssertEqual(s.current?.exercise.others.map(\.label), ["As planned", "With a chair"])
        // Each version keeps the numbers they gave it.
        s.adjust(s.current!.id, reps: 5)
        XCTAssertTrue(s.use("chair", for: s.current!.exercise.id))
        XCTAssertEqual(s.steps.filter { $0.exercise.name == "Seated band press" }.count, 1, "one of its two is taken by the set that's done")
        XCTAssertTrue(s.use("easy", for: s.current!.exercise.id))
        XCTAssertEqual(s.shown(s.current!).actualReps, 5)
        s.mark(s.current!.id, .done); s.mark(s.current!.id, .done)
        XCTAssertTrue(s.use(ExerciseOption.planned, for: s.current!.exercise.id))
        XCTAssertEqual(s.current?.exercise.name, "Band chest press"); XCTAssertEqual(s.totalCount, 6); XCTAssertEqual(s.current?.set.load, "red band")
        s = try JSON.decoder.decode(Session.self, from: JSON.encoder.encode(s))
        while let c = s.current { s.mark(c.id, .done) }
        XCTAssertEqual(s.credit, .kept)
        XCTAssertEqual(Set(s.steps.map(\.id)).count, 6)
        XCTAssertNil(Session(workout: gentle).blocks[0].exercises[0].using, "the next workout starts as planned")
    }

    func testTheCoachSeesAndSwitchesVersions() async throws {
        now = .today
        var sending = JSON.encoding(gentle).stripped
        sending["id"] = "gentle"
        await ok("start_workout", ["workout": sending])
        let press = try XCTUnwrap(store.activeSession?.current).exercise, sent = Snapshot(store: store).brief
        XCTAssertTrue(sent.contains("With a chair")); XCTAssertFalse(sent.contains("yellow band"), "options go along by name only")
        await ok("edit_workout", ["target": "live", "summary": "Switched", "edits": [["op": "use_option", "exercise_id": .string(press.id), "option_id": .string(try XCTUnwrap(press.options?.last).id)]]])
        XCTAssertEqual(store.activeSession?.current?.exercise.name, "Seated band press")
        await fails("edit_workout", ["target": "live", "summary": "Switched", "edits": [["op": "use_option", "exercise_id": "x", "option_id": "y"]]], "can't switch")
        // An easier version is the whole promise.
        while let c = store.activeSession?.current { try store.updateSession { _ = $0.mark(c.id, .done) } }
        XCTAssertEqual(try store.finishSession().credit, .kept)
    }

    // MARK: How it felt

    func testHowItFeltIsKeptWhereItBelongs() async throws {
        now = .today
        await fails("log_felt", ["what": "pain"], "no workout")
        var w = gentle; w.ask = [.init(text: "How was the energy?", what: "energy", options: ["Low", "Fine"])]
        try store.startWorkout(w)
        XCTAssertEqual(store.activeSession?.ask, w.ask)
        let set = try XCTUnwrap(store.activeSession?.current).id
        try store.updateSession { s in _ = s.mark(set, .done); s.feel(Felt(what: "pain", place: "left knee", score: 6), set: set); s.feel(Felt(what: "Pain", place: "Left knee", score: 3), set: set) }
        XCTAssertEqual(store.activeSession?.step(set)?.set.felt?.map(\.score), [3], "a second answer takes the first one's place")
        let s = try store.finishSession()
        await ok("log_felt", ["what": "effort", "score": 7, "note": "Harder than last week"])
        XCTAssertEqual(store.session(s.id)?.felt?.first?.by, "coach")
        await fails("log_felt", ["what": "effort", "set_id": "nope", "session_id": .string(s.id)])
        let history = Snapshot(store: store).read(["workout_history"], days: 7).text
        XCTAssertTrue(history.contains("left knee") || history.contains("Left knee")); XCTAssertTrue(history.contains("Harder than last week"))
        XCTAssertEqual(Store(records: store.records).session(s.id)?.felt?.count, 1)
    }

    // MARK: What the coach sees

    func testTheSnapshotLooksAhead() async {
        await runner()
        await ok("set_road", ["events": [["title": "Riverside Marathon", "day": d(53)]], "stretches": [["title": "Build", "from": d(-21), "to": d(27)]]])
        await ok("plan_sessions", ["sessions": [plan(1), plan(5, "Long run", meters: 26000, target: "zone 2"), plan(9)]])
        let b = Snapshot(store: store, today: now).brief
        XCTAssertTrue(b.contains("week 4 of 7"), b); XCTAssertTrue(b.contains("Riverside Marathon") && b.contains("in 53 days"), b)
        XCTAssertTrue(b.contains("Long run, 26 km, zone 2"), b); XCTAssertFalse(b.contains(day(9).key + " Easy run"), b)
        XCTAssertTrue(b.contains("planned only until \(day(9).key)"), b)
        await ok("plan_sessions", ["sessions": [plan(20)]])
        XCTAssertFalse(Snapshot(store: store, today: now).brief.contains("planned only until"))
        XCTAssertFalse(Snapshot(store: store, today: now).read(["plan"], days: 7).text.contains("Long run"), "months of sessions stay out of the plan")
    }

    func testTheCalendarTellsWhatCameOfIt() async throws {
        await runner()
        await ok("set_road", ["stretches": [["title": "Base", "from": d(0), "to": d(20)]]])
        await ok("plan_sessions", ["sessions": [plan(0, meters: nil, seconds: 3600), plan(1, meters: nil, seconds: 1800), plan(2, meters: nil, seconds: 1200), plan(8, meters: nil, seconds: 3000)]])
        store.log("run", on: day(0), .kept, seconds: 3900, meters: 10000); store.log("run", on: day(1), .missed)
        now = day(3)
        let c = try XCTUnwrap(Snapshot(store: store, today: now).read(["calendar"], days: 10)["calendar"])
        XCTAssertEqual(c["sessions"]?.array?.compactMap { $0["outcome"]?.string }, ["kept", "missed", "never logged", "still open"])
        XCTAssertEqual(c["sessions"]?.array?.first?["done_meters"]?.double, 10000)
        XCTAssertEqual(c["weeks_are_in"]?.string, "minutes")
        let run = try XCTUnwrap(c["weeks"]?.array?.first { $0["from"]?.string.map { $0 <= day(-3).key } == true && $0["training"]?.array?.isEmpty == false }?["training"]?.array?.first)
        XCTAssertEqual(run["done"]?.double, 65); XCTAssertEqual(run["planned"]?.double, 110)
    }

    // MARK: Weeks

    func testWeeksTellDoneMissedAndUnloggedApart() async throws {
        await runner()
        await ok("set_road", ["events": [["title": "Race", "day": d(20)]], "stretches": [["title": "Base", "from": d(0), "to": d(13)]]])
        await ok("plan_sessions", ["sessions": [plan(0, meters: nil, seconds: 3600), plan(1, meters: nil, seconds: 1800), plan(2, meters: nil, seconds: 1200), plan(3, meters: nil, seconds: 600), plan(6, meters: nil, seconds: 7200)]])
        store.log("run", on: day(0), .kept, seconds: 4000); store.log("run", on: day(1), .missed); store.log("run", on: day(3), .excused)
        store.log("lift", on: day(1), .partial, fraction: 0.5)
        now = day(4)
        let r = RoadWeeks(store, today: now, firstWeekday: 2)
        XCTAssertEqual(r.measure, .time); XCTAssertEqual(r.weeks.count, 3); XCTAssertEqual(r.now, 0)
        let run = r.weeks[0].parts[0], lift = r.weeks[0].parts[1]
        XCTAssertEqual([run.planned, run.done, run.missed, run.unlogged, run.open], [3600 + 1800 + 1200 + 7200, 4000, 1800, 1200, 7200], "the excused one is in none of it")
        XCTAssertEqual([lift.planned, lift.done, lift.missed, lift.unlogged, lift.open], [4800, 1200, 1200, 0, 2400], "an ordinary schedule counts by its workout's minutes")
        XCTAssertEqual(r.weeks.map { $0.stretch?.title }, ["Base", "Base", nil]); XCTAssertEqual(r.weeks.map(\.number), [1, 2, nil]); XCTAssertEqual(r.weeks[2].events.map(\.title), ["Race"])
        XCTAssertEqual(r.tallest, r.weeks[0].total)
        // Where weeks start on Sunday, the same days fall in other weeks and nothing is lost.
        let sunday = RoadWeeks(store, today: now, firstWeekday: 1)
        XCTAssertEqual(sunday.weeks[0].start, day(-5)); XCTAssertEqual(sunday.weeks.count, 4)
        XCTAssertEqual(sunday.weeks.flatMap(\.parts).filter { $0.id == "run" }.reduce(0) { $0 + $1.planned }, run.planned)
    }

    func testDistancesTakeTheirPaceAndNoTimeAtAllCountsSessions() async throws {
        await runner()
        await ok("set_road", ["events": [["title": "Race", "day": d(9)]]])
        await ok("plan_sessions", ["sessions": [plan(0), plan(5, meters: 10000)]])
        var r = RoadWeeks(store, today: now, firstWeekday: 2)
        XCTAssertEqual(r.measure, .sessions, "nobody knows how long 8 km takes them yet")
        XCTAssertEqual(r.weeks[0].parts.map(\.planned), [2, 2])
        store.log("run", on: now, .kept, seconds: 2400, meters: 8000)
        r = RoadWeeks(store, today: now, firstWeekday: 2)
        XCTAssertEqual(r.measure, .time)
        XCTAssertEqual(r.weeks[0].parts[0].open, 3000, accuracy: 0.01); XCTAssertTrue(r.weeks[0].parts[0].isAbout); XCTAssertFalse(r.weeks[0].parts[1].isAbout)
        // Any time a week still counts that many times.
        await ok("save_promise", ["promise": ["id": "lift", "title": "Lift", "kind": "workout", "workout_id": "gym", "schedule": ["type": "times_per_week", "times": 3]]])
        XCTAssertEqual(RoadWeeks(store, today: now, firstWeekday: 2).weeks[1].parts.first { $0.id == "lift" }?.planned, 7200)
    }

    // MARK: Whole plans

    /// The five kinds of training the pieces have to hold, through the same tools the coach uses.
    func testAnyKindOfTrainingFits() async throws {
        // A marathon: sixteen weeks, four runs each, a tune-up race on the way.
        await runner()
        await ok("set_road", ["events": [["title": "Tune-up half", "day": d(69)], ["title": "Riverside Marathon", "day": d(111)]],
                              "stretches": [["title": "Base", "from": d(0), "to": d(34)], ["title": "Build", "from": d(35), "to": d(90)], ["title": "Taper", "from": d(91), "to": d(111)]]])
        var weeks: [JSON] = []
        for w in 0..<16 {
            for n in [1, 3, 5] { weeks.append(plan(w * 7 + n, "Easy run", meters: 8000 + Double(w) * 500)) }
            weeks.append(plan(w * 7 + 6, "Long run", meters: 16000 + Double(w) * 1000, target: "zone 2"))
        }
        await ok("plan_sessions", ["sessions": .array(weeks)])
        XCTAssertEqual(store.plan?.sessions?.count, 64); XCTAssertEqual(due(0...111).count, 64)
        XCTAssertEqual(RoadWeeks(store, today: now, firstWeekday: 2).weeks.count, 16)
        XCTAssertEqual(Store(records: store.records).plan, try saved())
        // Changing it every day for months doesn't make what's saved grow out of hand.
        let size = try JSON.encoder.encode(store.plan).count
        for n in 1...60 {
            now = Day("2027-01-04")!.adding(n)
            if let there = store.plan?.planned("run", on: now) { await ok("plan_sessions", ["remove_ids": [.string(there.id)]]) } else { await ok("plan_sessions", ["sessions": [plan(0, "Moved \(n)", meters: 5000)]]) }
        }
        XCTAssertLessThan(try JSON.encoder.encode(store.plan).count, size * 2)

        // A brick is one workout with two sports. Pool intervals in yards. A yoga flow.
        await ok("save_workout", ["workout": ["id": "brick", "title": "Brick", "minutes": 90, "blocks": [["title": "Ride, then run", "role": "main", "exercises": [
            ["name": "Ride", "sport": "cycling", "sets": [["meters": 30000, "label": "zone 2"]]], ["name": "Run off the bike", "sport": "running", "sets": [["meters": 5000, "seconds": 1560]]]]]]]])
        await ok("save_workout", ["workout": ["id": "pool", "title": "Pool intervals", "blocks": [["title": "Main set", "role": "main", "exercises": [["name": "Freestyle", "sport": "swimming", "sets": [["count": 10, "meters": 91.44, "distance_unit": "yd", "seconds": 95, "rest": 20]]]]]]]])
        XCTAssertEqual(store.workout("pool")?.exercises[0].sets.map(\.summary).first, "100 yd, 1:35")
        await ok("save_workout", ["workout": ["id": "flow", "title": "Morning flow", "blocks": [["title": "Flow", "role": "main", "alternate": true, "exercises": [["name": "Downward dog", "sport": "yoga", "sets": [["count": 3, "seconds": 30]]], ["name": "Low lunge", "sport": "yoga", "sets": [["count": 3, "seconds": 30, "side": "each side"]]]]]]]])
        XCTAssertEqual(store.workout("flow")?.exercises.map(\.sport), ["yoga", "yoga"])
        // Gentle work with bands, a chair to hold on to, and a question about the knee.
        await ok("save_workout", ["workout": ["id": "bands", "title": "Light bands", "ask": [["text": "How was the energy?", "what": "energy", "options": ["Low", "Fine", "Good"]]], "blocks": [["title": "Legs", "role": "main", "exercises": [[
            "name": "Banded squat", "sets": [["count": 2, "reps": 10, "load": "light band"]], "ask": [["text": "How's the knee?", "what": "pain", "where": "left knee", "low": "no pain", "high": "worst it gets"]],
            "options": [["label": "With a chair", "when": "For days the knee is sore.", "exercise": ["name": "Sit to stand", "sets": [["count": 2, "reps": 8]]]]]]]]]]])
        let bands = try XCTUnwrap(store.workout("bands")?.exercises.first)
        XCTAssertEqual(bands.options?.first?.exercise.sets.count, 2); XCTAssertEqual(bands.ask?.first?.place, "left knee"); XCTAssertEqual(bands.sets[0].summary, "10 reps, light band")
        await fails("save_workout", ["workout": ["id": "x", "title": "X", "blocks": [["title": "M", "role": "main", "exercises": [["name": "Run", "sport": "runing", "sets": [["meters": 100]]]]]]]], "runing")
    }

    func testEverySportAppleHealthKnowsHasAName() {
        XCTAssertEqual(Set(Sport.names).count, Sport.names.count)
        for (n, h) in Sport.table where n != "physical therapy" { XCTAssertEqual(Sport.name(health: h), n) }
        for raw in Array(UInt(1)...84) where ![14, 15, 30, 81].contains(raw) { XCTAssertNotNil(Sport.name(health: raw), "\(raw)") }
        XCTAssertTrue(Sport.same("Physical therapy", "recovery")); XCTAssertFalse(Sport.same("running", "walking")); XCTAssertFalse(Sport.same("x", "y"))
    }

    func testPlansFromBeforeStillReadAndWriteTheSame() throws {
        let old = #"{"title":"Old","summary":"s","createdAt":"2026-12-01T10:00:00.000Z","commitments":[{"id":"a","title":"A","kind":"habit","phases":[{"from":"2026-12-01","schedule":{"type":"dates","dates":["2026-12-02"]}}]}],"workouts":[]}"#
        let p = try JSON.decoder.decode(Plan.self, from: Data(old.utf8)), new = try JSON.encoder.encode(p)
        XCTAssertNil(p.commitments[0].plannedFrom)
        let text = String(decoding: new, as: UTF8.self)
        for k in ["road", "sessions", "plannedFrom"] { XCTAssertFalse(text.contains(k), k) }
    }
}

private extension JSON {
    /// What the coach could have sent: no statuses or ids.
    var stripped: JSON {
        switch self {
        case .array(let a): .array(a.map(\.stripped))
        case .object(let m): .object(m.filter { !["status", "id"].contains($0.key) }.map { .init(key: $0.key, value: $0.value.stripped) })
        default: self
        }
    }
}
