import XCTest
@testable import Coach

/// The coach's text has a limit for each place it shows up, and text from before the limits still fits.
@MainActor
final class ScreenTextTests: XCTestCase {
    var store: Store!, box: Toolbox!

    override func setUp() async throws {
        store = Store(records: try RecordStore(name: nil))
        box = Toolbox(store: store)
        let r = await box.call("set_plan", DemoData.plan); XCTAssertFalse(r.isError, r.outcome.result.text)
    }
    private func call(_ name: String, _ input: JSON) async -> (isError: Bool, said: String) { let r = await box.call(name, input); return (r.isError, r.outcome.result.string ?? r.outcome.result.text) }
    private func words(_ n: Int) -> JSON { .string(LongText.words(n)) }

    func testAnswersForLongText() {
        XCTAssertEqual("Protein first.".glance(90), "Protein first.")
        XCTAssertEqual("Protein first. \(LongText.words(500))".glance(90), "Protein first.")
        XCTAssertNil(LongText.words(2000).glance(90)); XCTAssertNil("  ".glance(90))
        for n in [41, 200, 2000] { let l = LongText.words(n).label(); XCTAssertFalse(l.isEmpty); XCTAssertLessThanOrEqual(l.count, 40); XCTAssertFalse(l.contains("…")) }
        XCTAssertEqual("Half-kneeling hip flexor stretch".label(), "Half-kneeling hip flexor stretch")
        XCTAssertEqual("Upper body, but gently because of the shoulder thing".label(), "Upper body")
        XCTAssertEqual(String(repeating: "a", count: 2000).label().count, 40)
    }

    func testGuidelinesOldAndNew() {
        XCTAssertEqual(Guideline("Drinks count"), Guideline(Guideline.saved(heading: "Drinks count", text: nil)))
        let new = Guideline(Guideline.saved(heading: "Protein at\nevery meal", text: "About a palm."))
        XCTAssertEqual(new.heading, "Protein at every meal"); XCTAssertEqual(new.text, "About a palm.")
        let old = Guideline("Protein first. Then the rest of the plate, whatever it is, as long as it's food you like.")
        XCTAssertEqual(old.heading, "Protein first"); XCTAssertEqual(old.text, "Then the rest of the plate, whatever it is, as long as it's food you like.")
        // No heading in it: the screen numbers it, and nothing of it is lost.
        let long = Guideline(LongText.words(2000)); XCTAssertNil(long.heading); XCTAssertEqual(long.text, LongText.words(2000).trimmingCharacters(in: .whitespaces))
    }

    func testTheCardIsAGlance() {
        let n = LongText.nutrition
        XCTAssertNil(n.summary.glance(Limit.summary), "its first sentence doesn't fit either")
        XCTAssertEqual(n.glance(tracked: []).map(\.key), ["protein_g", "kcal", "carbs_g", "fat_g"])
        XCTAssertEqual(n.glance(tracked: ["fiber_g"]).map(\.key), ["fiber_g", "protein_g", "kcal", "carbs_g"])
        XCTAssertTrue(NutritionPlan(summary: " ").isBlank); XCTAssertFalse(n.isBlank)
        XCTAssertEqual(NutritionPlan.Target(key: "x", label: "X", unit: LongText.words(300), min: 130).amount, "130 or more")
    }

    /// "no 17.5s at his gym" ended up on that person's own screen.
    func testEveryReasonIsWrittenToThePerson() throws {
        let box = Toolbox(store: Store(records: try RecordStore(name: nil)), services: ToolServices(open: { _ in }))
        var found = 0
        for t in box.tools {
            for f in ["reason", "summary"] {
                guard let field = t.schema["properties"]?[f], f == "reason" || t.name == "edit_workout" else { continue }
                found += 1
                XCTAssertEqual(field.text, Toolbox.reason.text, "\(t.name) \(f)")
            }
        }
        XCTAssertGreaterThanOrEqual(found, 9, "every tool that changes the plan, a workout or the meals")
        XCTAssertTrue(Toolbox.reason.text.contains("write it to them"))
        XCTAssertTrue(box.tools.first { $0.name == "edit_workout" }?.description.contains("cue") == true)
    }

    func testLongTextIsTurnedDownAllAtOnce() async {
        let before = store.plan
        let r = await call("set_nutrition", ["nutrition": ["summary": words(300), "targets": [["key": "protein_g", "label": words(60), "unit": "g", "min": 130]],
            "guidelines": [["heading": words(80), "text": words(500)], ["heading": "A"], ["heading": "B"], ["heading": "C"]], "meals": [["title": "Bowl", "detail": words(200)]]]])
        XCTAssertTrue(r.isError)
        for part in ["summary is 300", "room for \(Limit.summary)", "targets[0].label", "guidelines[0].heading", "guidelines[0].text", "guidelines has 4 items", "meals[0].detail"] { XCTAssertTrue(r.said.contains(part), "\(part) in \(r.said)") }
        XCTAssertEqual(store.plan, before)
    }

