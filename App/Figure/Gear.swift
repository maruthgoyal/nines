import Foundation
import simd

/// A place to fasten gear: a point in the room, or a part of the body that takes it along.
struct Spot: Equatable {
    enum Part: String, CaseIterable {
        case leftHand = "left_hand", rightHand = "right_hand", leftElbow = "left_elbow", rightElbow = "right_elbow", leftFoot = "left_foot", rightFoot = "right_foot"
        case leftAnkle = "left_ankle", rightAnkle = "right_ankle", leftKnee = "left_knee", rightKnee = "right_knee", back, hips, head
        /// Halfway between the two, and the front of the chest.
        case hands, feet, chest
    }
    var part: Part?
    /// From the part, in room directions. Without a part, the point itself.
    var at: V3 = .zero

    static func room(_ x: Float, _ y: Float, _ z: Float) -> Spot { Spot(at: V3(x, y, z)) }
    static func on(_ p: Part, _ at: V3 = .zero) -> Spot { Spot(part: p, at: at) }

    func point(_ p: Pose, _ s: Skeleton) -> V3 {
        guard let part else { return at }
        switch part {
        case .leftHand: return at + p.handL.at
        case .rightHand: return at + p.handR.at
        case .back: return at + s[.chest].point(V3(0, 0.13, -0.125))
        case .hips: return at + s[.pelvis].origin
        case .head: return at + s[.head].point(V3(0, 0.1, 0))
        case .hands: return at + (p.handL.at + p.handR.at) / 2
        case .feet: return at + (s[.footL].point(V3(0, -0.042, 0.055)) + s[.footR].point(V3(0, -0.042, 0.055))) / 2
        case .chest: return at + s[.chest].point(V3(0, 0.14, 0.12))
        default: return round(p, s)!.at
        }
    }

    /// The limb there: its middle, how thick it is, and which way it runs.
    func round(_ p: Pose, _ s: Skeleton) -> (at: V3, thick: Float, way: V3)? {
        func limb(_ a: Bone, _ b: Bone, _ f: Float, _ r: Float) -> (V3, Float, V3) { (simd_mix(s[a].origin, s[b].origin, V3(repeating: f)) + at, r, simd_normalize(s[b].origin - s[a].origin)) }
        switch part {
        case .leftKnee: return limb(.thighL, .shinL, 0.82, 0.066)
        case .rightKnee: return limb(.thighR, .shinR, 0.82, 0.066)
        case .leftAnkle: return limb(.shinL, .footL, 0.86, 0.046)
        case .rightAnkle: return limb(.shinR, .footR, 0.86, 0.046)
        case .leftElbow: return limb(.upperArmL, .forearmL, 0.86, 0.046)
        case .rightElbow: return limb(.upperArmR, .forearmR, 0.86, 0.046)
        case .leftFoot, .rightFoot: let f = s[part == .leftFoot ? .footL : .footR]; return (f.point(V3(0, -0.042, 0.055)) + at, 0.046, f.rotation.act(V3(0, 0, 1)))
        case .leftHand, .rightHand: let l = part == .leftHand; return ((l ? p.handL.at : p.handR.at) + at, 0.036, simd_normalize(s[l ? .handL : .handR].origin - s[l ? .forearmL : .forearmR].origin))
        default: return nil
        }
    }

    /// 1 on the left, -1 on the right.
    var side: Float? { part.flatMap { $0.rawValue.hasPrefix("left") ? 1 : $0.rawValue.hasPrefix("right") ? -1 : nil } }
}

/// A resistance band, strap or towel: pulled straight from one place to the next, or a loop around limbs.
struct Band: Equatable {
    var path: [Spot]
    var loop = false

