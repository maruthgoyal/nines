import SwiftData
import XCTest
@testable import Coach

@MainActor
final class ToolTests: XCTestCase {
    var store: Store!, box: Toolbox!, opened: [Screen] = []

    override func setUp() async throws {
        store = Store(records: try RecordStore(name: nil))
        box = Toolbox(store: store, services: ToolServices(open: { [unowned self] in self.opened.append($0) }))
    }

    @discardableResult
    private func ok(_ name: String, _ input: JSON, line: UInt = #line) async -> JSON {
        let r = await box.call(name, input)
        XCTAssertFalse(r.isError, r.outcome.result.text, line: line)
        return r.outcome.result
    }
    private func fails(_ name: String, _ input: JSON, line: UInt = #line) async -> String {
        let r = await box.call(name, input)
        XCTAssertTrue(r.isError, "expected \(name) to fail", line: line)
        return r.outcome.result.string ?? r.outcome.result.text
    }

    func testEveryToolHasAValidDefinition() {
        let names = box.tools.map(\.name)
        XCTAssertEqual(names.count, Set(names).count)
        for t in box.tools {
            XCTAssertEqual(t.definition["input_schema"]?["type"]?.string, "object", t.name)
            XCTAssertFalse(t.definition["description"]?.string?.isEmpty ?? true, t.name)
        }
    }

    func testDemoPlanGoesThroughTheRealTool() async {
        await ok("set_plan", DemoData.plan)
        XCTAssertEqual(store.commitments.count, 4)
        XCTAssertEqual(store.workout("full-a")?.blocks.map(\.role), ["warmup", "main", "cooldown"])
        XCTAssertEqual(store.workout("full-a")?.exercises.first { $0.name == "Goblet squat" }?.sets.count, 3)
        for e in store.plan!.workouts.flatMap(\.exercises) { if let m = e.movement { XCTAssertNotNil(MovementLibrary.movement(m), m) } }
    }

    func testBadInputChangesNothing() async {
        await ok("set_plan", DemoData.plan)
        let before = store.plan
        _ = await fails("set_plan", ["title": "No promises"])
        let m = await fails("log_promise", ["promise_id": "train", "status": "crushed"])
        XCTAssertTrue(m.contains("status"), m)
        _ = await fails("log_promise", ["promise_id": "nope", "status": "kept"])
        _ = await fails("no_such_tool", [:])
        XCTAssertEqual(store.plan, before)
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testCoachSetsWhereTheNextSetStarts() async throws {
        await ok("set_plan", DemoData.plan)
        await ok("start_workout", ["workout_id": "full-a"])
        let squat = store.activeSession!.blocks[1].exercises[0], first = squat.sets[0].id, second = squat.sets[1].id
        await ok("mark_set", ["set_id": .string(first), "status": "done", "reps": 9])
        try store.updateSession { $0.startRest(seconds: 90) }
        XCTAssertEqual(store.activeSession.flatMap { s in s.step(second).map { s.shown($0).actualReps } }, 9)
        await ok("mark_set", ["set_id": .string(second), "status": "pending", "reps": 7])
        XCTAssertEqual(store.activeSession.flatMap { s in s.step(second).map { s.shown($0).actualReps } }, 7)
        XCTAssertEqual(store.activeSession?.step(second)?.set.status, .pending); XCTAssertEqual(store.activeSession?.timer?.kind, .rest, "the rest keeps running")
        await ok("mark_set", ["set_id": .string(first), "status": "pending", "reps": 8])
        XCTAssertEqual(store.activeSession?.step(first)?.set.status, .pending); XCTAssertEqual(store.activeSession?.step(first)?.set.actualReps, 8)
    }

    func testMidWorkoutSwap() async throws {
        await ok("set_plan", DemoData.plan)
        await ok("start_workout", ["workout_id": "full-a"])
        XCTAssertEqual(opened, [.workout])
        let squat = store.activeSession!.blocks[1].exercises[0]
        await ok("mark_set", ["set_id": .string(squat.sets[0].id), "status": "done", "reps": 9])
        await ok("edit_workout", ["target": "live", "summary": "Swapped", "edits": [["op": "replace_exercise", "exercise_id": .string(squat.id), "exercise": ["name": "Leg press", "sets": [["count": 2, "reps": 12]]]]]])
        let main = store.activeSession!.blocks[1].exercises
        XCTAssertEqual(main.prefix(2).map(\.name), ["Goblet squat", "Leg press"])
        XCTAssertEqual(main[0].sets.map(\.actualReps), [9])
        XCTAssertEqual(main[1].sets.count, 2)
        XCTAssertEqual(store.workout("full-a")!.exercises.filter { $0.name == "Leg press" }.count, 0, "a live edit must not touch the plan")
    }

    func testSwappingAnExerciseLeavesTheOtherColoursAlone() async {
        await ok("set_plan", DemoData.plan)
        await ok("start_workout", ["workout_id": "full-a"])
        let cloths = { let s = self.store.activeSession!; return Dictionary(s.blocks.flatMap(\.exercises).map { ($0.name, s.cloths[$0.id]) }, uniquingKeysWith: { a, _ in a }) }
        let before = cloths(), squat = store.activeSession!.blocks[1].exercises[0]
        XCTAssertFalse(before.values.contains(nil))
        await ok("edit_workout", ["target": "live", "summary": "Swapped", "edits": [["op": "replace_exercise", "exercise_id": .string(squat.id), "exercise": ["name": "Leg press", "sets": [["count": 3, "reps": 12]]]]]])
        let after = cloths()
        for (name, cloth) in after where name != "Leg press" { XCTAssertEqual(cloth, before[name], name) }
        XCTAssertNotNil(after["Leg press"] ?? nil)
    }

    func testAPauseCanMoveAndBeLifted() async {
        await ok("set_plan", DemoData.plan)
        let t = Day.today, before = store.commitments
        _ = await fails("resume_promises", [:])
        // Called off before it began: exactly as it was.
        await ok("pause_promises", ["from": .string(t.adding(2).key), "resume_on": .string(t.adding(5).key)])
        XCTAssertTrue(store.pieces(on: t.adding(3)).isEmpty)
        await ok("resume_promises", [:])
        XCTAssertEqual(store.commitments.map(\.phases), before.map(\.phases))
        // Under way, made longer, made shorter, then lifted.
        let bed = store.commitments.last!.id
        let on = { (n: Int) in self.store.commitment(bed)!.isActive(on: t.adding(n)) }
        await ok("pause_promises", ["promise_ids": [.string(bed)], "resume_on": .string(t.adding(3).key)])
        XCTAssertEqual((0..<5).map(on), [false, false, false, true, true])
        await ok("pause_promises", ["promise_ids": [.string(bed)], "resume_on": .string(t.adding(4).key)])
        XCTAssertEqual((0..<5).map(on), [false, false, false, false, true])
        await ok("pause_promises", ["promise_ids": [.string(bed)], "resume_on": .string(t.adding(1).key)])
        XCTAssertEqual((0..<5).map(on), [false, true, true, true, true])
        await ok("resume_promises", ["promise_ids": [.string(bed)]])
        XCTAssertEqual((0..<5).map(on), [true, true, true, true, true])
        // A retired promise stays retired.
        await ok("retire_promise", ["id": .string(bed)])
        _ = await fails("pause_promises", ["promise_ids": [.string(bed)], "resume_on": .string(t.adding(3).key)])
        XCTAssertFalse(on(4))
    }

    func testOnlyDaysThePlanChangeTouchedAreMarked() async {
        await ok("set_plan", DemoData.plan)
        XCTAssertFalse((0..<7).contains { store.isChanged(Day.today.adding($0)) }, "a first plan isn't a change")
        store.changePlan(reason: "test") { p in p.workouts[1].title = "Something else" }
        let w = store.plan!.workouts[1].id
        for n in 1..<8 {
            let day = Day.today.adding(n), trains = store.pieces(on: day).contains { $0.commitment.workoutID == w }
            XCTAssertEqual(store.isChanged(day), trains, day.key)
        }
        XCTAssertFalse(store.isChanged(Day.today.adding(2), now: .now.addingTimeInterval(8 * 86400)), "old news after a week")
    }

    func testAPlanOfAnyShapeWorks() async {
        // One habit, no workouts, no food.
        await ok("set_plan", ["title": "Sleep", "summary": "Just this", "promises": [["id": "bed", "title": "In bed by 11", "kind": "habit", "schedule": ["type": "every_days", "every_days": 1]]]])
        XCTAssertEqual(store.pieces(on: .today).map(\.commitment.id), ["bed"])
        // Twelve promises on one day.
        let many: [JSON] = (0..<12).map { ["id": .string("p\($0)"), "title": .string("Promise \($0)"), "kind": "habit", "schedule": ["type": "every_days", "every_days": 1]] }
        await ok("set_plan", ["title": "Lots", "summary": "Too many", "promises": .array(many)])
        let on = store.pieces(on: .today)
        XCTAssertEqual(on.count, 12)
        XCTAssertEqual(Set(on.map(\.cloth)).count, Cloth.allCases.count, "every cloth is used before any is used three times")
        XCTAssertLessThanOrEqual(Dictionary(grouping: on, by: \.cloth).values.map(\.count).max()!, 2)
    }

    func testOfferingASwapChangesNothingUntilTheyChoose() async throws {
        await ok("set_plan", DemoData.plan)
        _ = await fails("offer_swap", ["exercise_id": "x", "exercise": ["name": "Leg press", "sets": [["reps": 12]]]])
        await ok("start_workout", ["workout_id": "full-a"])
        let before = store.activeSession!, squat = before.blocks[1].exercises[0]
        let offer: JSON = ["exercise_id": .string(squat.id), "exercise": ["name": "Leg press", "sets": [["count": 2, "reps": 12]]]]
        let r = await box.call("offer_swap", offer)
        XCTAssertFalse(r.isError)
        XCTAssertEqual(store.activeSession, before)
        guard case .swap(let s)? = r.outcome.message?.link else { return XCTFail("no card") }
        XCTAssertEqual(s.old, squat.name); XCTAssertEqual(s.new.name, "Leg press"); XCTAssertNil(s.taken)
        for x in squat.sets { await ok("mark_set", ["set_id": .string(x.id), "status": "done"]) }
        let m = await fails("offer_swap", offer)
        XCTAssertTrue(m.contains("already finished"), m)
    }

    func testAFormFixIsOnlyDrawnOnJointsThatWereFound() async throws {
        let fix: JSON = ["frame": 1, "side": "left", "part": "torso", "turn": -15]
        _ = await fails("mark_form", fix)
        var m = ChatMessage(role: .user, text: "Check my squat")
        m.attachments = [Attachment(kind: .image, name: "Frame", mime: "image/jpeg")]
        m.joints = [["leftHip": CGPoint(x: 0.4, y: 0.5), "leftShoulder": CGPoint(x: 0.5, y: 0.8)]]
        store.appendChat(m)
        let r = await box.call("mark_form", fix)
        guard case .form(let f)? = r.outcome.message?.link else { return XCTFail(r.outcome.result.text) }
        XCTAssertEqual([f.attachmentID, f.pivot, f.end], [m.attachments[0].id, "leftHip", "leftShoulder"])
        _ = await fails("mark_form", ["frame": 2, "side": "left", "part": "torso", "turn": 5])
        _ = await fails("mark_form", ["frame": 1, "side": "right", "part": "torso", "turn": 5])
        _ = await fails("mark_form", ["frame": 1, "side": "left", "part": "shin", "turn": 5])
    }

    func testChatsSavedByAnOlderVersionStillLoad() throws {
        let old = #"{"id":"a","role":"coach","text":"Hi","at":0,"attachments":[],"question":{"options":["Yes","No"],"multiple":true,"answered":false}}"#
        let m = try JSONDecoder().decode(ChatMessage.self, from: Data(old.utf8))
        XCTAssertEqual(m.question?.options, ["Yes", "No"])
        XCTAssertNil(m.joints); XCTAssertNil(m.link)
    }

    func testEditsAreAllOrNothing() async {
        await ok("set_plan", DemoData.plan)
        await ok("start_workout", ["workout_id": "full-a"])
        let before = store.activeSession!.blocks
        _ = await fails("edit_workout", ["target": "live", "summary": "x", "edits": [["op": "remove_exercise", "exercise_id": .string(before[1].exercises[0].id)], ["op": "remove_exercise", "exercise_id": "ghost"]]])
        XCTAssertEqual(store.activeSession!.blocks, before)
    }

    func testFinishingKeepsTheTrainingPromise() async {
        await ok("set_plan", DemoData.plan)
        await ok("start_workout", ["workout_id": "full-a"])
        for s in store.activeSession!.steps { await ok("mark_set", ["set_id": .string(s.id), "status": "done"]) }
        await ok("finish_workout", [:])
        XCTAssertNil(store.activeSession)
        XCTAssertEqual(store.entry("train", on: .today)?.status, .kept)
        _ = await fails("finish_workout", [:])
    }

    func testAnotherWorkoutStillKeepsAnOpenTrainingPromise() async {
        await ok("set_plan", DemoData.plan)
        store.changePlan(reason: "test") { p in p.commitments[0].phases = [.init(from: .today, schedule: .weekdays(Set(1...7)))] }
        await ok("start_workout", ["workout_id": "full-b"])
        for s in store.activeSession!.steps { await ok("mark_set", ["set_id": .string(s.id), "status": "done"]) }
        await ok("finish_workout", [:])
        XCTAssertEqual(store.entry("train", on: .today)?.status, .kept)
    }

    /// Every promise on, whatever day of the week the tests run.
    private func everythingDue() async {
        await ok("set_plan", DemoData.plan)
        store.changePlan(reason: "test") { p in for i in p.commitments.indices { p.commitments[i].phases = [.init(from: Day.today.adding(-3), schedule: .weekdays(Set(1...7)))] } }
    }

    func testCookedCoversEveryOpenPromiseAndUndoes() async {
        await everythingDue()
        store.log("walk", .kept)
        XCTAssertEqual(Set(store.ownBadDay()), ["train", "protein", "sleep"], "every kind, not only food")
        XCTAssertEqual(store.entry("walk", on: .today)?.status, .kept)
        XCTAssertEqual(store.due(on: .today).count { $0.outcome == .honestMiss }, 3)
        XCTAssertEqual(store.ownBadDay(), [], "saying it twice changes nothing")
        store.undoBadDay()
        XCTAssertEqual(store.entries.count, 1)
        XCTAssertTrue(store.honestDays.isEmpty)
    }

    func testTakingPiecesBackOneAtATime() async {
        await everythingDue()
        store.log("protein", .missed, source: "honest")   // its own Can't, before
        store.ownBadDay()
        XCTAssertEqual(store.cooked().count, 3)
        store.clearLog("sleep", on: .today)
        XCTAssertEqual(Set(store.cooked()), ["train", "walk"])
        store.log("walk", .kept)
        XCTAssertEqual(store.cooked(), ["train"])
        store.clearLog("train", on: .today)
        XCTAssertTrue(store.honestDays.isEmpty, "nothing from that tap is left")
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .missed, "what was missed by itself stays")
    }

