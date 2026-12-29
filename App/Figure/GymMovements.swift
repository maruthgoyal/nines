import Foundation
import simd

/// Common gym exercises. Some are written here. The rest the coach drew, a person looked at every moment of, and they're in gym.json.
extension MovementLibrary {
    /// The coach's format, with what a built-in exercise has on top.
    private struct Reviewed: Decodable {
        var id: String, aliases: [String], drill: Drill
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            id = try c.decode(String.self, forKey: .id); aliases = try c.decode([String].self, forKey: .aliases); drill = try Drill(from: decoder)
        }
        enum Keys: String, CodingKey { case id, aliases }
        var movement: Movement? {
            drill.movement.map { m in Movement(id: id, name: m.name, aliases: aliases, primary: m.primary, secondary: m.secondary, steps: m.steps, props: m.props, keys: m.keys, view: m.view, through: m.through, airborne: m.airborne) }
        }
    }
    static let reviewed: [Movement] = {
        guard let url = Bundle.main.url(forResource: "gym", withExtension: "json"), let d = try? Data(contentsOf: url), let all = try? JSONDecoder().decode([Reviewed].self, from: d) else { return [] }
        return all.compactMap(\.movement)
    }()

    static let gym: [Movement] = reviewed + gymArms + gymUpper + gymLegs + gymCore

    // MARK: Arms and shoulders

    private static let gymArms: [Movement] = [
        Movement(id: "hammer-curl", name: "Hammer curl", aliases: ["Dumbbell hammer curl", "Hammer curls", "Standing hammer curl"], primary: [.biceps, .forearms], secondary: [],
                 steps: ["Palms face each other the whole way.", "Curl up with your elbows by your sides.", "Lower slowly until your arms are straight."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: curl { _, _, s in V3(-s, 0, 0) }, view: 45, through: curlThrough),
        Movement(id: "barbell-curl", name: "Barbell curl", aliases: ["Barbell biceps curl", "Barbell bicep curl", "Standing barbell curl", "EZ bar curl", "EZ-bar curl"], primary: [.biceps], secondary: [.forearms],
                 steps: ["Hold the bar with your palms up, hands at shoulder width.", "Curl it up without swinging or moving your elbows.", "Lower slowly until your arms are straight."],
                 props: [.barbell(plates: true)], keys: curl(out: 0.24) { _, a, _ in V3(0, sin(a), cos(a)) }, view: 55, through: curlThrough),
        Movement(id: "front-raise", name: "Front raise", aliases: ["Dumbbell front raise", "Front raises"], primary: [.shoulders], secondary: [.chest],
                 steps: ["Weights in front of your thighs, palms facing you.", "Raise straight arms to shoulder height.", "Lower slowly. No swinging."],
                 props: [.dumbbells(axis: V3(1, 0, 0))], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in p.hands { p, s in
                             let a = deg * .pi / 180
                             return Limb(at: p.long(s, V3(0.05 * s, -cos(a), sin(a))), bend: V3(1 * s, -0.2, -0.4), palm: V3(0, -sin(a), -cos(a)))
                         } }
                     }
                     return [(0.5, at(19)), (1.1, at(88)), (0.3, at(88)), (1.5, at(19))]
                 }(), view: 55),
        Movement(id: "dumbbell-shrug", name: "Dumbbell shrug", aliases: ["Shrug", "Shrugs", "Dumbbell shrugs", "Shoulder shrug"], primary: [.upperBack], secondary: [.forearms],
                 steps: ["Stand tall with the weights at your sides.", "Lift your shoulders straight up toward your ears.", "Pause, then lower slowly. Don't roll them."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: shrugs { p, s in Limb(at: p.long(s, V3(0.17 * s, -0.6, 0.02)), bend: V3(0.3 * s, 0, -1), palm: V3(-s, 0, 0)) }, view: 25),
        Movement(id: "barbell-shrug", name: "Barbell shrug", aliases: ["Barbell shrugs"], primary: [.upperBack], secondary: [.forearms],
                 steps: ["Hold the bar in front of your thighs, arms straight.", "Lift your shoulders straight up toward your ears.", "Pause, then lower slowly. Don't roll them."],
                 props: [.barbell(plates: true)], keys: shrugs { p, s in Limb(at: p.long(s, x: 0.27, z: 0.135), bend: V3(0.4 * s, 0, -1)) }, view: 35),
    ]
    private static func shrugs(_ hands: @escaping (Pose, Float) -> Limb) -> [(seconds: Float, pose: Pose)] {
        func at(_ up: Float) -> Pose { pose { p in p.shrug = up; p.hands { p, s in hands(p, s) } } }
        return [(0.5, at(0)), (0.8, at(0.062)), (0.6, at(0.062)), (1.1, at(0))]
    }

    // MARK: Presses and pulls

    private static let gymUpper: [Movement] = [
        Movement(id: "incline-barbell-press", name: "Incline barbell press", aliases: ["Incline bench press", "Incline barbell bench press", "Barbell incline press"], primary: [.chest, .shoulders], secondary: [.triceps],
                 steps: ["Bench at about thirty degrees, feet planted.", "Lower the bar to your upper chest.", "Press straight up over your collarbones."],
                 props: [.incline(hinge: V3(0, 0.45, 0.12), angle: 32), .barbell(plates: true)], keys: {
                     func at(_ h: V3) -> Pose { benched(0, hands: h, pitch: -58, pelvis: V3(0, 0.565, 0.16)) }
                     return [(0.7, at(V3(0.33, 0, 0.04))), (1.5, at(V3(0.33, 0.105, 0.17))), (0.2, at(V3(0.33, 0.105, 0.17))), (1.0, at(V3(0.33, 0, 0.04)))]
                 }(), view: 55),
        Movement(id: "chin-up", name: "Chin-up", aliases: ["Chinup", "Chin up", "Bodyweight chin-up", "Underhand pull-up"], primary: [.lats, .biceps], secondary: [.upperBack, .core, .forearms],
                 steps: ["Hang with straight arms, palms facing you, hands at shoulder width.", "Pull your elbows down to your ribs.", "Chin over the bar, then lower all the way."],
                 props: [.overheadBar(y: 2.2, z: 0.03)], keys: {
                     func at(_ y: Float, _ z: Float, _ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = pitch; p.neck = -14
                             p.feet { s in Limb(at: V3(0.07 * s, y - 0.72, z - 0.36), bend: V3(0.05 * s, -0.4, 1), pitch: 50) }
                             p.hands { p, s in Limb(at: V3(0.2 * s, 2.2, 0.03), bend: V3(0.15 * s, -1, 0.6), palm: V3(0, 0, -1)) }
                         }
                     }
                     return [(0.5, at(1.146, 0.02, 0)), (1.1, at(1.625, -0.15, -14)), (0.3, at(1.625, -0.15, -14)), (1.5, at(1.146, 0.02, 0))]
                 }(), view: 60),
        Movement(id: "close-grip-lat-pulldown", name: "Close-grip lat pulldown", aliases: ["Close-grip pulldown", "Close grip cable pulldown", "V-bar pulldown", "Neutral-grip lat pulldown"], primary: [.lats], secondary: [.biceps, .upperBack],
                 steps: ["Sit tall with your thighs locked in, palms facing each other.", "Pull the handle to your upper chest, elbows down and close.", "Let it back up slowly until your arms are long."],
                 props: [.benchAcross(z: 0, top: 0.45), .rod(from: .room(-0.25, 0.655, 0.25), to: .room(0.25, 0.655, 0.25), radius: 0.05), .rod(from: .room(0, 0.655, 0.25), to: .room(0, 0.655, 0.74), radius: 0.02), .cable(Cable(from: V3(0, 2.05, 0.2), end: .closeHandle))], keys: {
                     func at(_ hand: V3, _ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.565, 0); p.pitch = pitch
                             p.feet { s in Limb(at: V3(0.16 * s, Body.ankle, 0.44), bend: V3(0.1 * s, 1, 0.5)) }
                             p.hands { p, s in Limb(at: hand.y == 0 ? p.long(s, x: hand.x, z: hand.z, up: true) : V3(hand.x * s, hand.y, hand.z), bend: V3(0.45 * s, -1, 0), palm: V3(-s, 0, 0)) }
                         }
                     }
                     return [(0.5, at(V3(0.075, 0, 0.14), -4)), (1.1, at(V3(0.075, 1.07, 0.11), -14)), (0.3, at(V3(0.075, 1.07, 0.11), -14)), (1.5, at(V3(0.075, 0, 0.14), -4))]
                 }(), view: 60),
    ]

    // MARK: Legs

    /// The ankle of a foot whose ball stays at `ball` while the heel goes up.
    private static func onToes(_ ball: V3, _ pitch: Float) -> V3 {
        let a = pitch * .pi / 180
        return ball + V3(0, Body.ankle * cos(a) + 0.13 * sin(a), Body.ankle * sin(a) - 0.13 * cos(a))
    }
    private static func ease(_ x: Float) -> Float { let x = simd_clamp(x, 0, 1); return x * x * x * (x * (x * 6 - 15) + 10) }
    private static func sides(_ p: inout Pose) { p.hands { p, s in Limb(at: p.long(s, V3(0.18 * s, -0.6, 0)), bend: V3(0.3 * s, 0, -1), palm: V3(-s, 0, 0)) } }

    /// One lunge after another across the room, seen by someone who walks along. The first half is the left foot's step.
    private static func lunging(_ t: Float) -> Pose {
        let half: Float = t < 0.5 ? 0 : 1, u = t * 2 - half, step: Float = 0.7
        func along(_ u: Float) -> Float { u < 0.44 ? step / 2 * ease(u / 0.44) : step / 2 * (1 + ease((u - 0.56) / 0.44)) }
        let down = u < 0.5 ? ease(u / 0.44) : 1 - ease((u - 0.56) / 0.44), z = along(u)
        let p = pose { p in
            p.pelvis = V3(0, 0.945 - 0.42 * down, 0); p.pitch = 3 + 6 * down
            // The one that steps: past the other leg, forward and down on its heel.
            let f = ease(u / 0.3), lift = sin(simd_clamp(u / 0.3, 0, 1) * .pi / 2 + .pi / 2)
            p.footL = Limb(at: V3(0.1, Body.ankle + 0.17 * lift, step * f - z), bend: V3(0.05, 0, 1), pitch: u < 0.3 ? 8 * lift - 10 * sin(simd_clamp(u / 0.3, 0, 1) * .pi) : 0)
            // The one it leaves behind: up on its toes, then off the floor and forward.
            let heel = 52 * ease(u / 0.42), g = ease((u - 0.62) / 0.38), up = sin(simd_clamp((u - 0.62) / 0.38, 0, 1) * .pi / 2)
            let ball = onToes(V3(-0.1, 0, 0.13), heel)
            p.footR = Limb(at: V3(-0.1, ball.y + (Body.ankle + 0.17 - ball.y) * up, ball.z + (step - ball.z) * g - z), bend: V3(-0.03, -0.2 * down, 1), pitch: heel + (8 - heel) * g)
            sides(&p)
        }
        return half == 0 ? p : p.mirrored
    }

    private static let gymLegs: [Movement] = [
        Movement(id: "front-squat", name: "Front squat", aliases: ["Barbell front squat"], primary: [.quads, .glutes], secondary: [.core, .upperBack],
                 steps: ["Bar on the front of your shoulders, elbows high.", "Sit straight down, chest up.", "Drive up and keep your elbows in front."],
                 props: [.barbell(plates: true)], keys: {
                     func rack(_ p: Pose) -> Pose {
                         var p = p
                         let f = p.chestFrame
                         p.hands { p, s in Limb(at: f.point(V3(0.245 * s, 0.258, 0.095)), bend: f.rotation.act(V3(0.25 * s, 0.1, 1)), palm: f.rotation.act(V3(0, 1, 0.4))) }
                         return p
                     }
                     var low = squatBottom
                     low.pitch = 20; low.pelvis = V3(0, 0.47, -0.17); low.neck = -12
                     return [(0.9, rack(squatTop)), (1.7, rack(low)), (0.3, rack(low)), (1.2, rack(squatTop))]
                 }(), view: 60),
        Movement(id: "split-squat", name: "Split squat", aliases: ["Dumbbell split squat", "Static lunge", "Stationary lunge", "Dumbbell static lunge"], primary: [.quads, .glutes], secondary: [.hamstrings, .core],
                 steps: ["One foot well ahead, back heel up.", "Drop straight down until your back knee nearly touches.", "Push through the front foot. Finish one side, then switch."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: {
                     func at(_ y: Float, _ z: Float, _ lean: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = lean
                             p.footL = Limb(at: V3(0.1, Body.ankle, 0.33), bend: V3(0.05, 0, 1))
                             p.footR = Limb(at: V3(-0.1, 0.147, -0.41), bend: V3(-0.02, -0.3, 1), pitch: 50.5)
                             sides(&p)
                         }
                     }
                     return [(0.8, at(0.865, 0, 3)), (1.5, at(0.52, 0.03, 8)), (0.2, at(0.52, 0.03, 8)), (1.0, at(0.865, 0, 3))]
                 }(), view: 65),
        Movement(id: "walking-lunge", name: "Walking lunge", aliases: ["Dumbbell walking lunge", "Walking lunges", "Dumbbell walking lunges"], primary: [.quads, .glutes], secondary: [.hamstrings, .core],
                 steps: ["Take a long step and land on your heel.", "Drop until your back knee nearly touches.", "Push through the front foot and step straight into the next one."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: round(64, 3.8, lunging), view: 70, cycles: true),
        Movement(id: "dumbbell-romanian-deadlift", name: "Dumbbell Romanian deadlift", aliases: ["Dumbbell RDL", "DB RDL", "DB Romanian deadlift"], primary: [.hamstrings, .glutes], secondary: [.lowerBack, .forearms],
                 steps: ["Stand tall with the weights in front of your thighs.", "Push your hips back, weights close to your legs.", "Stop when your hamstrings do. Squeeze up."],
                 props: [.dumbbells(axis: V3(1, 0, 0))], keys: {
                     let top = hanging(0.957, -0.005, 2, x: 0.2, bar: 0.16), low = hanging(0.893, -0.24, 70, x: 0.2, bar: 0.16)
                     return [(0.7, top), (1.8, low), (0.2, low), (1.2, top)]
                 }(), view: 60),
        Movement(id: "single-leg-romanian-deadlift", name: "Single-leg Romanian deadlift", aliases: ["Single-leg RDL", "One-leg RDL", "Single leg deadlift", "Single-leg dumbbell RDL", "Dumbbell single-leg RDL", "Dumbbell single-leg Romanian deadlift", "One-leg Romanian deadlift"], primary: [.hamstrings, .glutes], secondary: [.lowerBack, .core],
                 steps: ["Stand on one leg, the weight in the opposite hand.", "Tip forward as your free leg goes straight back.", "Keep your hips level. Stand up tall, then switch after your reps."],
                 props: [.dumbbell(axis: V3(0, 0, 1), left: false)], keys: {
                     func at(_ lean: Float, _ y: Float, _ z: Float, _ leg: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = lean; p.neck = -lean * 0.3
                             p.footL = Limb(at: V3(0.06, Body.ankle, 0), bend: V3(0.03, 0, 1), yaw: 4)
                             let a = leg * .pi / 180
                             p.footR = Limb(at: p.hip(-1) + V3(0.01, -cos(a), -sin(a)) * (lean < 10 ? 0.812 : lean < 60 ? 0.834 : 0.842), bend: V3(0, -sin(a), cos(a)), pitch: leg * 0.95 + (leg > 5 ? 8 : 0))
                             p.handR = Limb(at: p.long(-1, x: lean > 30 ? 0.2 : 0.285, z: lean > 30 ? p.shoulder(-1).z - 0.03 : 0.03), bend: V3(-0.3, 0, -1), palm: V3(1, 0, 0))
                             p.handL = Limb(at: p.long(1, x: 0.29, z: lean > 30 ? p.shoulder(1).z - 0.12 : 0.03), bend: V3(0.3, 0, -1))
                         }
                     }
                     // By way of a middle, or the free leg would take the short cut and fold.
                     let top = at(2, 0.96, 0, 9), mid = at(38, 0.938, -0.075, 43), low = at(74, 0.895, -0.13, 76)
                     return [(0.6, top), (0.95, mid), (0.95, low), (0.4, low), (0.7, mid), (0.7, top)]
                 }(), view: -70, through: [1, 4]),
        Movement(id: "sumo-deadlift", name: "Sumo deadlift", aliases: ["Barbell sumo deadlift"], primary: [.glutes, .quads, .hamstrings], secondary: [.lowerBack, .upperBack, .forearms, .core],
                 steps: ["Feet wide, toes out, hands inside your knees.", "Chest up, push your knees out and the floor away.", "Bar stays on your legs. Stand tall."],
                 props: [.barbell(plates: true)], keys: {
                     func at(_ y: Float, _ z: Float, _ lean: Float, _ bar: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = lean; p.neck = -lean * 0.35
                             p.feet { s in Limb(at: V3(0.37 * s, Body.ankle, 0), bend: V3(0.72 * s, 0, 1), yaw: 34) }
                             p.hands { p, s in Limb(at: p.long(s, x: 0.17, z: bar), bend: V3(0.4 * s, 0, -1)) }
                         }
                     }
                     let floor = at(0.625, -0.22, 50, 0.115), knee = at(0.77, -0.18, 38, 0.14), top = at(0.91, 0, 0, 0.16)
                     return [(0.5, floor), (0.9, knee), (0.8, top), (0.5, top), (0.8, knee), (0.8, floor)]
                 }(), view: 35, through: [1, 4]),
        Movement(id: "seated-leg-curl", name: "Seated leg curl", aliases: ["Seated hamstring curl", "Leg curl machine", "Seated leg curl machine"], primary: [.hamstrings], secondary: [.calves],
                 steps: ["Back against the pad, the roller behind your ankles.", "Pull your heels down and back under the seat.", "Let them up slowly until your legs are almost straight."],
                 props: [.chair(at: .zero, turn: 0, seat: 0.6, arms: false),
                         .rod(from: .on(.leftAnkle, V3(0.05, -0.055, -0.07)), to: .on(.rightAnkle, V3(-0.05, -0.055, -0.07)), radius: 0.045),
                         .rod(from: .on(.leftKnee, V3(0.05, 0.098, -0.02)), to: .on(.rightKnee, V3(-0.05, 0.098, -0.02)), radius: 0.04),
                         .rod(from: .room(0, 0.555, 0.17), to: .room(0, 0.66, 0.35), radius: 0.016),
                         .rod(from: .room(0, 0.66, 0.35), to: .on(.leftAnkle, V3(-0.11, -0.055, -0.07)), radius: 0.016)], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.715, -0.08); p.pitch = -3
                             p.feet { s in
                                 let a = deg * .pi / 180
                                 return Limb(at: V3(0.11 * s, 0.678, 0.348) + V3(0, -cos(a), sin(a)) * 0.416, bend: V3(0.02 * s, 1, 0.35), pitch: -deg * 0.9 - 4)
                             }
                             p.hands { _, s in Limb(at: V3(0.25 * s, 0.615, -0.02), bend: V3(0.4 * s, 0, -1)) }
                         }
                     }
                     return [(0.5, at(76)), (0.4, at(55)), (0.35, at(33)), (0.35, at(11)), (0.4, at(-9)), (0.4, at(-9)), (0.5, at(11)), (0.45, at(33)), (0.45, at(55)), (0.5, at(76))]
                 }(), view: 70, through: [1, 2, 3, 6, 7, 8], airborne: Set(0..<10)),
        Movement(id: "hip-abduction-machine", name: "Hip abduction machine", aliases: ["Hip abduction", "Seated hip abduction", "Seated hip abduction machine", "Machine hip abduction", "Abductor machine"], primary: [.glutes], secondary: [],
                 steps: ["Sit tall with the pads on the outside of your knees.", "Press your knees apart as far as you can.", "Pause, then bring them in slowly."],
                 props: [.chair(at: .zero, turn: 0, seat: 0.45, arms: false),
                         .block(at: .on(.leftKnee, V3(0.095, 0.01, -0.02)), size: V3(0.045, 0.15, 0.2), turn: 0), .block(at: .on(.rightKnee, V3(-0.095, 0.01, -0.02)), size: V3(0.045, 0.15, 0.2), turn: 0),
                         .rod(from: .on(.leftKnee, V3(0.125, 0, -0.02)), to: .room(0.27, 0.3, 0.02), radius: 0.017), .rod(from: .on(.rightKnee, V3(-0.125, 0, -0.02)), to: .room(-0.27, 0.3, 0.02), radius: 0.017),
                         .rod(from: .room(0.27, 0.3, 0.02), to: .room(-0.27, 0.3, 0.02), radius: 0.02)], keys: {
                     func at(_ out: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.565, -0.06); p.pitch = -4
                             p.feet { s in Limb(at: V3(0.15 * s, Body.ankle, 0.38), bend: V3(out * s, 1, 0.6), yaw: 8) }
                             p.hands { _, s in Limb(at: V3(0.29 * s, 0.47, -0.04), bend: V3(0.6 * s, 0, -1)) }
                         }
                     }
                     return [(0.5, at(-0.05)), (1.0, at(1.0)), (0.6, at(1.0)), (1.4, at(-0.05))]
                 }(), view: 18),
        Movement(id: "cable-glute-kickback", name: "Cable glute kickback", aliases: ["Cable kickback", "Glute kickback", "Cable kickbacks", "Standing cable kickback"], primary: [.glutes], secondary: [.hamstrings],
                 steps: ["Face the machine with the cuff on one ankle and hold on.", "Lean in a little and push that leg straight back.", "Squeeze, then return slowly without arching. Switch after your reps."],
                 props: [.cable(Cable(from: V3(-0.09, 0.12, 0.85), to: .on(.rightAnkle), end: .cuff)), .rod(from: .room(-0.32, 1.12, 0.52), to: .room(0.32, 1.12, 0.52), radius: 0.018),
                         .rod(from: .room(-0.32, 1.12, 0.52), to: .room(-0.32, 0.02, 0.52), radius: 0.022), .rod(from: .room(0.32, 1.12, 0.52), to: .room(0.32, 0.02, 0.52), radius: 0.022),
                         .rod(from: .room(-0.32, 0.02, 0.3), to: .room(-0.32, 0.02, 0.9), radius: 0.022), .rod(from: .room(0.32, 0.02, 0.3), to: .room(0.32, 0.02, 0.9), radius: 0.022), .rod(from: .room(-0.32, 0.02, 0.9), to: .room(0.32, 0.02, 0.9), radius: 0.022)], keys: {
                     func at(_ deg: Float, _ lean: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.962, -0.01 - lean * 0.002); p.pitch = lean; p.neck = -lean * 0.4
                             p.footL = Limb(at: V3(0.08, Body.ankle, 0), bend: V3(0.05, 0, 1), yaw: 5)
                             let a = deg * .pi / 180
                             p.footR = Limb(at: p.hip(-1) + V3(0, -cos(a), -sin(a)) * (deg < 0 ? 0.77 : deg < 30 ? 0.785 : 0.838), bend: V3(0, 0, 1), pitch: 10 + max(deg, 0) * 0.5)
                             p.hands { _, s in Limb(at: V3(0.2 * s, 1.12, 0.52), bend: V3(0.5 * s, -1, -0.4), palm: V3(0, -1, 0)) }
                         }
                     }
                     return [(0.5, at(-8, 12)), (0.5, at(16, 15.5)), (0.5, at(38, 19)), (0.4, at(38, 19)), (0.75, at(16, 15.5)), (0.75, at(-8, 12))]
                 }(), view: -70, through: [1, 4]),
        Movement(id: "seated-calf-raise", name: "Seated calf raise", aliases: ["Seated calf raises", "Seated calf raise machine"], primary: [.calves], secondary: [],
                 steps: ["Balls of your feet on the edge, the pad on your thighs.", "Push up onto your toes as high as you can.", "Pause, then lower your heels past level."],
                 props: [.bench(from: -0.2, to: 0.13, top: 0.45), .step(z: 0.46, height: 0.1),
                         .rod(from: .on(.leftKnee, V3(0.08, 0.108, -0.03)), to: .on(.rightKnee, V3(-0.08, 0.108, -0.03)), radius: 0.043),
                         .rod(from: .on(.leftKnee, V3(0.12, 0.108, -0.03)), to: .room(0.23, 0.42, 0.95), radius: 0.018), .rod(from: .on(.rightKnee, V3(-0.12, 0.108, -0.03)), to: .room(-0.23, 0.42, 0.95), radius: 0.018),
                         .rod(from: .room(-0.23, 0.42, 0.95), to: .room(0.23, 0.42, 0.95), radius: 0.02), .rod(from: .room(0.23, 0.42, 0.95), to: .room(0.23, 0.02, 0.95), radius: 0.022), .rod(from: .room(-0.23, 0.42, 0.95), to: .room(-0.23, 0.02, 0.95), radius: 0.022), .rod(from: .room(-0.23, 0.02, 0.95), to: .room(0.23, 0.02, 0.95), radius: 0.022)], keys: {
                     func at(_ pitch: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.565, -0.02); p.pitch = 2
                             p.feet { s in Limb(at: onToes(V3(0.11 * s, 0.1, 0.505), pitch), bend: V3(0.02 * s, 1, 0.5), pitch: pitch) }
                             let s = p.solve()
                             for (side, thigh, shin) in [(Float(1), Bone.thighL, Bone.shinL), (-1, .thighR, .shinR)] {
                                 p.setHand(side, at: simd_mix(s[thigh].origin, s[shin].origin, V3(repeating: 0.5)) + V3(0.02 * side, 0.098, 0), bend: V3(0.7 * side, -0.2, -1))
                             }
                         }
                     }
                     return [(0.4, at(-15)), (0.8, at(34)), (0.6, at(34)), (1.3, at(-15))]
                 }(), view: 65),
    ]

    // MARK: Core and carries

    private static let gymCore: [Movement] = [
        Movement(id: "cable-crunch", name: "Cable crunch", aliases: ["Kneeling cable crunch", "Rope crunch", "Kneeling rope crunch"], primary: [.core], secondary: [.obliques],
                 steps: ["Kneel facing the pulley with the rope beside your head.", "Round your back and bring your elbows toward your thighs.", "Come up slowly. Your hips stay where they are."],
                 props: [.mat, .cable(Cable(from: V3(0, 2.1, 0.62), end: .rope))], keys: {
                     func at(_ pitch: Float, _ spine: Float, _ neck: Float, _ z: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.525, z); p.pitch = pitch; p.spine = spine; p.neck = neck
                             p.feet { s in Limb(at: V3(0.092 * s, 0.055, -0.4), bend: V3(0, -1, 0.35), pitch: 166) }
                             let f = p.chestFrame
                             p.hands { _, s in Limb(at: f.point(V3(0.125 * s, 0.46, 0.075)), bend: f.rotation.act(V3(0.35 * s, -0.7, 1))) }
                         }
                     }
                     return [(0.5, at(6, 6, 2, 0)), (1.2, at(34, 52, 14, -0.1)), (0.5, at(34, 52, 14, -0.1)), (1.5, at(6, 6, 2, 0))]
                 }(), view: 65),
        Movement(id: "pallof-press", name: "Pallof press", aliases: ["Cable Pallof press", "Pallof press (cable)", "Anti-rotation press"], primary: [.core, .obliques], secondary: [.shoulders],
                 steps: ["Stand side-on to the cable, the handle at your chest.", "Press straight out and don't let it turn you.", "Hold, then bring it back slowly. Switch sides after your reps."],
                 props: [.cable(Cable(from: V3(1.25, 1.24, 0.3), to: .on(.leftHand), end: .handle))], keys: {
                     func at(_ z: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.945, 0); p.pitch = 2
                             p.feet { s in Limb(at: V3(0.17 * s, Body.ankle, 0), bend: V3(0.1 * s, 0, 1), yaw: 8) }
                             p.hands { p, s in Limb(at: V3(s > 0 ? 0.03 : -0.045, 1.24, z), bend: V3(1 * s, -0.8, -0.3), palm: V3(-s, 0, 0)) }
                         }
                     }
                     return [(0.6, at(0.21)), (1.0, at(0.565)), (0.9, at(0.565)), (1.1, at(0.21))]
                 }(), view: 30),
        Movement(id: "russian-twist", name: "Russian twist", aliases: ["Russian twists", "Weighted Russian twist", "Medicine ball Russian twist"], primary: [.obliques, .core], secondary: [.hipFlexors],
                 steps: ["Sit back with a long spine and your feet off the floor.", "Turn your chest and take the weight to one side.", "Turn to the other side. Your knees stay still."],
                 props: [.mat, .ball], keys: {
                     func at(_ twist: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.125, -0.12); p.pitch = -36; p.spine = 8; p.twist = twist; p.neck = 12
                             p.feet { s in Limb(at: V3(0.06 * s, 0.17, 0.62), bend: V3(0.02 * s, 1, 0.1), pitch: 0) }
                             let f = p.chestFrame
                             p.hands { _, s in Limb(at: f.point(V3(0.1 * s, 0.15 - 0.2 * abs(twist) / 46, 0.39)), bend: f.rotation.act(V3(1 * s, -0.6, -0.2))) }
                         }
                     }
                     return [(0.3, at(46)), (0.45, at(0)), (0.45, at(-46)), (0.3, at(-46)), (0.45, at(0)), (0.45, at(46))]
                 }(), view: 40, through: [1, 4], airborne: Set(0..<6)),
        Movement(id: "farmers-carry", name: "Farmer's carry", aliases: ["Farmers carry", "Farmer carry", "Farmer's walk", "Farmers walk", "Dumbbell farmer's carry"], primary: [.forearms, .core], secondary: [.upperBack, .glutes, .calves],
                 steps: ["Pick up heavy weights and stand tall.", "Walk with short, even steps.", "Shoulders down and level. Don't lean."],
                 props: [.dumbbells(axis: V3(0, 0, 1))], keys: round(24, 1.12) { t in
                     var p = walking(t)
                     p.twist *= 0.4
                     p.hands { p, s in Limb(at: p.long(s, V3(0.2 * s, -0.6, 0.01)), bend: V3(0.3 * s, 0, -1), palm: V3(-s, 0, 0)) }
                     return p
                 }, view: 60, cycles: true),
    ]
}
