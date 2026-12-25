import XCTest
import simd
@testable import Coach

final class MovementCheckTests: XCTestCase {
    /// The limits are only worth something if real exercises stay inside them.
    func testEveryBuiltInExercisePasses() {
        for m in MovementLibrary.all {
            let p = DrillCheck(m).findings
            XCTAssertTrue(p.isEmpty, "\(m.id): " + p.map { "\($0.kind) \($0.amount) \($0.text)" }.joined(separator: " | "))
        }
    }

    // MARK: The whole movement, not only its keys

    /// Sixty moments of the loop.
    private func walk(_ m: Movement, _ n: Int = 60, _ look: (Double, Pose, Skeleton) -> Void) {
        for i in 0..<n { let t = Double(m.duration) * Double(i) / Double(n), p = m.pose(at: t); look(t, p, p.solve()) }
    }
    private func drills() throws -> [Movement] {
        try JSONDecoder().decode([Drill].self, from: Data(contentsOf: XCTUnwrap(Bundle(for: Self.self).url(forResource: "drills", withExtension: "json")))).compactMap(\.movement)
    }

    /// Arms that hang, reach or hold the body up are straight at every moment.
    private static let straight: Set<String> = ["deadlift", "romanian-deadlift", "kettlebell-swing", "bulgarian-split-squat", "dead-bug", "bird-dog", "mountain-climber", "cat-cow", "childs-pose", "arm-circles", "standing-forward-fold", "jumping-jack"]
    /// Arms that bend, and come out straight at one end.
    private static let reaches: Set<String> = ["bodyweight-squat", "bench-press", "dumbbell-bench-press", "incline-dumbbell-press", "push-up", "overhead-press", "dumbbell-shoulder-press", "barbell-row", "pull-up", "lat-pulldown", "seated-cable-row", "one-arm-dumbbell-row", "biceps-curl", "triceps-pushdown"]
    private static let bent: Set<String> = ["back-squat", "goblet-squat", "reverse-lunge", "wall-sit", "calf-raise", "hip-thrust", "glute-bridge", "lateral-raise", "plank", "side-plank", "leg-raise", "crunch", "hip-flexor-stretch"]

    func testArmsAreStraightWhereTheExerciseNeedsThem() {
        // Bird dog lifts its hand first, which takes a soft elbow for a moment.
        // A new exercise has to be put in one of the three.
        XCTAssertEqual(Self.straight.union(Self.reaches).union(Self.bent), Set(MovementLibrary.keys))
        for m in MovementLibrary.all {
            var least: Float = 180, most: [Float] = [0, 0]
            walk(m) { _, _, s in let e = DrillCheck.elbows(s); least = min(least, e.min()!); most = zip(most, e).map(max) }
            if Self.straight.contains(m.id) { XCTAssertGreaterThan(least, m.id == "bird-dog" ? 145 : 164, "\(m.id): an elbow bends on the way") }
            if Self.reaches.contains(m.id) { XCTAssertGreaterThan(most.min()!, 163, "\(m.id): never straightens") }
            if m.id == "lateral-raise" { XCTAssertGreaterThan(least, 150, "a slight bend, kept") }
        }
    }

    /// Whatever the coach draws too: straight at both ends is straight in between.
    func testAnArmStraightAtBothEndsNeverFoldsOnTheWay() throws {
        for m in try drills() + MovementLibrary.all where m.through.isEmpty {
            for (i, k) in m.keys.enumerated() {
                let from = m.keys[(i + m.keys.count - 1) % m.keys.count].pose, ends = [DrillCheck.elbows(from.solve()), DrillCheck.elbows(k.pose.solve())]
                for side in 0..<2 where ends[0][side] > 160 && ends[1][side] > 160 {
                    for f: Float in [0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9] { XCTAssertGreaterThan(DrillCheck.elbows(Pose.mix(from, k.pose, f).solve())[side], 155, "\(m.id) to key \(i + 1) at \(f)") }
                }
            }
        }
    }

    func testHandsAndFeetReachWhereTheyAreAndStayThere() throws {
        for m in MovementLibrary.all + (try drills()) {
            let first = m.pose(at: 0), bar = m.props.contains { switch $0 { case .barbell, .kettlebell, .goblet, .ball, .barbellOnBack, .overheadBar: true; default: false } }
            let grip = simd_distance(first.handL.at, first.handR.at)
            var last: (Pose, Skeleton)?
            walk(m) { t, p, s in
                XCTAssertLessThan(s.error, m.id.hasPrefix("made-") ? DrillCheck.Allowed.reach : 0.012, "\(m.id) \(t): a hand or foot is off its place")
                // Both hands on one thing keep their distance.
                if bar { XCTAssertEqual(simd_distance(p.handL.at, p.handR.at), grip, accuracy: 0.012, "\(m.id) \(t): the grip slides") }
                if case .overheadBar(let y, let z)? = m.props.first(where: { if case .overheadBar = $0 { true } else { false } }) {
                    for h in [p.handL.at, p.handR.at] { XCTAssertLessThan(hypot(h.y - y, h.z - z), 0.012, "\(m.id) \(t): off the bar") }
                }
                // A flat hand or a flat foot doesn't creep.
                if let (q, r) = last {
                    for (a, b) in [(p.handL, q.handL), (p.handR, q.handR)] where a.aim != nil && b.aim != nil && max(a.at.y, b.at.y) < 0.04 { XCTAssertLessThan(simd_distance(a.at, b.at), 0.01, "\(m.id) \(t): a hand slides") }
                    for (f, a, b) in [(Bone.footL, p.footL, q.footL), (.footR, p.footR, q.footR)] where max(abs(a.pitch), abs(b.pitch)) < 1 && max(a.at.y, b.at.y) < Body.ankle + 0.002 { XCTAssertLessThan(simd_distance(s[f].origin, r[f].origin), 0.01, "\(m.id) \(t): a foot slides") }
                }
                last = (p, s)
            }
        }
    }

