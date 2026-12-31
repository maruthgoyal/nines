import SwiftUI

/// Lays pieces out as one patchwork block. Each is given its own outline, in its own space.
struct Patchwork<Item: Identifiable, Piece: View>: View {
    let items: [Item], key: String
    @ViewBuilder var piece: (Int, Item, PieceOutline) -> Piece

    var body: some View {
        GeometryReader { g in
            let shapes = DayBlock.pieces(items.count, key: key)
            ZStack(alignment: .topLeading) {
                ForEach(Array(zip(items, shapes).enumerated()), id: \.element.0.id) { i, x in
                    let o = x.1.scaled(to: g.size), b = o.bounds
                    piece(i, x.0, o.moved(x: -b.minX, y: -b.minY)).frame(width: b.width, height: b.height).offset(x: b.minX, y: b.minY)
                }
            }
        }
    }
}

extension PieceOutline {
    /// Text insets with the left one measured where the words are, 16 pt in from a slanted edge.
    func insets(wordsAt band: ClosedRange<CGFloat>) -> EdgeInsets {
        var i = textInsets
        // Past the outer corners the top or bottom edge is the first one met, and that can be halfway across the piece.
        let top = max(band.lowerBound, i.top), bottom = max(top, min(band.upperBound, bounds.height - i.bottom))
        let edge = stride(from: top, through: bottom, by: 4).compactMap { y -> CGFloat? in
            zip(points, points.dropFirst() + points.prefix(1)).compactMap { a, b in
                (a.y <= y) == (b.y <= y) ? nil : a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y)
            }.min()
        }.max()
        if let edge { i.leading = edge + 16 }
        return i
    }

    /// The part of a piece where text is safe from its slanted sides.
    var textInsets: EdgeInsets {
        let b = bounds
        func edge(_ pick: (CGPoint) -> CGFloat, _ mid: CGFloat, _ low: Bool) -> CGFloat {
            low ? points.map(pick).filter { $0 < mid }.max() ?? 0 : points.map(pick).filter { $0 > mid }.min() ?? 2 * mid
        }
        // Corners in the middle of a long side don't move it far; outer corners decide.
        let w = b.width, h = b.height
        let left = edge(\.x, w * 0.2, true), right = edge(\.x, w * 0.8, false), top = edge(\.y, h * 0.2, true), bottom = edge(\.y, h * 0.8, false)
        return EdgeInsets(top: top + 14, leading: left + 17, bottom: h - bottom + 14, trailing: w - right + 13)
    }
}

/// A day you can sew: tap a piece to keep it, tap again to undo, hold for the rest.
struct DayBlockView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let day: Day
    var height: CGFloat = 430
    /// A day that's over: gaps show the batting, and a tap asks which it was.
    var past = false
    @State private var lap: CGFloat = 0
    @State private var lapShown = false

    var body: some View {
        let pieces = app.store.pieces(on: day), settled = !pieces.isEmpty && pieces.allSatisfy { $0.outcome != .pending }
        Group {
            // Ten or more pieces are too small to read, let alone tap.
            if type.isAccessibilitySize || (pieces.count > 9 && !past) {
                VStack(spacing: 0) { ForEach(pieces) { DayRow(piece: $0, day: day, past: past) } }.background(Color.surface)
            } else {
                Patchwork(items: pieces, key: day.key) { i, p, o in DayPieceView(piece: p, outline: o, day: day, past: past, quiet: lapShown, lead: i == 0) }
                    .frame(height: height)
                    .background(past ? Color.batting : .clear)
                    .overlay { if lapShown { Rectangle().inset(by: 4).trim(from: 0, to: lap).stroke(Color.ink, style: Stroke.stitch(2.4)).allowsHitTesting(false).transition(.opacity) } }
            }
        }
        .onChange(of: settled) { _, done in if done, !past, endsWell(pieces) { celebrate() } }
    }

    /// A lap of stitches is for something kept, not for calling the last one off.
    private func endsWell(_ pieces: [DayPiece]) -> Bool {
        let last = pieces.compactMap { app.store.entry($0.id, on: day) }.max { $0.loggedAt < $1.loggedAt }
        return (last?.credit ?? 0) > 0
    }

    private func celebrate() {
        Task {
            try? await Task.sleep(for: .seconds(0.7))
            Haptics.success()
            guard !reduceMotion else { return }
            lap = 0
            withAnimation(.quick) { lapShown = true }
            withAnimation(.easeInOut(duration: 0.8)) { lap = 1 }
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.standard) { lapShown = false }
        }
    }
}

