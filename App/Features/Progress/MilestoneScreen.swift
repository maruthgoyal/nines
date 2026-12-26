import SwiftUI

// Milestone quilts: the picture itself, the one under way, the celebration, and what they can share.

/// Days sewn into a picture. `time` runs from loose patches in a calendar to the finished quilt.
struct QuiltPicture: View {
    let design: QuiltDesign, patches: [String]
    /// Seconds into the sewing. Finished when there's none.
    var time: Double?
    var ground = Color.canvas
    /// Pieces still to come are only outlined.
    var unfinished = false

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

    var body: some View {
        let days = patches.map(Patch.init(code:)), palette = Self.palette(days)
        Canvas { g, size in
            let side = min(size.width, size.height), n = design.pieces.count
            g.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
            g.fill(Path(CGRect(x: 0, y: 0, width: side, height: side)), with: .color(ground))
            let t = time ?? .infinity, seam = max(0.8, side * (n > 100 ? 0.0032 : 0.006))
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * side, y: p.y * side) }
            func draw(_ points: [CGPoint], _ fill: GraphicsContext.Shading) {
                let path = Path { $0.addLines(points); $0.closeSubpath() }
                g.fill(path, with: fill)
                g.stroke(path, with: .color(ground), style: .init(lineWidth: seam, lineJoin: .round))
            }
            // A mast or a stem fades in behind what's sewn around it.
            let around = unfinished ? 0.35 : min(max((t - Self.leave - Self.spread(n) * 0.5) / 0.6, 0), 1)
            if around > 0 {
                g.opacity = around
                for x in design.trim {
                    draw(x.points.map(at), .color(x.tone == .dark ? Cloth.plum.color : x.tone == .light ? .raised : palette.first?.color ?? .raised))
                }
                g.opacity = 1
            }
            let columns = n <= 31 ? 7 : n <= 90 ? 10 : n <= 180 ? 15 : 20, rows = (n + columns - 1) / columns
            let cell = 0.88 / Double(max(columns, rows)), left = 0.5 - Double(columns) * cell / 2, top = 0.5 - Double(rows) * cell / 2
            // The last to leave are drawn first, so what's flying is on top.
            for i in design.pieces.indices {
                let p = design.pieces[i]
                guard i < days.count else {
                    if unfinished { outline(g, p.points.map(at), side) }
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
                switch days[i] {
                case .kept(let mine):
                    let c = cloth(p, i, mine, palette)
                    draw(corners, .color(c.color))
                    if design.isSplit { draw([corners[0], corners[2], corners[3]], .color((mine.first { $0 != c } ?? c).color)) }
                    if raw >= 1 { finish(g, corners, c, side) }
                case .rest: draw(corners, .color((lastKept(days, i) ?? palette.first ?? .teal).open))
                case .missed:
                    draw(corners, .color(.plainCloth))
                    // Small ones would pass for holes.
                    if design.isFine { draw(corners, .color(.missStitch.opacity(0.18))) }
                    let shape = PieceOutline(points: corners).inset(seam + (n > 100 ? 0.5 : 2))
                    g.stroke(shape.path, with: .color(.missStitch.opacity(0.7)), style: .init(lineWidth: 1.2, lineCap: .round, dash: n > 100 ? [2.5, 2.5] : [4, 3.5]))
                // Silence is a hole here too.
                case .blank: outline(g, corners, side)
                }
            }
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }

    private func cloth(_ p: QuiltDesign.Piece, _ i: Int, _ mine: [Cloth], _ palette: [Cloth]) -> Cloth {
        guard !palette.isEmpty else { return mine[0] }
        let wanted = palette[p.group % palette.count]
        return design.isFine || mine.contains(wanted) ? wanted : mine[i % mine.count]
    }
    private func lastKept(_ days: [Patch], _ i: Int) -> Cloth? {
        for d in days[..<i].reversed() { if case .kept(let c) = d { return c.first } }
        return nil
    }
    private func outline(_ g: GraphicsContext, _ corners: [CGPoint], _ side: CGFloat) {
        let big = side > 200
        g.stroke(PieceOutline(points: corners).inset(big ? 2 : 1).path, with: .color(.inkSoft.opacity(design.isFine ? 0.25 : 0.45)), style: .init(lineWidth: big ? 1.2 : 0.8, dash: big ? [4, 4] : [2, 2]))
    }
    /// Prints and stitches, on pieces large enough for them.
    private func finish(_ g: GraphicsContext, _ corners: [CGPoint], _ c: Cloth, _ side: CGFloat) {
        guard !design.isFine, side > 200 else { return }
        let shape = PieceOutline(points: corners)
        if design.isSplit {
            for half in [[corners[0], corners[1], corners[2]], [corners[0], corners[2], corners[3]]] { g.stroke(PieceOutline(points: half).inset(7).path, with: .color(.white.opacity(0.5)), style: Stroke.stitch(1.2)) }
        } else if c.isDeep { g.stroke(shape.inset(5).path, with: .color(c.stitch), style: .init(lineWidth: 1.2, lineCap: .round, dash: [4, 3.5])) }
        else {
            var inside = g
            inside.clip(to: shape.inset(1).path)
            for second in c == .lilac ? [false, true] : [false] { inside.fill(Print(cloth: c, second: second).path(in: shape.bounds), with: .color(.white.opacity(Print.strength(c)))) }
        }
    }
}

/// The quilt with its edge sewn on, as it hangs in the celebration and on the shared picture. Always in its daylight colors.
private struct HungQuilt: View {
    let milestone: Milestone
    var time: Double?

