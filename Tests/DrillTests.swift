import simd
import XCTest
@testable import Coach

/// Exercises the coach draws itself.
@MainActor
final class DrillTests: XCTestCase {
    private func store() throws -> Store { Store(records: try RecordStore(name: nil)) }
    private func call(_ name: String, _ input: JSON) -> Result<ModelReply, Error> {
        .success(ModelReply(content: [["type": "tool_use", "id": .string(newID()), "name": .string(name), "input": input]], stopReason: "tool_use"))
    }
    private let steps: JSON = ["steps": ["Stand tall.", "Bend down.", "Stand back up."], "primary": ["hamstrings"], "secondary": ["lower back"]]
    /// One of the app's own, in the coach's format.
    private func animation(_ id: String = "romanian-deadlift", _ change: (inout Drill) -> Void = { _ in }) throws -> JSON {
        var d = Drill(MovementLibrary.movement(id)!)
        change(&d)
        let all = try JSON(parsing: JSON.encoder.encode(d))
        return .obj(["keys": all["keys"], "gear": all["gear"], "view": all["view"]])
    }
    private func maker(_ s: Store, _ replies: [Result<ModelReply, Error>]) -> (DrillMaker, Script) {
        let script = Script(replies)
        return (DrillMaker(store: s, client: ScriptedClient(script: script)), script)
    }
    private let curl = Exercise(name: "Jefferson curl", sets: [WorkSet(reps: 8)])

    // MARK: The format

    func testBuiltInExercisesSurviveTheCoachsFormat() throws {
        for m in MovementLibrary.all where !m.props.contains(where: { if case .incline = $0 { true } else { false } }) {
            let d = try JSON.decoder.decode(Drill.self, from: JSON.encoder.encode(Drill(m)))
            let back = try XCTUnwrap(d.movement, m.id)
            for (a, b) in zip(m.keys, back.keys) {
                for (x, y) in zip(a.pose.solve().bones, b.pose.solve().bones) { XCTAssertLessThan(simd_distance(x.origin, y.origin), 0.006, m.id) }
            }
            // The examples in the guide have to pass its own checks.
            var again = back
            again.airborne = m.airborne
            XCTAssertEqual(DrillCheck(again).problems, [], m.id)
        }
    }

    func testCurvesPassThroughTheirKeysAndComeRound() throws {
        var d = Drill(MovementLibrary.movement("kettlebell-swing")!)
        d.keys![1].through = true; d.keys![3].through = true
        let m = try XCTUnwrap(d.movement), step = Double(m.duration) / 400
        var last = m.pose(at: 0).solve()[.handL].origin
        for i in 1...800 {
            let p = m.pose(at: Double(i) * step).solve()[.handL].origin
            XCTAssertLessThan(simd_distance(p, last), 0.05, "a jump at \(i)")
            last = p
        }
        XCTAssertLessThan(simd_distance(m.pose(at: Double(m.keys[0].seconds)).pelvis, m.keys[0].pose.pelvis), 0.002)
    }

    // MARK: The checks

    private func problems(_ id: String, _ change: (inout Drill) -> Void) throws -> String {
        var d = Drill(MovementLibrary.movement(id)!)
        change(&d)
        return DrillCheck(try XCTUnwrap(d.movement)).problems.joined(separator: "\n")
    }

    func testBadAnimationsAreCaught() throws {
        XCTAssert(try problems("romanian-deadlift") { $0.keys![1].hips![1] = 1.4 }.contains("leg is too short"))
        XCTAssert(try problems("romanian-deadlift") { $0.keys![1].hands!.at = [0.24, 0.43, 1.4] }.contains("can't reach"))
        XCTAssert(try problems("romanian-deadlift") { $0.keys![1].leftHand = .init(at: [0.24, 0.7, 0.15], elbow: [0.3, 0, -1]) }.contains("bar isn't level"))
        XCTAssert(try problems("push-up") { $0.keys![1].hips![1] = -0.05 }.contains("under the floor"))
        XCTAssert(try problems("bodyweight-squat") { for i in $0.keys!.indices { $0.keys![i].hips![1] += 0.3; $0.keys![i].feet!.at[1] += 0.3 } }.contains("Nothing holds the body up"))
        XCTAssert(try problems("bodyweight-squat") { $0.keys![1].hips![2] -= 0.35 }.contains("fall backward"))
        XCTAssert(try problems("bodyweight-squat") { $0.keys![1].feet!.at[2] += 0.2 }.contains("slides"))
        XCTAssert(try problems("biceps-curl") { $0.keys![1].hands = .init(from: .chest, at: [0, 0.1, 0], elbow: [1, 0, -0.2]) }.contains("into the chest"))
        XCTAssert(try problems("side-plank") { $0.keys![0].seconds = 0.05; $0.keys![0].hips![1] = 1 ; $0.keys![0].leftFoot!.at[1] = 1 }.contains("too fast"))
        XCTAssert(try problems("bodyweight-squat") { for i in $0.keys!.indices { $0.keys![i].feet!.knee = [0, 0, -1] } }.contains("points backwards"))
    }

