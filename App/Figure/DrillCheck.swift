import Foundation
import simd

/// Checks an animation the coach drew before anyone sees it, and says what's wrong in words the coach can act on.
/// Every limit is set so that all of the app's own exercises pass (`MovementCheckTests`).
struct DrillCheck {
    struct Finding { var kind: String, amount: Float, text: String }

    let movement: Movement
    private(set) var findings: [Finding] = []
    var problems: [String] { findings.map(\.text) }

    /// How far off each thing may be.
    enum Allowed {
        static let reach: Float = 0.025, floor: Float = 0.03, solid: Float = 0.035, flesh: Float = 0.05, contact: Float = 0.045
        static let knee: Float = 158, elbow: Float = 158, hipBend: Float = 156, hipBack: Float = 42, hipOut: Float = 78, ankleUp: Float = 54, ankleDown: Float = 72
        static let spine: ClosedRange<Float> = -40...85, neck: ClosedRange<Float> = -55...60, twist: Float = 65, shoulderBack: Float = 75
        static let speed: Float = 6.5, balance: Float = 0.16, slide: Float = 0.04, weight: Float = 0.032, snap: Float = 14, bow: Float = 22
    }

    private struct Capsule { var name: String, a: V3, b: V3, r: Float }

    /// `held` when the exercise is a position to stay in.
    init(_ m: Movement) { self.init(solidsOf: m); run() }

    /// Only the equipment, without looking at the poses.
    init(solidsOf m: Movement) {
        movement = m
        solids = m.props.flatMap(\.solids)
    }
    private let solids: [Solid]

    // MARK: Looking at the whole loop

    private mutating func run() {
        let m = movement
        guard m.keys.count > 0 else { return add("empty", 1, "There are no keys.") }
        if m.keys.count == m.through.count { add("stops", 1, "At least one key has to be a stop, without through.") }
        if m.duration < 0.6 || m.duration > 24 { add("length", 1, "The whole loop takes \(n(m.duration)) s. Keep it between 0.6 and 24.") }
        // Every key, and what happens in between.
        var t: Float = 0, moments: [(at: String, time: Double, key: Int?)] = []
        for (i, k) in m.keys.enumerated() {
            let from = (i + m.keys.count - 1) % m.keys.count
            for f: Float in [0.25, 0.5, 0.75] { moments.append(("between key \(from + 1) and key \(i + 1)", Double(t + k.seconds * f), nil)) }
            t += k.seconds
            moments.append(("in key \(i + 1)", Double(t) - (i == m.keys.count - 1 ? 0.0005 : 0), i))
        }
        for x in moments {
            let p = x.key.map { m.keys[$0].pose } ?? m.pose(at: x.time)
            guard p.solve().isReal else { add("real", 9, "The pose can't be worked out \(x.at). Give every elbow, knee and fingers a clear direction that isn't the way that arm or leg points."); continue }
            look(p, x.at, key: x.key)
        }
        motion()
        // The worst of each kind is enough to act on.
        var worst: [String: Finding] = [:]
        for f in findings where f.amount > (worst[f.kind]?.amount ?? -1) { worst[f.kind] = f }
        findings = worst.values.sorted { $0.amount > $1.amount }
    }

    private mutating func add(_ kind: String, _ amount: Float, _ text: String) { findings.append(Finding(kind: kind, amount: amount, text: text)) }
    private func n(_ x: Float) -> String { String(format: "%.2f", x) }
    private func cm(_ x: Float) -> String { "\(max(1, Int((x * 100).rounded()))) cm" }
    private func at(_ v: V3) -> String { "[\(n(v.x)), \(n(v.y)), \(n(v.z))]" }
    private static func angle(_ a: V3, _ b: V3) -> Float { acos(simd_clamp(simd_dot(simd_normalize(a), simd_normalize(b)), -1, 1)) * 180 / .pi }

    // MARK: One moment