    func testAWorkoutUnderWayIsLeftOut() async {
        await everythingDue()
        await ok("start_workout", ["workout_id": "full-a"])
        XCTAssertFalse(store.missable(on: .today).contains { $0.id == "train" })
        store.ownBadDay()
        XCTAssertNil(store.entry("train", on: .today))
    }

    func testMissesByName() async {
        await everythingDue()
        await ok("log_misses", ["promise_ids": ["protein", "sleep"]])
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .missed)
        XCTAssertNil(store.entry("walk", on: .today))
        XCTAssertTrue(store.honestDays.isEmpty, "two misses aren't a cooked day")
        await ok("log_misses", ["promise_ids": ["protein"], "undo": true])
        XCTAssertNil(store.entry("protein", on: .today))
        let neither = await box.call("log_misses", [:]), unknown = await box.call("log_misses", ["promise_ids": ["nope"]]), settled = await box.call("log_misses", ["promise_ids": ["sleep"]])
        XCTAssertTrue(neither.isError); XCTAssertTrue(unknown.isError); XCTAssertTrue(settled.isError)
        await ok("log_misses", ["all": true])
        XCTAssertEqual(Set(store.cooked()), ["train", "protein", "walk"])
        await ok("log_misses", ["all": true, "undo": true])
        XCTAssertEqual(store.entries.count, 1)
    }

    func testYesterdaysGapsFillInOneTap() async {
        await everythingDue()
        let y = Day.today.adding(-1)
        store.log("walk", on: y, .kept)
        XCTAssertEqual(store.missable(on: y).count, 3)
        store.ownBadDay(on: y)
        XCTAssertEqual(store.due(on: y).count { $0.outcome == .honestMiss }, 3)
        XCTAssertTrue(store.entries.values.allSatisfy { $0.day == y }, "today is untouched")
    }

    func testAMissedMeasuredPromiseIsKeptOnceItGetsThere() async {
        await everythingDue()
        store.log("protein", .missed, source: "honest")
        await ok("log_food", ["title": "Eggs", "nutrients": ["protein_g": 30], "estimated": true])
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .missed, "not there yet")
        await ok("log_food", ["title": "Steak", "nutrients": ["protein_g": 110], "estimated": true])
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .kept)
        store.log("protein", .missed)   // by hand, knowing the number
        store.runFoodChecks(on: .today)
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .missed, "a correction by hand stands")
    }

    func testMissingATimesPerWeekPromiseIsNotTodayWhileTheWeekFits() async throws {
        await ok("set_plan", DemoData.plan)
        let monday = Day.today.weekStart.adding(7)
        store.changePlan(reason: "test") { p in p.commitments = [Commitment(id: "swim", title: "Swim", detail: nil, kind: "habit", phases: [.init(from: monday, schedule: .timesPerWeek(2))])] }
        store.log("swim", on: monday, .missed, source: "honest")
        XCTAssertEqual(store.due(on: monday, today: monday).first?.outcome, .excused, "five days left for two swims")
        let saturday = monday.adding(5), sunday = monday.adding(6)
        store.log("swim", on: saturday, .missed, source: "honest")
        XCTAssertEqual(store.due(on: saturday, today: saturday).first?.outcome, .honestMiss, "only one day left for two")
        XCTAssertEqual(store.due(on: sunday, today: saturday).first?.outcome, .pending)
    }

    /// What they tapped is what's sewn in, not a tidier day.
    func testThePracticeQuiltIsTheDayTheyMarked() {
        let all = ["a", "b", "c", "d"].map { DayPiece(commitment: Commitment(id: $0, title: $0, kind: "other", phases: []), outcome: .kept(1)) }
        var day = PracticeDay(all)
        func now() -> [Occurrence.Outcome] { day.pieces.map(\.outcome) }
        XCTAssertEqual(now(), Array(repeating: .pending, count: 4), "It starts open, whatever today looks like")
        day.mark("b", .kept(1)); day.mark("c", .honestMiss)
        day.cooked = day.open; day.missCooked(1)
        XCTAssertEqual(now(), [.honestMiss, .kept(1), .honestMiss, .pending])
        day.missCooked(2)
        XCTAssertEqual(now(), [.honestMiss, .kept(1), .honestMiss, .honestMiss])
        day.uncook(); day.missCooked(2)
        XCTAssertEqual(now(), [.pending, .kept(1), .honestMiss, .pending], "Undone stays undone")
    }

    func testThePracticeRunFitsAnyNumberOfPromises() {
        XCTAssertEqual(PracticeRun.steps(1), [.keep, .quilt, .start])
        XCTAssertEqual(PracticeRun.steps(2), [.keep, .cant, .quilt, .start])
        XCTAssertEqual(PracticeRun.steps(3), [.keep, .cant, .cooked, .quilt, .start])
        for n in 1...12 {
            let pieces = (0..<n).map { i in DayPiece(commitment: Commitment(id: "p\(i)", title: "P\(i)", detail: nil, kind: i == 0 ? "workout" : "habit", phases: [.init(from: .today, schedule: .weekdays(Set(1...7)))]), outcome: .pending) }
            let (keep, cant) = PracticeRun.picks(pieces, day: .today)
            XCTAssertNotEqual(keep, cant)
            XCTAssertEqual(cant == nil, n == 1)
            if n > 2 { XCTAssertNotEqual(keep, "p0", "not the workout"); XCTAssertNotEqual(cant, "p0") }
        }
        XCTAssertNil(PracticeRun.picks([], day: .today).cant)
    }

    func testTheCoachHearsOnceAboutSeveralTaps() async throws {
        AppModel.tellAfter = 0.2
        defer { AppModel.tellAfter = 5 }
        let app = AppModel()
        app.start(.demo)
        app.coach.stop()
        app.store.updateProfile { $0.onboarded = true; $0.committed = true }
        _ = await Toolbox(store: app.store).call("set_plan", DemoData.plan)
        app.store.changePlan(reason: "test") { p in for i in p.commitments.indices { p.commitments[i].phases = [.init(from: .today, schedule: .weekdays(Set(1...7)))] } }
        await app.coach.settle()
        func texts() -> [String] { app.store.chat.filter { $0.role == .coach }.map(\.text) }
        let before = texts().count
        app.miss("protein"); app.takeBack("protein")
        try await Task.sleep(for: .seconds(0.4)); await app.coach.settle()
        XCTAssertEqual(texts().count, before, "taken straight back, so nothing to say")
        app.miss("protein"); app.miss("walk")
        try await Task.sleep(for: .seconds(0.4)); await app.coach.settle()
        let said = texts().dropFirst(before)
        XCTAssertEqual(said.count, 2, "\(said)")
        XCTAssertTrue(said.last?.contains("bed") ?? false, "\(said)")
        app.leave()
    }

    /// Each of these used to close the app, or to say that nothing was changed when some of it was.
    func testMixedUpCallsChangeNothing() async {
        await ok("set_foods_to_avoid", ["foods": []])
        var week = DemoMeals.week(from: Day.today.adding(1))
        week["title"] = "Week"
        await ok("suggest_meals", week)
        let recipe = store.suggestedMeals!.recipes[0].id, meal = store.suggestedMeals!.meals[0].id, before = store.suggestedMeals
        let no1 = await fails("mark_cooked", ["recipe_id": .string(recipe)])
        XCTAssertTrue(no1.contains("yes to it first"), no1)
        let no2 = await fails("change_meals", ["changes": [["action": "remove", "meal_id": .string(meal)], ["action": "skip", "meal_id": .string(meal)]]])
        XCTAssertTrue(no2.contains("once"), no2)
        XCTAssertEqual(store.suggestedMeals, before)

        let no3 = await fails("save_measurements", ["measurements": [["name": "waist", "value": 80, "unit": "cm"], ["name": "waist", "value": 81, "unit": "cm", "date": .string(Day.today.adding(9).key)]]])
        XCTAssertTrue(no3.contains("future"), no3)
        XCTAssertTrue(store.measurements.isEmpty, "all or nothing")

        await ok("set_plan", ["title": "A", "summary": "S", "promises": [["id": "walk", "title": "Walk", "kind": "habit", "schedule": ["type": "every_days", "every_days": 1]]]])
        await ok("set_plan", ["title": "B", "summary": "S", "promises": [["title": "Walk", "kind": "habit", "schedule": ["type": "every_days", "every_days": 1]],
                                                                          ["id": "walk", "title": "Stretch", "kind": "habit", "schedule": ["type": "every_days", "every_days": 1]]]])
        XCTAssertEqual(Set(store.commitments.map(\.id)).count, store.commitments.count, "two promises never share an id")
    }

    func testCookedNeverOverwritesAKeptPromise() async {
        await ok("set_plan", DemoData.plan)
        store.log("protein", .kept)
        store.ownBadDay()
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .kept)
    }

    func testFoodChecksAPromiseByItself() async {
        await ok("set_plan", DemoData.plan)
        store.changePlan(reason: "test") { p in p.commitments[1].check = AutoCheck(source: "food", metric: "protein_g", min: 130) }
        await ok("log_food", ["title": "A", "nutrients": ["kcal": 800, "protein_g": 70], "estimated": true])
        XCTAssertNil(store.entry("protein", on: .today))
        let r = await ok("log_food", ["title": "B", "nutrients": ["kcal": 800, "protein_g": 65], "estimated": true])
        XCTAssertEqual(store.entry("protein", on: .today)?.status, .kept)
        await ok("delete_food", ["id": r["id"]!])
        XCTAssertNil(store.entry("protein", on: .today))
    }

    func testGoingBackToAnOldPlanKeepsTheRecord() async throws {
        await ok("set_plan", DemoData.plan)
        store.log("sleep", .kept)
        let was = store.commitment("sleep")!.phases
        store.changePlan(reason: "Drop sleep") { p in p.commitments.removeAll { $0.id == "protein" } }
        try store.restorePlan(store.planVersions.last!.id)
        XCTAssertEqual(store.commitments.count, 4)
        XCTAssertEqual(store.commitment("sleep")!.phases, was)
        XCTAssertEqual(store.entry("sleep", on: .today)?.status, .kept)
    }

    func testGoingBackKeepsPromisesThatHaventStarted() async throws {
        await ok("set_plan", DemoData.plan)
        let t = Day.today, daily: JSON = ["type": "every_days", "every_days": 1, "from": .string(t.adding(5).key)]
        await ok("save_promise", ["from": .string(t.adding(5).key), "promise": ["title": "Read", "kind": "habit", "schedule": daily]])
        let read = store.commitments.last!
        await ok("set_nutrition", ["reason": "no numbers"])
        try store.restorePlan(store.planVersions.last!.id)
        XCTAssertEqual(store.commitment(read.id)!.phases, read.phases)
        XCTAssertFalse(store.commitment(read.id)!.isActive(on: t))
        XCTAssertTrue(store.commitment(read.id)!.isActive(on: t.adding(5)))
        XCTAssertNotNil(store.plan!.nutrition)
    }

    func testADayOffClearsWhatTheCoachSaidBeforeIt() async throws {
        await ok("set_plan", DemoData.plan)
        let t = Day.today
        store.appendChat(ChatMessage(role: .coach, text: "full body today")); store.appendChat(ChatMessage(role: .coach, text: "make lunch count"))
        let due = store.due(on: t).map(\.commitment.id), chat = store.chat
        for id in due.dropLast() { store.log(id, .excused) }
        XCTAssertEqual(store.latestTexts(on: t).count, 2, "one piece still counts")
        store.log(due.last!, .excused)
        XCTAssertEqual(store.latestTexts(on: t), [], "nothing fits until the coach says something new")
        XCTAssertEqual(store.chat, chat, "the chat itself is left alone")
        store.appendChat(ChatMessage(role: .coach, text: "Rest up."))
        XCTAssertEqual(store.latestTexts(on: t).map(\.text), ["Rest up."])
        store.removeChat(store.chat.last!.id)
        store.clearLog(due[0], on: t)
        XCTAssertEqual(store.latestTexts(on: t).map(\.text), ["full body today", "make lunch count"], "undone, so it fits again")
        // Told to the coach instead: their message ends the older texts, and the reply shows even though it came before the log.
        store.appendChat(ChatMessage(role: .user, text: "I'm sick"))
        XCTAssertEqual(store.latestTexts(on: t), [])
        store.appendChat(ChatMessage(role: .coach, text: "Day off it is."))
        for id in due { store.log(id, .excused, source: "coach") }
        XCTAssertEqual(store.latestTexts(on: t).map(\.text), ["Day off it is."])
    }

    func testTodayOnlyShowsWhatTheCoachSaidToday() async throws {
        await ok("set_plan", DemoData.due(on: Day.today.weekday))
        let t = Day.today
        store.appendChat(ChatMessage(role: .coach, text: "full body today", at: t.start.addingTimeInterval(-1)))
        XCTAssertEqual(store.latestTexts(on: t), [], "said a second before the day turned over")
        XCTAssertEqual(store.latestTexts(on: t.adding(-1)).count, 1)
        // A check-in from yesterday that the app only delivers now.
        store.saveCheckIn(CheckIn(at: t.start.addingTimeInterval(-3600), message: "Workout tonight?"))
        XCTAssertEqual(store.deliverCheckIns().count, 1)
        XCTAssertEqual(store.latestTexts(on: t), [])
        XCTAssertEqual(store.chat.count, 2, "the chat keeps them")
        XCTAssertEqual(store.dayLine(on: t), "Full body A today, and 3 more things.")
        store.appendChat(ChatMessage(role: .coach, text: "Morning."))
        XCTAssertEqual(store.latestTexts(on: t).map(\.text), ["Morning."])
    }

    func testATextAboutAWorkoutGoesWhenThePlanDropsIt() async throws {
        let t = Day.today, rest = t.weekday % 7 + 1
        func plan(_ day: Int) -> JSON {
            var p = DemoData.plan, promises = p["promises"]!.array!
            promises[0]["schedule"] = ["type": "weekdays", "weekdays": [.number(String(day))]]
            p["promises"] = .array(promises)
            return p
        }
        await ok("set_plan", plan(rest))
        await ok("set_plan", plan(t.weekday))
        let old = store.planVersions.last!
        store.appendChat(ChatMessage(role: .coach, text: "full body today"))
        XCTAssertEqual(store.latestTexts(on: t).count, 1)
        // Back to the plan that rests today, by hand on the Plan tab.
        try store.restorePlan(old.id, byHand: true)
        XCTAssertFalse(store.due(on: t).contains { $0.commitment.isWorkout })
        XCTAssertEqual(store.latestTexts(on: t), [])
        XCTAssertTrue(store.dayLine(on: t)!.hasPrefix("No workout today, "))
        XCTAssertEqual(store.chat.map(\.text), ["full body today"], "the chat itself is left alone")
        // And forward again: the text fits again.
        try store.restorePlan(store.planVersions.last!.id, byHand: true)
        XCTAssertEqual(store.latestTexts(on: t).count, 1)
        // The coach moves the workout itself: what it said just before is about that, what it said this morning isn't.
        let other = Store(records: try RecordStore(name: nil)), tools = Toolbox(store: other, services: ToolServices())
        _ = await tools.call("set_plan", plan(t.weekday))
        other.appendChat(ChatMessage(role: .coach, text: "full body today", at: .now.addingTimeInterval(-3600)))
        other.appendChat(ChatMessage(role: .coach, text: "Resting you today instead."))
        _ = await tools.call("set_plan", plan(rest))
        XCTAssertEqual(other.latestTexts(on: t).map(\.text), ["Resting you today instead."])
    }

    /// A change that leaves today as it was is no reason to drop what the coach said.
    func testATextStaysWhenThePlanChangesElsewhere() async throws {
        await ok("set_plan", DemoData.plan)
        store.appendChat(ChatMessage(role: .coach, text: "Lunch counts.", at: max(.now.addingTimeInterval(-3600), Day.today.start)))
        store.changePlan(reason: "Other numbers", byHand: true) { $0.nutrition = nil }
        XCTAssertEqual(store.latestTexts(on: .today).count, 1)
    }

    func testTheLineForTodayFitsTheDay() async throws {
        let t = Day.today
        XCTAssertNil(store.dayLine(on: t), "nothing planned")
        await ok("set_plan", DemoData.due(on: t.weekday))
        XCTAssertEqual(store.dayLine(on: t), "Full body A today, and 3 more things.")
        store.log("train", .kept)
        XCTAssertEqual(store.dayLine(on: t), "3 things left today.")
        store.log("protein", .kept); store.log("walk", .missed)
        XCTAssertEqual(store.dayLine(on: t), "One thing left today.")
        store.log("sleep", .kept)
        XCTAssertEqual(store.dayLine(on: t), "Nothing left for today.")
        for id in ["train", "protein", "walk", "sleep"] { store.log(id, .excused) }
        XCTAssertEqual(store.dayLine(on: t), "A day off. Nothing counts today.")
    }

    func testTheDemoCoachFitsTheDay() async throws {
        for ahead in 0..<7 {
            let demo = Store(records: try RecordStore(name: nil), isDemo: true), day = Day.today.adding(ahead)
            _ = await Toolbox(store: demo, services: ToolServices()).call("set_plan", DemoData.plan)
            DemoData.seedHistory(demo, today: day)
            XCTAssertEqual(demo.chat[0].text.hasPrefix("full body today"), [1, 3, 5].contains(day.weekday), day.key)
        }
    }

    /// The plan has an A and a B, so Plan has to go on from the last one done, on whatever day the demo starts.
    func testTheDemosWorkoutsTakeTurns() async throws {
        for ahead in 0..<7 {
            let demo = Store(records: try RecordStore(name: nil), isDemo: true), day = Day.today.adding(ahead)
            _ = await Toolbox(store: demo, services: ToolServices()).call("set_plan", DemoData.plan)
            DemoData.seedHistory(demo, today: day)
            let train = try XCTUnwrap(demo.commitment("train")), done = demo.sessions.sorted { $0.day < $1.day }.map(\.title)
            let next = (0..<28).map(day.adding).filter { d in demo.due(on: d, today: day).contains { $0.commitment.id == "train" } }
            XCTAssertEqual(next.count, 12, day.key); XCTAssertTrue(next.allSatisfy { [1, 3, 5].contains($0.weekday) })
            let all = done + next.compactMap { demo.workout(for: train, on: $0)?.title }
            XCTAssertEqual(all.count, done.count + 12)
            for (x, y) in zip(all, all.dropFirst()) { XCTAssertNotEqual(x, y, day.key) }
        }
    }

    func testCheckInsAreHonestAboutNotifications() async throws {
        let soon: JSON = ["at": .string(Dates.iso(.now.addingTimeInterval(86400))), "message": "How'd it go?"]
        let off = await box.call("schedule_check_in", soon)
        XCTAssertTrue(off.outcome.result.text.contains("next open"), off.outcome.result.text)
        XCTAssertTrue(off.outcome.activity?.text.contains("notifications are off") ?? false)
        XCTAssertTrue(Snapshot(store: store).brief.contains("notifications no"))
        store.updatePrefs { $0.notifications = true }
        let on = await box.call("schedule_check_in", soon)
        XCTAssertFalse(on.outcome.result.text.contains("next open"))
        XCTAssertTrue(on.outcome.activity?.text.hasPrefix("Check-in set for") ?? false)
    }

    func testDataSurvivesARestart() async throws {
        let records = try RecordStore(name: nil)
        let a = Store(records: records)
        _ = await Toolbox(store: a, services: ToolServices()).call("set_plan", DemoData.plan)
        try a.startWorkout(a.workout("full-a")!)
        try a.updateSession { $0.mark($0.current!.id, .done) }
        a.ownBadDay()
        let b = Store(records: records)
        XCTAssertEqual(b.plan?.commitments, a.plan?.commitments)
        XCTAssertEqual(b.plan?.workouts, a.plan?.workouts)
        XCTAssertEqual(b.plan?.nutrition, a.plan?.nutrition)
        XCTAssertEqual(b.activeSession?.doneCount, 1)
        XCTAssertNotNil(b.honestDays[.today])
        XCTAssertEqual(b.entries.count, a.entries.count)
    }

    func testLeavingTheDemoKeepsRealPhotos() throws {
        // Each account and the demo have their own folder, and the app changes folders with them.
        defer { AttachmentFiles.use(String(Sandbox.suffix.dropFirst())) }
        AttachmentFiles.use("unit-account")
        let real = try AttachmentFiles.save(Data([1]), kind: .image, name: "real", mime: "image/jpeg")
        AttachmentFiles.use("unit-demo")
        let fake = try AttachmentFiles.save(Data([2]), kind: .image, name: "demo", mime: "image/jpeg")
        let demo = Store(records: try RecordStore(name: nil), isDemo: true)
        demo.appendChat(ChatMessage(role: .user, text: "", attachments: [fake]))
        demo.wipe()
        XCTAssertNil(AttachmentFiles.data(fake.id))
        XCTAssertTrue(demo.chat.isEmpty)
        AttachmentFiles.use("unit-account")
        XCTAssertNotNil(AttachmentFiles.data(real.id))
        AttachmentFiles.delete([real.id])
    }

    /// The tap-through tests lean on this, so they pass on rest days and weekends too.
    func testTheDemoPlanCanBeMadeDueOnAnyWeekday() async throws {
        for weekday in 1...7 {
            let demo = Store(records: try RecordStore(name: nil), isDemo: true)
            _ = await Toolbox(store: demo, services: ToolServices()).call("set_plan", DemoData.due(on: weekday))
            let day = (0..<7).map { Day.today.adding($0) }.first { $0.weekday == weekday }!
            XCTAssertEqual(Set(demo.pieces(on: day).map(\.commitment.id)), ["train", "protein", "walk", "sleep"], day.key)
        }
    }

    func testDemoHistoryIsImperfectAndOnlyInDemo() async throws {
        await ok("set_plan", DemoData.plan)
        DemoData.seedHistory(store)
        XCTAssertTrue(store.entries.isEmpty, "never seed a real store")
        let demo = Store(records: try RecordStore(name: nil), isDemo: true)
        _ = await Toolbox(store: demo, services: ToolServices()).call("set_plan", DemoData.plan)
        DemoData.seedHistory(demo)
        let r = demo.engine().reliability().rate!
        XCTAssertTrue((0.7..<1).contains(r), "\(r)")
        XCTAssertFalse(demo.sessions.isEmpty)
    }
}

