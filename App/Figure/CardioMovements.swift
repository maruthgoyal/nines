import Foundation
import simd

extension MovementLibrary {
    /// Things that go round and round. Each is worked out from where one leg or arm is in its cycle, and the other is half a turn behind.
    static let cardio: [Movement] = [
        Movement(id: "running", name: "Running", aliases: ["Run", "Easy run", "Long run", "Tempo run", "Jog", "Jogging", "Treadmill run"], primary: [.quads, .hamstrings, .calves], secondary: [.glutes, .core, .hipFlexors],
                 steps: ["Run tall, with a slight lean from the ankles.", "Land under your hips, not out in front.", "Quick, light steps and loose shoulders."],
                 props: [], keys: round(24, 0.72, running), view: 78, airborne: Set(0..<24), cycles: true),
        Movement(id: "walking", name: "Walking", aliases: ["Walk", "Brisk walk", "Treadmill walk", "Power walk"], primary: [.calves, .glutes], secondary: [.quads, .hamstrings, .core],
                 steps: ["Stand tall and look ahead.", "Roll from your heel to your toes.", "Let your arms swing."],
                 props: [], keys: round(24, 1.08, walking), view: 78, cycles: true),
        Movement(id: "cycling", name: "Cycling", aliases: ["Bike", "Bike ride", "Ride", "Indoor cycling", "Stationary bike", "Exercise bike", "Turbo ride"], primary: [.quads, .glutes], secondary: [.hamstrings, .calves, .core],
                 steps: ["Saddle high enough that your knee stays a little bent at the bottom.", "Push down and sweep back, light on the way up.", "Soft elbows and a quiet upper body."],
                 props: bike, keys: round(24, 0.8, cycling), view: 82, airborne: Set(0..<24), cycles: true),
        Movement(id: "freestyle-swim", name: "Freestyle swim", aliases: ["Freestyle", "Front crawl", "Swimming", "Swim", "Open water swim"], primary: [.lats, .shoulders], secondary: [.triceps, .core, .glutes],
                 steps: ["Long body, eyes on the bottom.", "Reach, then pull the water back past your hip.", "Roll to breathe and keep a small, steady kick."],
                 props: lane, keys: round(32, 2.0, swimming), view: 70, airborne: Set(0..<32), cycles: true),
        Movement(id: "rowing-machine", name: "Rowing machine", aliases: ["Rowing", "Indoor row", "Rower", "Row erg", "Erg"], primary: [.quads, .upperBack, .lats], secondary: [.glutes, .hamstrings, .biceps, .core],
                 steps: ["Push with your legs first.", "Then lean back a little and pull to your lower ribs.", "Arms away, body over, then slide forward."],
                 props: rower, keys: round(48, 2.6, rowing), view: 80, cycles: true),
    ]

    /// `n` even steps of a cycle of `seconds`.
    private static func round(_ n: Int, _ seconds: Float, _ at: (Float) -> Pose) -> [(seconds: Float, pose: Pose)] { (1...n).map { (seconds / Float(n), at(Float($0 % n) / Float(n))) } }

