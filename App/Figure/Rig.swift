import Foundation
import simd

typealias V3 = SIMD3<Float>

/// The skeleton. Units are metres, Y is up, the figure faces +Z and its left side is +X.
enum Bone: Int, CaseIterable {
    case pelvis, spine, chest, neck, head
    case upperArmL, forearmL, handL, upperArmR, forearmR, handR
    case thighL, shinL, footL, thighR, shinR, footR
    /// For the skin only, so shoulders and hips bend gradually. The first of each turns half as far as the limb, the second all the way but without the limb's twist, the third with half of it.
    case shoulderL, armTopL, armMidL, shoulderR, armTopR, armMidR, hipL, legTopL, legMidL, hipR, legTopR, legMidR
}

enum Body {
    static let hipDrop: Float = 0.04, hipWidth: Float = 0.092
    static let lower: Float = 0.20, upper: Float = 0.30        // pelvis→mid spine→base of neck
    static let shoulderUp: Float = 0.245, shoulderWidth: Float = 0.178
    static let neck: Float = 0.10
    static let upperArm: Float = 0.29, forearm: Float = 0.26, grip: Float = 0.07
    /// Shoulder to grip with a straight arm, a hair short of locked.
    static let arm: Float = upperArm + forearm + grip - 0.003
    static let thigh: Float = 0.43, shin: Float = 0.42, ankle: Float = 0.08
    static let standing: Float = ankle + shin + thigh + hipDrop - 0.004
}

struct Limb: Equatable {
    /// Hand: centre of the grip. Foot: the ankle.
    var at: V3
    /// Which way the elbow or knee points.
    var bend: V3
    /// Hand: where the fingers point (nil follows the forearm). Foot: ignored.
    var aim: V3?
    /// Foot only, degrees. Positive pitch points the toes down.
    var pitch: Float = 0
    var yaw: Float = 0
    /// Hand only: which way the palm faces. Nil leaves that to what it holds.
    var palm: V3?
    /// Hand only, degrees: how far it's turned about the forearm, so that what it holds runs through the fist. `Movement` works it out.
    var turn: Float = 0
}

struct Pose: Equatable {
    var pelvis = V3(0, Body.standing, 0)
    /// Degrees. Positive leans forward; 90 is face down, -90 is on your back.
    var pitch: Float = 0
    var roll: Float = 0
    var yaw: Float = 0
    /// Extra bend of the upper back relative to the pelvis.
    var spine: Float = 0
    var twist: Float = 0
    var neck: Float = 0
    var handL = Limb(at: .zero, bend: V3(0.2, 0, -1))
    var handR = Limb(at: .zero, bend: V3(-0.2, 0, -1))
    var footL = Limb(at: V3(0.11, Body.ankle, 0), bend: V3(0.1, 0, 1), yaw: 8)
    var footR = Limb(at: V3(-0.11, Body.ankle, 0), bend: V3(-0.1, 0, 1), yaw: 8)

    /// Whether the shoulders go up with the arms.
    var rises = true
    /// Metres the shoulders are pulled up toward the ears, with the arms hanging.
    var shrug: Float = 0
    /// Drops the head to the figure's right, such as onto an arm when lying on that side.
    var tilt: Float = 0

