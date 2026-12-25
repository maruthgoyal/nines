import Foundation
import simd

/// One seamless body, sculpted as a signed distance field in the bind pose and turned
/// into a mesh with surface nets. `Tools/figure` bakes it into figure.mesh.
struct Skin {
    var positions: [V3] = []
    var normals: [V3] = []
    var indices: [UInt32] = []
    /// Up to four bones per vertex.
    var joints: [SIMD4<UInt8>] = []
    var weights: [SIMD4<Float>] = []

    private enum Part { case torso, armL, armR, legL, legR }

    private struct Sculpt {
        let bones = Pose.bind.solve()
        var shapes: [Part: [(V3) -> Float]] = [:]

        init() {
            func ball(_ c: V3, _ r: V3) -> (V3) -> Float {
                { p in
                    let q = (p - c) / r
                    let k = simd_length(q)
                    return k < 1e-4 ? -r.min() : k * (k - 1) / simd_length(q / r)
                }
            }
            func cone(_ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> (V3) -> Float {
                { p in
                    let ab = b - a
                    let t = simd_clamp(simd_dot(p - a, ab) / simd_length_squared(ab), 0, 1)
                    return simd_distance(p, a + ab * t) - (ra + (rb - ra) * t)
                }
            }
            let y0 = Pose.bind.pelvis.y
            func at(_ x: Float, _ y: Float, _ z: Float) -> V3 { V3(x, y0 + y, z) }

            var torso = [
                ball(at(0, -0.01, -0.005), V3(0.148, 0.105, 0.098)),
                ball(at(0, 0.12, 0.002), V3(0.122, 0.15, 0.086)),
                ball(at(0, 0.33, -0.012), V3(0.158, 0.16, 0.108)),
                cone(at(0, 0.45, -0.015), at(0, 0.60, 0.004), 0.054, 0.048),
                ball(at(0, 0.705, 0.012), V3(0.072, 0.105, 0.09)),
                ball(at(0, 0.655, 0.038), V3(0.05, 0.056, 0.054)),
            ]
            for s: Float in [1, -1] {
                torso += [
                    ball(at(0.074 * s, 0.355, 0.06), V3(0.082, 0.06, 0.042)),
                    ball(at(0.1 * s, 0.26, -0.045), V3(0.066, 0.13, 0.058)),
                    cone(at(0.02 * s, 0.50, -0.022), at(0.15 * s, 0.435, -0.018), 0.042, 0.042),
                    ball(at(0.07 * s, -0.045, -0.058), V3(0.082, 0.085, 0.068)),
                ]
            }
            shapes[.torso] = torso

            for (s, arm, leg, ids) in [(Float(1), Part.armL, Part.legL, [Bone.upperArmL, .forearmL, .handL, .thighL, .shinL, .footL]),
                                       (-1, .armR, .legR, [.upperArmR, .forearmR, .handR, .thighR, .shinR, .footR])] {
                let sh = bones[ids[0]].origin, el = bones[ids[1]].origin, wr = bones[ids[2]].origin
                let d = simd_normalize(wr - sh)
                shapes[arm] = [
                    ball(sh + V3(0.008 * s, -0.008, 0), V3(0.062, 0.07, 0.064)),
                    cone(sh, el, 0.049, 0.037),
                    ball(sh + d * 0.16 + V3(0, 0, 0.017), V3(0.034, 0.062, 0.03)),
                    ball(sh + d * 0.14 + V3(0, 0, -0.018), V3(0.036, 0.078, 0.032)),
                    cone(el, wr, 0.037, 0.026),
                    ball(el + d * 0.07, V3(0.042, 0.07, 0.038)),
                    cone(wr + d * 0.02, wr + d * 0.075, 0.03, 0.031),
                    cone(wr + d * 0.03 + V3(-0.012 * s, 0, 0.018), wr + d * 0.075 + V3(-0.014 * s, 0, 0.034), 0.013, 0.012),
                ]
                let hip = bones[ids[3]].origin, kn = bones[ids[4]].origin, an = bones[ids[5]].origin
                let t = simd_normalize(kn - hip), c = simd_normalize(an - kn)
                shapes[leg] = [
                    cone(hip, kn, 0.08, 0.05),
                    ball(hip + t * 0.17 + V3(0.008 * s, 0, 0.022), V3(0.066, 0.17, 0.056)),
                    ball(hip + t * 0.2 + V3(0, 0, -0.026), V3(0.056, 0.15, 0.048)),
                    ball(kn + V3(0, 0, 0.012), V3(0.043, 0.05, 0.043)),
                    cone(kn, an, 0.046, 0.03),
                    ball(kn + c * 0.13 + V3(0.003 * s, 0, -0.026), V3(0.045, 0.1, 0.04)),
                    cone(an + V3(0, -0.044, -0.035), an + V3(0.004 * s, -0.05, 0.13), 0.035, 0.028),
                    cone(an, an + V3(0, -0.03, 0.06), 0.032, 0.03),
                ]
            }
        }

        private func blend(_ a: Float, _ b: Float, _ k: Float) -> Float {
            let h = max(k - abs(a - b), 0) / k
            return min(a, b) - h * h * k * 0.25
        }
        func distance(_ part: Part, _ p: V3) -> Float {
            let k: Float = part == .torso ? 0.05 : 0.035
            return shapes[part]!.reduce(Float(10)) { blend($0, $1(p), k) }
        }
        /// Limbs melt into the torso but never into each other.
        func distance(_ p: V3) -> Float {
            let t = distance(.torso, p)
            let arm = p.x >= 0 ? distance(.armL, p) : distance(.armR, p)
            let leg = min(distance(.legL, p), distance(.legR, p))
            return blend(blend(t, arm, 0.05), leg, 0.045)
        }
        func normal(_ p: V3) -> V3 {
            let e: Float = 0.002
            func g(_ d: V3) -> Float { distance(p + d) - distance(p - d) }
            return simd_normalize(V3(g(V3(e, 0, 0)), g(V3(0, e, 0)), g(V3(0, 0, e))))
        }

        /// How much this point belongs to each limb (left arm, right arm, left leg, right leg) before the joints are softened.
        func owners(_ p: V3) -> SIMD4<Float> {
            func ramp(_ x: Float, _ a: Float, _ b: Float) -> Float { simd_smoothstep(a, b, x) }
            let left = p.x >= 0, t = distance(.torso, p)
            let arm = distance(left ? .armL : .armR, p), leg = distance(left ? .legL : .legR, p)
            let limb = min(arm, leg), isArm = arm < leg
            let ids: (Bone, Bone) = isArm ? (left ? (.upperArmL, .handL) : (.upperArmR, .handR)) : (left ? (.thighL, .footL) : (.thighR, .footR))
            let along = simd_dot(p - bones[ids.0].origin, simd_normalize(bones[ids.1].origin - bones[ids.0].origin))
            var own = ramp(t - limb, isArm ? -0.03 : -0.035, isArm ? 0.035 : 0.05)
            // Past the joint a point is either limb or torso. Ribs beside an arm must stay ribs.
            let past = ramp(along, isArm ? 0.05 : 0.09, isArm ? 0.12 : 0.2)
            own = own * (1 - past) + ramp(t - limb, -0.004, 0.008) * past
            own *= ramp(along, isArm ? -0.07 : -0.1, isArm ? 0 : 0.01)
            var out = SIMD4<Float>()
            out[(isArm ? 0 : 2) + (left ? 0 : 1)] = own
            return out
        }

        func weights(_ p: V3, _ own: SIMD4<Float>) -> [(Bone, Float)] {
            func ramp(_ x: Float, _ a: Float, _ b: Float) -> Float { simd_smoothstep(a, b, x) }
            // Torso, by height.
            var out: [Bone: Float] = [:]
            let y = p.y - Pose.bind.pelvis.y
            let cuts: [(Bone, Float, Float)] = [(.spine, 0.02, 0.12), (.chest, 0.15, 0.27), (.neck, 0.47, 0.54), (.head, 0.58, 0.63)]
            // From the torso through the half-turned joint to the limb.
            let half = 1 - simd_abs(2 * own - 1), full = simd_max(2 * own - 1, SIMD4())
            var rest = max(0, 1 - half.sum() - full.sum())
            for c in cuts.reversed() {
                let w = ramp(y, c.1, c.2) * rest
                out[c.0, default: 0] += w
                rest -= w
            }
            out[.pelvis, default: 0] += rest
            let limbs: [[Bone]] = [[.shoulderL, .armTopL, .armMidL, .upperArmL, .forearmL, .handL], [.shoulderR, .armTopR, .armMidR, .upperArmR, .forearmR, .handR],
                                   [.hipL, .legTopL, .legMidL, .thighL, .shinL, .footL], [.hipR, .legTopR, .legMidR, .thighR, .shinR, .footR]]
            for (n, ids) in limbs.enumerated() where own[n] > 0 {
                let isArm = n < 2, root = bones[ids[3]].origin, mid = bones[ids[4]].origin, end = bones[ids[5]].origin
                let along = simd_dot(p - root, simd_normalize(end - root)), lenA = simd_distance(root, mid), lenAll = simd_distance(root, end)
                let soft: Float = isArm ? 0.035 : 0.05
                let w2 = ramp(along, lenA - soft, lenA + soft), w3 = ramp(along, lenAll - (isArm ? 0.02 : 0.035), lenAll + 0.02)
                // The limb's own twist comes in on the way down.
                let twist = ramp(along, isArm ? 0.02 : 0.04, isArm ? 0.24 : 0.36)
                // The armpit folds in when the arm goes up, and so does the crease under the seat when the thigh does. Turned half way like the rest of the joint, they would stick out as corners.
                let under = isArm ? ramp(simd_dot(p - root, simd_normalize(V3(n == 0 ? -0.78 : 0.78, -0.62, 0))), -0.01, 0.05) * 0.8
                    : ramp(simd_dot(p - root, simd_normalize(V3(0, -0.7, -0.7))), 0.02, 0.09) * 0.75
                out[isArm ? .chest : .pelvis, default: 0] += half[n] * under / 2
                out[ids[0], default: 0] += half[n] * (1 - under)
                out[ids[1], default: 0] += half[n] * under / 2 + full[n] * max(0, 1 - 2 * twist) * (1 - w2)
                out[ids[2], default: 0] += full[n] * (1 - abs(2 * twist - 1)) * (1 - w2)
                out[ids[3], default: 0] += full[n] * max(0, 2 * twist - 1) * (1 - w2)
                out[ids[4], default: 0] += full[n] * w2 * (1 - w3)
                out[ids[5], default: 0] += full[n] * w3
            }
            let top = out.filter { $0.value > 0.001 }.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.prefix(4)
            let sum = top.reduce(0) { $0 + $1.value }
            return top.map { ($0.key, $0.value / sum) }
        }
    }

