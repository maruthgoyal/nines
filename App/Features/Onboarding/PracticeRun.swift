import SwiftUI

/// Shows someone round Today with their own promises. It runs on a copy: nothing here is logged, sent or kept.
struct PracticeRun: View {
    enum Step { case keep, cant, cooked, quilt, start }

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    let day: Day
    /// The copy.
    @State private var practice: PracticeDay
    private var pieces: [DayPiece] { practice.pieces }
    private var cooked: [String] { practice.cooked }
    @State private var at = 0
    /// What to tap in this step has been tapped.
    @State private var tapped = false
    @AccessibilityFocusState private var focused: Bool

    let steps: [Step]
    /// The piece they keep and the piece they can't.
    private let keep: String, cant: String?

    init(day: Day, pieces: [DayPiece]) {
        let practice = PracticeDay(pieces), open = practice.pieces
        self.day = day
        _practice = State(initialValue: practice)
        let (keep, cant) = Self.picks(open, day: day)
        self.keep = keep; self.cant = cant
        steps = Self.steps(open.count)
    }

    static func steps(_ promises: Int) -> [Step] { [.keep] + (promises > 1 ? [.cant] : []) + (promises > 2 ? [.cooked] : []) + [.quilt, .start] }

    /// The smallest piece to keep and the next one to miss, both something other than the workout when there is one.
    static func picks(_ pieces: [DayPiece], day: Day) -> (keep: String, cant: String?) {
        let shapes = DayBlock.pieces(pieces.count, key: day.key)
        func size(_ i: Int) -> CGFloat { let b = shapes[i].bounds; return b.width * b.height }
        let order = pieces.indices.sorted { (pieces[$0].commitment.isWorkout ? 1 : 0, size($0)) < (pieces[$1].commitment.isWorkout ? 1 : 0, size($1)) }
        guard let keep = order.first else { return ("", nil) }
        let rest = pieces.indices.filter { $0 != keep }
        return (pieces[keep].id, (rest.first { !pieces[$0].commitment.isWorkout } ?? rest.first).map { pieces[$0].id })
    }

    private var step: Step { steps[at] }
    private var workout: DayPiece? { pieces.first { $0.commitment.workoutID.flatMap(app.store.workout) != nil } }
    private func title(_ p: DayPiece) -> String { p.commitment.workoutID.flatMap(app.store.workout)?.title.label() ?? p.commitment.title.label() }

    private var lines: [String] {
        switch step {
        case .keep:
            let name = pieces.first { $0.id == keep }?.commitment.title ?? ""
            return ["this is \(day == .today ? "today" : day.date.formatted(.dateTime.weekday(.wide))). one piece per promise", "say you did “\(name)”. tap it"]
        case .cant: return tapped ? ["that's it. one tap", "see? still in the quilt"] : ["one's not happening? hit Can't on it", "it goes in as plain cloth, still in the quilt"]
        case .cooked: return ["day fell apart? one tap, done", "everything left counts as missed. undo's right there"]
        case .quilt: return ["each day becomes one block. 28 make a quilt", "your number: how often you did what you said"]
        case .start: return (workout == nil ? [] : ["that's it. hit Start when you train"]) + ["anything else, text me. that's the Coach tab"]
        }
    }
    /// VoiceOver lands on the thing to tap, and hears the coach first.
    private func spoken(_ name: String) -> String { lines.joined(separator: ". ") + ". " + name }