    static func mix(_ a: Pose, _ b: Pose, _ t: Float) -> Pose {
        func m(_ x: Float, _ y: Float) -> Float { x + (y - x) * t }
        func limb(_ x: Limb, _ y: Limb) -> Limb {
            var aim: V3? = x.aim == nil && y.aim == nil ? nil : simd_mix(x.aim ?? y.aim!, y.aim ?? x.aim!, V3(repeating: t))
            // Halfway between opposite directions there is none.
            if let a = aim, simd_length(a) < 1e-3 { aim = y.aim ?? x.aim }
            return Limb(at: simd_mix(x.at, y.at, V3(repeating: t)), bend: simd_mix(x.bend, y.bend, V3(repeating: t)), aim: aim, pitch: m(x.pitch, y.pitch), yaw: m(x.yaw, y.yaw), palm: t < 0.5 ? x.palm : y.palm, turn: m(x.turn, y.turn))
        }
        var p = Pose(pelvis: simd_mix(a.pelvis, b.pelvis, V3(repeating: t)), pitch: m(a.pitch, b.pitch), roll: m(a.roll, b.roll), yaw: m(a.yaw, b.yaw),
                    spine: m(a.spine, b.spine), twist: m(a.twist, b.twist), neck: m(a.neck, b.neck),
                    handL: limb(a.handL, b.handL), handR: limb(a.handR, b.handR), footL: limb(a.footL, b.footL), footR: limb(a.footR, b.footR), rises: a.rises && b.rises, shrug: m(a.shrug, b.shrug), tilt: m(a.tilt, b.tilt))
        // A body that turns around feet it stands on with straight legs goes in an arc too, like a push-up's.
        var push = V3.zero, legs: Float = 0
        for (side, x, y) in [(Float(1), a.footL, b.footL), (-1, a.footR, b.footR)] where simd_distance(x.at, y.at) < 1e-3 {
            let lu = simd_distance(a.hip(side), x.at), lv = simd_distance(b.hip(side), y.at)
            guard min(lu, lv) > (Body.thigh + Body.shin) * 0.985 else { continue }
            let d = p.hip(side) - x.at
            push += simd_normalize(d) * (m(lu, lv) - simd_length(d)); legs += 1
        }
        if legs > 0 { p.pelvis += push / legs }
        p.handL.at = p.swing(1, a, b, a.handL, b.handL, t) ?? p.handL.at
        p.handR.at = p.swing(-1, a, b, a.handR, b.handR, t) ?? p.handR.at
        p.footL.at = p.kick(1, a, b, a.footL, b.footL, t) ?? p.footL.at
        p.footR.at = p.kick(-1, a, b, a.footR, b.footR, t) ?? p.footR.at
        return p
    }

    /// An arm that's straight at both ends stays straight on the way: the hand swings around the shoulder instead of cutting the corner, which would fold the elbow.
    private func swing(_ side: Float, _ a: Pose, _ b: Pose, _ x: Limb, _ y: Limb, _ t: Float) -> V3? {
        guard simd_distance(x.at, y.at) > 1e-3 else { return nil }
        let aim = (side > 0 ? handL : handR).aim.map(simd_normalize)
        // The arm itself ends at the wrist when the hand points its own way.
        func way(_ p: Pose, _ l: Limb) -> V3 { let end = l.at - (aim == nil ? .zero : simd_normalize(l.aim ?? x.aim ?? y.aim!) * Body.grip); return end - p.shoulder(side, reaching: end - p.shoulder(side)) }
        let u = way(a, x), v = way(b, y), long = Body.arm - (aim == nil ? 0 : Body.grip), lu = simd_length(u), lv = simd_length(v)
        guard min(lu, lv) > long * 0.9, let to = Self.arc(u, v, t) else { return nil }
        return shoulder(side, reaching: to) + to + (aim ?? .zero) * Body.grip
    }

    /// So does a leg that's lifted. One that steps from place to place bends, or it would go through the floor.
    private func kick(_ side: Float, _ a: Pose, _ b: Pose, _ x: Limb, _ y: Limb, _ t: Float) -> V3? {
        guard simd_distance(x.at, y.at) > 1e-3, abs(x.at.y - y.at.y) > 0.05 else { return nil }
        let u = x.at - a.hip(side), v = y.at - b.hip(side), long = Body.thigh + Body.shin
        guard min(simd_length(u), simd_length(v)) > long * 0.97, let half = Self.arc(u, v, 0.5), (a.hip(side) + b.hip(side)).y / 2 + half.y > min(x.at.y, y.at.y) - 0.02 else { return nil }
        // The knee gives a few millimetres, so a foot that stood on the floor comes off it instead of dragging.
        let give = min(x.at.y, y.at.y) < Body.ankle + 0.02 ? 0.005 * min(1, 30 * t * (1 - t)) : 0
        return Self.arc(u, v, t).map { hip(side) + $0 * (1 - give) }
    }

    /// From one direction to the other around the joint they start from, as long as each is.
    private static func arc(_ u: V3, _ v: V3, _ t: Float) -> V3? {
        let lu = simd_length(u), lv = simd_length(v), l = lu + (lv - lu) * t
        if abs(u.x - v.x) < 0.03 {
            // Straight forward or back: a grip keeps its width.
            let out = u.x + (v.x - u.x) * t, r = max(0, l * l - out * out).squareRoot(), from = atan2(u.z, -u.y)
            var turn = atan2(v.z, -v.y) - from
            if turn > .pi { turn -= 2 * .pi } else if turn < -.pi { turn += 2 * .pi }
            return V3(out, -cos(from + turn * t) * r, sin(from + turn * t) * r)
        }
        let p = u / lu, q = v / lv, angle = acos(simd_clamp(simd_dot(p, q), -1, 1))
        guard angle > 1e-3, angle < 3.1 else { return nil }
        return (p * sin((1 - t) * angle) + q * sin(t * angle)) / sin(angle) * l
    }