/// What tapping, holding and VoiceOver do with a piece, whatever shape it's in.
@MainActor
private struct PieceActions {
    let app: AppModel, piece: DayPiece, day: Day
    private var id: String { piece.commitment.id }
    var workout: Workout? { app.store.workout(for: piece.commitment, on: day) }
    var running: Bool { app.store.isRunning(piece.commitment) }
    private var entry: LogEntry? { app.store.entry(id, on: day) }

    /// The small button in a piece's corner. One the phone measured itself has none: its next reading would undo the Undo.
    var corner: CornerButton.Kind? {
        guard day == .today else { return nil }
        if piece.outcome == .pending { return running ? nil : .cant }
        return entry?.status == .missed && entry?.source != "auto" ? .undo : nil
    }
    func press() { corner == .undo ? app.takeBack(id, on: day) : app.miss(id, on: day) }

    func tap() {
        if piece.outcome == .pending {
            if let workout { app.start(workout) } else { app.store.log(id, on: day, .kept); Haptics.sew() }
        } else if undoes { app.takeBack(id, on: day) }
        else { app.quiltDay = day; app.tab = .progress }
    }
    /// A finished workout isn't undone by a stray tap, which shows its day on the quilt instead.
    var undoes: Bool { if case .kept = piece.outcome { workout == nil } else { true } }
    var hint: String { piece.outcome == .pending ? (workout == nil ? "Marks it kept" : "Starts the workout") : undoes ? "Undoes it" : "Shows the day" }

    @ViewBuilder var menu: some View {
        if let workout, piece.outcome == .pending {
            Button(running ? "Back to it" : "Start", systemImage: "play.fill") { app.start(workout) }
            ForEach((app.store.plan?.workouts ?? []).filter { $0.id != workout.id }) { w in Button("Do \(w.title.label()) instead", systemImage: "arrow.left.arrow.right") { app.start(w) } }
            Divider()
        }
        LogMenu(commitment: piece.commitment, day: day)
    }
}

/// "Can't" on an open piece, "Undo" on a missed one. One tap either way.
struct CornerButton: View {
    enum Kind { case cant, undo }
    let kind: Kind, name: String
    /// Pointed out in the practice run.
    var lit = false
    var height: CGFloat = 36
    let run: () -> Void
    /// Taps iOS hands to this button that landed beside it: it reaches about 14 pt around small buttons,
    /// and on a small piece that's the middle, where a tap means "did it".
    var beside: (() -> Void)?
    @Environment(\.colorScheme) private var scheme
    @State private var size = CGSize.zero

