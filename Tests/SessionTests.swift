import XCTest
@testable import Coach

final class SessionTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(alternate: Bool = false) -> Session {
        Session(workout: Workout(id: "w", title: "W", blocks: [
            Block(id: "warm", title: "Warm-up", role: "warmup", exercises: [Exercise(id: "arms", name: "Arms", sets: [WorkSet(seconds: 30)])]),
            Block(id: "main", title: "Main", role: "main", alternate: alternate, exercises: [
                Exercise(id: "squat", name: "Squat", sets: [WorkSet(reps: 5, weight: 100, rest: 90), WorkSet(reps: 5, weight: 100, rest: 90)]),
                Exercise(id: "row", name: "Row", sets: [WorkSet(reps: 8, weight: 60, rest: 60), WorkSet(reps: 8, weight: 60)]),
            ]),
        ]), now: t0)
    }

    func testOrder() {
        XCTAssertEqual(session().steps.map(\.exercise.id), ["arms", "squat", "squat", "row", "row"])
        XCTAssertEqual(session(alternate: true).steps.map(\.exercise.id), ["arms", "squat", "row", "squat", "row"])
    }

    func testMarkingAdvancesAndRests() {
        var s = session()
        s.mark(s.current!.id, .done, now: t0)
        XCTAssertNil(s.timer)
        s.mark(s.current!.id, .done, reps: 6, now: t0)
        XCTAssertEqual(s.timer?.kind, .rest)
        XCTAssertEqual(s.timer?.remaining(at: t0), 90)
        XCTAssertEqual(s.current?.number, 2)
        XCTAssertEqual(s.steps[1].set.actualReps, 6)
        XCTAssertEqual(s.volume, 600)
    }

    /// The app wakes when a rest or hold runs out, and not for one that's paused.
    @MainActor func testWakesWhenTheRestEnds() {
        var s = session()
        XCTAssertNil(Awake.end(of: s))
        s.mark(s.steps[0].id, .done, now: t0); s.mark(s.current!.id, .done, now: t0)
        XCTAssertEqual(Awake.end(of: s), t0.addingTimeInterval(90))
        s.pauseTimer(now: t0.addingTimeInterval(20))
        XCTAssertNil(Awake.end(of: s))
    }

    func testMissedSkipsTheRest() {
        var s = session()
        s.mark(s.steps[0].id, .done, now: t0)
        s.mark(s.current!.id, .missed, now: t0)
        XCTAssertNil(s.timer)
        XCTAssertEqual(s.missedCount, 1)
    }

    func testDoubleTapCannotSkipASet() {
        var s = session()
        s.mark(s.steps[0].id, .done, now: t0)
        let id = s.current!.id
        s.mark(id, .done, now: t0)
        s.mark(id, .done, now: t0.addingTimeInterval(1))
        XCTAssertEqual(s.doneCount, 2)
        XCTAssertEqual(s.timer?.startedAt, t0, "a second tap must not restart the rest")
    }

    func testHoldFinishesByItself() {
        var s = session()
        s.startHold(now: t0, leadIn: 3)
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(32)))
        XCTAssertEqual(s.settle(now: t0.addingTimeInterval(33)), .hold)
        XCTAssertEqual(s.steps[0].set.status, .done)
        XCTAssertEqual(s.steps[0].set.actualSeconds, 30)
    }

    func testAHoldWhoseSetIsGoneRingsOnce() {
        let t = Date(timeIntervalSince1970: 1_800_000_000), sets = [WorkSet(seconds: 30), WorkSet(seconds: 30)]
        var s = Session(workout: Workout(title: "Core", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Plank", sets: sets)])]), now: t)
        s.startHold(now: t, leadIn: 0)
        s.blocks[0].exercises[0].sets.removeFirst()
        XCTAssertEqual(s.settle(now: t.addingTimeInterval(31)), .hold)
        XCTAssertNil(s.timer); XCTAssertNil(s.settle(now: t.addingTimeInterval(32))); XCTAssertEqual(s.doneCount, 0)
    }
    /// Finish tapped the next morning: the workout still ended with its last set.
    func testAWorkoutLeftOpenEndsWithItsLastSet() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        var s = Session(workout: Workout(title: "Legs", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Squat", sets: [WorkSet(reps: 5), WorkSet(reps: 5)])])]), now: t)
        XCTAssertNil(s.stoppedAt)
        s.endedAt = t.addingTimeInterval(600); XCTAssertEqual(s.stoppedAt, s.endedAt, "nothing was done, so there's nothing to go by"); s.endedAt = nil
        s.mark(s.current!.id, .done, now: t.addingTimeInterval(1200))
        s.endedAt = t.addingTimeInterval(1500); XCTAssertEqual(s.stoppedAt, s.endedAt, "stretching for five minutes counts")
        s.endedAt = t.addingTimeInterval(5 * 86400); XCTAssertEqual(s.stoppedAt, t.addingTimeInterval(1200)); XCTAssertEqual(s.minutes, 20)
    }
    func testWhatHealthIsToldAboutALongWorkout() {
        let evening = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: t0)!
        func run(_ hours: Double, finish: Double) -> Session {
            var s = Session(workout: Workout(title: "Long", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Ride", sets: [WorkSet(meters: 42_195)], sport: "cycling")])]), now: evening)
            s.startTimer(now: evening); s.stopCount(now: evening.addingTimeInterval(hours * 3600)); s.endedAt = evening.addingTimeInterval(finish * 3600)
            return s
        }
        XCTAssertEqual(HealthService.span(run(4.5, finish: 4.6))?.duration ?? 0, 4.6 * 3600, accuracy: 1, "a marathon")
        XCTAssertEqual(HealthService.span(run(7, finish: 7.1))?.duration ?? 0, 7.1 * 3600, accuracy: 1, "a ride past midnight")
        XCTAssertEqual(HealthService.span(run(2, finish: 5 * 24))?.duration ?? 0, 2 * 3600, accuracy: 1, "left open for five days")
        XCTAssertNil(HealthService.span(run(5 * 24, finish: 5 * 24)), "nobody rides for five days")
        // Nothing done, or only missed: nothing to tell.
        var s = session(); s.endedAt = t0.addingTimeInterval(5 * 86400)
        XCTAssertNil(HealthService.span(s))
        for x in s.steps { s.mark(x.id, .missed, now: t0.addingTimeInterval(600)) }
        XCTAssertNil(HealthService.span(s))
    }
    func testStoppingEarlyKeepsTheTimeHeld() {
        var s = session()
        s.startHold(now: t0, leadIn: 3)
        s.stopHold(now: t0.addingTimeInterval(2))
        XCTAssertEqual(s.steps[0].set.status, .pending, "stopping in the lead-in cancels")
        s.startHold(now: t0, leadIn: 3)
        s.stopHold(now: t0.addingTimeInterval(21))
        XCTAssertEqual(s.steps[0].set.actualSeconds, 18)
    }

    func testPauseResumeAndExtend() {
        var s = session()
        s.startRest(seconds: 60, now: t0)
        s.pauseTimer(now: t0.addingTimeInterval(20))
        XCTAssertEqual(s.timer?.remaining(at: t0.addingTimeInterval(500)), 40)
        XCTAssertNil(s.settle(now: t0.addingTimeInterval(500)))
        s.resumeTimer(now: t0.addingTimeInterval(100))
        XCTAssertEqual(s.timer!.remaining(at: t0.addingTimeInterval(110)), 30, accuracy: 0.001)
        s.extendTimer(by: 30)
        XCTAssertEqual(s.timer!.remaining(at: t0.addingTimeInterval(110)), 60, accuracy: 0.001)
    }

    func testUndoGoesBackToThatSet() {
        var s = session()
        s.mark(s.steps[0].id, .done, now: t0)
        s.mark(s.steps[1].id, .done, now: t0.addingTimeInterval(5))
        s.undo()
        XCTAssertEqual(s.current?.id, s.steps[1].id)
        XCTAssertNil(s.timer)
        XCTAssertEqual(s.doneCount, 1)
    }

    func testCredit() {
        var s = session()
        XCTAssertEqual(s.credit, .missed)
        for i in 0..<3 { s.mark(s.steps[i].id, .done, now: t0) }
        XCTAssertEqual(s.credit, .partial)
        s.mark(s.steps[3].id, .done, now: t0)
        XCTAssertEqual(s.credit, .kept)
    }

    func testReplacingKeepsFinishedSets() throws {
        var s = session()
        s.mark(s.steps[0].id, .done, now: t0)
        s.mark(s.steps[1].id, .done, now: t0)
        try WorkoutEdit.replaceExercise(id: "squat", with: Exercise(name: "Leg press", sets: [WorkSet(reps: 10)])).apply(to: &s.blocks)
        XCTAssertEqual(s.steps.map(\.exercise.name), ["Arms", "Squat", "Leg press", "Row", "Row"])
        XCTAssertEqual(s.doneCount, 2)
        XCTAssertEqual(s.current?.exercise.name, "Leg press")
    }

    func testRemovingKeepsFinishedSets() throws {
        var s = session()
        s.mark(s.steps[1].id, .done, now: t0)
        try WorkoutEdit.removeExercise(id: "squat").apply(to: &s.blocks)
        try WorkoutEdit.removeExercise(id: "row").apply(to: &s.blocks)
        XCTAssertEqual(s.steps.map(\.exercise.name), ["Arms", "Squat"])
        XCTAssertThrowsError(try WorkoutEdit.removeExercise(id: "nope").apply(to: &s.blocks))
    }

    func testReplaceAllKeepsWhatWasDone() throws {
        var s = session()
        s.mark(s.steps[1].id, .done, now: t0)
        try WorkoutEdit.replaceAll([Block(title: "New", role: "main", exercises: [Exercise(name: "Walk", sets: [WorkSet(seconds: 600)])])]).apply(to: &s.blocks)
        XCTAssertEqual(s.doneCount, 1)
        XCTAssertTrue(s.steps.contains { $0.exercise.name == "Walk" })
    }

    func testDoneLogsTheOneNumberOnScreen() {
        func session(_ set: WorkSet, last: [WorkSet] = []) -> Session {
            var s = Session(workout: Workout(title: "T", blocks: [Block(title: "B", role: "main", exercises: [Exercise(name: "Row", sets: [set, set])])]))
            s.recall { _ in last }
            return s
        }
        func did(_ n: Int?) -> WorkSet { var w = WorkSet(reps: 8, repsMax: 10); w.actualReps = n; w.status = .done; return w }
        func log(_ s: Session) -> Int? { var s = s; let shown = s.shown(s.steps[0]).actualReps; s.mark(s.steps[0].id, .done); XCTAssertEqual(s.steps[0].set.actualReps, shown); return shown }

        let range = WorkSet(reps: 8, repsMax: 10)
        XCTAssertEqual(log(session(range)), 8, "First time: the low end")
        XCTAssertEqual(log(session(range, last: [did(9)])), 9, "Last time's, inside the range")
        XCTAssertEqual(log(session(range, last: [did(12)])), 8, "Outside the range: the low end")
        XCTAssertEqual(log(session(range, last: [did(6)])), 8)
        XCTAssertEqual(session(range, last: [did(9)]).shown(session(range, last: [did(9)]).steps[0]).summary, "9 reps")
        XCTAssertEqual(log(session(WorkSet(reps: 5), last: [did(4)])), 5, "A fixed count stays what it is")
        XCTAssertNil(log(session(WorkSet(seconds: 45))), "Nothing to count")
        XCTAssertNil(log(session(WorkSet(meters: 400))))
        XCTAssertNil(log(session(WorkSet(label: "AMRAP"))), "Nobody saw a number, so none is made up")
        XCTAssertEqual(log(session(WorkSet(label: "AMRAP"), last: [did(17)])), 17)
        XCTAssertEqual(log(session(WorkSet(reps: 8, label: "As many as you can"), last: [did(14)])), 14, "No top to stay under")

        // What they dialled in wins, wherever Done is tapped, and Missed makes nothing up.
        var s = session(range, last: [did(9)])
        s.adjust(s.steps[0].id, reps: 10, weight: 22.5)
        XCTAssertEqual(LiveNumbers.target(s), "10 × 22.5 kg")
        s.mark(s.steps[0].id, .done)
        XCTAssertEqual(s.steps[0].set.actualReps, 10); XCTAssertEqual(s.steps[0].set.actualWeight, 22.5)
        s.adjust(s.steps[0].id, reps: 3)
        XCTAssertEqual(s.steps[0].set.actualReps, 10, "Finished sets aren't changed this way")
        s.mark(s.steps[1].id, .missed)
        XCTAssertNil(s.steps[1].set.actualReps)
        s.mark(s.steps[0].id, .pending)
        XCTAssertEqual(s.shown(s.steps[0]).actualReps, 9, "Undone, it starts over")
    }

    func testTheNextSetStartsAtTheRepsJustDone() {
        func session(_ sets: [WorkSet]) -> Session { Session(workout: Workout(title: "T", blocks: [Block(title: "B", role: "main", exercises: [Exercise(name: "Row", sets: sets), Exercise(name: "Press", sets: [WorkSet(reps: 8, repsMax: 10)])])])) }
        func starts(_ s: Session, _ i: Int) -> Int? { s.shown(s.steps[i]).actualReps }
        let range = WorkSet(reps: 8, repsMax: 10, weight: 40)

        var s = session([range, range, range])
        s.recall { _ in [9, 9, 9].map { n in var w = range; w.actualReps = n; return w } }
        s.mark(s.steps[0].id, .done, reps: 10, now: t0)
        XCTAssertEqual(starts(s, 1), 10, "Over last time's"); XCTAssertEqual(starts(s, 2), 10); XCTAssertEqual(starts(s, 3), 9, "Another exercise starts where it always did")
        s.adjust(s.steps[2].id, reps: 9)
        s.mark(s.steps[1].id, .done, reps: 6, now: t0 + 60)
        XCTAssertEqual(starts(s, 2), 9, "Set by hand, it stays")
        s.undo(); XCTAssertEqual(starts(s, 1), 10)
        s.mark(s.steps[1].id, .missed, now: t0 + 90)
        XCTAssertEqual(starts(s, 1), nil)

        s = session([range, range])
        s.mark(s.steps[0].id, .done, reps: 6, now: t0); XCTAssertEqual(starts(s, 1), 6, "Below the range too")
        s.mark(s.steps[0].id, .done, reps: 7, now: t0); XCTAssertEqual(starts(s, 1), 7, "Fixing the last set moves the next")
        s.mark(s.steps[1].id, .done, now: t0 + 60); XCTAssertEqual(s.steps[1].set.actualReps, 7, "Done logs what was on screen")

        // Different work starts from its own plan.
        for other in [WorkSet(reps: 8, repsMax: 10, weight: 50), WorkSet(reps: 5, weight: 40), WorkSet(reps: 8, repsMax: 10, weight: 40, label: "AMRAP")] {
            s = session([range, other]); s.mark(s.steps[0].id, .done, reps: 10, now: t0)
            XCTAssertEqual(starts(s, 1), other.reps)
        }
    }

    private enum LiveNumbers { static func target(_ s: Session) -> String { s.shown(s.current!).summary } }

    func testLiveActivityState() async {
        var s = session()
        s.mark(s.steps[0].id, .done, now: t0)
        var a = await LiveActivityController.state(s)
        XCTAssertEqual(a.mode, .set)
        XCTAssertEqual(a.target, "5 × 100 kg")
        XCTAssertEqual(a.position, "Set 1 of 2")
        s.mark(s.current!.id, .done, now: t0)
        a = await LiveActivityController.state(s)
        XCTAssertEqual(a.mode, .rest)
        for x in s.steps { s.mark(x.id, .done, now: t0) }
        s.timer = nil
        a = await LiveActivityController.state(s)
        XCTAssertEqual(a.mode, .finished)
    }
}
