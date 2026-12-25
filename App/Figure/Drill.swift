import Foundation
import simd

/// An exercise the coach drew itself: the steps, and the animation as poses the app's figure can play.
/// Lengths are metres and angles degrees, as in `Pose`. In every x, positive is away from the middle of the body on either side.
struct Drill: Codable, Equatable {
    struct Hand: Codable, Equatable {
        enum From: String, Codable, CaseIterable { case floor, shoulder, chest, hips }
        /// Where `at` is measured from. Chest and hips turn with the body; the other two don't.
        var from: From?
        var at: [Float]
        var elbow: [Float]
        var fingers: [Float]?
    }
    struct Foot: Codable, Equatable {
        /// The ankle.
        var at: [Float]
        var knee: [Float]?
        var toesDown: Float?
        var toesOut: Float?
        enum CodingKeys: String, CodingKey { case at, knee, toesDown = "toes_down", toesOut = "toes_out" }
    }
    /// Anything left out stays as it was in the key before.
    struct Key: Codable, Equatable {
        var seconds: Float
        /// Moves on without stopping, for curves.
        var through: Bool?
        /// Nothing is touching the ground on purpose.
        var airborne: Bool?
        var hips: [Float]?
        var lean: Float?, side: Float?, turn: Float?, spine: Float?, twist: Float?, neck: Float?
        var hands: Hand?, leftHand: Hand?, rightHand: Hand?
        var feet: Foot?, leftFoot: Foot?, rightFoot: Foot?
        enum CodingKeys: String, CodingKey {
            case seconds, through, airborne, hips, lean, side, turn, spine, twist, neck, hands, leftHand = "left_hand", rightHand = "right_hand", feet, leftFoot = "left_foot", rightFoot = "right_foot"
        }
    }
    struct Gear: Codable, Equatable {
        enum Kind: String, Codable, CaseIterable { case landmine, barbell, shortBar = "short_bar", barbellOnBack = "barbell_on_back", barbellOnHips = "barbell_on_hips", dumbbells, dumbbell, kettlebell, goblet, ball, pullUpBar = "pull_up_bar", cable, wall, box, bench, mat }
        var type: Kind
        /// Which way a dumbbell's handle runs.
        var axis: [Float]?
        /// Where it is: the middle of a box or bench on the floor, where a cable comes from, or a bar's place.
        var at: [Float]?
        /// Width, height and depth of a box or bench.
        var size: [Float]?
        /// Which hand holds a single dumbbell. Right unless it says left.
        var hand: String?
    }

    var name: String
    var steps: [String]
    var primary: [String] = []
    var secondary: [String] = []
    /// Nil until there's an animation that passed.
    var keys: [Key]?
    var gear: [Gear]?
    var view: Float?
    /// What rests on the floor or gear the whole time, and what's held clear of it. Older ones don't say.
    var touching: [String]?, clear: [String]?
    /// Changes when it's made again, so nothing keeps showing the old one.
    var version = 1
    /// How many times it was tried and given up on, and why the last time.
    var failures: Int?
    var failedOffline: Bool?