/// Plays back canned replies and records what it was sent.
@MainActor
final class Script {
    var replies: [Result<ModelReply, Error>], requests: [JSON] = []
    init(_ r: [Result<ModelReply, Error>]) { replies = r }
    func next(_ request: JSON) throws -> ModelReply {
        requests.append(request)
        guard !replies.isEmpty else { return ModelReply(content: [["type": "text", "text": "ok"]], stopReason: "end_turn") }
        return try replies.removeFirst().get()
    }
}
struct ScriptedClient: ModelClient {
    let script: Script
    func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply { try await script.next(request) }
}

/// Sends a reply piece by piece through the real parser, and lets the screen catch up after each piece.
struct StreamingClient: ModelClient {
    /// Several lists: the connection drops at the end of each one but the last.
    let attempts: [[JSON]]
    let seen: @MainActor @Sendable () -> Void
    /// Hands over the callback, to try an update that turns up too late.
    var keep: @MainActor @Sendable (@escaping @Sendable (StreamUpdate) -> Void) -> Void = { _ in }

    func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply {
        await keep(onUpdate)
        var last = StreamAccumulator()
        for events in attempts {
            last = StreamAccumulator()
            for e in events {
                if let u = try last.consume(e) { onUpdate(u) }
                for _ in 0..<20 { await Task.yield() }
                await seen()
            }
        }
        return try last.reply()
    }