    private mutating func look(_ p: Pose, _ when: String, key: Int?) {
        let s = p.solve(), pelvis = s[.pelvis], chest = s[.chest]
        func side(_ f: Float) -> String { f > 0 ? "left" : "right" }

        // Hands and feet get to where they were put.
        for f: Float in [1, -1] {
            let hand = f > 0 ? p.handL : p.handR, sh = s[f > 0 ? .upperArmL : .upperArmR].origin, wrist = hand.aim.map { hand.at - simd_normalize($0) * Body.grip } ?? hand.at
            let far = simd_distance(sh, wrist), most = Body.upperArm + Body.forearm + (hand.aim == nil ? Body.grip : 0)
            if far > most + Allowed.reach { add("reach-hand-\(f)", far - most, "The \(side(f)) hand can't reach its target \(when): it is \(cm(far - most)) too far. That shoulder is at \(at(sh)) and the arm is \(n(most)) long. Move the hand closer or move the body.") }
            let foot = f > 0 ? p.footL : p.footR, hip = pelvis.point(V3(Body.hipWidth * f, -Body.hipDrop, 0)), leg = simd_distance(hip, foot.at)
            if leg > Body.thigh + Body.shin + Allowed.reach { add("reach-foot-\(f)", leg - Body.thigh - Body.shin, "The \(side(f)) leg is too short \(when) by \(cm(leg - Body.thigh - Body.shin)). That hip joint is at \(at(hip)), the ankle target at \(at(foot.at)), and the leg is \(n(Body.thigh + Body.shin)) long. Lower or move the hips, or bring the foot closer.") }
        }

        // Joints.
        func limit(_ kind: String, _ is: Float, _ max: Float, _ words: String) { if `is` > max { add(kind, (`is` - max) / 90, "\(words) \(when): \(Int(`is`))°, and \(Int(max))° is the most.") } }
        for (f, arm, fore, thigh, shin, foot, limb) in [(Float(1), Bone.upperArmL, Bone.forearmL, Bone.thighL, Bone.shinL, Bone.footL, p.footL), (-1, .upperArmR, .forearmR, .thighR, .shinR, .footR, p.footR)] {
            let elbow = s[fore].origin, wrist = s[f > 0 ? .handL : .handR].origin, knee = s[shin].origin, ankle = s[foot].origin, hip = s[thigh].origin
            limit("elbow-\(f)", 180 - Self.angle(s[arm].origin - elbow, wrist - elbow), Allowed.elbow, "The \(side(f)) elbow is folded too far")
            limit("knee-\(f)", 180 - Self.angle(hip - knee, ankle - knee), Allowed.knee, "The \(side(f)) knee is folded too far")
            let d = pelvis.rotation.inverse.act(simd_normalize(knee - hip))
            // Forward is a bend at the hip, back is reaching the leg behind.
            let bend = atan2(simd_length(V3(0, 0, d.z)), -d.y) * 180 / .pi, out = asin(simd_clamp(d.x * f, -1, 1)) * 180 / .pi
            if d.z > 0 { limit("hip-\(f)", bend, Allowed.hipBend, "The \(side(f)) thigh is folded too far into the body") } else if d.y < 0.9 { limit("hipback-\(f)", bend, Allowed.hipBack, "The \(side(f)) thigh goes too far behind the body") }
            limit("hipout-\(f)", out, Allowed.hipOut, "The \(side(f)) leg is too far out to the side")
            limit("hipin-\(f)", -out, 45, "The \(side(f)) leg crosses too far over")
            // A knee bends one way: the shin goes behind the thigh, never in front of it.
            if 180 - Self.angle(hip - knee, ankle - knee) > 12 {
                let front = pelvis.rotation.act(V3(0, 0, 1)), points = simd_normalize(knee - (hip + ankle) / 2), up = pelvis.rotation.act(V3(0, 1, 0))
                // With the hip well bent the front of the thigh faces up the body.
                if simd_dot(points, front) < -0.35, simd_dot(points, up) < 0.25 { add("kneeway-\(f)", 0.8, "The \(side(f)) knee points backwards \(when). Set knee to the way the kneecap should point, for example [0, 0, 1] when standing.") }
            }
            let toe = s[foot].rotation.act(V3(0, 0, 1)), shinWay = simd_normalize(ankle - knee), lift = 90 - Self.angle(toe, shinWay)
            limit("ankleup-\(f)", -lift, Allowed.ankleUp, "The \(side(f)) foot is bent up too far for its shin")
            limit("ankledown-\(f)", lift, Allowed.ankleDown + 18, "The \(side(f)) foot is pointed too far for its shin")
            _ = limb
            let upper = chest.rotation.inverse.act(simd_normalize(elbow - s[arm].origin))
            if upper.z < 0, upper.y < 0.2 { limit("shoulder-\(f)", asin(simd_clamp(-upper.z, 0, 1)) * 180 / .pi, Allowed.shoulderBack, "The \(side(f)) upper arm goes too far behind the back") }
        }
        if !Allowed.spine.contains(p.spine) { add("spine", 1, "spine is \(Int(p.spine))° \(when). Keep it between \(Int(Allowed.spine.lowerBound)) and \(Int(Allowed.spine.upperBound)).") }
        if !Allowed.neck.contains(p.neck) { add("neck", 1, "neck is \(Int(p.neck))° \(when). Keep it between \(Int(Allowed.neck.lowerBound)) and \(Int(Allowed.neck.upperBound)).") }
        if abs(p.twist) > Allowed.twist { add("twist", 1, "twist is \(Int(p.twist))° \(when). \(Int(Allowed.twist))° is the most either way.") }

        // Nothing goes through anything.
        let parts = Self.parts(s)
        for c in parts { for x in [c.a, c.b, (c.a + c.b) / 2] {
            // How far the part would be squashed.
            if c.r - x.y > Allowed.floor + (c.name.contains("foot") ? 0.02 : 0) { add("floor-\(c.name)", c.r - x.y, "The \(c.name) is \(cm(c.r - x.y)) under the floor \(when), at \(at(x)). The floor is y = 0.") }
            for o in solids {
                let q = o.local(x), inside = simd_min(q - o.low, o.high - q), least = min(inside.x, inside.y, inside.z)
                // Skin presses into a pad a little; the middle of a limb never gets inside one.
                let sunk = least + c.r
                if least > -c.r, simd_length(simd_max(V3(repeating: 0), -inside)) < c.r, !(o.name == "block" && c.name.contains("foot")), sunk > Allowed.solid + c.r * 0.45 { add("solid-\(o.name)-\(c.name)", sunk, "The \(c.name) goes into the \(o.name) \(when), at \(at(x)). The \(o.name) runs from \(at(o.low)) to \(at(o.high)).") }
            }
            for case .wall(let z) in movement.props {
                let deep = z > 0 ? x.z + c.r - z : z + c.r - x.z
                if deep > Allowed.solid + c.r * 0.3 { add("wall-\(c.name)", deep, "The \(c.name) goes into the wall \(when). The wall is at z = \(n(z)), \(z > 0 ? "in front of" : "behind") the figure.") }
            }
        } }
        func cross(_ a: String, _ b: String, _ spare: Float = Allowed.flesh) {
            for x in parts where x.name.hasSuffix(a) { for y in parts where y.name.hasSuffix(b) && y.name != x.name {
                let deep = x.r + y.r - Self.gap(x, y)
                if deep > spare { add("through-\([x.name, y.name].sorted().joined(separator: "-"))", deep, "The \(x.name) goes \(cm(deep)) into the \(y.name) \(when), near \(at((x.a + x.b) / 2)).") }
            } }
        }
        cross("hand", "head"); cross("forearm", "head"); cross("hand", "chest"); cross("forearm", "chest", 0.07); cross("hand", "hips", 0.07); cross("forearm", "hips", 0.07)
        cross("hand", "thigh"); cross("hand", "shin"); cross("forearm", "thigh"); cross("forearm", "shin"); cross("shin", "shin"); cross("foot", "shin", 0.06); cross("foot", "foot"); cross("thigh", "thigh", 0.075); cross("shin", "head"); cross("thigh", "head"); cross("forearm", "forearm")

        gear(p, s, parts, when)
        if let key, !movement.airborne.contains(key) { ground(p, s, when) }
    }

