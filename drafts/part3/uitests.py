p='UITests/FlowTests.swift'; s=open(p).read()
i=s.rstrip().rindex('}')
s=s[:i].rstrip()+'''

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

    func testNotSureKeepsTheTime() {
        launch("howfar", ["-set", "distance", "-so", "9100"])
        see(button("not-sure")).tap(); see(button("finish-workout"), 6)
    }

    func testRepeatsRestAtOnceAndCanBeChanged() {
        launch("set", ["-set", "repeats", "-sets", "2"]); see(text("Last one 3:27")); snap("repeats")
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
        launch("rest", ["-set", "ask", "-sets", "2"])
        see(text("How's the left knee?")); XCTAssertTrue(button("Skip rest").isHittable); snap("felt")
        app.descendants(matching: .any)["felt-scale"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).tap()
        see(text("Left knee")); snap("felt-answered")
        button("Skip rest").tap(); see(text("Band squat")); XCTAssertFalse(text("How's the left knee?").exists)
    }

    func testAnswersInWordsAndSkipping() {
        launch("rest", ["-set", "askoptions", "-sets", "2"])
        see(button("About right")); snap("felt-options"); button("About right").tap()
        see(text("How's the left knee?")); button("skip-question").tap(); see(text("About right"))
    }
}
'''
open(p,'w').write(s)