    static func events(_ blocks: [JSON], stop: String? = "end_turn") -> [JSON] {
        var out: [JSON] = []
        for (i, b) in blocks.enumerated() {
            guard let t = b["text"]?.string else { out.append(["type": "content_block_start", "index": .num(i), "content_block": b]); continue }
            out.append(["type": "content_block_start", "index": .num(i), "content_block": ["type": "text", "text": ""]])
            for c in t { out.append(["type": "content_block_delta", "index": .num(i), "delta": ["type": "text_delta", "text": .string(String(c))]]) }
        }
        if let stop { out += [["type": "message_delta", "delta": ["stop_reason": .string(stop)]], ["type": "message_stop"]] }
        return out
    }
}

@MainActor
final class EngineTests: XCTestCase {
    /// Everything on screen from the coach, written or being written, after every piece of a reply.
    private func watch(_ attempts: [[JSON]]) async throws -> (states: [[ChatMessage]], final: [ChatMessage]) {
        final class Box { var coach: CoachEngine?; var states: [[ChatMessage]] = [] }
        let store = Store(records: try RecordStore(name: nil)), box = Box()
        nonisolated(unsafe) let b = box
        let client = StreamingClient(attempts: attempts, seen: { b.states.append(store.chat.filter { $0.role == .coach } + (b.coach?.writing ?? [])) })
        box.coach = CoachEngine(store: store, client: client)
        box.coach!.send("hi")
        await box.coach!.settle()
        XCTAssertTrue(box.coach!.writing.isEmpty, "Nothing is left over once it's posted")
        return (box.states, store.chat.filter { $0.role == .coach })
    }
    /// Text on screen only grows, and finishing changes nothing at all.
    private func checkSteady(_ r: (states: [[ChatMessage]], final: [ChatMessage]), file: StaticString = #filePath, line: UInt = #line) {
        for (a, b) in zip(r.states, r.states.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.map(\.text).joined().count, a.map(\.text).joined().count, "Text went away", file: file, line: line)
            XCTAssertEqual(Array(b.map(\.id).prefix(a.count)), a.map(\.id), "A bubble was swapped for another", file: file, line: line)
        }
        XCTAssertEqual(r.states.last?.map(\.id), r.final.map(\.id), "Finishing replaced the bubbles", file: file, line: line)
        XCTAssertEqual(r.states.last?.map(\.text), r.final.map(\.text), file: file, line: line)
    }

    func testAReplyInManyBlocksNeverLosesText() async throws {
        let blocks = [text("Let me check."), ["type": "server_tool_use", "id": "s", "name": "web_search", "input": [:]], text("Short version: "), text("it works"), text(".\n\nTake it daily, **any** time.")]
        let r = try await watch([StreamingClient.events(blocks)])
        checkSteady(r)
        XCTAssertEqual(r.final.map(\.text), ["Let me check.", "Short version: it works.", "Take it daily, any time."])
    }

    func testADroppedConnectionKeepsWhatWasWritten() async throws {
        let whole = StreamingClient.events([text("Monday stays heavy.\n\nWalks stay too.")])
        checkSteady(try await watch([Array(whole.prefix(16)), whole]))
    }

    func testALateUpdateDoesNotRepeatAMessage() async throws {
        final class Box { var late: (@Sendable (StreamUpdate) -> Void)? }
        let store = Store(records: try RecordStore(name: nil)), box = Box()
        nonisolated(unsafe) let b = box
        let coach = CoachEngine(store: store, client: StreamingClient(attempts: [StreamingClient.events([text("Done.")])], seen: {}, keep: { b.late = $0 }))
        coach.send("hi")
        await coach.settle()
        box.late?(.text("Done. And more"))
        for _ in 0..<20 { await Task.yield() }
        XCTAssertTrue(coach.writing.isEmpty)
        XCTAssertEqual(store.chat.filter { $0.role == .coach }.map(\.text), ["Done."])
    }

    private func text(_ s: String) -> JSON { ["type": "text", "text": .string(s)] }
    private func tool(_ name: String, _ input: JSON, id: String = "t1") -> JSON { ["type": "tool_use", "id": .string(id), "name": .string(name), "input": input] }
    private func make(_ r: [Result<ModelReply, Error>]) throws -> (Store, CoachEngine, Script) {
        let s = Store(records: try RecordStore(name: nil)), script = Script(r)
        return (s, CoachEngine(store: s, client: ScriptedClient(script: script)), script)
    }

    func testToolLoopRunsAndRepliesInOrder() async throws {
        let thinking: JSON = ["type": "thinking", "thinking": "", "signature": "abc"]
        let (store, coach, script) = try make([
            .success(.init(content: [thinking, text("On it."), tool("update_profile", ["goals": [["title": "Squat 100"]]])], stopReason: "tool_use")),
            .success(.init(content: [text("Saved.\n\nLet's go.")], stopReason: "end_turn")),
        ])
        coach.send("I want to squat 100")
        await coach.settle()
        XCTAssertEqual(store.profile.goals.map(\.title), ["Squat 100"])
        XCTAssertEqual(store.chat.filter { $0.role == .coach }.map(\.text), ["On it.", "Saved.", "Let's go."])
        XCTAssertEqual(script.requests.count, 2)
        let m = script.requests[1]["messages"]!.array!
        XCTAssertEqual(m[1]["content"]?.array?.first?["signature"]?.string, "abc", "thinking goes back untouched")
        XCTAssertEqual(m[2]["content"]?.array?.count, 1, "tool results travel alone")
        XCTAssertEqual(m[2]["content"]?.array?.first?["tool_use_id"]?.string, "t1")
        XCTAssertEqual(script.requests[0]["messages"]!.array!.first, m.first, "earlier turns are never rewritten")
    }

    func testBadToolCallIsReportedToTheModel() async throws {
        let (store, coach, script) = try make([
            .success(.init(content: [tool("log_promise", ["promise_id": "ghost", "status": "kept"])], stopReason: "tool_use")),
            .success(.init(content: [text("My bad.")], stopReason: "end_turn")),
        ])
        coach.send("log it")
        await coach.settle()
        XCTAssertEqual(script.requests[1]["messages"]!.array!.last?["content"]?.array?.first?["is_error"]?.bool, true)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(store.chat.contains { $0.role == .activity }, "a failed action is never shown as done")
    }

    private let goals: JSON = ["question": "What are we after?", "options": ["Get stronger", "Lose fat"], "multiple": true]

    /// The bug that hid the first question's choices: the coach texted again after asking.
    func testQuestionKeepsItsChoicesWhenTheCoachKeepsTalking() async throws {
        let (store, coach, script) = try make([.success(.init(content: [text("Hey."), tool("ask", goals)], stopReason: "tool_use")), .success(.init(content: [text("Pick as many as you like.")], stopReason: "end_turn"))])
        coach.notify("Someone new")
        await coach.settle()
        XCTAssertEqual(script.requests.count, 1, "once it has asked, it's their turn")
        XCTAssertEqual(store.openQuestion?.question?.options, ["Get stronger", "Lose fat"])
        store.appendChat(ChatMessage(role: .coach, text: "Pick as many as you like."))
        XCTAssertEqual(store.openQuestion?.question?.options.count, 2, "a later text must not take the choices away")
        coach.send("Get stronger, Lose fat")
        XCTAssertNil(store.openQuestion)
        await coach.settle()
        XCTAssertEqual(script.requests[1]["messages"]!.array!.last?["content"]?.array?.last?["text"]?.string, "Get stronger, Lose fat")
        XCTAssertNil(coach.failure)
    }

    func testQuestionWithoutUsableChoicesGoesBackToTheCoach() async throws {
        let bad: [JSON] = [["question": "Pick some", "multiple": true], ["question": "Pick", "options": []], ["question": "Pick", "options": ["", "  ", "Yes"]], ["question": "Pick", "options": ["Same", "Same"]], ["question": "Pick", "options": "Yes, No"], ["question": "Pick", "options": [["label": "Yes"]]]]
        for input in bad {
            let (store, coach, script) = try make([.success(.init(content: [tool("ask", input)], stopReason: "tool_use")), .success(.init(content: [tool("ask", goals, id: "t2")], stopReason: "tool_use"))])
            coach.notify("Someone new")
            await coach.settle()
            XCTAssertEqual(script.requests[1]["messages"]!.array!.last?["content"]?.array?.first?["is_error"]?.bool, true, input.text)
            XCTAssertEqual(store.chat.filter { $0.question != nil }.count, 1, "only the good question is shown")
            XCTAssertEqual(store.openQuestion?.question?.options.count, 2)
        }
        let (store, coach, _) = try make([.success(.init(content: [tool("ask", ["question": "What's your name?"])], stopReason: "tool_use"))])
        coach.notify("Someone new")
        await coach.settle()
        XCTAssertEqual(store.openQuestion?.question?.options, [], "an open question is fine")
        XCTAssertEqual(store.openQuestion?.question?.multiple, false)
    }

    func testClosingTheAppMidReplyOffersToTryAgain() async throws {
        let store = Store(records: try RecordStore(name: nil))
        let first = CoachEngine(store: store, client: ScriptedClient(script: Script([.failure(CancellationError())])))
        first.send("you there?")
        await first.settle()
        let script = Script([])
        let second = CoachEngine(store: store, client: ScriptedClient(script: script))
        XCTAssertNotNil(second.failure)
        second.retry()
        await second.settle()
        XCTAssertEqual(store.chat.map(\.text), ["you there?", "ok"])
    }

    /// A tool turned the coach down and it went quiet. They asked for something, so they hear about it.
    func testATurnedDownCoachNeverLeavesThemWithNothing() async throws {
        let long = JSON.string(LongText.words(300)), refused = tool("set_nutrition", ["nutrition": ["summary": long]])
        let (store, coach, _) = try make([.success(.init(content: [refused], stopReason: "tool_use")), .success(.init(content: [], stopReason: "end_turn"))])
        coach.send("sort my food out"); await coach.settle()
        XCTAssertEqual(store.chat.map(\.role), [.user, .notice])
        // If it keeps trying, the third goes in and that's what they get.
        let (other, second, _) = try make((1...3).map { _ in .success(.init(content: [refused], stopReason: "tool_use")) } + [.success(.init(content: [text("done")], stopReason: "end_turn"))])
        second.send("sort my food out"); await second.settle()
        XCTAssertEqual(other.plan?.nutrition?.summary, LongText.words(300)); XCTAssertEqual(other.chat.last?.text, "done")
    }

    func testFailureCanBeRetriedWithoutLosingTheMessage() async throws {
        let (store, coach, script) = try make([.failure(URLError(.notConnectedToInternet)), .success(.init(content: [text("Back.")], stopReason: "end_turn"))])
        coach.send("hey")
        await coach.settle()
        XCTAssertNotNil(coach.failure)
        coach.retry()
        await coach.settle()
        XCTAssertNil(coach.failure)
        XCTAssertEqual(store.chat.map(\.text), ["hey", "Back."])
        XCTAssertEqual(script.requests[0]["messages"], script.requests[1]["messages"])
    }

    /// Everything sent goes along with each message after it. One bad file must not take the whole chat with it.
    func testAFileThatIsTurnedDownDoesntEndTheChat() async throws {
        func files(_ r: JSON) -> Int { r["messages"]?.array?.flatMap { $0["content"]?.array ?? [] }.count { $0["source"] != nil } ?? 0 }
        let bad = ClaudeError.http(status: 400, type: "invalid_request_error", message: "Could not process PDF"), big = ClaudeError.http(status: 413, type: "request_too_large", message: "That's too much for one message. Try fewer photos.")
        let pdf = try AttachmentFiles.save(Data("not a pdf".utf8), kind: .pdf, name: "Blood test.pdf", mime: "application/pdf")
        defer { AttachmentFiles.delete([pdf.id]) }

        // A damaged one: the coach hears that it's missing and answers.
        var (store, coach, script) = try make([.failure(bad), .success(.init(content: [text("That file didn't open.")], stopReason: "end_turn")), .success(.init(content: [text("Yes.")], stopReason: "end_turn"))])
        coach.send("what do you think?", attachments: [pdf]); await coach.settle()
        XCTAssertNil(coach.failure); XCTAssertEqual(store.chat.last?.text, "That file didn't open.")
        XCTAssertEqual(script.requests.map(files), [1, 0]); XCTAssertTrue(script.requests[1].text.contains("couldn't be opened")); XCTAssertTrue(script.requests[1].text.contains("what do you think?"))
        coach.send("still there?"); await coach.settle()
        XCTAssertEqual(store.chat.last?.text, "Yes."); XCTAssertEqual(files(script.requests[2]), 0)

        // Too much together with an earlier one: a fresh thread leaves that behind, and keeps the new one.
        (store, coach, script) = try make([.success(.init(content: [text("Got it.")], stopReason: "end_turn")), .failure(big), .success(.init(content: [text("Got both.")], stopReason: "end_turn"))])
        coach.send("one", attachments: [pdf]); await coach.settle()
        coach.send("two", attachments: [pdf]); await coach.settle()
        XCTAssertEqual(store.chat.last?.text, "Got both."); XCTAssertEqual(script.requests.map(files), [1, 2, 1])

        // Too much by itself, whatever is tried: it stops, says why, and the next message works.
        (store, coach, script) = try make([.failure(big), .failure(big), .success(.init(content: [text("Too big for me.")], stopReason: "end_turn"))])
        coach.send("all of it", attachments: [pdf]); await coach.settle()
        XCTAssertEqual(store.chat.last?.text, "Too big for me."); XCTAssertEqual(script.requests.map(files), [1, 1, 0])

        // Without a file there's nothing to leave out, so it isn't tried over and over.
        (store, coach, script) = try make([.failure(bad)])
        coach.send("hey"); await coach.settle()
        XCTAssertNotNil(coach.failure); XCTAssertEqual(script.requests.count, 1)
    }

    /// Stopped in the middle of something slow, like reading Health. What was on its way must not land in the next conversation.
    func testStoppingLeavesNothingBehind() async throws {
        let store = Store(records: try RecordStore(name: nil))
        store.updatePrefs { $0.healthConnected = true }
        let script = Script([.success(.init(content: [tool("read_health", ["metrics": ["steps"], "days": 7])], stopReason: "tool_use")), .success(.init(content: [text("Hi again.")], stopReason: "end_turn"))])
        let (reached, reach) = AsyncStream.makeStream(of: Void.self), (gate, open) = AsyncStream.makeStream(of: Void.self)
        let coach = CoachEngine(store: store, client: ScriptedClient(script: script), services: ToolServices(readHealth: { _, _ in reach.finish(); for await _ in gate {}; return [:] }))
        coach.send("how did I sleep?")
        for await _ in reached {}
        coach.startOver(); XCTAssertFalse(coach.isWorking)
        coach.send("hello"); await coach.settle()
        open.finish(); try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(store.chat.map(\.text), ["hello", "Hi again."])
        XCTAssertEqual(store.records.all(.wire, as: CoachEngine.WireRow.self).count, 2, "Only the new conversation")
        XCTAssertFalse(coach.isWorking); XCTAssertNil(coach.failure)
    }

    func testALongThreadStartsFreshAfterABreakAndKeepsWhatMatters() async throws {
        let usual = CoachEngine.tokensAfterBreak
        CoachEngine.tokensAfterBreak = 50_000
        defer { CoachEngine.tokensAfterBreak = usual }
        let now = Date.now, ago = { (m: Double) in now.addingTimeInterval(-m * 60) }
        XCTAssertFalse(CoachEngine.startsFresh(tokens: 60_000, last: ago(4), now: now), "still loaded")
        XCTAssertTrue(CoachEngine.startsFresh(tokens: 60_000, last: ago(6), now: now))
        XCTAssertFalse(CoachEngine.startsFresh(tokens: 40_000, last: ago(600), now: now), "short enough to load again")
        XCTAssertTrue(CoachEngine.startsFresh(tokens: 160_000, last: now, now: now))
        XCTAssertTrue(CoachEngine.startsFresh(tokens: 60_000, last: nil, now: now), "saved by an older version")

        let (store, coach, script) = try make([.success(.init(content: [text("Noted.")], stopReason: "end_turn", inputTokens: 60_000))])
        coach.send("my left knee is bad"); await coach.settle()
        store.updateProfile { $0.facts = [.init(text: "Allergic to peanuts")] }
        coach.send("still there?"); await coach.settle()
        XCTAssertEqual(script.requests.last?["messages"]?.array?.count, 3, "no break, so it carries on")

        // The same thread, but the last answer was a while ago.
        let context = store.records.container.mainContext, row = try XCTUnwrap(context.fetch(FetchDescriptor<Record>()).first { $0.kind == "thread" })
        var saved = try JSON(parsing: row.payload)
        saved["tokens"] = 60_000; saved["last"] = nil
        row.payload = saved.data; try context.save()
        store.appendChat(ChatMessage(role: .coach, text: "Which day?", question: .init(options: ["Monday", "Friday"], answered: true)))
        let (later, next) = reopen(store)
        later.send("the second one"); await later.settle()
        let sent = try XCTUnwrap(next.requests.first?["messages"]?.array)
        XCTAssertEqual(sent.count, 1)
        for kept in ["my left knee is bad", "Allergic to peanuts", "Which day? [choices: Monday / Friday]", "the second one"] { XCTAssertTrue(sent[0].text.contains(kept), kept) }
    }

    func testTheCoachHearsWhatChangedAndNotAllOfItAgain() async throws {
        let (store, coach, script) = try make([])
        _ = await Toolbox(store: store, services: ToolServices()).call("set_plan", DemoData.plan)
        try store.startWorkout(try XCTUnwrap(store.plan?.workouts.first))
        func heard() throws -> String { try XCTUnwrap(script.requests.last?["messages"]?.array?.last?["content"]?.array?.compactMap { $0["text"]?.string }.first { $0.hasPrefix("<app_snapshot>") }) }
        coach.send("hey"); await coach.settle()
        let all = try heard()
        for b in store.activeSession!.blocks { for e in b.exercises { XCTAssertTrue(all.contains(e.name), e.name) } }

        // One set done, and something new about them.
        let done = try XCTUnwrap(store.activeSession?.current), other = try XCTUnwrap(store.activeSession?.blocks.flatMap(\.exercises).last)
        XCTAssertNotEqual(done.exercise.id, other.id)
        try store.updateSession { _ = $0.mark(done.id, .done) }
        store.updateProfile { $0.facts = [.init(text: "Allergic to peanuts")] }
        coach.send("done"); await coach.settle()
        let news = try heard()
        XCTAssertTrue(news.contains("Now: ")); XCTAssertTrue(news.contains("Allergic to peanuts")); XCTAssertTrue(news.contains(done.exercise.id)); XCTAssertFalse(news.contains(other.id))
        XCTAssertFalse(news.contains("\nPlan: "), "the plan is as it was")
        print("snapshot bytes: all \(all.utf8.count), after a set \(news.utf8.count)")

        // Something that's gone is said, not left to be noticed.
        store.updateProfile { $0.facts = [] }
        _ = try store.finishSession()
        coach.send("finished"); await coach.settle()
        let after = try heard(), gone = try XCTUnwrap(after.split(separator: "\n").first { $0.hasPrefix("No longer so: ") })
        XCTAssertTrue(gone.contains("Memory")); XCTAssertTrue(gone.contains("LIVE WORKOUT"))

        // It goes on after the app was closed, and a fresh thread hears everything.
        let (later, next) = reopen(store)
        later.send("still there?"); await later.settle()
        XCTAssertTrue(next.requests[0]["messages"]!.array!.last!.text.contains("The rest is as it was."))
        later.startOver()
        later.send("hello"); await later.settle()
        XCTAssertFalse(next.requests.last!.text.contains("The rest is as it was.")); XCTAssertTrue(next.requests.last!.text.contains("Person: "))
    }

    /// What was turned down is taken back out, so what it said about the app has to be said again.
    func testATurnThatIsTakenBackDoesntCountAsHeard() async throws {
        let (store, coach, script) = try make([.success(.init(content: [text("Hi.")], stopReason: "end_turn")), .success(.init(content: [], stopReason: "refusal"))])
        coach.send("hey"); await coach.settle()
        store.updateProfile { $0.facts = [.init(text: "Allergic to peanuts")] }
        coach.send("no"); await coach.settle()
        coach.send("again"); await coach.settle()
        XCTAssertTrue(script.requests.last!["messages"]!.array!.last!.text.contains("Allergic to peanuts"))
    }

    private struct Reader: ModelClient {
        let script: Script, read: Script
        /// How many times it's still loaded.
        let times: Int
        func send(_ request: JSON, onUpdate: @escaping @Sendable (StreamUpdate) -> Void) async throws -> ModelReply { try await script.next(request) }
        func keepLoaded(_ request: JSON) async -> Bool { await MainActor.run { read.requests.append(request); return read.requests.count < times } }
    }

    /// A pause between sets is often longer than Claude keeps a thread.
    func testAWorkoutKeepsTheThreadLoaded() async throws {
        let usual = CoachEngine.keepEvery
        CoachEngine.keepEvery = 0.05
        defer { CoachEngine.keepEvery = usual }
        func talk(_ isTraining: Bool, times: Int = 3) async throws -> (Script, Script) {
            let script = Script([]), read = Script([]), coach = CoachEngine(store: Store(records: try RecordStore(name: nil)), client: Reader(script: script, read: read, times: times))
            coach.isWorthKeeping = { isTraining }
            coach.send("hey"); await coach.settle()
            try await Task.sleep(for: .seconds(1))
            coach.stop()
            return (script, read)
        }
        var (script, read) = try await talk(true)
        XCTAssertEqual(read.requests.count, 3, "it stops once Claude no longer had it")
        XCTAssertEqual(script.requests.count, 1)
        for r in read.requests { XCTAssertEqual(r, script.requests[0], "anything else would load it anew") }
        (script, read) = try await talk(true, times: 1000)
        XCTAssertEqual(read.requests.count, CoachEngine.mostKept)
        (script, read) = try await talk(false)
        XCTAssertTrue(read.requests.isEmpty, "only in a workout")
    }

    /// Ten quiet minutes in a workout aren't a break, as long as Claude still has the thread.
    func testAThreadThatWasKeptLoadedCarriesOn() async throws {
        let usual = CoachEngine.keepEvery
        CoachEngine.keepEvery = 0.2
        defer { CoachEngine.keepEvery = usual }
        for isTraining in [true, false] {
            let script = Script([.success(.init(content: [text("Go.")], stopReason: "end_turn", inputTokens: CoachEngine.tokensAfterBreak + 1))]), read = Script([])
            let coach = CoachEngine(store: Store(records: try RecordStore(name: nil)), client: Reader(script: script, read: read, times: 1000))
            coach.isWorthKeeping = { isTraining }
            coach.send("hey"); await coach.settle()
            try await Task.sleep(for: .seconds(1))
            XCTAssertEqual(read.requests.isEmpty, !isTraining)
            coach.pretend(answered: .now - 600, asked: .now - (isTraining ? 60 : 600))
            coach.send("done"); await coach.settle()
            XCTAssertEqual(script.requests.last?["messages"]?.array?.count, isTraining ? 3 : 1)
            coach.stop()
        }
    }

    /// The app closing is a new engine on the same store.
    private func reopen(_ store: Store, _ r: [Result<ModelReply, Error>] = []) -> (CoachEngine, Script) {
        let s = Script(r)
        return (CoachEngine(store: store, client: ScriptedClient(script: s)), s)
    }

    func testClosingAfterTheCoachSaidSomethingStillOffersToCarryOn() async throws {
        let (store, coach, _) = try make([
            .success(.init(content: [text("Got it. Building it now."), tool("set_plan", DemoData.plan)], stopReason: "tool_use")), .failure(CancellationError()),
        ])
        coach.send("Nope, all good")
        await coach.settle()
        XCTAssertNotNil(store.plan)
        let (again, script) = reopen(store, [.success(.init(content: [tool("finish_onboarding", [:], id: "t2")], stopReason: "tool_use"))])
        XCTAssertNotNil(again.failure, "the plan is half done, so there has to be a way on")
        again.retry()
        await again.settle()
        XCTAssertTrue(store.isRevealing)
        XCTAssertEqual(store.commitments.count, 4)
        XCTAssertTrue(store.planVersions.isEmpty, "the plan was saved once")
        XCTAssertEqual(script.requests.first?["messages"]?.array?.count, 3)
        XCTAssertNil(again.failure)
    }

    func testFirstHelloCanBeTriedAgainAfterARelaunch() async throws {
        let (store, coach, _) = try make([.failure(URLError(.notConnectedToInternet))])
        coach.notify("Someone new")
        await coach.settle()
        let (again, _) = reopen(store, [.success(.init(content: [text("Hey."), tool("ask", goals)], stopReason: "tool_use"))])
        XCTAssertNotNil(again.failure)
        again.retry()
        await again.settle()
        XCTAssertEqual(store.openQuestion?.question?.options.count, 2)
        XCTAssertNil(reopen(store).0.failure, "waiting for their answer isn't a failure")
    }

    func testAMessageSentWhileTheCoachWasBusyIsNotLost() async throws {
        let store = Store(records: try RecordStore(name: nil))
        let coach = CoachEngine(store: store, client: DemoModel(pace: 1))
        coach.send("Bad knee")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(coach.isWorking)
        coach.send("And my back")
        coach.stop()
        await coach.settle()
        let (again, script) = reopen(store)
        XCTAssertNotNil(again.failure)
        again.retry()
        await again.settle()
        let sent = script.requests.last?["messages"]?.text ?? ""
        XCTAssertTrue(sent.contains("Bad knee"))
        XCTAssertEqual(sent.components(separatedBy: "And my back").count, 2, sent)
        XCTAssertEqual(store.chat.filter { $0.role == .user }.count, 2)
        XCTAssertNil(reopen(store).0.failure)
    }

    func testAnUnansweredEventIsNotShownAsAFailure() async throws {
        let (store, coach, _) = try make([.failure(CancellationError())])
        store.updateProfile { $0.onboarded = true }
        coach.notify("A new day.")
        await coach.settle()
        XCTAssertNil(reopen(store).0.failure)
    }

    func testRefusalLeavesACleanTranscript() async throws {
        let (store, coach, script) = try make([.success(.init(content: [], stopReason: "refusal")), .success(.init(content: [text("Sure.")], stopReason: "end_turn"))])
        coach.send("one")
        await coach.settle()
        XCTAssertEqual(store.chat.last?.role, .notice)
        coach.send("two")
        await coach.settle()
        XCTAssertEqual(script.requests[1]["messages"]!.array!.count, 1)
    }

    func testQuietReplyShowsNothing() async throws {
        let (store, coach, _) = try make([.success(.init(content: [text("[quiet]")], stopReason: "end_turn"))])
        coach.notify("A new day.")
        await coach.settle()
        XCTAssertTrue(store.chat.isEmpty)
    }

    func testConversationSurvivesARestart() async throws {
        let store = Store(records: try RecordStore(name: nil))
        let first = CoachEngine(store: store, client: ScriptedClient(script: Script([])))
        first.send("remember me")
        await first.settle()
        let script = Script([])
        let second = CoachEngine(store: store, client: ScriptedClient(script: script))
        second.send("still there?")
        await second.settle()
        XCTAssertEqual(script.requests[0]["messages"]!.array!.count, 3)
    }

    func testDemoCoachOnboardsFromStartToFinish() async throws {
        let store = Store(records: try RecordStore(name: nil), isDemo: true)
        let coach = CoachEngine(store: store, client: DemoModel(pace: 0))
        coach.notify("Someone new just opened the app.")
        await coach.settle()
        for _ in 0..<5 {
            let q = try XCTUnwrap(store.chat.last { $0.question != nil }?.question)
            XCTAssertFalse(q.answered)
            coach.send(q.options[0])
            await coach.settle()
        }
        XCTAssertTrue(store.isRevealing)
        XCTAssertEqual(store.plan?.workouts.count, 2)
        XCTAssertNil(coach.failure)
    }

    func testDemoCoachSwapsMidWorkout() async throws {
        let store = Store(records: try RecordStore(name: nil), isDemo: true)
        _ = await Toolbox(store: store, services: ToolServices()).call("set_plan", DemoData.plan)
        store.updateProfile { $0.onboarded = true; $0.committed = true }
        try store.startWorkout(store.workout("full-a")!)
        for _ in 0..<3 { try store.updateSession { $0.mark($0.current!.id, .done); $0.timer = nil } }
        XCTAssertEqual(store.activeSession?.current?.exercise.name, "Goblet squat")
        let coach = CoachEngine(store: store, client: DemoModel(pace: 0))
        coach.send("Something hurts")
        await coach.settle()
        XCTAssertEqual(store.activeSession?.current?.exercise.name, "Glute bridge")
        XCTAssertEqual(store.activeSession?.doneCount, 3)
    }
}