    private static func parts(_ s: Skeleton) -> [Capsule] {
        var out = [Capsule(name: "head", a: s[.head].point(V3(0, 0.07, 0.01)), b: s[.head].point(V3(0, 0.13, 0.01)), r: 0.085),
                   Capsule(name: "chest", a: s[.chest].point(V3(0, 0.04, 0)), b: s[.chest].point(V3(0, 0.2, 0)), r: 0.11),
                   Capsule(name: "hips", a: s[.pelvis].point(V3(0, 0.0, 0)), b: s[.pelvis].point(V3(0, 0.08, 0)), r: 0.11)]
        for (n, arm, fore, hand, thigh, shin, foot) in [("left", Bone.upperArmL, Bone.forearmL, Bone.handL, Bone.thighL, Bone.shinL, Bone.footL), ("right", .upperArmR, .forearmR, .handR, .thighR, .shinR, .footR)] {
            let wrist = s[hand].origin
            out += [Capsule(name: "\(n) upper arm", a: simd_mix(s[arm].origin, s[fore].origin, V3(repeating: 0.4)), b: s[fore].origin, r: 0.036), Capsule(name: "\(n) forearm", a: simd_mix(s[fore].origin, wrist, V3(repeating: 0.15)), b: wrist, r: 0.036),
                    Capsule(name: "\(n) hand", a: s[hand].point(V3(0, -Body.grip, 0)), b: s[hand].point(V3(0, -Body.grip, 0)), r: 0.036),
                    Capsule(name: "\(n) thigh", a: simd_mix(s[thigh].origin, s[shin].origin, V3(repeating: 0.25)), b: s[shin].origin, r: 0.062),
                    Capsule(name: "\(n) shin", a: s[shin].origin, b: s[foot].origin, r: 0.047),
                    Capsule(name: "\(n) foot", a: s[foot].point(V3(0, -0.045, -0.03)), b: s[foot].point(V3(0, -0.055, 0.14)), r: 0.027)]
        }
        return out
    }