    var body: some View {
        let row = height > 40
        Group {
            if let beside {
                label(row).onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    // Not a ShortTap: near a control of SwiftUI's own, such as the number above, that loses its top few points.
                    .gesture(SpatialTapGesture().onEnded { t in CGRect(origin: .zero, size: size).insetBy(dx: -4, dy: -2).contains(t.location) ? run() : beside() })
                    .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton).accessibilityAction { run() }
            } else { Button(action: run) { label(row) }.buttonStyle(.plain) }
        }
        .dynamicTypeSize(row ? ...DynamicTypeSize.accessibility5 : ...DynamicTypeSize.xLarge)
        .accessibilityLabel(kind == .cant ? "Can't: \(name)" : "Undo: \(name)")
    }

    private func label(_ row: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Corner.button.rawValue)
        return
            Text(kind == .cant ? "Can't" : "Undo").display(row ? 18 : 15.5, .bold).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(.ink)
                .padding(.horizontal, row ? Space.m : 4).frame(minWidth: 60, maxWidth: row ? nil : 60, minHeight: height, maxHeight: row ? nil : height)
                .background {
                    if lit { shape.fill(Color.surface).overlay { shape.inset(by: 1.5).stroke(Color.ink, lineWidth: 3) } }
                    else if kind == .undo { shape.fill(scheme == .dark ? Hue(0x7D6975, 0x7D6975).color : Color.raised) }
                    else { shape.inset(by: 0.85).stroke(Color.ink, style: Stroke.miss(1.7)) }
                }
                // The extra room to tap is towards the corner, away from the middle of a small piece, where a tap means "did it".
                .padding(.top, row ? 0 : 12).contentShape(.rect)
    }
}

extension PieceOutline {
    /// Puts something 12 pt in from a piece's top right corner, allowing for the 12 pt of tap area above the button.
    var cornerInsets: EdgeInsets { let i = textInsets; return EdgeInsets(top: max(0, i.top - 14), leading: 0, bottom: 0, trailing: i.trailing - 1) }
}

/// How a promise looks as a piece: its words, its figure, its Start. What touching it does is up to whoever shows it.
struct PieceFace<Touch: ViewModifier>: View {
    let outline: PieceOutline, cloth: Cloth, sewn: Sewn, title: String
    var detail: String?
    /// The workout's piece when it's the biggest.
    var hero = false
    var figure: Movement?
    var quiet = false
    /// There's a button in the corner, so the words stay under it, as they do under the X.
    var cornered = false
    var start: (label: String, run: () -> Void)?
    var touch: Touch

    /// How much of the piece the words and the button take.
    @State private var tall: CGFloat = 0
    /// While a kept piece is unpicked, its words stay light until the cloth under them has gone.
    @State private var fading: Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ink: Color {
        switch sewn {
        case .kept: cloth.ink
        case .blank: .white
        default: .ink
        }
    }

    var body: some View {
        ClothPiece(outline: outline, cloth: cloth, sewn: sewn, quiet: quiet) {
            // Cut in half along with the cloth, it's only a sliver.
            if hero, !snug, let figure, sewn == .kept || sewn == .open {
                // Left of the corner button and above the name.
                // Its feet stay 8 points above the name, however many lines that takes.
                let side = min(110, outline.bounds.height * 0.4, outline.bounds.height - (tall > 0 ? tall + outline.insets(wordsAt: band(true)).bottom + 38 : start == nil ? 110 : 170))
                if side >= 48 {
                    FigureSilhouette(movement: figure, color: sewn == .kept ? cloth.ink.opacity(0.92) : cloth.digit)
                        .frame(width: side, height: side).position(x: outline.bounds.width * 0.55 - 12, y: 30 + side / 2)
                }
            }
            Group {
                if sewn == .partly {
                    // Long names run past the cloth, so each half has words in its own color.
                    words(.ink).overlay { words(cloth.ink).mask { Half() }.accessibilityHidden(true).allowsHitTesting(false) }
                } else { words(fading ?? ink) }
            }
            .modifier(touch)
        }
        .onChange(of: sewn) { old, new in
            guard old == .kept, new == .open, !reduceMotion else { return fading = nil }
            fading = cloth.ink
            Task { try? await Task.sleep(for: .seconds(0.22)); fading = nil }
        }
    }

    /// On a crowded day even the workout's piece is small: just its name and the button then.
    private var snug: Bool { outline.bounds.height < 190 || outline.bounds.width < 170 }

    /// Roughly how far up (or down) the words reach.
    private func band(_ big: Bool) -> ClosedRange<CGFloat> {
        let b = outline.bounds, tall = min(b.height - 28, big ? 150 : 62)
        return sewn == .partly ? 14...max(15, 14 + tall) : max(0, b.height - 14 - tall)...max(1, b.height - 14)
    }

