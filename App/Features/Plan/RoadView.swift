import SwiftUI

// MARK: - The strip

extension Cloth {
    /// A little stronger than `open` in dark: these pieces are small.
    fileprivate var ahead: Color { self == .plum ? open : hue.over(.surface, light: 0.30, dark: 0.55).color }
}

/// Where every week stands on the strip.
struct RoadLayout: Equatable {
    var frames: [CGRect] = []
    var width: CGFloat = 0
    /// Where the cloth ends and the thread runs.
    var baseline: CGFloat = 0

    /// `least` is the narrowest a week may get before the strip becomes wider than the screen.
    init(_ road: RoadWeeks, in size: CGSize, small: Bool, least: CGFloat = 0) {
        let n = road.weeks.count
        guard n > 0 else { return }
        let gap: CGFloat = small ? 2 : 4, extra: CGFloat = small ? 3 : 6
        // A little more room where one stretch ends and the next begins.
        let breaks = road.weeks.indices.map { i in i > 0 && road.weeks[i].stretch?.id != road.weeks[i - 1].stretch?.id }
        let gaps = CGFloat(n - 1) * gap + CGFloat(breaks.count { $0 }) * extra
        // With a year on a card there's hardly room for gaps.
        let squeeze = gaps > size.width * 0.4 && least == 0 ? size.width * 0.4 / gaps : 1
        let wide = max(least, (size.width - gaps * squeeze) / CGFloat(n))
        // Room for a star above the tallest week.
        let top: CGFloat = small ? 15 : 31, under: CGFloat = small ? 9 : 38
        baseline = size.height - under
        let tall = baseline - top, most = max(road.tallest, 1)
        var x: CGFloat = 0
        for (i, w) in road.weeks.enumerated() {
            if i > 0 { x += (gap + (breaks[i] ? extra : 0)) * squeeze }
            let h = tall * w.total / most
            frames.append(CGRect(x: x, y: baseline - h, width: wide, height: h))
            x += wide
        }
        width = x
    }

    /// Where an event's star goes: over its week, and clear of the tallest cloth it reaches over.
    func star(over i: Int, r: CGFloat, gap: CGFloat, edge: CGFloat = 0) -> CGPoint {
        let x = min(max(frames[i].midX, edge + r), max(width - edge - r, edge + r)), under = frames.filter { $0.minX < x + r && $0.maxX > x - r }.map(\.minY).min() ?? baseline
        return CGPoint(x: x, y: max(r, min(under, baseline - 2) - gap - r))
    }
    func week(at x: CGFloat) -> Int? { frames.indices.min { abs(frames[$0].midX - x) < abs(frames[$1].midX - x) } }
}

/// One upright strip of cloth per week, cut to the training in it, sewn together by a running stitch that ends at today.
struct RoadStrip: View, Animatable {
    let road: RoadWeeks, layout: RoadLayout
    var small = false
    var chosen: Int?
    var names = true
    /// How far the thread has come, 0 to 1.
    var sewn = 1.0
    var animatableData: Double { get { sewn } set { sewn = newValue } }

    var body: some View {
        Canvas { g, size in
            for (i, w) in road.weeks.enumerated() { week(g, i, w) }
            thread(g)
            for (i, w) in road.weeks.enumerated() where !w.events.isEmpty { star(g, over: i, past: w.events.allSatisfy { $0.day < road.today }) }
            if !small, names { stretches(g) }
            if let chosen, layout.frames.indices.contains(chosen) {
                let f = layout.frames[chosen], top = min(f.minY, layout.baseline - 8) - 3
                // Its outer edge ends 3 points above the thread, so the needle can be seen.
                g.stroke(Path(CGRect(x: f.minX - 2, y: top, width: f.width + 4, height: layout.baseline + 1.5 - top)), with: .color(.ink), lineWidth: 3)
            }
        }
        .accessibilityHidden(true)
    }

    /// The big one runs from edge to edge of the screen. Its names and its star don't.
    private static let edge: CGFloat = 8