    /// The shortest way from one line to another.
    private static func gap(_ x: Capsule, _ y: Capsule) -> Float {
        let d1 = x.b - x.a, d2 = y.b - y.a, r = x.a - y.a, a = simd_dot(d1, d1), e = simd_dot(d2, d2), f = simd_dot(d2, r)
        var s: Float = 0, t: Float = 0
        if a < 1e-8, e < 1e-8 { return simd_length(r) }
        if a < 1e-8 { t = simd_clamp(f / e, 0, 1) } else {
            let c = simd_dot(d1, r)
            if e < 1e-8 { s = simd_clamp(-c / a, 0, 1) } else {
                let b = simd_dot(d1, d2), den = a * e - b * b
                s = den > 1e-8 ? simd_clamp((b * f - c * e) / den, 0, 1) : 0
                t = (b * s + f) / e
                if t < 0 { t = 0; s = simd_clamp(-c / a, 0, 1) } else if t > 1 { t = 1; s = simd_clamp((b - c) / a, 0, 1) }
            }
        }
        return simd_distance(x.a + d1 * s, y.a + d2 * t)
    }

    // MARK: Equipment

    private mutating func gear(_ p: Pose, _ s: Skeleton, _ parts: [Capsule], _ when: String) {
        let l = p.handL.at, r = p.handR.at, wide = simd_distance(l, r)
        for prop in movement.props {
            switch prop {
            case .barbell(let plates):
                let tilt = max(abs(l.y - r.y), abs(l.z - r.z))
                if tilt > 0.03 { add("bar-level", tilt, "The bar isn't level \(when): the hands differ by \(cm(tilt)) in height or depth. Both hands are on one straight bar along x.") }
                if wide < 0.06 || wide > 1.15 { add("bar-grip", 0.5, "The hands are \(cm(wide)) apart on the bar \(when). Keep them between 6 cm and 1.15 m.") }
                let m = (l + r) / 2, half: Float = plates ? 0.75 : 0.48, bar = Capsule(name: "bar", a: m - V3(half, 0, 0), b: m + V3(half, 0, 0), r: 0.013)
                for c in parts where !c.name.hasSuffix("hand") && !c.name.hasSuffix("forearm") {
                    let deep = c.r + bar.r - Self.gap(c, bar)
                    if deep > Allowed.flesh { add("bar-\(c.name)", deep, "The bar goes \(cm(deep)) into the \(c.name) \(when). The bar is at y \(n(m.y)), z \(n(m.z)).") }
                }
                if plates, m.y < 0.21 - Allowed.solid { add("bar-floor", 0.21 - m.y, "The plates are under the floor \(when). With plates on, the bar can't be lower than y = 0.21.") }
            case .barbellOnBack:
                if max(abs(l.y - r.y), abs(l.z - r.z)) > 0.03 { add("bar-level", 0.3, "The bar isn't level \(when). Both hands are on one straight bar along x.") }
                let d = s[.chest].rotation.inverse.act((l + r) / 2 - s[.chest].origin)
                if abs(d.y - 0.215) > 0.09 || abs(d.z + 0.115) > 0.07 { add("bar-back", 0.4, "The bar isn't on the upper back \(when). Put the hands at from: chest, [0.34, 0.215, -0.115].") }
            case .overheadBar(let y, let z):
                for (n, h) in [("left", l), ("right", r)] { let off = simd_length(V3(0, h.y - y, h.z - z)); if off > 0.03, off < 0.35 { add("pullup-\(n)", off, "The \(n) hand is \(cm(off)) off the pull-up bar \(when). The bar is at y \(self.n(y)), z \(self.n(z)).") } }
            case .kettlebell(.some): break
            case .kettlebell, .goblet, .ball:
                let most: Float = prop == .ball ? 0.32 : 0.2
                if wide > most { add("together", wide - most, "Both hands hold one weight, but they are \(cm(wide)) apart \(when).") }
            case .landmine(let from, let hand):
                let h = hand == "left" ? l : hand == "right" ? r : (l + r) / 2, d = simd_distance(from, h)
                if hand == nil, wide > 0.2 { add("together", wide - 0.2, "Both hands hold the end of the landmine bar, but they are \(cm(wide)) apart \(when).") }
                if d < 1.88 || d > 2.2 { add("landmine", abs(d - 2.04), "The hand is \(n(d)) m from the landmine's pivot \(when). The sleeve you hold is 1.9 to 2.18 m along the bar.") }
            case .band(let band): stretch(band, p, s, parts, when)
            case .cable(let c):
                let run = c.run(p, s), on: [String] = switch c.to?.part { case .leftHand: ["left hand", "left forearm"]; case .rightHand: ["right hand", "right forearm"]; case .leftAnkle: ["left shin", "left foot"]; case .rightAnkle: ["right shin", "right foot"]; case .some: []; case nil: ["left hand", "right hand", "left forearm", "right forearm"] }
                let empty = c.to == nil && c.end == nil && !movement.props.contains { switch $0 { case .barbell, .goblet, .kettlebell, .ball: true; case .rod(let a, let b, _): a.part != nil && b.part != nil; default: false } }
                if empty { add("cable-end", 0.9, wide > 0.1 ? "The cable ends in the air between the hands. Say what's on its end: a short_bar, or end rope, handle or close_handle." : "Nothing is on the cable's end. Add a short_bar, or give it an end: rope, handle or close_handle.") }
                if c.end == .rope, wide > 0.4 { add("rope", wide - 0.4, "The hands are \(cm(wide)) apart on the rope \(when), and it only opens to 40 cm. Bring them closer.") }
                if c.end == .closeHandle, wide > 0.26 { add("close", wide - 0.26, "The hands are \(cm(wide)) apart on the close handle \(when). Its two grips are about 15 cm apart.") }
                for (a, b) in [run.line] + run.soft { thin("cable", a, b, parts, on, when) }
            default: break
            }
            for w in Self.weights(prop, p, s) { for c in Self.flesh(s) where !w.held.contains(where: c.name.hasPrefix) {
                let deep = c.r + w.r - Self.gap(c, w.shape)
                if deep > Allowed.weight { add("weight-\(w.shape.name)-\(c.name)", deep, "The \(w.shape.name) goes \(cm(deep)) into the \(c.name) \(when), near \(at((w.shape.a + w.shape.b) / 2)). Move the hand, or turn the handle with palm.") }
            } }
        }
    }