    /// What's left under the corner button.
    private var room: CGFloat { max(24, outline.bounds.height - outline.cornerInsets.top - 50 - outline.textInsets.bottom) }

    private func name(_ big: Bool, _ lines: Int, _ more: Int) -> some View {
        VStack(alignment: .leading, spacing: big ? 3 : 2) {
            Name(title).display(big ? 32 : outline.bounds.height < 90 ? 16 : 19).lineLimit(lines).minimumScaleFactor(0.65).multilineTextAlignment(.leading)
            // Left out when it wouldn't fit whole. The promise's own page has all of it.
            if more > 0, let detail, big || CGFloat(detail.count) * 8 <= (outline.bounds.width - 40) * CGFloat(more) {
                Text(detail.tied).font(.ui(big ? .subheadline : .footnote)).opacity(0.9).lineLimit(more).minimumScaleFactor(0.8).multilineTextAlignment(.leading)
            }
        }
    }

    private func words(_ ink: Color) -> some View {
        let big = hero && !snug
        return VStack(alignment: .leading, spacing: big ? 3 : 2) {
            if sewn == .kept {
                Image(systemName: "checkmark").font(.icon(big ? 20 : 15, .heavy)).frame(maxWidth: .infinity, alignment: .trailing)
            }
            // On a half-sewn piece the cloth is top left, so the words go there.
            if sewn != .partly { Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: big ? 3 : 2) {
            if cornered || sewn == .excused, start == nil {
                ViewThatFits(in: .vertical) { name(big, 3, 2); name(big, 3, 0); name(big, 2, 0) }.frame(maxHeight: room, alignment: .bottomLeading)
            } else { name(big, big ? 2 : start != nil ? 1 : 3, big ? 2 : start != nil ? 0 : outline.bounds.height < 110 ? 1 : 2) }
            if let start {
                Button(start.label, action: start.run).buttonStyle(.cloth(cloth, height: big ? 48 : 44)).frame(maxWidth: 156).padding(.top, big ? Space.s : Space.hair)
                    .accessibilityIdentifier("start-workout")
            }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            if sewn == .partly { Spacer(minLength: 0) }
        }
        .foregroundStyle(ink)
        .padding(outline.insets(wordsAt: band(big)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The words change at once; a button's own fade would show both sets on the new cloth.
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
    }
}

private struct DayPieceView: View {
    @Environment(AppModel.self) private var app
    let piece: DayPiece, outline: PieceOutline, day: Day, past: Bool, quiet: Bool
    /// The biggest piece.
    let lead: Bool

    var body: some View {
        let act = PieceActions(app: app, piece: piece, day: day), workout = act.workout, sewn = Sewn(piece.outcome)
        let hero = lead && workout != nil && !past, starts = hero && sewn == .open
        PieceFace(outline: outline, cloth: piece.cloth, sewn: sewn, title: (workout?.title ?? piece.commitment.title).label(), detail: app.detail(piece, on: day), hero: hero, figure: workout?.lead(app.store), quiet: quiet, cornered: act.corner != nil,
                  start: starts ? (act.running ? "Back to it" : "Start", { app.start(workout!) }) : nil,
                  touch: Touch(act: act, shape: outline.path, starts: starts, asks: past && sewn == .blank))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(piece.commitment.title.label()).accessibilityValue(app.said(piece, on: day))
            .accessibilityHint(act.hint).accessibilityAddTraits(.isButton).accessibilityAction { act.tap() }
            .accessibilityActions { LogMenu(commitment: piece.commitment, day: day) }
            .accessibilityIdentifier("piece-\(piece.commitment.id)")
            .overlay(alignment: .topTrailing) {
                if let kind = act.corner {
                    CornerButton(kind: kind, name: piece.commitment.title, run: act.press, beside: starts ? {} : act.tap).padding(outline.cornerInsets).accessibilityIdentifier("cant-\(piece.commitment.id)")
                }
            }
    }

    private struct Touch: ViewModifier {
        let act: PieceActions, shape: Path, starts: Bool, asks: Bool
        func body(content: Content) -> some View {
            // Only the button starts a workout; the rest of its piece takes a long press.
            if starts { content.contentShape(shape).holdMenu(shape) { act.menu } }
            else if asks { SolidMenu { act.menu } label: { content.contentShape(shape) } }
            else { content.contentShape(shape).gesture(ShortTap(action: act.tap)).holdMenu(shape) { act.menu } }
        }
    }
}

/// A tap that a long press can't turn into. When the app is busy, a press can come and go before the menu opens,
/// and a button would then mark the piece. This goes by when the finger touched and left, not by when the app noticed.
private struct ShortTap: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> Recognizer { Recognizer() }
    func handleUIGestureRecognizerAction(_ recognizer: Recognizer, context: Context) { if recognizer.state == .ended { action() } }

    final class Recognizer: UITapGestureRecognizer {
        static let longest: TimeInterval = 0.5
        private var down: TimeInterval?

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            if down == nil { down = touches.first?.timestamp }
            super.touchesBegan(touches, with: event)
        }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            if let down, let up = touches.first?.timestamp, up - down >= Self.longest { state = .failed }
            super.touchesEnded(touches, with: event)
        }
        override func reset() { super.reset(); down = nil }
    }
}