    /// Where it runs, always in the same number of points. `across` is the way a flat loop is wide.
    func run(_ p: Pose, _ s: Skeleton) -> (points: [V3], across: V3?) {
        if loop, path.count == 2, let r = around(p, s) { return r }
        var out: [V3] = []
        for (i, spot) in path.enumerated() {
            let near = out.last, next = i + 1 < path.count ? path[i + 1].point(p, s) : nil
            switch spot.part {
            case .leftFoot, .rightFoot:
                let f = s[spot.side! > 0 ? .footL : .footR], n = 13
                // One that ends at a foot and comes in low is looped around the front of it. One from above is stood on.
                if let other = near ?? next, path.count == 2, !loop {
                    let way = simd_normalize(other - f.origin)
                    if way.y < 0.5 {
                        let turn = f.rotation.inverse.act(way), start = atan2(turn.y, turn.x)
                        var ring = (0..<n).map { i -> V3 in let a = start + Float(i) / Float(n - 1) * 2 * .pi; return f.point(V3(cos(a) * 0.05, -0.046 + sin(a) * 0.034, 0.1)) + spot.at }
                        if near == nil { ring.reverse() }
                        out += ring
                        continue
                    }
                }
                // Under the arch, from one edge to the other.
                var edges = [Float(0.047), -0.047].map { f.point(V3($0 * spot.side!, -Body.ankle - 0.002, 0.045)) + spot.at }
                func far(_ e: [V3]) -> Float { (near.map { simd_distance($0, e[0]) } ?? 0) + (next.map { simd_distance(e[1], $0) } ?? 0) }
                if far(edges.reversed()) < far(edges) { edges.reverse() }
                out += edges
                // As many points as the loop, or a band that rises would lose a piece.
                if path.count == 2, !loop { out += Array(repeating: edges[1], count: n - 2) }
            case .back:
                // Under the arms and flat across the shoulder blades.
                let c = s[.chest], from: Float = path[..<i].last?.side ?? path[(i + 1)...].first?.side.map { -$0 } ?? 1
                out += [V3(0.172, 0.13, 0.03), V3(0.15, 0.13, -0.075), V3(0.075, 0.13, -0.122), V3(-0.075, 0.13, -0.122), V3(-0.15, 0.13, -0.075), V3(-0.172, 0.13, 0.03)].map { c.point(V3($0.x * from, $0.y, $0.z)) + spot.at }
            case .leftHand, .rightHand, .head, .hips, .hands, .feet, .chest, nil: out.append(spot.point(p, s))
            default:
                // Fastened to the side of the limb that faces the pull.
                let r = spot.round(p, s)!, to = (near ?? next ?? r.at + V3(0, 0, 1)) - r.at, pull = to - r.way * simd_dot(to, r.way)
                out.append(simd_length(pull) > 1e-3 ? r.at + simd_normalize(pull) * r.thick : r.at)
            }
        }
        if loop, let first = out.first { out.append(first) }
        return (out, nil)
    }

    /// One loop around two limbs, or around a limb and a post.
    private func around(_ p: Pose, _ s: Skeleton) -> (points: [V3], across: V3?)? {
        let r = path.map { $0.round(p, s) }
        guard let some = r.compactMap({ $0 }).first else { return nil }
        let a = r[0] ?? (path[0].point(p, s), 0.02, some.way), b = r[1] ?? (path[1].point(p, s), 0.02, some.way)
        let way = simd_normalize(a.way + (simd_dot(a.way, b.way) < 0 ? -b.way : b.way)), to = b.at - a.at, flat = to - way * simd_dot(to, way)
        guard simd_length(flat) > 1e-3 else { return nil }
        let x = simd_normalize(flat), y = simd_cross(way, x), n = 8
        var out: [V3] = []
        for (c, start) in [(a, Float(0.5)), (b, 1.5)] { for i in 0...n { let t = (start + Float(i) / Float(n)) * .pi; out.append(c.at + (x * cos(t) + y * sin(t)) * (c.thick + 0.004)) } }
        out.append(out[0])
        return (out, way)
    }

    func length(_ p: Pose) -> Float { let r = run(p, p.solve()).points; return zip(r, r.dropFirst()).reduce(0) { $0 + simd_distance($1.0, $1.1) } }
}

/// One line from a pulley to a hand, both hands or a leg, with what's on its end.
struct Cable: Equatable {
    enum End: String, CaseIterable { case rope, handle, closeHandle = "close_handle", cuff }
    var from: V3
    /// Nil is the middle of both hands.
    var to: Spot?
    /// Nil when it ends at a bar or something else that's drawn by itself.
    var end: End?

    /// From a knot to the middle of each palm along a rope.
    static let strand: Float = 0.2

