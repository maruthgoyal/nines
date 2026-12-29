import CoreGraphics
import Foundation
import simd

/// Where the camera stands so a whole movement fits its view, and where on the view the body then goes.
struct Framing {
    let movement: Movement, shot: FigureScene.Shot
    /// The box the whole movement fits in.
    private(set) var low = V3(repeating: 9), high = V3(repeating: -9)
    var focus: V3 { (low + high) / 2 }
    var radius: Float { simd_length(high - low) / 2 }

    init(_ m: Movement, _ s: FigureScene.Shot) {
        movement = m; shot = s
        for k in m.keys {
            let s = k.pose.solve()
            for f in s.bones { low = simd_min(low, f.origin - 0.1); high = simd_max(high, f.origin + 0.1) }
            let head = s[.head].point(V3(0, 0.2, 0))
            low = simd_min(low, head); high = simd_max(high, head)
            for h in [k.pose.handL.at, k.pose.handR.at] { low = simd_min(low, h - 0.12); high = simd_max(high, h + 0.12) }
        }
        // The rope in the water runs on, out of the picture.
        for c in water == nil ? m.props.flatMap(\.corners) : [] { low = simd_min(low, c - 0.03); high = simd_max(high, c + 0.03) }
        // So does what holds a cable up.
        for case .cable(let c) in m.props { for p in [c.from + V3(0, 0.1, 0)] + (m.column(c).map { [$0, $0 + V3(0, c.from.y + 0.1, 0)] } ?? []) { low = simd_min(low, p - V3(0.03, 0, 0.03)); high = simd_max(high, p + V3(0.03, 0, 0.03)) } }
        if water == nil { low.y = 0 }
        // Plates are bigger than the hands that hold them.
        for (at, r) in bulk() { high.y = max(high.y, at.y + r) }
    }
    /// How high the water is, when there is any.
    var water: Float? { movement.props.lazy.compactMap { if case .water(let y) = $0 { y } else { nil } }.first }

    /// From the side the figure faces right. Moves that spread sideways are seen from in front.
    private var angle: Float {
        guard shot == .stage else { return movement.view }
        let a = movement.view
        guard abs(a) >= 40, abs(a) <= 100 else { return -a }
        return -(movement.hasPlates ? 60 : 80)
    }

