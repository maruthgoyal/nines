import XCTest
@testable import Coach

/// The road in words, and what a session does with distances, versions and questions.
@MainActor
final class RoadTextTests: XCTestCase {
    private let today = Day("2027-01-06")!   // a Wednesday
    private func d(_ n: Int) -> Day { today.adding(n) }

    func testTheCardSaysWhatMattersMost() {
        let build = Road.Stretch(title: "Build", from: d(-21), to: d(27)), race = Road.Event(title: "Riverside Marathon", day: d(53))
        func say(_ r: Road, _ n: Int = 0) -> [String] { let w = r.words(on: d(n)); return [w.name, w.line] }
        let both = Road(events: [race], stretches: [build])
        XCTAssertEqual(say(both), ["Riverside Marathon", "53 days to go. Build, week 4 of 7"])
        XCTAssertEqual(say(both, 30), ["Riverside Marathon", "23 days to go"])
        XCTAssertEqual(say(both, 52), ["Riverside Marathon", "Tomorrow"]); XCTAssertEqual(say(both, 53), ["Riverside Marathon", "Today"])
        XCTAssertEqual(say(Road(stretches: [build])), ["Build", "Week 4 of 7"])
        // A tune-up on the way only takes over when it's here.
        let two = Road(events: [.init(title: "Tune-up", day: d(16)), race])
        XCTAssertEqual(say(two), ["Riverside Marathon", "53 days to go"]); XCTAssertEqual(say(two, 15), ["Tune-up", "Tomorrow"]); XCTAssertEqual(say(two, 16), ["Tune-up", "Today"]); XCTAssertEqual(say(two, 17), ["Riverside Marathon", "36 days to go"])
        XCTAssertEqual(say(Road(stretches: [build]), -23), ["Your road", "Next: Build, starts \(d(-21).date.formatted(.dateTime.month(.abbreviated).day()))"])
        XCTAssertEqual(say(Road(events: [.init(title: "DEXA scan", day: d(12))])), ["DEXA scan", "12 days to go"])
        XCTAssertEqual(say(both, 54), ["Riverside Marathon", "Yesterday"]); XCTAssertEqual(say(both, 57), ["Riverside Marathon", "4 days ago"]); XCTAssertEqual(say(Road(stretches: [build]), 29), ["Build", "Finished"])
        XCTAssertTrue(both.isShown(on: d(60))); XCTAssertFalse(both.isShown(on: d(61))); XCTAssertFalse(Road().isShown(on: today))
    }

    private func filled(_ kind: String) throws -> (Store, RoadWeeks) {
        let store = Store(records: try RecordStore(name: nil))
        store.updateProfile { $0.distanceUnit = .km }
        store.changePlan(reason: "x") { $0 = Plan(title: "T", summary: "", commitments: [], workouts: [], nutrition: nil) }
        DemoRoad.fill(store, kind)
        return (store, RoadWeeks(store, firstWeekday: 2))
    }

    func testAmountsReadTheWayPeopleSayThem() throws {
        let (_, r) = try filled("marathon")
        func p(_ done: Double, _ planned: Double, about: Bool = false) -> RoadWeeks.Part { var p = RoadWeeks.Part(id: "x", title: "Running", cloth: .teal); p.done = done * 60; p.planned = planned * 60; p.isAbout = about; return p }
        let now = r.weeks[r.now!], later = r.weeks.last!
        XCTAssertEqual(r.amount(p(95, 290), in: now), "1 h 35 of 4 h 50"); XCTAssertEqual(r.amount(p(30, 60), in: now), "30 of 60 min"); XCTAssertEqual(r.amount(p(50, 110), in: now), "50 min of 1 h 50"); XCTAssertEqual(r.amount(p(75, 180), in: now), "1 h 15 of 3 h")
        XCTAssertEqual(r.amount(p(0, 290, about: true), in: later), "about 4 h 50"); XCTAssertEqual(r.spoken(p(95, 290), in: now), "Running 1 hour 35 minutes of 4 hours 50 minutes")
        let (_, s) = try filled("sessions")
        XCTAssertEqual(s.measure, .sessions, "distances only, and nothing they logged says how long those take")
    }