    private func week(_ g: GraphicsContext, _ i: Int, _ w: RoadWeeks.Week) {
        let f = layout.frames[i]
        guard w.total > 0 else {
            // Basting: nothing planned here.
            return g.stroke(Path { $0.move(to: CGPoint(x: f.minX + 1, y: layout.baseline - 1)); $0.addLine(to: CGPoint(x: f.maxX, y: layout.baseline - 1)) }, with: .color(.inkSoft), style: .init(lineWidth: small ? 1.2 : 1.6, lineCap: .round, dash: small ? [2, 2.5] : [4, 4]))
        }
        let unit = f.height / w.total
        var r = SeededRandom("\(road.weeks[0].start.key)-\(i)")
        let slant: CGFloat = small ? 0.8 : 2.2, a = CGFloat(r.jitter(slant)), b = CGFloat(r.jitter(slant))
        enum Kind { case done, open, missed, unlogged }
        var stack: [(Kind, Cloth, CGFloat)] = w.parts.filter { $0.done > 0 }.map { (.done, $0.cloth, $0.done * unit) } + w.parts.filter { $0.open > 0 }.map { (.open, $0.cloth, $0.open * unit) }
        let missed = w.parts.reduce(0) { $0 + $1.missed }, unlogged = w.parts.reduce(0) { $0 + $1.unlogged }
        if missed > 0 { stack.append((.missed, .teal, missed * unit)) }
        if unlogged > 0 { stack.append((.unlogged, .teal, unlogged * unit)) }
        var y = layout.baseline
        for (n, (kind, cloth, h)) in stack.enumerated() {
            let last = n == stack.count - 1, seam: CGFloat = n == 0 ? 0 : min(small ? 0.8 : 1.6, h * 0.3)
            let top = y - h, piece = PieceOutline(points: [CGPoint(x: f.minX, y: top + (last ? a : 0)), CGPoint(x: f.maxX, y: top + (last ? b : 0)), CGPoint(x: f.maxX, y: y - seam), CGPoint(x: f.minX, y: y - seam)])
            draw(g, piece, kind == .done ? .kept : kind == .open ? .open : kind == .missed ? .missed : .blank, cloth, tall: h)
            y = top
        }
    }

    private func draw(_ g: GraphicsContext, _ piece: PieceOutline, _ sewn: Sewn, _ cloth: Cloth, tall: CGFloat) {
        let path = piece.path, b = piece.bounds
        func stitches(_ color: Color) {
            guard !small, tall > 14, b.width > 12 else { return }
            g.stroke(piece.inset(4).path, with: .color(color), style: .init(lineWidth: 1.3, lineCap: .round, dash: [4, 3.4]))
        }
        switch sewn {
        case .kept:
            g.fill(path, with: .color(cloth.color))
            if !small, b.width >= 40, !cloth.isDeep {
                var c = g
                c.clip(to: path)
                for second in cloth == .lilac ? [false, true] : [false] { c.fill(Print(cloth: cloth, second: second).path(in: b), with: .color(.white.opacity(Print.strength(cloth)))) }
            }
            stitches(cloth.stitch)
        case .open: g.fill(path, with: .color(cloth.ahead))
        case .missed:
            g.fill(path, with: .color(.plainCloth))
            if small { g.stroke(piece.inset(0.4).path, with: .color(.inkSoft), lineWidth: 0.8) }
            if small || tall < 12 {
                var c = g
                c.clip(to: path)
                c.stroke(Path { $0.move(to: CGPoint(x: b.minX + 1, y: small ? b.minY : b.midY)); $0.addLine(to: CGPoint(x: b.maxX - 1, y: small ? b.maxY : b.midY)) }, with: .color(.missStitch), style: .init(lineWidth: 1, dash: [2.5, 2]))
            } else { g.stroke(piece.inset(4).path, with: .color(.missStitch), style: Stroke.miss(1.3)) }
        default: g.stroke(piece.inset(0.5).path, with: .color(.inkSoft), lineWidth: 1)
        }
    }

    /// Where today is along the strip. Nil before it begins, the far end when it's over.
    private var today: CGFloat? {
        guard let first = road.weeks.first, road.today >= first.start else { return nil }
        guard let n = road.now else { return layout.width }
        let f = layout.frames[n]
        return f.minX + f.width * (CGFloat(road.weeks[n].start.days(until: road.today)) + 0.5) / 7
    }