    var body: some View {
        let edge = time.map { min(max(($0 - QuiltPicture.sewn(milestone.design.pieces.count)) / QuiltPicture.edge, 0), 1) } ?? 1
        QuiltPicture(design: milestone.design, patches: milestone.patches, time: time)
            .padding(11).background(milestone.binding.color)
            .overlay { Rectangle().inset(by: 5.5).trim(from: 0, to: edge).stroke(milestone.binding.stitch, style: Stroke.stitch(1.8)) }
            .environment(\.colorScheme, .light)
    }
}

private extension Milestone {
    /// The wall it hangs on.
    var wall: Cloth {
        switch kind {
        case .week, .half: .crimson
        case .twoWeeks, .year: .navy
        case .quarter: .teal
        case .month: [.teal, .navy, .plum, .crimson][picture % 4]
        }
    }
    var binding: Cloth { QuiltPicture.palette(patches.map(Patch.init(code:))).first { !$0.isDeep } ?? .mustard }
    var line: String { "\(design.name). \(kind.days) days, \(Fmt.percent(rate)) kept." }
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
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(milestone.title).display(60, .black, most: 76).lineLimit(1).minimumScaleFactor(0.5).accessibilityAddTraits(.isHeader)
                            Text(milestone.line).font(.ui(.title3, .medium)).opacity(0.9).fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.top, Space.l)
                        if !milestone.wins.isEmpty {
                            VStack(spacing: 0) { ForEach(milestone.wins) { row($0) } }.padding(.top, Space.m)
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
        .foregroundStyle(.white).background { milestone.wall.color.ignoresSafeArea() }
        .contentShape(.rect).simultaneousGesture(TapGesture().onEnded { if !done { finish() } })
        // Daylight cloths, with a white clock over the wall.
        .environment(\.colorScheme, .light).preferredColorScheme(.dark)
        .task { await play() }
        .task(id: hidden) { if done { draw() } }
        #if DEBUG
        .overlay { if Sandbox.name != nil, UserDefaults.standard.bool(forKey: "card"), let picture { picture.resizable().scaledToFit().ignoresSafeArea().frame(maxWidth: .infinity, maxHeight: .infinity).background(.black).accessibilityElement().accessibilityAddTraits(.isImage).accessibilityIdentifier("shared-picture") } }
        #endif
    }

    private var quilt: some View {
        TimelineView(.animation(paused: done || held != nil)) { t in HungQuilt(milestone: milestone, time: held ?? (done ? nil : t.date.timeIntervalSince(began))) }
    }

    private func row(_ w: Milestone.Win) -> some View {
        let out = hidden.contains(w.id)
        return Button { left = out ? hidden.subtracting([w.id]) : hidden.union([w.id]); Haptics.tick() } label: {
            HStack(spacing: Space.m) {
                Image(systemName: out ? "eye.slash" : "checkmark").font(.icon(14, .heavy)).frame(width: 20).opacity(out ? 0.7 : 1)
                WinWords(win: w)
            }
            .opacity(out ? 0.72 : 1).frame(minHeight: 46).contentShape(.rect)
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
        .padding(.horizontal, Space.page).padding(.vertical, Space.s).background { milestone.wall.color.ignoresSafeArea(edges: .bottom) }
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
            Spacer(minLength: 0)
            HungQuilt(milestone: milestone).frame(width: wins.count > 3 ? 292 : 312).frame(maxWidth: .infinity)
            Text(milestone.title).display(58, .black).padding(.top, 14)
            Text(milestone.line).font(.ui(.callout, .medium)).opacity(0.92)
            if !wins.isEmpty {
                VStack(spacing: 0) {
                    ForEach(wins) { w in WinWords(win: w).frame(minHeight: 36).overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.25)).frame(height: 1) } }
                }
                .padding(.top, 10)
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.s) { CoachMark(size: 26); Text("Nines").display(18, .bold); Spacer(); Text("One piece for every day").font(.ui(.footnote, .medium)).opacity(0.85) }.padding(.top, 10)
        }
        .padding(.horizontal, 24).padding(.vertical, 26)
        .frame(width: Self.size.width, height: Self.size.height).foregroundStyle(.white).background(milestone.wall.color)
        .environment(\.colorScheme, .light).dynamicTypeSize(.large)
    }
}

// MARK: - On the Quilt page

/// The one under way, then every one they've finished.
struct MilestoneShelf: View {
    @Environment(AppModel.self) private var app
    @State private var open: Milestone?

    var body: some View {
        let finished = Array(app.store.milestones.reversed())
        if let q = app.store.quiltInProgress() {
            VStack(alignment: .leading, spacing: Space.l) {
                Patched(spacing: Space.l) {
                    QuiltPicture(design: q.design, patches: q.patches, ground: .surface, unfinished: true).frame(width: 104, height: 104)
                } words: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Next quilt").font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft)
                        Text(q.title).display(24)
                        Text(q.line.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .card().accessibilityElement(children: .combine).accessibilityIdentifier("next-quilt").padding(.horizontal, Space.page)
                if !finished.isEmpty {
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionTitle("Finished quilts", detail: "\(finished.count)").padding(.horizontal, Space.page)
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: Space.m) {
                                ForEach(finished) { m in
                                    Button { open = m } label: {
                                        VStack(alignment: .leading, spacing: Space.xs) {
                                            QuiltPicture(design: m.design, patches: m.patches, ground: .surface).frame(width: 116, height: 116).padding(5).background(m.binding.color)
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
