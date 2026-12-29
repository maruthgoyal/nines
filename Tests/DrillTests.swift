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
        return .obj(["keys": all["keys"], "gear": all["gear"], "view": all["view"], "touching": ["feet"], "clear": []])
    }
    private func maker(_ s: Store, _ replies: [Result<ModelReply, Error>]) -> (DrillMaker, Script) {
        let script = Script(replies)
        return (DrillMaker(store: s, client: ScriptedClient(script: script)), script)
    }
    private let curl = Exercise(name: "Jefferson curl", sets: [WorkSet(reps: 8)])

    // MARK: The format

    func testBuiltInExercisesSurviveTheCoachsFormat() throws {
        for m in MovementLibrary.all {
            let d = try JSON.decoder.decode(Drill.self, from: JSON.encoder.encode(Drill(m)))
            let back = try XCTUnwrap(d.movement, m.id)
            for (a, b) in zip(m.keys, back.keys) {
                // The coach has no word for a head that's tipped to the side, only for one that looks down, and none for a shrug.
                var level = a.pose; level.tilt = 0; level.shrug = 0
                for (x, y) in zip(level.solve().bones, b.pose.solve().bones) { XCTAssertLessThan(simd_distance(x.origin, y.origin), 0.006, m.id) }
            }
            // The examples in the guide have to pass its own checks.
            var again = back
            again.airborne = m.airborne; again.cycles = m.cycles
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
            XCTAssertEqual(DrillCheck.problems(d, m) + DrillCheck.looks(m), [], d.name)
            XCTAssertTrue((3...5).contains(d.steps.count), d.name)
            for m in d.primary + d.secondary { XCTAssertNotNil(Muscle(rawValue: m), "\(d.name): the coach's tool has no \(m)") }
        }
    }

    /// Holds the coach once drew wrong: the back off the floor while the steps press it down, and knees resting while the steps lift them.
    func testTheFigureMatchesWhatIsSaidAboutTheFloor() throws {
        let all = try fixtures()
        func said(_ name: String, _ change: (inout Drill) -> Void) throws -> String {
            var d = try XCTUnwrap(all.first { $0.name == name }); change(&d)
            return DrillCheck.problems(d, try XCTUnwrap(d.movement)).joined(separator: "\n")
        }
        let arched: (inout Drill) -> Void = { $0.keys![0].hips = [0, 0.115, 0]; $0.keys![0].lean = -90; $0.keys![0].spine = 22; $0.keys![1].spine = 23.4 }
        let low: (inout Drill) -> Void = { $0.keys![0].hips![1] = 0.49; $0.keys![0].feet!.at = [0.1, 0.12, -0.735] }
        XCTAssert(try said("Hollow hold", arched).contains("lower back should rest"))
        XCTAssert(try said("Bear hold", low).contains("knees should come clear"))
        // The steps alone are enough, for the ones made before the coach was asked.
        XCTAssert(try said("Hollow hold") { arched(&$0); $0.touching = nil; $0.clear = nil }.contains("lower back should rest"))
        XCTAssert(try said("Bear hold") { low(&$0); $0.touching = nil; $0.clear = nil }.contains("knees should come clear"))
        // Hands that hover, on one side only.
        XCTAssert(try said("Bear hold") { $0.keys![0].leftHand = .init(at: [0.178, 0.12, 0.185], elbow: [0.4, 0, -1], fingers: [0, -0.12, 1]); $0.touching = ["left_hand"] }.contains("left hands should rest"))
    }

    func testStepsAreOnlyReadWhenTheySayItOutright() {
        func read(_ s: String) -> [String] { DrillContact.claims(s).map { "\($0.part.rawValue) \($0.touches ? "down" : "up")" } }
        XCTAssertEqual(read("Lift your knees just off the floor."), ["knees up"])
        XCTAssertEqual(read("Lie on your back and press your lower back into the floor."), ["lower_back down"])
        XCTAssertEqual(Set(read("Lift your shoulders and legs just off it.")), ["shoulders up", "feet up"])
        XCTAssertEqual(read("Lower until your knees nearly touch the floor."), [])
        XCTAssertEqual(read("Don't let your hips come off the floor."), [])
        XCTAssertEqual(read("Push the floor away and stand tall."), [])
    }

    func testBuiltInExercisesMatchTheirOwnSteps() {
        for m in MovementLibrary.all { XCTAssertEqual(DrillCheck.contact(m, DrillContact.claims(touching: [], clear: [], steps: m.steps)), [], m.id) }
    }

    func testPushUpsAreOneLineAndTheTwoEndsDiffer() throws {
        for m in MovementLibrary.all { XCTAssertEqual(DrillCheck.looks(m), [], m.id) }
        func looks(_ name: String, _ change: (inout Drill) -> Void) throws -> String {
            var d = try XCTUnwrap(try fixtures().first { $0.name == name }); change(&d)
            return DrillCheck.looks(try XCTUnwrap(d.movement)).joined()
        }
        // Bent 8° at the hips, and the same with a name that says the body bends.
        XCTAssert(try looks("Counter push-up") { $0.keys![1].lean! += 8 }.contains("one straight line in key 2"))
        XCTAssertEqual(try looks("Counter push-up") { $0.keys![1].lean! += 8; $0.name = "Kneeling push-up" }, "")
        XCTAssert(try looks("Seated ball squeeze") { $0.keys![1].feet!.knee = [0.38, 1, 0.6] }.contains("look the same"))
        XCTAssertEqual(try looks("Bear hold") { _ in }, "", "A hold only breathes")
    }

    /// A ball between the knees gives way, and a band around a foot goes all the way around it.
    func testASqueezedBallAndALoopedFoot() throws {
        let ball = try XCTUnwrap(try fixtures().first { $0.name == "Seated ball squeeze" })
        guard case .sphere(let at, _, let to?)? = ball.gear?.last?.prop else { return XCTFail("It isn't held between the knees") }
        XCTAssertEqual([at.part, to.part], [.leftKnee, .rightKnee])
        XCTAssertEqual(Drill(try XCTUnwrap(ball.movement)).gear?.last?.path?.count, 2, "Kept when it's written back")
        let m = try XCTUnwrap(try fixtures().first { $0.name == "Banded ankle push-out" }?.movement)
        let band = try XCTUnwrap(m.props.lazy.compactMap { if case .band(let b) = $0 { b } else { nil } }.first)
        var count: Int?
        for i in 0..<40 {
            let p = m.pose(at: Double(m.duration) * Double(i) / 40), s = p.solve(), run = band.run(p, s).points, foot = s[.footL]
            XCTAssertEqual(run.count, count ?? run.count, "A piece comes or goes"); count = run.count
            let round = run.dropFirst().map { foot.rotation.inverse.act($0 - foot.origin) }
            XCTAssertLessThan(round.map(\.y).min()!, -0.07); XCTAssertGreaterThan(round.map(\.y).max()!, -0.02)
            XCTAssertLessThan(round.map(\.x).min()!, -0.04); XCTAssertGreaterThan(round.map(\.x).max()!, 0.04)
        }
    }

    /// The coach hears about it once. If it sends the same again, that's what they get.
    func testAMissingLookIsSentBackOnlyOnce() async throws {
        let s = try store()
        let bent = try animation("push-up") { $0.keys![1].hips![1] += 0.05; $0.keys![1].hips![2] -= 0.01 }
        let (m, script) = maker(s, [call("write_steps", steps), call("animate", bent), call("animate", bent), call("keep", [:])])
        m.want(Exercise(name: "Jefferson push-up", sets: [WorkSet(reps: 8)])); await m.settle()
        XCTAssertNotNil(s.drill("Jefferson push-up")?.movement)
        let last = script.requests.last?.text ?? ""
        XCTAssertEqual(last.components(separatedBy: "one straight line in key").count, 2)
    }

    /// Legs the steps call straight stay straight all the way.
    func testALegRaiseKeepsItsLegsStraight() throws {
        let m = try XCTUnwrap(MovementLibrary.movement("leg-raise"))
        for i in 0..<60 {
            let s = m.pose(at: Double(m.duration) * Double(i) / 60).solve()
            XCTAssertGreaterThan(simd_distance(s[.thighL].origin, s[.footL].origin), 0.82, "bent at \(i)")
        }
    }

    /// `Tools/figure.sh corners` measures the same on the drawn figure.
    func testTheFigureStaysClearOfTheButtonsBesideIt() throws {
        for m in MovementLibrary.all + (try fixtures()).compactMap(\.movement) {
            for size in [CGSize(width: 375, height: 194), CGSize(width: 440, height: 420)] {
                let corners = [CGRect(x: 8, y: 58, width: 48, height: 48), CGRect(x: size.width - 68, y: 58, width: 60, height: 60)]
                let r = Framing.room(for: m, in: size, from: size.height < 400 ? 28 : 72, corners: corners)
                XCTAssertLessThan(r.top, 118, "\(m.id) found no room beside them at \(size)")
            }
        }
    }

    private func fixtures() throws -> [Drill] {
        let url = try XCTUnwrap(Bundle(for: DrillTests.self).url(forResource: "drills", withExtension: "json"))
        return try JSON.decoder.decode([Drill].self, from: Data(contentsOf: url))
    }

    /// Someone's saved exercise, hanging from a fixed bar: the arms stay as straight as they were drawn.
    func testASavedHangKeepsItsStraightArms() throws {
        let hang = Drill.Key(seconds: 1, hips: [0, 1.2, 0], hands: .init(at: [0.2, 1.2 + 0.2 + 0.195 + 0.616, 0], elbow: [1, 0, -0.3]))
        let bent = Drill.Key(seconds: 1, hips: [0, 1.45, 0], hands: .init(at: [0.2, 1.2 + 0.2 + 0.195 + 0.616, 0], elbow: [1, 0, -0.3]))
        func straight(_ p: Pose) -> Float { let s = p.solve(), e = s[.forearmL].origin; return acos(simd_clamp(simd_dot(simd_normalize(s[.upperArmL].origin - e), simd_normalize(s[.handL].origin - e)), -1, 1)) * 180 / .pi }
        let both = try Drill.poses([hang, bent])
        XCTAssertGreaterThan(straight(both[0]), 165); XCTAssertEqual(both.map(\.rises), [false, false], "The same all the way, or the shoulders would jump")
        XCTAssertEqual(try Drill.poses([bent]).map(\.rises), [true])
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

    /// One from before the checks got stricter: made again once, with its steps, and shown until the new one is there.
    func testASavedOneThatNoLongerPassesIsMadeAgainOnce() async throws {
        let store = try store()
        var old = Drill(try XCTUnwrap(MovementLibrary.movement("triceps-pushdown")))
        old.name = "Jefferson curl"; old.steps = ["Stand tall.", "Go down.", "Come up."]
        let good = old
        old.gear = [.init(type: .cable, at: [0, 2.05, 0.6])]
        store.saveDrill(old)
        let first = try XCTUnwrap(store.demo(curl)?.id)
        let (m, script) = maker(store, [.failure(URLError(.notConnectedToInternet))])
        m.want(curl); XCTAssertTrue(m.isMaking("Jefferson curl")); XCTAssertEqual(store.demo(curl)?.id, first)
        await m.settle()
        XCTAssertNil(m.problem("Jefferson curl")); XCTAssertEqual(store.demo(curl)?.id, first)
        XCTAssert(script.requests[0]["messages"]!.text.contains("The cable ends in the air"))
        script.replies = [call("animate", try animation()), call("keep", [:])]
        m.want(curl); await m.settle()
        XCTAssertNotEqual(store.demo(curl)?.id, first); XCTAssertEqual(store.drill("Jefferson curl")?.steps, old.steps)
        m.want(curl); XCTAssertFalse(m.isMaking("Jefferson curl"))
        // The coach couldn't do better: the old one stays, and it isn't tried again.
        store.saveDrill(old)
        script.replies = [call("keep", [:])]
        m.want(curl); await m.settle()
        XCTAssertEqual(store.demo(curl)?.id, first); XCTAssertNil(m.problem("Jefferson curl"))
        let n = script.requests.count
        m.want(curl); await m.settle(); XCTAssertEqual(script.requests.count, n)
        // One that's fine costs nothing.
        store.saveDrill(good); m.want(curl); await m.settle(); XCTAssertEqual(script.requests.count, n)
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

    /// One number that isn't one took the whole figure off the screen.
    func testNoPoseOrGearLosesTheFigure() throws {
        let ways: [V3] = [V3(1, 0, 0), V3(-1, 0, 0), V3(0, 1, 0), V3(0, -1, 0), V3(0, 0, 1), V3(0, 0, -1)]
        func pose(_ reach: V3, _ bend: V3, _ aim: V3?) -> Pose {
            var p = Pose()
            for s: Float in [1, -1] { let l = Limb(at: p.shoulder(s) + reach, bend: bend, aim: aim); if s > 0 { p.handL = l } else { p.handR = l } }
            return p
        }
        for reach in ways.flatMap({ [$0 * 0.3, $0 * 0.62, $0] }) + [.zero] { for bend in ways { for aim in ways.map(Optional.some) + [nil] {
            let p = pose(reach, bend, aim)
            XCTAssert(p.solve().isReal, "\(reach) \(bend) \(String(describing: aim))")
            // Fingers and elbows that end up pointing the other way have no direction halfway.
            let q = pose(-reach, -bend, aim.map { -$0 })
            for t: Float in [0.25, 0.5, 0.75] { XCTAssert(Pose.mix(p, q, t).solve().isReal, "\(reach) \(bend) \(String(describing: aim)) at \(t)") }
        } } }
        for type in [Drill.Gear.Kind.dumbbells, .dumbbell, .disc, .ring] {
            var g = Drill.Gear(type: type)
            g.path = [.init(on: "left_hand")]
            XCTAssertNil(g.problem)
            let usual = g.prop
            g.axis = [0, 0, 0]
            XCTAssertNotNil(g.problem)
            // Ones that were saved before that was checked.
            XCTAssertEqual(g.prop, usual)
        }
    }
}