    /// The heavy ends of what's in the hands, and whose hands those are.
    private static func weights(_ prop: Prop, _ p: Pose, _ s: Skeleton) -> [(shape: Capsule, r: Float, held: [String])] {
        func bell(_ at: V3, _ way: V3, _ name: String, _ held: [String]) -> [(shape: Capsule, r: Float, held: [String])] {
            [Float(1), -1].map { e in (Capsule(name: name, a: at + way * 0.08 * e, b: at + way * 0.11 * e, r: 0.045), 0.045, held) }
        }
        func holding(_ left: Bool) -> [String] { left ? ["left hand", "left forearm"] : ["right hand", "right forearm"] }
        switch prop {
        case .dumbbells: return [true, false].flatMap { bell($0 ? p.handL.at : p.handR.at, s[$0 ? .handL : .handR].rotation.act(V3(0, 0, 1)), "\($0 ? "left" : "right") dumbbell", holding($0)) }
        case .dumbbell(_, let left): return bell(left ? p.handL.at : p.handR.at, s[left ? .handL : .handR].rotation.act(V3(0, 0, 1)), "dumbbell", holding(left))
        case .goblet: let f = p.goblet; return bell(f.origin, f.rotation.act(V3(0, 1, 0)), "dumbbell", holding(true) + holding(false))
        case .kettlebell(let left):
            let at = left.map { $0 ? p.handL.at : p.handR.at } ?? (p.handL.at + p.handR.at) / 2, from = left.map { p.shoulder($0 ? 1 : -1) } ?? (p.shoulder(1) + p.shoulder(-1)) / 2, c = at + simd_normalize(at - from) * 0.15
            return [(Capsule(name: "kettlebell", a: c, b: c, r: 0.09), 0.09, left.map(holding) ?? holding(true) + holding(false))]
        case .landmine(let from, let hand):
            let h = hand == "left" ? p.handL.at : hand == "right" ? p.handR.at : (p.handL.at + p.handR.at) / 2, way = simd_normalize(h - from)
            return [(Capsule(name: "end of the bar", a: from + way * 2, b: from + way * 2.18, r: 0.024), 0.024, hand == "left" ? holding(true) : hand == "right" ? holding(false) : holding(true) + holding(false))]
        case .ball: let c = (p.handL.at + p.handR.at) / 2; return [(Capsule(name: "ball", a: c, b: c, r: 0.11), 0.11, holding(true) + holding(false))]
        default: return []
        }
    }