    private func thread(_ g: GraphicsContext) {
        let y = layout.baseline + (small ? 5 : 6), end = (today ?? 0) * sewn, needle: CGFloat = small ? 14 : 22
        func line(_ a: CGFloat, _ b: CGFloat) -> Path { Path { $0.move(to: CGPoint(x: a, y: y)); $0.addLine(to: CGPoint(x: b, y: y)) } }
        if end + 6 < layout.width { g.stroke(line(end + 6, layout.width), with: .color(.inkSoft.opacity(0.5)), style: .init(lineWidth: small ? 1.2 : 1.6, lineCap: .round, dash: [0.1, small ? 4 : 6])) }
        guard today != nil else { return }
        if end > needle { g.stroke(line(1, end - needle), with: .color(.ink), style: .init(lineWidth: small ? 2 : 2.6, lineCap: .round, dash: small ? [4.5, 3.5] : [7, 5])) }
        // Its point is on today.
        let half: CGFloat = small ? 1.5 : 2.2, back = end - needle
        g.fill(Path { p in
            p.move(to: CGPoint(x: end, y: y)); p.addLine(to: CGPoint(x: back + needle * 0.35, y: y - half)); p.addLine(to: CGPoint(x: back, y: y - half * 0.7))
            p.addLine(to: CGPoint(x: back, y: y + half * 0.7)); p.addLine(to: CGPoint(x: back + needle * 0.35, y: y + half)); p.closeSubpath()
        }, with: .color(.ink))
    }

    private func star(_ g: GraphicsContext, over i: Int, past: Bool) {
        let r: CGFloat = small ? 6 : 11, c = layout.star(over: i, r: r, gap: small ? 3 : 7, edge: small ? 0 : Self.edge)
        g.fill(Self.star(c, r: r), with: .color(past ? .inkSoft : .ink))
        g.fill(Path(CGRect(x: c.x - r * 0.225, y: c.y - r * 0.225, width: r * 0.45, height: r * 0.45)), with: .color(small ? Color.surface : .canvas))
    }

    /// A sawtooth star: a square with two teeth on each side.
    static func star(_ c: CGPoint, r: CGFloat) -> Path {
        let q = r / 2
        var p = Path(CGRect(x: c.x - q, y: c.y - q, width: r, height: r))
        for (a, b) in [(0.0, -1.0), (1, 0), (0, 1), (-1, 0)] {
            for s in [1.0, -1.0] {
                let ox = -b * q * s, oy = a * q * s
                p.move(to: CGPoint(x: c.x + ox + a * q, y: c.y + oy + b * q))
                p.addLine(to: CGPoint(x: c.x + ox + a * r, y: c.y + oy + b * r))
                p.addLine(to: CGPoint(x: c.x + a * q, y: c.y + b * q))
                p.closeSubpath()
            }
        }
        return p
    }

    /// Each name under the first week of its stretch, when it fits before the next one.
    private func stretches(_ g: GraphicsContext) {
        let starts = road.weeks.indices.filter { i in road.weeks[i].stretch != nil && (i == 0 || road.weeks[i].stretch?.id != road.weeks[i - 1].stretch?.id) }
        let current = road.now.flatMap { road.weeks[$0].stretch?.id }
        for (n, i) in starts.enumerated() {
            let s = road.weeks[i].stretch!, now = s.id == current
            let text = g.resolve(Text(s.title.label(Limit.name)).font(.custom(Typeface.display ?? "", fixedSize: 15).weight(now ? .heavy : .semibold)).foregroundStyle(now ? Color.ink : .inkSoft))
            let wide = text.measure(in: CGSize(width: 400, height: 40)), x = max(layout.frames[i].minX, Self.edge), end = n + 1 < starts.count ? layout.frames[starts[n + 1]].minX - 6 : layout.width - Self.edge
            guard x + wide.width <= end else { continue }
            g.draw(text, at: CGPoint(x: x, y: layout.baseline + 14), anchor: .topLeading)
        }
    }
}

// MARK: - On Plan