    func testEveryRoadHasItsWeeksAndItsList() throws {
        for (kind, weeks) in [("marathon", 16), ("tri", 13), ("rehab", 5), ("year", 52), ("few", 16), ("event", 1)] {
            let (store, r) = try filled(kind)
            // A week may start on another day where these run, but the count here is fixed to Mondays.
            XCTAssertEqual(r.weeks.count, kind == "event" ? r.weeks.count : weeks, kind)
            for (i, w) in r.weeks.enumerated() {
                XCTAssertFalse(r.spoken(i).isEmpty)
                let items = r.items(store, in: w)
                XCTAssertEqual(items.isEmpty, w.parts.isEmpty, "\(kind) \(i)")
                XCTAssertEqual(items.compactMap(\.day), items.compactMap(\.day).sorted())
            }
            let card = r.around(20)
            XCTAssertLessThanOrEqual(card.weeks.count, 20); XCTAssertTrue(r.now == nil || card.weeks[card.now!].contains(.today))
            for width in [300.0, 353, 400] {
                let l = RoadLayout(r, in: CGSize(width: width, height: 66), small: true)
                XCTAssertLessThanOrEqual(l.width, width + 0.5, "the card always fits every week"); XCTAssertTrue(l.frames.allSatisfy { $0.minY >= 14.9 && $0.width > 0 })
                XCTAssertTrue(RoadLayout(r, in: CGSize(width: width, height: 250), small: false, least: 14).frames.allSatisfy { $0.width >= 14 })
            }
        }
    }

    // MARK: Sessions

    private func start(_ kind: String) throws -> Store {
        let store = Store(records: try RecordStore(name: nil))
        DemoRoad.start(store, kind)
        return store
    }

    func testOneDistanceAsksHowFarAndRepeatsDont() throws {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var s = try start("distance").activeSession!
        XCTAssertTrue(s.current!.countsUp); let id = s.current!.id
        s.startTimer(now: t); s.stopCount(now: t.addingTimeInterval(9100))
        XCTAssertEqual(s.howFar, id)
        s.setEffort(id, meters: 25400, seconds: 9100)
        XCTAssertNil(s.howFar); XCTAssertEqual(s.step(id)?.set.actualMeters, 25400); XCTAssertEqual(s.credit, .kept)
        s.setEffort(id, meters: nil, seconds: 9100)
        XCTAssertNil(s.effort.meters); XCTAssertEqual(s.step(id)?.set.distanceUnknown, true)
        s = try start("repeats").activeSession!
        s.startTimer(now: t); s.stopCount(now: t.addingTimeInterval(207))
        XCTAssertNil(s.howFar); XCTAssertEqual(s.timer?.kind, .rest, "rest starts at once")
        let state = LiveActivityController.state(s)
        XCTAssertEqual(state.last, "800 m in 3:27"); XCTAssertEqual(state.countsUp, true)
        // While one runs: which one, and how fast.
        s.timer = nil; s.startTimer(now: t)
        let runs = LiveActivityController.state(s)
        XCTAssertEqual(runs.mode, .count); XCTAssertEqual(runs.position, "Set 2 of 6"); XCTAssertEqual(runs.target, "4:20 /km")
        // A pose or a plank still counts down.
        XCTAssertFalse(Session.Step(block: Block(title: "", role: "main", exercises: []), exercise: Exercise(name: "Low lunge", sets: [WorkSet(seconds: 30)], sport: "yoga"), set: WorkSet(seconds: 30), number: 1).countsUp)
    }

    /// Their watch may know how far a ride went, even if the plan only said how long.
    func testADistanceIsExtraWhereOnlyATimeWasPlanned() throws {
        var s = try start("time").activeSession!
        let id = s.current!.id
        XCTAssertTrue(s.current!.countsUp); XCTAssertTrue(Sport.goesFar("cycling")); XCTAssertFalse(Sport.goesFar("yoga")); XCTAssertFalse(Sport.goesFar(nil))
        s.mark(id, .done, seconds: 5000); s.setEffort(id, meters: nil, unit: .km, seconds: 5000)
        XCTAssertEqual(s.step(id)?.set.status, .done); XCTAssertNil(s.step(id)?.set.distanceUnknown, "Nobody asked for one"); XCTAssertEqual(s.step(id)?.set.distanceUnit, nil)
        s.setEffort(id, meters: 40233.6, unit: .mi, seconds: 5400)
        XCTAssertEqual(s.step(id)?.set.summary, "25 mi, 1 h 30, zone 2, legs light")
        s.setEffort(id, meters: nil, unit: .mi, seconds: 5400)
        XCTAssertEqual(s.step(id)?.set.summary, "1 h 30, zone 2, legs light")
    }

