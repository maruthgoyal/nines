import StoreKitTest
import XCTest

/// XCTest's own waits take a second even for something that's already there.
@MainActor
private extension XCUIElement {
    func appears(within seconds: Double) -> Bool { soon(seconds) { self.exists } }
    func goesAway(within seconds: Double) -> Bool { soon(seconds) { !self.exists } }
    private func soon(_ seconds: Double, _ done: () -> Bool) -> Bool {
        let end = Date.now.addingTimeInterval(seconds)
        while !done() { if Date.now > end { return false }; usleep(50_000) }
        return true
    }
}

/// Walks the main flows against the scripted coach and a database of its own.
/// Real data, the real account and the saved mode are out of reach (see `Sandbox`).
@MainActor
final class FlowTests: XCTestCase {
    private var app: XCUIApplication!

    private static var settled = false

    override func setUp() async throws {
        continueAfterFailure = false
        // Right after an install iOS may start the app itself; get that out of the way first.
        if !Self.settled { launch(demo: nil, ["-mode", "none"]); sleep(6); app.terminate(); Self.settled = true }
    }

    private func launch(_ screen: String = "today", demo: String? = "main", _ extra: [String] = [], store: String = "uitest") {
        app = XCUIApplication()
        // The demo plan rests on some days. These tests need its workout and its walk whatever day they run on.
        // Nothing moves here, so a test never waits for it to stop. The tests of the chat, the drawn animations and hands-free leave everything moving.
        app.launchArguments = ["-store", store, "-fakekey", "1", "-duetoday", "1", "-quiet", "1", "-motionless", "1"] + extra
        if let demo { app.launchArguments += ["-mode", "demo", "-demo", demo, "-screen", screen] }
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func text(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    @discardableResult
    private func see(_ e: XCUIElement, _ seconds: Double = 12, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(e.appears(within: seconds), "\(e) never showed up", file: file, line: line)
        return e
    }
    private func wait(_ e: XCUIElement, value part: String, file: StaticString = #filePath, line: UInt = #line) {
        // XCTest's own wait looks once a second.
        let end = Date.now.addingTimeInterval(6)
        while (e.value as? String)?.contains(part) != true, Date.now < end { usleep(50_000) }
        XCTAssertTrue((e.value as? String)?.contains(part) == true, "\(e) is \(String(describing: e.value)), not \(part)", file: file, line: line)
    }
    /// Taps something in a menu. iOS ignores taps on one that's still opening.
    private func choose(_ name: String, file: StaticString = #filePath, line: UInt = #line) { see(button(name), file: file, line: line); usleep(400_000); button(name).tap() }
    /// Taps Back once its page has stopped sliding in. On a busy Mac a tap before that lands on the page behind.
    private func goBack(file: StaticString = #filePath, line: UInt = #line) {
        let b = see(button("Back"), file: file, line: line), end = Date.now.addingTimeInterval(5)
        var last = CGRect.zero, still = 0
        while still < 3, Date.now < end { let f = b.exists ? b.frame : .zero; still = f == last && f != .zero ? still + 1 : 0; last = f; usleep(100_000) }
        b.tap()
    }
    private func scroll(to e: XCUIElement) { for _ in 0..<16 where !e.exists || !e.isHittable { app.swipeUp(velocity: .slow) } }

    /// iOS hides the keyboard for a moment when a test types, which moves Send. A tap on its old place would hit the delete key.
    private func send(file: StaticString = #filePath, line: UInt = #line) {
        let b = see(button("Send"), file: file, line: line)
        var last = CGRect.zero, still = 0
        for _ in 0..<40 where still < 4 {
            still = b.frame == last ? still + 1 : 0
            last = b.frame
            usleep(250_000)
        }
        b.tap()
    }

    private static let shots = ProcessInfo.processInfo.environment["SHOTS"]
    /// Saves a picture where a person can look at it afterwards. `after` lets things come to rest first, and only costs time when pictures are wanted.
    private func snap(_ name: String, after seconds: UInt32 = 0) {
        guard let dir = Self.shots else { return }
        sleep(seconds)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appending(path: "ui-\(name).png"))
    }

    // MARK: Today

    func testKeepUndoAndMiss() {
        launch()
        let walk = see(button("piece-walk"))
        wait(walk, value: "Open")
        walk.tap(); wait(walk, value: "Kept")
        snap("kept")
        walk.tap(); wait(walk, value: "Open")
        walk.press(forDuration: 1)
        see(button("Miss it")); snap("menu")
        choose("Miss it"); wait(walk, value: "Missed")
        walk.press(forDuration: 1); choose("Doesn't count today"); wait(walk, value: "Doesn't count")
        snap("excused")
        walk.press(forDuration: 1); choose("Did some of it"); wait(walk, value: "Partly")
        snap("partly")
        walk.press(forDuration: 1); choose("Clear"); wait(walk, value: "Open")
    }

    /// The app freezes over and over here, so presses arrive late. The menu may not open, but the piece must not be marked.
    func testALongPressIsNeverATap() {
        launch("today", ["-stall", "1.5"])
        let walk = see(button("piece-walk"), 30), middle = walk.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        for _ in 0..<4 {
            middle.press(forDuration: 0.9); sleep(2)
            XCTAssertFalse((walk.value as? String ?? "").contains("Kept"), "A long press marked the piece")
            if button("Did some of it").exists { app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.02)).tap(); sleep(1) }
        }
    }