    /// Where the thigh begins.
    func hip(_ side: Float) -> V3 { pelvisFrame.point(V3(Body.hipWidth * side, -Body.hipDrop, 0)) }
}

struct Frame { var origin: V3; var rotation: simd_quatf
    /// Every number in it is one. SceneKit can't draw what's placed at one that isn't.
    var isReal: Bool { simd_length_squared(origin).isFinite && simd_length_squared(rotation.vector).isFinite }
    var matrix: simd_float4x4 {
        var m = simd_float4x4(rotation)
        m.columns.3 = SIMD4(origin, 1)
        return m
    }
    func point(_ p: V3) -> V3 { origin + rotation.act(p) }
}

struct Skeleton {
    var bones: [Frame]
    /// How far any hand or foot is from where the pose asked for it. Should be ~0.
    var error: Float
    subscript(b: Bone) -> Frame { bones[b.rawValue] }
    var isReal: Bool { bones.allSatisfy(\.isReal) }
}

/// Some direction at a right angle to this one.
private func square(_ d: V3) -> V3 { simd_normalize(simd_cross(d, abs(d.x) < 0.99 ? V3(1, 0, 0) : V3(0, 0, 1))) }

private func quat(_ degrees: Float, _ axis: V3) -> simd_quatf { simd_quatf(angle: degrees * .pi / 180, axis: axis) }

/// Orientation whose Y runs along `dir` and whose Z leans toward `front`.
private func basis(_ dir: V3, _ front: V3) -> simd_quatf {
    let y = simd_normalize(dir)
    var z = front - y * simd_dot(front, y)
    if simd_length(z) < 1e-4 { z = square(y) }
    z = simd_normalize(z)
    return simd_quatf(simd_float3x3(simd_cross(y, z), y, z))
}

/// Orientation whose Y runs along `dir`, turned about the elbow's or knee's own hinge. Leaning toward where the joint points instead would spin the limb half a turn when it passes that direction.
private func basis(_ dir: V3, hinge: V3) -> simd_quatf {
    let y = simd_normalize(dir)
    return simd_quatf(simd_float3x3(hinge, y, simd_cross(hinge, y)))
}

private func twoBone(_ root: V3, _ target: V3, _ a: Float, _ b: Float, bend: V3) -> (mid: V3, end: V3, hinge: V3) {
    let to = target - root
    let far = simd_length(to)
    let d = min(max(far, abs(a - b) + 1e-3), a + b - 1e-3)
    let dir = far > 1e-5 ? to / far : V3(0, -1, 0)
    var side = bend - dir * simd_dot(bend, dir)
    side = simd_length(side) > 1e-4 ? simd_normalize(side) : square(dir)
    let along = (a * a - b * b + d * d) / (2 * d)
    let out = max(0, a * a - along * along).squareRoot()
    return (root + dir * along + side * out, root + dir * d, simd_cross(dir, side))
}

extension Pose {
    private var torso: (pelvis: simd_quatf, spine: simd_quatf, chest: simd_quatf, mid: V3, neck: V3) {
        let p = quat(yaw, V3(0, 1, 0)) * quat(roll, V3(0, 0, 1)) * quat(pitch, V3(1, 0, 0))
        let s = p * quat(spine * 0.5, V3(1, 0, 0)) * quat(twist * 0.5, V3(0, 1, 0))
        let c = p * quat(spine, V3(1, 0, 0)) * quat(twist, V3(0, 1, 0))
        let mid = pelvis + s.act(V3(0, Body.lower, 0))
        return (p, s, c, mid, mid + c.act(V3(0, Body.upper, 0)))
    }