    func testALandmineIsHeldInOnePlace() throws {
        let d = try XCTUnwrap(try fixtures().first { $0.name == "Landmine press" })
        var slid = d
        slid.keys![1].rightHand!.at[2] += 0.12
        XCTAssert(DrillCheck(try XCTUnwrap(slid.movement)).problems.joined().contains("grip slides"))
    }

    /// One of every kind the app has none of: landmine, cable, machine, floor and holds. `Tools/figure.sh drills` draws them.
    func testOtherKindsOfExercisePassAndStayInOnePiece() throws {
        let all = try fixtures()
        XCTAssertGreaterThanOrEqual(all.count, 6)
        for d in all {
            let m = try XCTUnwrap(d.movement, d.name)
            XCTAssertNil(MovementLibrary.match(name: d.name), "\(d.name) is built in by now")
            XCTAssertEqual(DrillCheck(m).problems, [], d.name)
            XCTAssertTrue((3...5).contains(d.steps.count), d.name)
        }
    }
    private func fixtures() throws -> [Drill] {
        let url = try XCTUnwrap(Bundle(for: DrillTests.self).url(forResource: "drills", withExtension: "json"))
        return try JSON.decoder.decode([Drill].self, from: Data(contentsOf: url))
    }

    func testNumbersThatArentPosesSayWhatsMissing() {
        XCTAssertThrowsError(try Drill.poses([.init(seconds: 1, hips: [0, 1])])) { XCTAssert($0.localizedDescription.contains("hips")) }
        XCTAssertThrowsError(try Drill.poses([.init(seconds: 1, hands: .init(at: [0, 1, 0], elbow: [0, 0, 0]))]))
        XCTAssertThrowsError(try Drill.poses([.init(seconds: 1, hips: [0, .nan, 0])]))
    }

    // MARK: Making one

    func testStepsComeFirstThenItsCorrectedAndKept() async throws {
        let store = try store()
        let bad = try animation { $0.keys![1].hips![1] = 1.4 }
        let (m, script) = maker(store, [call("write_steps", steps), call("animate", bad), call("animate", try animation()), call("keep", [:])])
        m.want(curl)
        XCTAssertTrue(m.isMaking("jefferson CURL"))
        await m.settle()
        XCTAssertFalse(m.isMaking("Jefferson curl")); XCTAssertNil(m.problem("Jefferson curl"))
        XCTAssertEqual(store.drill("Jefferson curl")?.steps.count, 3)
        XCTAssertNotNil(store.demo(curl)); XCTAssertEqual(store.demo(curl)?.name, "Jefferson curl")
        // It hears what was wrong, and sees the one that passed.
        let told = script.requests[2]["messages"]!.array!.last!.text, shown = script.requests[3]["messages"]!.array!.last!.text
        XCTAssert(told.contains("leg is too short")); XCTAssert(shown.contains("image/jpeg"))
        // Append-only: every request starts with the one before.
        for (a, b) in zip(script.requests, script.requests.dropFirst()) { XCTAssertEqual(Array(b["messages"]!.array!.prefix(a["messages"]!.array!.count)), a["messages"]!.array!) }
        // Made once: asking again does nothing, and it's there after a restart.
        m.want(curl); XCTAssertFalse(m.isMaking("Jefferson curl"))
        XCTAssertNotNil(Store(records: store.records).demo(curl))
    }