    /// The skin as it's drawn: nothing sinks into the floor, and a bar never goes into the body.
    func testTheDrawnBodyStaysOutOfTheFloorAndTheBar() throws {
        let skin = try XCTUnwrap(FigureScene.skin), rest = Pose.bind.solve().bones.map { $0.matrix.inverse }, some = Array(stride(from: 0, to: skin.positions.count, by: 5))
        for m in MovementLibrary.all {
            let barbell = m.props.contains { if case .barbell = $0 { true } else { false } }
            var low: Float = 0, near: Float = 1
            walk(m, 16) { _, p, s in
                let turn = zip(s.bones, rest).map { $0.matrix * $1 }, bar = (p.handL.at + p.handR.at) / 2
                for v in some {
                    let j = skin.joints[v], w = skin.weights[v], at = SIMD4(skin.positions[v], 1)
                    var q = SIMD4<Float>.zero
                    for k in 0..<4 where w[k] > 0 { q += turn[Int(j[k])] * at * w[k] }
                    low = min(low, q.y)
                    let bone = Bone(rawValue: Int(j[0]))!
                    if barbell, ![Bone.handL, .handR, .forearmL, .forearmR].contains(bone) { near = min(near, hypot(q.y - bar.y, q.z - bar.z)) }
                }
            }
            XCTAssertGreaterThan(low, -0.028, "\(m.id): through the floor")
            // The bar is 1.35 cm from middle to edge.
            XCTAssertGreaterThan(near, 0.0135, "\(m.id): the bar goes into the body")
        }
    }

    func testPlatesStandOnTheFloorBetweenDeadlifts() throws {
        let m = try XCTUnwrap(MovementLibrary.movement("deadlift")), y = m.keys[0].pose.handL.at.y
        XCTAssertEqual(y, 0.21, accuracy: 0.012)
        walk(m) { t, p, _ in XCTAssertGreaterThan(p.handL.at.y, 0.2, "\(t)") }
    }

    /// Curls and pushdowns move at the elbow, and the elbow stays where it is.
    func testElbowsStayPutWhereTheStepsSaySo() throws {
        for id in ["biceps-curl", "triceps-pushdown"] {
            let m = try XCTUnwrap(MovementLibrary.movement(id)), home = m.pose(at: 0).solve()[.forearmL].origin
            walk(m) { t, _, s in XCTAssertLessThan(simd_distance(s[.forearmL].origin, home), 0.05, "\(id) \(t)") }
        }
    }

    /// The white line ends at the wrist when the hand lies flat, and at what it holds when it holds something.
    func testTheLineEndsAtTheWristOfAFlatHand() throws {
        func end(_ id: String) throws -> (toWrist: Float, toGrip: Float) {
            let s = try XCTUnwrap(MovementLibrary.movement(id)).pose(at: 0).solve(), e = FigureScene.lineEnd(s, .forearmL, .handL)
            return (simd_distance(e, s[.handL].origin), simd_distance(e, s[.handL].point(V3(0, -Body.grip, 0))))
        }
        for id in ["push-up", "plank", "mountain-climber", "cat-cow", "bird-dog", "childs-pose", "glute-bridge", "leg-raise"] { XCTAssertLessThan(try end(id).toWrist, 0.005, id) }
        for id in ["deadlift", "romanian-deadlift", "barbell-row", "pull-up", "biceps-curl", "bench-press", "kettlebell-swing"] { XCTAssertLessThan(try end(id).toGrip, 0.005, id) }
        // Bear hold and the like, as the coach draws them.
        for m in try drills() {
            let p = m.pose(at: 0), s = p.solve()
            if p.handL.aim != nil, p.handL.at.y < 0.05 { XCTAssertLessThan(simd_distance(FigureScene.lineEnd(s, .forearmL, .handL), s[.handL].origin), 0.005, m.id) }
        }
    }

    func testStraightArmsInTheStepsAreStraightInTheFigure() throws {
        for m in MovementLibrary.all { XCTAssertEqual(DrillCheck.arms(m), [], m.id) }
        let row = try XCTUnwrap(MovementLibrary.movement("plank"))
        func says(_ s: String) -> Bool { !DrillCheck.arms(Movement(id: "x", name: "x", aliases: [], primary: [], secondary: [], steps: [s], props: [], keys: row.keys)).isEmpty }
        XCTAssertTrue(says("Keep your arms straight.")); XCTAssertTrue(says("Lower until your arms are long."))
        XCTAssertFalse(says("Don't lock your arms straight.")); XCTAssertFalse(says("Legs straight, elbows under you."))
    }
}