struct RoadCard: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    private var chevron: some View { Image(systemName: "chevron.right").font(.icon(14, .semibold)).foregroundStyle(.inkFaint) }

    var body: some View {
        if let road = app.store.plan?.road, road.isShown(on: .today) {
            let words = road.words(on: .today), all = RoadWeeks(app.store)
            NavigationLink { RoadScreen() } label: {
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack(spacing: Space.m) {
                        VStack(alignment: .leading, spacing: Space.hair) {
                            Text(words.name).display(20).fixedSize(horizontal: false, vertical: true)
                            Text(words.line.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        if !type.isAccessibilitySize { chevron }
                    }
                    // A date on its own has no weeks to draw.
                    if !road.stretches.isEmpty || all.weeks.contains(where: { $0.total > 0 }) {
                        let near = all.around(60)
                        GeometryReader { g in RoadStrip(road: near, layout: .init(near, in: g.size, small: true), small: true) }.frame(height: 66)
                    }
                }
                .multilineTextAlignment(.leading)
                // Large words need the width more than it does, as on the days below.
                .overlay(alignment: .topTrailing) { if type.isAccessibilitySize { chevron } }
                .padding(.horizontal, Space.l).padding(.top, 14).padding(.bottom, Space.m)
                .background(Color.surface, in: .corner(.card)).contentShape(.rect).accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain).accessibilityIdentifier("road")
        }
    }
}

// MARK: - The screen

struct RoadScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chosen: Int?
    @State private var sewn = 0.0
    @State private var opened = false

    private var big: Bool { type >= .accessibility1 }

    var body: some View {
        if let road = app.store.plan?.road {
            let all = RoadWeeks(app.store), at = min(chosen ?? all.now ?? (all.weeks.first.map { $0.start > .today } == true ? 0 : max(all.weeks.count - 1, 0)), max(all.weeks.count - 1, 0))
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    VStack(alignment: .leading, spacing: 0) {
                        BackButton()
                        heading(road)
                    }
                    .padding(.horizontal, Space.page)
                    if !all.weeks.isEmpty {
                        strip(all, at)
                        WeekCard(all: all, at: at, big: big, choose: { choose($0, all) }).padding(.horizontal, Space.page)
                        if let now = all.now, at != now { Button("This week") { choose(now, all) }.font(.ui(.body, .semibold)).frame(maxWidth: .infinity, minHeight: 44).accessibilityIdentifier("back-to-now") }
                    }
                }
                .padding(.bottom, Space.xxl)
            }
            .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
            .onAppear {
                guard !opened else { return }
                opened = true
                if reduceMotion { sewn = 1 } else { withAnimation(.easeInOut(duration: 0.6)) { sewn = 1 } }
            }
        } else {
            Color.canvas.ignoresSafeArea().onAppear { dismiss() }
        }
    }

    private func choose(_ i: Int, _ all: RoadWeeks) {
        guard all.weeks.indices.contains(i), i != chosen ?? all.now else { return }
        chosen = i
        Haptics.tick()
    }

    @ViewBuilder private func heading(_ road: Road) -> some View {
        let today = Day.today, words = road.words(on: today)
        if let e = road.headline(on: today), e.day > today {
            let left = today.days(until: e.day), days = left == 1 ? "day" : "days", date = e.day.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
            if big {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("\(left) \(days) to \(e.title.label(Limit.name))").display(36).fixedSize(horizontal: false, vertical: true)
                    Text(date).foregroundStyle(.inkSoft)
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            } else {
                HStack(spacing: Space.l) {
                    Text("\(left)").display(78, .black).monospacedDigit().lineLimit(1).fixedSize()
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("\(days) to \(e.title.label(Limit.name))").display(22).fixedSize(horizontal: false, vertical: true)
                        Text(date).font(.ui(.callout)).foregroundStyle(.inkSoft)
                    }
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            }
        } else {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(words.name).display(36).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(words.line.tied).foregroundStyle(.inkSoft)
            }
        }
    }

    private func strip(_ all: RoadWeeks, _ at: Int) -> some View {
        GeometryReader { g in
            let layout = RoadLayout(all, in: g.size, small: false, least: 14), scrolls = layout.width > g.size.width + 1
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    ZStack(alignment: .topLeading) {
                        RoadStrip(road: all, layout: layout, chosen: at, names: !big, sewn: sewn)
                        HStack(spacing: 0) { ForEach(all.weeks.indices, id: \.self) { i in Color.clear.frame(width: layout.width / CGFloat(all.weeks.count)).id(i) } }
                    }
                    .frame(width: layout.width).contentShape(.rect)
                    .gesture(SpatialTapGesture().onEnded { t in if let i = layout.week(at: t.location.x) { choose(i, all) } })
                    .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { d in
                        guard !scrolls, abs(d.translation.width) > abs(d.translation.height), let i = layout.week(at: d.location.x) else { return }
                        choose(i, all)
                    })
                }
                .scrollIndicators(.hidden).scrollDisabled(!scrolls)
                .onAppear { if scrolls { reader.scrollTo(at, anchor: UnitPoint(x: 0.33, y: 0.5)) } }
                .onChange(of: at) { _, i in if scrolls { withAnimation(.quick) { reader.scrollTo(i) } } }
            }
        }
        .frame(height: big ? 210 : 250)
        .accessibilityElement().accessibilityLabel("Weeks").accessibilityValue(all.spoken(at)).accessibilityIdentifier("road-strip")
        .accessibilityAdjustableAction { choose(at + ($0 == .increment ? 1 : -1), all) }
    }
}

