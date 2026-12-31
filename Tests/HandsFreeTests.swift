import AVFoundation
@testable import Coach
import XCTest

@MainActor private final class FakeEars: Ears {
    var heard: (String) -> Void = { _ in }, voice: (Bool) -> Void = { _ in }, changed: () -> Void = {}
    var isOn = false, problem: MicTrouble?, opened = 0
    func open() async -> MicTrouble? { opened += 1; if problem == nil { isOn = true }; return problem }
    func close() { isOn = false }
    func rest() { isOn = false }
}
@MainActor private final class FakeMouth: Mouth {
    var said: [String] = []
    private var waiting: CheckedContinuation<Void, Never>?
    func say(_ text: String) async { said.append(text); await withCheckedContinuation { waiting = $0 } }
    func hush() { let w = waiting; waiting = nil; w?.resume() }
    var isTalking: Bool { waiting != nil }
}

@MainActor final class HandsFreeTests: XCTestCase {
    private var app: AppModel!, ears: FakeEars!, mouth: FakeMouth!, voice: HandsFree!
    private var session: Session { app.store.activeSession! }

    private func begin(_ exercises: [Exercise], prefs: (inout Prefs) -> Void = { _ in }) async {
        voice?.stop(); app?.store.discardSession(); app?.leave()
        ears = .init(); mouth = .init(); voice = HandsFree(ears: ears, mouth: mouth)
        app = AppModel(handsFree: voice)
        app.start(.demo)
        app.store.updatePrefs(prefs)
        app.start(Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: exercises)]))
    }
    private func squat(_ n: Int = 3, rest: Int? = 90) -> Exercise { Exercise(name: "Back squat", sets: (0..<n).map { _ in WorkSet(reps: 8, weight: 155, weightUnit: "lb", rest: rest) }, bar: .init(weight: 45, sides: 2)) }
    /// Lets everything that was set going run.
    private func settle() async { for _ in 0..<30 { await Task.yield() }; try? await Task.sleep(for: .milliseconds(20)) }
    private func finishTalking() async { await settle(); mouth.hush(); await settle() }
    override func tearDown() async throws { voice?.stop(); app?.store.discardSession(); app?.leave(); app = nil }

    func testTheMicIsOffWhileItTalks() async {
        await begin([squat()]); voice.start(); await settle()
        XCTAssertEqual(mouth.said, ["Back squat: 8 reps at 155, with 45 and 10 on each side."])
        XCTAssertFalse(ears.isOn); XCTAssertFalse(voice.micOn); XCTAssertNotNil(voice.saying)
        await finishTalking()
        XCTAssertTrue(ears.isOn); XCTAssertTrue(voice.micOn); XCTAssertNil(voice.saying)
    }

    func testALoggedSetIsReadBackAndCanBeUndone() async {
        await begin([squat()]); voice.start(); await finishTalking()
        ears.heard("6 at 145"); await settle()
        XCTAssertEqual(session.steps[0].set.actualReps, 6); XCTAssertEqual(session.steps[0].set.actualWeight, 145); XCTAssertEqual(session.doneCount, 1)
        XCTAssertEqual(mouth.said.last, "That's 6 at 145. Rest 90 seconds, and load 45 and 10 on each side."); XCTAssertEqual(voice.logged, "6 at 145 logged"); XCTAssertFalse(ears.isOn)
        await finishTalking()
        XCTAssertTrue(voice.micOn)
        ears.heard("undo"); await settle()
        XCTAssertEqual(session.doneCount, 0); XCTAssertNil(voice.logged); XCTAssertEqual(mouth.said.last?.hasPrefix("That's undone."), true)
    }

    func testUnsureLogsNothingUntilAnswered() async {
        await begin([squat()]); voice.start(); await finishTalking()
        ears.heard("eighteen"); await settle()
        XCTAssertEqual(session.doneCount, 0); XCTAssertEqual(voice.choice?.a, 8); XCTAssertEqual(voice.choice?.b, 18); XCTAssertEqual(mouth.said.last, "Was that 8 or 18?")
        await finishTalking(); ears.heard("what a day"); await settle()
        XCTAssertEqual(mouth.said.last, "Was that 8 or 18?"); XCTAssertEqual(mouth.said.count, 3); XCTAssertEqual(session.doneCount, 0)
        await finishTalking(); ears.heard("mm"); await settle()
        XCTAssertEqual(mouth.said.last, "Tap your answer instead."); XCTAssertNil(voice.choice); XCTAssertEqual(session.doneCount, 0)
        await finishTalking(); ears.heard("18"); await settle()
        XCTAssertNil(voice.choice, "it doesn't ask a third time")
        ears.heard("done"); await settle(); XCTAssertEqual(session.doneCount, 1)
    }

    func testTappingAnAnswer() async {
        await begin([squat()]); voice.start(); await finishTalking()
        ears.heard("18 at 135"); await settle(); voice.choose(18); await settle()
        XCTAssertEqual(session.steps[0].set.actualReps, 18); XCTAssertEqual(session.steps[0].set.actualWeight, 135); XCTAssertNil(voice.choice)
    }

    func testTappingDoneCutsItOff() async {
        await begin([squat()]); voice.start(); await settle()
        XCTAssertTrue(mouth.isTalking)
        app.mark(session.current!.id, .done); await settle()
        XCTAssertEqual(mouth.said.count, 2); XCTAssertEqual(mouth.said.last, "Rest 90 seconds."); XCTAssertFalse(ears.isOn)
    }

    func testChangingANumberSaysNothing() async {
        await begin([squat()]); voice.start(); await finishTalking()
        try? app.store.updateSession { $0.adjust($0.current!.id, reps: 9) }; await settle()
        XCTAssertEqual(mouth.said.count, 1); XCTAssertTrue(ears.isOn)
    }

    func testTheMicGoesOffAfterTheLastSet() async {
        await begin([squat(1)]); voice.start(); await finishTalking()
        ears.heard("done"); await settle()
        XCTAssertEqual(mouth.said.last, "That's 8 at 155. That's every set done. Nice work."); XCTAssertFalse(ears.isOn)
        await finishTalking()
        XCTAssertFalse(voice.isOn); XCTAssertFalse(ears.isOn)
    }

    func testStopStopsBoth() async {
        await begin([squat()]); voice.start(); await settle(); voice.stop(); await settle()
        XCTAssertFalse(mouth.isTalking); XCTAssertFalse(ears.isOn); XCTAssertFalse(voice.isOn); XCTAssertEqual(ears.opened, 0)
        voice.start(); await finishTalking(); XCTAssertTrue(ears.isOn); voice.stop(); XCTAssertFalse(ears.isOn); XCTAssertFalse(voice.micOn)
    }

    func testWithoutAMicItStillTalks() async {
        await begin([squat()]); ears.problem = .refused; voice.start(); await finishTalking()
        XCTAssertEqual(voice.trouble, .refused); XCTAssertFalse(voice.micOn)
        app.mark(session.current!.id, .done); await settle(); XCTAssertEqual(mouth.said.last, "Rest 90 seconds.")
    }

    func testTheBarFollowsTheMicNotTheApp() async {
        await begin([squat()]); voice.start(); await finishTalking(); XCTAssertTrue(voice.micOn)
        // A phone call.
        ears.isOn = false; ears.problem = .busy; ears.changed(); XCTAssertFalse(voice.micOn); await settle()
        XCTAssertEqual(voice.trouble, .busy)
        ears.problem = nil; ears.changed(); await settle(); XCTAssertTrue(voice.micOn); XCTAssertNil(voice.trouble)
    }

    func testListenOffMeansTheMicNeverOpens() async {
        await begin([squat()]) { $0.listen = false }; voice.start(); await finishTalking()
        app.mark(session.current!.id, .done); await finishTalking()
        XCTAssertEqual(ears.opened, 0); XCTAssertNil(voice.trouble); XCTAssertEqual(mouth.said.count, 2)
    }

    func testTheCoachCanTurnItOff() async {
        await begin([squat()]); voice.start(); await finishTalking(); XCTAssertTrue(ears.isOn)
        _ = await Toolbox(store: app.store).call("update_settings", ["voice_listens": false]); try? await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(ears.isOn); XCTAssertTrue(voice.isOn)
        _ = await Toolbox(store: app.store).call("update_settings", ["voice_in_workouts": false]); try? await Task.sleep(for: .milliseconds(400))
        XCTAssertFalse(voice.isOn)
    }

    func testNothingListensBehindAChat() async {
        await begin([squat()]); voice.start(); await finishTalking()
        voice.cover(true); XCTAssertFalse(ears.isOn); XCTAssertFalse(voice.micOn)
        app.mark(session.current!.id, .done); await settle(); XCTAssertEqual(mouth.said.count, 1); XCTAssertFalse(ears.isOn)
        voice.cover(false); await settle(); XCTAssertTrue(voice.micOn)
    }

    func testStartsWithEveryWorkoutOnlyWhenAsked() async {
        await begin([squat()]); XCTAssertFalse(voice.isOn)
        await begin([squat()]) { $0.voiceAlways = true }; XCTAssertTrue(voice.isOn)
        voice.stop(); app.mark(session.current!.id, .done); XCTAssertFalse(voice.isOn, "off stays off")
        await begin([squat()]) { $0.voiceAlways = true; $0.voice = false }; XCTAssertFalse(voice.isOn)
    }

    func testAHoldIsCountedDown() async {
        await begin([Exercise(name: "Plank", sets: [WorkSet(seconds: 7, rest: 30), WorkSet(seconds: 7)])]); voice.start(); await settle()
        XCTAssertEqual(mouth.said.last, "Plank: hold for 7 seconds. Say start when you're ready.")
        await finishTalking(); ears.heard("start"); await settle()
        XCTAssertEqual(session.timer?.kind, .hold); XCTAssertEqual(mouth.said.last, "Hold for 7 seconds.")
        try? app.store.updateSession { $0.timer = .init(kind: .hold, setID: $0.current!.id, startedAt: .now.addingTimeInterval(-3), endsAt: .now.addingTimeInterval(4)) }
        for _ in 0..<44 where session.timer?.kind == .hold { mouth.hush(); try? await Task.sleep(for: .milliseconds(100)); XCTAssertFalse(ears.isOn && voice.saying != nil) }
        await settle()
        XCTAssertEqual(mouth.said.suffix(5), ["4", "3", "2", "1", "Rest 30 seconds."]); XCTAssertEqual(session.doneCount, 1)
    }

    func testRestOverIsSaid() async {
        await begin([squat()]); app.mark(session.current!.id, .done); voice.start(); await finishTalking()
        XCTAssertEqual(mouth.said, ["Rest 90 seconds."])
        ears.heard("add thirty seconds"); await settle(); XCTAssertEqual(session.timer!.length, 120, accuracy: 0.1); await finishTalking()
        ears.heard("skip rest"); await settle(); XCTAssertEqual(mouth.said.last, "Rest is over. Set 2: 8 reps at 155.")
    }

    func testLinesAreWholeSentences() async {
        func line(_ e: [Exercise], done: Int = 0, over: Bool = false) async -> String {
            await begin(e)
            for _ in 0..<done { try? app.store.updateSession { $0.timer = nil }; app.mark(session.current!.id, .done) }
            if over { try? app.store.updateSession { $0.timer = nil } }
            return HandsFree.line(session, app.store.profile, first: false, restOver: over)
        }
        let press = Exercise(name: "Overhead press", sets: [WorkSet(reps: 1, weight: 45, weightUnit: "lb", rest: 60)], bar: .init(weight: 45, sides: 2))
        let row = Exercise(name: "One-arm row", sets: [WorkSet(reps: 12, weight: 40, weightUnit: "lb", side: "each side", rest: 60)])
        func ramp(_ a: Double, _ b: Double) -> Exercise { Exercise(name: "Squat", sets: [a, b].map { WorkSet(reps: 5, weight: $0, weightUnit: "lb", rest: 120) }, bar: .init(weight: 45, sides: 2)) }
        let all = [
            await line([press]), await line([row]), await line([squat(1), row], done: 1), await line([squat(1), press], done: 1), await line([row, squat()], done: 1, over: true),
            await line([ramp(135, 155)], done: 1), await line([ramp(155, 135)], done: 1), await line([ramp(135, 45)], done: 1), await line([ramp(95, 45)], done: 1), await line([ramp(135, 315)], done: 1),
        ]
        XCTAssertEqual(all, [
            "Overhead press: 1 rep at 45, with just the bar.", "One-arm row: 12 reps at 40, each side.", "Rest 90 seconds, then One-arm row.", "Rest 90 seconds, then Overhead press. That's with just the bar.",
            "Rest is over. Back squat: 8 reps at 155.", "Rest 2 minutes, and add 10 to each side.", "Rest 2 minutes, and take 10 off each side.", "Rest 2 minutes, and take 45 off each side.", "Rest 2 minutes, and take 25 off each side.",
            "Rest 2 minutes, and add two 45-pound plates to each side.",
        ])
    }

    func testAmountsAreSaidLikeAPerson() {
        for (a, b) in [("½ cup oats", "half a cup of oats"), ("1⅔ cups rice", "1 and two thirds cups of rice"), ("1 tbsp chia", "1 tablespoon of chia"), ("¼ oz yeast", "a quarter of an ounce of yeast"), ("½ lb of beef", "half a pound of beef"), ("2 cups, packed", "2 cups, packed"), ("1 14 oz can tomatoes", "1 14 ounces can tomatoes"), ("165°F in the middle", "165 degrees in the middle")] { XCTAssertEqual(HandsFree.aloud(a), b) }
    }

    /// Whoever lets go of it last, on whatever thread, the app stays up.
    func testTheMicrophoneCanBeLetGoOffTheMainThread() async {
        for _ in 0..<20 {
            var ears: PhoneEars? = PhoneEars()
            let box = ears!
            weak let gone = ears
            ears = nil
            await withCheckedContinuation { c in DispatchQueue.global().async { withExtendedLifetime(box) {}; c.resume() } }
            _ = gone
        }
        NotificationCenter.default.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
        await settle()
    }

    // MARK: Cooking

    private func cook(_ state: String = "open") async -> String {
        voice?.stop(); app?.store.discardSession(); app?.leave()
        ears = .init(); mouth = .init(); voice = HandsFree(ears: ears, mouth: mouth)
        app = AppModel(handsFree: voice); app.start(.demo)
        await DemoMeals.fill(app.store, state)
        voice.cover(false)
        return app.store.mealPlan!.prep[0].id
    }

    func testCookingIsReadOutAndAnswered() async {
        let id = await cook(); func prep() -> PrepSession { app.store.prep(id)! }
        voice.start(prep: id); await settle()
        XCTAssertEqual(mouth.said.last, "Oven to 425 degrees. Two trays, one big pot, 9 boxes."); XCTAssertFalse(ears.isOn)
        await finishTalking(); XCTAssertTrue(voice.micOn)
        ears.heard("done"); await settle()
        XCTAssertEqual(prep().current?.title, "Brown the turkey"); XCTAssertEqual(voice.logged, "Oven to 425°F, done")
        XCTAssertEqual(mouth.said.last, "Brown the turkey: 1 and a half pounds of turkey, until none of it is pink. Say done, and I'll time 8 minutes."); XCTAssertFalse(ears.isOn)
        await finishTalking(); ears.heard("done"); await settle()
        XCTAssertEqual(prep().timers.count, 1); XCTAssertTrue(mouth.said.last!.hasPrefix("8 minutes, starting now. Season the chicken: 2 pounds of chicken thighs, 2 teaspoons of olive oil. Salt and pepper."))
        await finishTalking(); ears.heard("skip"); await settle(); XCTAssertEqual(prep().steps[2].skipped, true)
        await finishTalking(); ears.heard("undo"); await settle(); XCTAssertNil(prep().steps[2].skipped); XCTAssertEqual(prep().current?.id, prep().steps[2].id)
        // Talk in a kitchen isn't an answer.
        await finishTalking(); ears.heard("are we done with the big pan yet do you think"); ears.heard("not done"); await settle(); XCTAssertEqual(prep().steps.count(where: \.isOver), 2)
        ears.heard("stop"); await settle(); XCTAssertFalse(voice.isOn); XCTAssertNil(voice.prepID); XCTAssertFalse(ears.isOn)
    }

    func testATimerThatRingsIsSaidAndCanHaveMoreTime() async {
        let id = await cook("prep")
        voice.start(prep: id); await finishTalking()
        try? app.store.changePrep(id) { p in let i = p.timers.firstIndex { $0.title.hasPrefix("Chicken") }!; p.timers[i].endsAt = .now }
        try? await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(mouth.said.last, "Time's up: Chicken in the oven. 165 degrees in the middle."); XCTAssertFalse(ears.isOn)
        await finishTalking(); ears.heard("five more minutes"); await settle()
        XCTAssertEqual(app.store.prep(id)!.ringing().count, 0); XCTAssertEqual(app.store.prep(id)!.running().count, 2); XCTAssertTrue(mouth.said.last!.hasPrefix("5 more minutes. Fill 4 oat jars. In each one: half a cup of oats, three quarters of a cup of Greek yogurt"))
        // It rings again, and that counts as new.
        try? app.store.changePrep(id) { p in let i = p.timers.firstIndex { $0.title.hasPrefix("Chicken") }!; p.timers[i].endsAt = .now }
        try? await Task.sleep(for: .milliseconds(400)); await finishTalking(); ears.heard("it's ready"); await settle()
        XCTAssertEqual(app.store.prep(id)!.ringing().count, 0); XCTAssertEqual(app.store.prep(id)!.running().count, 1)
        // Every step over, a timer left: it waits with the mic off, then says goodbye.
        try? app.store.changePrep(id) { p in for s in p.steps { p.skip(s.id) } }; try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(mouth.said.last!.contains("Just the timers left")); await finishTalking(); XCTAssertFalse(ears.isOn); XCTAssertTrue(voice.isOn)
        try? app.store.changePrep(id) { $0.timers.removeAll() }; try? await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(mouth.said.last!.contains("That's every step")); await finishTalking(); XCTAssertFalse(voice.isOn)
    }

    func testCookingNeverListensWithThePhoneLockedOrAChatOpen() async {
        let id = await cook()
        voice.start(prep: id); await finishTalking(); XCTAssertTrue(ears.isOn)
        app.awayChanged(true); await settle(); XCTAssertFalse(ears.isOn); app.awayChanged(false); await settle(); XCTAssertTrue(ears.isOn)
        app.prepChat = true; app.awayChanged(false); await settle(); XCTAssertFalse(ears.isOn)
        // A workout's voice and a kitchen's never run together.
        app.start(Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [squat()])]))
        XCTAssertEqual(voice.prepID, id); voice.stop(); voice.start(); XCTAssertNil(voice.prepID); XCTAssertTrue(voice.isOn)
    }
}
