import SwiftUI

/// Someone asleep under their own quilt, drawn for 390 by 272 points and scaled to the width it gets.
/// Shapes from `rest-day/rest.js` in the design.
enum SleeperArt {
    static let size = CGSize(width: 390, height: 272)
    /// Above the knees there's nothing but z's.
    static let air: CGFloat = 88
    /// What a rest day shows of it on Plan.
    static let crop = CGRect(x: 208, y: 84, width: 111, height: 108)
    static let columns = 6, rows = 4
    private static let bed = 184.0

    private static func hill(_ x: Double, _ middle: Double, _ width: Double) -> Double { exp(-(x - middle) * (x - middle) / (2 * width * width)) }
    /// The outline of the body. `breath` lifts the chest.
    private static func top(_ x: Double, _ breath: Double) -> Double {
        bed - (50 + breath) * hill(x, 150, 44) - 28 * hill(x, 212, 34) - 84 * hill(x, 274, 30) - 22 * hill(x, 322, 26) - 40 * hill(x, 362, 17) - 4
    }
    private static func hem(_ x: Double) -> Double { size.height - 6 + 4 * sin(x / 21 + 0.6) }
    /// The folded edge by the chin.
    private static func edge(_ v: Double) -> Double { 98 + 10 * v * v - 7 * sin(v * 3.1) }
    /// Where a point of the flat quilt ends up. `u` runs from chin to feet, `v` from the top down, both 0 to 1.
    static func at(_ u: Double, _ v: Double, _ breath: Double) -> CGPoint {
        let e = edge(v), x = e + (size.width + 26 - e) * u, down = pow(v, 0.86)
        return CGPoint(x: x + 3 * sin(v * 5 + u * 9) * v, y: top(x, breath) * (1 - down) + hem(x) * down)
    }

    /// The quilt before it's laid over anyone, so a frame only has to bend it.
    struct Patch { let cloth: Cloth, corners: [CGPoint] }
    static func patches(_ days: [[Cloth]]) -> [Patch] {
        let days = days.filter { !$0.isEmpty }
        guard !days.isEmpty else { return [] }
        return (0..<rows).flatMap { r in (0..<columns).flatMap { c in
            let cloths = days[(r * columns + c) % days.count]
            return zip(cloths, DayBlock.pieces(cloths.count, key: "rest\(r)\(c)")).map { cloth, o in
                Patch(cloth: cloth, corners: o.points.map { CGPoint(x: (Double(c) + $0.x) / Double(columns), y: (Double(r) + $0.y) / Double(rows)) })
            }
        } }
    }

    private static let mattress = Hue(0xE2D8DE, 0x33272E).color, pillow = Hue(0xFFFFFF, 0x5B4A54).color
    private static func stitch(_ width: Double = 1.6, _ dash: [CGFloat] = [5, 4]) -> StrokeStyle { .init(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash) }
    private static func line(_ a: CGPoint, _ b: CGPoint) -> Path { Path { $0.move(to: a); $0.addLine(to: b) } }

    /// The bed and the three z's. None of it moves.
    static func drawBed(_ g: inout GraphicsContext, asleep: Bool = true) {
        g.fill(Path(CGRect(x: 0, y: bed - 6, width: 130, height: size.height - 14 - (bed - 6))), with: .color(mattress))
        g.stroke(line(CGPoint(x: 0, y: bed + 10), CGPoint(x: 112, y: bed + 10)), with: .color(.inkSoft.opacity(0.55)), style: stitch())
        let p = Path { p in
            func to(_ x: Double, _ y: Double, _ a: (Double, Double), _ b: (Double, Double)) {
                p.addCurve(to: CGPoint(x: x, y: bed + y), control1: CGPoint(x: a.0, y: bed + a.1), control2: CGPoint(x: b.0, y: bed + b.1))
            }
            p.move(to: CGPoint(x: -8, y: bed - 50))
            to(40, -44, (10, -66), (26, -58)); to(98, -46, (54, -34), (84, -34)); to(118, -22, (112, -52), (122, -40)); to(94, 1, (116, -4), (108, 2))
            p.addLine(to: CGPoint(x: -8, y: bed + 1)); p.closeSubpath()
        }
        g.fill(p, with: .color(pillow))
        g.stroke(line(CGPoint(x: -8, y: bed - 9), CGPoint(x: 96, y: bed - 9)), with: .color(.inkSoft.opacity(0.45)), style: stitch())
        guard asleep else { return }
        for (x, y, z) in [(104.0, 88.0, 11.0), (124, 60, 15), (150, 26, 20)] {
            let path = Path { $0.addLines([CGPoint(x: x, y: y), CGPoint(x: x + z, y: y), CGPoint(x: x, y: y + z), CGPoint(x: x + z, y: y + z)]) }
            g.stroke(path, with: .color(.inkSoft), style: stitch(1.6 + z / 20, [4.4, 3.6]))
        }
    }

    static func drawQuilt(_ g: inout GraphicsContext, _ patches: [Patch], breath: Double) {
        for patch in patches {
            // A straight side in the flat quilt is a bent one here: walk it in small steps.
            let n = patch.corners.count, steps = 5
            let path = Path { p in
                p.addLines((0..<n * steps).map { i in
                    let a = patch.corners[i / steps], b = patch.corners[(i / steps + 1) % n], t = Double(i % steps) / Double(steps)
                    return at(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, breath)
                })
                p.closeSubpath()
            }
            g.fill(path, with: .color(patch.cloth.color))
            g.stroke(path, with: .color(.canvas), style: .init(lineWidth: 1.5, lineJoin: .round))
        }
    }