    struct Camera {
        /// `target` is what it looks at.
        var at: V3, target: V3, tan: Float, distance: Float, size: CGSize
        /// Metres per point at the target.
        var point: Float { 2 * distance * tan / Float(size.height) }
        var node: simd_float4x4 {
            let z = simd_normalize(at - target), x = simd_normalize(simd_cross(V3(0, 1, 0), z)), y = simd_cross(z, x)
            return simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(at, 1))
        }
    }

    /// Steps back far enough for the whole movement to fit a view of this shape.
    func camera(_ size: CGSize) -> Camera {
        if let water { return swum(size, water) }
        let a = angle * .pi / 180, up: Float = (shot == .stage ? 3 : 12) * .pi / 180
        let back = V3(sin(a) * cos(up), sin(up), cos(a) * cos(up)), right = V3(cos(a), 0, -sin(a))
        let t = tan(Float(14) * .pi / 180), aspect = Float(size.width / size.height)
        var d: Float
        if shot == .orbit {
            d = radius / sin(14 * .pi / 180) / min(aspect, 1) * 1.04
        } else {
            let half = (high - low) / 2
            let wide = abs(right.x) * half.x + abs(right.z) * half.z, deep = abs(back.x) * half.x + abs(back.z) * half.z
            d = max(wide / (t * aspect), half.y / t) * 1.06 + deep
        }
        d = max(d, 2)
        // The box is only around the joints. Heads, plates and reaching limbs are rounder than that.
        let c = shot == .orbit ? focus - V3(0, radius * 0.12, 0) : focus, x = right, y = simd_cross(back, right)
        for (at, r) in bulk() {
            let v = at - c, k = r * 1.04
            if shot == .orbit { d = max(d, (simd_length(v) + k) / sin(atan(t * min(aspect, 1)))) }
            else { d = max(d, (abs(simd_dot(v, x)) + k) / (t * aspect) + simd_dot(v, back), (abs(simd_dot(v, y)) + k) / t + simd_dot(v, back)) }
        }
        // In the viewer the figure stands a little high, clear of the words under it.
        let target = shot == .orbit ? focus - V3(0, radius * 0.12, 0) : focus
        return Camera(at: target + back * d, target: target, tan: t, distance: d, size: size)
    }

    /// Close enough for a swimmer to fill 84% of the width, with the water a little above the middle.
    private func swum(_ size: CGSize, _ water: Float) -> Camera {
        let a = angle * .pi / 180, up: Float = (shot == .stage ? 3 : 12) * .pi / 180
        let back = V3(sin(a) * cos(up), sin(up), cos(a) * cos(up)), x = V3(cos(a), 0, -sin(a)), y = simd_cross(back, x)
        let t = tan(Float(14) * .pi / 180), wide = t * Float(size.width / size.height) * 0.84
        let target = V3(focus.x, water - 0.06, focus.z)
        var d: Float = 2
        for (at, r) in bulk() { let v = at - target; d = max(d, (abs(simd_dot(v, x)) + r) / wide + simd_dot(v, back), (abs(simd_dot(v, y)) + r) / t * 1.04 + simd_dot(v, back)) }
        return Camera(at: target + back * d, target: target, tan: t, distance: d, size: size)
    }

    // MARK: Staying clear of buttons

    /// Round things that cover the body and any plates, all through the movement.
    func bulk() -> [(V3, Float)] {
        var out: [(V3, Float)] = water == nil ? movement.props.flatMap(\.corners).map { ($0, 0.03) } : []
        for i in 0..<30 {
            let p = movement.pose(at: Double(movement.duration) * Double(i) / 30), s = p.solve()
            func limb(_ a: V3, _ b: V3, _ r: Float) { for f: Float in [0, 0.33, 0.67, 1] { out.append((simd_mix(a, b, V3(repeating: f)), r)) } }
            out.append((s[.head].point(V3(0, 0.1, 0.01)), 0.13))
            limb(s[.pelvis].origin, s[.neck].origin, 0.15)
            for f: Float in [1, -1] {
                let arm = s[f > 0 ? .upperArmL : .upperArmR].origin, elbow = s[f > 0 ? .forearmL : .forearmR].origin, hand = f > 0 ? p.handL.at : p.handR.at
                let hip = s[f > 0 ? .thighL : .thighR].origin, knee = s[f > 0 ? .shinL : .shinR].origin, foot = s[f > 0 ? .footL : .footR]
                limb(arm, elbow, 0.07); limb(elbow, hand, 0.06); limb(hip, knee, 0.1); limb(knee, foot.origin, 0.07); limb(foot.origin, foot.point(V3(0, -0.05, 0.18)), 0.05)
            }
            for prop in movement.props {
                func on(_ at: Spot, _ r: Float) { if at.part != nil { out.append((at.point(p, s), r)) } }
                let hands = (p.handL.at + p.handR.at) / 2
                switch prop {
                case .barbell(plates: true), .barbellOnBack: for x: Float in [-0.63, 0.63] { out.append((hands + V3(x, 0, 0), 0.215)) }
                case .barbellOnHips: for x: Float in [-0.63, 0.63] { out.append((s[.pelvis].point(V3(0, 0, 0.16)) + V3(x, 0, 0), 0.23)) }
                case .barbell: for x: Float in [-0.48, 0.48] { out.append((hands + V3(x, 0, 0), 0.02)) }
                case .dumbbells, .dumbbell: out.append((p.handL.at, 0.15)); out.append((p.handR.at, 0.15))
                case .kettlebell, .goblet, .ball: out.append((hands - V3(0, 0.08, 0), 0.17))
                case .landmine: out.append((hands, 0.12))
                case .rod(let from, let to, let r): on(from, r); on(to, r)
                case .disc(let at, _, let r), .ring(let at, _, let r), .sphere(let at, let r, _): on(at, r)
                case .block(let at, let size, _, _): on(at, simd_length(size) / 2)
                default: break
                }
            }
        }
        return out
    }

    /// How far down the view starts, and how far in from the sides, for the biggest figure that keeps 12 pt from the buttons in the corners.
    static func room(for m: Movement, in stage: CGSize, from top: CGFloat, corners: [CGRect]) -> (top: CGFloat, sides: CGFloat) {
        let framing = Framing(m, .stage), bulk = framing.bulk(), kept = corners.map { $0.insetBy(dx: -12, dy: -12) }
        let lowest = max(top, min((kept.map(\.maxY).max() ?? top), stage.height - 80))
        var best: (top: CGFloat, sides: CGFloat)?, scale = Float.infinity
        for sides: CGFloat in [0, 20, 40, 60, 80] {
            for y in stride(from: top, through: lowest, by: 4) {
                let size = CGSize(width: stage.width - sides * 2, height: stage.height - y)
                guard size.width > 60, size.height > 60 else { continue }
                let c = framing.camera(size)
                // A hair bigger isn't worth moving down for.
                guard c.point < scale * 0.99 else { continue }
                let toView = c.node.inverse, h = Float(size.height), w = Float(size.width)
                let clear = bulk.allSatisfy { at, r in
                    let v = toView * SIMD4(at, 1), k = h / 2 / (c.tan * -v.z), x = CGFloat(w / 2 + v.x * k) + sides, yy = CGFloat(h / 2 - v.y * k) + y, rr = CGFloat(r * k)
                    return kept.allSatisfy { b in hypot(max(b.minX - x, 0, x - b.maxX), max(b.minY - yy, 0, yy - b.maxY)) >= rr }
                }
                if clear { best = (y, sides); scale = c.point }
            }
        }
        return best ?? (lowest, 0)
    }
}