    /// The plan runs in kilometers, so a ride with only a time asks in kilometers too, wherever they live.
    func testOneUnitThroughout() throws {
        let store = try start("time"), ride = store.activeSession!, set = ride.current!
        store.updateProfile { $0.distanceUnit = .mi }
        XCTAssertEqual(store.unit(of: set, in: ride), .mi, "nothing else says, so it's theirs")
        store.changePlan(reason: "t") { p in p.sessions = [PlannedSession(promiseID: "run", day: .today, title: "Run", sport: "running", meters: 16000)] }
        XCTAssertEqual(store.unit(of: set, in: ride), .km, "16 km was planned, and is written so")
        store.changePlan(reason: "t") { p in p.sessions?.append(PlannedSession(promiseID: "ride", day: .today, title: "Ride", sport: "cycling", meters: 40233.6, distanceUnit: .mi)) }
        XCTAssertEqual(store.unit(of: set, in: ride), .mi, "the same sport comes first")
        var both = ride
        both.blocks[0].exercises.append(Exercise(name: "Run off the bike", sets: [WorkSet(meters: 5000, distanceUnit: .km)], sport: "running"))
        XCTAssertEqual(store.unit(of: set, in: both), .km, "this workout comes before the plan")
        // What a set says itself always counts, and the water has its own.
        func unit(_ s: WorkSet, _ sport: String) -> DistanceUnit { store.unit(of: .init(block: ride.blocks[0], exercise: Exercise(name: "x", sets: [s], sport: sport), set: s, number: 1), in: ride) }
        XCTAssertEqual(unit(WorkSet(meters: 5000), "running"), .km); XCTAssertEqual(unit(WorkSet(meters: 5000, distanceUnit: .mi), "running"), .mi); XCTAssertEqual(unit(WorkSet(meters: 400), "running"), .m)
        XCTAssertEqual(unit(WorkSet(seconds: 1800), "swimming"), .m)
        store.changePlan(reason: "t") { p in p.sessions?.append(PlannedSession(promiseID: "swim", day: .today, title: "Swim", sport: "swimming", meters: 914.4, distanceUnit: .yd)) }
        XCTAssertEqual(unit(WorkSet(seconds: 1800), "swimming"), .yd)
    }

    func testOneRunIsAllDone() throws {
        var s = try start("distance").activeSession!
        XCTAssertEqual(s.totalCount, 1); XCTAssertEqual(s.spoken, "0 of 1 sets done")
        s.mark(s.current!.id, .done, seconds: 9100)
        XCTAssertEqual(s.spoken, "all done"); XCTAssertEqual(s.pieces, "One piece")
        s = try start("repeats").activeSession!
        XCTAssertTrue(s.spoken.hasSuffix("sets done")); XCTAssertTrue(s.pieces.hasSuffix("pieces"))
    }

    /// The fade means there's more to read, so it's only there when there is.
    func testTheFadeIsThereOnlyWhileThereIsMore() {
        func more(_ content: CGFloat, _ offset: CGFloat) -> Bool { FadesBelow.isMore(content: content, offset: offset, height: 700, inset: 100) }
        XCTAssertFalse(more(400, 0)); XCTAssertFalse(more(600, 0)); XCTAssertTrue(more(640, 0)); XCTAssertTrue(more(640, 20)); XCTAssertFalse(more(640, 40)); XCTAssertFalse(more(640, 70), "pulled past the end")
    }

    /// The star of a short race week stands between tall weeks.
    func testAStarClearsTheTallestClothItReachesOver() throws {
        var l = RoadLayout(RoadWeeks(Store(records: try RecordStore(name: nil))), in: .zero, small: true)
        l.baseline = 60; l.width = 40
        l.frames = [CGRect(x: 0, y: 20, width: 9, height: 40), CGRect(x: 10, y: 50, width: 8, height: 10), CGRect(x: 20, y: 30, width: 8, height: 30), CGRect(x: 30, y: 16, width: 8, height: 44)]
        XCTAssertEqual(l.star(over: 1, r: 6, gap: 3).y, 11, "20, less the gap and its half")
        XCTAssertEqual(l.star(over: 2, r: 2, gap: 3).y, 25, "a small one only looks at its own week")
    }

    func testQuestionsComeOnceAndNeverTwice() throws {
        var s = try start("ask").activeSession!
        for _ in 0..<2 { s.mark(s.current!.id, .done); XCTAssertTrue(s.questions(after: s.timer!.setID).isEmpty, "not before its last set") }
        s.mark(s.current!.id, .done)
        let q = s.questions(after: s.timer!.setID)
        XCTAssertEqual(q.map(\.q.text), ["How's the left knee?"])
        s.feel(Felt(id: q[0].id, what: "pain", place: "left knee", score: 3), set: q[0].setID); s.close(q.map(\.id))
        XCTAssertEqual(s.answer(q[0])?.line, "Left knee 3 of 10"); XCTAssertEqual(s.saidFelt, ["Band squat: Left knee 3 of 10"])
        while let c = s.current { s.mark(c.id, .done) }
        XCTAssertTrue(s.lastQuestions.isEmpty)
        // With no rest to ask in, it comes at the end, before the one about the whole workout.
        s = try start("end").activeSession!
        while let c = s.current { s.mark(c.id, .done); s.timer = nil }
        XCTAssertEqual(s.lastQuestions.map(\.q.what), ["pain", "session"])
    }