    /// Where the left (side 1) or right (side -1) shoulder is, for placing hands relative to the body.
    func shoulder(_ side: Float) -> V3 {
        let t = torso
        return t.mid + t.chest.act(V3((Body.shoulderWidth - shrug * 0.2) * side, Body.shoulderUp - 0.05 + shrug, 0))
    }
    /// How far a shoulder has risen, up and a little in, for an upper arm that points this way. It starts at shoulder height and is all there just short of straight up.
    private func lift(_ side: Float, _ way: V3) -> V3 {
        guard rises else { return .zero }
        let chest = torso.chest
        return chest.act(V3(-0.014 * side, 0.045, 0) * simd_smoothstep(0, 0.95, simd_dot(simd_normalize(way), chest.act(V3(0, 1, 0)))))
    }
    /// Where that shoulder is once the arm reaches this far from its resting place. With the hand close by, the upper arm still hangs, so nothing rises.
    func shoulder(_ side: Float, reaching way: V3) -> V3 {
        let far = simd_length(way)
        return far < 1e-4 ? shoulder(side) : shoulder(side) + lift(side, way) * simd_smoothstep(0.36, 0.53, far)
    }
    /// Where the grip is with that arm straight, pointing this way.
    func long(_ side: Float, _ way: V3) -> V3 { let w = simd_normalize(way) * Body.arm; return shoulder(side, reaching: w) + w }
    /// Where a straight arm hangs, or reaches up, to be this far out and forward.
    func long(_ side: Float, x: Float, z: Float, up: Bool = false) -> V3 {
        var s = shoulder(side), at = s
        // The shoulder rises with the arm, which then has to point a little differently.
        for _ in 0..<4 {
            let a = x * side - s.x, b = z - s.z
            at = V3(x * side, s.y + max(0, Body.arm * Body.arm - a * a - b * b).squareRoot() * (up ? 1 : -1), z)
            s = shoulder(side, reaching: at - s)
        }
        return at
    }
    var chestFrame: Frame { let t = torso; return Frame(origin: t.mid, rotation: t.chest) }
    var pelvisFrame: Frame { Frame(origin: pelvis, rotation: torso.pelvis) }

    func solve() -> Skeleton {
        var out = [Frame](repeating: Frame(origin: .zero, rotation: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)), count: Bone.allCases.count)
        var error: Float = 0
        let t = torso
        out[Bone.pelvis.rawValue] = Frame(origin: pelvis, rotation: t.pelvis)
        out[Bone.spine.rawValue] = Frame(origin: pelvis, rotation: t.spine)
        // In a shrug the skin over the ribs goes up with the shoulders and the neck stays, or the shoulders would come to a point.
        out[Bone.chest.rawValue] = Frame(origin: t.mid + t.chest.act(V3(0, shrug * 0.8, 0)), rotation: t.chest)
        let n = t.chest * quat(tilt * 0.5, V3(0, 0, 1)) * quat(neck * 0.5, V3(1, 0, 0)), h = t.chest * quat(tilt, V3(0, 0, 1)) * quat(neck, V3(1, 0, 0))
        out[Bone.neck.rawValue] = Frame(origin: t.neck, rotation: n)
        out[Bone.head.rawValue] = Frame(origin: t.neck + n.act(V3(0, Body.neck, 0)), rotation: h)

