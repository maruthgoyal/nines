import SwiftUI

// Cloth, prints, stitches, and the blocks they make. Shared with the Live Activity.

extension PieceOutline {
    var path: Path { Path { p in p.addLines(points); p.closeSubpath() } }
}

/// The woven or printed pattern on the lighter cloths. nil for the plain ones.
struct Print: Shape {
    let cloth: Cloth
    var second = false

    static func strength(_ c: Cloth) -> Double {
        switch c { case .sky, .mustard: 0.42; case .pink: 0.75; case .lilac: 0.30; default: 0 }
    }

    func path(in r: CGRect) -> Path {
        Path { p in
            switch cloth {
            case .sky: for x in stride(from: r.minX + 4, to: r.maxX, by: 9) { p.addRect(CGRect(x: x, y: r.minY, width: 1.4, height: r.height)) }
            case .mustard:
                // Upright stripes, turned 45 degrees about the corner.
                let span = r.width + r.height, half = 1.6 * CGFloat(2).squareRoot() / 2
                for x in stride(from: r.minX, to: r.minX + span, by: 13 * CGFloat(2).squareRoot()) {
                    p.addLines([CGPoint(x: x - half, y: r.minY), CGPoint(x: x + half, y: r.minY), CGPoint(x: x + half - r.height, y: r.maxY), CGPoint(x: x - half - r.height, y: r.maxY)])
                    p.closeSubpath()
                }
            case .pink:
                for (row, y) in stride(from: r.minY + 6, to: r.maxY, by: 11).enumerated() {
                    for x in stride(from: r.minX + (row % 2 == 0 ? 6 : 12), to: r.maxX, by: 12) { p.addEllipse(in: CGRect(x: x - 1.7, y: y - 1.7, width: 3.4, height: 3.4)) }
                }
            case .lilac:
                if second { for y in stride(from: r.minY + 4, to: r.maxY, by: 14) { p.addRect(CGRect(x: r.minX, y: y, width: r.width, height: 5)) } }
                else { for x in stride(from: r.minX + 4, to: r.maxX, by: 14) { p.addRect(CGRect(x: x, y: r.minY, width: 5, height: r.height)) } }
            default: break
            }
        }
    }
}

/// A flat stretch of cloth with its print.
struct ClothFill: View {
    let cloth: Cloth
    var printed = true
    var body: some View {
        ZStack {
            cloth.color
            if printed, !cloth.isDeep {
                Print(cloth: cloth).fill(.white.opacity(Print.strength(cloth)))
                if cloth == .lilac { Print(cloth: cloth, second: true).fill(.white.opacity(Print.strength(cloth))) }
            }
        }
        // The slanted stripes run past the edge. They mustn't take taps meant for what's beside them.
        .clipped().contentShape(.rect)
    }
}

/// What's in a piece's place.
enum Sewn: Equatable {
    case kept, partly, open, now, missed, blank, excused

    init(_ s: LogCabin.Patch.State) { self = switch s { case .done: .kept; case .missed: .missed; case .pending: .open; case .now: .now } }
}

/// One piece at full size. Changing `sewn` sews it in, or unpicks it.
struct ClothPiece<Words: View>: View {
    let outline: PieceOutline, cloth: Cloth, sewn: Sewn
    var seam: CGFloat = 3
    /// Lets another line of stitches have the stage.
    var quiet = false
    /// What's written on it. Moves with the cloth.
    @ViewBuilder var words: Words
    @State private var shown: Sewn?
    @State private var lift = 0.0
    @State private var thread = 1.0
    @State private var cover = 1.0
    @State private var raised = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// With Reduce Motion: how it looked before, fading out over how it looks now.
    @State private var before: Sewn?
    @State private var ghost = 0.0

    private var drawn: Sewn { shown ?? sewn }