    static func key(_ name: String) -> String {
        name.lowercased().replacingOccurrences(of: "-", with: " ").split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
    var id: String { "made-\(Self.key(name))-\(version)" }

    /// What the figure plays. Nil when there's no animation or a number is missing.
    var movement: Movement? {
        guard let keys, !keys.isEmpty, let poses = try? Self.poses(keys) else { return nil }
        return Movement(id: id, name: name, aliases: [], primary: primary.compactMap(Muscle.init), secondary: secondary.compactMap(Muscle.init), steps: steps,
                        props: (gear ?? []).compactMap(\.prop), keys: zip(keys, poses).map { (max($0.seconds, 0.05), $1) }, view: view ?? 60,
                        through: Set(keys.indices.filter { keys[$0].through == true }), airborne: Set(keys.indices.filter { keys[$0].airborne == true }))
    }

    // MARK: Reading the poses

    struct Problem: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

    private static func v(_ a: [Float], _ what: String) throws -> V3 {
        guard a.count == 3, a.allSatisfy({ $0.isFinite && abs($0) < 6 }) else { throw Problem("\(what) needs three numbers [x, y, z], in metres.") }
        return V3(a[0], a[1], a[2])
    }

    static func poses(_ keys: [Key]) throws -> [Pose] {
        var left: Hand?, right: Hand?, p = Pose()
        for s: Float in [1, -1] { p.setHand(s, at: p.shoulder(s) + V3(0.07 * s, -0.608, 0.05), bend: V3(0.3 * s, 0, -1)) }
        return try keys.enumerated().map { i, k in
            let n = "Key \(i + 1)"
            if let h = k.hips { p.pelvis = try v(h, "\(n) hips") }
            p.pitch = k.lean ?? p.pitch; p.roll = k.side ?? p.roll; p.yaw = k.turn ?? p.yaw
            p.spine = k.spine ?? p.spine; p.twist = k.twist ?? p.twist; p.neck = k.neck ?? p.neck
            guard [p.pitch, p.roll, p.yaw, p.spine, p.twist, p.neck, k.seconds].allSatisfy({ $0.isFinite && abs($0) < 721 }) else { throw Problem("\(n) has an angle that makes no sense.") }
            for (s, f) in [(Float(1), k.leftFoot ?? k.feet), (-1, k.rightFoot ?? k.feet)] {
                guard let f else { continue }
                let was = s > 0 ? p.footL : p.footR
                let limb = Limb(at: try v(f.at, "\(n) foot") * V3(s, 1, 1), bend: try f.knee.map { try v($0, "\(n) knee") * V3(s, 1, 1) } ?? was.bend, pitch: f.toesDown ?? was.pitch, yaw: f.toesOut ?? was.yaw)
                if s > 0 { p.footL = limb } else { p.footR = limb }
            }
            left = k.leftHand ?? k.hands ?? left; right = k.rightHand ?? k.hands ?? right
            for (s, h) in [(Float(1), left), (-1, right)] {
                guard let h else { continue }
                let m = V3(s, 1, 1), at = try v(h.at, "\(n) hand") * m, elbow = try v(h.elbow, "\(n) elbow") * m, fingers = try h.fingers.map { try v($0, "\(n) fingers") * m }
                guard simd_length(elbow) > 0.01, fingers.map({ simd_length($0) > 0.01 }) ?? true else { throw Problem("\(n) needs a direction for elbow and fingers, not zeros.") }
                func set(_ point: V3, _ turn: (V3) -> V3) {
                    let l = Limb(at: point, bend: turn(elbow), aim: fingers.map(turn))
                    if s > 0 { p.handL = l } else { p.handR = l }
                }
                switch h.from ?? .floor {
                case .floor: set(at) { $0 }
                case .shoulder: set(p.shoulder(s) + at) { $0 }
                case .chest: let f = p.chestFrame; set(f.point(at)) { f.rotation.act($0) }
                case .hips: let f = p.pelvisFrame; set(f.point(at)) { f.rotation.act($0) }
                }
            }
            return p
        }
    }
}

extension Drill.Gear {
    private func vec(_ a: [Float]?, _ or: V3) -> V3 { a.flatMap { $0.count == 3 && $0.allSatisfy(\.isFinite) ? V3($0[0], $0[1], $0[2]) : nil } ?? or }

