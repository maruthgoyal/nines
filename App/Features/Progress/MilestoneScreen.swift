import SwiftUI

// Milestone quilts: the picture itself, the one under way, the celebration, and what they can share.

/// Days sewn into a picture. `time` runs from loose patches in a calendar to the finished quilt.
struct QuiltPicture: View {
    let design: QuiltDesign, patches: [String]
    /// Seconds into the sewing. Finished when there's none.
    var time: Double?
    /// Pieces still to come are only outlined.
    var unfinished = false
    /// On a light card, where a dark square would weigh too much: what's still to come is left open.
    var onCard = false

    /// Old washed cotton. White would outshine everything they kept.
    private static let muslin = Hue(0xC9B8A6, 0xC9B8A6).color, muslinStitch = Hue(0x1D1519, 0x1D1519).color.opacity(0.7)
    /// Plum is nearly as dark as the wall, so it's a shade lighter here.
    private static func tone(_ c: Cloth) -> Color { c == .plum ? Hue(0x6C3058, 0x7A3A65).color : c.color }

    /// When the first piece leaves the calendar, how long they take to leave, and how long each is on its way.
    static let leave = 1.0, flight = 0.75
    static func spread(_ n: Int) -> Double { n <= 14 ? 1.3 : n <= 90 ? 1.9 : 2.6 }
    /// All the pieces are down, then the edge is stitched.
    static func sewn(_ n: Int) -> Double { leave + spread(n) + flight }
    static let edge = 0.8

    /// The cloths in it, the most kept first.
    static func palette(_ days: [Patch]) -> [Cloth] {
        var n: [Cloth: Int] = [:]
        for case .kept(let c) in days { for x in Set(c) { n[x, default: 0] += 1 } }
        return n.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map(\.key)
    }
    /// From dark to light. The order they're in when a pattern needs dark against light, and someone has only deep cloths.
    private static let shades: [Cloth] = [.plum, .teal, .navy, .crimson, .sky, .lilac, .mustard, .pink]