/// The line a movement leaves behind: one joint, the one that leads.
struct Lead {
    enum Joint: CaseIterable { case ankle, knee, hip, hand, shoulder }
    let joint: Joint
    /// One for each side that makes the movement.
    let paths: [(sign: Float, points: [V3])]

    init?(_ m: Movement) {
        guard m.keys.count > 1 else { return nil }
        let stops = Self.stops(m)
        func far(_ p: [V3]) -> Float { p.map { simd_distance($0, p[0]) }.max() ?? 0 }
        func path(_ j: Joint, _ sign: Float) -> [V3] { stops.map { Self.place(j, sign, $0.1) } }
        let holds = m.props.contains(where: \.isHeld)
        func score(_ j: Joint, _ sign: Float) -> Float {
            let way = far(path(j, sign))
            switch j {
            // Hands that only ride along on the body don't lead. Hands that move a weight do, more than the back that leans with them. Empty ones mostly balance the body.
            case .hand:
                let own = far(zip(path(j, sign), stops).map { h, x in x.1[.chest].rotation.inverse.act(h - x.1[.chest].origin) })
                return min(way, own) * (holds ? 1.2 : 0.6)
            case .hip: return way * 1.1
            case .shoulder: return way * 0.8
            default: return way
            }
        }
        // A line that turns back on itself, like the knee's in a walking lunge, shows nobody where to go.
        func turnsBack(_ x: (Joint, [Float])) -> Bool {
            zip([Float(1), -1], x.1).contains { sign, way in
                guard way > 0.08, way > x.1.max()! / 2 else { return false }
                let p = Self.smooth(path(x.0, sign)), d = zip(p, p.dropFirst()).map { $1 - $0 }.filter { simd_length($0) > 1e-4 }.map { simd_normalize($0) }
                return zip(d, d.dropFirst()).contains { simd_dot($0, $1) < 0.7 }
            }
        }
        let every = Joint.allCases.map { j in (j, [Float(1), -1].map { score(j, $0) }) }, clean = every.filter { !turnsBack($0) }
        let all = clean.isEmpty ? every : clean
        var best = all[0]
        for x in all where x.1.max()! > best.1.max()! + 0.005 { best = x }
        let most = best.1.max()!
        guard most > 0.08 else { return nil }
        joint = best.0
        paths = zip([Float(1), -1], best.1).filter { $0.1 > most / 2 }.map { ($0.0, Self.smooth(path(best.0, $0.0))) }
    }

    private static func stops(_ m: Movement) -> [(Pose, Skeleton)] { (0..<60).map { i in let p = m.pose(at: Double(m.duration) * Double(i) / 60); return (p, p.solve()) } }
    private static func place(_ j: Joint, _ sign: Float, _ s: Skeleton) -> V3 {
        switch j {
        case .ankle: s[sign > 0 ? .footL : .footR].origin
        case .knee: s[sign > 0 ? .shinL : .shinR].origin
        case .hip: s[sign > 0 ? .thighL : .thighR].origin
        case .hand: FigureScene.lineEnd(s, sign > 0 ? .forearmL : .forearmR, sign > 0 ? .handL : .handR)
        case .shoulder: s[sign > 0 ? .upperArmL : .upperArmR].origin
        }
    }
    /// Everywhere the joint that leads goes on that side.
    func stops(_ m: Movement, _ sign: Float) -> [V3] { Self.stops(m).map { Self.place(joint, sign, $0.1) } }