    var body: some View {
        GeometryReader { g in
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Color.clear.frame(height: 0).id("top")
                    Group {
                        if step == .quilt { quilt.transition(.opacity) }
                        else if type.isAccessibilitySize { rows }
                        else { block.frame(height: height(g)).transition(.opacity) }
                    }
                    if step == .cooked { button.padding(.horizontal, Space.page).id("cooked") }
                    CoachTexts(texts: lines).padding(.horizontal, Space.l).id("\(at)\(tapped && step == .cant)").transition(.opacity)
                        .accessibilityFocused($focused, equals: step == .quilt)
                }
                .padding(.bottom, Space.m)
            }
            .scrollBounceBehavior(.basedOnSize).fades()
            // At the largest sizes the thing to tap may be further down.
            .task(id: at) { try? await Task.sleep(for: .seconds(0.4)); if type.isAccessibilitySize { withAnimation(.standard) { scroll.scrollTo(step == .keep ? keep : step == .cant ? cant ?? "" : step == .cooked ? "cooked" : "top", anchor: .center) } } }
            }
        }
        .onCanvas()
        .safeAreaInset(edge: .top, spacing: 0) { header.padding(.horizontal, Space.page).padding(.top, Space.s).background(Color.canvas) }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottom }
        .animation(reduceMotion ? .easeInOut(duration: 0.2) : .standard, value: at)
        .animation(.quick, value: tapped)
        .task(id: at) { try? await Task.sleep(for: .seconds(0.6)); focused = true }
    }

    /// As tall as on Today, less on a small phone so the buttons stay in sight.
    private func height(_ g: GeometryProxy) -> CGFloat { min(430, max(280, g.size.height + 66 + (step == .start ? 0 : -140) - 210)) }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Practice run").display(22).accessibilityAddTraits(.isHeader)
                HStack(spacing: 4) { ForEach(steps.indices, id: \.self) { i in Capsule().fill(i <= at ? Color.ink : .hairline).frame(width: 27, height: 5) } }
                    .accessibilityElement().accessibilityLabel("Step \(at + 1) of \(steps.count)")
            }
            Spacer()
            Button("Skip") { app.endTour() }.buttonStyle(.plain).font(.ui(.headline)).foregroundStyle(.inkSoft).frame(minWidth: 60, minHeight: 48, alignment: .trailing).contentShape(.rect).accessibilityIdentifier("tour-skip")
        }
    }

    private func isLit(_ p: DayPiece) -> Bool {
        switch step {
        case .keep: p.id == keep
        case .cant: p.id == cant
        case .cooked: tapped
        case .start: p.id == workout?.id
        case .quilt: false
        }
    }

    private var block: some View {
        Patchwork(items: pieces, key: day.key) { i, p, o in
            let lit = isLit(p), workout = p.commitment.workoutID.flatMap(app.store.workout), hero = i == 0 && workout != nil, aim = step == .keep && lit && !tapped, corner = step == .cant && lit && !tapped
            PieceFace(outline: o, cloth: p.cloth, sewn: Sewn(p.outcome), title: title(p), detail: app.detail(p, on: day, practice: true), hero: hero, figure: workout?.lead(app.store), cornered: corner,
                      start: hero && p.outcome == .pending ? ("Start", {}) : nil, touch: EmptyModifier())
                .compositingGroup().opacity(lit ? 1 : 0.32).allowsHitTesting(false).accessibilityHidden(true)
                .overlay {
                    if aim {
                        Button { tap(p.id, .kept(1)) } label: { o.inset(3.5).path.stroke(Color.ink, style: StrokeStyle(lineWidth: 3.5, lineJoin: .round)).contentShape(o.path) }
                            .buttonStyle(.plain).accessibilityLabel(spoken(p.commitment.title)).accessibilityFocused($focused).accessibilityIdentifier("tour-piece")
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if corner {
                        CornerButton(kind: .cant, name: p.commitment.title, lit: true) { tap(p.id, .honestMiss) }.padding(o.cornerInsets)
                            .accessibilityLabel(spoken("Can't: \(p.commitment.title)")).accessibilityFocused($focused).accessibilityIdentifier("tour-cant")
                    }
                }
        }
    }

    /// The same day as a list, for the largest text sizes.
    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(pieces) { p in
                let lit = isLit(p)
                HStack(spacing: Space.m) {
                    Swatch(cloth: p.cloth, sewn: Sewn(p.outcome), size: 44)
                    VStack(alignment: .leading) { Text(title(p)).display(18, .bold); Text(p.outcome.spoken).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                    Spacer(minLength: 0)
                    if step == .cant, lit, !tapped { CornerButton(kind: .cant, name: p.commitment.title, lit: true, height: 52) { tap(p.id, .honestMiss) }.accessibilityLabel(spoken("Can't: \(p.commitment.title)")).accessibilityFocused($focused).accessibilityIdentifier("tour-cant") }
                }
                .padding(.horizontal, Space.page).padding(.vertical, Space.m).opacity(lit ? 1 : 0.32)
                .overlay {
                    if step == .keep, lit, !tapped {
                        Button { tap(p.id, .kept(1)) } label: { Rectangle().inset(by: 2).stroke(Color.ink, lineWidth: 3.5).contentShape(.rect) }
                            .buttonStyle(.plain).accessibilityLabel(spoken(p.commitment.title)).accessibilityFocused($focused).accessibilityIdentifier("tour-piece")
                    }
                }
            }
        }
        .background(Color.surface)
    }

    private var open: Set<String> { Set(practice.open) }

    @ViewBuilder private var button: some View {
        if cooked.isEmpty {
            Button(action: cook) {
                CookedLabel(pieces: pieces, day: day, open: open)
                    .background(Color.surface, in: .corner(.button)).overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1.5).stroke(Color.ink, lineWidth: 3) }
            }
            .buttonStyle(.plain).accessibilityLabel(spoken("\(HonestDay.label). \(CookedLabel.count(open.count))")).accessibilityFocused($focused).accessibilityIdentifier("tour-cooked")
        } else {
            CookedRow(missed: cooked.count) { practice.uncook(); Haptics.soft() }
        }
    }

    /// The new person's quilt with this one day sewn in, just as they marked it.
    private var quilt: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
            ForEach(0..<28, id: \.self) { i in
                if i == 0 { SmallDay(pieces: pieces, day: day).background(Color.batting).frame(height: EmptyPatch.height) } else { EmptyPatch(at: i) }
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: Space.m) {
            if step == .quilt || (step == .cooked && tapped) { Button("Next", action: next).buttonStyle(.primary).padding(.horizontal, Space.page).accessibilityIdentifier("tour-next") }
            if step == .start {
                Button("Start my day") { Haptics.success(); app.endTour() }.buttonStyle(.primary).padding(.horizontal, Space.page)
                    .accessibilityLabel(spoken("Start my day")).accessibilityFocused($focused).accessibilityIdentifier("tour-done")
                TabBar(tab: .constant(.today), lit: .coach).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .padding(.bottom, step == .start ? 0 : Space.m).pinned()
    }

    // MARK: Moving on

    private func tap(_ id: String, _ o: Occurrence.Outcome) {
        guard !tapped else { return }
        tapped = true
        practice.mark(id, o)
        o == .honestMiss ? Haptics.soft() : Haptics.sew()
        let now = at
        Task {
            try? await Task.sleep(for: .seconds(o == .honestMiss ? 1.5 : 1))
            if at == now { next() }
        }
    }

    private func cook() {
        let ids = practice.open
        tapped = true
        practice.cooked = ids
        Haptics.soft()
        guard !reduceMotion else { return practice.missCooked(ids.count) }
        Task {
            for n in ids.indices { practice.missCooked(n + 1); try? await Task.sleep(for: .milliseconds(60)) }
        }
    }

    private func next() {
        guard at + 1 < steps.count else { return }
        at += 1
        tapped = false
        // The last step is their day as it starts.
        if step == .start { practice = PracticeDay(pieces) }
    }
}