    /// What to draw: the cable, the straps or strands, and what the hands close around. As many of each in every pose.
    struct Run { var line: (V3, V3), soft: [(V3, V3)] = [], hard: [(V3, V3)] = [], ends: [V3] = [] }

    func run(_ p: Pose, _ s: Skeleton) -> Run {
        let hands = [p.handL.at, p.handR.at], middle = (hands[0] + hands[1]) / 2
        func toward(_ x: V3) -> V3 { let d = from - x, l = simd_length(d); return l > 1e-3 ? d / l : V3(0, 1, 0) }
        /// The way what's held runs through this hand, at a right angle to the pull.
        func across(_ h: Bone, _ pull: V3) -> V3 {
            let z = s[h].rotation.act(V3(0, 0, 1)), flat = z - pull * simd_dot(z, pull)
            return simd_length(flat) > 0.3 ? simd_normalize(flat) : simd_normalize(simd_cross(pull, s[h].rotation.act(V3(1, 0, 0))))
        }
        switch end {
        case .rope:
            let d = toward(middle), half = simd_distance(hands[0], hands[1]) / 2, knot = middle + d * max(0.04, Self.strand * Self.strand - half * half).squareRoot()
            let ends = hands.map { h in h + simd_normalize(h - knot) * 0.055 }
            return Run(line: (from, knot), soft: ends.map { (knot, $0) }, ends: ends)
        case .closeHandle:
            let d = toward(middle), knot = middle + d * 0.14
            let grips = [Bone.handL, .handR].enumerated().map { i, b in let a = across(b, d) * 0.055; return (hands[i] - a, hands[i] + a) }
            return Run(line: (from, knot), hard: grips + grips.flatMap { [($0.0, knot), ($0.1, knot)] })
        case .handle:
            let left = to?.part != .rightHand, h = hands[left ? 0 : 1], d = toward(h), a = across(left ? .handL : .handR, d) * 0.055, knot = h + d * 0.12
            return Run(line: (from, knot), soft: [(h - a, knot), (h + a, knot)], hard: [(h - a, h + a)])
        case .cuff:
            guard let to, let r = to.round(p, s) else { return Run(line: (from, to?.point(p, s) ?? middle), hard: [(middle, middle + V3(0, 0.001, 0))]) }
            let d = toward(r.at), flat = d - r.way * simd_dot(d, r.way)
            return Run(line: (from, simd_length(flat) > 1e-3 ? r.at + simd_normalize(flat) * (r.thick + 0.008) : r.at), hard: [(r.at - r.way * 0.03, r.at + r.way * 0.03)])
        case nil: return Run(line: (from, to?.point(p, s) ?? middle))
        }
    }
}

extension Pose {
    /// A dumbbell that hangs from both hands by its upper end. Held at the chest it leans with the body, and over or behind the head it hangs straight down.
    var goblet: Frame {
        let m = (handL.at + handR.at) / 2, f = chestFrame, q = f.rotation.inverse.act(m - f.origin), free = max(simd_smoothstep(0, 0.15, q.y - Body.shoulderUp), 1 - simd_smoothstep(-0.05, 0.05, q.z))
        let up = simd_normalize(simd_mix(f.rotation.act(V3(0, 1, 0)), V3(0, 1, 0), V3(repeating: free)) + V3(0, 1e-3, 0))
        return Frame(origin: m - up * 0.03, rotation: simd_quatf(from: V3(0, 1, 0), to: up))
    }
}

extension Movement {
    /// Where the column stands that holds up a pulley this high, clear of the body and on the far side of it. A low one only has a short post.
    func column(_ c: Cable) -> V3? {
        guard c.from.y >= 1 else { return nil }
        let all = keys.map { $0.pose.solve() }, body = all.reduce(V3.zero) { $0 + $1[.pelvis].origin } / Float(all.count)
        var out = V3(c.from.x - body.x, 0, c.from.z - body.z)
        // Overhead it goes in front.
        out = simd_length(out) > 0.3 ? simd_normalize(abs(out.x) > abs(out.z) ? V3(out.x, 0, 0) : V3(0, 0, out.z)) : V3(0, 0, 1)
        let reach = all.flatMap { s in s.bones.map { simd_dot($0.origin, out) } }.max()! + 0.3, at = max(simd_dot(c.from, out) + 0.1, reach)
        return V3(c.from.x, 0, c.from.z) + out * (at - simd_dot(c.from, out))
    }
}