    var prop: Prop? {
        switch type {
        case .barbell: .barbell(plates: true)
        case .shortBar: .barbell(plates: false)
        case .barbellOnBack: .barbellOnBack
        case .barbellOnHips: .barbellOnHips
        case .dumbbells: .dumbbells(axis: vec(axis, V3(1, 0, 0)))
        case .dumbbell: .dumbbell(axis: vec(axis, V3(0, 0, 1)), left: hand == "left")
        case .kettlebell: .kettlebell
        case .goblet: .goblet
        case .ball: .ball
        case .pullUpBar: { let p = vec(at, V3(0, 2.2, 0)); return .overheadBar(y: p.y, z: p.z) }()
        case .landmine: .landmine(from: vec(at, V3(0, 0.03, 1.8)), hand: hand)
        case .cable: .cable(from: vec(at, V3(0, 2.2, 0.5)))
        case .wall: .wall(z: vec(at, V3(0, 0, -0.4)).z)
        case .box, .bench: { let c = vec(at, .zero), s = vec(size, V3(0.6, 0.45, 0.4)); return .box(at: V3(c.x, 0, c.z), size: simd_clamp(s, V3(repeating: 0.03), V3(repeating: 2.5)), pad: type == .bench) }()
        case .mat: .mat
        }
    }
}

// MARK: - The app's own exercises written the same way, as examples

extension Drill {
    init(_ m: Movement) {
        func r(_ x: Float) -> Float { (x * 1000).rounded() / 1000 }
        func a(_ v: V3, _ s: Float) -> [Float] { [r(v.x * s), r(v.y), r(v.z)] }
        func hand(_ l: Limb, _ s: Float) -> Hand { Hand(from: .floor, at: a(l.at, s), elbow: a(l.bend, s), fingers: l.aim.map { a($0, s) }) }
        func foot(_ l: Limb, _ s: Float) -> Foot { Foot(at: a(l.at, s), knee: a(l.bend, s), toesDown: r(l.pitch), toesOut: r(l.yaw)) }
        name = m.name; steps = m.steps; primary = m.primary.map(\.rawValue); secondary = m.secondary.map(\.rawValue); view = m.view
        gear = m.props.compactMap { p in
            switch p {
            case .barbell(let plates): Gear(type: plates ? .barbell : .shortBar)
            case .barbellOnBack: Gear(type: .barbellOnBack)
            case .barbellOnHips: Gear(type: .barbellOnHips)
            case .dumbbells(let x): Gear(type: .dumbbells, axis: a(x, 1))
            case .dumbbell(let x, let left): Gear(type: .dumbbell, axis: a(x, 1), hand: left ? "left" : "right")
            case .kettlebell: Gear(type: .kettlebell)
            case .goblet: Gear(type: .goblet)
            case .ball: Gear(type: .ball)
            case .bench(let from, let to, let top): Gear(type: .bench, at: [0, 0, r((from + to) / 2)], size: [0.29, top, r(to - from)])
            case .benchAcross(let z, let top): Gear(type: .bench, at: [0, 0, z], size: [0.95, top, 0.29])
            case .step(let z, let h): Gear(type: .box, at: [0, 0, r(z + 0.1)], size: [0.6, h, 0.24])
            case .box(let at, let size, let pad): Gear(type: pad ? .bench : .box, at: a(at, 1), size: a(size, 1))
            case .overheadBar(let y, let z): Gear(type: .pullUpBar, at: [0, y, z])
            case .landmine(let from, let hand): Gear(type: .landmine, at: a(from, 1), hand: hand)
            case .cable(let from): Gear(type: .cable, at: a(from, 1))
            case .wall(let z): Gear(type: .wall, at: [0, 0, z])
            case .mat: Gear(type: .mat)
            case .incline, .footplate: nil
            }
        }
        keys = m.keys.map { k in
            let p = k.pose
            func same<T: Equatable>(_ x: T, _ y: T) -> T? { x == y ? x : nil }
            let h = same(hand(p.handL, 1), hand(p.handR, -1)), f = same(foot(p.footL, 1), foot(p.footR, -1))
            return Key(seconds: r(k.seconds), hips: a(p.pelvis, 1), lean: r(p.pitch), side: p.roll == 0 ? nil : r(p.roll), turn: p.yaw == 0 ? nil : r(p.yaw), spine: r(p.spine), twist: p.twist == 0 ? nil : r(p.twist), neck: r(p.neck),
                       hands: h, leftHand: h == nil ? hand(p.handL, 1) : nil, rightHand: h == nil ? hand(p.handR, -1) : nil,
                       feet: f, leftFoot: f == nil ? foot(p.footL, 1) : nil, rightFoot: f == nil ? foot(p.footR, -1) : nil)
        }
    }
}