    var body: some View {
        let days = patches.map(Patch.init(code:)), used = Self.palette(days), palette = Self.shades.filter(used.contains)
        Canvas { g, size in
            let side = min(size.width, size.height), n = design.pieces.count
            g.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            if !onCard { g.fill(Path(CGRect(x: 0, y: 0, width: side, height: side)), with: .color(.batting)) }
            let t = time ?? .infinity, seam = max(0.6, side * (n > 100 ? 0.003 : n > 30 ? 0.004 : 0.007))
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * side, y: p.y * side) }
            func draw(_ points: [CGPoint], _ fill: GraphicsContext.Shading) {
                let path = Path { $0.addLines(points); $0.closeSubpath() }
                g.fill(path, with: fill)
                g.stroke(path, with: .color(.batting), style: .init(lineWidth: seam, lineJoin: .round))
            }
            // The border and the strips between fade in around what's being sewn.
            let around = unfinished ? 0.35 : min(max((t - Self.leave - Self.spread(n) * 0.3) / 0.8, 0), 1)
            if around > 0 {
                g.opacity = around
                for x in design.trim {
                    let corners = x.points.map(at), shape = PieceOutline(points: corners)
                    draw(corners, .color(x.cloth.map(Self.tone) ?? .raised))
                    if side > 150, !x.isUnder, let c = x.cloth, x.points[2] != x.points[3], min(shape.bounds.width, shape.bounds.height) > side * 0.05 { stitch(g, shape, c) }
                }
                g.opacity = 1
            }
            let columns = n <= 31 ? 7 : n <= 90 ? 10 : n <= 180 ? 15 : 20, rows = (n + columns - 1) / columns
            let cell = 0.88 / Double(max(columns, rows)), left = 0.5 - Double(columns) * cell / 2, top = 0.5 - Double(rows) * cell / 2
            // Hundreds of patches are poured together, one path for each cloth, or the sewing would stutter. Only the flying ones are drawn alone.
            let many = n > 30
            let ringsRest = design.isShaded && palette.count == 1
            var seams = Path(), cloths: [Color: Path] = [:], misses = Path(), washed: [Double: Path] = [:], flying: [(corners: [CGPoint], color: Color, wash: Double)] = []
            func pour(_ corners: [CGPoint], _ color: Color) { cloths[color, default: Path()].addPath(PieceOutline(points: corners).inset(seam / 2).path) }
            for i in design.pieces.indices {
                let p = design.pieces[i]
                guard i < days.count else {
                    if unfinished { g.stroke(PieceOutline(points: p.points.map(at)).inset(1).path, with: .color(onCard ? .inkSoft.opacity(design.isFine ? 0.4 : 0.6) : .white.opacity(design.isFine ? 0.2 : 0.35)), style: .init(lineWidth: 0.8, dash: [2, 2])) }
                    continue
                }
                let share = Double(i) / Double(max(n - 1, 1)), appears = share * 0.5
                guard t > appears else { continue }
                let raw = min(max((t - Self.leave - share * Self.spread(n)) / Self.flight, 0), 1), e = raw * raw * (3 - 2 * raw)
                var points = p.points
                if e < 1 {
                    let x = left + Double(i % columns) * cell, y = top + Double(i / columns) * cell, grown = min((t - appears) / 0.18, 1), m = cell * 0.5 * (1 - grown)
                    let from = [CGPoint(x: x + m, y: y + m), CGPoint(x: x + cell - m, y: y + m), CGPoint(x: x + cell - m, y: y + cell - m), CGPoint(x: x + m, y: y + cell - m)]
                    let mid = CGPoint(x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
                    // It lifts off the table on the way and comes down flat.
                    let lift = 1 + 0.35 * sin(.pi * e), turn = (1 - e) * e * (i % 2 == 0 ? 1.6 : -1.6)
                    points = zip(from, points).map { a, b in
                        let q = CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e)
                        guard e > 0 else { return q }
                        let c = CGPoint(x: x + cell / 2 + (mid.x - x - cell / 2) * e, y: y + cell / 2 + (mid.y - y - cell / 2) * e), dx = (q.x - c.x) * lift, dy = (q.y - c.y) * lift
                        return CGPoint(x: c.x + dx * cos(turn) - dy * sin(turn), y: c.y + dx * sin(turn) + dy * cos(turn))
                    }
                }
                let corners = points.map(at)
                if many {
                    let color: Color? = switch days[i] {
                    case .kept(let mine): Self.tone(cloth(p, i, mine, palette))
                    // With one cloth, pale rest days would drown out the rings, so there they follow the rings too.
                    case .rest: ringsRest ? Self.tone(palette[0]) : (lastKept(days, i) ?? palette.first ?? .teal).open
                    case .missed: Self.muslin
                    case .blank: nil
                    }
                    let pale: Double = switch days[i] {
                    case .kept: wash(p, palette)
                    case .rest where ringsRest: wash(p, palette)
                    default: 0
                    }
                    if raw > 0, raw < 1 { flying.append((corners, color ?? .batting, pale)); continue }
                    seams.addPath(PieceOutline(points: corners).path)
                    guard let color else { continue }
                    pour(corners, color)
                    if pale > 0 { washed[pale, default: Path()].addPath(PieceOutline(points: corners).inset(seam / 2).path) }
                    if days[i] == .missed { misses.addPath(PieceOutline(points: corners).inset(seam + (n > 100 ? 0.5 : 2)).path) }
                    continue
                }
                switch days[i] {
                case .kept(let mine):
                    let c = cloth(p, i, mine, palette)
                    draw(corners, .color(Self.tone(c)))
                    if wash(p, palette) > 0 { draw(corners, .color(.white.opacity(wash(p, palette)))) }
                    // Prints and stitches wait until it's flat.
                    if side > 150, raw >= 1 { finish(g, corners, c, seam) }
                case .rest: draw(corners, .color((lastKept(days, i) ?? palette.first ?? .teal).open))
                case .missed:
                    draw(corners, .color(Self.muslin))
                    g.stroke(PieceOutline(points: corners).inset(seam + 2).path, with: .color(Self.muslinStitch), style: .init(lineWidth: 1.2, lineCap: .round, dash: [4, 3.5]))
                    if design.isMended, side > 150, raw >= 1 { mend(g, corners, Self.muslinStitch) }
                // Silence is a hole here too.
                case .blank: draw(corners, .color(.batting))
                }
            }
            guard many else { return }
            g.fill(seams, with: .color(.batting))
            for (color, path) in cloths { g.fill(path, with: .color(color)) }
            for (pale, path) in washed { g.fill(path, with: .color(.white.opacity(pale))) }
            g.stroke(misses, with: .color(Self.muslinStitch), style: .init(lineWidth: n > 100 ? 0.8 : 1.2, lineCap: .round, dash: n > 100 ? [2, 2.5] : [4, 3.5]))
            // Prints wait until everything is down, then fade in. In the biggest the patches are too small for them.
            if side > 150, n <= 180, t >= Self.sewn(n) {
                g.opacity = min((t - Self.sewn(n)) / 0.5, 1)
                for i in design.pieces.indices where i < days.count {
                    if case .kept(let mine) = days[i] { finish(g, design.pieces[i].points.map(at), cloth(design.pieces[i], i, mine, palette), seam) }
                }
                g.opacity = 1
            }
            for f in flying {
                draw(f.corners, .color(f.color))
                if f.wash > 0 { draw(f.corners, .color(.white.opacity(f.wash))) }
            }
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }

    /// With one promise there's one cloth, so half of it is washed out. Rings go from dark to light and back, as every other one would only make a checkerboard.
    private func wash(_ p: QuiltDesign.Piece, _ palette: [Cloth]) -> Double {
        guard palette.count == 1 else { return 0 }
        return design.isShaded ? [0, 0.18, 0.36, 0.54, 0.36, 0.18][p.group % 6] : p.group % 2 == 1 ? 0.24 : 0
    }
    private func cloth(_ p: QuiltDesign.Piece, _ i: Int, _ mine: [Cloth], _ palette: [Cloth]) -> Cloth {
        guard palette.count > 1 else { return mine[0] }
        if design.isShaded {
            let there = palette.count - 1, k = p.group % (2 * there)
            return palette[k <= there ? k : 2 * there - k]
        }
        let dark = palette.prefix((palette.count + 1) / 2), side = Array(p.group % 2 == 0 ? dark : palette.dropFirst(dark.count))
        let wanted = side[p.group / 2 % side.count]
        return design.isFine || mine.contains(wanted) ? wanted : mine.first(where: side.contains) ?? mine[i % mine.count]
    }
    private func lastKept(_ days: [Patch], _ i: Int) -> Cloth? {
        for d in days[..<i].reversed() { if case .kept(let c) = d { return c.first } }
        return nil
    }
    private func finish(_ g: GraphicsContext, _ corners: [CGPoint], _ c: Cloth, _ seam: CGFloat) {
        let shape = PieceOutline(points: corners)
        if !c.isDeep {
            var inside = g
            inside.clip(to: shape.inset(seam / 2).path)
            for second in c == .lilac ? [false, true] : [false] { inside.fill(Print(cloth: c, second: second).path(in: shape.bounds), with: .color(.white.opacity(Print.strength(c)))) }
        }
        if design.isMended { mend(g, corners, c.isDeep ? .white.opacity(0.7) : Cloth.pink.ink.opacity(0.5)) } else if !design.isFine { stitch(g, shape, c) }
    }
    private func stitch(_ g: GraphicsContext, _ shape: PieceOutline, _ c: Cloth) {
        g.stroke(shape.inset(5).path, with: .color(c.stitch), style: .init(lineWidth: 1.2, lineCap: .round, dash: [4, 3.5]))
    }
    /// Rows of running stitch across a patch.
    private func mend(_ g: GraphicsContext, _ corners: [CGPoint], _ thread: Color) {
        let shape = PieceOutline(points: corners), box = shape.bounds, slope = corners[1].y - corners[0].y
        var inside = g
        inside.clip(to: shape.inset(3).path)
        let rows = Path { p in
            for y in stride(from: box.minY + 5, to: box.maxY, by: 6.5) { p.move(to: CGPoint(x: box.minX, y: y)); p.addLine(to: CGPoint(x: box.maxX, y: y + slope)) }
        }
        inside.stroke(rows, with: .color(thread), style: .init(lineWidth: 1.2, lineCap: .round, dash: [5, 3.5]))
    }
}