/// How hands turn to hold what they hold.
enum Grip {
    /// The keys with every hand turned about its forearm so that the bar, handle or rope runs through the fist.
    static func hold(_ keys: [(seconds: Float, pose: Pose)], _ props: [Prop]) -> [(seconds: Float, pose: Pose)] {
        guard props.contains(where: \.isGripped) || keys.contains(where: { $0.pose.handL.palm != nil || $0.pose.handR.palm != nil }) else { return keys }
        var out = keys, was: [Float: Float] = [:]
        for i in keys.indices {
            var p = keys[i].pose
            p.handL.turn = 0; p.handR.turn = 0
            let s = p.solve()
            for (side, bone, limb) in [(Float(1), Bone.handL, \Pose.handL), (-1, .handR, \.handR)] {
                let l = p[keyPath: limb], hand = s[bone].rotation, before = was[side]
                var turn = before ?? 0
                if let palm = l.palm {
                    let x = hand.inverse.act(simd_normalize(palm)) * -side
                    if hypot(x.x, x.z) > 0.2 { turn = near(atan2(-x.z, x.x) * 180 / .pi, before ?? 0) }
                } else if l.aim == nil, let way = props.lazy.compactMap({ $0.runs(through: side, p, first: before == nil) }).first {
                    let z = hand.inverse.act(simd_normalize(way))
                    if hypot(z.x, z.z) > 0.2 {
                        let a = atan2(z.x, z.z) * 180 / .pi, both = [a, a + 180].map { near($0, before ?? 0) }
                        // Along the shoulders the thumbs point in, as on a bar. Otherwise the hand turns the least it has to.
                        if before == nil, abs(way.x) > 0.7 * simd_length(way) { turn = near(way.x * side < 0 ? a : a + 180, 0) } else { turn = abs(both[0] - (before ?? 0)) <= abs(both[1] - (before ?? 0)) ? both[0] : both[1] }
                    }
                }
                was[side] = turn
                out[i].pose[keyPath: limb].turn = turn
            }
        }
        return out
    }
    private static func near(_ a: Float, _ b: Float) -> Float { a - ((a - b) / 360).rounded() * 360 }
}

extension Prop {
    fileprivate var isGripped: Bool {
        switch self { case .barbell, .overheadBar, .dumbbell, .dumbbells, .kettlebell: true; case .cable(let c): c.end == .rope; default: false }
    }
    /// The way this runs through that hand, or nil when it isn't in it or simply goes along with it.
    fileprivate func runs(through side: Float, _ p: Pose, first: Bool) -> V3? {
        let h = side > 0 ? p.handL.at : p.handR.at
        switch self {
        case .barbell: return V3(1, 0, 0)
        case .kettlebell(let left): return left == nil || left == (side > 0) ? V3(1, 0, 0) : nil
        case .overheadBar(let y, let z): return simd_length(V3(0, h.y - y, h.z - z)) < 0.08 ? V3(1, 0, 0) : nil
        case .dumbbells(let axis): return first ? axis : nil
        case .dumbbell(let axis, let left): return first && left == (side > 0) ? axis : nil
        case .cable(let c) where c.end == .rope: let r = c.run(p, p.solve()); return h - r.line.1
        default: return nil
        }
    }
}

/// Something solid that can be leaned on, sat on or bumped into. `low` and `high` are as it stands before it's turned.
struct Solid {
    var name: String, low: V3, high: V3
    /// Turned like this around that point.
    var turned = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), middle = V3.zero

    /// The point as the solid sees it.
    func local(_ x: V3) -> V3 { turned.real == 1 ? x : middle + turned.inverse.act(x - middle) }
    /// How high this point would be over a level one: straight out from its top, for one that slopes.
    func over(_ x: V3) -> Float { local(x).y - high.y }
}

