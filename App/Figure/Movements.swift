import Foundation
import simd

enum Muscle: String, CaseIterable {
    case chest, shoulders, triceps, biceps, forearms, upperBack = "upper back", lats, core, obliques, lowerBack = "lower back", glutes, quads, hamstrings, calves, hipFlexors = "hip flexors"
}

enum Prop: Equatable {
    /// Bar through both hands.
    case barbell(plates: Bool)
    case barbellOnBack
    case barbellOnHips
    /// One in each hand. `axis` is the way the handles run in the room to begin with: from there they turn with the hands.
    case dumbbells(axis: V3)
    /// One weight in one hand.
    case dumbbell(axis: V3, left: Bool)
    /// Held in both hands, or in the one that's named.
    case kettlebell(left: Bool? = nil)
    /// A dumbbell that hangs between both hands by its upper end.
    case goblet
    /// A ball held in both hands.
    case ball
    /// Something to stand, sit or lie on, by the middle of its underside.
    case box(at: V3, size: V3, pad: Bool)
    /// Bench with its top at `top`, running along Z between the two depths.
    case bench(from: Float, to: Float, top: Float)
    /// Adjustable bench: seat plus a pad reclined by `angle` degrees from flat.
    case incline(hinge: V3, angle: Float)
    case benchAcross(z: Float, top: Float)
    case overheadBar(y: Float, z: Float)
    case cable(Cable)
    /// What the feet push against on a cable row, by where the ankles are and how the feet are turned.
    case footplate(ankle: V3, pitch: Float)
    /// A bar with one end on the floor and a plate on the other, held in both hands or the one named.
    case landmine(from: V3, hand: String?)
    /// Behind the body, or in front of it when z is positive.
    case wall(z: Float)
    case step(z: Float, height: Float)
    case mat
    /// A chair with a back, facing +Z until it's turned. `at` is the floor under the middle of its seat.
    case chair(at: V3, turn: Float, seat: Float, arms: Bool)
    case band(Band)
    /// General pieces, in the room or fastened to the body: a cane, a rail, a wheel, a cushion between the knees, a shelf.
    case rod(from: Spot, to: Spot, radius: Float)
    case disc(at: Spot, axis: V3, radius: Float)
    /// With a second place it's a ball held between the two, squashed to fit.
    case sphere(at: Spot, radius: Float, to: Spot? = nil)
    /// `slope` lifts its far end, before it's turned: 30 is a pad that leans back a little from flat.
    case block(at: Spot, size: V3, turn: Float, slope: Float = 0)
    /// A thin hoop, by the way through its middle: the rim of a wheel, a gymnastics ring.
    case ring(at: Spot, axis: V3, radius: Float)
    /// The surface of a pool. There's no floor to see and no shadow, and the body shows through it.
    case water(y: Float)

    /// Where it happens, rather than something they use.
    var isPlace: Bool { switch self { case .mat, .wall: true; default: false } }
}

struct Movement: Identifiable {
    let id: String
    let name: String
    /// Other names for exactly this exercise. Anything not listed gets no demo.
    let aliases: [String]
    let primary: [Muscle]
    let secondary: [Muscle]
    let steps: [String]
    let props: [Prop]
    /// Seconds each key takes to reach, and the pose. Loops.
    let keys: [(seconds: Float, pose: Pose)]
    /// Camera angle around the figure in degrees: 0 is the front, 90 its left side.
    var view: Float = 40
    /// Keys the body moves on from without stopping. Only exercises the coach drew have any.
    var through: Set<Int> = []
    /// Keys where nothing touches the ground, on purpose.
    var airborne: Set<Int> = []
    /// Goes round at one speed and never stops, like pedalling. Its keys are close together.
    var cycles = false

    init(id: String, name: String, aliases: [String], primary: [Muscle], secondary: [Muscle], steps: [String], props: [Prop], keys: [(seconds: Float, pose: Pose)], view: Float = 40, through: Set<Int> = [], airborne: Set<Int> = [], cycles: Bool = false) {
        self.id = id; self.name = name; self.aliases = aliases; self.primary = primary; self.secondary = secondary; self.steps = steps; self.props = props; self.view = view
        self.through = through; self.airborne = airborne; self.cycles = cycles
        self.keys = Grip.hold(keys, props)
    }

    /// Lying on a side, the body runs along X, and so does the mat.
    var liesSideways: Bool { keys.first.map { abs($0.pose.roll) > 45 } ?? false }
    /// From straight on the side a plate would hide the body.
    var hasPlates: Bool {
        props.contains { if case .barbell(let plates) = $0 { plates } else if case .barbellOnBack = $0 { true } else if case .barbellOnHips = $0 { true } else { false } }
    }
    /// How far through the pose furthest from the start comes, 0 to 1.
    var hardest: Double {
        guard keys.count > 1 else { return 0 }
        func gap(_ p: Pose) -> Float { zip(p.solve().bones, keys.last!.pose.solve().bones).reduce(0) { $0 + simd_distance($1.0.origin, $1.1.origin) } }
        let n = keys.indices.max { gap(keys[$0].pose) < gap(keys[$1].pose) }!
        return Double(keys[...n].reduce(0) { $0 + $1.seconds } / duration) - 0.001
    }
    var duration: Float { keys.reduce(0) { $0 + $1.seconds } }

    func pose(at time: Double) -> Pose {
        guard keys.count > 1 else { return keys[0].pose }
        if cycles {
            let n = keys.count, x = Float(time.truncatingRemainder(dividingBy: Double(duration))) / duration * Float(n), i = min(Int(x), n - 1)
            return .mix(keys[(i + n - 1) % n].pose, keys[i].pose, x - Float(i))
        }
        if !through.isEmpty { return curve(at: time) }
        var t = Float(time.truncatingRemainder(dividingBy: Double(duration)))
        for (i, k) in keys.enumerated() {
            if t < k.seconds {
                let from = keys[(i + keys.count - 1) % keys.count].pose
                let x = t / k.seconds
                return .mix(from, k.pose, x * x * x * (x * (x * 6 - 15) + 10))
            }
            t -= k.seconds
        }
        return keys.last!.pose
    }