/// The day they practise on. What they mark here is what's sewn into the practice quilt.
struct PracticeDay {
    private(set) var pieces: [DayPiece]
    /// What "the day's cooked" missed for them. Empty once it's undone.
    var cooked: [String] = []

    /// Every day starts open.
    init(_ pieces: [DayPiece]) { self.pieces = pieces.map { DayPiece(commitment: $0.commitment, outcome: .pending) } }

    var open: [String] { pieces.filter { $0.outcome == .pending }.map(\.id) }
    mutating func mark(_ id: String, _ o: Occurrence.Outcome) { set([id], o) }
    /// The first few of them, since they go one after the other. Does nothing once it's undone.
    mutating func missCooked(_ n: Int) { set(Array(cooked.prefix(n)), .honestMiss) }
    mutating func uncook() { set(cooked, .pending); cooked = [] }
    private mutating func set(_ ids: [String], _ o: Occurrence.Outcome) { pieces = pieces.map { ids.contains($0.id) ? DayPiece(commitment: $0.commitment, outcome: o) : $0 } }
}

/// People who had the app before the practice run get asked, once.
struct TourCard: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Today works a bit differently").display(20)
                Text("A one minute practice run. Nothing gets saved.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            HStack(spacing: Space.m) {
                Button("Show me") { app.startTour() }.buttonStyle(SolidButton(height: 50)).accessibilityIdentifier("tour-yes")
                Button("No thanks") { withAnimation(.standard) { app.endTour() } }.buttonStyle(QuietButton(height: 50)).accessibilityIdentifier("tour-no")
            }
        }
        .card()
    }
}