    func testEachLimitIsExactlyTheLimit() async {
        func plan(_ extra: Int) -> JSON { ["nutrition": ["summary": words(Limit.summary + extra)]] }
        let over = await call("set_nutrition", plan(1)); XCTAssertTrue(over.isError)
        let at = await call("set_nutrition", plan(0)); XCTAssertFalse(at.isError, at.said)
    }

    /// Never stuck without a plan because the coach can't keep it short.
    func testTheThirdTryGoesThrough() async {
        let input: JSON = ["nutrition": ["summary": words(300)]]
        for _ in 0..<2 { let r = await call("set_nutrition", input); XCTAssertTrue(r.isError) }
        let third = await call("set_nutrition", input); XCTAssertFalse(third.isError, third.said)
        XCTAssertEqual(store.plan?.nutrition?.summary, LongText.words(300), "kept whole, never cut")
        let next = await call("set_nutrition", ["nutrition": ["summary": words(301)]]); XCTAssertTrue(next.isError, "it counts from the start again")
    }

    func testATargetChangesWithoutRewritingAnOldPlan() async {
        LongText.fill(store)
        let old = store.plan!.nutrition!
        let r = await call("set_nutrition", ["nutrition": ["targets": [["key": "protein_g", "label": "Protein", "unit": "g", "min": 150]]]])
        XCTAssertFalse(r.isError, r.said)
        let n = store.plan!.nutrition!
        XCTAssertEqual(n.targets.map(\.min), [150]); XCTAssertEqual(n.summary, old.summary); XCTAssertEqual(n.guidelines, old.guidelines); XCTAssertEqual(n.meals, old.meals)
        // Sending old text back unchanged is fine too.
        let same = await call("set_nutrition", ["nutrition": ["summary": .string(old.summary)]]); XCTAssertFalse(same.isError, same.said)
        let gone = await call("set_nutrition", ["reason": "no numbers"]); XCTAssertFalse(gone.isError, gone.said); XCTAssertNil(store.plan!.nutrition)
    }

    func testWhatTheyTypedIsNeverTooLong() async {
        let goal = LongText.words(700)
        let r = await call("update_profile", ["goals": [["title": .string(goal), "why": .string(goal)]]]); XCTAssertFalse(r.isError, r.said)
        XCTAssertEqual(store.profile.goals.first?.title, goal)
        let avoid = await call("set_foods_to_avoid", ["foods": [["name": words(200), "allergy": true]]]); XCTAssertFalse(avoid.isError, avoid.said)
        // Their own words, saved by the coach.
        store.appendChat(ChatMessage(role: .user, text: "please remember: \(goal)"))
        let fact = await call("remember", ["add": [.string(goal)]]); XCTAssertFalse(fact.isError, fact.said)
    }

    func testOldLongPlansOpen() throws {
        LongText.fill(store)
        let plan = store.plan!, again = try JSON.decoder.decode(Plan.self, from: JSON.encoder.encode(plan))
        XCTAssertEqual(again.nutrition, plan.nutrition); XCTAssertEqual(again.title, plan.title)
        // What's saved now is still a plain list of texts, which is what older versions of the app read.
        let saved = JSON.encoding(NutritionPlan(summary: "", guidelines: [Guideline.saved(heading: "A", text: "b")]))
        XCTAssertEqual(saved["guidelines"]?.array?.first?.string, "A\nb")
    }

    /// Everything the app itself comes with keeps to the limits.
    func testOurOwnNamesFit() async {
        for m in MovementLibrary.all { XCTAssertLessThanOrEqual(m.name.count, Limit.exercise, m.name) }
        let made: [(String, JSON)] = [("set_foods_to_avoid", ["foods": []]), ("suggest_meals", DemoMeals.week(from: Day.today.adding(1)))]
        for (n, j) in made { let r = await call(n, j); XCTAssertFalse(r.isError, "\(n): \(r.said)") }
    }

    func testTheCoachIsToldTheLimits() {
        let t = box.tools.first { $0.name == "set_nutrition" }!.schema["properties"]?["nutrition"]
        XCTAssertEqual(t?["properties"]?["summary"]?["maxLength"]?.int, Limit.summary); XCTAssertEqual(t?["properties"]?["guidelines"]?["maxItems"]?.int, 3)
        XCTAssertTrue(Prompt.system.contains("Text on screens is a label"))
    }