    /// Slow. Only the bake tool calls this.
    static func sculpt(cell: Float = 0.011, softening: Int = 24) -> Skin {
        let s = Sculpt()
        let lo = V3(-0.62, -0.02, -0.22), hi = V3(0.62, 1.82, 0.26)
        let n = SIMD3<Int>(Int((hi.x - lo.x) / cell) + 1, Int((hi.y - lo.y) / cell) + 1, Int((hi.z - lo.z) / cell) + 1)
        func id(_ x: Int, _ y: Int, _ z: Int) -> Int { x + n.x * (y + n.y * z) }
        func pos(_ x: Int, _ y: Int, _ z: Int) -> V3 { lo + V3(Float(x), Float(y), Float(z)) * cell }
        var field = [Float](repeating: 0, count: n.x * n.y * n.z)
        field.withUnsafeMutableBufferPointer { f in
            nonisolated(unsafe) let f = f
            DispatchQueue.concurrentPerform(iterations: n.z) { z in
                for y in 0..<n.y { for x in 0..<n.x { f[id(x, y, z)] = s.distance(pos(x, y, z)) } }
            }
        }

        var out = Skin()
        var vertex = [Int32](repeating: -1, count: field.count)
        let corners = (0..<8).map { SIMD3<Int>($0 & 1, ($0 >> 1) & 1, ($0 >> 2) & 1) }
        for z in 0..<n.z - 1 { for y in 0..<n.y - 1 { for x in 0..<n.x - 1 {
            let v = corners.map { field[id(x + $0.x, y + $0.y, z + $0.z)] }
            guard v.contains(where: { $0 < 0 }), v.contains(where: { $0 >= 0 }) else { continue }
            var sum = V3.zero, count: Float = 0
            for a in 0..<8 { for axis in [1, 2, 4] where a & axis == 0 {
                let b = a | axis
                guard (v[a] < 0) != (v[b] < 0) else { continue }
                let t = v[a] / (v[a] - v[b])
                let pa = V3(Float(corners[a].x), Float(corners[a].y), Float(corners[a].z)), pb = V3(Float(corners[b].x), Float(corners[b].y), Float(corners[b].z))
                sum += simd_mix(pa, pb, V3(repeating: t))
                count += 1
            } }
            var p = pos(x, y, z) + sum / count * cell
            // Two Newton steps put the vertex on the true surface.
            for _ in 0..<2 { p -= s.normal(p) * s.distance(p) * 0.8 }
            vertex[id(x, y, z)] = Int32(out.positions.count)
            out.positions.append(p)
            out.normals.append(s.normal(p))
        } } }

        func quad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, flip: Bool) {
            let q = [a, b, c, d].map { vertex[$0] }
            guard q.allSatisfy({ $0 >= 0 }) else { return }
            let i = q.map { UInt32($0) }
            out.indices += flip ? [i[0], i[2], i[1], i[0], i[3], i[2]] : [i[0], i[1], i[2], i[0], i[2], i[3]]
        }
        for z in 1..<n.z - 1 { for y in 1..<n.y - 1 { for x in 1..<n.x - 1 {
            let here = field[id(x, y, z)] < 0
            if here != (field[id(x + 1, y, z)] < 0) { quad(id(x, y - 1, z - 1), id(x, y, z - 1), id(x, y, z), id(x, y - 1, z), flip: !here) }
            if here != (field[id(x, y + 1, z)] < 0) { quad(id(x - 1, y, z - 1), id(x - 1, y, z), id(x, y, z), id(x, y, z - 1), flip: !here) }
            if here != (field[id(x, y, z + 1)] < 0) { quad(id(x - 1, y - 1, z), id(x, y - 1, z), id(x, y, z), id(x - 1, y, z), flip: !here) }
        } } }

