import Foundation
import simd

/// Measures how a movement goes from moment to moment, where a picture of one moment shows nothing wrong.
struct MotionCheck {
    /// The most any hand or foot misses its place by, metres.
    private(set) var reach: Float = 0
    /// The most any bone turns in a thirtieth of a second beyond what it turned just before, degrees, and which.
    private(set) var jerk: Float = 0, jerkBone = Bone.pelvis, jerkAt: Float = 0
    /// The fastest any bone turns, degrees a second, and which.
    private(set) var spin: Float = 0, spinBone = Bone.pelvis, spinAt: Float = 0
    /// The most the way an elbow or knee points turns between two moments, while it's clearly bent.
    private(set) var flip: Float = 0, flipJoint = "", flipAt: Float = 0
    /// A knee or elbow that's straight at two keys and bends in between, and by how much.
    private(set) var bow: (joint: String, from: Int, to: Int, by: Float)?
    /// How far a foot that stays on the ground slides.
    private(set) var slide: Float = 0

    init(_ m: Movement) {
        let n = max(30, Int((m.duration * 30).rounded())), dt = m.duration / Float(n), all = (0..<n).map { m.pose(at: Double(dt) * Double($0)).solve() }
        func turn(_ a: simd_quatf, _ b: simd_quatf) -> simd_quatf { var q = b * a.inverse; if q.real < 0 { q = simd_quatf(vector: -q.vector) }; return q }
        func degrees(_ q: simd_quatf) -> Float { 2 * atan2(simd_length(q.imag), abs(q.real)) * 180 / .pi }
        for i in 0..<n {
            let a = all[i], b = all[(i + 1) % n], c = all[(i + 2) % n], at = Float(i + 1) / Float(n)
            reach = max(reach, a.error)
            for bone in Bone.allCases where bone.rawValue <= Bone.footR.rawValue {
                let x = turn(a[bone].rotation, b[bone].rotation), y = turn(b[bone].rotation, c[bone].rotation), s = degrees(x) / dt, j = degrees(turn(x, y))
                if s > spin { spin = s; spinBone = bone; spinAt = at }
                if j > jerk { jerk = j; jerkBone = bone; jerkAt = at }
            }
            for (name, r, k, e) in Self.joints {
                func way(_ s: Skeleton) -> V3? {
                    let to = s[e].origin - s[r].origin, d = simd_normalize(to), out = s[k].origin - s[r].origin, side = out - d * simd_dot(out, d)
                    return simd_length(side) > 0.05 ? simd_normalize(side) : nil
                }
                guard let u = way(a), let v = way(b) else { continue }
                let f = acos(simd_clamp(simd_dot(u, v), -1, 1)) * 180 / .pi
                if f > flip { flip = f; flipJoint = name; flipAt = at }
            }
            if !m.cycles, m.airborne.isEmpty { for foot in [Bone.footL, .footR] {
                let p = a[foot].point(V3(0, -Body.ankle, 0.12)), q = b[foot].point(V3(0, -Body.ankle, 0.12))
                if p.y < 0.012, q.y < 0.012, abs(a[foot].origin.y - b[foot].origin.y) < 0.002 { slide = max(slide, hypot(p.x - q.x, p.z - q.z)) }
            } }
        }
        guard m.keys.count > 1, !m.cycles else { return }
        var t: Float = 0
        for i in m.keys.indices {
            let was = (i + m.keys.count - 1) % m.keys.count, a = m.keys[was].pose.solve(), b = m.keys[i].pose.solve(), mid = (1...3).map { m.pose(at: Double(t + m.keys[i].seconds * Float($0) / 4)).solve() }
            t += m.keys[i].seconds
            for (name, r, k, e) in Self.joints where !m.through.contains(i) && !m.through.contains(was) {
                func bend(_ s: Skeleton) -> Float { let u = simd_normalize(s[k].origin - s[r].origin), v = simd_normalize(s[e].origin - s[k].origin); return acos(simd_clamp(simd_dot(u, v), -1, 1)) * 180 / .pi }
                let most = max(bend(a), bend(b)), by = mid.map(bend).max()! - most
                // A foot or hand that steps from place to place has to bend.
                if most < 14, by > bow?.by ?? 0, abs(a[e].origin.y - b[e].origin.y) > 0.05 { bow = (name, was, i, by) }
            }
        }
    }
    private static let joints: [(String, Bone, Bone, Bone)] = [("left elbow", .upperArmL, .forearmL, .handL), ("right elbow", .upperArmR, .forearmR, .handR), ("left knee", .thighL, .shinL, .footL), ("right knee", .thighR, .shinR, .footR)]

    var words: String {
        func w(_ f: Float) -> String { "\(Int((f * 100).rounded()))%" }
        return String(format: "reach %.1f cm, slide %.1f cm, ", reach * 100, slide * 100) + "spin \(Int(spin))°/s \(spinBone) at \(w(spinAt)), jerk \(Int(jerk))° \(jerkBone) at \(w(jerkAt)), flip \(Int(flip))° \(flipJoint) at \(w(flipAt))"
    }
}