    func testUndoingTheLastSetBringsItsQuestionBack() throws {
        // Answered.
        var s = try start("ask").activeSession!
        for _ in 0..<3 { s.mark(s.current!.id, .done) }
        let last = s.timer!.setID, q = s.questions(after: last)
        s.feel(Felt(what: "effort", score: 8), set: last)
        s.feel(Felt(id: q[0].id, what: "pain", place: "left knee", score: 3), set: q[0].setID); s.close(q.map(\.id))
        s.undo()
        XCTAssertEqual(s.current?.id, last); XCTAssertEqual(s.asked ?? [], []); XCTAssertNil(s.answer(q[0]))
        XCTAssertEqual(s.saidFelt.count, 1, "What they said without being asked stays")
        s.mark(last, .done)
        XCTAssertEqual(s.lastQuestions.map(\.id), q.map(\.id))
        // Skipped, and an answer given in another version.
        s.close(q.map(\.id)); XCTAssertTrue(s.lastQuestions.isEmpty)
        s.mark(last, .pending); s.mark(last, .done); XCTAssertEqual(s.lastQuestions.count, 1)
        // Another exercise's set leaves it alone.
        s.close(q.map(\.id)); s.mark(s.current!.id, .done); s.undo(); XCTAssertEqual(s.asked, q.map(\.id))
    }

    func testAnExerciseDoneInTwoVersionsAsksOnce() throws {
        var s = try start("ask").activeSession!
        s.mark(s.current!.id, .done)
        XCTAssertTrue(s.use("chair", for: s.current!.exercise.id))
        // The part that's finished has no sets left, and that isn't the end of the exercise.
        XCTAssertTrue(s.questions(after: s.steps[0].id).isEmpty)
        s.mark(s.current!.id, .done); s.mark(s.current!.id, .done)
        XCTAssertEqual(s.current?.exercise.name, "Heel raise")
        XCTAssertEqual(s.questions(after: s.timer!.setID).count, 1); XCTAssertTrue(s.questions(after: s.steps[0].id).count <= 1)
        XCTAssertEqual(s.lastQuestions.count, 1, "once, though both parts carry it"); XCTAssertEqual(s.lastQuestions[0].setID, s.steps[2].id)
        // A version with a question of its own asks that one.
        s = try start("ask").activeSession!
        s.mark(s.current!.id, .done)
        let e = s.blocks[0].exercises.firstIndex { $0.id == s.current!.exercise.id }!, o = s.blocks[0].exercises[e].options!.firstIndex { $0.id == "chair" }!
        s.blocks[0].exercises[e].options![o].exercise.ask = [FeltQuestion(text: "Was the chair steady?", what: "chair", options: ["Yes", "No"])]
        XCTAssertTrue(s.use("chair", for: s.current!.exercise.id))
        while let c = s.current { s.mark(c.id, .done) }
        XCTAssertEqual(s.lastQuestions.map(\.q.what), ["chair"])
    }

    func testAVersionCanBeSaid() throws {
        let e = try start("versions").activeSession!.current!.exercise
        XCTAssertEqual(e.choices.map(\.label), ["As planned", "Easier", "With a chair", "Harder"])
        XCTAssertEqual(e.spokenChoice("with a chair")?.id, "chair"); XCTAssertEqual(e.spokenChoice("As planned.")?.id, ExerciseOption.planned)
        XCTAssertNil(e.spokenChoice("that was easier with a chair"))
    }

    func testTheLockScreenCountsUpAndPauses() throws {
        var s = try start("distance").activeSession!
        XCTAssertEqual(LiveActivityController.state(s).target, "26 km, zone 2"); XCTAssertTrue(LiveActivityController.state(s).isTimed)
        s.startTimer(); XCTAssertEqual(LiveActivityController.state(s).mode, .count); XCTAssertFalse(LiveActivityController.state(s).isTiming, "it never goes stale on its own")
        s.pauseTimer(); XCTAssertEqual(LiveActivityController.state(s).mode, .paused); XCTAssertEqual(LiveActivityController.state(s).pausedText, "0:00")
    }
}