    var body: some View {
        let cut = outline.inset(seam / 2), shape = cut.path, side = min(cut.bounds.width, cut.bounds.height)
        ZStack {
            // Under a piece that's being unpicked or set down.
            if cover < 1 || lift > 0 { shape.fill(cloth.open) }
            // Turns about its top edge, so a lifted piece stays clear of what's above it.
            ZStack {
                layer(drawn, shape, side, stitches: cut.inset(min(7.5, side * 0.2)).path).opacity(cover).accessibilityHidden(true)
                if let before { layer(before, shape, side, stitches: cut.inset(min(7.5, side * 0.2)).path).opacity(ghost).accessibilityHidden(true) }
                words.transaction(value: sewn) { $0.animation = nil }
            }
            .scaleEffect(1 + 0.06 * lift, anchor: .top).rotationEffect(.degrees((outline.bounds.width > 300 ? -1 : -2) * lift), anchor: .top).offset(y: -14 * lift)
        }
        .zIndex(raised ? 1 : 0)
        .onChange(of: sewn) { old, new in change(from: old, to: new) }
    }

    @ViewBuilder private func layer(_ state: Sewn, _ shape: Path, _ side: CGFloat, stitches: Path) -> some View {
        switch state {
        case .kept:
            ClothFill(cloth: cloth, printed: side >= 40).clipShape(shape.scaleless)
            stitches.trim(from: 0, to: thread).stroke(cloth.stitch, style: Stroke.stitch()).opacity(quiet ? 0 : 1)
        case .partly:
            ZStack {
                shape.fill(Color.plainCloth)
                stitches.trim(from: 0, to: thread).stroke(Color.missStitch, style: Stroke.miss()).opacity(quiet ? 0 : 1)
                ZStack {
                    ClothFill(cloth: cloth, printed: side >= 40)
                    stitches.trim(from: 0, to: thread).stroke(cloth.stitch, style: Stroke.stitch()).opacity(quiet ? 0 : 1)
                }
                .clipShape(Half())
            }
            .clipShape(shape.scaleless)
        case .open: shape.fill(cloth.open)
        case .now:
            shape.fill(cloth.open)
            stitches.stroke(cloth.digit, style: Stroke.miss(2))
        case .missed:
            shape.fill(Color.plainCloth)
            if side >= 24 { stitches.trim(from: 0, to: thread).stroke(Color.missStitch, style: Stroke.miss()).opacity(quiet ? 0 : 1) }
            else { Diagonal().stroke(Color.missStitch, style: Stroke.miss(1.2)).clipShape(shape.scaleless) }
        case .blank: shape.fill(.clear)
        case .excused:
            shape.fill(Color.restCloth)
            Knot().stroke(Color.inkSoft, style: .init(lineWidth: 2, lineCap: .round)).frame(width: min(44, side * 0.25), height: min(44, side * 0.25))
                // Bigger pieces carry words at the bottom.
                .offset(y: side > 60 ? -outline.bounds.height * 0.25 : 0)
        }
    }

    private func change(from old: Sewn, to new: Sewn) {
        func settle() { shown = nil; lift = 0; thread = 1; cover = 1; raised = false }
        guard !reduceMotion else {
            settle(); before = old; ghost = 1
            return withAnimation(.easeInOut(duration: 0.2)) { ghost = 0 } completion: { if sewn == new { before = nil } }
        }
        switch new {
        case .kept, .partly, .missed:
            shown = nil; cover = 1; lift = 1; thread = 0; raised = true
            withAnimation(new == .missed ? .lay : .sew) { lift = 0 } completion: { raised = false }
            withAnimation(.stitch.delay(0.18)) { thread = 1 }
        case .open where old != .now:
            shown = old
            withAnimation(.unpick) { thread = 0 }
            withAnimation(.unpick.delay(0.12)) { cover = 0 } completion: { if sewn == new { settle() } }
        default: settle()
        }
    }

}

extension ClothPiece where Words == EmptyView {
    init(outline: PieceOutline, cloth: Cloth, sewn: Sewn, seam: CGFloat = 3) { self.init(outline: outline, cloth: cloth, sewn: sewn, seam: seam) { EmptyView() } }
}

private struct Half: Shape {
    func path(in r: CGRect) -> Path { Path { $0.addLines([r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY)]); $0.closeSubpath() } }
}

struct Diagonal: Shape {
    func path(in r: CGRect) -> Path { Path { $0.move(to: CGPoint(x: r.minX, y: r.minY)); $0.addLine(to: CGPoint(x: r.maxX, y: r.maxY)) } }
}
struct Knot: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: r.origin); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.move(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        }
    }
}

