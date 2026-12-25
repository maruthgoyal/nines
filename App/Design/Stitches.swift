import SwiftUI

/// A row of stitches, dark up to a point.
struct StitchRow: View {
    let progress: Double
    var color = Color.ink
    var width: CGFloat = 5

    var body: some View {
        Canvas { g, s in
            let n = max(1, Int((s.width / (width * 3.1)).rounded(.down))), step = s.width / CGFloat(n), long = step - width * 0.9 - width
            let dark = min(max(progress, 0), 1) * Double(n)
            for i in 0..<n {
                let x = CGFloat(i) * step + width / 2 + width * 0.45
                let line = Path { $0.move(to: CGPoint(x: x, y: s.height / 2)); $0.addLine(to: CGPoint(x: x + max(1, long), y: s.height / 2)) }
                g.stroke(line, with: .color(color.opacity(0.22)), style: .init(lineWidth: width, lineCap: .round))
                let part = min(max(dark - Double(i), 0), 1)
                if part > 0 { g.stroke(line, with: .color(color.opacity(part)), style: .init(lineWidth: width, lineCap: .round)) }
            }
        }
        .frame(height: width + 2).accessibilityHidden(true)
    }
}

/// One stitch per second round a square. Long holds get sixty, each worth a sixtieth.
struct StitchSquare: View {
    let seconds: Double, passed: Double
    var color = Color.ink

    static func count(_ seconds: Double) -> Int { max(1, min(60, Int(seconds.rounded()))) }

    var body: some View {
        Canvas { g, s in
            let n = Self.count(seconds), w: CGFloat = 6, side = min(s.width, s.height) - w
            let square = Path(CGRect(x: (s.width - side) / 2, y: (s.height - side) / 2, width: side, height: side))
            // Few stitches are long ones, so they still make a square.
            let gap = min(0.35, 14 / (side * 4 / CGFloat(n)))
            for i in 0..<n {
                let done = passed * Double(n) / max(seconds, 1) >= Double(i + 1)
                let a = (CGFloat(i) + gap / 2) / CGFloat(n), b = (CGFloat(i + 1) - gap / 2) / CGFloat(n)
                g.stroke(square.trimmedPath(from: a, to: b), with: .color(color.opacity(done ? 1 : 0.22)), style: .init(lineWidth: w, lineCap: .round, lineJoin: .round))
            }
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

/// A workout's block at full size. When a set was just finished, it's sewn in as you watch.
struct CabinView: View {
    let cabin: LogCabin
    /// The strip to sew in on arrival.
    var fresh: String?
    /// Who did it, on a block that would only be one plain piece.
    var figure: Movement?
    @State private var held: String?
    @State private var arrived = false

    init(cabin: LogCabin, fresh: String? = nil, figure: Movement? = nil) {
        self.cabin = cabin
        self.figure = figure
        self.fresh = fresh
        _held = State(initialValue: fresh)
    }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                ForEach(cabin.pieces, id: \.patch.id) { p in
                    let w = p.frame.width * g.size.width, h = p.frame.height * g.size.height
                    ClothPiece(outline: .init(CGRect(x: 0, y: 0, width: 1, height: 1), in: CGSize(width: w, height: h)), cloth: p.patch.cloth, sewn: p.patch.id == held ? .now : Sewn(p.patch.state))
                        .frame(width: w, height: h).offset(x: p.frame.minX * g.size.width, y: p.frame.minY * g.size.height)
                }
            }
            .animation(.standard, value: cabin.pieces.map(\.frame))
            .overlay {
                if let figure, cabin.pieces.count == 1, let p = cabin.pieces.first, p.patch.state == .done {
                    FigureSilhouette(movement: figure, color: p.patch.cloth.ink.opacity(0.92)).frame(height: g.size.height * 0.45).opacity(p.patch.id == held ? 0 : 1)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .task {
            guard held != nil else { return }
            try? await Task.sleep(for: .seconds(0.3))
            held = nil
        }
        .accessibilityHidden(true)
    }
}

/// The coach, one tap away, wherever you're working.
struct CoachChip: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) { CoachMark(size: 30); Text("Coach").display(17, .bold).lineLimit(1).fixedSize().foregroundStyle(.ink) }
                .padding(.leading, Space.s).padding(.trailing, Space.l).frame(minHeight: 48).background(Color.surface, in: .capsule)
        }
        .buttonStyle(.plain)
    }
}