    func testAnOpenMenuSurvivesTheMinute() {
        launch()
        let walk = see(button("piece-walk")); wait(walk, value: "Open")
        func left() -> Double { 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60) }
        while left() > 8 || left() < 6 { usleep(100_000) }
        walk.press(forDuration: 1)
        let item = see(button("Miss it"), 3).frame
        while left() > 0.7, left() < 10 { usleep(10_000) }
        app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: item.midX, dy: item.midY)).press(forDuration: 1.2)
        wait(walk, value: "Missed")
    }

    func testHoldingAPieceMarksAMissAndATapUndoesIt() {
        launch()
        let food = see(button("piece-protein")), walk = button("piece-walk")
        walk.tap(); wait(walk, value: "Kept")
        food.press(forDuration: 1); choose("Miss it")
        wait(food, value: "Missed"); wait(walk, value: "Kept"); snap("missed")
        food.tap(); wait(food, value: "Open")
        // A workout too: only a finished one stays put.
        let train = button("piece-train")
        train.press(forDuration: 1); choose("Miss it")
        wait(train, value: "Missed"); train.tap(); wait(train, value: "Open")
    }

    /// One tap on the corner misses that piece and only that one. It never keeps a piece or starts a workout.
    func testCantIsOneTap() {
        launch()
        let food = see(button("piece-protein")), walk = button("piece-walk"), train = button("piece-train")
        see(button("cant-protein")).tap()
        wait(food, value: "Missed"); wait(walk, value: "Open"); wait(train, value: "Open"); snap("cant")
        XCTAssertEqual(button("cant-protein").label, "Undo: Hit your protein")
        button("cant-train").tap(); wait(train, value: "Missed")
        XCTAssertFalse(button("set-done").exists, "Can't started the workout")
        // The coach answers once for both.
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'noted. happens'")).firstMatch, 15); snap("cant-said")
        button("cant-protein").tap(); wait(food, value: "Open")
        // The rest of a missed piece takes it back as well.
        train.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.7)).tap(); wait(train, value: "Open")
        XCTAssertFalse(button("set-done").exists)
        walk.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.8)).tap(); wait(walk, value: "Kept")
        XCTAssertFalse(button("cant-walk").exists, "a kept piece has no corner button")
    }

    /// All of the button works, right up to its top edge, on small pieces too.
    func testEveryPartOfCantWorks() {
        launch()
        see(button("cant-protein"))
        for id in ["protein", "walk", "sleep"] {
            let piece = button("piece-\(id)"), cant = button("cant-\(id)")
            for y in [1.0, 46] {
                let spot = cant.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: cant.frame.width / 2, dy: y))
                spot.tap(); XCTContext.runActivity(named: "\(id), \(y) pt down") { _ in wait(piece, value: "Missed") }
                spot.tap(); XCTContext.runActivity(named: "\(id), undo \(y) pt down") { _ in wait(piece, value: "Open") }
            }
        }
    }

    func testAScrollFromCantLogsNothing() {
        launch()
        let from = see(button("cant-sleep")).coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.05, thenDragTo: from.withOffset(.init(dx: 0, dy: -180)))
        for id in ["protein", "walk", "train", "sleep"] { wait(button("piece-\(id)"), value: "Open") }
    }

    func testCookedIsOneTapAndUndoes() {
        launch()
        let food = see(button("piece-protein")), walk = button("piece-walk"), bed = button("piece-sleep")
        XCTAssertTrue(see(button("cooked")).label.contains("Miss all 4 left"))
        walk.coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.8)).tap(); wait(walk, value: "Kept")
        XCTAssertTrue(button("cooked").label.contains("Miss all 3 left"))
        button("cooked").tap()
        wait(food, value: "Missed"); wait(bed, value: "Missed"); wait(button("piece-train"), value: "Missed"); wait(walk, value: "Kept")
        see(text("3 logged as missed")); snap("cooked")
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS \"day's closed\"")).firstMatch, 15); snap("cooked-said")
        button("cant-sleep").tap(); wait(bed, value: "Open"); see(text("2 logged as missed"))
        button("uncook").tap()
        wait(food, value: "Open"); wait(walk, value: "Kept"); see(button("cooked"))
        // One left: its own Can't is enough.
        button("cant-train").tap(); button("cant-protein").tap()
        XCTAssertTrue(button("cooked").goesAway(within: 3))
    }

    func testARunningWorkoutIsLeftOutOfCooked() {
        launch("session-min")
        see(button("piece-train"))
        XCTAssertFalse(button("cant-train").exists)
        XCTAssertTrue(button("cooked").label.contains("Rest is cooked"), button("cooked").label)
        // On a small phone it starts out under the bar that leads back to the workout.
        let bar = see(button("Back to workout"))
        for _ in 0..<4 where button("cooked").frame.maxY > bar.frame.minY { app.swipeUp(velocity: .slow) }
        button("cooked").tap(); see(text("3 logged as missed")); wait(button("piece-train"), value: "Open")
        bar.tap(); see(button("all-exercises"))
    }

    func testABadDayToldToTheCoach() {
        launch("coach", demo: "main", ["-say", "today was a bad day"])
        see(text("ok, noted")); snap("bad-day")
        button("Today").tap()
        wait(see(button("piece-protein")), value: "Missed"); wait(button("piece-sleep"), value: "Missed")
        button("piece-protein").coordinate(withNormalizedOffset: .init(dx: 0.3, dy: 0.7)).tap(); wait(button("piece-protein"), value: "Open")
    }

    // MARK: The practice run

    private func practise() {
        see(button("tour-piece")); snap("tour-1")
        button("tour-piece").tap()
        see(button("tour-cant")); snap("tour-2", after: 1)
        button("tour-cant").tap()
        see(button("tour-cooked")); snap("tour-3")
        button("tour-cooked").tap()
        see(text("2 logged as missed")); snap("tour-3b", after: 1)
        button("tour-next").tap(); snap("tour-4", after: 1)
        button("tour-next").tap(); see(button("tour-done")); snap("tour-5", after: 1)
        button("tour-done").tap()
        XCTAssertTrue(button("tour-done").goesAway(within: 5))
    }

    func testThePracticeRunChangesNothing() {
        launch("today", ["-tour", "run"])
        practise()
        for id in ["protein", "walk", "train", "sleep"] { wait(button("piece-\(id)"), value: "Open") }
        see(button("cooked"))
        app.terminate(); launch(demo: nil, ["-mode", "demo"])
        see(button("piece-walk")); XCTAssertFalse(button("tour-piece").exists); XCTAssertFalse(button("tour-yes").exists, "it only comes once")
    }

    func testTheCardForPeopleWhoHadTheAppBefore() {
        launch("today", ["-tour", "ask"])
        see(button("tour-yes")); button("tour-no").tap()
        XCTAssertTrue(button("tour-yes").goesAway(within: 3))
        app.terminate(); launch(demo: nil, ["-mode", "demo"])
        see(button("piece-walk")); XCTAssertFalse(button("tour-yes").exists)
        // Still there for whoever wants it later.
        app.terminate(); launch("settings")
        scroll(to: button("show-around")); button("show-around").tap()
        see(button("tour-piece")); button("tour-skip").tap()
        wait(see(button("piece-walk")), value: "Open")
    }

    // MARK: Animations the coach makes

    /// Starts a workout with one exercise the app has no animation for. `good` or not, its steps come first.
    private func launchDrawing(_ name: String, good: Bool, pause: Double) throws {
        let url = try XCTUnwrap(Bundle(for: FlowTests.self).url(forResource: "drills", withExtension: "json"))
        let all = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        let d = try XCTUnwrap(all.first { $0["name"] as? String == name })
        func call(_ tool: String, _ input: [String: Any], after s: Double = 0.5) -> [[String: Any]] { [["type": "pause", "seconds": s], ["type": "tool_use", "id": UUID().uuidString, "name": tool, "input": input]] }
        var keys = try XCTUnwrap(d["keys"] as? [[String: Any]])
        if !good { keys[0]["hips"] = [0, 3, 0] }
        let steps = call("write_steps", ["steps": d["steps"]!, "primary": d["primary"]!, "secondary": d["secondary"]!])
        let draw = call("animate", ["touching": ["left_foot", "right_foot"], "clear": [String](), "keys": keys, "gear": d["gear"]!, "view": d["view"]!], after: pause)
        let replies = good ? [steps, draw, call("keep", [:])] : [steps] + (0..<10).map { _ in draw }
        app = XCUIApplication()
        app.launchArguments = ["-store", "uitest-draw", "-fakekey", "1", "-quiet", "1", "-duetoday", "1", "-net", "script", "-stream", "1", "-filled", "1", "-mode", "live", "-exercise", name]
        app.launchEnvironment["DRAWN"] = String(data: try JSONSerialization.data(withJSONObject: replies), encoding: .utf8)
        app.launch()
    }

    func testAnAnimationIsMadeWithoutHoldingUpASet() throws {
        try launchDrawing("Landmine press", good: true, pause: 14)
        see(text("Making the animation"), 20); snap("making-set")
        see(button("See the steps")).tap()
        see(text("Brace, and press it up"), 15); see(text("You don't have to wait")); snap("making-steps")
        button("Got it").tap()
        see(button("set-done")).tap(); snap("making-rest")
        see(button("Skip rest"))
        // It's ready for the set after this rest, or the one after that if it's still being drawn.
        for _ in 0..<2 where !button("Landmine press in 3D").exists {
            sleep(12)
            if button("Skip rest").exists { button("Skip rest").tap() } else { button("set-done").tap(); see(button("Skip rest")).tap() }
            _ = button("Landmine press in 3D").appears(within: 4)
        }
        see(button("Landmine press in 3D")); snap("made-set")
        button("Landmine press in 3D").tap()
        scroll(to: button("Looks off?")); snap("made-viewer")
        XCTAssertTrue(button("Looks off?").exists)
    }

    func testAnAnimationThatCannotBeMadeLeavesTheSteps() throws {
        try launchDrawing("Landmine press", good: false, pause: 0.3)
        see(button("No animation yet. Try again"), 60); snap("failed-set")
        see(button("See the steps")).tap()
        see(text("No animation yet")); see(text("Brace, and press it up")); see(button("Try again")); snap("failed-steps")
        button("Got it").tap()
        see(button("set-done")).tap(); see(button("Skip rest"))
    }

    // MARK: What the phone may share

    private func openSettings(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-store", "uiallow", "-fakekey", "1", "-mode", "live", "-net", "script", "-still", "1", "-quiet", "1"] + extra
        app.launch(); see(button("Coach")).tap(); see(button("Settings")).tap()
    }
    /// iOS's question grows as it comes in, and a tap on a button that's still moving misses. So it's tapped once it has stood still.
    private func answer(_ choice: XCUIElement) {
        see(choice, 30)
        var last = CGRect.null
        for _ in 0..<20 where choice.frame != last { last = choice.frame; Thread.sleep(forTimeInterval: 0.3) }
        choice.tap()
        XCTAssertTrue(choice.goesAway(within: 10), "iOS is still asking")
    }
    /// iOS asks once. After a no the app says where to change it, and after a later change it notices by itself.
    func testTheCalendarCanBeRefusedAndSwitchedOffLater() {
        let phone = XCUIApplication(bundleIdentifier: "com.apple.springboard"), row = { self.button("Connect Calendar") }
        XCUIApplication().resetAuthorizationStatus(for: .calendar)
        openSettings(["-filled", "1"])
        scroll(to: row()); row().tap()
        answer(phone.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch)
        XCTAssertTrue(see(text("Calendar access is off")).isHittable, "Said where nobody sees it"); XCTAssertTrue(row().exists); snap("calendar-refused")
        app.terminate(); app.resetAuthorizationStatus(for: .calendar)
        openSettings([])
        scroll(to: row()); row().tap()
        answer(phone.buttons["Allow Full Access"].firstMatch)
        XCTAssertTrue(row().goesAway(within: 15), "Allowed, and still not connected")
        // The same as switching it off in iPhone Settings.
        app.terminate(); app.resetAuthorizationStatus(for: .calendar)
        openSettings([])
        scroll(to: row()); XCTAssertTrue(row().exists, "Switched off, and there's no way to connect it again"); snap("calendar-off-later")
    }

    // MARK: Hands-free

    /// The microphone is a made-up one that hears `phrases`, one each time it's on for a moment. "" is silence.
    private func launchHandsFree(_ phrases: [String], ears: String = "script", _ extra: [String] = ["-workout", "full-b", "-sets", "2"]) {
        app = XCUIApplication()
        app.launchArguments = ["-store", "uitest", "-fakekey", "1", "-duetoday", "1", "-quiet", "1", "-ears", ears, "-mode", "demo", "-demo", "main", "-screen", "session"] + extra
        app.launchEnvironment["HEARD"] = String(data: try! JSONSerialization.data(withJSONObject: phrases), encoding: .utf8)
        app.launch()
    }
    private var bar: XCUIElement { button("hands-free-bar") }
    private func says(_ part: String, _ seconds: Double = 20, file: StaticString = #filePath, line: UInt = #line) {
        let e = app.buttons.matching(NSPredicate(format: "identifier == 'hands-free-bar' AND label CONTAINS %@", part)).firstMatch
        XCTAssertTrue(e.appears(within: seconds), "The bar says \(bar.exists ? bar.label : "nothing"), not \(part)", file: file, line: line)
    }

    func testHandsFreeLogsWhatItHears() {
        launchHandsFree(["", "18", "", "", "eight", "", "", "skip rest", "missed"])
        see(button("hands-free")).tap()
        says("Romanian deadlift"); snap("voice-speaking")
        says("Listening"); usleep(500_000); snap("voice-listening")
        says("Was that 8 or 18?"); see(button("18 reps")); XCTAssertFalse(button("set-done").exists); snap("voice-unsure")
        says("8 at 50 logged"); see(button("Undo")); see(button("Skip rest")); snap("voice-logged")
        see(button("set-done"), 20)
        says("Set 2 missed"); wait(button("all-exercises"), value: "3 of 12 sets done, 1 missed")
        button("hands-free-stop").tap()
        see(button("hands-free")); XCTAssertFalse(bar.exists)
    }

    func testHandsFreeWithoutAMicStillReadsAndButtonsWork() {
        launchHandsFree([], ears: "refused")
        see(button("hands-free")).tap()
        says("Can't use the mic"); see(button("Fix")); snap("voice-no-mic")
        button("set-done").tap(); says("Rest 2 minutes"); see(button("Skip rest"))
    }

    func testTheLockScreenSaysWhenTheMicIsOn() {
        launchHandsFree([])
        see(button("hands-free")).tap(); says("Listening")
        XCUIDevice.shared.press(.home); sleep(2)
        pullDownLockScreen()
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Microphone on")).firstMatch); snap("lock-mic")
        back(); see(button("hands-free-stop")).tap(); see(button("hands-free"))
    }

    // MARK: Plates and sounds

    func testPlatesFollowTheWeightAndWhatTheyOwn() {
        launch("session", ["-workout", "full-b", "-sets", "2"])
        let band = see(app.descendants(matching: .any)["plates"].firstMatch); snap("plates")
        XCTAssertEqual(band.label, "Load 15 on each side. 20 kilo bar.")
        app.terminate(); launch("settings")
        scroll(to: button("plate-1.25"))
        button("plate-1.25").tap(); XCTAssertFalse(button("plate-1.25").isSelected); snap("plates-settings")
        let pairs = app.switches.matching(NSPredicate(format: "label CONTAINS 'Limited pairs'")).firstMatch
        scroll(to: pairs); (pairs.switches.firstMatch.exists ? pairs.switches.firstMatch : pairs).tap()
        see(app.descendants(matching: .any)["pairs-25"].firstMatch)
        scroll(to: app.switches.matching(NSPredicate(format: "label CONTAINS 'Timer sounds'")).firstMatch); XCTAssertTrue(app.switches.matching(NSPredicate(format: "label CONTAINS 'Message sound'")).firstMatch.exists); snap("sounds-settings")
    }

    func testStatePersistsThroughAKill() {
        launch()
        let walk = see(button("piece-walk"))
        walk.tap(); wait(walk, value: "Kept")
        app.terminate()
        launch(demo: nil, ["-mode", "demo"])
        wait(see(button("piece-walk")), value: "Kept")
    }

    // MARK: Workout

    func testWholeWorkout() {
        launch()
        see(button("start-workout")).tap()
        see(button("Missed")); snap("set-1")
        var marked = 0, holds = 0
        for _ in 0..<80 {
            if button("finish-workout").exists { break }
            if button("Skip rest").exists { button("Skip rest").tap(); continue }
            if button("Stop here").exists { sleep(4); if holds == 1 { snap("hold") }; holds += 1; button("Stop here").tap(); continue }
            if button("hold-start").exists { button("hold-start").tap(); continue }
            if button("set-done").exists {
                if marked == 4 { button("Missed").tap() } else { button("set-done").tap() }
                marked += 1
            }
        }
        see(button("finish-workout")); snap("last-piece")
        button("Undo").tap()
        XCTAssertTrue(button("finish-workout").goesAway(within: 4))
        for _ in 0..<6 where !button("finish-workout").exists {
            if button("Stop here").exists { sleep(4); button("Stop here").tap() } else if button("Skip rest").exists { button("Skip rest").tap() } else if button("hold-start").exists { button("hold-start").tap() } else if button("set-done").exists { button("set-done").tap() }
        }
        see(button("finish-workout")).tap()
        see(button("sew-in")); snap("summary")
        button("sew-in").tap()
        let train = see(button("piece-train"))
        wait(train, value: "Kept"); snap("sewn")
    }

    func testRapidDoubleTapMarksOneSet() {
        launch("session", ["-sets", "4"])
        let all = see(button("all-exercises"))
        see(button("set-done")).doubleTap()
        sleep(1)
        let v = all.exists ? all.value as? String : app.descendants(matching: .any)["Your block"].firstMatch.value as? String
        XCTAssertTrue(v?.contains("4 of") == true, "\(v ?? "nothing") after a double tap")
    }

    func testRestSurvivesAKill() {
        launch("session-rest")
        see(button("Skip rest"))
        app.terminate()
        launch(demo: nil, ["-mode", "demo"])
        see(button("Back to workout")).tap()
        see(button("Skip rest")); snap("rest-after-kill")
        button("Add 30 seconds").tap()
        button("Skip rest").tap()
        XCTAssertTrue(button("hold-start").appears(within: 5) || button("set-done").exists)
    }

    // MARK: Outside the app

    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// What the phone asks the first time, on a simulator that has never run the app.
    private func allowEverything() {
        // Each card on the Lock Screen asks for itself, and an earlier test's can still be there.
        for name in ["Allow", "Always Allow"] { for _ in 0..<4 where home.buttons[name].firstMatch.exists { home.buttons[name].firstMatch.tap(); sleep(1) } }
    }

    private static var notificationsOn = false
    /// iOS shows no alerts until someone has said yes to them once, and a new simulator never has.
    private func turnOnNotifications() {
        // An earlier test in this run has seen to it, and nothing turns them off again.
        if Self.notificationsOn { return }
        launch("settings")
        see(button("95%"))
        let connect = button("Connect Notifications")
        scroll(to: connect)
        // Already on, from an earlier run.
        guard connect.exists else { Self.notificationsOn = true; return }
        connect.tap()
        // A new simulator on a busy Mac can take a long time over its first question.
        let asked = home.buttons["Allow"].appears(within: 60)
        // iOS ignores a tap while the question is still coming in.
        if asked { for _ in 0..<5 where home.buttons["Allow"].exists { home.buttons["Allow"].tap(); usleep(500_000) } } else { snap("no-question") }
        XCTAssertTrue(connect.goesAway(within: 30), "Notifications didn't turn on. iOS \(asked ? "asked" : "never asked"), and the app \(text("Notifications are off").exists ? "was told no" : "is still waiting").")
        Self.notificationsOn = true
    }

    /// The app used to crash here, half a second after every tap on one of its notifications.
    func testTappingTheRestAlertDoesNotCrash() {
        turnOnNotifications()
        launch("session-rest", ["-rest", "25"])
        see(button("Skip rest"))
        XCUIDevice.shared.press(.home)
        let alert = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", "Rest's up")).firstMatch
        see(alert, 150); snap("rest-alert")
        alert.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "The alert didn't open the app")
        // A crash takes a moment, and iOS may start the app again after one.
        sleep(4)
        XCTAssertEqual(app.state, .runningForeground, "The app closed after the alert was tapped")
        see(button("all-exercises")); snap("after-alert")
    }

    /// Once they've gone on, the alert for the rest before has nothing left to say.
    func testAnOldRestAlertLeavesTheLockScreen() {
        turnOnNotifications()
        launch("session-rest", ["-rest", "25"])
        see(button("Skip rest"))
        XCUIDevice.shared.press(.home)
        // Its banner says what's next, and that's how to tell it from alerts other tests left behind.
        let banner = see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ AND NOT label CONTAINS[c] ' ago'", "Rest's up, ")).firstMatch, 150)
        let words = "Rest's up, " + (banner.label.components(separatedBy: "Rest's up, ").last ?? "").prefix(12)
        let alert = home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch
        sleep(8); pullDownLockScreen()
        see(alert); snap("rest-alert-kept")
        press("Missed", then: "Bodyweight squat")
        XCTAssertTrue(alert.goesAway(within: 5), "The old alert is still on the Lock Screen"); snap("rest-alert-gone")
    }

    /// Pulls the Lock Screen down over whatever is showing.
    private func pullDownLockScreen() {
        home.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.001)).press(forDuration: 0.1, thenDragTo: home.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.8)))
        sleep(2); allowEverything()
    }
    /// Presses a button on the workout's card, then waits for the card to show `next`.
    private func press(_ name: String, then next: String, file: StaticString = #filePath, line: UInt = #line) {
        see(home.buttons[name].firstMatch, file: file, line: line)
        // The card fades from one state to the next, and iOS ignores a tap until that's over.
        usleep(700_000); home.buttons[name].firstMatch.tap()
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", next)).firstMatch, file: file, line: line)
    }
    /// Opens the app again. iOS ignores taps until it's all the way in front.
    private func back() { app.activate(); _ = app.wait(for: .runningForeground, timeout: 5); usleep(500_000) }
    /// Goes back into the app, which must be the same one that was left, not a restart after a crash.
    private func checkWorkout(_ value: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(app.state, .notRunning, "The app closed", file: file, line: line)
        back()
        wait(see(button("all-exercises"), file: file, line: line), value: value, file: file, line: line)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), file: file, line: line)
    }

    /// The next exercise and its load each have a line of their own on the rest card, however long the name is and whatever goes on the bar.
    func testTheRestCardFitsAnyName() {
        let long = "Incline dumbbell bench press"
        func check(_ name: String, _ amount: String, _ plates: String?, _ shot: String, line: UInt = #line) {
            pullDownLockScreen()
            func words(_ s: String) -> XCUIElement { home.staticTexts.matching(NSPredicate(format: "label ENDSWITH %@", s)).firstMatch }
            let skip = see(home.buttons["Skip rest"].firstMatch, line: line), top = see(words(name), line: line), below = see(words("hen \(amount)".replacingOccurrences(of: " × ", with: "\u{A0}×\u{A0}").replacingOccurrences(of: " lb", with: "\u{A0}lb")), line: line)
            snap("restcard-\(shot)", after: 2)
            XCTAssertGreaterThan(top.frame.width, 80, "The name is squeezed", line: line)
            XCTAssertGreaterThanOrEqual(below.frame.minY, top.frame.maxY - 2, line: line)
            var last = below
            if let plates { last = see(words(plates), line: line) }
            XCTAssertGreaterThanOrEqual(skip.frame.minY, last.frame.maxY, "The button covers the words", line: line)
            XCTAssertGreaterThanOrEqual(skip.frame.height, 43, "The button is cut off", line: line)
        }
        func lift(_ name: String, _ from: String, _ to: String, _ more: [String] = []) -> [String] { ["-lift", name, "-from", from, "-to", to] + more }
        launch("session", lift("Bench press", "115", "115")); see(button("Skip rest"))
        check("Bench press", "8 × 115 lb", "Same plates", "short-same-plates")
        launch("session", lift(long, "275", "300")); see(button("Skip rest"))
        check(long, "8 × 300 lb", "45 ×2 + 35 + 2.5 each side", "long-plates")
        launch("session", lift(long, "50", "50", ["-plates", "0"])); see(button("Skip rest"))
        check(long, "8 × 50 lb", nil, "long-no-plates")
        back(); XCUIDevice.shared.press(.home); sleep(2)
        home.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.03)).press(forDuration: 1.2)
        see(home.buttons["Skip rest"].firstMatch); snap("restcard-island-long", after: 2)
        launchHandsFree([], lift(long, "50", "50", ["-plates", "0"])); see(button("hands-free")).tap(); sleep(8)
        XCUIDevice.shared.press(.home); sleep(2)
        check(long, "8 × 50 lb", nil, "long-mic")
        XCTAssertTrue(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Microphone on")).firstMatch.exists)
        back(); see(button("hands-free-stop")).tap(); see(button("hands-free"))
        launchHandsFree([], lift(long, "275", "300")); see(button("hands-free")).tap(); sleep(8)
        XCUIDevice.shared.press(.home); sleep(2)
        check(long, "8 × 300 lb", "45 ×2 + 35 + 2.5 each side", "long-plates-mic")
        back(); see(button("hands-free-stop")).tap(); see(button("hands-free"))
    }

    /// Every button, pressed on the real Lock Screen card: first with the workout in front, then with the app in the background.
    func testLockScreenButtonsInFrontAndInTheBackground() {
        launch("session", ["-sets", "5"]); see(button("all-exercises"))
        pullDownLockScreen(); snap("lock-card")
        press("Done", then: "Skip rest")
        press("Skip rest", then: "Dumbbell bench press")
        checkWorkout("5 of 18 sets done, 1 missed")
        XCUIDevice.shared.press(.home); sleep(2)
        pullDownLockScreen()
        press("Missed", then: "Set 2 of 3")
        press("Done", then: "Skip rest")
        // The card fades from one state to the next, and nothing of the old one may stay.
        snap("lock-card-rest", after: 3)
        for old in ["Missed", "Set 2 of 3,"] { XCTAssertTrue(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", old)).firstMatch.goesAway(within: 5), "The card still says \(old)") }
        press("Skip rest", then: "Set 3 of 3")
        checkWorkout("6 of 18 sets done, 2 missed"); snap("after-lock")
    }
    /// iOS has closed the app, and starts it again for each button.
    func testLockScreenButtonsWithTheAppClosed() {
        launch("session", ["-sets", "5", "-reopen", "1"]); see(button("all-exercises"))
        app.terminate(); pullDownLockScreen()
        press("Done", then: "Skip rest")
        press("Skip rest", then: "Dumbbell bench press")
        press("Missed", then: "Set 2 of 3"); snap("lock-card-closed")
    }
    func testLockScreenTimerButtons() {
        launch("session"); see(button("hold-start"))
        XCUIDevice.shared.press(.home); sleep(2)
        pullDownLockScreen()
        press("Start timer", then: "Done")
        // Done in the three seconds before the hold begins calls it off instead.
        sleep(6); snap("lock-card-hold")
        press("Done", then: "Bodyweight squat")
        checkWorkout("1 of 18 sets done")
    }
    /// A long run counts up on the card. Paused, it stands still, and carries on from there.
    func testLockScreenCountsUpAndPauses() {
        launch("count", ["-set", "distance", "-so", "6138"]); see(button("count-done"))
        XCUIDevice.shared.press(.home); sleep(2)
        pullDownLockScreen(); see(home.buttons["Pause"].firstMatch); snap("lock-count", after: 3)
        press("Pause", then: "Paused"); sleep(3); snap("lock-count-paused")
        func clock() -> String? { home.staticTexts.matching(NSPredicate(format: "label MATCHES '1:4[0-9]:[0-9]{2}'")).allElementsBoundByIndex.map(\.label).last }
        let still = clock(); XCTAssertNotNil(still); sleep(3); XCTAssertEqual(clock(), still)
        press("Carry on", then: "26 km")
        see(home.buttons["Pause"].firstMatch); snap("lock-count-on", after: 2)
        back(); XCTAssertEqual(see(app.descendants(matching: .any)["count-up"].firstMatch).label, "Time so far")
        XCUIDevice.shared.press(.home); sleep(2); pullDownLockScreen()
        press("Done", then: "Open the app"); snap("lock-count-done")
        back(); see(app.textFields["how-far"].firstMatch)
    }
    func testLockScreenStartsARepeat() {
        launch("set", ["-set", "repeats", "-sets", "2"]); see(button("Start"))
        XCUIDevice.shared.press(.home); sleep(2)
        pullDownLockScreen(); see(home.buttons["Start"].firstMatch); snap("lock-repeat")
        press("Start", then: "4:20"); see(home.buttons["Pause"].firstMatch); snap("lock-repeat-on", after: 3)
        press("Done", then: "Last one"); snap("lock-repeat-rest")
    }

    func testChangeByChatMidWorkout() {
        launch("session", ["-sets", "4"])
        see(button("Coach")).tap()
        let field = see(app.textFields["composer"].exists ? app.textFields["composer"] : app.textViews["composer"].firstMatch)
        field.tap(); field.typeText("my shoulder hurts")
        send()
        see(text("Sorted. Same muscles")); snap("mid-chat")
        app.swipeDown(velocity: .fast)
        if !text("Glute bridge").appears(within: 3) { app.swipeDown(velocity: .fast) }
        see(text("Glute bridge")); snap("swapped")
    }

    /// The greeting once had no more room than the messages under it, which was none.
    func testABrandNewChatShowsItsGreetingInFull() {
        launch("coach", ["-newchat", "1"])
        let greeting = see(text("What's on your mind?")), idea = see(button("Change something in my plan"))
        XCTAssertGreaterThan(greeting.frame.width, 200); XCTAssertGreaterThan(idea.frame.width, 150)
        snap("new-chat")
        (app.textFields["composer"].exists ? app.textFields["composer"] : app.textViews["composer"]).firstMatch.tap()
        see(app.keyboards.firstMatch); sleep(1); snap("new-chat-keyboard")
        XCTAssertGreaterThan(greeting.frame.width, 200); XCTAssertTrue(idea.isHittable, "the keyboard hides a suggestion")
    }

    func testEndEarly() {
        launch("session", ["-sets", "5"])
        see(button("all-exercises")).tap()
        snap("list")
        scroll(to: button("End workout"))
        button("End workout").tap()
        see(button("Finish and log it")).tap()
        see(button("sew-in")); snap("ended-early")
        button("sew-in").tap()
        see(button("piece-train"))
    }

    /// Pulling the question away means keep going, just like its last button.
    func testPullingTheEndQuestionDownKeepsTheWorkout() {
        launch("session", ["-sets", "5"])
        func ask() { see(button("all-exercises")).tap(); scroll(to: button("End workout")); button("End workout").tap(); see(button("Finish and log it")); sleep(1) }
        ask(); snap("end-question")
        let top = app.staticTexts["End this workout?"].firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.05, thenDragTo: top.withOffset(.init(dx: 0, dy: 600)))
        XCTAssertTrue(button("Finish and log it").goesAway(within: 5)); XCTAssertTrue(see(button("all-exercises")).isHittable)
        ask(); button("Keep going").tap()
        XCTAssertTrue(button("Finish and log it").goesAway(within: 5)); XCTAssertTrue(button("all-exercises").isHittable)
        ask(); choose("Discard it"); see(button("piece-train"))
    }

    /// Our own menu: a tap anywhere else closes it and does nothing more.
    func testATapBesideAMenuOnlyClosesIt() {
        launch()
        let walk = see(button("piece-walk")), before = walk.frame
        walk.press(forDuration: 1); see(button("Miss it")); sleep(1)
        XCTAssertEqual(walk.frame, before, "The piece that's held stays where it is")
        XCTAssertFalse(button("Miss it").frame.intersects(before), "The menu covers the piece")
        walk.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(button("Miss it").goesAway(within: 5)); wait(walk, value: "Open")
        walk.tap(); wait(walk, value: "Kept")
    }

    // MARK: Around the app

    func testTabsChatAndQuilt() {
        launch()
        see(button("tab-progress")).tap(); see(text("of what was")); snap("quilt")
        button("Yesterday").tap(); snap("quilt-day")
        button("tab-plan").tap(); see(text("Next seven days")); snap("plan")
        button("tab-coach").tap()
        let field = app.descendants(matching: .any)["composer"].firstMatch
        see(field).tap(); snap("keyboard")
        field.typeText("show me a deadlift")
        send()
        see(text("Drag to spin it round")); snap("movement-card")
        text("Drag to spin it round").tap()
        see(button("tab-today"))
        button("tab-today").tap(); see(button("piece-walk"))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
    }

    /// A coach's note without its context, right under the title, only confused people.
    func testPlanKeepsReasonsUnderWhatChanged() {
        launch("plan", ["-changed", "1"])
        see(text("Next seven days")); snap("plan-after-a-change")
        // Coach texts are read out as one element, so look at every kind, wherever Plan is scrolled to.
        let reason = NSPredicate(format: "label CONTAINS 'Moved your legs to Friday'"), heading = text("What changed")
        func check(line: UInt = #line) {
            for e in app.descendants(matching: .any).matching(reason).allElementsBoundByIndex { XCTAssertGreaterThan(e.frame.minY, heading.frame.minY, line: line) }
        }
        see(heading); check()
        scroll(to: app.staticTexts.matching(reason).firstMatch); XCTAssertTrue(app.staticTexts.matching(reason).firstMatch.isHittable)
        check(); snap("plan-what-changed")
    }

    func testTrainingOnAnyDaysBelongsToTheWeek() {
        launch("plan", ["-weekly", "4"])
        // The days shown always include next Monday, and nothing in that week is done.
        let line = app.buttons.matching(NSPredicate(format: "label == 'Train 4 times, any days'")).firstMatch
        see(line); snap("plan-weekly")
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'No workout set'")).firstMatch)
        // Workouts are only named in the list further down, never as a day.
        let named = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Full body'")).allElementsBoundByIndex
        XCTAssertFalse(named.isEmpty)
        for b in named { XCTAssertGreaterThan(b.frame.minY, text("Workouts").frame.minY) }
        scroll(to: line); line.tap()
        let field = see(app.descendants(matching: .any)["composer"].firstMatch)
        XCTAssertTrue((field.value as? String ?? "").hasPrefix("pick days for my workouts:"), "\(field.value ?? "")"); snap("plan-weekly-asked")
    }

    func testEveryDayOnPlanOpens() {
        launch("plan")
        func day(_ of: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'day-' AND label BEGINSWITH %@", of)).firstMatch }
        // Promises and no workout.
        see(day("Rest day")).tap(); see(app.staticTexts["day-count"]); snap("day-no-workout")
        let promise = see(button("due-sleep")); XCTAssertGreaterThanOrEqual(promise.frame.height, 44); XCTAssertFalse(button("due-train").exists)
        promise.tap(); see(app.staticTexts["promise-title"]); snap("day-promise"); button("Back").tap(); see(button("change-day")); button("Back").tap()
        // A training day, its workout, and how an exercise looks.
        let train = see(day("Full body A")); scroll(to: train); let was = train.frame.minY
        train.tap(); see(button("due-train")); snap("day-workout"); button("due-train").tap(); see(button("Start workout"))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Bodyweight squat'")).firstMatch.tap(); see(button("Check my form")); snap("day-exercise"); button("Close").tap()
        see(button("Start workout")); button("Back").tap(); see(button("due-train")); button("Back").tap()
        see(train); XCTAssertEqual(train.frame.minY, was, accuracy: 2, "Plan is where it was")
        // A swipe from the edge goes back too, though the pages draw their own chevron.
        train.tap(); see(button("due-train")).tap(); see(button("Start workout"))
        app.coordinate(withNormalizedOffset: .init(dx: 0, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.5)))
        see(button("due-train")); button("Back").tap(); see(train)
        train.tap(); let change = see(button("change-day")); scroll(to: change); change.tap()
        let field = see(app.descendants(matching: .any)["composer"].firstMatch); XCTAssertTrue((field.value as? String ?? "").contains("I'd like to"), "\(field.value ?? "")")
    }

    func testADayWithNothingDue() {
        launch("today", ["-rest", "1"])
        let words = app.descendants(matching: .any)["rest-day"].firstMatch
        see(words); XCTAssertTrue(words.label.contains("Nothing due today") && words.label.contains("Rest up. Full body"), words.label)
        XCTAssertFalse(app.descendants(matching: .any)["day-line"].exists); XCTAssertFalse(button("cooked").exists); snap("today-rest")
    }

    /// Scrolls a page to its very end and checks that its last button stands clear of the bar.
    private func endIsClear(_ last: XCUIElement, _ when: String, bar: XCUIElement? = nil, line: UInt = #line) {
        see(last, line: line)
        var y = CGFloat.infinity
        for _ in 0..<25 where last.frame.maxY != y { y = last.frame.maxY; app.swipeUp(velocity: .fast) }
        let top = (bar ?? button("tab-plan")).frame.minY
        XCTAssertLessThanOrEqual(last.frame.maxY, top - 20, "\(when): the end of the page is at \(last.frame.maxY), the bar at \(top)", line: line)
        snap("end-" + when.replacingOccurrences(of: " ", with: "-"))
    }

    func testTheEndOfAPageStandsClearOfTheBar() {
        continueAfterFailure = true
        launch("plan"); let last = button("Change something")
        endIsClear(last, "opened on Plan")
        // The bar leaves for the keyboard and comes back.
        button("tab-coach").tap(); see(app.descendants(matching: .any)["composer"].firstMatch).tap(); see(app.keyboards.firstMatch)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.32)).tap()
        see(button("tab-plan")).tap(); endIsClear(last, "after typing in chat")
        // A page pushed on top, and back.
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Full body B, 40\u{A0}min'")).firstMatch.tap(); see(button("Start workout"))
        XCTAssertLessThanOrEqual(button("Start workout").frame.maxY, button("tab-plan").frame.minY, "Start workout is behind the bar"); snap("end-pushed")
        button("Start workout").tap(); let less = see(button("Minimise")); less.tap()
        let running = see(button("Back to workout")); snap("end-pushed-running")
        button("Back").tap(); endIsClear(last, "with a workout running", bar: running)
    }

    func testSettings() {
        launch("settings")
        see(button("95%")).tap()
        XCTAssertTrue(button("95%").isSelected)
        snap("settings")
        see(button("cloth-walk")).tap()
        see(button("Teal")).tap(); snap("cloth-sheet")
        button("sew-cloth").tap()
        wait(see(button("cloth-walk")), value: "teal")
        wait(button("cloth-train"), value: "plum")
        scroll(to: text("Trains in a full gym")); snap("settings-2")
    }

    func testForgettingAMemoryCanBeUndone() {
        launch("settings", demo: nil, ["-mode", "live", "-filled", "1", "-screen", "settings"], store: "uitest-filled")
        let a = "Forget Trains at home", b = "Forget Bad left knee"
        see(button("Forget Hates mornings")); scroll(to: button("Forget Hates mornings"))
        button(b).tap(); button(a).tap()
        XCTAssertEqual(app.buttons.matching(identifier: "Undo").count, 2); snap("forgot")
        app.buttons.matching(identifier: "Undo").element(boundBy: 1).tap()
        see(button(b)); see(button(a).exists ? button(b) : button("Undo")).tap(); see(button(a))
        XCTAssertLessThan(button(a).frame.minY, button(b).frame.minY); XCTAssertLessThan(button(b).frame.minY, button("Forget Hates mornings").frame.minY)
        button(b).tap(); sleep(7)
        XCTAssertFalse(button("Undo").exists); XCTAssertFalse(button(b).exists)
    }

    private func account(_ cloud: String, _ extra: [String] = []) {
        launch("settings", demo: nil, ["-mode", "live", "-filled", "1", "-screen", "settings", "-cloud", cloud] + extra, store: "uitest-filled")
    }

    func testAccountInSettingsAndDeletingIt() {
        account("trial")
        see(text("Settings")); scroll(to: button("Delete account")); snap("account-trial")
        see(text("Free trial")); see(text("Up to date"), 20)
        button("Delete account").tap(); see(text("This can't be undone")); snap("account-delete")
        see(button("Delete everything")).tap()
        see(button("Meet your coach")); snap("account-deleted")
        // Gone after a restart too.
        launch("settings", demo: nil, ["-mode", "live"], store: "uitest-filled")
        see(button("Meet your coach")); XCTAssertFalse(button("piece-walk").exists)
    }

    func testSigningOutKeepsEverythingForNextTime() {
        account("apple")
        see(text("Settings")); scroll(to: button("Delete account"))
        see(text("Monthly plan")); see(text("Renews")); snap("account-paid")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sign out'")).firstMatch.tap()
        see(text("stays here for when you sign in again")); snap("account-sign-out")
        app.buttons.matching(identifier: "Sign out").allElementsBoundByIndex.last!.tap()
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(text("Save your spot"))
        launch(demo: nil, ["-mode", "none", "-devlogin", "Sam"], store: "uitest-filled")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(button("Today")); XCTAssertFalse(text("Save your spot").exists)
    }

    /// A plan we gave them has nothing to manage in the App Store and nothing to buy.
    func testAFreePlanHasNothingToManage() {
        account("free")
        see(text("Settings")); scroll(to: button("Delete account"))
        let year = Calendar.current.component(.year, from: .now.addingTimeInterval(365 * 86400))
        see(text("Free plan")); see(text("Ends")); XCTAssertTrue(text("Ends").label.contains("\(year)"), "A year from today reads as today"); snap("account-free")
        XCTAssertFalse(button("Manage").exists); XCTAssertFalse(button("See plans").exists)
    }

    /// Given a free plan while the app was open, or before it opened: "See plans" has nothing to sell them, so it closes again.
    func testAFreePlanGivenLaterClosesThePlans() {
        for cloud in ["given", "free"] {
            launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-cloud", cloud, "-net", "trialover"], store: "uitest-filled")
            let box = see(app.descendants(matching: .any)["composer"].firstMatch)
            box.tap(); box.typeText("What now?"); send()
            see(button("See plans"), 20).tap()
            let empty = text("The App Store has no plans"), title = text("Keep your coach"), end = Date.now.addingTimeInterval(12)
            while Date.now < end, !empty.exists, title.exists || !button("See plans").exists { usleep(200_000) }
            XCTAssertFalse(empty.exists, "\(cloud): it says there are no plans to someone who has one")
            sleep(2); XCTAssertFalse(title.exists, "\(cloud): the plans stay open"); XCTAssertFalse(empty.exists)
        }
    }

    func testAnEmptyChatFitsWithTheKeyboardOpen() {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-net", "script"], store: "uitest-filled")
        let screen = app.windows.firstMatch.frame, greeting = see(text("What's on your mind?")); sleep(1); snap("chat-new")
        func check(from top: CGFloat, to bottom: CGFloat, line: UInt = #line) {
            for e in [greeting, button("What should I do today?"), button("I'm wiped out"), button("Change something in my plan")] {
                XCTAssertTrue(e.frame.minX >= 0 && e.frame.maxX <= screen.maxX && e.frame.minY >= top && e.frame.maxY <= bottom, "\(e.label) is cut off: \(e.frame)", line: line)
            }
        }
        let box = see(app.descendants(matching: .any)["composer"].firstMatch), title = see(app.staticTexts["Coach"].firstMatch)
        check(from: title.frame.maxY, to: box.frame.minY)
        box.tap(); see(app.keyboards.firstMatch); sleep(1); snap("chat-new-keyboard")
        check(from: title.frame.maxY, to: box.frame.minY)
    }

    func testSignInAsksBeforeAnythingIsShared() async throws {
        // The App Store can't be reached, so there are no plans to show.
        let shop = try SKTestSession(configurationFileNamed: "Nines")
        shop.resetToDefaultState(); shop.clearTransactions()
        try await shop.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        launch(demo: nil, ["-mode", "none", "-cloud", "new", "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap()
        see(text("Save your spot")); see(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Apple'")).firstMatch); snap("sign-in")
        button("Sign in for testing").tap()
        see(text("What your coach sees")); see(text("made by Anthropic")); snap("consent")
        XCTAssertFalse(app.staticTexts["Your coach"].exists, "Nothing starts before they agree")
        scroll(to: button("Not now")); button("Not now").tap(); see(button("Sign in for testing")).tap()
        scroll(to: button("I agree")); button("I agree").tap()
        // The free trial can be started anyway.
        see(text("Start free")); see(text("You won't be charged")); see(text("Couldn't reach the App Store")); XCTAssertFalse(option("Monthly").exists); snap("start-free-no-plans")
        XCTAssertFalse(app.staticTexts["Your coach"].exists, "They hear what's free before it starts")
        scroll(to: button("Start my free trial")); button("Start my free trial").tap()
        see(app.staticTexts["Your coach"].firstMatch, 20); snap("signed-in")
    }

    /// Their old phone locked the backup, and iCloud Keychain hasn't brought the key.
    func testANewPhoneNeedsTheKey() {
        launch(demo: nil, ["-mode", "none", "-cloud", "locked", "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(text("Your backup is locked")); snap("backup-locked")
        see(button("Look again")).tap(); see(text("The key isn't here yet"))
        let field = see(app.descendants(matching: .any)["recovery-field"].firstMatch)
        field.tap(); field.typeText("0000-0000-0000-0000-0000-0000-00VN"); scroll(to: button("Unlock")); button("Unlock").tap(); see(text("That isn't a recovery code"))
        field.tap(); field.typeText(XCUIKeyboardKey.delete.rawValue + "M"); scroll(to: button("Unlock")); button("Unlock").tap()
        // It's all back, and what the old phone could use is asked for again, because iOS asks on each phone.
        see(text("Everything's here"), 20); see(button("Connect again")); snap("restored"); button("Later").tap()
        see(button("Coach")).tap(); see(text("Good session today"))
        // Settings has the code for next time.
        account("trial")
        scroll(to: button("Recovery code")); button("Recovery code").tap()
        see(app.descendants(matching: .any)["recovery-code"].firstMatch); see(text("iCloud Keychain")); snap("recovery-code")
    }

    private func signUp(_ cloud: String) throws {
        let shop = try SKTestSession(configurationFileNamed: "Nines")
        shop.resetToDefaultState(); shop.clearTransactions(); shop.disableDialogs = true
        launch(demo: nil, ["-mode", "none", "-cloud", cloud, "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(text("What your coach sees")); scroll(to: button("I agree")); button("I agree").tap()
    }

    private func option(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }

    func testPickingAPlanWhileSigningUp() throws {
        try signUp("new")
        see(text("Start free")); see(button("Start my free trial")); XCTAssertTrue(see(option("Monthly")).label.contains("$19.99")); snap("start-free")
        option("Monthly").tap()
        see(button("Go monthly for $19.99")); see(text("charged to your Apple Account")); snap("start-monthly")
        button("Go monthly for $19.99").tap()
        see(app.staticTexts["Your coach"].firstMatch, 30)
    }

    /// A phone that already had its trial isn't promised another one, and they can still look inside.
    func testSigningUpWithoutATrial() throws {
        try signUp("newout")
        see(text("already had its free trial")); see(button("Go monthly for $19.99")); XCTAssertFalse(option("Free trial").exists); snap("start-no-trial")
        scroll(to: button("Not now")); button("Not now").tap()
        see(app.staticTexts["Your coach"].firstMatch, 20)
    }

    func testTheChatSaysWhenTheTrialIsNearlyUsedUp() {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-cloud", "low", "-net", "script"], store: "uitest-filled")
        let box = see(app.descendants(matching: .any)["composer"].firstMatch)
        box.tap(); box.typeText("What now?"); send()
        see(text("85% of your free trial"), 20); see(button("See plans")); sleep(1)
        XCTAssertLessThan(button("See plans").frame.maxY, box.frame.minY + 8, "The message box covers it"); snap("trial-nearly-over-keyboard")
        text("What now?").tap(); XCTAssertTrue(app.keyboards.firstMatch.goesAway(within: 5)); sleep(1); snap("trial-nearly-over")
        button("See plans").tap(); see(text("Keep your coach"))
    }

    func testTheEndOfTheTrialOffersPlans() throws {
        // A made-up App Store with our plan.
        let shop = try SKTestSession(configurationFileNamed: "Nines")
        shop.resetToDefaultState(); shop.clearTransactions(); shop.disableDialogs = true
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-cloud", "out", "-net", "script", "-fail", "trialover@1"], store: "uitest-filled")
        let box = see(app.descendants(matching: .any)["composer"].firstMatch)
        box.tap(); box.typeText("What now?"); send()
        see(text("free trial on this phone is used up"), 20); snap("trial-over")
        see(button("See plans")).tap(); see(text("Keep your coach")); see(button("Go monthly for $19.99")); snap("plans")
        XCTAssertTrue(button("Restore purchases").exists); XCTAssertTrue(button("Have a code?").exists)
        // Once they've bought one, their message gets its answer without being sent again.
        button("Go monthly for $19.99").tap()
        XCTAssertTrue(text("Keep your coach").goesAway(within: 30)); XCTAssertTrue(button("See plans").goesAway(within: 20))
        see(text("What now?")); sleep(3); XCTAssertFalse(button("Try again").exists); snap("trial-bought")
    }

    func testMovingInFromTheOtherApp() {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-net", "script", "-movein", "1"], store: "uitest-filled")
        see(text("Bring in your other Nines?")); see(text("1 message")); snap("move-in")
        button("Not now").tap(); XCTAssertFalse(text("Moved along with you").exists)
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-net", "script", "-movein", "1"], store: "uitest-filled")
        see(button("Replace what's here")).tap()
        see(text("Everything's here")); snap("moved-in"); see(button("Later")).tap()
        see(button("Coach")).tap(); see(text("Moved along with you")); snap("moved-in-chat")
        // Still there after a restart.
        launch(demo: nil, ["-mode", "live"], store: "uitest-filled")
        see(button("Coach")).tap(); see(text("Moved along with you"))
    }

    /// A file like the personal app's, from someone called Robin, with a photo in the chat.
    private func moveFile() throws -> URL {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).jpegData(withCompressionQuality: 0.8) { c in UIColor.systemOrange.setFill(); c.fill(CGRect(x: 0, y: 0, width: 300, height: 200)) }
        let at = Date.now.addingTimeInterval(-86400), day = at.formatted(.iso8601), later = at.addingTimeInterval(60).formatted(.iso8601)
        let things: [(kind: String, key: String, json: String)] = [
            ("profile", "me", #"{"committed":true,"facts":[],"goals":[],"name":"Robin","onboarded":true,"reliabilityTarget":0.9,"toured":true,"weightUnit":"kg"}"#),
            ("chat", "old-1", #"{"at":"\#(day)","attachments":[{"id":"photo-1","kind":"image","name":"Lunch","mime":"image/jpeg"}],"id":"old-1","role":"user","text":"Lunch from the other app"}"#),
            ("chat", "old-2", #"{"at":"\#(later)","attachments":[],"id":"old-2","role":"coach","text":"Good plate"}"#),
        ]
        var d = Data("Nines move 1\n".utf8)
        for t in things { d += Data(#"{"kind":"\#(t.kind)","key":"\#(t.key)","order":\#(at.timeIntervalSince1970),"size":\#(t.json.utf8.count)}"#.utf8) + Data("\n".utf8) + Data(t.json.utf8) }
        d += Data(#"{"file":"photo-1","size":\#(photo.count)}"#.utf8) + Data("\n".utf8) + photo + Data("{\"count\":4}\n".utf8)
        let url = URL.temporaryDirectory.appending(path: "Nines.ninesmove")
        try d.write(to: url)
        return url
    }

    /// iOS finds the app for the file, the way it does for a tap in Files or on a share sheet.
    func testOpeningAMoveFile() throws {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-net", "script"], store: "uitest-filled")
        see(app.descendants(matching: .any)["composer"].firstMatch)
        XCUIDevice.shared.system.open(try moveFile())
        see(text("Bring in your other Nines?"), 20); see(text("2 messages and 1 photo or file")); snap("move-file", after: 1)
        button("Replace what's here").tap()
        see(text("Everything's here")); snap("move-file-done", after: 1); button("OK").tap()
        see(button("Coach")).tap(); see(text("Lunch from the other app")); snap("move-file-chat", after: 1)
        // Opened while the app is closed.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-filled" }
        app.open(try moveFile())
        see(text("Bring in your other Nines?"), 20); button("Not now").tap()
        see(button("Coach")).tap(); see(text("Good plate"))
    }

    /// The personal app's own sample, picked in Settings. Put `Sample.ninesmove` in the simulator's Files (On My iPhone) and set TEST_RUNNER_MOVE_SAMPLE=1.
    func testTheSampleComesInFromSettings() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["MOVE_SAMPLE"] == nil, "Only with the sample in Files")
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "settings", "-net", "script"], store: "uitest-filled")
        let pick = button("Bring in your other Nines"); scroll(to: pick); snap("account-move", after: 1); see(pick).tap()
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Sample'")).firstMatch
        if !file.appears(within: 8) { button("Browse").tap(); if !file.appears(within: 5) { app.descendants(matching: .any).matching(NSPredicate(format: "label == 'On My iPhone'")).firstMatch.tap() } }
        see(file); snap("move-picker", after: 1); file.tap()
        if button("Open").appears(within: 3) { button("Open").tap() }
        see(text("Bring in your other Nines?"), 20); snap("sample-ask", after: 1)
        for part in ["169 check-offs", "20 workouts", "38 meals", "3 messages", "1 photo or file"] { see(text(part)) }
        button("Replace what's here").tap()
        see(text("Everything's here")); (button("Later").exists ? button("Later") : button("OK")).tap(); snap("sample-today", after: 2)
        button("Plan").tap(); snap("sample-plan", after: 2)
        button("Quilt").tap(); snap("sample-quilt", after: 2)
        button("Coach").tap(); see(text("My lunch today")); snap("sample-chat", after: 2)
    }

    func testAMoveFileWaitsForTheSignIn() throws {
        launch(demo: nil, ["-mode", "none", "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach"))
        XCUIDevice.shared.system.open(try moveFile())
        see(text("Sign in, and your things come in right after."), 20); snap("move-file-sign-in", after: 1); button("OK").tap()
        button("Meet your coach").tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(text("Bring in your other Nines?"), 20); button("Replace what's here").tap()
        see(text("Everything's here")); button("OK").tap()
        see(button("Coach")).tap(); see(text("Lunch from the other app"))
    }

    /// Opened twice, then a broken one: the first makes room, nothing is there twice, and a broken file changes nothing.
    func testAMoveFileTwiceAndThenABrokenOne() throws {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach", "-net", "script"], store: "uitest-filled")
        see(app.descendants(matching: .any)["composer"].firstMatch)
        XCUIDevice.shared.system.open(try moveFile()); see(text("Bring in your other Nines?"), 20)
        XCUIDevice.shared.system.open(try moveFile()); sleep(3); see(text("Bring in your other Nines?"), 20)
        button("Replace what's here").tap(); see(text("Everything's here")); button("OK").tap()
        // The same file once more, on top of what it brought.
        XCUIDevice.shared.system.open(try moveFile()); see(text("Bring in your other Nines?"), 20)
        button("Replace what's here").tap(); see(text("Everything's here")); button("OK").tap()
        see(button("Coach")).tap(); see(text("Good plate"))
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Good plate'")).count, 1)
        // Cut off halfway, as after a failed download.
        let whole = try moveFile(), half = try Data(contentsOf: whole)
        try half.prefix(half.count / 2).write(to: whole)
        XCUIDevice.shared.system.open(whole)
        see(text("This file can't be read, so nothing was changed"), 20); snap("move-file-broken", after: 1); button("OK").tap()
        see(text("Good plate")); XCTAssertFalse(text("Bring in your other Nines?").exists)
    }

    /// Nobody has the code any more. A new backup starts, and the old one is only given up after a second yes.
    /// Backups made before they were locked still open, and are locked from then on.
    func testABackupFromBeforeTheLockOpens() {
        launch(demo: nil, ["-mode", "none", "-cloud", "unlocked", "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(text("Everything's here"), 20); XCTAssertFalse(text("Your backup is locked").exists); button("Later").tap()
        see(button("Coach")).tap(); see(text("Good session today")); snap("unlocked-restored")
        see(button("Settings")).tap(); scroll(to: button("Recovery code")); see(text("Up to date"), 20); button("Recovery code").tap(); see(app.descendants(matching: .any)["recovery-code"].firstMatch)
    }

    /// The coach drops out, or its time runs out, halfway through a set. The workout goes on, and so does what they wrote.
    func testTheCoachDropsOutMidWorkout() {
        for (way, says) in [("break", "The connection dropped"), ("offline", "You're offline"), ("monthover", "It's back on January 1")] {
            launch(demo: nil, ["-mode", "live", "-filled", "1", "-net", "script", "-fail", "\(way)@1", "-exercise", "Goblet squat"], store: "uitest-filled")
            see(button("set-done")).tap(); see(button("Skip rest"))
            see(button("Coach")).tap(); let box = see(app.descendants(matching: .any)["composer"].firstMatch)
            box.tap(); box.typeText("My shoulder hurts"); send()
            see(text(says), 40); see(button("Try again")); snap("mid-workout-\(way)")
            app.swipeDown(velocity: .fast); if !button("all-exercises").isHittable { app.swipeDown(velocity: .fast) }
            for _ in 0..<2 { if button("Skip rest").appears(within: 1) { button("Skip rest").tap() }; see(button("set-done")).tap(); sleep(1) }
            see(button("finish-workout")).tap(); see(button("sew-in")).tap()
            see(button("Today")); sleep(2); see(button("Coach")).tap(); see(text("You: My shoulder hurts")); sleep(3); snap("after-\(way)")
            // Still there, once, and it can still be sent.
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'You: My shoulder hurts'")).count, 1, way)
            see(text(says)); see(button("Try again")).tap(); XCTAssertTrue(text(says).goesAway(within: 20), way); XCTAssertTrue(button("Try again").goesAway(within: 5), way)
        }
    }

    func testALostRecoveryCodeStartsANewBackup() {
        launch(demo: nil, ["-mode", "none", "-cloud", "locked", "-devlogin", "Sam", "-net", "script"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(button("Makes sense")).tap(); see(button("Sign in for testing")).tap()
        see(text("Your backup is locked")); scroll(to: button("Start a new backup")); button("Start a new backup").tap()
        see(text("deleted for good")); snap("backup-start-over"); button("Delete the old one").tap()
        see(app.staticTexts["Your coach"].firstMatch, 20)
        account("trial"); scroll(to: button("Recovery code")); button("Recovery code").tap(); see(app.descendants(matching: .any)["recovery-code"].firstMatch)
    }

    /// The server is down. Nothing is deleted here before it's deleted there, and they hear that it didn't work.
    func testAnAccountThatCannotBeDeletedYetStays() {
        for cloud in ["broken", "expired"] {
            account(cloud); see(text("Settings")); scroll(to: button("Delete account")); button("Delete account").tap(); see(button("Delete everything")).tap()
            see(text(cloud == "broken" ? "Something went wrong on our side" : "Sign in again")); snap("delete-failed-\(cloud)")
            XCTAssertFalse(button("Meet your coach").exists); button("Close").tap(); see(button("piece-walk"))
        }
    }

    /// Each way a reply can go wrong on the way through our server: they're told, their message stays once, and there's a way on.
    func testEveryWayAReplyCanFail() {
        let ways: [(mode: String, says: String, then: String?)] = [
            ("busy", "swamped right now", "Try again"), ("limit", "Nothing you wrote is lost", "Try again"), ("monthover", "It's back on January 1", "Try again"),
            ("offline", "You're offline", "Try again"), ("break", "The connection dropped", "Try again"), ("signedout", "You've been signed out", "Sign in"), ("trialover", "free trial on this phone is used up", "See plans"),
            ("refusal", "I can't help with that one", nil),
        ]
        for w in ways {
            // Busy only once is tried again without a word, so here it stays busy.
            launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "coach"] + (w.mode == "busy" ? ["-net", "busy"] : ["-net", "script", "-fail", "\(w.mode)@1"]), store: "uitest-filled")
            let box = see(app.descendants(matching: .any)["composer"].firstMatch)
            box.tap(); box.typeText("What now?"); send()
            see(text(w.says), 40); snap("chat-\(w.mode)", after: 1)
            if let b = w.then { XCTAssertTrue(see(button(b)).isHittable, w.mode) } else { XCTAssertFalse(button("Try again").exists) }
            if w.then == "Try again", w.mode != "busy" { button("Try again").tap(); XCTAssertTrue(text(w.says).goesAway(within: 20), w.mode); XCTAssertTrue(button("Try again").goesAway(within: 5)) }
            if w.then == nil { box.tap(); box.typeText("Something else"); send(); see(text("You: Something else")); sleep(4); XCTAssertFalse(button("Try again").exists) }
            XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'You: What now?'")).count, 1, w.mode)
        }
    }

    /// The server is gone in the middle of a workout. Sets, the end and the quilt don't need it.
    func testAWorkoutNeedsNoServer() {
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-net", "offline", "-exercise", "Goblet squat"], store: "uitest-filled")
        for _ in 0..<3 { if button("Skip rest").appears(within: 1) { button("Skip rest").tap() }; see(button("set-done")).tap(); sleep(1) }
        see(button("finish-workout")); snap("offline-workout"); button("finish-workout").tap(); see(button("sew-in")).tap()
        see(button("Today")); sleep(2); snap("offline-after-workout")
        launch(demo: nil, ["-mode", "live", "-net", "offline"], store: "uitest-filled")
        see(button("Quilt")).tap(); let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'One exercise'")).firstMatch
        scroll(to: row); XCTAssertTrue(row.exists)
        // Told quietly. Nothing about the server gets in the way.
        button("Coach").tap(); snap("offline-coach", after: 1)
    }

    func testBeingSignedOutKeepsTheLogAndSaysSo() {
        account("expired")
        see(text("Settings")); scroll(to: button("Delete account")); see(text("You've been signed out")); see(text("Paused until you sign in")); snap("signed-out")
        button("Sign in").tap(); see(text("Everything you've logged is still on this phone")); snap("sign-in-again")
    }

    func testOfflineAccountStillOpens() {
        account("trial", ["-net", "offline"])
        see(text("Settings")); scroll(to: button("Delete account")); see(text("Waiting to reach Nines"), 20); snap("account-offline")
    }

    func testOnboardingWithTheDemoCoach() {
        launch(demo: nil, ["-mode", "none"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")   // a finished run leaves an onboarded person behind
        see(button("Meet your coach")).tap()
        see(button("Makes sense")); sleep(1); snap("welcome-2")
        see(button("Makes sense")).tap()
        snap("welcome-3")
        see(button("Look around with a demo coach")).tap()
        see(button("Get stronger"), 20)
        XCTAssertFalse(button("Send").exists, "nothing to send before something is picked")
        button("Get stronger").tap()
        XCTAssertTrue(button("Send").appears(within: 1), "Send appears on the first pick")
        button("Get stronger").tap()
        XCTAssertTrue(button("Send").goesAway(within: 2), "and goes when nothing is picked")
        button("Get stronger").tap(); send()
        see(button("3 days"), 20).tap()
        see(button("Full gym"), 20).tap()
        see(button("Bad knee"), 20).tap(); button("Lower back").tap(); snap("multi")
        send()
        see(button("Work got busy"), 20).tap()
        send()
        see(button("I'm in"), 30); snap("reveal")
        button("I'm in").tap()
        see(button("sew-cloth")); snap("picker")
        button("Lilac").tap(); button("sew-cloth").tap()
        see(button("Keep your picks")).tap()
        practise()
        see(button("piece-train")); snap("first-day")
    }

    func testTypingAnAnswerWorksAsWellAsPicking() {
        launch(demo: "interview", ["-mode", "demo"], store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Get stronger"), 20)
        let field = see(app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch)
        field.tap(); field.typeText("get stronger please")
        send()
        see(button("3 days"), 20)
    }

    // MARK: Losing the connection during setup, in live mode with a scripted server

    private let answers = [["Get stronger", "Send"], ["3 days"], ["Full gym"], ["Bad knee", "Send"], ["Work got busy", "Send"]]
    private func live(_ store: String, _ extra: [String]) { launch(demo: nil, ["-mode", "live", "-net", "script", "-split", "1"] + extra, store: store) }
    private func answer(_ i: Int) { for b in answers[i] { see(button(b), 20).tap() } }
    private func tryAgain(line: UInt = #line) { see(button("Try again"), 30, line: line).tap() }

    /// One plan, and every answer in the chat exactly once.
    private func checkSetup(line: UInt = #line) {
        see(button("Change something first"), 30, line: line); sleep(1)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label == 'Train'")).count, 1, "the plan is there once", line: line)
        button("Change something first").tap()
        see(app.scrollViews.firstMatch); for _ in 0..<2 { app.swipeDown() }
        var seen: [String: Int] = [:]
        for _ in 0..<5 {
            for a in ["Get stronger", "3 days", "Full gym", "Bad knee", "Work got busy"] {
                seen[a] = max(seen[a] ?? 0, app.staticTexts.matching(NSPredicate(format: "label == %@", "You: \(a)")).count)
            }
            app.swipeUp()
        }
        XCTAssertEqual(seen, ["Get stronger": 1, "3 days": 1, "Full gym": 1, "Bad knee": 1, "Work got busy": 1], line: line)
        XCTAssertFalse(button("Try again").exists, line: line)
    }

    // MARK: The chat while a reply arrives

    /// A set-up person in live mode, answered piece by piece the way the real API does it.
    private func chat(_ replies: String, fill: Int = 41) {
        app = XCUIApplication()
        app.launchArguments = ["-store", "uichat", "-fakekey", "1", "-mode", "live", "-filled", "1", "-net", "script", "-stream", "1", "-still", "1", "-screen", "coach", "-chatfill", "\(fill)"]
        app.launchEnvironment["REPLIES"] = replies
        app.launch()
        see(text("Old answer \(fill - 1)"))
        let box = see(app.descendants(matching: .any)["composer"].firstMatch)
        box.tap(); box.typeText("What about this week?"); send()
    }

    /// The day after, what the coach said is still in the chat, but no longer on Today.
    func testTodayDropsYesterdaysTexts() {
        chat(#"[[{"type":"text","text":"Full body today, start light."}]]"#, fill: 3)
        see(text("Full body today, start light"))
        app.terminate()
        func open(_ extra: [String]) {
            app.launchArguments = ["-store", "uichat", "-fakekey", "1", "-mode", "live", "-still", "1"] + extra
            app.launch()
            see(button("Today")).tap()
        }
        let said = app.descendants(matching: .any)["coach-texts"].firstMatch, line = app.staticTexts["day-line"].firstMatch
        open([]); see(said)
        XCTAssertTrue(said.label.contains("Full body today"), said.label)
        XCTAssertFalse(line.exists)
        snap("said-today")
        app.terminate()
        open(["-ahead", "1"]); see(line)
        XCTAssertFalse(said.exists, "Yesterday's text is still on Today")
        snap("day-after")
        button("Coach").tap(); see(text("Full body today, start light"))
    }

    /// The day here turns over at 3 AM. An app that's still open then has to turn with it.
    func testTodayTurnsOverAt3AMWhileOpen() {
        // A time zone where it's just before 3 AM right now, at least 25 seconds before.
        let now = Int(Date.now.timeIntervalSince1970), lead = 60 - now % 60 > 25 ? 1 : 2
        var offset = (3 * 60 - lead - now / 60 % 1440 + 2880) % 1440
        if offset > 14 * 60 { offset -= 1440 }
        let zone = String(format: "GMT%@%02d%02d", offset < 0 ? "-" : "+", abs(offset) / 60, abs(offset) % 60)
        app = XCUIApplication()
        app.launchArguments = ["-store", "uitest-3am", "-fakekey", "1", "-still", "1", "-mode", "demo", "-demo", "main", "-screen", "today"]
        app.launchEnvironment["TZ"] = zone
        app.launch()
        func weekday(_ minutes: Int) -> String {
            let f = DateFormatter(); f.dateFormat = "EEEE"; f.timeZone = TimeZone(secondsFromGMT: offset * 60)!
            return f.string(from: Date(timeIntervalSince1970: Double(now + minutes * 60)))
        }
        let said = app.descendants(matching: .any)["coach-texts"].firstMatch
        see(app.staticTexts[weekday(-24 * 60)].firstMatch); see(said)
        // Nobody touches the phone.
        see(app.staticTexts[weekday(0)].firstMatch, 130)
        see(app.staticTexts["day-line"].firstMatch)
        XCTAssertFalse(said.exists, "Yesterday's texts are still on Today")
    }

    /// Once they've scrolled up to read something, a reply must not move it.
    func testAReplyDoesNotMoveWhatTheyScrolledUpTo() {
        let long = (1...6).map { "Part \($0) of a long answer that wraps over a couple of lines in its bubble." }.joined(separator: "\\n\\n")
        chat(#"[[{"type":"pause","seconds":5},{"type":"text","text":"\#(long)"}]]"#)
        app.swipeDown(velocity: .slow)
        let old = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Old answer'")).allElementsBoundByIndex.first { $0.isHittable }!
        let name = old.label, before = old.frame.minY
        XCTAssertFalse(text("Part 6").exists, "The reply was done before they scrolled")
        sleep(14)   // the whole reply arrives below, out of sight
        XCTAssertTrue(text(name).exists, "What they were reading is gone from the screen")
        XCTAssertEqual(text(name).frame.minY, before, accuracy: 1, "The reply moved what they were reading")
        // Sending something is a way of saying: take me back down.
        let box = app.descendants(matching: .any)["composer"].firstMatch
        box.tap(); box.typeText("ok"); send()
        XCTAssertTrue(see(text("You: ok")).isHittable)
    }

    /// An answer that uses a search arrives in many blocks. Every part has to stay on screen once it's there.
    func testNothingVanishesWhileAReplyArrives() {
        chat(#"[[{"type":"text","text":"Let me check that for you."},{"type":"pause","seconds":9},{"type":"server_tool_use","id":"s1","name":"web_search","input":{}},{"type":"text","text":"Here is what I found, with one more thing to come."},{"type":"pause","seconds":4},{"type":"text","text":" And that is it."},{"type":"pause","seconds":6}]]"#)
        see(text("Let me check that"))
        see(text("Here is what I found"))
        XCTAssertTrue(text("Let me check that").exists, "The first part went away")
        see(text("And that is it"))
        XCTAssertTrue(text("Here is what I found").exists)
        // The reply ending is no reason to move. It ends during this wait.
        let writing = text("Let me check that").frame.minY
        sleep(8)
        XCTAssertEqual(text("Let me check that").frame.minY, writing, accuracy: 1, "The end of the reply moved the chat")
        snap("search-reply")
    }

    func testSetupSurvivesDroppedConnections() {
        // Hello, two of the answers, the plan as it's being written, and the step after it.
        live("uitest-net", ["-fresh", "1", "-fail", "offline@1,break@2,offline@4,break@6,offline@7"])
        tryAgain(); answer(0)
        tryAgain(); answer(1)
        answer(2); tryAgain(); snap("net-back")
        answer(3); answer(4)
        tryAgain(); tryAgain()
        checkSetup()
    }

    func testSetupSurvivesClosingTheAppMidReply() {
        let store = "uitest-net-kill"
        live(store, ["-fresh", "1", "-fail", "hang@1"]); sleep(3); app.terminate()
        // Each launch picks the reply back up, then hangs on the next one.
        live(store, ["-fail", "hang@2"]); tryAgain(); answer(0); sleep(3); app.terminate()
        live(store, ["-fail", "hang@3"]); tryAgain(); answer(1); answer(2); sleep(3); app.terminate()
        live(store, ["-fail", "hang@3"]); tryAgain(); answer(3); answer(4); sleep(3); app.terminate()
        // Now the plan itself, closed after it's saved but before setup is finished.
        live(store, ["-fail", "hang@2"]); tryAgain(); sleep(5); snap("net-half"); app.terminate()
        live(store, []); tryAgain()
        checkSetup()
    }

    func testVoiceOverHearsTheNumbers() {
        launch("session", ["-sets", "5"])
        let reps = see(app.descendants(matching: .any)["reps"].firstMatch)
        XCTAssertEqual(reps.value as? String, "8")
        XCTAssertEqual(app.descendants(matching: .any)["kg"].firstMatch.value as? String, "20")
        launch("movement:goblet-squat")
        let at = see(app.descendants(matching: .any)["Position in the movement"].firstMatch)
        XCTAssertTrue((at.value as? String ?? "").hasSuffix("percent"), "\(String(describing: at.value))")
        launch("coach", ["-say", "had eggs"])
        see(text("You: had eggs"))
    }

    func testAFailedSignInIsExplained() {
        launch(demo: nil, ["-mode", "none", "-cloud", "broken", "-devlogin", "Sam"])
        see(button("Meet your coach")).tap()
        see(button("Makes sense")).tap()
        see(button("Sign in for testing")).tap()
        see(text("Something went wrong on our side")); snap("sign-in-failed")
        XCTAssertTrue(button("Sign in for testing").exists, "They can try again")
    }

    // MARK: Meals

    private func meals(_ state: String, _ screen: String = "today", _ extra: [String] = []) { launch(screen, ["-meals", state] + extra) }
    private func openMeals() { let m = button("meals"); if !m.exists { see(button("Plan")).tap() }; scroll(to: see(button("meals"))); button("meals").tap() }

    /// A week the coach came up with waits on Plan too, not only in the chat. Asking for another would throw it away.
    func testASuggestedWeekWaitsOnPlan() {
        meals("suggested", "plan"); see(button("look-meals")); XCTAssertFalse(button("plan-meals").exists); snap("plan-suggested")
        button("look-meals").tap(); see(text("This week's food")); button("Close").tap()
        see(button("look-meals"))
    }

    /// The end of a workout at the largest text: everything the coach says can be read, and the way out stays on the screen.
    func testTheEndOfAWorkoutAtTheLargestText() {
        launch("set", ["-set", "distance", "-sets", "1"] + Self.largest)
        see(button("finish-workout")).tap()
        if button("Skip").appears(within: 3) { button("Skip").tap() }
        XCTAssertTrue(see(button("sew-in")).isHittable); see(app.descendants(matching: .any)["Your block"].firstMatch)
        // Its texts are read out as one, so what counts is where the last one ends.
        let last = see(text("Showing up")); for _ in 0..<6 where last.frame.maxY > button("sew-in").frame.minY { app.swipeUp(velocity: .slow) }
        XCTAssertLessThanOrEqual(last.frame.maxY, button("sew-in").frame.minY + 1); snap("largest-summary")
        button("sew-in").tap(); XCTAssertTrue(button("sew-in").goesAway(within: 5))
    }

    func testAWeekOfFoodFromTheChat() {
        launch("coach")
        let field = see(app.descendants(matching: .any)["composer"].firstMatch); field.tap(); field.typeText("Can you plan my meals for the week?"); send()
        see(text("allergies"), 30); snap("meals-ask")
        field.tap(); field.typeText("I'm allergic to nuts"); send()
        let use = see(button("use-meals"), 40); scroll(to: use); snap("meals-plan-card")
        // The card moves up while the coach is still writing, so a tap waits for its last words, like a person would.
        see(text("friday dinner's yours"), 20)
        // A label to read doesn't stand in the way, and shows which one.
        button("plan-notes").tap(); see(text("Whole wheat bread")); snap("meals-look-labels"); button("Close").tap()
        button("Look first").tap(); see(text("This week's food")); snap("meals-look"); button("Close").tap()
        see(use).tap(); see(button("Open meals"), 20); XCTAssertFalse(button("Look first").exists); snap("meals-accepted"); button("Open meals").tap()
        see(button("groceries")); snap("meals-week")
    }

    private var largeText: Bool { UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory }
    /// In the top half at ordinary text sizes. Cards grow with larger text, but all of it still has to be clear of the tab bar.
    private func seenWithoutScrolling(_ e: XCUIElement, line: UInt = #line) {
        let end = largeText ? button("tab-plan").frame.minY : app.windows.firstMatch.frame.height * 0.45
        XCTAssertLessThan(e.frame.maxY, end, "Meals should be seen without scrolling", line: line)
    }

    /// The food plan on Plan is a glance, however much the coach once wrote.
    func testALongFoodPlanStaysShortOnPlan() {
        launch("plan", demo: "main", ["-long", "1"])
        let meals = see(button("plan-meals"))
        snap("plan-long-top"); seenWithoutScrolling(meals)
        let card = app.descendants(matching: .any)["food-card"].firstMatch, details = button("food-details")
        scroll(to: details); snap("plan-long-food")
        if !largeText { XCTAssertLessThan(card.frame.height, 290, "The food card is meant to be a glance") }
        XCTAssertFalse(app.descendants(matching: .any)["food-summary"].exists, "No sentence of it fits, so none is shown")
        details.tap(); see(text("This is a high-protein")); snap("food-details-long")
        let note = button("guideline-2"); scroll(to: note); XCTAssertEqual(note.label, "Note 3"); XCTAssertFalse(text("Plan the weekend before").exists); snap("food-details-folded")
        note.tap(); see(text("Plan the weekend before")); app.swipeUp(velocity: .slow); snap("food-details-open")
        scroll(to: button("change-food")); snap("food-details-end"); button("change-food").tap()
        let field = see(app.descendants(matching: .any)["composer"].firstMatch); XCTAssertEqual(field.value as? String, "change my food plan: ")
    }

    /// Every screen with the coach's words on it, with each of them at its limit and as long as they once got.
    /// Buttons stay on the screen and can be tapped, and what makes food safe is there to the last word.
    // Two tests, so two simulators can share them.
    func testEveryScreenHoldsTextAtTheLimits() { everyScreenHolds("limits") }
    func testEveryScreenHoldsLongTextFromBefore() { everyScreenHolds("old") }
    private func everyScreenHolds(_ w: String) {
        func open(_ screen: String, _ extra: [String] = []) { launch(screen, demo: "main", ["-wordy", w] + extra) }
        let hot = "It's ready when the middle reads 165°F."
        open("today", ["-meals", "active"]); see(button("start-workout")); snap("wordy-\(w)-today")
        let ate = button("ate-it"); scroll(to: ate); XCTAssertTrue(ate.isHittable); snap("wordy-\(w)-today-meal")
        button("tab-progress").tap(); sleep(1); snap("wordy-\(w)-quilt")
        button("tab-plan").tap(); see(button("meals")); snap("wordy-\(w)-plan"); button("meals").tap(); see(button("groceries")); snap("wordy-\(w)-meals")
        let recipe = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'recipe-'")).firstMatch
        scroll(to: recipe); recipe.tap(); see(text("How")); scroll(to: text(hot)); snap("wordy-\(w)-recipe")
        open("settings"); scroll(to: text("What your coach remembers")); snap("wordy-\(w)-settings")
        open("session", ["-sets", "4"]); XCTAssertTrue(see(button("set-done")).isHittable); snap("wordy-\(w)-session")
        button("all-exercises").tap(); sleep(1); snap("wordy-\(w)-exercises")
        open("plan", ["-road", "marathon"]); let road = button("road"); scroll(to: road); snap("wordy-\(w)-plan-road"); road.tap(); see(app.staticTexts["week-name"].firstMatch); snap("wordy-\(w)-road")
        button("Back").tap(); see(road); scroll(to: button("food-details")); snap("wordy-\(w)-plan-food")
        open("set", ["-set", "distance"]); XCTAssertTrue(see(button("Start")).isHittable); snap("wordy-\(w)-distance")
        open("count", ["-set", "distance", "-so", "600"]); XCTAssertTrue(see(button("count-done")).isHittable); snap("wordy-\(w)-count")
        open("set", ["-set", "versions"]); XCTAssertTrue(see(button("set-done")).isHittable); XCTAssertTrue(button("version-1").exists); snap("wordy-\(w)-versions")
        // The rest after a set has nothing to check that the one with a question, next, doesn't have too.
        if Self.shots != nil { open("session-rest"); sleep(2); snap("wordy-\(w)-rest") }
        open("rest", ["-set", "ask", "-sets", "3"]); XCTAssertTrue(see(app.descendants(matching: .any)["felt-scale"].firstMatch).isHittable); XCTAssertTrue(button("Skip rest").isHittable); snap("wordy-\(w)-ask")
        open("plan", ["-meals", "prep"]); see(button("meals")).tap(); scroll(to: button("prep")); button("prep").tap()
        see(app.staticTexts["prep-step"].firstMatch); see(text(hot)); snap("wordy-\(w)-prep")
    }

    func testTheFoodCardAndItsDetails() {
        self.meals("active", "plan", ["-avoid", "nuts, kiwi"])
        XCTAssertTrue(see(button("meals")).isHittable); snap("plan-meals-top")
        scroll(to: button("food-details")); see(text("Protein first")); snap("plan-food"); button("food-details").tap()
        see(text("Avoid")); XCTAssertTrue(text("Nuts").exists); snap("food-details")
        XCTAssertFalse(text("Meals that fit").exists, "Meals has the real ones")
        button("Back").tap(); see(button("food-details"))
    }

    /// Three ways to the week's food, each without looking for it.
    func testMealsAreEasyToFind() {
        self.meals("active", "plan")
        let row = see(button("meals"))
        XCTAssertTrue(row.isHittable); seenWithoutScrolling(row); XCTAssertEqual(row.frame.minX, 20, accuracy: 1)
        row.tap(); see(button("groceries")); button("Back").tap()
        button("tab-today").tap()
        let link = button("today-meals"); scroll(to: link); snap("today-meals-link")
        XCTAssertGreaterThanOrEqual(link.frame.height, 44); XCTAssertGreaterThanOrEqual(link.frame.width, 44)
        link.tap(); see(button("groceries")); button("Close").tap()
        // Without a plan the same place offers one.
        launch("plan"); see(text("No plan yet")); snap("plan-no-meals"); button("plan-meals").tap(); see(text("allergies"), 30)
    }

    func testEatingAPlannedMeal() {
        meals("active")
        let ate = see(button("ate-it")); scroll(to: ate); snap("today-meal")
        ate.tap(); see(text("logged")); snap("today-meal-logged")
        see(button("Undo")).tap(); see(button("ate-it"))
        button("ate-something-else").tap(); snap("today-something-else", after: 2)
    }

    func testMealStatesOnToday() {
        meals("missed"); scroll(to: see(button("cook-tonight"))); snap("meals-missed")
        button("cook-tonight").tap(); see(text("Oven to")); button("Minimise").tap()
        XCTAssertTrue(button("cook-tonight").goesAway(within: 2)); XCTAssertFalse(button("cook-tonight").appears(within: 1))
        meals("frozen", "today", ["-evening", "1"]); scroll(to: see(button("Moved it"))); snap("meals-frozen")
        button("Swap it").tap(); see(text("Have this instead")); button("Close").tap()
        see(button("Moved it")).tap(); XCTAssertTrue(button("Moved it").goesAway(within: 2)); XCTAssertFalse(button("Moved it").appears(within: 1))
    }

    func testSwapARecipeAndTheGroceriesFollow() {
        meals("active", "plan"); openMeals()
        see(button("recipe-bowl")); snap("meals-screen"); scroll(to: button("recipe-bowl")); button("recipe-bowl").tap()
        see(text("For ")); snap("recipe")
        XCTAssertFalse(button("tab-today").exists); XCTAssertTrue(button("Cook again").isHittable)
        button("More portions").tap(); see(text("Now on your list")); snap("recipe-more")
        button("Swap it").tap(); see(text("Have this instead")); snap("swap")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'idea-'")).firstMatch.tap()
        see(button("Back")).tap(); scroll(to: see(button("groceries"))); button("groceries").tap()
        see(app.descendants(matching: .any)["bought"].firstMatch); snap("groceries-after")
    }

    /// What only a label can say is on the plan, the recipe, the list and the swap, and never in the way.
    func testCheckTheLabelIsEverywhereItMatters() {
        meals("open", "plan", ["-avoid", "nuts, kiwi"]); openMeals()
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Check 1 label for nuts'")).firstMatch); see(text("Only checked for the word kiwi")); snap("labels-meals")
        scroll(to: see(button("recipe-eggs"))); button("recipe-eggs").tap()
        see(text("Check 1 label for nuts")); snap("labels-recipe")
        scroll(to: app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Check the label for nuts'")).firstMatch); app.swipeUp(velocity: .slow); snap("labels-recipe-row", after: 1); button("Back").tap()
        scroll(to: see(button("groceries"))); button("groceries").tap()
        let bread = app.buttons.matching(NSPredicate(format: "label CONTAINS 'bread' AND label CONTAINS 'Check the label for nuts'")).firstMatch
        scroll(to: see(bread)); snap("labels-groceries"); bread.tap(); XCTAssertTrue(bread.isSelected); snap("labels-groceries-ticked", after: 1)
    }

    /// An allergy that comes after the plan: nothing with it can be cooked or eaten from here, frozen or not.
    func testAnAllergyThatComesLater() {
        meals("active", "today", ["-avoid", "dairy"])
        scroll(to: see(button("today-swap"))); snap("later-today"); XCTAssertFalse(button("ate-it").exists)
        button("today-swap").tap(); see(text("Have this instead")); XCTAssertFalse(app.buttons["idea-oats"].exists); snap("later-swap"); button("Close").tap()
        openMeals(); see(text("dairy in them")); see(button("swap-refused")); snap("later-meals")
        scroll(to: see(button("recipe-bowl"))); button("recipe-bowl").tap()
        see(text("You avoid dairy")); XCTAssertFalse(button("Cook again").exists); XCTAssertFalse(button("cook-this").exists); snap("later-recipe"); button("Back").tap()
        scroll(to: see(button("groceries"))); button("groceries").tap(); see(app.buttons.matching(NSPredicate(format: "label CONTAINS 'You avoid dairy'")).firstMatch); snap("later-groceries")
    }

    func testTickingGroceries() {
        meals("open", "plan"); openMeals()
        scroll(to: see(button("groceries"))); button("groceries").tap()
        let bought = see(app.descendants(matching: .any)["bought"].firstMatch); XCTAssertTrue(bought.label.hasPrefix("0 of"), bought.label); snap("groceries")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'buy-'")).firstMatch
        first.tap(); XCTAssertTrue(bought.label.hasPrefix("1 of"), bought.label); XCTAssertTrue(first.isSelected); snap("groceries-ticked")
        first.tap(); XCTAssertTrue(bought.label.hasPrefix("0 of"), bought.label)
        let more = app.textFields["Add something else"].firstMatch
        for _ in 0..<8 where !more.exists || !more.isHittable || more.frame.maxY > app.windows.firstMatch.frame.maxY - 90 { app.swipeUp(velocity: .slow) }
        snap("groceries-end"); more.tap(); more.typeText("Foil\n"); see(button("buy-foil"))
    }

    func testCookingAStepAtATime() {
        meals("open", "plan"); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap()
        let step = see(app.staticTexts["prep-step"].firstMatch); XCTAssertEqual(step.label, "Oven to 425°F"); snap("prep")
        button("prep-done").tap(); see(text("Brown the turkey")); XCTAssertEqual(button("prep-done").label, "Done, start 8 min")
        button("prep-done").tap(); see(text("Season the chicken")); see(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Turkey, pan'")).firstMatch); snap("prep-timer")
        button("Steps").tap(); choose("Back a step"); see(text("Brown the turkey"))
        button("Skip").tap(); see(text("Season the chicken"))
        // What they've done is there after the app closes.
        button("Minimise").tap(); see(button("prep")).tap(); see(text("Season the chicken"))
    }

    func testATimerTakesTheStage() {
        meals("ring", "plan"); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap()
        see(button("prep-seen")); see(text("165°F")); snap("prep-ringing")
        button("prep-more").tap(); see(app.staticTexts["prep-step"].firstMatch); snap("prep-more")
        XCTAssertFalse(button("prep-seen").exists)
    }

    func testCookingHandsFree() {
        app = XCUIApplication()
        app.launchArguments = ["-store", "uitest", "-fakekey", "1", "-duetoday", "1", "-quiet", "1", "-ears", "script", "-mode", "demo", "-demo", "main", "-screen", "plan", "-meals", "open"]
        app.launchEnvironment["HEARD"] = "[\"\", \"done\", \"\", \"done\", \"skip\"]"
        app.launch(); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap()
        see(button("hands-free")).tap(); says("Oven to 425"); snap("prep-voice-speaking")
        says("Listening"); usleep(500_000); snap("prep-voice-listening")
        see(text("Brown the turkey"), 20); see(text("Season the chicken"), 20); see(text("Chicken in the oven"), 20)
        button("hands-free-stop").tap(); see(button("hands-free")); XCTAssertFalse(bar.exists)
    }

    /// Two timers at once, and the app is gone: both still ring.
    func testCookingTimersRingWithTheAppClosed() {
        turnOnNotifications()
        meals("soon", "plan", ["-reopen", "1"]); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap()
        see(app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Chili, simmer'")).firstMatch)
        app.terminate()
        pullDownLockScreen()
        for name in ["Time's up: Chicken, oven", "Time's up: Chili, simmer"] { see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch, 60) }
        // Until iOS turns it over, it says when they ended.
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'ends '")).firstMatch); snap("lock-prep-alerts")
        // The card turns over by itself, though the app is gone.
        see(home.buttons["It's ready"].firstMatch, 150); snap("lock-prep-turned", after: 1)
        // Seen to from there, both alerts go away too.
        // The alert below has the same words as the card, so this looks for the name that only the card has on its own.
        func card(_ timer: String) -> XCUIElement { home.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", timer)).firstMatch }
        see(card("Chicken, oven")); press("It's ready", then: "Chili, simmer")
        XCTAssertTrue(card("Chicken, oven").goesAway(within: 15), "The card still shows the first timer"); see(card("Chili, simmer"))
        press("It's ready", then: "Fill 4 oat jars")
        XCTAssertTrue(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS \"Time's up\"")).firstMatch.goesAway(within: 15), "an alert is left over")
    }

    /// The coach left a text with iOS. It shows though the app is gone, and is in the chat afterwards, once.
    func testATextLeftForLaterShowsWithTheAppClosed() {
        turnOnNotifications()
        let live = ["-mode", "live", "-net", "script", "-reopen", "1", "-screen", "coach"]
        launch(demo: nil, live + ["-filled", "1", "-ahead", "1"], store: "uitest-ahead")
        see(button("Settings")); XCTAssertFalse(text("Shoes by the door?").exists)
        XCUIDevice.shared.press(.home); sleep(3); app.terminate()
        pullDownLockScreen()
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Shoes by the door?'")).firstMatch, 160); snap("lock-text-ahead", after: 1)
        launch(demo: nil, live, store: "uitest-ahead")
        see(button("Coach")).tap(); see(text("Shoes by the door?")); snap("text-ahead-in-chat", after: 1)
        XCTAssertEqual(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Shoes by the door?'")).count, 1)
    }

    /// The app is put away while the coach answers, and the answer never comes. iOS closes an app that doesn't end in time by itself.
    func testClosingWhileTheCoachIsStuckEndsInTime() {
        launch(demo: nil, ["-mode", "live", "-net", "hang", "-filled", "1", "-ahead", "1", "-screen", "coach"], store: "uitest-ahead")
        let box = see(app.descendants(matching: .any)["composer"].firstMatch)
        box.tap(); box.typeText("I'm sick"); send(); see(text("I'm sick"))
        XCUIDevice.shared.press(.home); sleep(40)
        XCTAssertNotEqual(app.state, .notRunning, "iOS closed it")
        back(); see(text("I'm sick"))
    }

    /// Both rang while the phone lay there. Neither hides under the other once they look.
    func testTimersThatRangEarlierAreBothInSight() {
        turnOnNotifications()
        meals("soon", "plan", ["-reopen", "1"]); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap(); see(app.staticTexts["prep-step"].firstMatch)
        app.terminate()
        func alert(_ name: String) -> XCUIElement { home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Time's up: \(name)")).firstMatch }
        // While the later alert is still at the top of the screen, a swipe would pull that down, not the Lock Screen.
        see(alert("Chili, simmer"), 90); XCTAssertTrue(alert("Chili, simmer").goesAway(within: 30), "The alert stays at the top of the screen")
        pullDownLockScreen(); snap("lock-prep-both-rang")
        let top = see(alert("Chili, simmer"))
        // iOS can open the Lock Screen with every app's alerts in one pile. Both names can be read on it, but a test only
        // finds the top one, so it swipes the pile open the way a person would. Both still have to be there.
        if !alert("Chicken, oven").appears(within: 3) {
            top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: -3)))
            snap("lock-prep-both-rang-open", after: 1)
        }
        see(alert("Chicken, oven")); see(alert("Chili, simmer"))
    }

    /// Done starts a timer, and the app is swiped away at once. The alert comes anyway.
    func testATimerRingsWhenTheAppClosesRightAfterIt() {
        turnOnNotifications()
        meals("minute", "plan", ["-reopen", "1"]); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap()
        see(button("prep-done")).tap(); app.terminate()
        pullDownLockScreen()
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS \"Time's up: Oats, soaking\"")).firstMatch, 75)
    }

    /// Done, 5 more minutes and It's ready, pressed on the Lock Screen while the app is in the background.
    func testCookingFromTheLockScreen() {
        meals("prep", "plan"); openMeals()
        scroll(to: see(button("prep"))); button("prep").tap(); see(app.staticTexts["prep-step"].firstMatch)
        XCUIDevice.shared.press(.home); sleep(2); pullDownLockScreen()
        see(home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Fill 4 oat jars'")).firstMatch); snap("lock-prep")
        press("Done", then: "Slice 2 peppers")
        back(); see(text("Slice 2 peppers"))
        meals("ring", "plan"); openMeals()
        XCUIDevice.shared.press(.home); sleep(2); pullDownLockScreen()
        see(home.buttons["It's ready"].firstMatch); snap("lock-prep-ringing")
        press("5 more min", then: "Step 9 of 12")
        back(); see(button("prep"))
    }

    func testMealsAtTheLargestText() {
        for state in ["active", "missed", "frozen"] { meals(state, "today", Self.largest + ["-evening", "1"]); see(button("tab-plan")); sleep(1)
            let first = button(["active": "ate-it", "missed": "Cook tonight", "frozen": "Moved it"][state]!)
            for _ in 0..<12 where !first.exists || !first.isHittable || first.frame.maxY > app.windows.firstMatch.frame.maxY - 110 { app.swipeUp(velocity: .slow) }
            snap("xxxl-today-\(state)"); XCTAssertTrue(first.isHittable, state) }
        meals("open", "plan", Self.largest); openMeals(); snap("xxxl-meals")
        // In the order they come in, as the page is only scrolled down.
        scroll(to: button("prep")); button("prep").tap()
        see(button("prep-done")); snap("xxxl-prep"); XCTAssertTrue(button("prep-done").isHittable); XCTAssertTrue(button("Skip").isHittable); goBack()
        see(button("Change it"))
        scroll(to: button("groceries")); button("groceries").tap(); see(app.staticTexts["Produce"].firstMatch); snap("xxxl-groceries", after: 1); goBack()
        let recipe = app.buttons.matching(NSPredicate(format: "label CONTAINS 'burrito bowl'")).firstMatch
        see(button("groceries")); scroll(to: recipe); recipe.tap(); see(button("More portions")); snap("xxxl-recipe")
    }

    // MARK: Accessibility

    /// Prints what Apple's audit says, for a person to read. Nothing here can fail, so it only runs along with the pictures.
    func testAudits() throws {
        try XCTSkipIf(Self.shots == nil, "Only for reading")
        continueAfterFailure = true
        for screen in ["today", "progress", "plan", "coach", "settings", "food", "form_check", "session", "session-rest", "session-hold", "movement:plank"] {
            launch(screen)
            sleep(5)
            try app.performAccessibilityAudit(for: [.contrast, .elementDetection, .hitRegion, .sufficientElementDescription, .trait]) { issue in
                print("AUDIT \(screen): \(issue.compactDescription) | \(issue.element?.debugDescription.split(separator: "\n").first { $0.contains("label") || $0.contains("→") } ?? "no element")")
                return true
            }
        }
    }

    /// VoiceOver would stop there and say nothing. At the top of the page and scrolled, as the fade behind the clock comes with scrolling.
    func testNothingIsWithoutAName() throws {
        for screen in ["today", "coach"] {
            launch(screen); see(button("tab-coach"))
            for scrolled in [false, true] {
                if scrolled { app.swipeUp() }
                try app.performAccessibilityAudit(for: .sufficientElementDescription) { issue in
                    XCTFail("\(screen)\(scrolled ? ", scrolled" : ""): \(issue.compactDescription) at \(issue.element.map { "\($0.frame)" } ?? "an unknown place")")
                    return true
                }
            }
        }
        // The audit lets a mark in a chart pass when it has a value, though VoiceOver would read only a bare number.
        launch("progress")
        scroll(to: text("The dashes are your"))
        let marks = app.otherElements.matching(NSPredicate(format: "value MATCHES '[0-9].*'"))
        XCTAssertTrue(marks.matching(NSPredicate(format: "label CONTAINS ' to '")).firstMatch.appears(within: 12), "The chart's own points are read")
        let unnamed = marks.matching(NSPredicate(format: "label == ''"))
        XCTAssertEqual(unnamed.count, 0, "Without a name: \(unnamed.allElementsBoundByIndex.map { "\($0.value ?? "") at \($0.frame)" })")
    }

    // MARK: Milestone quilts

    /// The week's last piece finishes the quilt, and it is on the Quilt page after.
    func testTheLastPieceOfAWeekFinishesAQuilt() {
        launch("today", ["-celebrate", "1", "-almost", "1"])
        see(button("piece-walk")).tap()
        see(text("1 week")); snap("milestone-live", after: 1)
        see(button("share-milestone")); button("close-milestone").tap()
        see(button("tab-progress")).tap()
        see(button("quilt-week-1")).tap(); see(text("1 week")); button("Close").tap()
        see(app.descendants(matching: .any)["next-quilt"].firstMatch); snap("milestone-shelf")
        XCTAssertTrue(app.descendants(matching: .any)["next-quilt"].firstMatch.label.contains("2 weeks"))
        app.descendants(matching: .any)["next-quilt"].firstMatch.tap(); see(text("Housetop")); snap("milestone-next-story")
    }

    func testAQuiltTellsItsStory() {
        launch("today", ["-celebrate", "1", "-milestone", "quarter:1"])
        see(button("quilt-story")).tap()
        see(text("Nine patch")); see(app.descendants(matching: .any)["see-a-real-one"].firstMatch)
        button("close-story").tap(); see(button("share-milestone")).tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].appears(within: 12))
    }

    func testAResultCanBeLeftOutOfThePicture() {
        launch("today", ["-celebrate", "1", "-milestone", "month:1"])
        let weight = see(button("win-Body weight"))
        XCTAssertEqual(weight.value as? String, "Not in the picture", "their body is theirs to show")
        weight.tap(); wait(weight, value: "In the picture")
        button("share-milestone").tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].appears(within: 12))
    }

    /// Only makes pictures: every quilt, how one is sewn, the largest text, and what's shared.
    func testMilestonePictures() throws {
        try XCTSkipIf(Self.shots == nil, "Only for the pictures")
        for m in ["week:1", "twoWeeks:1", "quarter:1", "half:1", "year:1"] + (1...9).map({ "month:\($0)" }) {
            launch("today", ["-celebrate", "1", "-milestone", m]); see(button("close-milestone")); snap("milestone-\(m.replacingOccurrences(of: ":", with: "-"))", after: 1)
        }
        for m in ["week:1", "month:4", "quarter:1", "year:1"] { launch("today", ["-celebrate", "1", "-milestone", m]); see(button("quilt-story")).tap(); see(app.descendants(matching: .any)["see-a-real-one"].firstMatch); snap("milestone-story-\(m.replacingOccurrences(of: ":", with: "-"))", after: 1) }
        for (name, cloths) in [("light", "sky,mustard,pink,lilac"), ("mixed", "teal,crimson,sky,mustard,pink"), ("one", "teal")] {
            for m in ["twoWeeks:1", "month:1", "month:4", "month:7", "quarter:1", "half:1", "year:1"] { launch("today", ["-celebrate", "1", "-milestone", m, "-cloths", cloths]); see(button("close-milestone")); snap("milestone-\(name)-\(m.replacingOccurrences(of: ":", with: "-"))", after: 1) }
        }
        for t in ["0.4", "1.5", "2.2", "3.0", "3.6", "4.2"] { launch("today", ["-celebrate", "1", "-milestone", "month:2", "-at", t]); see(button("close-milestone")); snap("milestone-sewing-\(t)", after: 1) }
        launch("today", ["-celebrate", "1", "-milestone", "month:1"] + Self.largest); see(button("close-milestone")); snap("milestone-largest", after: 1)
        launch("today", ["-celebrate", "1", "-milestone", "month:1", "-card", "1"]); see(app.images["shared-picture"].firstMatch); snap("milestone-card", after: 1)
        launch("today", ["-celebrate", "1", "-milestone", "year:1", "-card", "1"]); see(app.images["shared-picture"].firstMatch); snap("milestone-card-year", after: 1)
        launch("progress"); see(button("tab-progress")); snap("milestone-quilt-page", after: 1)
        launch("progress", ["-began", "4"]); see(button("tab-progress")); snap("milestone-quilt-new", after: 1)
        launch("progress", Self.largest); see(button("tab-progress")); app.swipeUp(); snap("milestone-quilt-largest", after: 1)
    }

    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    func testTheWorkoutStartsAtTheLargestText() {
        launch("today", Self.largest)
        let start = see(button("start-workout"))
        scroll(to: start); snap("largest-start")
        XCTAssertTrue(start.isHittable)
        let cant = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'cant-'")).firstMatch
        XCTAssertTrue(start.frame.minY < cant.frame.minY || start.frame.minX < cant.frame.minX, "Start comes first")
        start.tap()
        // It opens with a hold.
        see(button("hold-start"))
        button("Minimise").tap()
        XCTAssertEqual(see(button("start-workout")).label, "Back to it"); snap("largest-running")
    }

    /// Nothing they need in the middle of a set is a scroll away, whatever the text size.
    func testASetFitsTheScreenAtTheLargestText() {
        for (name, extra) in [("plates", ["-workout", "full-b", "-sets", "2"]), ("plain", ["-workout", "full-a", "-sets", "1"]), ("hold", ["-workout", "full-a", "-sets", "0"])] {
            launch("session", Self.largest + extra)
            let done = button(name == "hold" ? "hold-start" : "set-done")
            see(done); sleep(2); snap("largest-set-\(name)")
            let screen = app.windows.firstMatch.frame
            var seen = [done, button("Missed"), button("exercise-name"), button("Minimise"), button("all-exercises")]
            if name != "hold" { seen.append(app.descendants(matching: .any)["reps"].firstMatch) }
            if name == "plates" { seen += [app.descendants(matching: .any)["kg"].firstMatch, app.descendants(matching: .any)["plates"].firstMatch] }
            for (i, e) in seen.enumerated() {
                XCTAssertTrue(e.exists && screen.contains(e.frame.insetBy(dx: 0, dy: 1)), "\(name) \(i) is off the screen: \(e.exists ? "\(e.frame)" : "missing")")
                for o in seen.dropFirst(i + 1) where e.exists && o.exists { XCTAssertFalse(e.frame.insetBy(dx: 2, dy: 2).intersects(o.frame.insetBy(dx: 2, dy: 2)), "\(name): \(e) is under \(o)") }
            }
            button("exercise-name").tap()
            see(button("Reset view")); app.terminate()
        }
    }

    /// Signing in, agreeing and paying: every button can be reached and nothing runs off the side.
    func testTheAccountScreensAtTheLargestText() throws {
        func walk(_ name: String, to buttons: [String]) {
            let screen = app.windows.firstMatch.frame
            snap("xxxl-\(name)-0")
            for (i, b) in buttons.enumerated() {
                scroll(to: button(b)); snap("xxxl-\(name)-\(i + 1)")
                let f = button(b).frame
                XCTAssertTrue(button(b).isHittable && f.minX >= screen.minX && f.maxX <= screen.maxX, "\(b) can't be reached: \(f)")
            }
        }
        launch(demo: nil, ["-mode", "none", "-cloud", "new", "-devlogin", "Sam", "-net", "script"] + Self.largest, store: "uitest-\(Int(Date.now.timeIntervalSince1970))")
        see(button("Meet your coach")).tap(); see(app.buttons["Makes sense"].firstMatch); scroll(to: button("Makes sense")); button("Makes sense").tap()
        see(text("Save your spot")); sleep(1); walk("sign-in", to: ["Sign in for testing", "Look around with a demo coach"])
        for _ in 0..<6 where !button("Sign in for testing").isHittable { app.swipeDown(velocity: .slow) }
        button("Sign in for testing").tap()
        see(text("What your coach sees")); sleep(1)
        XCTAssertGreaterThan(text("What your coach sees").frame.minY, 0, "It starts at the top"); walk("consent", to: ["I agree", "Not now"])
        for _ in 0..<6 where !button("I agree").isHittable { app.swipeDown(velocity: .slow) }
        button("I agree").tap(); see(text("Start free")); sleep(1); walk("start", to: ["Start my free trial", "Have a code?", "Restore purchases"])

        let shop = try SKTestSession(configurationFileNamed: "Nines")
        shop.resetToDefaultState(); shop.clearTransactions()
        launch(demo: nil, ["-mode", "live", "-filled", "1", "-screen", "settings", "-cloud", "out"] + Self.largest, store: "uitest-filled")
        see(text("Settings")); for _ in 0..<3 { scroll(to: button("See plans")) }; snap("xxxl-account"); button("See plans").tap()
        see(text("Keep your coach")); see(button("Go monthly for $19.99")); walk("plans", to: ["Go monthly for $19.99", "Have a code?", "Restore purchases"])
    }

    /// Pictures for a person to look at.
    func testLargestText() throws {
        try XCTSkipIf(Self.shots == nil, "Only for the pictures")
        for screen in ["today", "progress", "plan", "coach", "settings", "session", "session-rest", "session-hold"] {
            launch(screen, Self.largest)
            sleep(5); snap("xxxl-\(screen)")
        }
    }

    // MARK: Training of any kind

    func testTheRoadFromPlanToOneWeek() {
        launch("plan", ["-road", "marathon"])
        let card = see(button("road")); scroll(to: card); snap("plan-road")
        XCTAssertTrue(card.label.contains("Riverside Marathon"))
        card.tap()
        let strip = see(app.descendants(matching: .any)["road-strip"].firstMatch), before = strip.value as? String
        snap("road")
        strip.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)).tap()
        XCTAssertNotEqual(strip.value as? String, before); snap("road-past")
        let back = button("back-to-now"); scroll(to: back); back.tap()
        XCTAssertEqual(strip.value as? String, before)
        button("Back").tap(); see(button("road"))
    }

    func testPlanWithoutARoadHasNoCard() {
        launch("plan"); see(button("tab-plan")); XCTAssertFalse(button("road").exists)
    }

    func testALongRunFromStartToHowFar() {
        launch("count", ["-set", "distance", "-so", "9100"])
        let time = see(app.descendants(matching: .any)["count-up"].firstMatch); snap("count-up")
        button("Pause").tap(); XCTAssertEqual(see(time).label, "Paused"); snap("count-paused")
        button("Resume").tap()
        button("count-done").tap()
        let far = see(app.textFields["how-far"].firstMatch); XCTAssertEqual(far.value as? String, "26"); snap("how-far")
        button("Less").tap(); XCTAssertEqual(far.value as? String, "25.9")
        button("Save").tap(); see(button("finish-workout"), 6); snap("run-done")
    }

    /// Whatever has to be tapped is all on the screen, not under an edge.
    private func onScreen(_ e: XCUIElement, line: UInt = #line) {
        see(e, line: line)
        // It may still be moving into place.
        let end = Date.now.addingTimeInterval(3)
        func fits() -> Bool { app.windows.firstMatch.frame.contains(e.frame.insetBy(dx: 0, dy: 1)) && e.isHittable }
        while !fits(), Date.now < end { usleep(100_000) }
        XCTAssertTrue(fits(), "\(e) is off the screen: \(e.frame)", line: line)
    }

    /// For a session they did before opening the app. A ride's distance is extra.
    func testAlreadyDidItIsThereForEveryLongSet() {
        for size in [[], Self.largest] {
            for set in ["distance", "repeats", "time"] {
                launch("set", ["-set", set] + size); see(button("already-did-it")); snap("already-\(set)\(size.isEmpty ? "" : "-largest")", after: 1)
                onScreen(button("already-did-it")); onScreen(button("Missed")); onScreen(button("hold-start"))
            }
            button("already-did-it").tap()
            XCTAssertTrue(see(text("How long was it?")).frame.minY < see(app.textFields["how-far"].firstMatch).frame.minY, "The time comes first"); snap("time-late\(size.isEmpty ? "" : "-largest")")
            onScreen(button("save-effort")); XCTAssertTrue(button("save-effort").isEnabled, "Nobody has to know how far it was")
            button("save-effort").tap(); see(button("finish-workout")); wait(app.descendants(matching: .any)["Your block"].firstMatch, value: "all done")
        }
    }

    func testTheEndFitsTheScreenAtTheLargestText() {
        for (set, sets) in [("distance", "1"), ("end", "3")] {
            launch("set", ["-set", set, "-sets", sets] + Self.largest); see(button("finish-workout")); snap("largest-end-\(set)", after: 1)
            for e in [button("Minimise"), button("More"), button("undo-last"), button("finish-workout")] { onScreen(e) }
        }
        button("finish-workout").tap(); see(button("sew-in"))
    }

    /// A question may take the whole screen, but not the time that's left.
    func testTheTimeStaysWhileAQuestionIsOpenAtTheLargestText() {
        launch("rest", ["-set", "ask", "-sets", "3"] + Self.largest)
        see(text("How's the left knee?")); snap("largest-question", after: 1)
        let time = app.descendants(matching: .any)["rest-time"].firstMatch
        for e in [button("Minimise"), button("More"), button("Skip rest")] { onScreen(e) }
        XCTAssertTrue(app.windows.firstMatch.frame.contains(time.frame), "The time is off the screen: \(time.frame)")
        XCTAssertGreaterThanOrEqual(time.frame.minX, button("Minimise").frame.maxX); XCTAssertLessThanOrEqual(time.frame.maxX, button("More").frame.minX)
        button("skip-question").tap()
        XCTAssertTrue(time.goesAway(within: 5), "It goes back under the block once nothing is asked")
        onScreen(button("Skip rest")); snap("largest-question-gone")
    }

    func testNotSureKeepsTheTime() {
        launch("howfar", ["-set", "distance", "-so", "9100"])
        see(button("not-sure")).tap(); see(button("finish-workout"), 6)
    }

    func testRepeatsRestAtOnceAndCanBeChanged() {
        launch("set", ["-set", "repeats", "-sets", "2"]); see(text("Set 3 of 6")); snap("repeats")
        button("Start").tap(); see(button("count-done")).tap()
        see(button("Skip rest")); XCTAssertFalse(app.textFields["how-far"].exists); snap("repeats-rest")
        button("change-last").tap(); see(app.textFields["how-far"].firstMatch); button("Save").tap(); see(button("Skip rest"))
    }

    func testChoosingAnotherVersion() {
        launch("set", ["-set", "versions"])
        see(button("version-0")); snap("versions")
        button("version-2").tap(); see(text("Sit to stand")); see(text("For days the knee is sore")); snap("version-chair")
        button("version-0").tap(); see(text("Band squat"))
    }

    func testAPainQuestionNeverHoldsUpTheRest() {
        launch("rest", ["-set", "ask", "-sets", "3"])
        see(text("How's the left knee?")); XCTAssertTrue(button("Skip rest").isHittable); snap("felt")
        app.descendants(matching: .any)["felt-scale"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).tap()
        see(text("Left knee")); snap("felt-answered")
        button("Skip rest").tap(); see(text("Heel raise")); XCTAssertFalse(text("How's the left knee?").exists)
    }

    /// The end of a workout scrolls, and the scale is in the middle of it.
    func testScrollingOverTheScaleSaysNothing() {
        launch("rest", ["-set", "ask", "-sets", "1"]); see(button("Skip rest"))
        button("More").firstMatch.tap(); choose("Say how it felt")
        let scale = see(app.descendants(matching: .any)["felt-scale"].firstMatch); XCTAssertEqual(scale.value as? String, "Not answered")
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { scale.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).withOffset(CGVector(dx: 0, dy: y)) }
        at(0.6, 0).press(forDuration: 0.05, thenDragTo: at(0.62, -140)); sleep(1); snap("scale-scrolled")
        XCTAssertEqual(scale.value as? String, "Not answered", "Scrolling set a score")
        at(0.6, 0).press(forDuration: 0.05, thenDragTo: at(0.62, 140)); sleep(1)
        XCTAssertEqual(scale.value as? String, "Not answered", "Scrolling set a score")
        // Sideways it's a slider, and a tap works too.
        at(0.1, 0).press(forDuration: 0.05, thenDragTo: at(0.68, 0)); wait(scale, value: "7")
        at(0.23, 0).tap(); wait(scale, value: "2")
    }
    func testAnEmptyDistanceCannotBeSaved() {
        launch("howfar", ["-set", "distance", "-so", "9300"])
        let far = see(app.textFields["how-far"].firstMatch); XCTAssertTrue(button("save-effort").isEnabled)
        far.tap(); see(app.keyboards.firstMatch); snap("how-far-typing", after: 1); far.typeText(XCUIKeyboardKey.delete.rawValue); snap("how-far-empty")
        XCTAssertFalse(button("save-effort").isEnabled, "Save would log the old distance")
        far.typeText("24.5"); XCTAssertTrue(button("save-effort").isEnabled); XCTAssertEqual(far.value as? String, "24.5")
    }
    /// The rest they come back to isn't the one they left.
    func testARestSkippedOnTheLockScreenTakesItsQuestionAlong() {
        launch("rest", ["-set", "ask", "-sets", "3"]); see(text("How's the left knee?"))
        XCUIDevice.shared.press(.home); sleep(2); pullDownLockScreen()
        press("Skip rest", then: "Heel raise"); press("Done", then: "Skip rest")
        back(); see(button("Skip rest")); sleep(1); snap("rest-after-lock")
        XCTAssertFalse(text("How's the left knee?").exists, "The question of the rest before is still there")
    }
    func testAnswersInWordsAndSkipping() {
        launch("rest", ["-set", "askoptions", "-sets", "3"])
        see(button("About right")); snap("felt-options"); button("About right").tap()
        see(text("How's the left knee?")); button("skip-question").tap(); see(text("About right"))
    }
}