    /// The body as thick as it looks, which matters for a weight that passes close by.
    private static func flesh(_ s: Skeleton) -> [Capsule] {
        var out = parts(s).filter { !$0.name.contains("thigh") && $0.name != "chest" && $0.name != "hips" }
        for x: Float in [-0.05, 0.05] {
            out.append(Capsule(name: "chest", a: s[.chest].point(V3(x, 0.02, 0)), b: s[.chest].point(V3(x, 0.2, 0)), r: 0.095))
            out.append(Capsule(name: "hips", a: s[.pelvis].point(V3(x, -0.02, 0)), b: s[.pelvis].point(V3(x, 0.12, 0)), r: 0.088))
        }
        for (n, a, b) in [("left", Bone.thighL, Bone.shinL), ("right", .thighR, .shinR)] {
            let hip = s[a].origin, knee = s[b].origin, mid = simd_mix(hip, knee, V3(repeating: 0.5))
            out += [Capsule(name: "\(n) thigh", a: hip, b: mid, r: 0.074), Capsule(name: "\(n) thigh", a: mid, b: knee, r: 0.056)]
        }
        return out
    }

    /// Something pulled straight that runs through the body. `on` is what it's fastened to.
    private mutating func thin(_ name: String, _ a: V3, _ b: V3, _ parts: [Capsule], _ on: [String], _ when: String) {
        guard simd_distance(a, b) > 0.05 else { return }
        let line = Capsule(name: name, a: a, b: b, r: 0.006)
        for c in parts where !on.contains(c.name) {
            let deep = c.r + line.r - Self.gap(c, line)
            if deep > min(Allowed.flesh, c.r * 0.6) { add("\(name)-\(c.name)", deep, "The \(name) goes \(cm(deep)) into the \(c.name) \(when). It runs straight from \(at(a)) to \(at(b)).") }
        }
    }

    /// A band is pulled straight, so nothing can be in its way.
    private mutating func stretch(_ band: Band, _ p: Pose, _ s: Skeleton, _ parts: [Capsule], _ when: String) {
        let r = band.run(p, s)
        guard r.across == nil else { return }
        // It touches the parts it's fastened to, and the arms and trunk it goes around.
        let on = band.path.compactMap { $0.part?.rawValue }
        func holds(_ name: String) -> Bool {
            let one = name.split(separator: " ")
            guard one.count == 2 else { return name == "chest" && on.contains("back") }
            let side = "\(one[0])_"
            return switch one[1] {
            case "hand", "forearm": on.contains(side + "hand") || on.contains(side + "elbow")
            case "thigh": on.contains(side + "knee")
            case "shin": on.contains(side + "ankle") || on.contains(side + "knee") || on.contains(side + "foot")
            default: on.contains(side + "foot") || on.contains(side + "ankle")
            }
        }
        for (a, b) in zip(r.points, r.points.dropFirst()) where simd_distance(a, b) > 0.05 {
            // A thin limb is run right through long before the band is that deep.
            thin("band", a, b, parts, parts.map(\.name).filter(holds), when)
        }
    }

    // MARK: What holds the body up

    /// Everything flat that can be stood or leaned on under this point, highest first.
    private func top(under x: V3) -> [Float] {
        solids.filter { let q = $0.local(x); return q.x > $0.low.x - 0.06 && q.x < $0.high.x + 0.06 && q.z > $0.low.z - 0.06 && q.z < $0.high.z + 0.06 }.map { $0.turned.real == 1 ? $0.high.y : x.y - $0.over(x) } + [0]
    }
    /// How far a hand or sole this thick is from a wall in front, or from a rail or cane that stands in the room.
    func beside(_ x: V3, _ r: Float, _ p: Pose, _ s: Skeleton) -> Float {
        movement.props.map { prop in
            switch prop {
            case .wall(let z) where z > 0: return abs(z - x.z) - r
            case .rod(let from, let to, let thick) where from.part == nil || to.part == nil:
                let a = from.point(p, s), d = to.point(p, s) - a
                return simd_distance(x, a + d * simd_clamp(simd_dot(x - a, d) / max(simd_dot(d, d), 1e-6), 0, 1)) - thick - r
            default: return 9
            }
        }.min() ?? 9
    }
    /// The surface nearest below this point.
    func under(_ x: V3) -> Float { top(under: x).filter { $0 < x.y + 0.03 }.max() ?? 0 }
    private func rests(_ x: V3, _ r: Float) -> Bool { top(under: x).contains { abs(x.y - r - $0) < Allowed.contact } }
    /// Heel, ball and toes of a foot, on the sole.
    private func sole(_ s: Skeleton, _ f: Float) -> [V3] { [V3(0, -Body.ankle, -0.05), V3(0, -Body.ankle, 0.12), V3(0, -Body.ankle + 0.015, 0.18)].map { s[f > 0 ? .footL : .footR].point($0) } }

