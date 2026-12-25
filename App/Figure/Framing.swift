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
        for c in m.props.flatMap(\.corners) { low = simd_min(low, c - 0.03); high = simd_max(high, c + 0.03) }
        if water == nil { low.y = 0 }
        // Plates are bigger than the hands that hold them.
        let all = bulk()
        for (at, r) in all { high.y = max(high.y, at.y + r) }
        round = all
    }
    private var round: [(V3, Float)] = []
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
        for (at, r) in round {
            let v = at - c, k = r * 1.04
            if shot == .orbit { d = max(d, (simd_length(v) + k) / sin(atan(t * min(aspect, 1)))) }
            else { d = max(d, (abs(simd_dot(v, x)) + k) / (t * aspect) + simd_dot(v, back), (abs(simd_dot(v, y)) + k) / t + simd_dot(v, back)) }
        }
        // In the viewer the figure stands a little high, clear of the words under it.
        let target = shot == .orbit ? focus - V3(0, radius * 0.12, 0) : focus
        return Camera(at: target + back * d, target: target, tan: t, distance: d, size: size)
    }

    // MARK: Staying clear of buttons

    /// Round things that cover the body and any plates, all through the movement.
    func bulk() -> [(V3, Float)] {
        var out: [(V3, Float)] = movement.props.flatMap(\.corners).map { ($0, 0.03) }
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
                case .disc(let at, _, let r), .ring(let at, _, let r), .sphere(let at, let r): on(at, r)
                case .block(let at, let size, _): on(at, simd_length(size) / 2)
                default: break
                }
            }
        }
        return out
    }

    /// How far down the view starts, and how far in from the sides, for the biggest figure that keeps 12 pt from the buttons in the corners.
    static func room(for m: Movement, in stage: CGSize, from top: CGFloat, corners: [CGRect]) -> (top: CGFloat, sides: CGFloat) {
        let framing = Framing(m, .stage), bulk = framing.round, kept = corners.map { $0.insetBy(dx: -12, dy: -12) }
        let lowest = max(top, min((kept.map(\.maxY).max() ?? top), stage.height - 80))
        var best: (top: CGFloat, sides: CGFloat)?, scale = Float.infinity
        for sides: CGFloat in [0, 20, 40, 60, 80] {
            for y in stride(from: top, through: lowest, by: 4) {
                let size = CGSize(width: stage.width - sides * 2, height: stage.height - y)
                guard size.width > 60, size.height > 60 else { continue }
                let c = framing.camera(size)
                guard c.point < scale else { continue }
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