extension Prop {
    enum Chair {
        static let width: Float = 0.44, depth: Float = 0.42, back: Float = 0.9, thick: Float = 0.035
        /// The seat, the back, and what they stand on, for a chair that faces +z. `soft` is upholstered.
        static func parts(seat: Float, arms: Bool) -> [(name: String, at: V3, size: V3, soft: Bool)] {
            let w = width / 2, d = depth / 2, up = back + seat - 0.45
            var out: [(String, V3, V3, Bool)] = [("seat of the chair", V3(0, seat - 0.03, 0), V3(width, 0.06, depth), true), ("back of the chair", V3(0, (seat + 0.16 + up) / 2, -d - thick / 2), V3(width, up - seat - 0.16, thick), true)]
            for x in [w - 0.02, 0.02 - w] {
                out.append(("leg", V3(x, up / 2 - 0.02, -d - thick / 2), V3(0.03, up - 0.04, 0.03), false))
                out.append(("leg", V3(x, (seat - 0.06) / 2, d - 0.03), V3(0.03, seat - 0.06, 0.03), false))
                guard arms else { continue }
                let out1 = x > 0 ? x + 0.05 : x - 0.05
                out.append(("arm of the chair", V3(out1, seat + 0.2, 0), V3(0.045, 0.03, depth), true))
                out.append(("leg", V3(out1, (seat + 0.185) / 2, d - 0.03), V3(0.028, seat + 0.185, 0.028), false))
            }
            return out
        }
    }

    static func turned(_ turn: Float, _ slope: Float = 0) -> simd_quatf { simd_quatf(angle: turn * .pi / 180, axis: V3(0, 1, 0)) * simd_quatf(angle: slope * .pi / 180, axis: V3(1, 0, 0)) }

    /// What the body can't go through.
    var solids: [Solid] {
        switch self {
        case .box(let at, let size, let pad): [Solid(name: pad ? "bench" : "box", low: V3(at.x - size.x / 2, 0, at.z - size.z / 2), high: V3(at.x + size.x / 2, size.y, at.z + size.z / 2))]
        case .bench(let from, let to, let top): [Solid(name: "bench", low: V3(-0.145, 0, from), high: V3(0.145, top, to))]
        case .benchAcross(let z, let top): [Solid(name: "bench", low: V3(-0.475, 0, z - 0.145), high: V3(0.475, top, z + 0.145))]
        case .step(let z, let h): [Solid(name: "box", low: V3(-0.3, 0, z - 0.02), high: V3(0.3, h, z + 0.22))]
        case .chair(let at, let turn, let seat, let arms):
            Chair.parts(seat: seat, arms: arms).filter { $0.name != "leg" }.map { Solid(name: $0.name, low: at + $0.at - $0.size / 2, high: at + $0.at + $0.size / 2, turned: Self.turned(turn), middle: at) }
        case .block(let at, let size, let turn, let slope) where at.part == nil: [Solid(name: "block", low: at.at - size / 2, high: at.at + size / 2, turned: Self.turned(turn, slope), middle: at.at)]
        case .incline(let hinge, let angle):
            [Solid(name: "seat of the bench", low: hinge + V3(-0.145, -0.075, -0.02), high: hinge + V3(0.145, 0, 0.28)),
             Solid(name: "back of the bench", low: hinge + V3(-0.145, -0.075, -0.81), high: hinge + V3(0.145, 0, 0.01), turned: Self.turned(0, angle), middle: hinge + V3(0, -0.0375, 0))]
        default: []
        }
    }

    /// The corners of what stands beside the body and has to be in the picture with it.
    var corners: [V3] {
        switch self {
        case .chair, .block, .incline:
            return solids.flatMap { s in [s.low, s.high].flatMap { a in [s.low.y, s.high.y].flatMap { y in [s.low.z, s.high.z].map { z in s.middle + s.turned.act(V3(a.x, y, z) - s.middle) } } } }
        case .rod(let from, let to, _): return [from, to].filter { $0.part == nil }.map(\.at)
        case .disc(let at, let axis, let r) where at.part == nil, .ring(let at, let axis, let r) where at.part == nil:
            let n = simd_normalize(axis), x = simd_normalize(simd_cross(n, abs(n.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))) * r, y = simd_cross(n, x)
            return [at.at + x, at.at - x, at.at + y, at.at - y]
        case .sphere(let at, let r, _) where at.part == nil: return [V3(r, 0, 0), V3(0, r, 0), V3(0, 0, r)].flatMap { [at.at + $0, at.at - $0] }
        default: return []
        }
    }
}