    private mutating func ground(_ p: Pose, _ s: Skeleton, _ when: String) {
        // Water holds them up.
        if movement.props.contains(where: { if case .water = $0 { true } else { false } }) { return }
        let feet = [Float(1), -1].map { f in sole(s, f).filter { rests($0, 0) || beside($0, 0, p, s) < Allowed.contact } }
        let hands = [p.handL.at, p.handR.at].filter { h in rests(h, 0.036) || beside(h, 0.036, p, s) < Allowed.contact || movement.props.contains { if case .overheadBar(let y, let z) = $0 { simd_length(V3(0, h.y - y, h.z - z)) < 0.05 } else { false } } }
        let knees = [s[.shinL].origin, s[.shinR].origin].filter { rests($0, 0.055) }, elbows = [s[.forearmL].origin, s[.forearmR].origin].filter { rests($0, 0.045) }
        let trunk = [s[.pelvis].origin, s[.pelvis].point(V3(0, 0.1, 0)), s[.chest].point(V3(0, 0.05, 0)), s[.chest].point(V3(0, 0.25, 0))].filter { x in top(under: x).contains { x.y - $0 < 0.19 && x.y - $0 > 0.04 } }
        let shoulders = [p.shoulder(1), p.shoulder(-1)].filter { x in top(under: x).contains { x.y - $0 < 0.16 && x.y - $0 > 0 } }
        let onIncline = movement.props.contains { if case .incline = $0 { true } else { false } }
        let onWall = movement.props.contains { if case .wall(let z) = $0, z <= 0 { abs(s[.chest].origin.z - z - 0.115) < 0.06 } else { false } }
        let held = feet.flatMap { $0 } + hands + knees + elbows + trunk + shoulders
        if held.isEmpty, !onIncline {
            let low = min(sole(s, 1).map(\.y).min()!, sole(s, -1).map(\.y).min()!)
            return add("ground", 1, "Nothing holds the body up \(when). The lowest foot is \(cm(abs(low))) \(low < 0 ? "below" : "above") the floor. A flat foot's ankle is at y = 0.08 above whatever it stands on. Set airborne if this is a jump.")
        }
        // Standing free, the weight has to be over the feet.
        guard hands.isEmpty, knees.isEmpty, elbows.isEmpty, trunk.isEmpty, shoulders.isEmpty, !onIncline, !onWall, !movement.props.contains(where: { if case .cable = $0 { true } else { false } }) else { return }
        var c = V3.zero, all: Float = 0
        func weigh(_ x: V3, _ w: Float) { c += x * w; all += w }
        weigh(s[.pelvis].origin, 0.16); weigh(s[.chest].origin, 0.17); weigh(s[.chest].point(V3(0, 0.2, 0)), 0.17); weigh(s[.head].point(V3(0, 0.1, 0)), 0.08)
        for (a, b, h, t, k, f) in [(Bone.upperArmL, Bone.forearmL, Bone.handL, Bone.thighL, Bone.shinL, Bone.footL), (.upperArmR, .forearmR, .handR, .thighR, .shinR, .footR)] {
            weigh((s[a].origin + s[b].origin) / 2, 0.028); weigh((s[b].origin + s[h].origin) / 2, 0.022); weigh((s[t].origin + s[k].origin) / 2, 0.1); weigh((s[k].origin + s[f].origin) / 2, 0.046); weigh(s[f].origin, 0.014)
        }
        c /= all
        let spots = feet.flatMap { $0 }, x = V3(c.x, 0, c.z)
        // Close enough to the line between any two places a foot touches.
        var best: Float = 9, near = V3.zero
        for a in spots { for b in spots {
            let a = V3(a.x, 0, a.z), d = V3(b.x, 0, b.z) - a, t = simd_length(d) > 1e-4 ? simd_clamp(simd_dot(x - a, d) / simd_dot(d, d), 0, 1) : 0, q = a + d * t
            if simd_distance(x, q) < best { best = simd_distance(x, q); near = q }
        } }
        if best > Allowed.balance {
            let d = x - near, way = abs(d.z) > abs(d.x) ? (d.z > 0 ? "forward" : "backward") : (d.x > 0 ? "to its left" : "to its right")
            add("balance", best, "The body would fall \(way) \(when): its weight is \(cm(best)) past the feet. Shift the hips the other way.")
        }
    }

    // MARK: Moving