/// The quilt with its binding on, as it hangs in the celebration and on the shared picture. Always in its daylight colors.
private struct HungQuilt: View {
    let design: QuiltDesign, patches: [String]
    var time: Double?
    var unfinished = false

    var body: some View {
        let edge = unfinished ? 0 : time.map { min(max(($0 - QuiltPicture.sewn(design.pieces.count)) / QuiltPicture.edge, 0), 1) } ?? 1
        QuiltPicture(design: design, patches: patches, time: time, unfinished: unfinished)
            .padding(5).background(Color.batting)
            .overlay { Rectangle().inset(by: 2.5).trim(from: 0, to: edge).stroke(Cloth.navy.color, lineWidth: 5) }
            .environment(\.colorScheme, .light)
    }
}

/// Dark, the way museums photograph quilts, so nothing competes with the cloth.
private let wall = Hue(0x140E12, 0x140E12).color

/// "1 month" and "95% kept", and what the quilt is.
private struct Caption: View {
    let milestone: Milestone, size: CGFloat
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) { title.fixedSize(); Spacer(minLength: 0); kept }
                VStack(alignment: .leading, spacing: 0) { title; kept }
            }
            Text("\(milestone.design.name). \(milestone.design.story.lead)").font(.ui(.footnote)).opacity(0.85).fixedSize(horizontal: false, vertical: true)
        }
    }
    private var title: some View { Text(milestone.title).display(size, .black, most: 76).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader) }
    private var kept: some View { Text("\(Fmt.percent(milestone.rate)) kept").display(20, .bold).lineLimit(1) }
}

