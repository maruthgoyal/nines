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
    private static let straight: Set<String> = ["deadlift", "romanian-deadlift", "kettlebell-swing", "bulgarian-split-squat", "dead-bug", "bird-dog", "mountain-climber", "cat-cow", "childs-pose", "arm-circles", "standing-forward-fold", "jumping-jack", "band-pull-apart",
                                                "front-raise", "dumbbell-shrug", "barbell-shrug", "split-squat", "walking-lunge", "dumbbell-romanian-deadlift", "single-leg-romanian-deadlift", "sumo-deadlift", "farmers-carry", "step-up", "hanging-knee-raise"]
    /// Arms that bend, and come out straight at one end.
    private static let reaches: Set<String> = ["freestyle-swim", "rowing-machine", "bodyweight-squat", "bench-press", "dumbbell-bench-press", "incline-dumbbell-press", "push-up", "overhead-press", "dumbbell-shoulder-press", "barbell-row", "pull-up", "lat-pulldown", "seated-cable-row", "one-arm-dumbbell-row", "biceps-curl", "triceps-pushdown", "band-chest-press", "band-biceps-curl", "seated-side-bend", "wall-push-up",
                                                "hammer-curl", "barbell-curl", "incline-barbell-press", "chin-up", "close-grip-lat-pulldown", "overhead-rope-triceps-extension", "dumbbell-overhead-triceps-extension", "skull-crusher", "rope-pushdown", "cable-curl", "incline-dumbbell-curl",
                                                "machine-chest-press", "dips", "arnold-press", "upright-row", "face-pull", "chest-supported-dumbbell-row", "t-bar-row", "single-arm-cable-row", "assisted-pull-up"]
    private static let bent: Set<String> = ["preacher-curl", "cable-fly", "dumbbell-fly", "pec-deck", "single-arm-cable-lateral-raise", "rear-delt-fly", "straight-arm-pulldown", "hack-squat", "leg-press", "leg-extension", "lying-leg-curl", "front-squat", "seated-leg-curl", "hip-abduction-machine", "cable-glute-kickback", "seated-calf-raise", "cable-crunch", "pallof-press", "russian-twist",
                                            "running", "walking", "cycling", "back-squat", "goblet-squat", "band-squat", "band-half-squat", "reverse-lunge", "wall-sit", "calf-raise", "hip-thrust", "glute-bridge", "lateral-raise", "plank", "side-plank", "leg-raise", "crunch", "hip-flexor-stretch",
                                            "sit-to-stand", "seated-march", "seated-knee-extension", "seated-heel-toe-raise", "seated-cat-cow", "seated-twist", "seated-hamstring-stretch", "seated-arm-raise", "seated-band-row", "band-external-rotation", "seated-band-hip-abduction", "seated-band-leg-press", "band-side-step", "supported-heel-raise", "supported-hip-abduction", "supported-hip-extension", "supported-knee-curl", "supported-mini-squat", "single-leg-stand", "tandem-stand", "wall-calf-stretch", "pendulum", "heel-slide", "straight-leg-raise", "clamshell"]

    func testArmsAreStraightWhereTheExerciseNeedsThem() {
        // Bird dog lifts its hand first, which takes a soft elbow for a moment.
        // A new exercise has to be put in one of the three.
        XCTAssertEqual(Self.straight.union(Self.reaches).union(Self.bent), Set(MovementLibrary.keys))
        for m in MovementLibrary.all {
            var least: Float = 180, most: [Float] = [0, 0]
            walk(m) { _, _, s in let e = DrillCheck.elbows(s); least = min(least, e.min()!); most = zip(most, e).map(max) }
            if Self.straight.contains(m.id) { XCTAssertGreaterThan(least, m.id == "bird-dog" ? 145 : 164, "\(m.id): an elbow bends on the way") }
            // The other hand rests on the thigh.
            let reached = m.id == "single-arm-cable-row" ? most.max()! : most.min()!
            if Self.reaches.contains(m.id) { XCTAssertGreaterThan(reached, 163, "\(m.id): never straightens") }
            if m.id == "lateral-raise" { XCTAssertGreaterThan(least, 150, "a slight bend, kept") }
        }
    }

    /// The ones people do most have to be right every time, so they come with the app and win over one the coach made earlier.
    func testCommonGymExercisesComeWithTheApp() throws {
        XCTAssertEqual(MovementLibrary.reviewed.count, 28, "gym.json wasn't read, or not all of it")
        XCTAssertEqual(MovementLibrary.keys.count, Set(MovementLibrary.keys).count)
        for (name, id) in ["Overhead rope triceps extension": "overhead-rope-triceps-extension", "Skull crushers": "skull-crusher", "Rope pushdown": "rope-pushdown", "Cable fly": "cable-fly", "Cable crossover": "cable-fly", "Cable lateral raise": "single-arm-cable-lateral-raise",
                           "Face pulls": "face-pull", "Hammer curl": "hammer-curl", "Incline curl": "incline-dumbbell-curl", "Barbell curl": "barbell-curl", "Chest-supported row": "chest-supported-dumbbell-row", "T-bar row": "t-bar-row", "Close-grip pulldown": "close-grip-lat-pulldown",
                           "Chin-up": "chin-up", "Dips": "dips", "Pec deck": "pec-deck", "Incline barbell press": "incline-barbell-press", "Arnold press": "arnold-press", "Front raise": "front-raise", "Shrug": "dumbbell-shrug", "Front squat": "front-squat", "Leg press": "leg-press",
                           "Seated leg curl": "seated-leg-curl", "Lying leg curl": "lying-leg-curl", "Walking lunge": "walking-lunge", "Split squat": "split-squat", "Dumbbell RDL": "dumbbell-romanian-deadlift", "Single-leg RDL": "single-leg-romanian-deadlift", "Sumo deadlift": "sumo-deadlift",
                           "Hip abduction machine": "hip-abduction-machine", "Cable kickback": "cable-glute-kickback", "Seated calf raise": "seated-calf-raise", "Hanging knee raise": "hanging-knee-raise", "Cable crunch": "cable-crunch", "Pallof press": "pallof-press", "Russian twist": "russian-twist", "Farmer's carry": "farmers-carry",
                           // The older ones keep their names.
                           "Incline dumbbell press": "incline-dumbbell-press", "Lateral raise": "lateral-raise", "Biceps curl": "biceps-curl", "Pull-up": "pull-up", "Romanian deadlift": "romanian-deadlift", "Bulgarian split squat": "bulgarian-split-squat"] {
            XCTAssertEqual(MovementLibrary.match(name: name)?.id, id, name)
        }
    }

    /// No bone jerks: its turning never changes by more between two drawings than the hardest real one here does.
    func testNothingSnaps() throws {
        for m in MovementLibrary.all { let c = MotionCheck(m); XCTAssertLessThan(c.jerk, 10, "\(m.id): \(c.words)"); XCTAssertLessThan(c.flip, 15, "\(m.id): \(c.words)") }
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
                    // On the spot, the road goes by under them.
                    for (f, a, b) in [(Bone.footL, p.footL, q.footL), (.footR, p.footR, q.footR)] where !m.cycles && max(abs(a.pitch), abs(b.pitch)) < 1 && max(a.at.y, b.at.y) < Body.ankle + 0.002 { XCTAssertLessThan(simd_distance(s[f].origin, r[f].origin), 0.01, "\(m.id) \(t): a foot slides") }
                }
                last = (p, s)
            }
        }
    }

    /// Points of skin that touch when standing stay together: a shoulder or hip bends, it never tears. The first body tore by 136 mm at the shoulders and 63 mm at the hips.
    func testTheSkinNeverTears() throws {
        let skin = try XCTUnwrap(FigureScene.skin), rest = Pose.bind.solve().bones.map { $0.matrix.inverse }
        var pairs = Set<SIMD2<UInt32>>()
        for t in stride(from: 0, to: skin.indices.count, by: 3) { for k in 0..<3 { let a = skin.indices[t + k], b = skin.indices[t + (k + 1) % 3]; pairs.insert(SIMD2(min(a, b), max(a, b))) } }
        // Only skin shared by two bones can be pulled apart.
        let near = pairs.map { (Int($0.x), Int($0.y)) }.filter { a, b in skin.weights[a] != skin.weights[b] || skin.joints[a] != skin.joints[b] }
        let long = near.map { simd_distance(skin.positions[$0.0], skin.positions[$0.1]) }
        for m in try MovementLibrary.all + drills() {
            var worst: Float = 0, at = V3.zero, when = 0.0
            walk(m, 8) { t, _, s in
                let turn = zip(s.bones, rest).map { $0.matrix * $1 }
                let now = skin.positions.indices.map { v in
                    let j = skin.joints[v], w = skin.weights[v], p = SIMD4(skin.positions[v], 1)
                    var q = turn[Int(j[0])] * p * w[0]
                    for k in 1..<4 where w[k] > 0 { q += turn[Int(j[k])] * p * w[k] }
                    return q
                }
                for (i, e) in near.enumerated() { let d = simd_distance(now[e.0], now[e.1]) - long[i]; if d > worst { worst = d; at = skin.positions[e.0]; when = t } }
            }
            XCTAssertLessThan(worst, 0.046, "\(m.id): the skin comes apart by \(Int(worst * 1000)) mm near \(at) at \(when)")
        }
    }

    /// An arm or leg turns with its elbow or knee. It never spins half a turn between one drawing and the next.
    func testLimbsNeverSpin() throws {
        for m in try MovementLibrary.all + drills() {
            var last: Skeleton?
            walk(m, Int(m.duration * 30)) { t, _, s in
                if let last { for b in [Bone.upperArmL, .forearmL, .upperArmR, .forearmR, .thighL, .shinL, .thighR, .shinR] {
                    let turned = 2 * acos(min(1, abs((last[b].rotation.inverse * s[b].rotation).real))) * 180 / .pi
                    XCTAssertLessThan(turned, 60, "\(m.id): \(b) spins at \(t)")
                } }
                last = s
            }
        }
    }

    /// The skin as it's drawn: nothing sinks into the floor, and a bar never goes into the body.
    /// Overhead, the shoulder blade turns and takes the shoulder up. Without that the arm seems to grow out of the chest.
    func testShouldersRiseWithTheArms() {
        var last: V3?, before: Float?
        for deg in stride(from: Float(0), through: 180, by: 1) {
            let a = deg * .pi / 180
            var p = Pose()
            for s: Float in [1, -1] { let l = Limb(at: p.long(s, V3(0.05 * s, -cos(a), sin(a))), bend: V3(0.4 * s, -0.5, -1)); if s > 0 { p.handL = l } else { p.handR = l } }
            let b = p.solve(), up = b[.upperArmL].origin - p.shoulder(1), other = b[.upperArmR].origin - p.shoulder(-1)
            XCTAssertLessThan(b.error, 0.004, "\(deg)°: the hand moved")
            XCTAssertLessThan(simd_distance(up * V3(-1, 1, 1), other), 1e-4, "\(deg)°: both sides alike")
            if deg <= 90 { XCTAssertLessThan(simd_length(up), 1e-4, "\(deg)°: at shoulder height or lower it rests") }
            if let last {
                let step = simd_distance(up, last)
                XCTAssertLessThan(step, 0.0015, "\(deg)°: it jumps")
                if let before { XCTAssertLessThan(abs(step - before), 0.0002, "\(deg)°: it starts or stops with a jerk") }
                before = step
            }
            last = up
        }
        XCTAssertEqual(last!.y, 0.045, accuracy: 0.003); XCTAssertEqual(last!.x, -0.014, accuracy: 0.004)
        // A bar at the chin is held with the upper arms down, however high the hands are.
        var chin = Pose()
        chin.handL = Limb(at: chin.shoulder(1) + V3(0.05, 0.1, 0.12), bend: V3(0.3, -1, 0.2))
        XCTAssertLessThan(simd_distance(chin.solve()[.upperArmL].origin, chin.shoulder(1)), 1e-4)
    }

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

    /// The skin's own joints count as the part of the body they're in.
    private static let part: [Int] = Bone.allCases.map { b in
        switch b {
        case .shoulderL, .shoulderR: Bone.chest.rawValue
        case .armTopL, .armMidL: Bone.upperArmL.rawValue
        case .armTopR, .armMidR: Bone.upperArmR.rawValue
        case .hipL, .hipR: Bone.pelvis.rawValue
        case .legTopL, .legMidL: Bone.thighL.rawValue
        case .legTopR, .legMidR: Bone.thighR.rawValue
        default: b.rawValue
        }
    }
    /// Skin heights by bone, at one moment.
    private func heights(_ s: Skeleton, _ skin: Skin, _ rest: [simd_float4x4], _ some: [Int]) -> [Float] {
        let turn = zip(s.bones, rest).map { $0.matrix * $1 }
        var y = [Float](repeating: 9, count: Bone.allCases.count)
        for v in some {
            let j = skin.joints[v], w = skin.weights[v], at = SIMD4(skin.positions[v], 1)
            var q: Float = 0
            for k in 0..<4 where w[k] > 0 { q += (turn[Int(j[k])] * at).y * w[k] }
            let part = Self.part[Int(j[0])]
            y[part] = min(y[part], q)
        }
        return y
    }

    /// What lies on the floor in each exercise, all the way through. A new one has to say what does.
    private static let feet: [Bone] = [.footL, .footR]
    private static let down: [String: [Bone]] = {
        var out: [String: [Bone]] = [
            "glute-bridge": feet + [.head, .neck, .chest, .upperArmL, .upperArmR, .forearmL, .forearmR, .handL, .handR],
            "crunch": feet + [.pelvis], "dead-bug": [.pelvis, .spine, .chest, .neck, .head], "leg-raise": [.pelvis, .spine, .chest, .neck, .head, .upperArmL, .upperArmR, .forearmL, .forearmR, .handL, .handR],
            "childs-pose": feet + [.shinL, .shinR, .thighL, .thighR, .head, .forearmL, .forearmR, .handL, .handR], "cat-cow": feet + [.shinL, .shinR, .handL, .handR], "hip-flexor-stretch": feet + [.shinR],
            "push-up": feet + [.handL, .handR], "mountain-climber": [.handL, .handR], "plank": feet + [.forearmL, .forearmR, .handL, .handR], "side-plank": [.footR, .forearmR, .handR],
            // Either side in turn, a foot on a bench or a plate, or in the air.
            "reverse-lunge": [], "bird-dog": [], "bulgarian-split-squat": [.footL], "one-arm-dumbbell-row": [.footR], "jumping-jack": [], "pull-up": [], "seated-cable-row": [], "calf-raise": [],
            "running": [], "walking": [], "cycling": [], "freestyle-swim": [], "rowing-machine": [],
            "seated-march": [], "seated-band-row": [], "seated-knee-extension": [], "band-side-step": [], "supported-hip-abduction": [], "supported-hip-extension": [], "supported-knee-curl": [],
            "seated-band-leg-press": [.footL], "single-leg-stand": [.footR], "clamshell": [.footR, .shinR],
            "chin-up": [], "assisted-pull-up": [], "hanging-knee-raise": [], "dips": [], "leg-press": [], "hack-squat": [], "leg-extension": [], "lying-leg-curl": [], "seated-leg-curl": [], "single-arm-cable-row": [], "seated-calf-raise": [], "russian-twist": [.pelvis], "farmers-carry": [], "walking-lunge": [], "step-up": [],
            "split-squat": feet, "single-leg-romanian-deadlift": [.footL], "cable-glute-kickback": [.footL], "cable-crunch": feet + [.shinL, .shinR],
            "heel-slide": feet + [.pelvis, .spine, .chest, .neck, .head, .handL, .handR], "straight-leg-raise": [.pelvis, .spine, .chest, .neck, .head, .handL, .handR],
        ]
        for id in ["back-squat", "goblet-squat", "band-squat", "band-half-squat", "bodyweight-squat", "wall-sit", "deadlift", "romanian-deadlift", "kettlebell-swing", "hip-thrust", "bench-press", "dumbbell-bench-press", "incline-dumbbell-press", "overhead-press", "dumbbell-shoulder-press", "lateral-raise", "barbell-row", "lat-pulldown", "biceps-curl", "triceps-pushdown", "arm-circles", "standing-forward-fold",
                   "sit-to-stand", "seated-heel-toe-raise", "seated-cat-cow", "seated-twist", "seated-side-bend", "seated-hamstring-stretch", "seated-arm-raise", "band-pull-apart", "band-chest-press", "band-biceps-curl", "band-external-rotation",
                   "seated-band-hip-abduction", "supported-heel-raise", "supported-mini-squat", "tandem-stand", "wall-push-up", "wall-calf-stretch", "pendulum",
                   "hammer-curl", "barbell-curl", "front-raise", "dumbbell-shrug", "barbell-shrug", "incline-barbell-press", "close-grip-lat-pulldown", "front-squat", "dumbbell-romanian-deadlift", "sumo-deadlift", "hip-abduction-machine", "pallof-press", "overhead-rope-triceps-extension", "dumbbell-overhead-triceps-extension", "skull-crusher", "rope-pushdown",
                   "cable-curl", "incline-dumbbell-curl", "preacher-curl", "cable-fly", "dumbbell-fly", "pec-deck", "machine-chest-press", "arnold-press", "single-arm-cable-lateral-raise", "rear-delt-fly", "upright-row", "face-pull", "straight-arm-pulldown", "chest-supported-dumbbell-row", "t-bar-row"] { out[id] = feet }
        return out
    }()

    func testWhatRestsOnTheFloorStaysThere() throws {
        let skin = try XCTUnwrap(FigureScene.skin), rest = Pose.bind.solve().bones.map { $0.matrix.inverse }, some = Array(stride(from: 0, to: skin.positions.count, by: 3))
        XCTAssertEqual(Set(Self.down.keys), Set(MovementLibrary.keys))
        for m in MovementLibrary.all {
            var high = [Float](repeating: 0, count: Bone.allCases.count), oneFoot: Float = 0
            walk(m, 24) { _, _, s in
                let y = heights(s, skin, rest, some)
                for b in Self.down[m.id]! { high[b.rawValue] = max(high[b.rawValue], y[b.rawValue]) }
                oneFoot = max(oneFoot, min(y[Bone.footL.rawValue], y[Bone.footR.rawValue]))
            }
            // Arms and the neck are round, so a little air under them is right.
            for b in Self.down[m.id]! { XCTAssertLessThan(high[b.rawValue], Self.feet.contains(b) ? 0.024 : [.thighL, .thighR].contains(b) ? 0.05 : 0.042, "\(m.id): \(b) comes off the floor") }
            if m.id == "reverse-lunge" { XCTAssertLessThan(oneFoot, 0.01, "one foot is always down") }
        }
    }

    /// At the bottom the back toes are on the floor and the knee nearly is. The hips sit on the heels.
    func testTheLowPointsAreLow() throws {
        let skin = try XCTUnwrap(FigureScene.skin), rest = Pose.bind.solve().bones.map { $0.matrix.inverse }, all = Array(skin.positions.indices)
        let m = try XCTUnwrap(MovementLibrary.movement("reverse-lunge")), least = heights(m.pose(at: m.hardest * Double(m.duration)).solve(), skin, rest, all)
        XCTAssertLessThan(least[Bone.footR.rawValue], 0.005); XCTAssertLessThan(min(least[Bone.shinR.rawValue], least[Bone.thighR.rawValue]), 0.05); XCTAssertLessThan(least[Bone.footL.rawValue], 0.005)
        let c = try XCTUnwrap(MovementLibrary.movement("childs-pose")).pose(at: 0).solve()
        // Skin to skin.
        let turn = zip(c.bones, rest).map { $0.matrix * $1 }
        func skinOf(_ bones: Set<Bone>) -> [V3] {
            all.filter { bones.contains(Bone(rawValue: Self.part[Int(skin.joints[$0][0])])!) }.map { v in
                var q = SIMD4<Float>.zero
                for k in 0..<4 where skin.weights[v][k] > 0 { q += turn[Int(skin.joints[v][k])] * SIMD4(skin.positions[v], 1) * skin.weights[v][k] }
                return V3(q.x, q.y, q.z)
            }
        }
        let heel = skinOf([.footL]), hip = skinOf([.pelvis, .thighL]), gap = heel.map { h in hip.map { simd_distance($0, h) }.min()! }.min()!
        XCTAssertLessThan(gap, 0.02, "the hips are off the heels")
    }

    /// The whole figure and the plates it lifts, all the way round the loop, in the shapes the app shows it in.
    func testNothingLeavesThePicture() throws {
        for m in MovementLibrary.all + (try drills()) {
            for shot in [FigureScene.Shot.stage, .orbit] {
                let framing = Framing(m, shot), round = framing.bulk()
                for size in [CGSize(width: 1, height: 1), CGSize(width: 375, height: 300), CGSize(width: 375, height: 470), CGSize(width: 440, height: 520)] {
                    let c = framing.camera(size), eye = c.node.inverse, w = c.tan * Float(size.width / size.height)
                    var over: Float = 0
                    for (at, r) in round { let v = eye * SIMD4(at, 1), d = -v.z; over = max(over, (abs(v.x) + r) / (d * w), (abs(v.y) + r) / (d * c.tan)) }
                    XCTAssertLessThanOrEqual(over, 1, "\(m.id) \(shot) \(Int(size.width))x\(Int(size.height)): cut off")
                }
            }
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

    /// A band that hangs loose or never gets longer teaches nothing.
    func testEveryBandIsDrawnAndGetsLonger() {
        let named = MovementLibrary.all.filter { $0.id.contains("band") }
        XCTAssertGreaterThan(named.count, 9)
        for m in named {
            let bands = m.props.compactMap { if case .band(let b) = $0 { b } else { nil } }
            XCTAssertFalse(bands.isEmpty, "\(m.id) has no band")
            for b in bands {
                let long = stride(from: 0.0, to: 1, by: 0.05).map { t -> Float in
                    let p = m.pose(at: t * Double(m.duration)), r = b.run(p, p.solve())
                    return zip(r.points, r.points.dropFirst()).map { simd_distance($0, $1) }.reduce(0, +)
                }
                XCTAssertGreaterThan(long.max()!, long.min()! * 1.15, "\(m.id): the band doesn't stretch")
            }
        }
    }
    /// When only one leg or arm works, it's the one on the camera's side, or the lines would trace the one that rests.
    func testTheSideThatWorksFacesTheCamera() {
        let arms: (Bone, Bone) = (.handL, .handR), legs: (Bone, Bone) = (.footL, .footR)
        for m in MovementLibrary.all where abs(m.view) >= 40 && abs(m.view) <= 140 {
            let all = stride(from: 0.0, to: 1, by: 0.05).map { m.pose(at: $0 * Double(m.duration)).solve() }
            func reach(_ b: Bone) -> Float { all.map { simd_distance($0[b].origin, all[0][b].origin) }.max()! }
            for (l, r) in [arms, legs] {
                let a = reach(l), b = reach(r)
                guard max(a, b) > 0.1, min(a, b) < 0.02 else { continue }
                for shot in [FigureScene.Shot.stage, .orbit] {
                    let c = Framing(m, shot).camera(CGSize(width: 300, height: 300)), x = c.at.x - c.target.x
                    XCTAssertGreaterThan(x * (a > b ? 1 : -1), 0, "\(m.id): the resting side is in front")
                }
            }
        }
    }
    /// What the steps say in words, measured on the figure.
    func testTheFigureDoesWhatTheStepsSay() throws {
        func at(_ id: String, _ t: Double) throws -> (Pose, Skeleton) { let m = try XCTUnwrap(MovementLibrary.movement(id)), p = m.pose(at: t * Double(m.duration)); return (p, p.solve()) }
        func bend(_ s: Skeleton, _ a: Bone, _ b: Bone, _ c: Bone) -> Float {
            let x = simd_normalize(s[b].origin - s[a].origin), y = simd_normalize(s[c].origin - s[b].origin)
            return acos(simd_clamp(simd_dot(x, y), -1, 1)) * 180 / .pi
        }
        func all(_ id: String) throws -> [(Pose, Skeleton)] { try (0..<60).map { try at(id, Double($0) / 60) } }

        // "Sit back on your heels", with the back rounded and the head down.
        for (_, s) in try all("childs-pose") {
            let hip = s[.thighL].origin, ankle = s[.footL].origin
            XCTAssertLessThan(hip.y - ankle.y, 0.18); XCTAssertLessThan(abs(hip.z - ankle.z), 0.12, "the hips are over the heels")
            XCTAssertLessThan(s[.neck].origin.y, hip.y, "the back slopes down to the head")
        }
        // The back leg is the stretch.
        for (p, s) in try all("wall-calf-stretch") {
            let left = p.footL.at.z < p.footR.at.z
            XCTAssertLessThan(left ? bend(s, .thighL, .shinL, .footL) : bend(s, .thighR, .shinR, .footR), 10, "the back knee bends")
            XCTAssertEqual((left ? p.footL : p.footR).at.y, Body.ankle, accuracy: 0.01, "the heel comes up")
        }
        // Reached out, the leg is one line from the hip to the heel.
        let dog = try all("bird-dog").max { a, b in simd_distance(a.1[.thighR].origin, a.1[.footR].origin) < simd_distance(b.1[.thighR].origin, b.1[.footR].origin) }!.1
        XCTAssertLessThan(bend(dog, .thighR, .shinR, .footR), 10); XCTAssertEqual(dog[.thighR].origin.y, dog[.footR].origin.y, accuracy: 0.12)
        // Chin over the bar.
        let up = try all("pull-up").max { $0.0.pelvis.y < $1.0.pelvis.y }!
        XCTAssertGreaterThan(up.1[.head].point(V3(0, 0.02, 0.08)).y, up.0.handL.at.y)
        // The ball of the back foot stays on the floor while it's behind.
        for (p, s) in try all("reverse-lunge") {
            for (foot, b) in [(p.footL, Bone.footL), (p.footR, .footR)] where foot.at.z < -0.68 {
                let ball = s[b].point(V3(0, -Body.ankle, 0.12)).y
                XCTAssertLessThan(ball, 0.035); XCTAssertGreaterThan(foot.at.y, Body.ankle + 0.04, "the heel is up")
            }
        }
        // Only the upper back leaves the mat.
        let curls = try all("crunch"), low = curls.map { $0.1[.pelvis].origin.y }, high = curls.map { $0.1[.upperArmL].origin.y }
        XCTAssertLessThan(low.max()! - low.min()!, 0.02); XCTAssertEqual(high.max()! - high.min()!, 0.12, accuracy: 0.03)
        // Lying down, the arms rest beside the body.
        for id in ["glute-bridge", "leg-raise", "heel-slide", "straight-leg-raise"] {
            for (p, s) in try all(id) { XCTAssertLessThan(bend(s, .upperArmL, .forearmL, .handL), 20, id); XCTAssertLessThan(abs(p.handL.at.x) - abs(s[.thighL].origin.x), 0.2, id); XCTAssertLessThan(p.handL.at.y, 0.07, id) }
        }
        // Upper arms well under the shoulders in a bench press, not out to the sides.
        let press = try all("bench-press").min { $0.0.handL.at.y < $1.0.handL.at.y }!.1
        let arm = simd_normalize(press[.forearmL].origin - press[.upperArmL].origin), body = simd_normalize(press[.pelvis].origin - press[.neck].origin)
        let out = acos(abs(simd_dot(simd_normalize(V3(arm.x, 0, arm.z)), simd_normalize(V3(body.x, 0, body.z))))) * 180 / .pi
        XCTAssertGreaterThan(out, 40); XCTAssertLessThan(out, 65)
    }

    // MARK: The dashed path

    func testOnlyTheJointThatLeadsLeavesAPath() throws {
        let lead: [(Lead.Joint, [String])] = [
            (.hip, ["back-squat", "goblet-squat", "bodyweight-squat", "sit-to-stand", "glute-bridge", "hip-thrust", "pull-up"]),
            (.hand, ["biceps-curl", "bench-press", "overhead-press", "lateral-raise", "deadlift", "romanian-deadlift", "kettlebell-swing", "barbell-row", "lat-pulldown", "rowing-machine", "freestyle-swim", "one-arm-dumbbell-row"]),
            (.ankle, ["reverse-lunge", "running", "walking", "cycling", "leg-raise", "heel-slide", "supported-knee-curl"]),
            (.shoulder, ["push-up", "wall-push-up", "crunch"]), (.knee, ["mountain-climber", "clamshell"])]
        for (joint, ids) in lead { for id in ids { XCTAssertEqual(Lead(try XCTUnwrap(MovementLibrary.movement(id)))?.joint, joint, id) } }
        for id in ["plank", "side-plank", "wall-sit", "childs-pose"] { XCTAssertNil(Lead(try XCTUnwrap(MovementLibrary.movement(id))), id) }
    }
    /// Wherever a movement begins, its path runs from one extreme to the other. For a loop, like a pedal's, those are the two sides of it.
    func testAPathReachesBothEnds() throws {
        for m in MovementLibrary.all + (try drills()) {
            guard let lead = Lead(m) else { continue }
            for p in lead.paths {
                let all = lead.stops(m, p.sign)
                var most: Float = 0
                for a in all { for b in all { most = max(most, simd_distance(a, b)) } }
                XCTAssertEqual(simd_distance(try XCTUnwrap(p.points.first), try XCTUnwrap(p.points.last)), most, accuracy: 0.02, m.id)
                for end in [p.points.first!, p.points.last!] { XCTAssertLessThan(all.map { simd_distance($0, end) }.min()!, 0.02, m.id) }
            }
        }
    }
    func testAPathHasNoSharpCorner() throws {
        for m in MovementLibrary.all + (try drills()) {
            for p in Lead(m)?.paths ?? [] {
                let way = zip(p.points, p.points.dropFirst()).map { $1 - $0 }.filter { simd_length($0) > 1e-4 }.map { simd_normalize($0) }
                for (a, b) in zip(way, way.dropFirst()) { XCTAssertGreaterThan(simd_dot(a, b), 0.7, m.id) }
            }
        }
    }
    func testDashesAreAsLongFromEverySide() throws {
        let way = try XCTUnwrap(Lead(try XCTUnwrap(MovementLibrary.movement("biceps-curl")))?.paths.first).points
        for turn in stride(from: Float(0), to: 180, by: 15) {
            let q = simd_quatf(angle: turn * .pi / 180, axis: V3(0, 1, 0)), flat = { (v: V3) -> SIMD2<Float> in let x = q.act(v) * 300; return SIMD2(x.x, x.y) }
            let bars = Lead.dashes(way, flat)
            XCTAssertGreaterThan(bars.count, 5)
            for i in stride(from: 0, to: bars.count, by: 3) { XCTAssertEqual(bars[i..<i + 3].reduce(0) { $0 + simd_distance(flat($1.0), flat($1.1)) }, 7, accuracy: 0.4, "\(turn)") }
        }
        XCTAssertTrue(Lead.dashes([.zero, V3(23, 0, 0)]) { SIMD2($0.x, $0.y) }.isEmpty)
        XCTAssertFalse(Lead.dashes([.zero, V3(25, 0, 0)]) { SIMD2($0.x, $0.y) }.isEmpty)
    }

    func testTheSwimmerFillsTheWater() throws {
        let m = try XCTUnwrap(MovementLibrary.movement("freestyle-swim"))
        for shot in [FigureScene.Shot.stage, .orbit] { for size in [CGSize(width: 375, height: 300), CGSize(width: 440, height: 520)] {
            let f = Framing(m, shot), c = f.camera(size), eye = c.node.inverse, w = c.tan * Float(size.width / size.height)
            var side: Float = 0
            for (at, r) in f.bulk() { let v = eye * SIMD4(at, 1); side = max(side, (abs(v.x) + r) / (-v.z * w)) }
            XCTAssertEqual(side, 0.84, accuracy: 0.02)
            let line = eye * SIMD4(c.target.x, try XCTUnwrap(f.water), c.target.z, 1), down = 0.5 - line.y / -line.z / c.tan / 2
            XCTAssertGreaterThan(down, 0.38); XCTAssertLessThan(down, 0.5)
        } }
    }

    func testTheSeatedRowStartsWithLongArms() {
        let m = MovementLibrary.movement("seated-band-row")!, s = m.keys[0].pose.solve()
        for (a, b, c) in [(Bone.upperArmL, Bone.forearmL, Bone.handL), (.upperArmR, .forearmR, .handR)] {
            let up = simd_normalize(s[b].origin - s[a].origin), low = simd_normalize(s[c].origin - s[b].origin)
            XCTAssertGreaterThan(simd_dot(up, low), 0.94, "The elbow is bent before the pull")
        }
    }
    /// "Land under your hips, not out in front."
    func testARunnerLandsUnderTheHips() {
        let m = MovementLibrary.movement("running")!
        var was = m.pose(at: 0).footL.at.y, landed = 0
        for i in 1...200 {
            let p = m.pose(at: Double(i) / 200 * Double(m.duration)), y = p.footL.at.y
            if was > 0.1, y <= 0.1 { landed += 1; XCTAssertLessThan(p.footL.at.z - p.pelvis.z, 0.12, "It lands out in front") }
            was = y
        }
        XCTAssertEqual(landed, 1)
    }

    func testStraightArmsInTheStepsAreStraightInTheFigure() throws {
        for m in MovementLibrary.all { XCTAssertEqual(DrillCheck.arms(m), [], m.id) }
        let row = try XCTUnwrap(MovementLibrary.movement("plank"))
        func says(_ s: String) -> Bool { !DrillCheck.arms(Movement(id: "x", name: "x", aliases: [], primary: [], secondary: [], steps: [s], props: [], keys: row.keys)).isEmpty }
        XCTAssertTrue(says("Keep your arms straight.")); XCTAssertTrue(says("Lower until your arms are long."))
        XCTAssertFalse(says("Don't lock your arms straight.")); XCTAssertFalse(says("Legs straight, elbows under you."))
    }

    // MARK: Going round

    /// No hitch where a cycle starts again, and none on the way: every part keeps its speed, or nearly.
    func testCyclesHaveNoHitch() {
        let round = MovementLibrary.all.filter(\.cycles); XCTAssertEqual(round.map(\.id), ["running", "walking", "cycling", "freestyle-swim", "rowing-machine", "walking-lunge", "farmers-carry"])
        for m in round {
            let n = m.keys.count * 4, d = Double(m.duration) / Double(n)
            func at(_ i: Int) -> [V3] { m.pose(at: Double(i) * d).solve().bones.map(\.origin) }
            var speeds: [Float] = []
            for i in 0..<n { speeds.append(zip(at(i), at(i + 1)).map { simd_distance($0, $1) }.max()! / Float(d)) }
            XCTAssertLessThan(speeds.max()!, 7, "\(m.id): something flies"); if !["rowing-machine", "walking-lunge"].contains(m.id) { XCTAssertGreaterThan(speeds.min()!, 0.2, "\(m.id): it stops") }
            for (a, b) in zip(at(0), at(n)) { XCTAssertLessThan(simd_distance(a, b), 0.001, m.id) }
        }
    }
    func testTheOtherSideIsHalfATurnBehind() {
        for m in MovementLibrary.all where m.cycles && m.id != "rowing-machine" {
            for i in 0..<8 {
                let t = Double(m.duration) * Double(i) / 8, a = m.pose(at: t).solve(), b = m.pose(at: t + Double(m.duration) / 2).solve()
                let l = a[.footL].origin, r = b[.footR].origin; XCTAssertLessThan(simd_distance(V3(-l.x, l.y, l.z), r), 0.01, "\(m.id) \(i)")
            }
        }
    }
    /// The body turns with the arms: the shoulder over the water is the high one, and on foot the one whose hand is in front is ahead.
    func testShouldersGoWithTheArms() throws {
        for id in ["running", "walking", "freestyle-swim"] {
            let m = try XCTUnwrap(MovementLibrary.movement(id)); var apart: Float = 0
            for i in 0..<16 {
                let s = m.pose(at: Double(m.duration) * Double(i) / 16).solve()
                func gap(_ l: Bone, _ r: Bone) -> Float { let d = s[l].origin - s[r].origin; return id == "freestyle-swim" ? d.y : d.z }
                let hands = gap(.handL, .handR), shoulders = gap(.upperArmL, .upperArmR)
                if abs(hands) > 0.25 { XCTAssertGreaterThan(hands * shoulders, 0, "\(id) \(i)") }
                apart = max(apart, abs(shoulders))
            }
            XCTAssertGreaterThan(apart, 0.02, id)
        }
    }
    func testASportShowsItsMovementUnlessItsADrill() {
        func e(_ name: String, _ sport: String?, _ s: WorkSet = WorkSet(meters: 800)) -> String? { Exercise(name: name, sets: [s], sport: sport).demo?.id }
        XCTAssertEqual(e("800 m repeats", "running"), "running"); XCTAssertEqual(e("Endurance ride", "cycling", WorkSet(seconds: 5400)), "cycling"); XCTAssertEqual(e("Threshold 100s", "swimming"), "freestyle-swim")
        XCTAssertEqual(e("500 m piece", "rowing"), "rowing-machine"); XCTAssertEqual(e("Long run", nil), "running")
        for (n, s) in [("A skip", "running"), ("High knees", "running"), ("Backstroke", "swimming"), ("Kick set", "swimming"), ("Single leg pedalling", "cycling"), ("Trail loop", "hiking")] { XCTAssertNil(e(n, s), n) }
        XCTAssertNil(e("Strides", "running", WorkSet(reps: 6))); XCTAssertNil(e("Tempo", nil))
    }
}