    /// A smooth closed curve through these places, by how far round the cycle each one is.
    private static func path(_ t: Float, _ k: [(Float, V3)]) -> V3 {
        let t = t - t.rounded(.down), n = k.count, i = (k.lastIndex { $0.0 <= t }) ?? n - 1
        func at(_ j: Int) -> (Float, V3) { let turn = Float((j + n) / n - 1), x = k[(j + n) % n]; return (x.0 + turn, x.1) }
        let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2), w = c.0 - b.0, x = (t - b.0) / w
        let m0 = (c.1 - a.1) / (c.0 - a.0) * w, m1 = (d.1 - b.1) / (d.0 - b.0) * w, x2 = x * x, x3 = x2 * x
        let p = b.1 * (2 * x3 - 3 * x2 + 1) + m0 * (x3 - 2 * x2 + x)
        return p + c.1 * (3 * x2 - 2 * x3) + m1 * (x3 - x2)
    }
    private static func wave(_ t: Float) -> Float { cos(t * 2 * .pi) }

    // MARK: On foot

    /// Forward, up and toes down, from one landing to the next. On the ground it goes back at one speed, as the road does.
    private static let runStep: [(Float, V3)] = [
        (0, V3(0.06, 0.085, -2)), (0.1, V3(-0.09, 0.08, 0)), (0.2, V3(-0.24, 0.085, 8)), (0.3, V3(-0.38, 0.135, 34)), (0.38, V3(-0.46, 0.24, 58)),
        (0.5, V3(-0.45, 0.43, 78)), (0.62, V3(-0.21, 0.48, 66)), (0.75, V3(0.09, 0.38, 34)), (0.88, V3(0.19, 0.21, 6)),
    ]
    private static let walkStep: [(Float, V3)] = [
        (0, V3(0.32, 0.095, -18)), (0.08, V3(0.22, 0.08, 0)), (0.24, V3(0.02, 0.08, 0)), (0.4, V3(-0.18, 0.085, 6)), (0.52, V3(-0.32, 0.125, 30)), (0.62, V3(-0.4, 0.19, 52)),
        (0.74, V3(-0.16, 0.2, 38)), (0.86, V3(0.16, 0.12, 2)), (0.94, V3(0.31, 0.115, -14)),
    ]

    private static func running(_ t: Float) -> Pose {
        pose { p in
            p.pelvis = V3(0, 0.9 - 0.028 * cos((t - 0.13) * 4 * .pi), 0); p.pitch = 8; p.spine = 3; p.neck = -8; p.twist = 9 * wave(t)
            p.feet { s in let f = path(t + (s > 0 ? 0 : 0.5), runStep); return Limb(at: V3(0.075 * s, f.y, f.x), bend: V3(0.04 * s, 0, 1), pitch: f.z, yaw: 4) }
            p.hands { p, s in
                // The arm goes with the other leg.
                let w = -wave(t + (s > 0 ? 0 : 0.5)), sh = p.shoulder(s)
                return Limb(at: sh + V3(-(0.03 + 0.05 * max(0, w)) * s, -0.27 + 0.08 * w, 0.16 + 0.17 * w), bend: V3(0.25 * s, -0.5, -1))
            }
        }
    }
    private static func walking(_ t: Float) -> Pose {
        pose { p in
            p.pelvis = V3(0, 0.937 - 0.017 * cos(t * 4 * .pi), 0); p.pitch = 2; p.neck = -2; p.twist = 6 * wave(t)
            p.feet { s in let f = path(t + (s > 0 ? 0 : 0.5), walkStep); return Limb(at: V3(0.08 * s, f.y, f.x), bend: V3(0.05 * s, 0, 1), pitch: f.z, yaw: 6) }
            p.hands { p, s in
                let w = -wave(t + (s > 0 ? 0 : 0.5)), a = (4 + 24 * w) * .pi / 180
                return Limb(at: p.shoulder(s) + V3(0.09 * s, -cos(a) * 0.59, sin(a) * 0.59), bend: V3(0.3 * s, 0, -1))
            }
        }
    }

    // MARK: Bike

    private static let hub = V3(0, 0.29, 0.02), crank: Float = 0.17
    private static func cycling(_ t: Float) -> Pose {
        pose { p in
            p.pelvis = V3(0, 1.02, -0.27); p.pitch = 34; p.spine = 12; p.neck = -34
            p.feet { s in
                let a = (t + (s > 0 ? 0 : 0.5)) * 2 * .pi
                // The ball of the foot is on the pedal, and the heel drops a little on the way down.
                let pedal = hub + V3(0, cos(a), sin(a)) * crank
                let tilt: Float = 14 - 10 * sin(a), r = tilt * .pi / 180
                return Limb(at: pedal + V3(0.115 * s, 0.09 * cos(r) + 0.11 * sin(r), 0.09 * sin(r) - 0.11 * cos(r)), bend: V3(0.02 * s, 0.2, 1), pitch: tilt, yaw: 0)
            }
            p.hands { p, s in Limb(at: V3(0.2 * s, 1.0, 0.5), bend: V3(0.5 * s, -1, -0.2)) }
        }
    }
    private static let bike: [Prop] = {
        let back = V3(0, 0.34, -0.42), front = V3(0, 0.34, 0.66), seat = V3(0, 0.9, -0.24), head = V3(0, 0.88, 0.44)
        func tube(_ a: V3, _ b: V3, _ r: Float = 0.016) -> Prop { .rod(from: Spot(at: a), to: Spot(at: b), radius: r) }
        /// Rims and spokes, so the legs can be seen through them.
        func wheel(_ c: V3) -> [Prop] {
            [.ring(at: Spot(at: c), axis: V3(1, 0, 0), radius: 0.33)] + (0..<8).map { let a = Float($0) / 4 * .pi; return tube(c, c + V3(0, cos(a), sin(a)) * 0.33, 0.003) }
        }
        return wheel(back) + wheel(front) + [tube(hub, seat), tube(seat, head), tube(hub, head), tube(hub, back, 0.011), tube(back, seat, 0.011), tube(head, front, 0.013),
            tube(head, V3(0, 0.99, 0.46)), tube(V3(-0.23, 1.0, 0.5), V3(0.23, 1.0, 0.5), 0.014), .block(at: .room(0, 0.92, -0.25), size: V3(0.13, 0.045, 0.24), turn: 0)]
            + [Float(1), -1].flatMap { s -> [Prop] in
                // The crank reaches from the hub to the pedal under the ball of the foot.
                let foot: Spot.Part = s > 0 ? .leftFoot : .rightFoot
                return [.rod(from: Spot(at: hub + V3(0.06 * s, 0, 0)), to: .on(foot), radius: 0.011), .block(at: .on(foot), size: V3(0.09, 0.018, 0.08), turn: 0)]
            }
    }()

    // MARK: Swimming

    private static let water: Float = 0.62
    /// Where a hand goes, from the shoulder: up along the body, away from the chest, and out to the side.
    private static let stroke: [(Float, V3)] = [
        (0, V3(0.612, 0.0, 0.0)), (0.14, V3(0.5, 0.26, 0.04)), (0.28, V3(0.16, 0.44, 0.02)), (0.4, V3(-0.22, 0.38, 0.0)), (0.5, V3(-0.52, 0.12, 0.07)),
        (0.6, V3(-0.34, -0.06, 0.27)), (0.72, V3(-0.02, -0.08, 0.42)), (0.86, V3(0.38, -0.05, 0.22)),
    ]
    private static func swimming(_ t: Float) -> Pose {
        pose { p in
            // The shoulder of the arm in the air is the high one.
            let roll = sin(t * 2 * .pi)
            p.pelvis = V3(0, water, 0); p.pitch = 88; p.twist = -30 * roll; p.neck = -12
            p.feet { s in Limb(at: V3(0.075 * s, water + 0.075 * s * cos(t * 6 * .pi), -Body.hipDrop - (Body.thigh + Body.shin) * 0.99), bend: V3(0.05 * s, -1, -0.2), pitch: 158 + 8 * cos(t * 6 * .pi) * s, yaw: 0) }
            p.hands { p, s in
                let h = path(t + (s > 0 ? 0 : 0.5), stroke), way = V3(h.z * s, -h.y, h.x)
                // Face down, the head points along z and the chest looks at the floor. The elbow stays higher than the hand, in the water and over it.
                return Limb(at: p.shoulder(s, reaching: way) + way, bend: V3(0.85 * s, 1, 0))
            }
        }
    }
    /// The surface runs along the back. The rope lies on the far side only: a near one crosses the pulling arm.
    private static let lane: [Prop] = [.water(y: water + 0.04)] + [Float(-1)].flatMap { s -> [Prop] in
        [.rod(from: .room(1.25 * s, water + 0.04, -4), to: .room(1.25 * s, water + 0.04, 4), radius: 0.006)] + (0..<29).map { .sphere(at: .room(1.25 * s, water + 0.04, -3.85 + Float($0) * 0.275), radius: 0.032) }
    }

    // MARK: Rower

    /// Legs, back, arms. Then arms, back, legs, at half the speed.
    private static func rowing(_ t: Float) -> Pose {
        func ease(_ a: Float, _ b: Float) -> Float { let x = min(1, max(0, (t - a) / (b - a))); return x * x * x * (x * (x * 6 - 15) + 10) }
        // How far the seat has rolled forward, how far the back has swung, and how far the arms have pulled.
        let slide = 0.5 * (1 - ease(0, 0.24) + ease(0.6, 0.99)), swing = ease(0.1, 0.34) - ease(0.48, 0.68), pull = ease(0.2, 0.37) - ease(0.4, 0.54)
        return pose { p in
            let lean = 22 - 40 * swing
            p.pelvis = V3(0, 0.5, -0.455 + slide); p.pitch = lean; p.spine = 6; p.neck = -lean * 0.4
            p.feet { s in Limb(at: V3(0.09 * s, 0.34, 0.37), bend: V3(0.12 * s, 1, 0.1), pitch: -38 + slide * 50, yaw: 3) }
            p.hands { p, s in
                // Measured from the shoulder all the way, so the hands never lose the handle.
                let sh = p.shoulder(s), x = 0.17 * s - sh.x, far = V3(x, -0.2, ((Body.arm - 0.002) * (Body.arm - 0.002) - 0.04 - x * x).squareRoot())
                let near = V3(x, p.pelvis.y + 0.23 - sh.y, p.chestFrame.point(V3(0, 0, 0.15)).z - sh.z)
                return Limb(at: sh + far + (near - far) * pull, bend: V3(0.35 * s, -0.7, -0.6))
            }
        }
    }
    private static let rower: [Prop] = [
        .block(at: .room(0, 0.3, -0.3), size: V3(0.07, 0.05, 1.5), turn: 0), .block(at: .on(.hips, V3(0, -0.13, 0)), size: V3(0.3, 0.04, 0.22), turn: 0),
        .rod(from: .room(-0.2, 0.02, -1.0), to: .room(0.2, 0.02, -1.0), radius: 0.02), .rod(from: .room(0, 0.02, -1.0), to: .room(0, 0.3, -1.0), radius: 0.02),
        .rod(from: .room(0, 0.02, 0.3), to: .room(0, 0.02, 1.15), radius: 0.02), .disc(at: .room(0, 0.36, 1.0), axis: V3(1, 0, 0), radius: 0.26), .footplate(ankle: V3(0, 0.34, 0.37), pitch: -38), .cable(Cable(from: V3(0, 0.52, 0.95))),
        .rod(from: .on(.leftHand, V3(0.06, 0, 0)), to: .on(.rightHand, V3(-0.06, 0, 0)), radius: 0.014),
    ]
}