private struct WeekCard: View {
    @Environment(AppModel.self) private var app
    let all: RoadWeeks, at: Int, big: Bool
    let choose: (Int) -> Void

    var body: some View {
        let w = all.weeks[at], items = all.items(app.store, in: w)
        VStack(alignment: big ? .leading : .center, spacing: Space.l) {
            if big {
                HStack { arrow("chevron.left", "Week before", at - 1); Spacer(); arrow("chevron.right", "Week after", at + 1) }
                title(w)
            } else {
                HStack(alignment: .top, spacing: 0) { arrow("chevron.left", "Week before", at - 1); title(w).frame(maxWidth: .infinity); arrow("chevron.right", "Week after", at + 1) }.padding(.horizontal, -Space.s)
            }
            if let f = w.stretch?.focus?.glance(Limit.line) { Text(f).font(.ui(.callout)).multilineTextAlignment(big ? .leading : .center).fixedSize(horizontal: false, vertical: true) }
            if !w.parts.isEmpty { VStack(alignment: .leading, spacing: Space.m) { ForEach(w.parts) { sport($0, w) } } }
            if items.isEmpty, w.events.isEmpty { Text("Nothing planned yet").foregroundStyle(.inkSoft).padding(.vertical, Space.s) }
            else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(rows(items, w)) { r in Divider(); row(r) }
                }
            }
        }
        .padding(Space.l).frame(maxWidth: .infinity).background(Color.surface, in: .corner(.card))
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { d in if abs(d.translation.width) > abs(d.translation.height) * 1.5 { choose(at + (d.translation.width < 0 ? 1 : -1)) } })
    }

    private func arrow(_ symbol: String, _ label: String, _ to: Int) -> some View {
        Button { choose(to) } label: { Image(systemName: symbol).font(.icon(17, .bold)).frame(width: 44, height: 44).contentShape(.rect) }
            .buttonStyle(.plain).disabled(!all.weeks.indices.contains(to)).opacity(all.weeks.indices.contains(to) ? 1 : 0.3).accessibilityLabel(label)
    }

    private func title(_ w: RoadWeeks.Week) -> some View {
        VStack(alignment: big ? .leading : .center, spacing: Space.hair) {
            Text(all.name(w)).display(22).accessibilityAddTraits(.isHeader).accessibilityIdentifier("week-name")
            if let s = w.stretch, let n = w.number { Text("\(s.title.label(Limit.name)), week \(n) of \(s.weeks)").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
        }
        .multilineTextAlignment(big ? .leading : .center)
    }

    private func sport(_ p: RoadWeeks.Part, _ w: RoadWeeks.Week) -> some View {
        let name = Text(p.title.label()).font(.ui(.body)), amount = Text(all.amount(p, in: w).tied).display(17, .bold), share = p.planned > 0 ? min(p.done / p.planned, 1) : p.done > 0 ? 1 : 0
        return HStack(alignment: big ? .top : .center, spacing: Space.m) {
            ZStack(alignment: .bottom) { p.cloth.ahead; p.cloth.color.frame(height: 32 * share) }.frame(width: 32, height: 32).accessibilityHidden(true)
            if big { VStack(alignment: .leading, spacing: Space.hair) { name; amount } } else { name; Spacer(minLength: Space.s); amount.lineLimit(1).fixedSize() }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(all.spoken(p, in: w))
    }

    // MARK: Day by day

    private struct Row: Identifiable { var id: String, day: Day?, title: String, outline: String?, item: RoadWeeks.Item? }
    private func rows(_ items: [RoadWeeks.Item], _ w: RoadWeeks.Week) -> [Row] {
        let all = items.map { Row(id: $0.id, day: $0.day, title: $0.title, outline: $0.outline, item: $0) } + w.events.map { Row(id: $0.id, day: $0.day, title: $0.title.label(Limit.name), outline: $0.note?.glance(Limit.line), item: nil) }
        return all.enumerated().sorted { ($0.element.day ?? w.end.adding(1), $0.offset) < ($1.element.day ?? w.end.adding(1), $1.offset) }.map(\.element)
    }

    @ViewBuilder private func row(_ r: Row) -> some View {
        let day = r.day.map { $0.date.formatted(.dateTime.weekday(big ? .wide : .abbreviated)) } ?? (big ? "Any day" : "Any")
        let line = HStack(spacing: Space.m) {
            if !big { Text(day).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft).frame(width: 40, alignment: .leading) }
            VStack(alignment: .leading, spacing: Space.hair) {
                if big { Text(day).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
                Text(r.title).font(.ui(.body, .semibold))
                if let o = r.outline { Text(o.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            mark(r)
        }
        .padding(.vertical, 10).frame(minHeight: 52).contentShape(.rect).accessibilityElement(children: .combine)
        if let i = r.item, let d = i.day, d < .today || i.outcome.isResolved {
            if let s = done(i.promiseID, on: d) {
                NavigationLink { SessionDetail(session: s) } label: { line }.buttonStyle(.plain)
            } else if d > .today.adding(-28), d <= .today { Button { app.quiltDay = d; app.tab = .progress } label: { line }.buttonStyle(.plain) }
            // The quilt doesn't go back that far.
            else { NavigationLink(value: PlanPage.promise(i.promiseID, day: d)) { line }.buttonStyle(.plain) }
        } else if let i = r.item, let c = app.store.commitment(i.promiseID), let w = app.store.workout(for: c, on: i.day ?? .today) {
            NavigationLink(value: PlanPage.workout(w.id, promise: c.id, day: i.day ?? .today)) { line }.buttonStyle(.plain)
        } else if let i = r.item { NavigationLink(value: PlanPage.promise(i.promiseID, day: i.day ?? max(.today, all.weeks[at].start))) { line }.buttonStyle(.plain) }
        else { line }
    }

    /// What they did with this app for a promise that day.
    private func done(_ promise: String, on day: Day) -> Session? {
        let always = app.store.commitment(promise)?.workoutID
        return app.store.sessions.last { s in
            guard !s.isActive, s.day == day else { return false }
            if let p = s.promiseID { return p == promise }
            return s.workoutID != nil && s.workoutID == always
        }
    }

    @ViewBuilder private func mark(_ r: Row) -> some View {
        switch r.item?.outcome {
        case nil: Canvas { g, s in g.fill(RoadStrip.star(CGPoint(x: s.width / 2, y: s.height / 2), r: 8), with: .color(.ink)) }.frame(width: 18, height: 18).accessibilityHidden(true)
        case .kept(let f)?:
            if f >= 1 { Image(systemName: "checkmark").font(.ui(.body, .bold)).accessibilityLabel("Done") } else { Text("Part done").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
        case .honestMiss?: Text("Missed").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
        default: EmptyView()
        }
    }
}