/// The same piece as a row, for the largest text sizes.
private struct DayRow: View {
    @Environment(AppModel.self) private var app
    let piece: DayPiece, day: Day, past: Bool
    @Environment(\.dynamicTypeSize) private var type
    @State private var size = CGSize.zero

    var body: some View {
        let act = PieceActions(app: app, piece: piece, day: day)
        // At the largest sizes the button goes under the words, or they'd break one to a line.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.m))
        layout {
            Button(action: act.tap) {
                Patched {
                    Swatch(cloth: piece.cloth, sewn: Sewn(piece.outcome), size: 44)
                } words: {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Name(act.workout?.title ?? piece.commitment.title).display(18, .bold)
                        Text(app.said(piece, on: day, apart: true).tied).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(act.hint).accessibilityIdentifier("piece-\(piece.commitment.id)")
            if type.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.m) { buttons(act) }
                    VStack(alignment: .leading, spacing: Space.s) { buttons(act) }
                }
            } else { corner(act) }
        }
        .foregroundStyle(.ink).padding(.horizontal, Space.page).padding(.vertical, Space.m)
        .holdMenu(Path(CGRect(origin: .zero, size: size))) { act.menu }.onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }

    @ViewBuilder private func buttons(_ act: PieceActions) -> some View {
        if let workout = act.workout, day == .today, piece.outcome == .pending {
            Button { app.start(workout) } label: { Text(act.running ? "Back to it" : "Start").fixedSize().padding(.horizontal, Space.s) }
                .buttonStyle(.cloth(piece.cloth, height: 52)).fixedSize(horizontal: true, vertical: false).accessibilityIdentifier("start-workout")
        }
        corner(act)
    }
    @ViewBuilder private func corner(_ act: PieceActions) -> some View {
        if let kind = act.corner { CornerButton(kind: kind, name: piece.commitment.title, height: 52, run: act.press).fixedSize().accessibilityIdentifier("cant-\(piece.commitment.id)") }
        // Under the words the dots start where the words do.
        else { SolidMenu { act.menu } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44, alignment: type.isAccessibilitySize ? .leading : .center).contentShape(.rect) }.accessibilityLabel("More for \(piece.commitment.title)") }
    }
}

struct LogMenu: View {
    @Environment(AppModel.self) private var app
    let commitment: Commitment, day: Day