    /// The head on the pillow, and the turned-down sheet under the chin.
    static func drawHead(_ g: inout GraphicsContext, breath: Double) {
        var head = g
        head.translateBy(x: 77, y: bed - 52); head.rotate(by: .degrees(9))
        head.fill(Path(ellipseIn: CGRect(x: -27, y: -21.5, width: 54, height: 43)), with: .color(.ink))
        head.stroke(Path { $0.move(to: CGPoint(x: -2, y: -9)); $0.addQuadCurve(to: CGPoint(x: 9, y: -9), control: CGPoint(x: 3.5, y: -3.5)) }, with: .color(.canvas), style: .init(lineWidth: 2.2, lineCap: .round))

        let v = (0...12).map { Double($0) / 12 }
        let outer = v.map { v in let p = at(0, v, breath); return CGPoint(x: p.x - 9, y: p.y + (v == 0 ? 3 : 0)) }
        let inner = v.reversed().map { v in CGPoint(x: at(0, v, breath).x + 9 + 3 * sin(v * 6), y: at(0.04, v, breath).y) }
        let sheet = Path { $0.addLines(outer + inner); $0.closeSubpath() }
        g.fill(sheet, with: .color(.plainCloth)); g.stroke(sheet, with: .color(.canvas), style: .init(lineWidth: 1.5, lineJoin: .round))
        g.stroke(Path { $0.addLines(v.dropFirst().dropLast().map { v in let p = at(0, v, breath); return CGPoint(x: p.x + 1, y: p.y) }) }, with: .color(.inkSoft), style: stitch())
    }

}

/// 2.5 points up and back over four seconds. Starts at rest, holds still when it's stopped and goes on from there, so the quilt never jumps.
struct Breath: Equatable {
    private var began: Date?
    private var before: TimeInterval = 0

    mutating func run(_ on: Bool, now: Date = .now) {
        guard on != (began != nil) else { return }
        before = spent(now)
        began = on ? now : nil
    }
    private func spent(_ now: Date) -> TimeInterval { before + (began.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    func height(_ now: Date = .now) -> Double { 1.25 * (1 - cos(spent(now) / 4 * 2 * .pi)) }
}

/// The whole drawing, breathing while someone can see it.
struct Sleeper: View {
    private let patches: [SleeperArt.Patch]
    /// False on another tab or under another screen.
    private let isShown: Bool
    /// Without the z's and the air above the quilt, where the words need the room.
    private let low: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @State private var onScreen = false
    @State private var chest = Breath()
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled

    init(days: [[Cloth]], isShown: Bool, low: Bool = false) { patches = SleeperArt.patches(days); self.isShown = isShown; self.low = low }

    static func breathes(shown: Bool, onScreen: Bool, active: Bool, reduceMotion: Bool, saving: Bool, quiet: Bool) -> Bool {
        shown && onScreen && active && !reduceMotion && !saving && !quiet
    }

    var body: some View {
        let moves = Self.breathes(shown: isShown, onScreen: onScreen, active: phase == .active, reduceMotion: reduceMotion, saving: saving, quiet: Sound.isQuiet)
        ZStack {
            Canvas { g, s in fit(&g, s); SleeperArt.drawBed(&g, asleep: !low) }
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !moves)) { t in
                let breath = chest.height(t.date)
                Canvas { g, s in
                    fit(&g, s)
                    SleeperArt.drawQuilt(&g, patches, breath: breath)
                    SleeperArt.drawHead(&g, breath: breath)
                }
            }
        }
        .aspectRatio(CGSize(width: SleeperArt.size.width, height: SleeperArt.size.height - (low ? SleeperArt.air : 0)), contentMode: .fit)
        .frame(maxWidth: .infinity)
        .onChange(of: moves, initial: true) { chest.run(moves) }
        .onScrollVisibilityChange(threshold: 0.05) { onScreen = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in saving = ProcessInfo.processInfo.isLowPowerModeEnabled }
        .accessibilityHidden(true)
    }

    private func fit(_ g: inout GraphicsContext, _ s: CGSize) {
        g.scaleBy(x: s.width / SleeperArt.size.width, y: s.width / SleeperArt.size.width)
        if low { g.translateBy(x: 0, y: -SleeperArt.air) }
    }
}

/// The same quilt close up and still, for a rest day on Plan.
struct SleeperCrop: View {
    private let patches: [SleeperArt.Patch]
    init(days: [[Cloth]]) { patches = SleeperArt.patches(days) }

    var body: some View {
        Canvas { g, s in
            // Fills whatever it gets: at large text a day is taller.
            let c = SleeperArt.crop, k = max(s.width / c.width, s.height / c.height)
            g.translateBy(x: s.width / 2, y: s.height / 2); g.scaleBy(x: k, y: k); g.translateBy(x: -c.midX, y: -c.midY)
            SleeperArt.drawQuilt(&g, patches, breath: 0)
        }
        .accessibilityHidden(true)
    }
}
