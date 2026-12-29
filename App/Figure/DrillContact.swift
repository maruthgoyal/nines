import Foundation
import simd

/// Which parts rest on something and which stay clear of it. The coach says so, its steps often do too, and the figure has to match both.
struct DrillContact: Equatable {
    enum Part: String, CaseIterable { case hands, elbows, knees, feet, hips, lowerBack = "lower_back", shoulders, chest }
    struct Claim: Equatable, Hashable { var part: Part, side: Float?, touches: Bool, said: String }

    /// Skin presses in a little, and a hand or knee this far up no longer looks like it's resting.
    static let touching: Float = 0.035, clear: Float = 0.03

    /// "knees", or "left_knee" for one side.
    static let names: [String] = Part.allCases.map(\.rawValue) + [Part.hands, .elbows, .knees, .feet].flatMap { p in ["left_", "right_"].map { $0 + one(p) } }
    private static func one(_ p: Part) -> String { p == .feet ? "foot" : String(p.rawValue.dropLast()) }
    private static func read(_ name: String) -> (Part, Float?)? {
        if let p = Part(rawValue: name) { return (p, nil) }
        for (before, side) in [("left_", Float(1)), ("right_", -1)] where name.hasPrefix(before) { if let p = Part.allCases.first(where: { one($0) == name.dropFirst(before.count) }) { return (p, side) } }
        return nil
    }

    static func claims(touching: [String], clear: [String], steps: [String]) -> [Claim] {
        var out = touching.compactMap(read).map { Claim(part: $0.0, side: $0.1, touches: true, said: "touching lists it") } + clear.compactMap(read).map { Claim(part: $0.0, side: $0.1, touches: false, said: "clear lists it") }
        for c in steps.flatMap(claims) where !out.contains(where: { $0.part == c.part && $0.touches == c.touches }) { out.append(c) }
        return out
    }

    private static let words: [(String, Part)] = [("lower back", .lowerBack), ("low back", .lowerBack), ("shoulder blades", .shoulders), ("shoulders", .shoulders), ("knees", .knees), ("legs", .feet), ("feet", .feet), ("heels", .feet), ("hips", .hips), ("chest", .chest), ("elbows", .elbows), ("hands", .hands)]

    /// Only what a step says outright, such as "Lift your knees just off the floor". Anything less clear is left to the coach.
    static func claims(_ step: String) -> [Claim] {
        let s = step.lowercased(), ground = "(the |your )?(floor|mat|ground)"
        guard s.range(of: #"\b(don't|do not|never|without|before|until|nearly|almost)\b"#, options: .regularExpression) == nil else { return [] }
        func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
        return words.compactMap { w, part in
            if has("\\b\(w)\\b[a-z ,]{0,24} off (it\\b|\(ground))") { return Claim(part: part, side: nil, touches: false, said: "the steps say \"\(step)\"") }
            if part == .lowerBack, has("(press|push|keep|flat)[a-z ,]*\\b\(w)\\b[a-z ,]*(into|on|onto|to|against|down)( \(ground))") { return Claim(part: part, side: nil, touches: true, said: "the steps say \"\(step)\"") }
            return nil
        }
    }

    /// How far each side's skin is above what's under it.
    static func gaps(_ part: Part, _ p: Pose, _ s: Skeleton, over: (V3) -> Float) -> [(side: Float, gap: Float)] {
        func up(_ x: V3, _ r: Float) -> Float { x.y - r - over(x) }
        func pair(_ f: (Float) -> Float) -> [(side: Float, gap: Float)] { [(1, f(1)), (-1, f(-1))] }
        let spine = s[.spine], chest = s[.chest]
        return switch part {
        case .hands: pair { up($0 > 0 ? p.handL.at : p.handR.at, 0.036) }
        case .elbows: pair { up(s[$0 > 0 ? .forearmL : .forearmR].origin, 0.045) }
        case .knees: pair { up(s[$0 > 0 ? .shinL : .shinR].origin, 0.055) }
        case .feet: pair { f in [V3(0, -Body.ankle, -0.05), V3(0, -Body.ankle, 0.12), V3(0, -Body.ankle + 0.015, 0.18), V3(0, -0.02, -0.07)].map { up(s[f > 0 ? .footL : .footR].point($0), 0) }.min()! }
        case .hips: [(0, up(spine.origin, 0.115))]
        case .lowerBack: [(0, [Float(0.08), 0.13, 0.18].map { up(spine.point(V3(0, $0, 0)), 0.095) }.min()!)]
        case .shoulders: [(0, up(chest.point(V3(0, 0.2, 0)), 0.115))]
        case .chest: [(0, up(chest.point(V3(0, 0.16, 0)), 0.115))]
        }
    }
}

extension DrillCheck {
    /// The poses' own faults, and where they don't match what's said about the floor.
    /// Goes up when the checks get stricter in a way that shows. Saved ones that no longer pass are made again, once.
    static let strictness = 2
    static func problems(_ d: Drill, _ m: Movement) -> [String] {
        (d.gear ?? []).compactMap(\.problem) + DrillCheck(m).problems + contact(m, DrillContact.claims(touching: d.touching ?? [], clear: d.clear ?? [], steps: m.steps)) + arms(m)
    }