    /// From one stop to the next in a single sweep, on a curve through the keys in between.
    private func curve(at time: Double) -> Pose {
        let n = keys.count, t = Float(time.truncatingRemainder(dividingBy: Double(duration)))
        guard let first = keys.indices.first(where: { !through.contains($0) }) else { return keys[0].pose }
        var ends: [Float] = [], sum: Float = 0
        for k in keys { sum += k.seconds; ends.append(sum) }
        // Time since the first stop, going round.
        var u = t - ends[first]
        if u < 0 { u += duration }
        var from = first
        while true {
            var path = [from], times: [Float] = [0], i = from
            repeat { i = (i + 1) % n; path.append(i); times.append(times.last! + keys[i].seconds) } while through.contains(i)
            let total = times.last!
            guard u >= total, i != first else {
                let x = min(u / total, 1), at = x * x * x * (x * (x * 6 - 15) + 10) * total
                let s = max(1, times.firstIndex { $0 >= at } ?? times.count - 1)
                func p(_ j: Int) -> Pose { keys[path[j]].pose }
                func between(_ a: Pose, _ b: Pose, _ ta: Float, _ tb: Float) -> Pose { .mix(a, b, (at - ta) / (tb - ta)) }
                let mid = between(p(s - 1), p(s), times[s - 1], times[s])
                let before = s > 1 ? between(between(p(s - 2), p(s - 1), times[s - 2], times[s - 1]), mid, times[s - 2], times[s]) : mid
                let after = s + 1 < path.count ? between(mid, between(p(s), p(s + 1), times[s], times[s + 1]), times[s - 1], times[s + 1]) : mid
                var out = between(before, after, times[s - 1], times[s])
                // A hand or foot that's put down stays there, and comes to it without going past.
                for limb in [\Pose.handL, \.handR, \.footL, \.footR] {
                    func still(_ j: Int) -> Bool { path.indices.contains(j) && path.indices.contains(j + 1) && simd_distance(p(j)[keyPath: limb].at, p(j + 1)[keyPath: limb].at) < 1e-3 }
                    let a = p(s - 1)[keyPath: limb], b = p(s)[keyPath: limb]
                    if still(s - 1) { out[keyPath: limb].at = a.at; continue }
                    guard still(s) || still(s - 2) else { continue }
                    let w = times[s] - times[s - 1], x = (at - times[s - 1]) / w, x2 = x * x, x3 = x2 * x
                    let m0 = still(s - 2) || s < 2 ? .zero : (b.at - p(s - 2)[keyPath: limb].at) / (times[s] - times[s - 2]) * w
                    let m1 = still(s) || s + 1 >= path.count ? .zero : (p(s + 1)[keyPath: limb].at - a.at) / (times[s + 1] - times[s - 1]) * w
                    var to = a.at * (2 * x3 - 3 * x2 + 1)
                    to += m0 * (x3 - 2 * x2 + x)
                    to += b.at * (3 * x2 - 2 * x3)
                    out[keyPath: limb].at = to + m1 * (x3 - x2)
                }
                return out
            }
            u -= total; from = i
        }
    }
}

enum MovementLibrary {
    static let keys = all.map(\.id)
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    static func movement(_ id: String?) -> Movement? { id.flatMap { byID[$0] } }

