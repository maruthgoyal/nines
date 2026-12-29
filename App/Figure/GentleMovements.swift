import Foundation
import simd

/// Light work: seated, with a band, or with something to hold on to. Ordinary exercises like the rest, for anyone the coach gives them to.
extension MovementLibrary {
    static let gentle: [Movement] = seatedMoves + bandMoves + supportedMoves + easyFloor

    // MARK: Helpers

    private static let chair = Prop.chair(at: .zero, turn: 0, seat: 0.45, arms: false)
    /// Its back is within reach of someone standing behind it.
    private static let chairInFront = Prop.chair(at: V3(0, 0, 0.66), turn: 0, seat: 0.45, arms: false)
    /// Where a hand rests on that back.
    private static let rail = V3(0.16, 0.935, 0.43)

    /// Tall on the front half of a chair, feet flat, hands on the thighs.
    private static func seated(_ edit: (inout Pose) -> Void = { _ in }) -> Pose {
        pose { p in
            p.pelvis = V3(0, 0.565, -0.02)
            p.feet { s in Limb(at: V3(0.12 * s, Body.ankle, 0.42), bend: V3(0.05 * s, 1, 0.6), yaw: 5) }
            p.hands { _, s in Limb(at: V3(0.13 * s, 0.622, 0.26), bend: V3(0.7 * s, -0.2, -1)) }
            edit(&p)
        }
    }
    /// Behind a chair with both hands on it.
    private static func holding(_ edit: (inout Pose) -> Void = { _ in }) -> Pose {
        pose { p in
            p.hands { _, s in Limb(at: V3(rail.x * s, rail.y, rail.z), bend: V3(0.5 * s, -0.5, -1)) }
            edit(&p)
        }
    }
    /// A move done on one side and then the other.
    private static func bothSides(_ keys: [(seconds: Float, pose: Pose)]) -> [(seconds: Float, pose: Pose)] { keys + keys.map { ($0.seconds, $0.pose.mirrored) } }
    /// The same, with both feet down behind the chair in between.
    private static func eachLeg(_ keys: [(seconds: Float, pose: Pose)]) -> [(seconds: Float, pose: Pose)] { bothSides(keys + [(0.4, holding())]) }

    // MARK: Seated