// MARK: - The story behind it

/// Like the label beside a quilt in a museum: whose it is, a few lines about it, what to look for, and where to see a real one.
struct QuiltLabel: View {
    let design: QuiltDesign, patches: [String]
    var unfinished = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let story = design.story
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                HungQuilt(design: design, patches: patches, unfinished: unfinished).frame(maxWidth: 420).frame(maxWidth: .infinity).padding(.top, 60)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(design.name).display(40, .black, most: 60).accessibilityAddTraits(.isHeader)
                    Text(design.after).font(.ui(.subheadline)).opacity(0.8)
                }
                Text(story.text).font(.ui(.body)).lineSpacing(3)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("Look closer").font(.ui(.footnote, .semibold)).opacity(0.8)
                    Text(story.look).font(.ui(.body))
                }
                Link(destination: story.link) {
                    Label("See one at \(story.place)", systemImage: "arrow.up.right").font(.ui(.body, .semibold)).multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(.rect)
                }
                .accessibilityIdentifier("see-a-real-one")
            }
            .fixedSize(horizontal: false, vertical: true).padding(.horizontal, Space.page).padding(.bottom, Space.l)
        }
        .overlay(alignment: .topTrailing) { CloseOnWall { dismiss() }.accessibilityIdentifier("close-story") }
        .foregroundStyle(.white).tint(.white).background { wall.ignoresSafeArea() }
        .environment(\.colorScheme, .light).presentationBackground(wall)
    }
}

private struct CloseOnWall: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.icon(19, .bold)).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).padding(.trailing, Space.m).padding(.top, Space.s).accessibilityLabel("Close")
    }
}

// MARK: - The celebration

struct MilestoneScreen: View {
    let milestone: Milestone
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var began = Date.now
    @State private var done = false
    /// Results they don't want in the picture.
    @State private var left: Set<String>?
    @State private var picture: Image?
    @State private var story = false
    /// How tall the words are, so the quilt can take the rest of the screen.
    @State private var words = 340.0

    /// Below the close button when there's room, or smaller and beside it.
    private func side(in s: CGSize) -> (side: CGFloat, top: CGFloat) {
        let rest = s.height - words, below = min(s.width - 2 * Space.page, rest - 52), beside = min(s.width - 124, rest - Space.s)
        return below >= beside ? (max(below, 180), 52) : (max(beside, 180), Space.s)
    }

    private var hidden: Set<String> { left ?? Set(milestone.wins.filter(\.isBody).map(\.id)) }
    private var sewn: Double { QuiltPicture.sewn(milestone.design.pieces.count) }
    /// A second to hold it at, for pictures of the sewing.
    private var held: Double? {
        #if DEBUG
        Sandbox.name == nil ? nil : UserDefaults.standard.string(forKey: "at").flatMap(Double.init)
        #else
        nil
        #endif
    }
    private var still: Bool {
        #if DEBUG
        if DebugLaunch.motionless { return true }
        #endif
        return reduceMotion
    }