    /// Exact names only. "Incline barbell bench" must not show a dumbbell press.
    static func match(name: String) -> Movement? {
        let n = plain(name)
        return all.first { plain($0.name) == n || $0.aliases.contains { plain($0) == n } }
    }
    private static func plain(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "-", with: " ").split(separator: " ").joined(separator: " ")
    }

    // MARK: Posing helpers

    static let standing = pose { _ in }

    static func pose(_ edit: (inout Pose) -> Void) -> Pose {
        var p = Pose()
        // Arms relaxed at the sides unless the movement says otherwise.
        for s: Float in [1, -1] { p.setHand(s, at: p.shoulder(s) + V3(0.07 * s, -0.608, 0.05), bend: V3(0.3 * s, 0, -1)) }
        edit(&p)
        return p
    }

    private static func standing(_ edit: (inout Pose) -> Void = { _ in }) -> Pose { pose(edit) }

    static let all: [Movement] = squats + hinges + presses + pulls + arms + floor + mobility + conditioning + cardio + gentle + gym

    // MARK: Squats and lunges

    private static func squatStance(_ p: inout Pose, width: Float = 0.17, yaw: Float = 18) {
        p.feet { s in Limb(at: V3(width * s, Body.ankle, 0), bend: V3(0.42 * s, 0, 1), yaw: yaw) }
    }
    static let squatTop = pose { p in p.pelvis = V3(0, 0.965, 0); squatStance(&p) }
    static let squatBottom = pose { p in p.pelvis = V3(0, 0.47, -0.235); p.pitch = 36; p.spine = 2; p.neck = -24; squatStance(&p) }

    private static func racked(_ p: Pose) -> Pose {
        var p = p
        let f = p.chestFrame
        p.hands { p, s in Limb(at: f.point(V3(0.34 * s, 0.215, -0.115)), bend: f.rotation.act(V3(0.25 * s, -1, -0.35))) }
        return p
    }
    static func held(_ p: Pose) -> Pose {
        var p = p
        let f = p.chestFrame
        p.hands { p, s in Limb(at: f.point(V3(0.05 * s, 0.13, 0.135)), bend: f.rotation.act(V3(0.3 * s, -1, -0.15))) }
        return p
    }
    private static let lungeTop = pose { p in p.pelvis = V3(0, 0.966, 0) }

    private static let squats: [Movement] = [
        Movement(id: "back-squat", name: "Back squat", aliases: ["Barbell back squat", "Barbell squat"], primary: [.quads, .glutes], secondary: [.hamstrings, .lowerBack, .core],
                 steps: ["Bar on your upper back, feet just outside your hips.", "Big breath, brace, then sit down between your knees.", "Keep your whole foot down and drive straight up."],
                 props: [.barbellOnBack], keys: [(1.0, racked(squatTop)), (1.7, racked(squatBottom)), (0.3, racked(squatBottom)), (1.2, racked(squatTop))], view: 55),
        Movement(id: "goblet-squat", name: "Goblet squat", aliases: ["Dumbbell goblet squat", "Kettlebell goblet squat"], primary: [.quads, .glutes], secondary: [.core, .upperBack],
                 steps: ["Hold the weight tight to your chest.", "Sit down between your knees, chest tall.", "Push the floor away to stand."],
                 props: [.goblet], keys: {
                     // The weight in front lets the chest stay taller.
                     var low = squatBottom
                     low.pitch = 24; low.pelvis = V3(0, 0.47, -0.19); low.neck = -14
                     return [(0.8, held(squatTop)), (1.7, held(low)), (0.4, held(low)), (1.1, held(squatTop))]
                 }(), view: 80),
        Movement(id: "bodyweight-squat", name: "Bodyweight squat", aliases: ["Air squat", "Squat (bodyweight)"], primary: [.quads, .glutes], secondary: [.core],
                 steps: ["Feet just outside your hips, toes slightly out.", "Reach forward as you sit down and back.", "Stand tall and squeeze at the top."],
                 props: [], keys: [(0.7, squatTop), (1.4, { var p = squatBottom; p.hands { p, s in Limb(at: p.long(s, V3(0, 0.02, 0.58)), bend: V3(0.4 * s, -1, 0)) }; return p }()), (0.3, { var p = squatBottom; p.hands { p, s in Limb(at: p.long(s, V3(0, 0.02, 0.58)), bend: V3(0.4 * s, -1, 0)) }; return p }()), (1.0, squatTop)]),
        Movement(id: "reverse-lunge", name: "Reverse lunge", aliases: ["Bodyweight reverse lunge"], primary: [.quads, .glutes], secondary: [.hamstrings, .core],
                 steps: ["Step straight back onto the ball of your foot.", "Drop the back knee until it nearly touches.", "Push through the front heel to come back up."],
                 props: [], keys: {
                     let down = pose { p in
                         p.pelvis = V3(0, 0.52, -0.3); p.pitch = 8
                         p.footL = Limb(at: V3(0.1, 0.08, 0), bend: V3(0.05, 0, 1))
                         p.footR = Limb(at: V3(-0.1, 0.147, -0.74), bend: V3(-0.02, -0.3, 1), pitch: 50.5)
                         p.hands { p, s in Limb(at: p.shoulder(s) + V3(0.09 * s, -0.6, 0.04), bend: V3(0.3 * s, 0, -1)) }
                     }
                     let mid = pose { p in
                         p.pelvis = V3(0, 0.88, -0.12); p.pitch = 5
                         p.footR = Limb(at: V3(-0.1, 0.25, -0.42), bend: V3(-0.05, 0, 1), pitch: 38)
                         p.hands { p, s in Limb(at: p.shoulder(s) + V3(0.09 * s, -0.6, 0.04), bend: V3(0.3 * s, 0, -1)) }
                     }
                     // The foot lands first. Then the knee drops, with the toes where they are.
                     var land = down
                     land.pelvis = V3(0, 0.79, -0.24); land.pitch = 6
                     land.hands { p, s in Limb(at: p.shoulder(s) + V3(0.09 * s, -0.6, 0.04), bend: V3(0.3 * s, 0, -1)) }
                     let side: [(seconds: Float, pose: Pose)] = [(0.5, lungeTop), (0.4, mid), (0.4, land), (0.8, down), (0.3, down), (0.6, land), (0.35, mid)]
                     return side + side.map { ($0.seconds, $0.pose.mirrored) }
                 }(), view: 65, through: [1, 2, 5, 6, 8, 9, 12, 13]),
        Movement(id: "bulgarian-split-squat", name: "Bulgarian split squat", aliases: ["Dumbbell Bulgarian split squat", "Rear foot elevated split squat"], primary: [.quads, .glutes], secondary: [.hamstrings, .core],
                 steps: ["Back foot on the bench, front foot well ahead.", "Drop straight down, front knee over your toes.", "Drive up through the whole front foot."],
                 props: [.benchAcross(z: -0.72, top: 0.43), .dumbbells(axis: V3(0, 0, 1))], keys: {
                     func at(_ y: Float, _ z: Float, _ lean: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = lean
                             p.footL = Limb(at: V3(0.1, 0.08, 0.12), bend: V3(0.05, 0, 1))
                             p.footR = Limb(at: V3(-0.1, 0.495, -0.64), bend: V3(-0.02, -0.7, 0.8), pitch: 150)
                             p.hands { p, s in Limb(at: p.long(s, V3(0.18 * s, -0.6, 0)), bend: V3(0.3 * s, 0, -1)) }
                         }
                     }
                     return [(1.0, at(0.925, -0.07, 6)), (1.6, at(0.53, -0.14, 16)), (0.2, at(0.53, -0.14, 16)), (1.0, at(0.925, -0.07, 6))]
                 }(), view: 65),
        Movement(id: "wall-sit", name: "Wall sit", aliases: ["Wall squat hold"], primary: [.quads], secondary: [.glutes, .core],
                 steps: ["Back flat on the wall, knees at ninety degrees.", "Weight in your heels, hands off your legs.", "Breathe and hold."],
                 props: [.wall(z: -0.45)], keys: breathing(pose { p in
                     p.pelvis = V3(0, 0.51, -0.335)
                     p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, 0.1), bend: V3(0.05 * s, 0.4, 1), yaw: 5) }
                     p.hands { p, s in Limb(at: p.shoulder(s) + V3(0.1 * s, -0.6, 0.02), bend: V3(0.4 * s, 0, -1)) }
                 }), view: 60),
        Movement(id: "calf-raise", name: "Calf raise", aliases: ["Standing calf raise", "Bodyweight calf raise"], primary: [.calves], secondary: [],
                 steps: ["Balls of your feet on the edge, heels hanging.", "Rise as high as you can and pause.", "Lower slowly past level."],
                 props: [.step(z: 0.1, height: 0.12)], keys: {
                     func at(_ pitch: Float) -> Pose {
                         pose { p in
                             // The ball of the foot stays put on the edge, and the ankle turns around it.
                             let a = pitch * .pi / 180, ankle = V3(0, 0.12, 0.145) - V3(0, -Body.ankle * cos(a) - 0.13 * sin(a), -Body.ankle * sin(a) + 0.13 * cos(a))
                             p.pelvis = V3(0, ankle.y - Body.ankle + Body.standing, ankle.z)
                             p.feet { s in Limb(at: ankle + V3(0.1 * s, 0, 0), bend: V3(0, 0, 1), pitch: pitch) }
                             p.hands { p, s in Limb(at: p.shoulder(s) + V3(0.07 * s, -0.608, 0.05), bend: V3(0.3 * s, 0, -1)) }
                         }
                     }
                     return [(0.9, at(-18)), (0.9, at(32)), (0.6, at(32)), (1.3, at(-18))]
                 }(), view: 75),
    ]

    // MARK: Hinges

    /// Bent at the hips with straight arms hanging to a bar this far out and forward.
    static func hanging(_ y: Float, _ z: Float, _ lean: Float, x: Float, bar: Float) -> Pose {
        var p = hinge(y, z, lean, reach: .zero)
        p.hands { p, s in Limb(at: p.long(s, x: x, z: bar), bend: V3(0.4 * s, 0, -1)) }
        return p
    }

    private static func hinge(_ y: Float, _ z: Float, _ lean: Float, reach: V3, width: Float = 0.11) -> Pose {
        pose { p in
            p.pelvis = V3(0, y, z); p.pitch = lean; p.neck = -lean * 0.35
            p.feet { s in Limb(at: V3(width * s, Body.ankle, 0), bend: V3(0.12 * s, 0, 1), yaw: 8) }
            p.hands { p, s in Limb(at: V3(reach.x * s, reach.y, reach.z), bend: V3(0.4 * s, 0, -1)) }
        }
    }

    private static let hinges: [Movement] = [
        Movement(id: "deadlift", name: "Deadlift", aliases: ["Conventional deadlift", "Barbell deadlift"], primary: [.glutes, .hamstrings, .lowerBack], secondary: [.quads, .upperBack, .forearms, .core],
                 steps: ["Bar over mid-foot, shins close, back flat.", "Pull the slack out, then push the floor away.", "Bar stays on your legs. Stand tall, don't lean back."],
                 props: [.barbell(plates: true)], keys: {
                     let floor = hanging(0.605, -0.27, 56, x: 0.24, bar: 0.12), knee = hanging(0.80, -0.26, 50, x: 0.24, bar: 0.135), top = hanging(0.966, 0, 0, x: 0.24, bar: 0.13)
                     return [(0.5, floor), (0.9, knee), (0.8, top), (0.5, top), (0.8, knee), (0.8, floor)]
                 }(), view: 65),
        Movement(id: "romanian-deadlift", name: "Romanian deadlift", aliases: ["Barbell Romanian deadlift", "Barbell RDL", "RDL"], primary: [.hamstrings, .glutes], secondary: [.lowerBack, .forearms],
                 steps: ["Start tall with soft knees.", "Push your hips back until your hamstrings stop you.", "Bar brushes your legs the whole way. Squeeze up."],
                 props: [.barbell(plates: true)], keys: {
                     let top = hanging(0.95, -0.008, 2, x: 0.24, bar: 0.13), low = hanging(0.893, -0.24, 72, x: 0.24, bar: 0.13)
                     return [(0.7, top), (1.8, low), (0.2, low), (1.2, top)]
                 }(), view: 70),
        Movement(id: "kettlebell-swing", name: "Kettlebell swing", aliases: ["Two hand kettlebell swing", "Russian kettlebell swing"], primary: [.glutes, .hamstrings], secondary: [.core, .lowerBack, .shoulders],
                 steps: ["Hike the bell back between your legs.", "Snap your hips. Your arms just guide it.", "Let it float to chest height, then hinge again."],
                 props: [.kettlebell()], keys: {
                     // Both hands on the one handle, arms straight the whole way.
                     func grip(_ p: Pose, _ s: Float, _ way: V3) -> V3 {
                         let across = 0.035 - Body.shoulderWidth, w = simd_normalize(V3(0, way.y, way.z)) * (Body.arm * Body.arm - across * across).squareRoot()
                         return p.shoulder(s) + V3(across * s, w.y, w.z)
                     }
                     var back = hinge(0.84, -0.26, 66, reach: .zero, width: 0.23)
                     back.hands { p, s in Limb(at: grip(p, s, V3(0, -0.5, -0.31)), bend: V3(0.4 * s, 0, -1)) }
                     let top = pose { p in
                         p.pelvis = V3(0, 0.957, 0); p.pitch = -3
                         p.feet { s in Limb(at: V3(0.23 * s, Body.ankle, 0), bend: V3(0.12 * s, 0, 1), yaw: 14) }
                         p.hands { p, s in Limb(at: grip(p, s, V3(0, -0.06, 0.6)), bend: V3(0.6 * s, -1, 0)) }
                     }
                     let mid = pose { p in
                         p.pelvis = V3(0, 0.93, -0.03); p.pitch = 10
                         p.feet { s in Limb(at: V3(0.23 * s, Body.ankle, 0), bend: V3(0.12 * s, 0, 1), yaw: 14) }
                         p.hands { p, s in Limb(at: grip(p, s, V3(0, -0.42, 0.36)), bend: V3(0.6 * s, -0.5, -1)) }
                     }
                     return [(0.45, back), (0.35, mid), (0.45, top), (0.5, mid)]
                 }(), view: 65),
        Movement(id: "hip-thrust", name: "Hip thrust", aliases: ["Barbell hip thrust"], primary: [.glutes], secondary: [.hamstrings, .core],
                 steps: ["Shoulder blades on the bench, bar over your hips.", "Drive through your heels until your body is flat.", "Chin tucked, ribs down, squeeze for a beat."],
                 props: [.benchAcross(z: -0.42, top: 0.42), .barbellOnHips], keys: {
                     func at(_ y: Float, _ z: Float, _ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = pitch; p.neck = 28
                             p.feet { s in Limb(at: V3(0.16 * s, Body.ankle, 0.5), bend: V3(0.15 * s, 1, 0.2), yaw: 10) }
                             let f = p.pelvisFrame
                             p.hands { p, s in Limb(at: f.point(V3(0.31 * s, 0.03, 0.13)), bend: V3(1 * s, -0.4, -0.4)) }
                         }
                     }
                     return [(0.8, at(0.25, 0.06, -46)), (0.9, at(0.475, 0.09, -86)), (0.6, at(0.475, 0.09, -86)), (1.2, at(0.25, 0.06, -46))]
                 }(), view: 75),
        Movement(id: "glute-bridge", name: "Glute bridge", aliases: ["Bodyweight glute bridge"], primary: [.glutes], secondary: [.hamstrings, .core],
                 steps: ["Lie down, heels close to you.", "Push through your heels and lift your hips.", "Straight line from knees to shoulders. Squeeze."],
                 props: [.mat], keys: {
                     // The shoulders stay where they lie, so the hips swing up around them.
                     func at(_ pitch: Float, _ spine: Float, _ neck: Float, _ up: Float = 0) -> Pose {
                         pose { p in
                             p.pitch = pitch; p.spine = spine; p.neck = neck
                             p.pelvis += V3(0, 0.115 + up, -0.395) - (p.shoulder(1) + p.shoulder(-1)) / 2
                             p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, 0.42), bend: V3(0.02 * s, 1, 0.2)) }
                             p.hands { p, s in Limb(at: V3(0.27 * s, 0.045, 0.211), bend: V3(1 * s, -0.12, 0)) }
                         }
                     }
                     let down = at(-90, 0, -8), up = at(-124, 14, 32, 0.011)
                     return [(0.8, down), (1.0, up), (0.7, up), (1.2, down)]
                 }(), view: 75),
    ]

    // MARK: Presses

    /// The upper arms about 55 degrees from the body.
    private static let tucked = V3(0.7, -1, 0.72)
    static func benched(_ height: Float, hands: V3, pitch: Float = -90, pelvis: V3 = V3(0, 0.56, 0.28), spine: Float = 0, elbow: V3 = V3(1, -1, 0.35)) -> Pose {
        pose { p in
            p.pelvis = pelvis; p.pitch = pitch; p.spine = spine
            p.feet { s in Limb(at: V3(0.25 * s, Body.ankle, pelvis.z + 0.36), bend: V3(0.12 * s, 1, 0.6), yaw: 12) }
            p.hands { p, s in
                let sh = p.shoulder(s)
                // No height given: at arm's length.
                return Limb(at: hands.y == 0 ? p.long(s, x: hands.x, z: sh.z + hands.z, up: true) : V3(hands.x * s, sh.y + hands.y, sh.z + hands.z), bend: V3(elbow.x * s, elbow.y, elbow.z))
            }
        }
    }

    private static let presses: [Movement] = [
        Movement(id: "bench-press", name: "Bench press", aliases: ["Barbell bench press", "Flat barbell bench press"], primary: [.chest, .triceps], secondary: [.shoulders],
                 steps: ["Shoulder blades pinned, feet planted.", "Lower to mid-chest with elbows tucked a little.", "Press up and slightly back."],
                 props: [.bench(from: -0.52, to: 0.42, top: 0.45), .barbell(plates: true)],
                 keys: [(0.7, benched(0, hands: V3(0.33, 0, 0.02))), (1.5, benched(0, hands: V3(0.33, 0.145, 0.16), elbow: tucked)), (0.2, benched(0, hands: V3(0.33, 0.145, 0.16), elbow: tucked)), (1.0, benched(0, hands: V3(0.33, 0, 0.02)))], view: 55),
        Movement(id: "dumbbell-bench-press", name: "Dumbbell bench press", aliases: ["Flat dumbbell press", "DB bench press", "Flat dumbbell bench press"], primary: [.chest, .triceps], secondary: [.shoulders],
                 steps: ["Start with the weights over your shoulders.", "Lower until your elbows are just below the bench.", "Press up and in without clanking them."],
                 props: [.bench(from: -0.52, to: 0.42, top: 0.45), .dumbbells(axis: V3(1, 0, 0))],
                 keys: [(0.7, benched(0, hands: V3(0.2, 0, 0.03))), (1.5, benched(0, hands: V3(0.40, 0.13, 0.1))), (0.2, benched(0, hands: V3(0.40, 0.13, 0.1))), (1.0, benched(0, hands: V3(0.2, 0, 0.03)))], view: 50),
        Movement(id: "incline-dumbbell-press", name: "Incline dumbbell press", aliases: ["Incline DB press", "Incline dumbbell bench press"], primary: [.chest, .shoulders], secondary: [.triceps],
                 steps: ["Bench at about thirty degrees.", "Lower to the outside of your upper chest.", "Press straight up over your collarbones."],
                 props: [.incline(hinge: V3(0, 0.45, 0.12), angle: 32), .dumbbells(axis: V3(1, 0, 0))], keys: {
                     func at(_ h: V3) -> Pose { benched(0, hands: h, pitch: -58, pelvis: V3(0, 0.565, 0.16)) }
                     return [(0.7, at(V3(0.2, 0, 0.04))), (1.5, at(V3(0.39, 0.13, 0.13))), (0.2, at(V3(0.39, 0.13, 0.13))), (1.0, at(V3(0.2, 0, 0.04)))]
                 }(), view: 55),
        Movement(id: "push-up", name: "Push-up", aliases: ["Pushup", "Press-up"], primary: [.chest, .triceps], secondary: [.shoulders, .core],
                 steps: ["Hands under your shoulders, body in one line.", "Lower together until your chest nearly touches.", "Push the floor away. Hips don't sag."],
                 props: [.mat], keys: {
                     func at(_ pitch: Float, _ foot: Float) -> Pose {
                         pose { p in
                             straighten(&p, pitch: pitch, foot: foot, z: -0.865); p.neck = -12
                             p.hands { p, s in Limb(at: V3(0.25 * s, 0.035, 0.50), bend: V3(0.9 * s, 0.4, -1), aim: V3(0, -0.12, 1)) }
                         }
                     }
                     let up = at(70.7, 62), down = at(87.5, 68)
                     return [(0.4, up), (1.2, down), (0.2, down), (0.9, up)]
                 }(), view: 65),
        Movement(id: "overhead-press", name: "Overhead press", aliases: ["Barbell overhead press", "Standing overhead press", "Military press"], primary: [.shoulders, .triceps], secondary: [.core, .upperBack],
                 steps: ["Bar on your front shoulders, glutes tight.", "Press straight up and move your head back out of the way.", "Finish with the bar over the middle of your feet."],
                 props: [.barbell(plates: true)], keys: {
                     func at(_ y: Float, _ z: Float, _ pitch: Float) -> Pose {
                         pose { p in p.pitch = pitch; p.hands { p, s in Limb(at: y == 0 ? p.long(s, x: 0.28, z: z, up: true) : V3(0.28 * s, y, z), bend: V3(0.3 * s, -1, y > 0 && y < 1.7 ? 0.35 : 0.1)) } }
                     }
                     return [(0.6, at(1.41, 0.14, -3)), (0.6, at(1.68, 0.16, -5)), (0.7, at(0, 0.02, 0)), (0.3, at(0, 0.02, 0)), (0.7, at(1.68, 0.16, -5)), (0.7, at(1.41, 0.14, -3))]
                 }()),
        Movement(id: "dumbbell-shoulder-press", name: "Dumbbell shoulder press", aliases: ["Standing dumbbell shoulder press", "Standing dumbbell press", "DB shoulder press"], primary: [.shoulders, .triceps], secondary: [.core],
                 steps: ["Weights at ear height, ribs down.", "Press up until your arms are straight.", "Lower under control to your ears."],
                 props: [.dumbbells(axis: V3(1, 0, 0))], keys: {
                     func at(_ x: Float, _ y: Float) -> Pose { pose { p in p.hands { p, s in Limb(at: y == 0 ? p.long(s, x: x, z: 0.06, up: true) : V3(x * s, y, 0.06), bend: V3(1 * s, -1, 0.3)) } } }
                     // The hands stay over the elbows on the way, so they go up in a slight arc.
                     return [(0.7, at(0.36, 1.50)), (0.6, at(0.39, 1.75)), (0.6, at(0.2, 0)), (0.2, at(0.2, 0)), (0.7, at(0.39, 1.75)), (0.7, at(0.36, 1.50))]
                 }(), view: 25, through: [1, 4]),
        Movement(id: "lateral-raise", name: "Lateral raise", aliases: ["Dumbbell lateral raise", "Side raise"], primary: [.shoulders], secondary: [.upperBack],
                 steps: ["Slight bend in the elbows, lean a touch forward.", "Raise out to the sides to shoulder height.", "Lower slowly. No swinging."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in p.pitch = 6; p.hands { p, s in
                             let a = deg * .pi / 180
                             return Limb(at: p.shoulder(s) + simd_normalize(V3(sin(a) * s, -cos(a), 0.14)) * 0.605, bend: V3(0.2 * s, -0.2, -1))
                         } }
                     }
                     return [(0.6, at(14)), (1.1, at(86)), (0.3, at(86)), (1.5, at(14))]
                 }(), view: 20),
    ]

    // MARK: Pulls

    private static let pulls: [Movement] = [
        Movement(id: "barbell-row", name: "Barbell row", aliases: ["Bent over row", "Bent over barbell row", "Barbell bent over row"], primary: [.lats, .upperBack], secondary: [.biceps, .lowerBack],
                 steps: ["Hinge until your chest faces the floor, back flat.", "Pull the bar to your belly button, elbows back.", "Lower all the way without standing up."],
                 props: [.barbell(plates: true)], keys: {
                     let low = hanging(0.87, -0.23, 58, x: 0.32, bar: 0.17)
                     var up = low
                     up.hands { p, s in Limb(at: V3(0.32 * s, 0.84, 0.03), bend: V3(0.5 * s, 0.5, -1)) }
                     return [(0.5, low), (0.9, up), (0.3, up), (1.3, low)]
                 }(), view: 60),
        Movement(id: "pull-up", name: "Pull-up", aliases: ["Pullup", "Bodyweight pull-up"], primary: [.lats, .upperBack], secondary: [.biceps, .core, .forearms],
                 steps: ["Hang with straight arms, hands just outside your shoulders.", "Pull your elbows down to your ribs.", "Chin over the bar, then lower all the way."],
                 props: [.overheadBar(y: 2.2, z: 0.03)], keys: {
                     func at(_ y: Float, _ z: Float, _ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = pitch; p.neck = -14
                             p.feet { s in Limb(at: V3(0.07 * s, y - 0.72, z - 0.36), bend: V3(0.05 * s, -0.4, 1), pitch: 50) }
                             p.hands { p, s in Limb(at: V3(0.28 * s, 2.2, 0.03), bend: V3(0.8 * s, -1, 0.1)) }
                         }
                     }
                     return [(0.5, at(1.153, 0.02, 0)), (1.1, at(1.635, -0.13, -14)), (0.3, at(1.635, -0.13, -14)), (1.5, at(1.153, 0.02, 0))]
                 }(), view: 145),
        Movement(id: "lat-pulldown", name: "Lat pulldown", aliases: ["Wide grip lat pulldown", "Cable lat pulldown"], primary: [.lats], secondary: [.biceps, .upperBack],
                 steps: ["Sit tall with your thighs locked in.", "Pull the bar to your upper chest, elbows down.", "Let it back up slowly until your arms are long."],
                 props: [.benchAcross(z: 0, top: 0.45), .rod(from: .room(-0.25, 0.655, 0.25), to: .room(0.25, 0.655, 0.25), radius: 0.05), .rod(from: .room(0, 0.655, 0.25), to: .room(0, 0.655, 0.74), radius: 0.02), .cable(Cable(from: V3(0, 1.95, 0.2))), .barbell(plates: false)], keys: {
                     func at(_ hand: V3, _ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.565, 0); p.pitch = pitch
                             p.feet { s in Limb(at: V3(0.16 * s, Body.ankle, 0.44), bend: V3(0.1 * s, 1, 0.5)) }
                             p.hands { p, s in Limb(at: hand.y == 0 ? p.long(s, x: hand.x, z: hand.z, up: true) : V3(hand.x * s, hand.y, hand.z), bend: V3(0.8 * s, -1, -0.2)) }
                         }
                     }
                     return [(0.5, at(V3(0.36, 0, 0.1), -4)), (1.1, at(V3(0.36, 1.08, 0.1), -14)), (0.3, at(V3(0.36, 1.08, 0.1), -14)), (1.5, at(V3(0.36, 0, 0.1), -4))]
                 }(), view: 140),
        Movement(id: "seated-cable-row", name: "Seated cable row", aliases: ["Cable row", "Seated row"], primary: [.upperBack, .lats], secondary: [.biceps],
                 steps: ["Sit tall, knees soft.", "Pull to your belly and squeeze your shoulder blades.", "Reach forward again without rounding over."],
                 props: [.bench(from: -0.25, to: 0.2, top: 0.4), .cable(Cable(from: V3(0, 0.62, 1.2), end: .closeHandle)), .footplate(ankle: V3(0, 0.32, 0.76), pitch: -48)], keys: {
                     func at(_ z: Float, _ pitch: Float, _ y: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.51, 0); p.pitch = pitch
                             p.feet { s in Limb(at: V3(0.13 * s, 0.32, 0.76), bend: V3(0.05 * s, 1, 0), pitch: -48) }
                             p.hands { p, s in Limb(at: V3(0.075 * s, y, z), bend: V3(0.45 * s, -0.5, -1)) }
                         }
                     }
                     return [(0.4, at(0.65, 10, 0.72)), (1.0, at(0.19, -5, 0.70)), (0.4, at(0.19, -5, 0.70)), (1.4, at(0.65, 10, 0.72))]
                 }(), view: 70),
        Movement(id: "one-arm-dumbbell-row", name: "One-arm dumbbell row", aliases: ["Single arm dumbbell row", "Dumbbell row", "One arm row"], primary: [.lats, .upperBack], secondary: [.biceps, .core],
                 steps: ["One hand and knee on the bench, back flat.", "Pull the weight to your hip, not your shoulder.", "Lower until your arm is long. Don't twist."],
                 props: [.bench(from: -0.45, to: 0.65, top: 0.45), .dumbbell(axis: V3(0, 0, 1), left: false)], keys: {
                     func at(_ hand: V3, _ bend: V3) -> Pose {
                         pose { p in
                             p.pelvis = V3(-0.13, 0.91, -0.22); p.pitch = 74; p.neck = -10
                             // Left knee and hand rest on the bench, right side works.
                             p.footL = Limb(at: V3(0.0, 0.5, -0.62), bend: V3(0.05, -1, 0.6), pitch: 85)
                             p.footR = Limb(at: V3(-0.34, Body.ankle, -0.18), bend: V3(-0.1, 0, 1), yaw: 6)
                             p.handL = Limb(at: V3(0.05, 0.485, 0.38), bend: V3(0.6, 0, -1), aim: V3(0, -0.1, 1))
                             p.handR = Limb(at: hand.y == 0 ? p.long(-1, x: -hand.x, z: hand.z) : hand, bend: bend)
                         }
                     }
                     let low = at(V3(-0.36, 0, 0.18), V3(-0.2, 0.4, -1)), up = at(V3(-0.4, 0.8, -0.05), V3(-0.15, 0.6, -1))
                     return [(0.4, low), (0.9, up), (0.3, up), (1.3, low)]
                 }(), view: -75),
    ]

    // MARK: Arms

    /// Upper arms still, with the hands on the arc the forearms make. `out` is how far the hands are apart from the middle, for a bar.
    static func curl(out: Float? = nil, _ palm: (Float, Float, Float) -> V3) -> [(seconds: Float, pose: Pose)] {
        func at(_ deg: Float) -> Pose {
            pose { p in p.hands { p, s in
                let a = deg * .pi / 180
                // A bar starts in front of the thighs, with the arms straight.
                if out != nil, deg < 10 { return Limb(at: p.long(s, x: out!, z: 0.135), bend: V3(0.1 * s, -0.5, -1), palm: palm(deg, a, s)) }
                let elbow = p.shoulder(s) + V3(0.045 * s, -Body.upperArm * 0.985, 0.02)
                var hand = elbow + V3(0.05 * s, -cos(a), sin(a)) * (Body.forearm + Body.grip) * 0.985
                if let out { hand.x = out * s }
                // Pointed at the very spot, or a hand near the shoulder would push the elbow back.
                return Limb(at: hand, bend: deg < 20 ? V3(0.1 * s, -0.5, -1) : simd_normalize(elbow - (p.shoulder(s) + hand) / 2), palm: palm(deg, a, s))
            } }
        }
        let up = [30, 52, 73, 95, 117].map { (Float(0.17), at($0)) }, down = [117, 95, 73, 52, 30].map { (Float(0.25), at($0)) }
        return [(0.5, at(8))] + up + [(0.17, at(138)), (0.3, at(138))] + down + [(0.25, at(8))]
    }
    static let curlThrough = Set(1...5).union(8...12)

    static let arms: [Movement] = [
        Movement(id: "biceps-curl", name: "Dumbbell biceps curl", aliases: ["Biceps curl", "Bicep curl", "Dumbbell curl", "Dumbbell bicep curl"], primary: [.biceps], secondary: [.forearms],
                 steps: ["Elbows pinned to your sides.", "Curl up without letting your elbows drift.", "Lower slowly all the way."],
                 props: [.dumbbells(axis: V3(1, 0, 0))], keys: curl { deg, a, s in
                     // The palms face in at the bottom, clear of the legs, and turn up on the way.
                     let up = simd_smoothstep(8, 100, deg)
                     return V3(-s * (1 - up), sin(a) * up, cos(a) * up)
                 }, view: 45, through: curlThrough),
        Movement(id: "triceps-pushdown", name: "Triceps pushdown", aliases: ["Cable triceps pushdown", "Tricep pushdown", "Cable pushdown"], primary: [.triceps], secondary: [],
                 steps: ["Elbows by your ribs, slight lean.", "Push down until your arms are straight.", "Let it up to chest height, elbows still."],
                 props: [.cable(Cable(from: V3(0, 2.05, 0.42))), .barbell(plates: false)], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in p.pitch = 9; p.pelvis.z = -0.05; p.hands { p, s in
                             if deg == 0 { return Limb(at: p.long(s, x: 0.21, z: 0.115), bend: V3(0.1 * s, -0.5, -1)) }
                             let a = deg * .pi / 180
                             let elbow = p.shoulder(s) + V3(0.03 * s, -Body.upperArm * 0.975, 0.05)
                             return Limb(at: elbow + V3((0.21 - elbow.x * s) / (Body.forearm + Body.grip) / 0.98 * s, -cos(a), sin(a)) * (Body.forearm + Body.grip) * 0.98, bend: V3(0.1 * s, -0.5, -1))
                         } }
                     }
                     return [(0.5, at(112)), (0.25, at(84)), (0.25, at(56)), (0.25, at(28)), (0.2, at(0)), (0.4, at(0)), (0.3, at(28)), (0.35, at(56)), (0.35, at(84)), (0.35, at(112))]
                 }(), view: 60, through: [1, 2, 3, 6, 7, 8]),
    ]

    // MARK: Floor and core

    static func breathing(_ p: Pose) -> [(seconds: Float, pose: Pose)] {
        var b = p
        b.spine += 1.4
        return [(2, p), (2, b)]
    }

    /// Face down on the toes, ankles to shoulders in one line.
    private static func straighten(_ p: inout Pose, pitch: Float, foot: Float, z: Float) {
        let a = pitch * .pi / 180, ankle = V3(0, 0.155, z), line = V3(0, cos(a), sin(a))
        p.pitch = pitch
        p.pelvis = ankle + line * (Body.shin + Body.thigh + Body.hipDrop - 0.0003)
        p.feet { s in Limb(at: ankle + V3(0.08 * s, 0, 0), bend: V3(0, -1, 0.1), pitch: foot) }
    }

    private static let floor: [Movement] = [
        Movement(id: "plank", name: "Plank", aliases: ["Forearm plank", "Front plank", "Elbow plank"], primary: [.core], secondary: [.shoulders, .glutes],
                 steps: ["Elbows under your shoulders.", "Squeeze your glutes and pull your ribs down.", "One straight line. Keep breathing."],
                 props: [.mat], keys: breathing(pose { p in
                     straighten(&p, pitch: 82, foot: 66, z: -0.92); p.neck = -8
                     p.hands { p, s in Limb(at: V3(0.13 * s, 0.05, 0.70), bend: V3(0.25 * s, -1, -0.45)) }
                 }), view: 70),
        Movement(id: "side-plank", name: "Side plank", aliases: ["Forearm side plank"], primary: [.obliques], secondary: [.core, .shoulders, .glutes],
                 steps: ["Elbow right under your shoulder.", "Lift your hips until you're straight.", "Push the floor away and hold. Then switch sides."],
                 props: [.mat], keys: breathing(pose { p in
                     // On the right forearm, facing the camera.
                     p.pelvis = V3(0.0, 0.345, 0); p.roll = 69
                     p.footR = Limb(at: V3(0.84, 0.095, 0.0), bend: V3(0, 0, 1), pitch: 20)
                     p.footL = Limb(at: V3(0.835, 0.165, 0.0), bend: V3(0, 0, 1), pitch: 20)
                     p.handR = Limb(at: V3(-0.40, 0.058, 0.30), bend: V3(0, -0.8, -0.6))
                     p.handL = Limb(at: V3(0.02, 0.46, 0.06), bend: V3(0.4, 1, 0))
                 }), view: 12),
        Movement(id: "dead-bug", name: "Dead bug", aliases: ["Deadbug"], primary: [.core], secondary: [.hipFlexors],
                 steps: ["Arms up, knees over your hips, low back pressed down.", "Reach the opposite arm and leg away.", "Only go as far as your back stays flat."],
                 props: [.mat], keys: {
                     let start = pose { p in
                         p.pelvis = V3(0, 0.115, 0.1); p.pitch = -90; p.neck = -8
                         p.feet { s in Limb(at: V3(0.1 * s, 0.50, 0.56), bend: V3(0, 1, -0.2), pitch: -10) }
                         p.hands { p, s in Limb(at: p.long(s, V3(0, 1, 0)), bend: V3(1 * s, 0, 0.3)) }
                     }
                     var out = start
                     out.footL = Limb(at: V3(0.1, 0.255, 0.977), bend: V3(0, 1, 0), pitch: -60)
                     out.handR = Limb(at: start.long(-1, V3(0, 0.13, -0.585)), bend: V3(-1, 0.3, 0))
                     return [(0.5, start), (1.2, out), (0.3, out), (1.0, start), (0.3, start), (1.2, out.mirrored), (0.3, out.mirrored), (1.0, start)]
                 }(), view: 70),
        Movement(id: "bird-dog", name: "Bird dog", aliases: ["Bird-dog"], primary: [.core, .lowerBack], secondary: [.glutes, .shoulders],
                 steps: ["Hands under shoulders, knees under hips.", "Reach one arm and the opposite leg long.", "Hips level, like there's a drink on your back."],
                 props: [.mat], keys: {
                     var out = allFours
                     out.handL = Limb(at: allFours.long(1, V3(0.02, 0.06, 0.595)), bend: V3(0.6, -1, 0), aim: V3(0.02, 0.06, 0.595))
                     out.footR = Limb(at: allFours.pelvisFrame.point(V3(-Body.hipWidth, -Body.hipDrop, 0)) + simd_normalize(V3(0, 0.05, -1)) * 0.849, bend: V3(0, -1, 0.1), pitch: 82)
                     // The hand comes up off the mat before it goes forward.
                     var lift = Pose.mix(allFours, out, 0.04)
                     lift.handL = allFours.handL; lift.handL.at.y += 0.012
                     return [(0.5, allFours), (0.3, lift), (0.9, out), (0.8, out), (0.8, lift), (0.2, allFours), (0.3, allFours), (0.3, lift.mirrored), (0.9, out.mirrored), (0.8, out.mirrored), (0.8, lift.mirrored), (0.2, allFours)]
                 }(), view: 65, through: [1, 4, 7, 10]),
        Movement(id: "leg-raise", name: "Lying leg raise", aliases: ["Leg raise", "Lying leg raises", "Leg raises"], primary: [.core], secondary: [.hipFlexors],
                 steps: ["Lie flat, hands by your hips.", "Lift straight legs until they point up.", "Lower slowly and stop before your back arches."],
                 props: [.mat], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.115, 0); p.pitch = -90; p.neck = -8
                             let a = deg * .pi / 180
                             p.feet { s in Limb(at: V3(0.06 * s, 0.115 + sin(a) * 0.848, 0.04 + cos(a) * 0.848), bend: V3(0, cos(a), -sin(a)), pitch: -90 - deg + 130) }
                             p.hands { p, s in Limb(at: V3(0.26 * s, 0.045, 0.211), bend: V3(1 * s, -0.12, 0)) }
                         }
                     }
                     return [(0.5, at(6)), (1.4, at(84)), (0.2, at(84)), (1.8, at(6))]
                 }(), view: 75),
        Movement(id: "crunch", name: "Crunch", aliases: ["Bodyweight crunch", "Crunches"], primary: [.core], secondary: [],
                 steps: ["Knees bent, fingertips by your temples.", "Curl your shoulder blades off the floor.", "Exhale at the top. Don't pull your neck."],
                 props: [.mat], keys: {
                     func at(_ curl: Float) -> Pose {
                         pose { p in
                             // The hips roll back as the upper back rounds, so the lower back stays down.
                             p.pelvis = V3(0, 0.115, 0); p.pitch = -90 - curl * 0.33; p.spine = curl; p.neck = curl * 0.45
                             p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, 0.44), bend: V3(0.02 * s, 1, 0.2)) }
                             let f = p.chestFrame
                             p.hands { p, s in Limb(at: f.point(V3(0.13 * s, 0.44, 0.06)), bend: f.rotation.act(V3(1 * s, 0.1, 0.25))) }
                         }
                     }
                     return [(0.5, at(2)), (0.9, at(46)), (0.4, at(46)), (1.2, at(2))]
                 }(), view: 70),
        Movement(id: "mountain-climber", name: "Mountain climber", aliases: ["Mountain climbers"], primary: [.core, .hipFlexors], secondary: [.shoulders, .quads],
                 steps: ["Start in the top of a push-up.", "Drive one knee toward your chest.", "Switch quickly and keep your hips low."],
                 props: [.mat], keys: {
                     func at(_ y: Float, _ left: Limb, _ right: Limb) -> Pose {
                         pose { p in
                             // The arms stay straight over the hands, whatever the hips do.
                             p.pelvis = V3(0, y, -0.02); p.neck = -10
                             var low: Float = 40, high: Float = 110
                             for _ in 0..<24 { p.pitch = (low + high) / 2; if p.shoulder(1).y > 0.5885 { low = p.pitch } else { high = p.pitch } }
                             p.pelvis.z += 0.42 - p.shoulder(1).z
                             p.hands { _, s in Limb(at: V3(0.18 * s, 0.035, 0.49), bend: V3(0.6 * s, 0, -1), aim: V3(0, -0.12, 1)) }
                             p.footL = left; p.footR = right
                         }
                     }
                     let a = at(0.5, Limb(at: V3(0.09, 0.15, -0.79), bend: V3(0, -1, 0.1), pitch: 64), Limb(at: V3(-0.09, 0.2, -0.02), bend: V3(-0.1, 0.1, 1), pitch: 42))
                     // Both feet are in the air as they pass, with the knees under the hips.
                     let mid = at(0.575, Limb(at: V3(0.09, 0.225, -0.42), bend: V3(0.05, -0.7, 0.7), pitch: 60), Limb(at: V3(-0.09, 0.225, -0.42), bend: V3(-0.05, -0.7, 0.7), pitch: 60))
                     return [(0.2, a), (0.2, mid), (0.2, a.mirrored), (0.2, mid)]
                 }(), view: 65, through: [1, 3], airborne: [0, 1, 2, 3]),
    ]

    private static let allFours = allFours(spine: 0, neck: -8)
    /// Hands and knees, tops of the feet on the mat. The hips tip until the shoulders sit over the hands at arm's length, so the elbows stay straight whatever the back does.
    private static func allFours(spine: Float, neck: Float) -> Pose {
        let knee = V3(0.092, 0.055, -0.282), palm: Float = 0.21
        var p = pose { p in
            p.pelvis = V3(0, 0.545, -0.3); p.spine = spine; p.neck = neck
            p.feet { s in Limb(at: V3(knee.x * s, 0.055, knee.z - 0.4185), bend: V3(0, -1, 0.35), pitch: 166) }
            p.hands { _, s in Limb(at: V3(0.18 * s, 0.035, palm), bend: V3(0.6 * s, 0, -1), aim: V3(0, -0.1, 1)) }
        }
        // Neither the hands nor the knees move, so the hips do.
        for _ in 0..<12 {
            var low: Float = 10, high: Float = 130
            for _ in 0..<24 { p.pitch = (low + high) / 2; if p.shoulder(1).y > 0.589 { low = p.pitch } else { high = p.pitch } }
            p.pelvis.z += palm - 0.08 - p.shoulder(1).z
            let hip = p.hip(1), back = hip.z - knee.z
            p.pelvis.y += knee.y + (0.429 * 0.429 - back * back).squareRoot() - hip.y
        }
        return p
    }

    // MARK: Warm-ups and stretches

    private static let mobility: [Movement] = [
        Movement(id: "cat-cow", name: "Cat-cow", aliases: ["Cat cow", "Cat cow stretch"], primary: [.lowerBack], secondary: [.core, .upperBack],
                 steps: ["On all fours, move with your breath.", "Breathe out and round your whole back up.", "Breathe in and let your belly drop, chest forward."],
                 props: [.mat], keys: {
                     let cat = allFours(spine: 62, neck: 32), cow = allFours(spine: -28, neck: -34)
                     return [(2.0, cat), (0.4, cat), (2.0, cow), (0.4, cow)]
                 }(), view: 80),
        Movement(id: "childs-pose", name: "Child's pose", aliases: ["Childs pose"], primary: [.lats, .lowerBack], secondary: [.glutes],
                 steps: ["Sit your hips back onto your heels.", "Reach your arms long and let your chest sink.", "Slow breaths into your back."],
                 props: [.mat], keys: breathing(pose { p in
                     p.pelvis = V3(0, 0.238, -0.461); p.pitch = 47; p.spine = 68; p.neck = -26
                     p.feet { s in Limb(at: V3(0.1 * s, 0.046, -0.5), bend: V3(0.35 * s, -0.25, 1), pitch: 166) }
                     p.hands { p, s in Limb(at: V3(0.17 * s, 0.035, 0.565), bend: V3(1 * s, 0.5, 0), aim: V3(0, -0.05, 1)) }
                 }), view: 70),
        Movement(id: "hip-flexor-stretch", name: "Half-kneeling hip flexor stretch", aliases: ["Hip flexor stretch", "Kneeling hip flexor stretch"], primary: [.hipFlexors], secondary: [.quads],
                 steps: ["One knee down, other foot in front.", "Tuck your tailbone and squeeze that glute.", "Ease forward until you feel the front of your hip."],
                 props: [.mat], keys: {
                     func at(_ z: Float, _ y: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = -5
                             p.footL = Limb(at: V3(0.1, Body.ankle, 0.42), bend: V3(0.05, 0.4, 1))
                             p.footR = Limb(at: V3(-0.1, 0.055, -0.49), bend: V3(0, -0.8, 1), pitch: 166)
                             p.hands { p, s in Limb(at: p.pelvisFrame.point(V3(0.165 * s, 0.07, 0.07)), bend: V3(1 * s, 0, -0.6)) }
                         }
                     }
                     return [(1.5, at(-0.05, 0.525)), (1.6, at(0.10, 0.49)), (2.2, at(0.10, 0.49)), (0.8, at(-0.05, 0.525))]
                 }(), view: 70),
        Movement(id: "arm-circles", name: "Arm circles", aliases: ["Arm circle"], primary: [.shoulders], secondary: [.upperBack],
                 steps: ["Stand tall, arms out wide.", "Draw circles that get bigger.", "Swap direction halfway."],
                 props: [], keys: (0..<8).map { i in
                     let a = Float(i) / 8 * 2 * .pi
                     return (0.2, pose { p in p.hands { p, s in Limb(at: p.long(s, V3(1 * s, 0.34 * sin(a), 0.34 * cos(a))), bend: V3(0, -0.5, -1)) } })
                 }, view: 30),
        Movement(id: "standing-forward-fold", name: "Standing forward fold", aliases: ["Forward fold", "Standing hamstring stretch", "Toe touch"], primary: [.hamstrings], secondary: [.lowerBack, .calves],
                 steps: ["Soft knees, fold from your hips.", "Let your head and arms hang heavy.", "Breathe out and sink a little further."],
                 props: [], keys: {
                     func at(_ pitch: Float, _ spine: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.90, -0.13); p.pitch = pitch; p.spine = spine; p.neck = 12
                             p.hands { p, s in Limb(at: p.long(s, V3(0, -0.60, 0.02)), bend: V3(0.6 * s, 0, -1)) }
                         }
                     }
                     return [(2.0, at(94, 26)), (2.0, at(100, 34))]
                 }(), view: 70),
    ]

    private static let conditioning: [Movement] = [
        Movement(id: "jumping-jack", name: "Jumping jack", aliases: ["Jumping jacks", "Star jump"], primary: [.calves, .shoulders], secondary: [.quads, .core],
                 steps: ["Hop your feet wide as your arms go up.", "Land soft on the balls of your feet.", "Hop back together and keep the rhythm."],
                 props: [], keys: {
                     func at(_ y: Float, _ foot: Float, _ deg: Float, _ lift: Float) -> Pose {
                         pose { p in
                             p.pelvis.y = y
                             p.feet { s in Limb(at: V3(foot * s, Body.ankle + lift, 0), bend: V3(0.15 * s, 0, 1), pitch: lift * 260, yaw: 8) }
                             p.hands { p, s in
                                 let a = deg * .pi / 180
                                 return Limb(at: p.long(s, V3(sin(a) * s, -cos(a), 0.05)), bend: V3(0.2 * s, -0.2, -1))
                             }
                         }
                     }
                     return [(0.22, at(0.958, 0.1, 12, 0)), (0.22, at(1.03, 0.22, 85, 0.075)), (0.22, at(0.918, 0.36, 158, 0)), (0.24, at(1.03, 0.22, 85, 0.075))]
                 }(), view: 15, through: [1, 3], airborne: [0, 1, 2, 3]),
    ]
}

extension Pose {
    mutating func setHand(_ side: Float, at: V3, bend: V3) {
        if side > 0 { handL = Limb(at: at, bend: bend) } else { handR = Limb(at: at, bend: bend) }
    }
    mutating func hands(_ make: (Pose, Float) -> Limb) { let l = make(self, 1), r = make(self, -1); handL = l; handR = r }
    mutating func feet(_ make: (Float) -> Limb) { let l = make(1), r = make(-1); footL = l; footR = r }

    var mirrored: Pose {
        func m(_ v: V3) -> V3 { V3(-v.x, v.y, v.z) }
        func m(_ l: Limb) -> Limb { Limb(at: m(l.at), bend: m(l.bend), aim: l.aim.map { m($0) }, pitch: l.pitch, yaw: l.yaw, palm: l.palm.map { m($0) }, turn: -l.turn) }
        var p = self
        p.pelvis = m(pelvis); p.roll = -roll; p.yaw = -yaw; p.twist = -twist
        p.handL = m(handR); p.handR = m(handL); p.footL = m(footR); p.footR = m(footL)
        return p
    }
}