    var body: some View {
        Button("Did it", systemImage: "checkmark") { app.store.log(commitment.id, on: day, .kept); Haptics.sew() }
        Button("Did some of it", systemImage: "circle.lefthalf.filled") { app.store.log(commitment.id, on: day, .partial, fraction: 0.5); Haptics.sew() }
        Button(day < .today ? "Missed it" : "Miss it", systemImage: "square.dashed") { app.miss(commitment.id, on: day) }
        Button("Doesn't count today", systemImage: "xmark") { app.store.log(commitment.id, on: day, .excused); Haptics.soft() }
        if app.store.entry(commitment.id, on: day) != nil { Button("Clear", systemImage: "arrow.uturn.backward") { app.takeBack(commitment.id, on: day) } }
    }
}

extension Workout {
    /// The first main exercise we can show.
    @MainActor func lead(_ store: Store) -> Movement? {
        let main = blocks.filter { !["warmup", "cooldown"].contains($0.role.lowercased().filter(\.isLetter)) }
        return main.flatMap(\.exercises).lazy.compactMap { store.demo($0) }.first
    }
    var setCount: Int { blocks.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } } }
    /// "52 min, 13 sets"
    var shape: String { [minutes.map(Fmt.minutes), "\(setCount) set\(setCount == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: ", ") }
}

extension AppModel {
    /// The line under a piece's name: progress while it's open, what happened once it isn't.
    /// State and detail in words, without saying the same thing twice.
    func said(_ p: DayPiece, on day: Day, apart: Bool = false) -> String {
        guard let d = detail(p, on: day), p.outcome != .excused || d == p.outcome.spoken else { return detail(p, on: day) ?? p.outcome.spoken }
        guard !p.outcome.spoken.localizedCaseInsensitiveContains(d) else { return p.outcome.spoken }
        // What's still open is in the coach's own words, which start with a capital.
        return p.outcome.spoken + (apart && p.outcome == .pending ? "\n" : ", ") + d
    }

    /// The practice run asks about a copy, so what's really logged doesn't come into it.
    func detail(_ p: DayPiece, on day: Day, practice: Bool = false) -> String? {
        let c = p.commitment, entry = practice ? nil : store.entry(c.id, on: day)
        if practice, p.outcome == .kept(1) { return "Kept" }
        switch p.outcome {
        case .honestMiss: return "Missed"
        case .excused: return entry?.status == .missed ? "Not today" : "Doesn't count"
        case .unlogged: return "Not logged"
        case .kept(let f):
            if f < 1 { return "Partly" }
            if c.isWorkout, let s = store.sessions.last(where: { $0.day == day && !$0.isActive && $0.doneCount > 0 }) {
                return "\(max(1, Int((s.stoppedAt ?? s.startedAt).timeIntervalSince(s.startedAt) / 60))) min, \(s.doneCount) of \(s.totalCount) sets"
            }
            let noted = entry?.source == "auto" ? entry?.note.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) } : nil
            // A number only when it really meets the promise; their word for it is enough otherwise.
            guard let check = c.check, let v = noted ?? measured(check, on: day), v >= check.min ?? 0, v <= check.max ?? .infinity else { return "Kept" }
            return amount(v.rounded(), check.metric)
        case .pending:
            if let s = store.plan?.planned(c.id, on: day), s.workoutID == nil, let o = s.outline { return o }
            if let w = store.workout(for: c, on: day) { return w.shape }
            guard let check = c.check, let goal = check.min ?? check.max else { return c.detail?.glance(Limit.line) }
            return measured(check, on: day).map { "\(Fmt.number($0.rounded())) of \(amount(goal, check.metric))" } ?? c.detail
        }
    }

    private func measured(_ check: AutoCheck, on day: Day) -> Double? {
        check.source == "food" ? (store.foods(on: day).isEmpty ? nil : store.nutrients(on: day)[check.metric] ?? 0) : store.readings[check.metric]?[day]
    }

    private func amount(_ v: Double, _ metric: String?) -> String { store.amount(v, metric) }
    func unit(_ metric: String) -> String { store.unit(metric) }
}