private extension Path {
    /// A path already in the view's own points.
    var scaleless: some Shape { Fixed(path: self) }
    private struct Fixed: Shape { let path: Path; func path(in r: CGRect) -> Path { path } }
}

// MARK: - Small blocks, drawn in one go

extension GraphicsContext {
    /// A piece too small for prints and stitches.
    func sew(_ outline: PieceOutline, _ cloth: Cloth, _ sewn: Sewn, seam: CGFloat) {
        let shape = outline.inset(seam / 2), path = shape.path, b = shape.bounds
        switch sewn {
        case .kept: fill(path, with: .color(cloth.color))
        case .open: fill(path, with: .color(cloth.open))
        case .now:
            fill(path, with: .color(cloth.open))
            var c = self
            c.clip(to: path)
            c.stroke(path, with: .color(cloth.digit), lineWidth: min(3, b.height * 0.4))
        case .partly:
            fill(path, with: .color(.plainCloth))
            var c = self
            c.clip(to: path)
            c.fill(Path { $0.addLines([b.origin, CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY)]); $0.closeSubpath() }, with: .color(cloth.color))
        case .missed:
            fill(path, with: .color(.plainCloth))
            var c = self
            c.clip(to: path)
            // At every size: without it, a miss that was owned up to looks like nothing happened.
            c.stroke(Diagonal().path(in: b), with: .color(.missStitch), style: .init(lineWidth: 1, dash: [2.5, 2]))
        case .blank: break
        case .excused:
            fill(path, with: .color(.restCloth))
            let s = min(44, max(4, min(b.width, b.height) * 0.25))
            stroke(Knot().path(in: CGRect(x: b.midX - s / 2, y: b.midY - s / 2, width: s, height: s)), with: .color(.inkSoft), lineWidth: 1)
        }
    }
}

/// A log cabin at thumbnail size.
struct SmallCabin: View {
    let cabin: LogCabin
    var seam: CGFloat = 1.4
    /// The cloth around it. A finished piece of the same one needs stitches, or it looks like a hole.
    var on: Cloth?

    var body: some View {
        Canvas { g, size in
            for p in cabin.pieces {
                let outline = PieceOutline(p.frame, in: size)
                g.sew(outline, p.patch.cloth, Sewn(p.patch.state), seam: seam)
                guard p.patch.state == .done, p.patch.cloth == on else { continue }
                let b = outline.inset(seam / 2).bounds, thin = min(b.width, b.height) < 10
                let line = !thin ? outline.inset(seam / 2 + 3.5).path : Path { $0.move(to: b.width < b.height ? CGPoint(x: b.midX, y: b.minY + 2) : CGPoint(x: b.minX + 2, y: b.midY)); $0.addLine(to: b.width < b.height ? CGPoint(x: b.midX, y: b.maxY - 2) : CGPoint(x: b.maxX - 2, y: b.midY)) }
                g.stroke(line, with: .color(p.patch.cloth.stitch), style: .init(lineWidth: 1.2, lineCap: .round, dash: [3.5, 3]))
            }
        }
        .accessibilityHidden(true)
    }
}

extension PieceOutline {
    init(_ unit: CGRect, in size: CGSize) {
        let r = CGRect(x: unit.minX * size.width, y: unit.minY * size.height, width: unit.width * size.width, height: unit.height * size.height)
        self.init(points: [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)])
    }
}

/// The coach, and the app icon: nine pieces round a crimson centre.
struct CoachMark: View {
    var size: CGFloat = 34
    /// How many pieces are sewn so far. All nine unless it's thinking.
    var sewn = 9

    static let cloths: [Cloth] = [.crimson, .mustard, .mustard, .navy, .navy, .pink, .pink, .teal, .teal]
    static func cabin(_ sewn: Int = 9) -> LogCabin {
        let p = cloths.enumerated().map { LogCabin.Patch(id: "\($0)", cloth: $1, state: $0 < sewn ? .done : .pending) }
        return LogCabin(centre: [p[0]], strips: p.dropFirst().map { [$0] })
    }

    var body: some View {
        SmallCabin(cabin: Self.cabin(sewn), seam: size * 0.035)
            .frame(width: size, height: size).background(Color.canvas).clipShape(.rect(cornerRadius: size * 0.13))
    }
}