    /// What a good one also has. The name can't always tell what's meant, so the coach is sent back for these only once.
    static func looks(_ m: Movement) -> [String] { line(m) + ends(m) }

    /// How far each side is from one straight line between the shoulders and the ankle: the leg from the trunk's line at the hip,
    /// and the thigh from the leg's own line at the knee. (The figure's straightest knee is 2.8° off, which looks straight.)
    static func bends(_ s: Skeleton) -> [(hip: Float, knee: Float)] {
        func off(_ a: V3, _ b: V3, _ c: V3) -> Float { acos(simd_clamp(simd_dot(simd_normalize(b - a), simd_normalize(c - b)), -1, 1)) * 180 / .pi }
        let top = (s[.upperArmL].origin + s[.upperArmR].origin) / 2, middle = (s[.thighL].origin + s[.thighR].origin) / 2
        return [(Bone.thighL, Bone.shinL, Bone.footL), (.thighR, .shinR, .footR)].map { hip, knee, foot in
            // The hips are wider than the feet, so the bend is measured down the middle of the body.
            func mid(_ b: Bone) -> V3 { var v = s[b].origin; v.x += middle.x - s[hip].origin.x; return v }
            return (off(top, middle, mid(foot)), off(mid(hip), mid(knee), mid(foot)) / 2)
        }
    }