    func testStepsCanBeReadWhileTheAnimationIsMade() async throws {
        let store = try store()
        let (m, _) = maker(store, [call("write_steps", steps), .failure(URLError(.notConnectedToInternet))])
        m.want(curl); await m.settle()
        XCTAssertEqual(store.drill("Jefferson curl")?.steps.first, "Stand tall.")
        XCTAssertNil(store.demo(curl)); XCTAssertEqual(m.problem("Jefferson curl"), .offline)
    }

    func testBackOnlineItCarriesOnWhereItWas() async throws {
        let store = try store()
        let (m, script) = maker(store, [call("write_steps", steps), .failure(URLError(.networkConnectionLost)), call("animate", try animation()), call("keep", [:])])
        m.want(curl); await m.settle()
        m.resume()
        for _ in 0..<100 where store.demo(curl) == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(store.demo(curl)); XCTAssertNil(m.problem("Jefferson curl"))
        XCTAssertEqual(script.requests[1]["messages"], script.requests[2]["messages"], "the steps aren't written twice")
    }

    func testItGivesUpAndOnlyTriesAgainWhenAsked() async throws {
        let store = try store(), bad = try animation { $0.keys![1].hips![1] = 1.4 }
        let (m, script) = maker(store, [call("write_steps", steps)] + Array(repeating: call("animate", bad), count: 20))
        m.want(curl); await m.settle()
        XCTAssertEqual(m.problem("Jefferson curl"), .failed); XCTAssertNil(store.demo(curl))
        XCTAssertLessThanOrEqual(script.requests.count, DrillMaker.tries + 2)
        let n = script.requests.count
        m.want(curl); await m.settle()
        let (later, script2) = maker(Store(records: store.records), [])
        later.want(curl); await later.settle()
        XCTAssertEqual(script.requests.count, n); XCTAssertEqual(script2.requests.count, 0, "still given up after a restart")
        script.replies = [call("write_steps", steps), call("animate", try animation()), call("keep", [:])]
        m.again("Jefferson curl"); await m.settle()
        XCTAssertNotNil(store.demo(curl)); XCTAssertNil(m.problem("Jefferson curl"))
    }

    func testLooksOffKeepsTheOldOneUntilTheNewOneIsRight() async throws {
        let store = try store()
        let (m, script) = maker(store, [call("write_steps", steps), call("animate", try animation()), call("keep", [:])])
        m.want(curl); await m.settle()
        let first = store.demo(curl)!.id
        m.again("Jefferson curl", complaint: "the arms are bent"); await m.settle()   // answers "ok" and stops
        XCTAssertEqual(store.demo(curl)?.id, first)
        XCTAssert(script.requests.last!["messages"]!.text.contains("the arms are bent"))
        script.replies = [call("animate", try animation("deadlift")), call("keep", [:])]
        m.again("Jefferson curl"); await m.settle()
        XCTAssertNotEqual(store.demo(curl)?.id, first)
        // The viewer that has the old one open finds the new one.
        XCTAssertEqual(store.demo(first)?.id, store.demo(curl)?.id)
    }

    func testAWorkoutOnlyAsksForWhatItLacks() async throws {
        let store = try store(), (m, script) = maker(store, [])
        let w = Workout(id: "w", title: "W", blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Push-up", sets: [WorkSet(reps: 5)]), curl, Exercise(name: "Copenhagen plank", sets: [WorkSet(seconds: 20)])])])
        m.prepare(try store.startWorkout(w))
        XCTAssertFalse(m.isMaking("Push-up"))
        XCTAssertEqual(m.orders.map(\.name), ["Jefferson curl", "Copenhagen plank"])
        m.want(Exercise(name: "Copenhagen plank", sets: []), now: true)
        await m.settle()
        XCTAssert(script.requests[0]["messages"]!.text.contains("Jefferson curl"))
    }

    func testTheDemoCoachSaysItCant() throws {
        let m = DrillMaker(store: try store(), client: nil)
        m.want(curl)
        XCTAssertEqual(m.problem("Jefferson curl"), .noCoach); XCTAssertFalse(m.isMaking("Jefferson curl"))
    }
}
