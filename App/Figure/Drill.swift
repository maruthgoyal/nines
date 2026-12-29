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
        /// Which way the palm faces. Without it, that follows from the gear.
        var palm: [Float]?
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
    /// A part of the body, a point in the room, or a point measured from a part.
    struct Place: Codable, Equatable { var on: String?, at: [Float]? }
    struct Gear: Codable, Equatable {
        enum Kind: String, Codable, CaseIterable { case landmine, barbell, shortBar = "short_bar", inclineBench = "incline_bench", barbellOnBack = "barbell_on_back", barbellOnHips = "barbell_on_hips", dumbbells, dumbbell, kettlebell, goblet, ball, pullUpBar = "pull_up_bar", cable, wall, box, bench, mat, chair, band, rod, disc, sphere, block, ring, water }
        var type: Kind
        /// Which way a dumbbell's handle runs.
        var axis: [Float]?
        /// Where it is: the middle of a box or bench on the floor, where a cable comes from, or a bar's place.
        var at: [Float]?
        /// Width, height and depth of a box or bench.
        var size: [Float]?
        /// Which hand holds a single dumbbell. Right unless it says left.
        var hand: String?
        /// Where a band or rod runs, or the one place where a disc, sphere or block is.
        var path: [Place]?
        /// A band that goes all the way around.
        var loop: Bool?
        /// Which way a chair or block is turned: 0 faces +z, 90 the figure's left.
        var turn: Float?
        var radius: Float?
        var arms: Bool?
        /// Degrees a block or the back of an incline bench is tipped up from flat.
        var slope: Float?
        /// What's on the end of a cable.
        var end: String?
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
    /// The strictness of the checks it passed, or was made again for. Older ones don't say.
    var checked: Int?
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

    /// Hands are placed for shoulders that stay down. Where one hangs from a bar or holds a weight up with a straight arm, a rising shoulder would bend the elbow, so there they stay.
    static func poses(_ keys: [Key]) throws -> [Pose] {
        let up = try poses(keys, rises: true)
        func elbow(_ p: Pose, _ ids: [Bone]) -> Float { let s = p.solve(), e = s[ids[1]].origin; return simd_dot(simd_normalize(s[ids[0]].origin - e), simd_normalize(s[ids[2]].origin - e)) }
        let still = up.map { var p = $0; p.rises = false; return p }
        // A hand that only a risen shoulder gets to was placed for one.
        func short(_ p: Pose, _ s: Float, _ h: Limb) -> Bool { simd_distance(p.shoulder(s), h.at - (h.aim.map { simd_normalize($0) * Body.grip } ?? .zero)) > Body.arm + 0.006 - (h.aim == nil ? 0 : Body.grip) }
        guard !still.contains(where: { short($0, 1, $0.handL) || short($0, -1, $0.handR) }) else { return up }
        let bends = zip(up, still).contains { p, still in
            // Straight without it, and no longer with it.
            return [[Bone.upperArmL, .forearmL, .handL], [.upperArmR, .forearmR, .handR]].contains { elbow(still, $0) < -0.955 && elbow(p, $0) > -0.93 }
        }
        return bends ? try poses(keys, rises: false) : up
    }

    private static func poses(_ keys: [Key], rises: Bool) throws -> [Pose] {
        var left: Hand?, right: Hand?, p = Pose()
        p.rises = rises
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
                let m = V3(s, 1, 1), at = try v(h.at, "\(n) hand") * m, elbow = try v(h.elbow, "\(n) elbow") * m, fingers = try h.fingers.map { try v($0, "\(n) fingers") * m }, palm = try h.palm.map { try v($0, "\(n) palm") * m }
                guard simd_length(elbow) > 0.01, fingers.map({ simd_length($0) > 0.01 }) ?? true, palm.map({ simd_length($0) > 0.01 }) ?? true else { throw Problem("\(n) needs a direction for elbow, fingers and palm, not zeros.") }
                func set(_ point: V3, _ turn: (V3) -> V3) {
                    let l = Limb(at: point, bend: turn(elbow), aim: fingers.map(turn), palm: palm.map(turn))
                    if s > 0 { p.handL = l } else { p.handR = l }
                }
                switch h.from ?? .floor {
                case .floor: set(at) { $0 }
                case .shoulder: set(p.shoulder(s, reaching: at) + at) { $0 }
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

    /// Zeros point nowhere, so then it's the usual way.
    private func way(_ a: [Float]?, _ or: V3) -> V3 { let v = vec(a, or); return simd_length(v) > 0.01 ? v : or }

    private var angle: Float { turn.flatMap { $0.isFinite ? $0 : nil } ?? 0 }
    private func tip(_ or: Float) -> Float { simd_clamp(slope.flatMap { $0.isFinite ? $0 : nil } ?? or, -90, 90) }
    private func thick(_ or: Float, _ most: Float) -> Float { simd_clamp(radius.flatMap { $0.isFinite ? $0 : nil } ?? or, 0.004, most) }
    private var spots: [Spot] { (path ?? []).compactMap { p in
        let part = p.on.flatMap(Spot.Part.init)
        guard part != nil || (p.on == nil && p.at != nil) else { return nil }
        return Spot(part: part, at: vec(p.at, .zero))
    } }

    /// What's missing or can't be read, in words the coach can act on.
    var problem: String? {
        if [.dumbbell, .dumbbells, .disc, .ring].contains(type), let axis, axis.count != 3 || simd_length(vec(axis, .zero)) < 0.01 { return "axis of the \(type.rawValue) needs a direction such as [0, 0, 1], not zeros." }
        let least = [.band: 2, .rod: 2, .disc: 1, .sphere: 1, .block: 1, .ring: 1][type] ?? 0
        if spots.count != (path ?? []).count { return "A place in the \(type.rawValue)'s path needs on, a part of the body, or at, three numbers." }
        if spots.count < least || (least > 0 && type != .band && spots.count > (type == .sphere ? 2 : least)) { return "A \(type.rawValue) needs \(type == .band ? "at least 2" : "\(least)") place\(least == 1 ? "" : "s") in path." }
        if type == .cable {
            if let end, Cable.End(rawValue: end) == nil { return "A cable's end is rope, handle, close_handle or cuff." }
            if spots.count > 1 { return "A cable runs to one place. Give each cable gear of its own." }
            if end == "handle", hand == nil, spots.first?.part != .leftHand, spots.first?.part != .rightHand { return "Say which hand holds the cable's handle: hand left or right. Two handles are two cables." }
            if end == "cuff", ![.leftAnkle, .rightAnkle].contains(spots.first?.part) { return "A cuff goes around left_ankle or right_ankle: put that in the cable's path." }
        }
        if type == .band, spots.count > 8 { return "A band's path has 8 places at most." }
        return nil
    }

    var prop: Prop? {
        switch type {
        case .barbell: .barbell(plates: true)
        case .shortBar: .barbell(plates: false)
        case .barbellOnBack: .barbellOnBack
        case .barbellOnHips: .barbellOnHips
        case .dumbbells: .dumbbells(axis: way(axis, V3(1, 0, 0)))
        case .dumbbell: .dumbbell(axis: way(axis, V3(0, 0, 1)), left: hand == "left")
        case .kettlebell: .kettlebell(left: hand.map { $0 == "left" })
        case .goblet: .goblet
        case .ball: .ball
        case .pullUpBar: { let p = vec(at, V3(0, 2.2, 0)); return .overheadBar(y: p.y, z: p.z) }()
        case .landmine: .landmine(from: vec(at, V3(0, 0.03, 1.8)), hand: hand)
        case .cable: .cable(Cable(from: vec(at, V3(0, 2.2, 0.5)), to: spots.first ?? hand.map { .on($0 == "left" ? .leftHand : .rightHand) }, end: end.flatMap(Cable.End.init)))
        case .inclineBench: { let c = vec(at, V3(0, 0.45, 0)); return .incline(hinge: V3(c.x, simd_clamp(c.y, 0.2, 0.8), c.z), angle: simd_clamp(tip(30), 0, 90)) }()
        case .wall: .wall(z: vec(at, V3(0, 0, -0.4)).z)
        case .box, .bench: { let c = vec(at, .zero), s = vec(size, V3(0.6, 0.45, 0.4)); return .box(at: V3(c.x, 0, c.z), size: simd_clamp(s, V3(repeating: 0.03), V3(repeating: 2.5)), pad: type == .bench) }()
        case .mat: .mat
        case .chair: { let c = vec(at, .zero), s = size.flatMap { $0.count == 3 && $0[1].isFinite ? $0[1] : nil } ?? 0.45; return .chair(at: V3(c.x, 0, c.z), turn: angle, seat: simd_clamp(s, 0.25, 0.7), arms: arms ?? false) }()
        case .band: spots.count < 2 ? nil : .band(Band(path: spots, loop: loop ?? false))
        case .rod: spots.count != 2 ? nil : .rod(from: spots[0], to: spots[1], radius: thick(0.0135, 0.1))
        case .disc: spots.first.map { .disc(at: $0, axis: way(axis, V3(1, 0, 0)), radius: thick(0.2, 1)) }
        case .sphere: spots.first.map { .sphere(at: $0, radius: thick(0.12, 0.5), to: spots.count > 1 ? spots[1] : nil) }
        case .block: spots.first.map { .block(at: $0, size: simd_clamp(vec(size, V3(0.3, 0.1, 0.3)), V3(repeating: 0.01), V3(repeating: 2.5)), turn: angle, slope: tip(0)) }
        case .ring: spots.first.map { .ring(at: $0, axis: way(axis, V3(1, 0, 0)), radius: thick(0.3, 1)) }
        case .water: .water(y: simd_clamp(vec(at, V3(0, 1, 0)).y, 0.1, 2))
        }
    }
}

// MARK: - The app's own exercises written the same way, as examples

extension Drill {
    init(_ m: Movement) {
        func r(_ x: Float) -> Float { (x * 1000).rounded() / 1000 }
        func a(_ v: V3, _ s: Float) -> [Float] { [r(v.x * s), r(v.y), r(v.z)] }
        func place(_ s: Spot) -> Place { Place(on: s.part?.rawValue, at: s.part != nil && s.at == .zero ? nil : a(s.at, 1)) }
        func hand(_ l: Limb, _ s: Float) -> Hand { Hand(from: .floor, at: a(l.at, s), elbow: a(l.bend, s), fingers: l.aim.map { a($0, s) }, palm: l.palm.map { a($0, s) }) }
        func foot(_ l: Limb, _ s: Float) -> Foot { Foot(at: a(l.at, s), knee: a(l.bend, s), toesDown: r(l.pitch), toesOut: r(l.yaw)) }
        name = m.name; steps = m.steps; primary = m.primary.map(\.rawValue); secondary = m.secondary.map(\.rawValue); view = m.view
        gear = m.props.compactMap { p in
            switch p {
            case .barbell(let plates): Gear(type: plates ? .barbell : .shortBar)
            case .barbellOnBack: Gear(type: .barbellOnBack)
            case .barbellOnHips: Gear(type: .barbellOnHips)
            case .dumbbells(let x): Gear(type: .dumbbells, axis: a(x, 1))
            case .dumbbell(let x, let left): Gear(type: .dumbbell, axis: a(x, 1), hand: left ? "left" : "right")
            case .kettlebell(let left): Gear(type: .kettlebell, hand: left.map { $0 ? "left" : "right" })
            case .goblet: Gear(type: .goblet)
            case .ball: Gear(type: .ball)
            case .bench(let from, let to, let top): Gear(type: .bench, at: [0, 0, r((from + to) / 2)], size: [0.29, top, r(to - from)])
            case .benchAcross(let z, let top): Gear(type: .bench, at: [0, 0, z], size: [0.95, top, 0.29])
            case .step(let z, let h): Gear(type: .box, at: [0, 0, r(z + 0.1)], size: [0.6, h, 0.24])
            case .box(let at, let size, let pad): Gear(type: pad ? .bench : .box, at: a(at, 1), size: a(size, 1))
            case .overheadBar(let y, let z): Gear(type: .pullUpBar, at: [0, y, z])
            case .landmine(let from, let hand): Gear(type: .landmine, at: a(from, 1), hand: hand)
            case .cable(let c):
                switch c.to?.part {
                case .leftHand, .rightHand: Gear(type: .cable, at: a(c.from, 1), hand: c.to?.part == .leftHand ? "left" : "right", end: c.end?.rawValue)
                default: Gear(type: .cable, at: a(c.from, 1), path: c.to.map { [place($0)] }, end: c.end?.rawValue)
                }
            case .wall(let z): Gear(type: .wall, at: [0, 0, z])
            case .mat: Gear(type: .mat)
            case .chair(let at, let turn, let seat, let arms): Gear(type: .chair, at: a(at, 1), size: [Prop.Chair.width, seat, Prop.Chair.depth], turn: turn == 0 ? nil : r(turn), arms: arms ? true : nil)
            case .band(let b): Gear(type: .band, path: b.path.map(place), loop: b.loop ? true : nil)
            case .rod(let from, let to, let radius): Gear(type: .rod, path: [place(from), place(to)], radius: r(radius))
            case .disc(let at, let axis, let radius): Gear(type: .disc, axis: a(axis, 1), path: [place(at)], radius: r(radius))
            case .sphere(let at, let radius, let to): Gear(type: .sphere, path: [place(at)] + (to.map { [place($0)] } ?? []), radius: r(radius))
            case .block(let at, let size, let turn, let slope): Gear(type: .block, size: a(size, 1), path: [place(at)], turn: turn == 0 ? nil : r(turn), slope: slope == 0 ? nil : r(slope))
            case .incline(let hinge, let angle): Gear(type: .inclineBench, at: a(hinge, 1), slope: r(angle))
            case .ring(let at, let axis, let radius): Gear(type: .ring, axis: a(axis, 1), path: [place(at)], radius: r(radius))
            case .water(let y): Gear(type: .water, at: [0, r(y), 0])
            // The same board, as a block.
            case .footplate(let ankle, let pitch): Gear(type: .block, size: [0.46, 0.024, 0.32], path: [place(Spot(at: ankle + Prop.turned(0, pitch).act(V3(0, -Body.ankle - 0.012, 0.05))))], slope: r(pitch))
            }
        }
        // Left out means unchanged, so a turn that comes back to zero has to say so.
        keys = m.keys.map { k in
            let p = k.pose
            func same<T: Equatable>(_ x: T, _ y: T) -> T? { x == y ? x : nil }
            let h = same(hand(p.handL, 1), hand(p.handR, -1)), f = same(foot(p.footL, 1), foot(p.footR, -1))
            return Key(seconds: r(k.seconds), hips: a(p.pelvis, 1), lean: r(p.pitch), side: m.keys.allSatisfy { $0.pose.roll == 0 } ? nil : r(p.roll), turn: m.keys.allSatisfy { $0.pose.yaw == 0 } ? nil : r(p.yaw), spine: r(p.spine), twist: m.keys.allSatisfy { $0.pose.twist == 0 } ? nil : r(p.twist), neck: r(p.neck),
                       hands: h, leftHand: h == nil ? hand(p.handL, 1) : nil, rightHand: h == nil ? hand(p.handR, -1) : nil,
                       feet: f, leftFoot: f == nil ? foot(p.footL, 1) : nil, rightFoot: f == nil ? foot(p.footR, -1) : nil)
        }
    }
}