    private static let seatedMoves: [Movement] = [
        Movement(id: "sit-to-stand", name: "Sit to stand", aliases: ["Chair stand", "Chair stands", "Sit-to-stand from a chair", "Chair sit to stand"], primary: [.quads, .glutes], secondary: [.hamstrings, .core],
                 steps: ["Sit near the front, feet under your knees.", "Lean forward, nose over your toes.", "Push through your feet and stand tall.", "Reach back with your hips and lower slowly."],
                 props: [chair], keys: {
                     func at(_ y: Float, _ z: Float, _ lean: Float, _ hand: V3) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, y, z); p.pitch = lean; p.neck = -lean * 0.4
                             p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, 0.32), bend: V3(0.12 * s, 0.3, 1), yaw: 6) }
                             p.hands { p, s in Limb(at: p.shoulder(s) + V3(hand.x * s, hand.y, hand.z), bend: V3(0.7 * s, -1, -0.2)) }
                         }
                     }
                     let sit = at(0.565, 0.02, 2, V3(-0.02, -0.26, 0.36)), lean = at(0.575, 0.05, 38, V3(-0.02, -0.12, 0.44)), up = at(0.965, 0.32, 0, V3(0.05, -0.52, 0.2))
                     return [(0.7, sit), (0.9, lean), (1.2, up), (0.5, up), (1.4, lean), (0.8, sit)]
                 }(), view: 75, through: [1, 4]),
        Movement(id: "seated-march", name: "Seated march", aliases: ["Chair march", "Seated marching", "Seated knee lift", "Seated knee lifts"], primary: [.hipFlexors], secondary: [.core, .quads],
                 steps: ["Sit tall, hands light on the chair or your legs.", "Lift one knee, foot hanging loose.", "Lower it softly and switch."],
                 props: [chair], keys: {
                     func hands(_ p: inout Pose) { p.hands { _, s in Limb(at: V3(0.29 * s, 0.47, 0.02), bend: V3(0.6 * s, 0, -1)) } }
                     let down = seated(hands)
                     let up = seated { p in hands(&p); p.footL = Limb(at: V3(0.12, 0.24, 0.37), bend: V3(0.05, 1, 0.5), pitch: 12, yaw: 5) }
                     return bothSides([(0.8, up), (0.3, up), (0.8, down), (0.2, down)])
                 }(), view: 70),
        Movement(id: "seated-knee-extension", name: "Seated knee extension", aliases: ["Seated leg extension", "Chair knee extension", "Long arc quad", "Seated knee extensions", "Seated leg lift"], primary: [.quads], secondary: [.hipFlexors],
                 steps: ["Sit tall with your thighs on the chair.", "Straighten one knee and pull your toes up.", "Hold for a moment, then lower slowly."],
                 props: [chair], keys: {
                     // On the arc the shin makes, so the thigh stays on the seat.
                     func at(_ deg: Float) -> Pose {
                         seated { p in
                             let hip = p.pelvis + V3(Body.hipWidth, -Body.hipDrop, 0), knee = hip + simd_normalize(V3(0.03, -0.01, 0.43)) * 0.428, a = deg * .pi / 180
                             p.footL = Limb(at: knee + V3(0, -cos(a), sin(a)) * 0.418, bend: V3(0, 1, 0.1), pitch: -deg * 1.02, yaw: 4)
                         }
                     }
                     return bothSides([(0.5, at(6)), (0.5, at(35)), (0.6, at(88)), (0.8, at(88)), (0.8, at(35)), (0.6, at(6))])
                 }(), view: 75, through: [1, 4, 7, 10]),
        Movement(id: "seated-heel-toe-raise", name: "Seated heel and toe raise", aliases: ["Seated heel raise", "Seated heel raises", "Seated heel-toe raises", "Seated heel and toe raises", "Seated ankle pumps"], primary: [.calves], secondary: [],
                 steps: ["Sit tall, feet flat under your knees.", "Lift your heels high, then set them down.", "Lift your toes, heels down."],
                 props: [chair], keys: {
                     func at(_ deg: Float) -> Pose {
                         seated { p in
                             // Turns around the ball of the foot going up, and around the heel going back.
                             let a = deg * .pi / 180, pivot: Float = deg > 0 ? 0.13 : -0.05
                             let ankle = V3(0, 0, 0.40 + pivot) - V3(0, -Body.ankle * cos(a) - pivot * sin(a), -Body.ankle * sin(a) + pivot * cos(a))
                             p.feet { s in Limb(at: ankle + V3(0.12 * s, 0, 0), bend: V3(0.02 * s, 1, 0.6), pitch: deg) }
                             p.hands { _, s in Limb(at: V3(0.13 * s, 0.622 + max(0, ankle.y - Body.ankle) * 0.6, 0.24), bend: V3(0.7 * s, -0.2, -1)) }
                         }
                     }
                     return [(0.7, at(36)), (0.5, at(36)), (0.7, at(0)), (0.2, at(0)), (0.6, at(-24)), (0.5, at(-24)), (0.6, at(0)), (0.2, at(0))]
                 }(), view: 75),
        Movement(id: "seated-cat-cow", name: "Seated cat-cow", aliases: ["Seated cat cow", "Chair cat-cow", "Chair cat cow"], primary: [.lowerBack], secondary: [.upperBack, .core],
                 steps: ["Sit near the front, hands on your knees.", "Breathe out and round your back.", "Breathe in, lift your chest and look ahead."],
                 props: [chair], keys: {
                     func at(_ lean: Float, _ spine: Float, _ neck: Float) -> Pose {
                         seated { p in p.pitch = lean; p.spine = spine; p.neck = neck; p.hands { _, s in Limb(at: V3(0.13 * s, 0.622, 0.30), bend: V3(0.8 * s, -0.1, -1)) } }
                     }
                     return [(2.0, at(-14, 48, 26)), (0.4, at(-14, 48, 26)), (2.0, at(12, -22, -18)), (0.4, at(12, -22, -18))]
                 }(), view: 80),
        Movement(id: "seated-twist", name: "Seated twist", aliases: ["Seated trunk rotation", "Seated spinal twist", "Chair twist", "Seated torso twist"], primary: [.obliques], secondary: [.lowerBack],
                 steps: ["Sit tall with your arms crossed on your chest.", "Turn your chest to one side, hips still.", "Breathe, come back, and turn the other way."],
                 props: [chair], keys: {
                     func at(_ t: Float) -> Pose {
                         seated { p in
                             p.twist = t
                             let f = p.chestFrame
                             p.handL = Limb(at: f.point(V3(-0.09, 0.135, 0.165)), bend: f.rotation.act(V3(0.8, -0.8, 0.5)))
                             p.handR = Limb(at: f.point(V3(0.09, 0.07, 0.195)), bend: f.rotation.act(V3(-0.8, -0.8, 0.5)))
                         }
                     }
                     return [(1.3, at(42)), (0.9, at(42)), (1.1, at(0)), (1.3, at(-42)), (0.9, at(-42)), (1.1, at(0))]
                 }(), view: 25, through: [2, 5]),
        Movement(id: "seated-side-bend", name: "Seated side bend", aliases: ["Seated side stretch", "Chair side bend", "Seated side reach"], primary: [.obliques], secondary: [.lats],
                 steps: ["Sit tall and hold the seat with one hand.", "Reach the other arm up and over.", "Both hips stay heavy. Breathe, then switch."],
                 props: [chair], keys: {
                     let start = seated { p in p.hands { _, s in Limb(at: V3(0.27 * s, 0.47, -0.02), bend: V3(0.7 * s, 0, -1)) } }
                     let up = seated { p in p.handR = Limb(at: V3(-0.27, 0.47, -0.02), bend: V3(-0.7, 0, -1)); p.handL = Limb(at: p.long(1, V3(0.12, 1, 0.05)), bend: V3(0.7, 0, -1)) }
                     let over = seated { p in p.roll = 17; p.pelvis.x = 0.0; p.handR = Limb(at: V3(-0.27, 0.47, -0.02), bend: V3(-0.7, 0, -1)); p.handL = Limb(at: p.long(1, V3(-0.62, 1, 0.08)), bend: V3(0.7, 0.4, -1)) }
                     // Out to the side and up, not past the face.
                     let wide = seated { p in p.handR = Limb(at: V3(-0.27, 0.47, -0.02), bend: V3(-0.7, 0, -1)); p.handL = Limb(at: p.long(1, V3(1, 0.1, 0.05)), bend: V3(0, -0.3, -1)) }
                     return bothSides([(0.8, wide), (0.7, up), (0.8, over), (1.4, over), (0.8, up), (0.7, wide), (0.8, start), (0.2, start)])
                 }(), view: 10),
        Movement(id: "seated-hamstring-stretch", name: "Seated hamstring stretch", aliases: ["Chair hamstring stretch"], primary: [.hamstrings], secondary: [.calves],
                 steps: ["Sit near the front, one leg long, heel down.", "Tip forward from your hips, back flat.", "Stop at a mild pull and breathe. Then switch."],
                 props: [chair], keys: {
                     func at(_ lean: Float) -> Pose {
                         seated { p in
                             p.pelvis.z = 0.06; p.pitch = lean; p.neck = -lean * 0.3
                             p.footL = Limb(at: V3(0.11, 0.085, 0.758), bend: V3(0, 1, 0.5), pitch: -32)
                             p.footR = Limb(at: V3(-0.13, Body.ankle, 0.42), bend: V3(-0.05, 1, 0.6), yaw: 5)
                             p.handL = Limb(at: V3(0.12, 0.60 - lean * 0.0012, 0.31 + lean * 0.0012), bend: V3(0.9, 0, -1))
                             p.handR = Limb(at: V3(-0.14, 0.622, 0.31 + lean * 0.0012), bend: V3(-0.9, 0, -1))
                         }
                     }
                     return [(1.0, at(2)), (1.6, at(33)), (2.4, at(35)), (1.2, at(2))]
                 }(), view: 78),
        Movement(id: "seated-arm-raise", name: "Seated arm raise", aliases: ["Seated overhead reach", "Seated front raise", "Seated arm raises"], primary: [.shoulders], secondary: [.upperBack],
                 steps: ["Sit tall, arms by your sides.", "Lift both arms in front, as high as is comfortable.", "Lower slowly. Ribs stay down."],
                 props: [chair], keys: {
                     func at(_ deg: Float) -> Pose {
                         seated { p in p.hands { p, s in let a = deg * .pi / 180; let way = simd_normalize(V3(0.17 * s, -cos(a), sin(a))); return Limb(at: p.long(s, way), bend: V3(0.7 * s, -0.4, -0.4)) } }
                     }
                     return [(1.6, at(158)), (0.5, at(158)), (1.8, at(12)), (0.4, at(12))]
                 }(), view: 70),
    ]

    // MARK: With a band

    /// A loop just above the knees, which the knees push out against on the way down.
    private static func bandSquat(_ depth: Float) -> [(seconds: Float, pose: Pose)] {
        func knees(_ p: Pose, _ out: Float) -> Pose { var p = held(p); p.footL.bend.x = out; p.footR.bend.x = -out; return p }
        let up = knees(squatTop, 0.1), down = knees(.mix(squatTop, squatBottom, depth), 0.55)
        return [(0.8, up), (1.7, down), (0.5, down), (1.1, up)]
    }
    private static let bandMoves: [Movement] = [
        Movement(id: "band-squat", name: "Band squat", aliases: ["Band squats", "Banded squat", "Banded squats", "Loop band squat", "Mini band squat", "Banded bodyweight squat", "Slow band squat"], primary: [.quads, .glutes], secondary: [.core],
                 steps: ["Band just above your knees, feet a little wider than your hips.", "Sit down and back, pushing your knees out against the band.", "Stand up tall and keep the band tight."],
                 props: [.band(Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true))], keys: bandSquat(1), view: 28),
        Movement(id: "band-half-squat", name: "Half band squat", aliases: ["Band half squat", "Banded half squat", "Mini band half squat"], primary: [.quads, .glutes], secondary: [.core],
                 steps: ["Band just above your knees, feet a little wider than your hips.", "Sit halfway down, pushing your knees out against the band.", "Stand up tall and keep the band tight."],
                 props: [.band(Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true))], keys: bandSquat(0.55), view: 28),
        Movement(id: "band-pull-apart", name: "Band pull-apart", aliases: ["Band pull apart", "Band pull-aparts", "Resistance band pull-apart"], primary: [.upperBack], secondary: [.shoulders],
                 steps: ["Hold the band at chest height, arms long.", "Open your arms until it meets your chest.", "Come back slowly. Shoulders stay low."],
                 props: [.band(Band(path: [.on(.leftHand), .on(.rightHand)]))], keys: {
                     func at(_ deg: Float) -> Pose { pose { p in p.hands { p, s in let a = deg * .pi / 180; return Limb(at: p.long(s, V3(sin(a) * s, -0.08, cos(a))), bend: V3(0.2 * s, -1, -0.3)) } } }
                     return [(1.1, at(72)), (0.5, at(72)), (1.5, at(-4)), (0.4, at(-4))]
                 }(), view: 28),
        Movement(id: "seated-band-row", name: "Seated band row", aliases: ["Chair band row", "Band row", "Resistance band row"], primary: [.upperBack, .lats], secondary: [.biceps],
                 steps: ["Loop the band under both feet and sit tall.", "Pull your elbows back past your ribs.", "Squeeze your shoulder blades, then let go slowly."],
                 props: [chair, .band(Band(path: [.on(.leftHand), .on(.leftFoot), .on(.rightFoot), .on(.rightHand)]))], keys: {
                     /// Without a place for the hands, the arms are long and reach for the feet.
                     func at(_ hand: (y: Float, z: Float)?, _ lean: Float) -> Pose {
                         seated { p in
                             p.pitch = lean
                             p.feet { s in Limb(at: V3(0.1 * s, 0.1, 0.68), bend: V3(0.03 * s, 1, 0.5), pitch: -28) }
                             p.hands { p, s in Limb(at: hand.map { V3(0.2 * s, $0.y, $0.z) } ?? p.long(s, V3(0, -0.42, 1)), bend: V3(0.4 * s, -0.4, -1)) }
                         }
                     }
                     return [(0.4, at(nil, 5)), (1.1, at((0.73, 0.14), -2)), (0.5, at((0.73, 0.14), -2)), (1.5, at(nil, 5))]
                 }(), view: 72),
        Movement(id: "band-chest-press", name: "Seated band chest press", aliases: ["Band chest press", "Resistance band chest press", "Chair band chest press"], primary: [.chest, .triceps], secondary: [.shoulders],
                 steps: ["Band flat across your back, under your arms.", "Press both hands forward at chest height.", "Bring them back slowly, elbows a little low."],
                 props: [chair, .band(Band(path: [.on(.leftHand), .on(.back), .on(.rightHand)]))], keys: {
                     let out = seated { p in p.hands { p, s in Limb(at: p.long(s, V3(-0.05 * s, -0.06, 1)), bend: V3(1 * s, -0.8, 0)) } }
                     let back = seated { p in p.hands { p, s in Limb(at: p.shoulder(s) + V3(0.08 * s, -0.1, 0.24), bend: V3(1 * s, -0.8, -0.8)) } }
                     return [(1.0, out), (0.4, out), (1.4, back), (0.4, back)]
                 }(), view: 65),
        Movement(id: "band-biceps-curl", name: "Band biceps curl", aliases: ["Band curl", "Resistance band curl", "Band bicep curl", "Resistance band biceps curl"], primary: [.biceps], secondary: [.forearms],
                 steps: ["Stand on the middle of the band.", "Curl up with your elbows by your sides.", "Lower slowly all the way."],
                 props: [.band(Band(path: [.on(.leftHand), .on(.leftFoot), .on(.rightFoot), .on(.rightHand)]))], keys: arms[0].keys, view: 45, through: arms[0].through),
        Movement(id: "band-external-rotation", name: "Band external rotation", aliases: ["Band shoulder external rotation", "Banded external rotation", "Resistance band external rotation"], primary: [.shoulders], secondary: [.upperBack],
                 steps: ["Elbows bent and tucked to your sides.", "Turn your hands out, elbows still.", "Come back slowly. Small and smooth is right."],
                 props: [.band(Band(path: [.on(.leftHand), .on(.rightHand)]))], keys: {
                     func at(_ deg: Float) -> Pose {
                         pose { p in p.hands { p, s in
                             let elbow = p.shoulder(s) + V3(0.05 * s, -Body.upperArm * 0.98, 0.02), a = deg * .pi / 180, hand = elbow + V3(sin(a) * s, 0.02, cos(a)) * (Body.forearm + Body.grip) * 0.985
                             return Limb(at: hand, bend: simd_normalize(elbow - (p.shoulder(s) + hand) / 2))
                         } }
                     }
                     return [(0.5, at(12)), (0.6, at(33)), (0.6, at(54)), (0.6, at(54)), (0.8, at(33)), (0.8, at(12)), (0.3, at(-12)), (0.4, at(-12))]
                 }(), view: 20, through: [0, 1, 4, 5]),
        Movement(id: "seated-band-hip-abduction", name: "Seated band hip abduction", aliases: ["Seated band abduction", "Seated banded clamshell", "Seated hip abduction with band", "Seated band knee press-out"], primary: [.glutes], secondary: [],
                 steps: ["Band just above your knees, feet under them.", "Press both knees out against it.", "Hold, then bring them in slowly."],
                 props: [chair, .band(Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true))], keys: {
                     func at(_ out: Float) -> Pose {
                         seated { p in
                             p.feet { s in Limb(at: V3(0.14 * s, Body.ankle, 0.40), bend: V3(out * s, 1, 0.6), yaw: 8) }
                             p.hands { _, s in Limb(at: V3(0.29 * s, 0.47, -0.02), bend: V3(0.6 * s, 0, -1)) }
                         }
                     }
                     return [(1.0, at(1.0)), (0.7, at(1.0)), (1.3, at(-0.02)), (0.3, at(-0.02))]
                 }(), view: 18),
        Movement(id: "seated-band-leg-press", name: "Seated band leg press", aliases: ["Band leg press", "Chair band leg press"], primary: [.quads, .glutes], secondary: [.calves],
                 steps: ["Band under one foot, an end in each hand.", "Press that foot away until your leg is long.", "Bend the knee again slowly. Then switch."],
                 props: [chair, .band(Band(path: [.on(.leftHand), .on(.rightFoot), .on(.rightHand)]))], keys: {
                     // The right leg works: it's the one that faces you.
                     func at(_ ankle: V3, _ pitch: Float) -> Pose {
                         seated { p in
                             p.footR = Limb(at: ankle, bend: V3(-0.05, 1, 0.3), pitch: pitch)
                             p.hands { p, s in Limb(at: V3(0.2 * s, 0.76, 0.13), bend: V3(0.7 * s, -0.4, -1)) }
                         }
                     }
                     return [(0.4, at(V3(-0.11, 0.42, 0.42), -40)), (1.2, at(V3(-0.10, 0.40, 0.80), -62)), (0.5, at(V3(-0.10, 0.40, 0.80), -62)), (1.5, at(V3(-0.11, 0.42, 0.42), -40))]
                 }(), view: -72),
        Movement(id: "band-side-step", name: "Band side step", aliases: ["Lateral band walk", "Band lateral walk", "Banded side step", "Banded lateral walk", "Monster walk"], primary: [.glutes], secondary: [.quads],
                 steps: ["Band above your knees, knees soft.", "Step to the side and keep the band tight.", "Follow with the other foot. Then go back."],
                 props: [.band(Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true))], keys: {
                     func at(_ x: Float, _ l: Float, _ r: Float, up: Float = 0) -> Pose {
                         pose { p in
                             p.pelvis = V3(x, 0.89, -0.06); p.pitch = 14; p.neck = -5
                             p.footL = Limb(at: V3(l, Body.ankle + (up > 0 ? 0.05 : 0), 0), bend: V3(0.25, 0, 1), yaw: 4)
                             p.footR = Limb(at: V3(r, Body.ankle + (up < 0 ? 0.05 : 0), 0), bend: V3(-0.25, 0, 1), yaw: 4)
                             p.hands { p, s in Limb(at: p.pelvisFrame.point(V3(0.165 * s, 0.06, 0.09)), bend: V3(1 * s, 0, -0.5)) }
                         }
                     }
                     let home = at(-0.15, 0, -0.3)
                     return [(0.3, home), (0.4, at(-0.2, 0.1, -0.3, up: 1)), (0.4, at(0, 0.3, -0.3)), (0.4, at(0.2, 0.3, -0.1, up: -1)), (0.4, at(0.15, 0.3, 0)), (0.3, at(0.15, 0.3, 0)),
                             (0.4, at(0.2, 0.3, -0.1, up: -1)), (0.4, at(0, 0.3, -0.3)), (0.4, at(-0.2, 0.1, -0.3, up: 1)), (0.4, home)]
                 }(), view: 8, through: [1, 3, 6, 8]),
    ]

    // MARK: With something to hold

    private static let supportedMoves: [Movement] = [
        Movement(id: "supported-heel-raise", name: "Supported heel raise", aliases: ["Heel raise with chair", "Heel raises with chair", "Chair-supported heel raise", "Supported calf raise", "Heel raises holding a chair"], primary: [.calves], secondary: [],
                 steps: ["Stand behind a sturdy chair and hold its back.", "Rise onto your toes, body tall.", "Lower slowly until your heels touch."],
                 props: [chairInFront], keys: {
                     func at(_ deg: Float) -> Pose {
                         holding { p in
                             let a = deg * .pi / 180, ankle = V3(0, 0, 0.13) - V3(0, -Body.ankle * cos(a) - 0.13 * sin(a), -Body.ankle * sin(a) + 0.13 * cos(a))
                             p.pelvis = V3(0, ankle.y - Body.ankle + Body.standing, ankle.z)
                             p.feet { s in Limb(at: ankle + V3(0.1 * s, 0, 0), bend: V3(0, 0, 1), pitch: deg) }
                         }
                     }
                     return [(1.0, at(34)), (0.6, at(34)), (1.5, at(0)), (0.4, at(0))]
                 }(), view: 75),
        Movement(id: "supported-hip-abduction", name: "Supported side leg raise", aliases: ["Standing hip abduction", "Side leg raise with chair", "Standing side leg raise", "Supported hip abduction", "Side leg raises"], primary: [.glutes], secondary: [.obliques],
                 steps: ["Hold the chair and stand tall on one leg.", "Lift the other leg out to the side.", "Keep your body upright. Lower slowly, then switch."],
                 props: [chairInFront], keys: {
                     func at(_ deg: Float) -> Pose {
                         holding { p in
                             p.pelvis.x = -0.03
                             let a = deg * .pi / 180, hip = p.pelvis + V3(Body.hipWidth, -Body.hipDrop, 0)
                             p.footR = Limb(at: V3(-0.1, Body.ankle, 0), bend: V3(0, 0, 1), yaw: 8)
                             p.footL = Limb(at: hip + V3(sin(a), -cos(a), 0) * 0.843, bend: V3(0, 0, 1), pitch: 4, yaw: 4)
                         }
                     }
                     return eachLeg([(1.1, at(30)), (0.5, at(30)), (1.3, at(3)), (0.3, at(3))])
                 }(), view: 178),
        Movement(id: "supported-hip-extension", name: "Supported back leg raise", aliases: ["Standing hip extension", "Back leg raise with chair", "Supported hip extension", "Standing back leg raise", "Back leg raises"], primary: [.glutes], secondary: [.hamstrings, .lowerBack],
                 steps: ["Hold the chair and stand tall on one leg.", "Move the other leg straight back.", "Don't lean or arch. Lower slowly, then switch."],
                 props: [chairInFront], keys: {
                     func at(_ deg: Float, _ lean: Float) -> Pose {
                         holding { p in
                             p.pitch = lean
                             let a = deg * .pi / 180, hip = p.pelvisFrame.point(V3(Body.hipWidth, -Body.hipDrop, 0))
                             p.footL = Limb(at: hip + V3(0, -cos(a), -sin(a)) * 0.845, bend: V3(0, 0, 1), pitch: 4 + deg * 0.2)
                         }
                     }
                     return eachLeg([(1.1, at(28, 7)), (0.5, at(28, 7)), (1.3, at(1, 2)), (0.3, at(1, 2))])
                 }(), view: 78),
        Movement(id: "supported-knee-curl", name: "Supported standing knee curl", aliases: ["Standing hamstring curl", "Standing knee curl", "Hamstring curl with chair", "Standing leg curl"], primary: [.hamstrings], secondary: [.calves],
                 steps: ["Hold the chair, knees side by side.", "Bend one knee, heel toward your seat.", "Lower slowly, then switch."],
                 props: [chairInFront], keys: {
                     func at(_ deg: Float) -> Pose {
                         holding { p in
                             let a = deg * .pi / 180, knee = p.pelvis + V3(Body.hipWidth, -Body.hipDrop - 0.428, 0.02)
                             p.footL = Limb(at: knee + V3(0, -cos(a), -sin(a)) * 0.418, bend: V3(0, -0.1, 1), pitch: deg * 0.6)
                         }
                     }
                     return eachLeg([(0.6, at(48)), (0.6, at(92)), (0.5, at(92)), (0.8, at(48)), (0.7, at(5))])
                 }(), view: 78, through: [0, 3, 6, 9]),
        Movement(id: "supported-mini-squat", name: "Supported mini squat", aliases: ["Mini squat with chair", "Mini squat", "Mini squats", "Chair-supported squat", "Supported squat"], primary: [.quads, .glutes], secondary: [.hamstrings],
                 steps: ["Hold the chair, feet hip width apart.", "Sit back a little, knees over your toes.", "Only go as low as feels good, then stand tall."],
                 props: [chairInFront], keys: {
                     let up = holding { p in p.pelvis = V3(0, 0.964, -0.03); p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, -0.05), bend: V3(0.15 * s, 0, 1), yaw: 8) } }
                     let down = holding { p in p.pelvis = V3(0, 0.765, -0.26); p.pitch = 24; p.neck = -10; p.feet { s in Limb(at: V3(0.13 * s, Body.ankle, -0.05), bend: V3(0.15 * s, 0, 1), yaw: 8) } }
                     return [(1.5, down), (0.4, down), (1.1, up), (0.4, up)]
                 }(), view: 75),
        Movement(id: "single-leg-stand", name: "Supported single-leg stand", aliases: ["Single-leg stand", "Single leg stand", "One-leg stand", "Single leg balance", "Single-leg balance"], primary: [.glutes, .core], secondary: [.calves],
                 steps: ["Stand behind a chair, fingertips on its back.", "Lift one foot and stand tall.", "Look at one spot and breathe. Then switch."],
                 props: [chairInFront], keys: breathing(holding { p in
                     p.pelvis.x = -0.05; p.footR = Limb(at: V3(-0.09, Body.ankle, 0), bend: V3(0, 0, 1), yaw: 4)
                     p.footL = Limb(at: V3(0.06, 0.27, -0.16), bend: V3(0.05, 0.2, 1), pitch: 25)
                 }), view: 70),
        Movement(id: "tandem-stand", name: "Heel-to-toe stand", aliases: ["Tandem stand", "Tandem stance", "Heel to toe stand", "Tandem balance"], primary: [.core, .calves], secondary: [.glutes],
                 steps: ["Stand behind a chair, fingertips on its back.", "Set one heel right in front of the other toes.", "Stand tall and breathe. Then switch feet."],
                 props: [chairInFront], keys: breathing(holding { p in
                     p.pelvis = V3(0, 0.945, 0)
                     p.footL = Limb(at: V3(0.012, Body.ankle, 0.13), bend: V3(0.05, 0, 1)); p.footR = Limb(at: V3(-0.012, Body.ankle, -0.135), bend: V3(-0.05, 0, 1))
                 }), view: 70),
        Movement(id: "wall-push-up", name: "Wall push-up", aliases: ["Wall pushup", "Wall press-up", "Wall push-ups", "Wall push up"], primary: [.chest, .triceps], secondary: [.shoulders, .core],
                 steps: ["Hands on the wall at chest height, feet a step back.", "Bend your elbows and bring your chest to the wall.", "Push away, body in one line."],
                 props: [.wall(z: 0.6)], keys: {
                     // The whole body turns around the ankles.
                     func at(_ lean: Float) -> Pose {
                         pose { p in
                             let a = lean * .pi / 180
                             p.pitch = lean; p.pelvis = V3(0, Body.ankle + cos(a) * 0.8897, -0.12 + sin(a) * 0.8897)
                             p.feet { s in Limb(at: V3(0.1 * s, Body.ankle, -0.12), bend: V3(0, 0, 1), yaw: 3) }
                             p.hands { p, s in Limb(at: V3(0.24 * s, 1.30, 0.562), bend: V3(0.8 * s, -1, -0.2), aim: V3(0, 1, 0.08)) }
                         }
                     }
                     return [(0.5, at(6.3)), (1.4, at(17)), (0.3, at(17)), (1.0, at(6.3))]
                 }(), view: 78),
        Movement(id: "wall-calf-stretch", name: "Wall calf stretch", aliases: ["Calf stretch", "Standing calf stretch", "Calf stretch at the wall"], primary: [.calves], secondary: [],
                 steps: ["Hands on the wall, one foot well back.", "Keep the back heel down and that knee straight.", "Ease forward to a mild pull. Then switch."],
                 props: [.wall(z: 0.6)], keys: {
                     func at(_ z: Float) -> Pose {
                         pose { p in
                             // As high as the straight back leg lets the hips be.
                             let back = V3(-0.09, Body.ankle, -0.46), hip = z - Body.hipDrop * 0.208
                             p.pelvis = V3(0, back.y + (0.849 * 0.849 - (hip - back.z) * (hip - back.z)).squareRoot() + Body.hipDrop * 0.978, z); p.pitch = 12
                             p.footL = Limb(at: V3(0.1, Body.ankle, 0.22), bend: V3(0, 0, 1)); p.footR = Limb(at: back, bend: V3(0, 0, 1))
                             p.hands { p, s in Limb(at: V3(0.2 * s, 1.27, 0.562), bend: V3(0.5 * s, -1, -0.3), aim: V3(0, 1, 0.08)) }
                         }
                     }
                     return [(1.2, at(-0.07)), (1.8, at(-0.015)), (1.8, at(-0.015)), (1.0, at(-0.07))]
                 }(), view: 78),
        Movement(id: "pendulum", name: "Pendulum swing", aliases: ["Shoulder pendulum", "Codman pendulum", "Pendulum exercise", "Arm pendulum"], primary: [.shoulders], secondary: [],
                 steps: ["Lean on a chair and let the sore arm hang.", "Rock your body so the arm swings by itself.", "Small and loose. Your shoulder does no work."],
                 props: [chairInFront], keys: {
                     func at(_ swing: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.90, -0.24 + swing * 0.035); p.pitch = 48; p.neck = -4
                             p.footL = Limb(at: V3(0.12, Body.ankle, -0.32), bend: V3(0.1, 0, 1)); p.footR = Limb(at: V3(-0.11, Body.ankle, -0.02), bend: V3(-0.1, 0, 1))
                             p.handL = Limb(at: V3(0.15, 0.935, 0.43), bend: V3(0.8, -0.6, -0.5))
                             p.handR = Limb(at: p.long(-1, V3(-0.03, -1, swing * 0.3)), bend: V3(-0.3, 0, -1))
                         }
                     }
                     return [(1.0, at(1)), (1.0, at(-1))]
                 }(), view: -78),
    ]

    // MARK: On the floor

    private static let easyFloor: [Movement] = [
        Movement(id: "heel-slide", name: "Heel slide", aliases: ["Heel slides", "Supine heel slide"], primary: [.hamstrings], secondary: [.hipFlexors],
                 steps: ["Lie on your back with both legs long.", "Slide one heel toward you, as far as is easy.", "Slide it back out. Then switch."],
                 props: [.mat], keys: {
                     func at(_ z: Float) -> Pose { lying { p in p.footL = Limb(at: V3(0.1, 0.072, z), bend: V3(0.02, 1, 0.2), pitch: z > 0.8 ? -72 : -18) } }
                     return bothSides([(1.4, at(0.42)), (0.4, at(0.42)), (1.4, at(0.885)), (0.3, at(0.885))])
                 }(), view: 75),
        Movement(id: "straight-leg-raise", name: "Straight leg raise", aliases: ["Single straight leg raise", "Supine straight leg raise", "Single leg raise", "Straight leg raises"], primary: [.quads, .hipFlexors], secondary: [.core],
                 steps: ["Lie down, one knee bent, the other leg long.", "Tighten your thigh and lift that leg.", "Stop level with the other knee. Lower slowly."],
                 props: [.mat], keys: {
                     func at(_ deg: Float) -> Pose {
                         lying { p in
                             let a = deg * .pi / 180
                             p.footL = Limb(at: V3(0.1, 0.115 + sin(a) * 0.846, 0.04 + cos(a) * 0.846), bend: V3(0, cos(a), -sin(a)), pitch: -80 - deg)
                             p.footR = Limb(at: V3(-0.12, Body.ankle, 0.44), bend: V3(-0.02, 1, 0.2))
                         }
                     }
                     // The legs change places while both are down.
                     return bothSides([(1.0, at(1)), (0.2, at(1)), (1.2, at(36)), (0.6, at(36)), (1.5, at(1)), (0.3, at(1))])
                 }(), view: 75),
        Movement(id: "clamshell", name: "Band clamshell", aliases: ["Banded clamshell", "Clamshell with band", "Clamshells with band"], primary: [.glutes], secondary: [],
                 steps: ["Lie on your side, knees bent, band above them.", "Feet together, open your top knee.", "Hips stay stacked. Close slowly, then switch sides."],
                 props: [.mat, .band(Band(path: [.on(.leftKnee), .on(.rightKnee)], loop: true))], keys: {
                     func at(_ open: Float) -> Pose {
                         pose { p in
                             p.pelvis = V3(0, 0.183, 0); p.roll = 87; p.tilt = 30
                             p.footR = Limb(at: V3(0.50, 0.062, -0.03), bend: V3(0.2, 0, 1), yaw: -40)
                             p.footL = Limb(at: V3(0.50, 0.145, -0.03), bend: V3(0.2, open, 1), yaw: 40)
                             // The head rests on the lower arm.
                             p.handR = Limb(at: V3(-0.99, 0.045, 0.05), bend: V3(0, -0.1, 1))
                             p.handL = Limb(at: V3(-0.27, 0.036, 0.31), bend: V3(0.4, 0.6, 0.6), aim: V3(-0.5, -0.1, 0.8))
                         }
                     }
                     return [(1.1, at(1.1)), (0.6, at(1.1)), (1.3, at(0.1)), (0.4, at(0.1))]
                 }(), view: 12),
    ]
    /// Flat on the back, arms down.
    private static func lying(_ edit: (inout Pose) -> Void) -> Pose {
        pose { p in
            p.pelvis = V3(0, 0.115, 0); p.pitch = -90; p.neck = -8
            p.feet { s in Limb(at: V3(0.1 * s, 0.072, 0.885), bend: V3(0, 1, 0), pitch: -72) }
            p.hands { _, s in Limb(at: V3(0.26 * s, 0.045, 0.211), bend: V3(1 * s, -0.12, 0)) }
            edit(&p)
        }
    }
}