final class PieceTests: XCTestCase {
    func testJSONKeepsOrderAndRoundTrips() throws {
        let s = #"{"z":1,"a":[true,null,"é\n\"x\"",-2.5e3],"m":{"b":{},"a":[]}}"#
        let j = try JSON(parsing: s)
        XCTAssertEqual(j.members?.map(\.key), ["z", "a", "m"])
        XCTAssertEqual(try JSON(parsing: j.text), j)
        for bad in ["{", "[1,]", "{\"a\":1,}", "01", "\"\u{01}\"", "nul", "{} x"] { XCTAssertThrowsError(try JSON(parsing: bad), bad) }
    }

    func testStreamRebuildsBlocks() throws {
        var a = StreamAccumulator()
        let events = [
            #"{"type":"message_start","message":{"usage":{"input_tokens":10,"cache_read_input_tokens":90}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}"#,
            #"{"type":"content_block_stop","index":0}"#,
            #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"He"}}"#,
            #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"y"}}"#,
            #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t","name":"ask","input":{}}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"a\":"}}"#,
            #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"1}"}}"#,
            #"{"type":"content_block_stop","index":2}"#,
            #"{"type":"content_block_start","index":3,"content_block":{"type":"tool_use","id":"u","name":"ask","input":{}}}"#,
            #"{"type":"content_block_delta","index":3,"delta":{"type":"input_json_delta","partial_json":"{\"a\":"}}"#,
            #"{"type":"content_block_stop","index":3}"#,
            #"{"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{}}"#,
        ]
        for e in events { _ = try a.consume(JSON(parsing: e)) }
        XCTAssertThrowsError(try a.reply(), "a cut-off stream is never treated as whole")
        _ = try a.consume(JSON(parsing: #"{"type":"message_stop"}"#))
        let r = try a.reply()
        XCTAssertEqual(r.content[0]["signature"]?.string, "sig")
        XCTAssertEqual(r.content[1]["text"]?.string, "Hey")
        XCTAssertEqual(r.content[2]["input"]?["a"]?.int, 1)
        XCTAssertEqual(r.invalidInputs, ["u": "{\"a\":"])
        XCTAssertEqual(r.inputTokens, 100)
    }

    func testEveryMovementIsPhysicallyPossible() {
        for m in MovementLibrary.all {
            XCTAssertFalse(m.steps.isEmpty, m.id)
            XCTAssertFalse(m.primary.isEmpty, m.id)
            for i in 0...40 {
                let s = m.pose(at: Double(m.duration) * Double(i) / 40).solve()
                XCTAssertLessThan(s.error, 0.03, "\(m.id): a hand or foot can't reach")
                for b in s.bones { XCTAssertGreaterThan(b.origin.y, -0.005, "\(m.id): a joint is under the floor") }
            }
        }
    }

    func testOnlyExactExercisesGetADemo() {
        XCTAssertEqual(MovementLibrary.match(name: "Goblet Squats")?.id ?? MovementLibrary.match(name: "goblet squat")?.id, "goblet-squat")
        XCTAssertNil(MovementLibrary.match(name: "Farmer's carry"))
        XCTAssertNil(MovementLibrary.match(name: "Bulgarian ring muscle-up"))
        XCTAssertNil(MovementLibrary.movement("made-up"))
    }

    func testSleepFromTwoSourcesIsCountedOnce() {
        let d = Day("2026-03-03")!, wake = d.date.addingTimeInterval(-5 * 3600)   // 7am
        let a = DateInterval(start: wake.addingTimeInterval(-8 * 3600), end: wake), b = DateInterval(start: wake.addingTimeInterval(-7 * 3600), end: wake)
        XCTAssertEqual(HealthService.sleepHours([a, b])[d] ?? 0, 8, accuracy: 0.01)
    }

    func testJointAngles() {
        let size = CGSize(width: 100, height: 100)
        let a = FormCheck.angles(["leftHip": CGPoint(x: 0.5, y: 0.9), "leftKnee": CGPoint(x: 0.5, y: 0.5), "leftAnkle": CGPoint(x: 0.9, y: 0.5)], size: size)
        XCTAssertEqual(a["left knee"] ?? 0, 90, accuracy: 0.01)
        XCTAssertNil(a["right knee"])
    }
}