    private mutating func motion() {
        let m = movement
        guard m.keys.count > 1 else { return }
        let go = MotionCheck(m)
        func near(_ part: Float) -> String {
            var t = part * m.duration, i = 0
            while i < m.keys.count - 1, t > m.keys[i].seconds { t -= m.keys[i].seconds; i += 1 }
            return "between key \((i + m.keys.count - 1) % m.keys.count + 1) and key \(i + 1)"
        }
        if go.flip > Allowed.snap { add("snap", go.flip / 90, "The \(go.flipJoint) snaps round \(near(go.flipAt)): \(Int(go.flip))° in a thirtieth of a second. Point it nearly the same way in both keys, and never along the limb itself.") }
        if !m.cycles, let b = go.bow, b.by > Allowed.bow { add("bow", b.by / 90, "The \(b.joint) is straight in key \(b.from + 1) and key \(b.to + 1), but bends \(Int(b.by))° on the way. Add a through key halfway where it's straight, or take a hold out of the way.") }
        let ends = m.keys.map { $0.pose.solve() }
        for case .landmine(let from, let hand) in m.props {
            let held = m.keys.map { k in simd_distance(from, hand == "left" ? k.pose.handL.at : hand == "right" ? k.pose.handR.at : (k.pose.handL.at + k.pose.handR.at) / 2) }, slip = held.max()! - held.min()!
            if slip > 0.06 { add("landmine-slip", slip, "The grip slides \(cm(slip)) along the landmine bar. Keep the hand the same distance from the pivot in every key: it moves on an arc.") }
        }
        for i in m.keys.indices {
            let from = (i + m.keys.count - 1) % m.keys.count, a = ends[from], b = ends[i], pa = m.keys[from].pose, pb = m.keys[i].pose
            let far = [Bone.head, .handL, .handR, .footL, .footR, .pelvis].map { simd_distance(a[$0].origin, b[$0].origin) }.max()!
            // Eased movement peaks at nearly twice its average.
            let top = far / m.keys[i].seconds * (m.cycles ? 1 : m.through.contains(i) || m.through.contains(from) ? 1.2 : 1.875)
            if top > Allowed.speed { add("speed", top, "The move from key \(from + 1) to key \(i + 1) is too fast to be real: \(n(far)) m in \(n(m.keys[i].seconds)) s.\(i == 0 ? " Key 1 is reached from the last key, so the loop has to end near where it began." : "")") }
            // So does a flat hand. (One that has let go of the ground on the way is fine.)
            for (f, x, y) in [("left", pa.handL, pb.handL), ("right", pa.handR, pb.handR)] where x.aim != nil && y.aim != nil {
                let moved = simd_length(V3(x.at.x - y.at.x, 0, x.at.z - y.at.z))
                func down(_ l: Limb) -> Bool { let g = l.at.y - under(l.at); return g > -0.03 && g < 0.06 }
                if moved > Allowed.slide, down(x), down(y), !m.airborne.contains(i), !m.airborne.contains(from) {
                    add("slide-hand-\(f)", moved, "The \(f) hand slides \(cm(moved)) along the ground from key \(from + 1) to key \(i + 1). Keep it still, or lift it in a key in between.")
                }
            }
            // Sitting or lying down there's no weight on the feet, and a heel may slide.
            func down(_ s: Skeleton) -> Bool { let x = s[.pelvis].origin; return self.top(under: x).contains { x.y - $0 < 0.19 && x.y - $0 > 0.04 } }
            if down(a), down(b) { continue }
            // Walking on the spot, the ground goes by under the feet.
            if m.cycles { continue }
            // A foot that stays on the ground stays where it is.
            for (f, x, y) in [("left", pa.footL, pb.footL), ("right", pa.footR, pb.footR)] {
                let side: Float = f == "left" ? 1 : -1, moved = simd_length(V3(x.at.x - y.at.x, 0, x.at.z - y.at.z)), balls = (sole(a, side)[1], sole(b, side)[1])
                let still = simd_length(V3(balls.0.x - balls.1.x, 0, balls.0.z - balls.1.z)), heels = (sole(a, side)[0], sole(b, side)[0]), heel = simd_length(V3(heels.0.x - heels.1.x, 0, heels.0.z - heels.1.z))
                if min(moved, still, heel) > Allowed.slide, sole(a, side).contains(where: { rests($0, 0) }), sole(b, side).contains(where: { rests($0, 0) }), !m.airborne.contains(i), !m.airborne.contains(from) {
                    add("slide-\(f)", min(moved, still, heel), "The \(f) foot slides \(cm(min(moved, still, heel))) along the ground from key \(from + 1) to key \(i + 1). Keep it still, or lift it in a key in between.")
                }
            }
        }
    }
}
