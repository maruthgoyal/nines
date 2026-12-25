import XCTest

/// Walks the app at a person's pace while `Tools/film/record.sh` films the simulator. Only runs when that script asks for it.
/// Every clip is one test. The app itself writes where the touches were; `mark` writes down the moments the edit cuts on.
@MainActor
final class FilmTests: XCTestCase {
    private var app: XCUIApplication!
    private let folder = ProcessInfo.processInfo.environment["FILM"].map { URL(fileURLWithPath: $0) }
    private var clip = ""

    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipIf(folder == nil, "Only for filming")
    }
    override func tearDown() async throws { if !clip.isEmpty { cut() } }

    // MARK: The camera

    /// Asks the script to start filming, and waits until it does.
    private func roll(_ name: String) {
        clip = name
        try? Data().write(to: folder!.appending(path: "clips/\(name).marks.jsonl"))
        try! Data(name.utf8).write(to: folder!.appending(path: "roll"), options: .atomic)
        for _ in 0..<400 where !FileManager.default.fileExists(atPath: folder!.appending(path: "rolling").path) { usleep(50_000) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder!.appending(path: "rolling").path), "Nobody is filming")
        hold(0.8)
    }
    private func cut() {
        hold(0.8); clip = ""
        try? FileManager.default.removeItem(at: folder!.appending(path: "roll"))
        for _ in 0..<400 where FileManager.default.fileExists(atPath: folder!.appending(path: "rolling").path) { usleep(50_000) }
    }
    private func mark(_ name: String) {
        guard !clip.isEmpty, let h = try? FileHandle(forWritingTo: folder!.appending(path: "clips/\(clip).marks.jsonl")) else { return }
        _ = try? h.seekToEnd(); try? h.write(contentsOf: Data("{\"t\":\(Date.now.timeIntervalSince1970),\"mark\":\"\(name)\"}\n".utf8)); try? h.close()
    }
    private func hold(_ s: Double) { usleep(UInt32(s * 1_000_000)) }

    // MARK: The app

    private func launch(_ args: [String], store: String = "film", replies: Any? = nil) {
        app = XCUIApplication()
        app.launchArguments = ["-store", store, "-fakekey", "1", "-quiet", "1", "-film", "1"] + args
        if let replies { app.launchEnvironment["REPLIES"] = json(replies) }
        app.launch()
    }
    private func demo(_ screen: String, _ extra: [String] = []) { launch(["-mode", "demo", "-demo", "main", "-duetoday", "1", "-screen", screen] + extra) }
    private func json(_ x: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: x), encoding: .utf8)! }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func text(_ part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }
    @discardableResult private func see(_ e: XCUIElement, _ seconds: Double = 25, line: UInt = #line) -> XCUIElement { XCTAssertTrue(e.waitForExistence(timeout: seconds), "\(e) never showed up", line: line); return e }
    /// Taps with a mark on either side, after a moment to look.
    private func tap(_ e: XCUIElement, _ name: String, look: Double = 1.2, line: UInt = #line) {
        see(e, line: line); mark("see-\(name)"); hold(look); e.tap(); mark(name)
    }
    private func drag(_ a: XCUICoordinate, _ b: XCUICoordinate, _ speed: CGFloat, settle: Double = 0.4) { a.press(forDuration: 0.12, thenDragTo: b, withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: settle) }
    private func scroll(_ points: CGFloat, _ speed: CGFloat = 420) {
        let from = app.coordinate(withNormalizedOffset: .init(dx: 0.93, dy: points > 0 ? 0.72 : 0.35))
        drag(from, from.withOffset(.init(dx: 0, dy: -points)), speed, settle: 0.1)
    }

    /// Commands for the running app, through its debug folder.
    private lazy var port: URL = {
        let all = URL(fileURLWithPath: NSHomeDirectory()).deletingLastPathComponent()
        let found = ((try? FileManager.default.contentsOfDirectory(at: all, includingPropertiesForKeys: nil)) ?? []).map { $0.appending(path: "Documents/debug") }.filter { FileManager.default.fileExists(atPath: $0.path) }
        return found.max { modified($0) < modified($1) }!
    }()
    private func modified(_ u: URL) -> Date { (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date) ?? .distantPast }
    private func ask(_ command: [String: Any]) {
        let box = port.appending(path: "in.json"), out = port.appending(path: "out.json")
        try? FileManager.default.removeItem(at: out)
        try! Data(json(command).utf8).write(to: box, options: .atomic)
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: out.path) { usleep(25_000) }
        if let d = try? Data(contentsOf: out), let r = try? JSONSerialization.jsonObject(with: d) as? [String: Any], r["is_error"] as? Bool == true { XCTFail("\(r)") }
    }

    // MARK: Days. The app can take a later day for today, so every plan reads well whatever day this is filmed on.

    private var today: Date { Calendar.current.date(byAdding: .hour, value: -3, to: .now)! }
    /// 1 is Monday.
    private func weekday(_ d: Date) -> Int { (Calendar.current.component(.weekday, from: d) + 5) % 7 + 1 }
    private func ahead(to day: Int) -> Int { (day - weekday(today) + 7) % 7 }
    private func key(_ days: Int) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: days, to: today)!)
    }

    // MARK: Clips

    private func reply(_ texts: String, _ tools: [(String, [String: Any])]) -> [[String: Any]] {
        (texts.isEmpty ? [] : [["type": "text", "text": texts]]) + tools.map { ["type": "tool_use", "id": UUID().uuidString, "name": $0.0, "input": $0.1] }
    }
    private func question(_ q: String, _ options: [String], many: Bool = false) -> (String, [String: Any]) { ("ask", ["question": q, "options": options, "multiple": many]) }

    func testOnboarding() {
        // The sample questions, worded the way the coach texts.
        let talk = [
            reply("hey, I'm your coach\n\nfive quick questions, then I'll build your plan", [question("what are we going after?", ["Get stronger", "Lose some fat", "Feel better day to day", "Train for something"], many: true)]),
            reply("love that", [("update_profile", ["goals": [["title": "Get stronger"]]]), question("on a normal week, how many days can you really train?", ["2 days", "3 days", "4 days", "5 or more"])]),
            reply("good, honest number", [question("what have you got to work with?", ["Full gym", "Dumbbells at home", "Just me and a floor"])]),
            reply("", [question("anything I should work around?", ["Nope, all good", "Cranky shoulder", "Bad knee", "Lower back"], many: true)]),
            reply("", [question("last one. when you've fallen off before, what did it?", ["Work got busy", "Plan was too much", "Got bored", "One bad day turned into ten"], many: true)]),
        ]
        let args = ["-mode", "none", "-cloud", "new", "-devlogin", "Sam", "-net", "script", "-stream", "1", "-duetoday", "1", "-ahead", "\(ahead(to: 5))"], store = "film-\(Int(Date.now.timeIntervalSince1970))"
        // Once without the camera, so the first launch is out of the way.
        launch(args, store: store); see(button("Meet your coach")); hold(3); app.terminate()
        roll("onboarding")
        launch(args, store: store, replies: talk); mark("launched")
        tap(button("Meet your coach"), "meet", look: 4.5)
        let slider = see(app.sliders.firstMatch); mark("see-slider"); hold(1.4)
        mark("slide"); drag(slider.coordinate(withNormalizedOffset: .init(dx: 0.35, dy: 0.5)), slider.coordinate(withNormalizedOffset: .init(dx: 1.1, dy: 0.5)), 70, settle: 0.8); mark("slid")
        hold(1.2); tap(button("Makes sense"), "makes-sense", look: 0.2)
        tap(button("film-sign-in"), "sign-in", look: 1.6)
        see(text("What your coach sees")); tap(button("I agree"), "agree", look: 1.8)
        for (i, a) in ["Get stronger", "3 days", "Full gym", "Bad knee", "Work got busy"].enumerated() {
            tap(button(a), "answer-\(i + 1)", look: 1.3)
            if [0, 3, 4].contains(i) { tap(button("Send"), "send-\(i + 1)", look: 0.9) }
        }
        see(button("I'm in"), 40); mark("see-plan"); hold(3); scroll(240, 260); hold(1)
        tap(button("I'm in"), "im-in", look: 0.6)
        see(button("sew-cloth")); mark("see-picker"); hold(1.6)
        tap(button("Lilac"), "lilac", look: 0.4); hold(1.4)
        tap(button("sew-cloth"), "sew-cloth", look: 0.2); hold(1.4)
        tap(button("Keep your picks"), "keep-picks", look: 0.4)
        tap(button("tour-piece"), "tour-piece", look: 1.8)
        tap(button("tour-cant"), "tour-cant", look: 1.6)
        tap(button("tour-cooked"), "tour-cooked", look: 1.6); hold(1.2)
        tap(button("tour-next"), "tour-quilt", look: 0.4); hold(2)
        tap(button("tour-next"), "tour-start", look: 0.2)
        tap(button("tour-done"), "tour-done", look: 1.8)
        see(button("piece-train")); mark("first-day"); hold(2)
    }

    private func sew(_ ids: [String], every: Double) {
        for id in ids { mark("see-\(id)"); button("piece-\(id)").coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.75)).tap(); mark(id); hold(every) }
    }

    /// A steadier month than the sample one: most evenings and some Saturdays were kept too. Logged with the coach's own tool, before the camera's on.
    private func steady() {
        let friday = ahead(to: 5)
        func kept(_ id: String, _ back: Int) { ask(["tool": "log_promise", "input": ["promise_id": id, "status": "kept", "day": key(friday - back)]]) }
        for back in 1...27 where back != 9 { kept("sleep", back) }
        for back in [13, 20] { kept("protein", back) }
        hold(1.5)
    }

    func testToday() {
        demo("today", ["-ahead", "\(ahead(to: 5))"]); see(button("piece-walk")); steady(); hold(1)
        roll("today"); sew(["walk", "protein"], every: 1.8); hold(1)
    }

    /// The workout is done already. The last three pieces close the block.
    func testFinish() {
        demo("today", ["-ahead", "\(ahead(to: 5))"]); see(button("piece-walk")); steady()
        ask(["tool": "log_promise", "input": ["promise_id": "train", "status": "kept"]]); hold(2)
        roll("finish"); sew(["walk", "protein", "sleep"], every: 1.1); hold(3.5)
    }

    func testCant() {
        demo("today", ["-ahead", "\(ahead(to: 5))"]); see(button("piece-walk")); steady(); hold(1)
        roll("cant"); hold(1)
        tap(button("cant-protein"), "cant", look: 0.4); hold(3)
    }

    func testWorkout() {
        demo("today", ["-ahead", "\(ahead(to: 5))"]); see(button("start-workout")); steady(); hold(1)
        roll("workout")
        tap(button("start-workout"), "start", look: 1)
        for i in 1...3 {
            if i == 2 { tap(button("set-done"), "warm-\(i)", look: 1) } else { tap(button("hold-start"), "hold-\(i)", look: 1); tap(button("Stop here"), "warm-\(i)", look: 4) }
            if button("Skip rest").waitForExistence(timeout: 1.5) { button("Skip rest").tap() }
        }
        see(text("Goblet squat"))
        for i in 1...5 {
            see(button("set-done")); mark("see-set-\(i)"); hold(i == 1 || i == 4 ? 7 : 2.5)
            button("set-done").tap(); mark("set-\(i)"); see(button("Skip rest")); hold(3.2)
            button("Skip rest").tap(); mark("skip-\(i)")
        }
        hold(1)
    }

    func testViewer() {
        for (name, move) in [("viewer", "goblet-squat"), ("viewer-bench", "dumbbell-bench-press")] {
            demo("movement:\(move)", ["-ahead", "\(ahead(to: 5))"]); see(button("Reset view")); hold(3)
            roll(name); hold(1.2); mark("turn")
            let a = app.coordinate(withNormalizedOffset: .init(dx: 0.86, dy: 0.3)), b = app.coordinate(withNormalizedOffset: .init(dx: 0.12, dy: 0.32))
            drag(a, b, 110, settle: 0.05); mark("turned"); hold(0.5); drag(b, a, 110, settle: 0.05); hold(1.5)
            cut()
        }
    }

    func testMeals() {
        for state in ["open", "active"] {
            demo("plan", ["-ahead", "\(ahead(to: 5))", "-meals", state]); see(button("meals")); hold(2.5)
            roll("meals-\(state)")
            tap(button("meals"), "meals"); see(button("groceries")); hold(1.6); mark("week")
            for _ in 0..<5 where !button("recipe-bowl").isHittable { scroll(230) }
            tap(button("recipe-bowl"), "recipe", look: 0.8); hold(1.6); scroll(260); hold(1)
            tap(button("Back"), "back", look: 0.3)
            for _ in 0..<5 where !button("groceries").isHittable { scroll(-230) }
            tap(button("groceries"), "groceries", look: 0.8); hold(1.4)
            let items = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'buy-'"))
            for i in [0, 1] { mark("see-tick-\(i + 1)"); items.element(boundBy: i).coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.5)).tap(); mark("tick-\(i + 1)"); hold(1) }
            hold(1); cut()
        }
    }

    /// It's Tuesday. Training falls on Tuesday and Thursday, and Thursday's moves to Saturday.
    func testChat() {
        let on = ahead(to: 2)
        func train(_ days: [Int]) -> [String: Any] { ["id": "train", "title": "Train", "detail": "About 40 minutes. A short one still counts.", "kind": "workout", "symbol": "dumbbell.fill", "workout_id": "full-a", "schedule": ["type": "weekdays", "weekdays": days]] }
        let talk = [reply("morning\n\nfull body A today. start light", []), reply("all good", [("save_promise", ["promise": train([2, 6])])]), reply("moved thursday to saturday\n\nyou're still on track", [])]
        launch(["-mode", "live", "-filled", "1", "-net", "script", "-stream", "1", "-screen", "plan", "-ahead", "\(on)"], store: "film-chat", replies: talk)
        see(text("Next seven days")); hold(2)
        ask(["tool": "save_promise", "input": ["promise": train([2, 4])]]); hold(1)
        // They've texted before.
        button("Coach").tap(); see(app.descendants(matching: .any)["composer"].firstMatch).tap(); hold(0.5)
        ask(["type": "morning", "wait": false]); button("Send").tap(); see(text("start light")); hold(2)
        roll("chat"); hold(1.2); mark("typing")
        let line = "work blew up. can't make thursday"
        for i in 1...line.count { ask(["type": String(line.prefix(i)), "wait": false]) }
        hold(0.4); mark("typed"); tap(button("Send"), "send", look: 0.6)
        see(text("moved thursday")); mark("moved"); see(text("still on track")); mark("on-track"); hold(2.5)
        let chat = app.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.42))
        mark("lower"); chat.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.9, dy: 0.97)), withVelocity: 900, thenHoldForDuration: 0.05); hold(1)
        tap(button("Plan"), "plan", look: 0.5); see(text("Next seven days")); hold(3)
    }

    func testQuilt() {
        demo("today", ["-ahead", "\(ahead(to: 5))"]); see(button("tab-progress")); steady(); hold(1)
        roll("quilt")
        tap(button("tab-progress"), "quilt", look: 0.8); see(text("of what was")); hold(4)
        mark("scroll"); scroll(330, 150); hold(1.5)
    }
}