    var body: some View {
        GeometryReader { g in
            let fit = side(in: g.size)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    quilt.frame(width: fit.side, height: fit.side).frame(maxWidth: .infinity).padding(.top, fit.top)
                        .accessibilityElement().accessibilityLabel("Your quilt: \(milestone.design.name)").accessibilityValue("One piece for each of \(milestone.kind.days) days")
                    VStack(alignment: .leading, spacing: 0) {
                        Caption(milestone: milestone, size: 56).padding(.top, Space.m)
                        Button { story = true } label: {
                            HStack(spacing: Space.xs) { Text("The story behind it").font(.ui(.footnote, .semibold)); Image(systemName: "chevron.right").font(.icon(11, .heavy)) }.frame(minHeight: 44).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("quilt-story")
                        if !milestone.wins.isEmpty {
                            VStack(spacing: 0) { ForEach(milestone.wins) { row($0) } }
                            Text("Tap a line to leave it out of what you share.").font(.ui(.footnote)).opacity(0.8).padding(.top, Space.s)
                        }
                    }
                    .padding(.bottom, Space.m).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { words = $0 }
                }
                .padding(.horizontal, Space.page)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { buttons }
        .overlay(alignment: .topTrailing) { Button { dismiss() } label: { Image(systemName: "xmark").font(.icon(19, .bold)).frame(width: 44, height: 44).contentShape(.rect) }.buttonStyle(.plain).padding(.trailing, Space.m).accessibilityLabel("Close") }
        .foregroundStyle(.white).background { wall.ignoresSafeArea() }
        .contentShape(.rect).simultaneousGesture(TapGesture().onEnded { if !done { finish() } })
        // Daylight cloths, with a white clock over the dark wall.
        .environment(\.colorScheme, .light).preferredColorScheme(.dark)
        .sheet(isPresented: $story) { QuiltLabel(design: milestone.design, patches: milestone.patches) }
        .task { await play() }
        .task(id: hidden) { if done { draw() } }
        #if DEBUG
        .overlay { if Sandbox.name != nil, UserDefaults.standard.bool(forKey: "card"), let picture { picture.resizable().scaledToFit().ignoresSafeArea().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).accessibilityElement().accessibilityAddTraits(.isImage).accessibilityIdentifier("shared-picture") } }
        #endif
    }

    private var quilt: some View {
        TimelineView(.animation(paused: done || held != nil)) { t in HungQuilt(design: milestone.design, patches: milestone.patches, time: held ?? (done ? nil : t.date.timeIntervalSince(began))) }
    }

    private func row(_ w: Milestone.Win) -> some View {
        let out = hidden.contains(w.id)
        return Button { left = out ? hidden.subtracting([w.id]) : hidden.union([w.id]); Haptics.tick() } label: {
            HStack(spacing: Space.m) {
                Image(systemName: out ? "eye.slash" : "checkmark").font(.icon(14, .heavy)).frame(width: 20).opacity(out ? 0.7 : 1)
                WinWords(win: w)
            }
            .opacity(out ? 0.72 : 1).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) }
        .accessibilityLabel(w.spoken).accessibilityValue(out ? "Not in the picture" : "In the picture").accessibilityIdentifier("win-\(w.id)")
    }

    private var buttons: some View {
        Pair {
            let picture = picture ?? Image(uiImage: UIImage())
            ShareLink(item: picture, preview: SharePreview("\(milestone.title) of keeping it up", image: picture)) { Label("Share", systemImage: "square.and.arrow.up") }
                .buttonStyle(OnWall(filled: true)).disabled(self.picture == nil).accessibilityIdentifier("share-milestone")
            Button("Keep going") { dismiss() }.buttonStyle(OnWall(filled: false)).accessibilityIdentifier("close-milestone")
        }
        .padding(.horizontal, Space.page).padding(.vertical, Space.s).background { wall.ignoresSafeArea(edges: .bottom) }
    }

    private func play() async {
        guard !still, held == nil else { return finish() }
        began = .now
        let n = milestone.design.pieces.count, ticks = min(n, 22)
        try? await Task.sleep(for: .seconds(QuiltPicture.leave + QuiltPicture.flight))
        for _ in 0..<ticks {
            guard !Task.isCancelled, !done else { return }
            Haptics.tick()
            try? await Task.sleep(for: .seconds(QuiltPicture.spread(n) / Double(ticks)))
        }
        try? await Task.sleep(for: .seconds(QuiltPicture.edge + 0.1))
        if !Task.isCancelled, !done { finish() }
    }
    private func finish() {
        guard !done else { return }
        done = true
        Haptics.success()
        // Not sooner: a year takes long enough to draw that the sewing would stutter.
        draw()
    }

    private func draw() {
        let r = ImageRenderer(content: MilestoneCard(milestone: milestone, wins: milestone.wins.filter { !hidden.contains($0.id) }))
        r.scale = 3
        r.isOpaque = true
        picture = r.uiImage.map(Image.init(uiImage:))
    }
}