        for (side, hand, ids) in [(Float(1), handL, [Bone.upperArmL, .forearmL, .handL]), (-1, handR, [.upperArmR, .forearmR, .handR])] {
            var root = shoulder(side)
            // Which way the upper arm goes says how far the shoulder rises.
            let first = twoBone(root, hand.aim.map { hand.at - simd_normalize($0) * Body.grip } ?? hand.at, Body.upperArm, hand.aim == nil ? Body.forearm + Body.grip : Body.forearm, bend: hand.bend)
            root += lift(side, first.mid - root)
            // The hand reaches past the wrist, so aim the wrist short of the grip.
            var wrist: V3
            var mid: V3, hinge: V3
            if let aim = hand.aim {
                wrist = hand.at - simd_normalize(aim) * Body.grip
                (mid, wrist, hinge) = twoBone(root, wrist, Body.upperArm, Body.forearm, bend: hand.bend)
                let tip = wrist + simd_normalize(aim) * Body.grip
                error = max(error, simd_distance(tip, hand.at))
                out[ids[2].rawValue] = Frame(origin: wrist, rotation: basis(-aim, -hand.bend) * quat(hand.turn, V3(0, 1, 0)))
            } else {
                let end: V3
                (mid, end, hinge) = twoBone(root, hand.at, Body.upperArm, Body.forearm + Body.grip, bend: hand.bend)
                error = max(error, simd_distance(end, hand.at))
                wrist = mid + simd_normalize(end - mid) * Body.forearm
                out[ids[2].rawValue] = Frame(origin: wrist, rotation: basis(wrist - end, hinge: hinge) * quat(hand.turn, V3(0, 1, 0)))
            }
            // Limb bones point their Y back up the limb, matching the rest pose.
            out[ids[0].rawValue] = Frame(origin: root, rotation: basis(root - mid, hinge: hinge))
            out[ids[1].rawValue] = Frame(origin: mid, rotation: basis(mid - wrist, hinge: hinge))
        }
        for (side, foot, ids) in [(Float(1), footL, [Bone.thighL, .shinL, .footL]), (-1, footR, [.thighR, .shinR, .footR])] {
            let root = pelvis + t.pelvis.act(V3(Body.hipWidth * side, -Body.hipDrop, 0))
            let (mid, end, hinge) = twoBone(root, foot.at, Body.thigh, Body.shin, bend: foot.bend)
            error = max(error, simd_distance(end, foot.at))
            out[ids[0].rawValue] = Frame(origin: root, rotation: basis(root - mid, hinge: -hinge))
            out[ids[1].rawValue] = Frame(origin: mid, rotation: basis(mid - end, hinge: -hinge))
            out[ids[2].rawValue] = Frame(origin: end, rotation: quat(foot.yaw * side, V3(0, 1, 0)) * quat(foot.pitch, V3(1, 0, 0)))
        }
        for (limb, half, top, middle, from) in Self.joints {
            let parent = from == .chest ? t.chest : t.pelvis, f = out[limb.rawValue]
            let was = Self.restWay[limb]!, way = parent.inverse.act(f.rotation.act(V3(0, -1, 0)))
            let swing = simd_dot(was, way) < -0.9999 ? simd_quatf(angle: .pi, axis: V3(0, 0, 1)) : simd_quatf(from: was, to: way)
            out[half.rawValue] = Frame(origin: f.origin, rotation: parent * simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), swing, 0.5))
            // What's left after the swing is a turn about the limb itself.
            var left = (parent * swing * Self.restTurn[limb]!).inverse * f.rotation
            if left.real < 0 { left = simd_quatf(vector: -left.vector) }
            out[top.rawValue] = Frame(origin: f.origin, rotation: parent * swing)
            out[middle.rawValue] = Frame(origin: f.origin, rotation: parent * swing * Self.restTurn[limb]! * simd_slerp(simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), left, 0.5))
        }
        return Skeleton(bones: out, error: error)
    }

    private static let joints: [(Bone, Bone, Bone, Bone, Bone)] = [(.upperArmL, .shoulderL, .armTopL, .armMidL, .chest), (.upperArmR, .shoulderR, .armTopR, .armMidR, .chest),
                                                                   (.thighL, .hipL, .legTopL, .legMidL, .pelvis), (.thighR, .hipR, .legTopR, .legMidR, .pelvis)]
    /// Which way each limb points in the stance the skin was modelled in.
    private static let restWay: [Bone: V3] = {
        var out: [Bone: V3] = [:]
        for side: Float in [1, -1] {
            out[side > 0 ? .upperArmL : .upperArmR] = simd_normalize(V3(0.62 * side, -0.78, 0))
            let hip = bind.pelvis + V3(Body.hipWidth * side, -Body.hipDrop, 0), foot = V3(0.15 * side, Body.ankle, 0)
            out[side > 0 ? .thighL : .thighR] = simd_normalize(twoBone(hip, foot, Body.thigh, Body.shin, bend: V3(0, 0, 1)).mid - hip)
        }
        return out
    }()

    private static let restTurn: [Bone: simd_quatf] = Dictionary(uniqueKeysWithValues: restWay.map { ($0, basis(-$1, V3(0, 0, 1))) })

    /// The neutral stance the skin was modelled in: arms a little out, feet apart.
    static let bind: Pose = {
        var p = Pose()
        for side: Float in [1, -1] {
            let s = p.shoulder(side)
            let dir = simd_normalize(V3(0.62 * side, -0.78, 0))
            let hand = Limb(at: s + dir * (Body.upperArm + Body.forearm + Body.grip - 0.0012), bend: V3(0, 0, -1))
            let foot = Limb(at: V3(0.15 * side, Body.ankle, 0), bend: V3(0, 0, 1))
            if side > 0 { p.handL = hand; p.footL = foot } else { p.handR = hand; p.footR = foot }
        }
        p.pelvis.y = Body.standing - 0.006
        return p
    }()
}