    /// Push-ups and planks are one line from the shoulders to the heels.
    static func line(_ m: Movement) -> [String] {
        let name = m.name.lowercased()
        func has(_ p: String) -> Bool { name.range(of: p, options: .regularExpression) != nil }
        guard has(#"\b(push|press)[ -]?ups?\b|\bplanks?\b"#), !has(#"\b(knees?|kneeling|pike|side|jacks?|to|tucks?|reverse|up-down|row|rows|climbers?|dips?|walk ?outs?|leg|kick|t|rotations?|spider|spiderman|dive|hindu)\b"#) else { return [] }
        let all = m.keys.enumerated().map { i, k in (key: i + 1, bends: bends(k.pose.solve())) }
        guard let worst = all.max(by: { most($0.bends) < most($1.bends) }), most(worst.bends) > 5 else { return [] }
        let hip = worst.bends.map(\.hip).max()!, knee = worst.bends.map(\.knee).max()!
        return ["The body isn't one straight line in key \(worst.key): \(hip >= knee ? "the hips are" : "the knees are") \(Int(max(hip, knee).rounded()))° off, and 5° is the most. Put the hips on the line from the shoulders to the ankles, and make the leg 0.847 to 0.85 long from the hip joint to the ankle."]
    }
    private static func most(_ b: [(hip: Float, knee: Float)]) -> Float { b.map { max($0.hip, $0.knee) }.max() ?? 0 }

    /// A movement whose two ends look the same shows nothing. A position to hold is another matter.
    static func ends(_ m: Movement) -> [String] {
        // Someone who holds still only breathes: the back rounds a little, and the hands may go along.
        func still(_ p: Pose, _ one: Pose) -> Bool {
            guard abs(p.spine - one.spine) <= 3, simd_distance(p.handL.at, one.handL.at) < 0.03, simd_distance(p.handR.at, one.handR.at) < 0.03 else { return false }
            var p = p; p.spine = one.spine; p.handL = one.handL; p.handR = one.handR
            return p == one
        }
        guard let one = m.keys.first?.pose, !m.keys.allSatisfy({ still($0.pose, one) }) else { return [] }
        let all = m.keys.map { $0.pose.solve() }, bones: [Bone] = [.head, .handL, .handR, .forearmL, .forearmR, .shinL, .shinR, .footL, .footR, .pelvis]
        func points(_ s: Skeleton) -> [V3] { bones.map { s[$0].origin } + [s[.footL].point(V3(0, -0.05, 0.16)), s[.footR].point(V3(0, -0.05, 0.16))] }
        let first = points(all[0]), most = all.dropFirst().map { zip(first, points($0)).map { simd_distance($0, $1) }.max()! }.max()!
        guard most < 0.05 else { return [] }
        return ["The two ends look the same: nothing moves more than \(max(1, Int((most * 100).rounded()))) cm. Make the part that works move at least 6 cm, so the difference can be seen."]
    }

    /// How straight each elbow is, 180 being a straight line.
    static func elbows(_ s: Skeleton) -> [Float] {
        [(Bone.upperArmL, Bone.forearmL, Bone.handL), (.upperArmR, .forearmR, .handR)].map { a, b, c in
            let u = simd_normalize(s[a].origin - s[b].origin), v = simd_normalize(s[c].origin - s[b].origin)
            return acos(simd_clamp(simd_dot(u, v), -1, 1)) * 180 / .pi
        }
    }

    /// When a step says the arms are straight, they are: at some point if it says "until", the whole way if it says to keep them so.
    static func arms(_ m: Movement) -> [String] {
        for step in m.steps {
            let s = step.lowercased()
            func has(_ p: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
            guard has(#"\b(straight|long) arms\b|\b(arms?|elbows) (are |is |stay |stays |kept )?(straight|long|locked)\b"#), !has(#"\b(don't|do not|never|without|before|nearly|almost|not)\b"#) else { continue }
            let always = has(#"\b(keep|stay|stays|the whole (way|time)|throughout)\b"#), all = m.keys.map { elbows($0.pose.solve()).max()! }
            if let x = always ? all.min() : all.max(), x < 160 {
                return ["The steps say \"\(step)\", but \(always ? "in one key" : "at their straightest") the elbows are bent \(Int(180 - x))°. A straight arm puts the hand 0.617 m from the shoulder, or the wrist 0.547 m when the fingers have their own direction."]
            }
        }
        return []
    }

    static func contact(_ m: Movement, _ claims: [DrillContact.Claim]) -> [String] {
        let check = DrillCheck(solidsOf: m), stops = m.keys.indices.filter { !m.through.contains($0) && !m.airborne.contains($0) }
        guard !stops.isEmpty else { return [] }
        let solved = stops.map { ($0, m.keys[$0].pose, m.keys[$0].pose.solve()) }
        return claims.compactMap { c in
            let all = solved.map { i, p, s in (key: i, gaps: DrillContact.gaps(c.part, p, s, over: check.under).filter { c.side == nil || $0.side == c.side }.map { g in
                // Hands rest on a wall or a rail too.
                c.part == .hands ? min(g.gap, check.beside(g.side > 0 ? p.handL.at : p.handR.at, 0.036, p, s)) : g.gap
            }) }
            let name = (c.side.map { $0 > 0 ? "left " : "right " } ?? "") + c.part.rawValue.replacingOccurrences(of: "_", with: " ")
            func cm(_ x: Float) -> String { "\(max(1, Int((x * 100).rounded()))) cm" }
            if c.touches {
                // Down the whole time.
                guard let worst = all.max(by: { $0.gaps.max()! < $1.gaps.max()! }), worst.gaps.max()! > DrillContact.touching else { return nil }
                return "The \(name) should rest on the floor or gear, because \(c.said), but in key \(worst.key + 1) there's a gap of \(cm(worst.gaps.max()!)) under it."
            }
            // Clear of it at some point; in a hold that's all of it.
            guard let best = all.max(by: { $0.gaps.min()! < $1.gaps.min()! }), best.gaps.min()! < DrillContact.clear else { return nil }
            return "The \(name) should come clear of the floor, because \(c.said), but it never gets more than \(cm(max(0, best.gaps.min()!))) off it. Make it at least 5 cm, so it can be seen."
        }
    }
}