    /// iOS turns down a Lock Screen card over 4 KB, and a cut cooking step has to say there's more.
    func testLongTextStillFitsTheLockScreen() async throws {
        for atLimits in [true, false] {
            for (n, j) in [("suggest_meals", DemoMeals.week(from: Day.today.adding(1)))] { _ = await call(n, j) }
            await DemoMeals.fill(store, "prep"); LongText.fillAll(store, atLimits: atLimits)
            let p = try XCTUnwrap(store.mealPlan), s = try XCTUnwrap(p.prep.first), card = PrepActivityController.state(s, in: p)
            XCTAssertLessThan(try JSONEncoder().encode(card).count, 4000); XCTAssertLessThanOrEqual(card.title.count, Limit.line)
            XCTAssertEqual(card.position.hasSuffix("more in the app"), !atLimits, card.position)
            let w = Session(workout: store.plan!.workouts[0]), live = LiveActivityController.state(w)
            XCTAssertLessThan(try JSONEncoder().encode(live).count, 4000); XCTAssertLessThanOrEqual(live.exercise.count, Limit.exercise)
        }
    }

    func testTheOneTemperature() {
        XCTAssertTrue("165°F in the middle.".isOnly165)
        XCTAssertFalse("Chicken 165°F, salmon 145°F.".isOnly165); XCTAssertFalse("The salmon flakes.".isOnly165)
    }

    /// The instructions name tools and what they return. One that was renamed would send the coach looking for nothing.
    func testTheInstructionsOnlyNameWhatThereIs() {
        let there = Set(box.tools.map(\.name)).union(["app_snapshot", "app_event", "web_search", "connect_health"])
        let named = Set(Prompt.system.matches(of: /[a-z]+(?:_[a-z]+)+/).map { String($0.output) })
        XCTAssertEqual(named.subtracting(there), []); XCTAssertTrue(named.isSuperset(of: ["set_road", "plan_sessions", "read_data", "read_health"]))
        XCTAssertTrue(Snapshot.sections.contains("calendar"))
        let schedule = JSON.string(box.tools.first { $0.name == "save_promise" }!.schema.text); XCTAssertTrue(schedule.string?.contains("planned") == true)
        XCTAssertFalse(Prompt.system.contains("gym banter"))
    }

    func testTitlesHaveNoFullStopAndNumbersKeepTheirUnit() {
        XCTAssertEqual("Protein first.".label(), "Protein first"); XCTAssertEqual(Guideline("Protein first.\nThen the rest.").heading, "Protein first")
        XCTAssertEqual(Guideline("Protein first. Then the rest of it, whatever that may be.").heading, "Protein first")
        XCTAssertEqual("Wait...".label(), "Wait..."); XCTAssertEqual("Ready?".label(), "Ready?")
        // A letter isn't left alone on the last line.
        XCTAssertEqual("Full body A".paired, "Full body\u{A0}A"); XCTAssertEqual(["Easy run", "A", "Leg day 2"].map(\.paired), ["Easy run", "A", "Leg day 2"])
        XCTAssertEqual("About 51 g protein".tied, "About 51\u{A0}g protein"); XCTAssertEqual("2 h 46, 28.9 km".tied, "2\u{A0}h\u{A0}46, 28.9\u{A0}km")
        XCTAssertEqual("½ cup oats, 2 gala apples, Set 3 of 6".tied, "½\u{A0}cup oats, 2 gala apples, Set 3 of 6")
    }
    func testAnOutlineStaysALine() {
        var p = PlannedSession(promiseID: "a", day: .today, title: "Long run"); p.meters = 22_000; p.distanceUnit = .km; p.target = "zone 2"
        XCTAssertEqual(p.outline, "22 km, zone 2"); p.target = LongText.words(2000); XCTAssertEqual(p.outline, "22 km")
    }
    @MainActor func testOnlyARealDistanceCounts() {
        for s in ["", " ", ".", "abc", "-3", "0", "nan", "inf"] { XCTAssertEqual(HowFarView.number(s), 0, s) }
        XCTAssertEqual(HowFarView.number("24.5"), 24.5); XCTAssertEqual(HowFarView.number("24,5"), 24.5)
    }

    /// A card that just slid under the finger doesn't take the tap.
    @MainActor func testACardThatJustMovedDoesntTakeAYes() {
        let s = Steady(), t = Date(timeIntervalSinceReferenceDate: 0)
        s.moved(to: 400, now: t); XCTAssertTrue(s.isStill(now: t), "It only just appeared")
        s.moved(to: 402, now: t); XCTAssertTrue(s.isStill(now: t), "A hair doesn't count")
        s.moved(to: 340, now: t); XCTAssertFalse(s.isStill(now: t.addingTimeInterval(0.2)))
        XCTAssertTrue(s.isStill(now: t.addingTimeInterval(0.5)))
    }
}