    /// From one end of the movement to the other and no further, as the way back is the same line, with every corner rounded.
    private static func smooth(_ all: [V3]) -> [V3] {
        // The two places farthest from each other. A movement may begin anywhere between them.
        let n = all.count
        var i = 0, j = 0, most: Float = 0
        for a in 0..<n { for b in a..<n { let d = simd_distance(all[a], all[b]); if d > most + 1e-4 { most = d; i = a; j = b } } }
        // There are two ways from one to the other, and in a loop, like a runner's foot, they differ. It's the one on the way to where the movement is farthest from its beginning.
        let last = all.indices.max { simd_distance(all[$0], all[0]) < simd_distance(all[$1], all[0]) }!, first = (0...last).max { simd_distance(all[$0], all[last]) < simd_distance(all[$1], all[last]) }!
        let within = (first...last).count { (i...j).contains($0) }
        var path = within * 2 >= last - first + 1 ? Array(all[i...j]) : Array(all[j...]) + Array(all[...i])
        // One that sways back a little at the end starts from the last time it's there, and stops the first time it arrives.
        let to = path.last!
        path = Array(path[path.lastIndex { simd_distance($0, to) > most - 0.01 }!...])
        let end = path.firstIndex { simd_distance($0, path[0]) > simd_distance(to, path[0]) - 0.01 }!
        var way = [path[0]]
        for p in path[...end] where simd_distance(p, way.last!) > 0.004 { way.append(p) }
        guard way.count > 2 else { return [path[0], path[end]] }
        // Even steps, so a slow corner is rounded as much as a fast one.
        var far: [Float] = [0]
        for (a, b) in zip(way, way.dropFirst()) { far.append(far.last! + simd_distance(a, b)) }
        var out = (0...40).map { at(far.last! * Float($0) / 40, way, far) }
        for _ in 0..<12 { out = out.indices.map { $0 == 0 || $0 == out.count - 1 ? out[$0] : out[$0] / 2 + (out[$0 - 1] + out[$0 + 1]) / 4 } }
        return out
    }
    private static func at(_ d: Float, _ way: [V3], _ far: [Float]) -> V3 {
        guard let i = far.firstIndex(where: { $0 >= d }), i > 0 else { return d <= 0 ? way[0] : way.last! }
        return simd_mix(way[i - 1], way[i], V3(repeating: (d - far[i - 1]) / max(far[i] - far[i - 1], 1e-6)))
    }

    /// Dashes of 7 pt with gaps of 6, as they are on the screen from this side. None when the whole path is shorter than 24 pt.
    static func dashes(_ way: [V3], _ project: (V3) -> SIMD2<Float>) -> [(V3, V3)] {
        let flat = way.map(project)
        var far: [Float] = [0]
        for (a, b) in zip(flat, flat.dropFirst()) { far.append(far.last! + simd_distance(a, b)) }
        guard far.last! >= 24 else { return [] }
        // A last dash that would come out short is left off.
        return stride(from: Float(0), through: far.last! - 7, by: 13).flatMap { s in (0..<3).map { k in (at(s + 7 * Float(k) / 3, way, far), at(s + 7 * Float(k + 1) / 3, way, far)) } }
    }
}

private extension Prop {
    /// Something the hands move.
    var isHeld: Bool {
        func hand(_ s: Spot) -> Bool { s.part == .leftHand || s.part == .rightHand }
        return switch self {
        case .barbell, .dumbbells, .dumbbell, .kettlebell, .goblet, .ball, .landmine: true
        case .cable(let c): c.to == nil || c.to?.side != nil && c.end != .cuff
        case .band(let b): b.path.contains(where: hand)
        case .rod(let a, let b, _): hand(a) || hand(b)
        case .disc(let at, _, _), .ring(let at, _, _), .sphere(let at, _, _), .block(let at, _, _, _): hand(at)
        default: false
        }
    }
}