        // Soften the joints along the skin itself, so an arm never pulls on ribs that only happen to be near it.
        var own = out.positions.map(s.owners)
        for _ in 0..<softening {
            var sum = own, n = [Float](repeating: 1, count: own.count)
            for t in stride(from: 0, to: out.indices.count, by: 3) {
                for k in 0..<3 {
                    let a = Int(out.indices[t + k]), b = Int(out.indices[t + (k + 1) % 3])
                    sum[a] += own[b]; sum[b] += own[a]; n[a] += 1; n[b] += 1
                }
            }
            own = zip(sum, n).map { $0 / $1 }
        }
        for (p, o) in zip(out.positions, own) {
            var j = SIMD4<UInt8>(repeating: 0), f = SIMD4<Float>(repeating: 0)
            for (i, e) in s.weights(p, o).enumerated() { j[i] = UInt8(e.0.rawValue); f[i] = e.1 }
            out.joints.append(j)
            out.weights.append(f)
        }
        return out
    }

    // MARK: File

    var data: Data {
        var d = Data()
        func put<T>(_ a: [T]) {
            var n = UInt32(a.count)
            d.append(Data(bytes: &n, count: 4))
        }
        put(positions); put(indices)
        for p in positions + normals { for v in [p.x, p.y, p.z] { withUnsafeBytes(of: Float16(v)) { d.append(contentsOf: $0) } } }
        for j in joints { for i in 0..<4 { d.append(j[i]) } }
        for w in weights { for i in 0..<4 { d.append(UInt8((w[i] * 255).rounded())) } }
        for i in indices { withUnsafeBytes(of: UInt16(i)) { d.append(contentsOf: $0) } }
        return d
    }

    init() {}

    init?(data d: Data) {
        guard d.count > 8 else { return nil }
        func read<T>(_ at: Int, _ t: T.Type) -> T { d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) } }
        let nv = Int(read(0, UInt32.self)), ni = Int(read(4, UInt32.self))
        guard d.count == 8 + nv * (12 + 4 + 4) + ni * 2 else { return nil }
        func vec(_ at: Int) -> V3 { V3(Float(read(at, Float16.self)), Float(read(at + 2, Float16.self)), Float(read(at + 4, Float16.self))) }
        var o = 8
        positions = (0..<nv).map { vec(o + $0 * 6) }; o += nv * 6
        normals = (0..<nv).map { simd_normalize(vec(o + $0 * 6)) }; o += nv * 6
        joints = (0..<nv).map { read(o + $0 * 4, SIMD4<UInt8>.self) }; o += nv * 4
        weights = (0..<nv).map { let w = read(o + $0 * 4, SIMD4<UInt8>.self); let f = SIMD4<Float>(Float(w.x), Float(w.y), Float(w.z), Float(w.w)); return f / f.sum() }; o += nv * 4
        indices = (0..<ni).map { UInt32(read(o + $0 * 2, UInt16.self)) }
    }
}