private struct OnWall: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(19, .bold).foregroundStyle(filled ? Cloth.pink.ink : .white).lineLimit(1).minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity, minHeight: 60).background(filled ? .white : .white.opacity(0.18), in: .corner(.button)).opacity(!isEnabled ? 0.45 : configuration.isPressed ? 0.8 : 1)
    }
}

/// "Goblet squat, 16 kg → 20 kg", on one line or two.
private struct WinWords: View {
    let win: Milestone.Win
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.m) { name.lineLimit(1); Spacer(minLength: 0); value }
            VStack(alignment: .leading, spacing: 0) { name; value }.padding(.vertical, Space.xs).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    private var name: some View { Text(win.label.label()).font(.ui(.body, .medium)).multilineTextAlignment(.leading) }
    private var value: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let f = win.from { Text(f.tied).display(17, .bold).opacity(0.8); Image(systemName: "arrow.right").font(.icon(12, .heavy)).opacity(0.8) }
            Text(win.to.tied).display(22, .heavy)
        }
        .lineLimit(1)
    }
}

// MARK: - What they share

/// Fills a phone screen, the shape stories have. Nothing on it but what they left in.
struct MilestoneCard: View {
    let milestone: Milestone, wins: [Milestone.Win]
    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Edge to edge when there's little to say under it.
            if wins.count <= 2 { HungQuilt(design: milestone.design, patches: milestone.patches).padding(.horizontal, -24) }
            else { HungQuilt(design: milestone.design, patches: milestone.patches).frame(width: wins.count == 3 ? 312 : 270).frame(maxWidth: .infinity).padding(.top, 24) }
            Caption(milestone: milestone, size: 52).padding(.top, 12)
            if !wins.isEmpty {
                VStack(spacing: 0) {
                    ForEach(wins) { w in WinWords(win: w).frame(minHeight: 36).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) } }
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.s) { CoachMark(size: 26); Text("Nines").display(18, .bold); Spacer(); Text("One piece for every day").font(.ui(.footnote, .medium)).opacity(0.85) }.padding(.top, 10)
        }
        .padding(.horizontal, 24).padding(.bottom, 22)
        .frame(width: Self.size.width, height: Self.size.height).foregroundStyle(.white).background(wall)
        .environment(\.colorScheme, .light).dynamicTypeSize(.large)
    }
}

// MARK: - On the Quilt page

/// The one under way, then every one they've finished.
struct MilestoneShelf: View {
    @Environment(AppModel.self) private var app
    @State private var open: Milestone?
    @State private var label = false

    var body: some View {
        let finished = Array(app.store.milestones.reversed())
        if let q = app.store.quiltInProgress() {
            VStack(alignment: .leading, spacing: Space.l) {
                Button { label = true } label: { Patched(spacing: Space.l) {
                    QuiltPicture(design: q.design, patches: q.patches, unfinished: true, onCard: true).frame(width: 104, height: 104)
                } words: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Next quilt").font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft)
                        Text(q.title).display(24)
                        Text(q.line.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                }
                .card().contentShape(.rect) }
                .buttonStyle(.plain).sheet(isPresented: $label) { QuiltLabel(design: q.design, patches: q.patches, unfinished: true) }
                .accessibilityHint("Shows the story behind it").accessibilityElement(children: .combine).accessibilityIdentifier("next-quilt").padding(.horizontal, Space.page)
                if !finished.isEmpty {
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionTitle("Finished quilts", detail: "\(finished.count)").padding(.horizontal, Space.page)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: Space.m) {
                                ForEach(finished) { m in
                                    Button { open = m } label: {
                                        VStack(alignment: .leading, spacing: Space.xs) {
                                            QuiltPicture(design: m.design, patches: m.patches).frame(width: 118, height: 118).padding(3).background(Cloth.navy.color)
                                            Text(m.title).display(17, .bold).padding(.top, Space.xs)
                                            Text(m.day.date.formatted(.dateTime.day().month())).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("\(m.title), \(m.design.name)").accessibilityHint("Opens it").accessibilityIdentifier("quilt-\(m.kind.rawValue)-\(m.number)")
                                }
                            }
                            .padding(.horizontal, Space.page)
                        }
                        .scrollIndicators(.hidden)
                    }
                }
            }
            .fullScreenCover(item: $open) { MilestoneScreen(milestone: $0) }
        }
    }
}
