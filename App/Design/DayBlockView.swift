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
    /// The part of a piece where text is safe from its slanted sides.
    /// Text insets with the left one measured where the words are, 16 pt in from a slanted edge.
    func insets(wordsAt band: ClosedRange<CGFloat>) -> EdgeInsets {
        var i = textInsets
        let edge = stride(from: band.lowerBound, through: band.upperBound, by: 4).compactMap { y -> CGFloat? in
            zip(points, points.dropFirst() + points.prefix(1)).compactMap { a, b in
                (a.y <= y) == (b.y <= y) ? nil : a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y)
            }.min()
        }.max()
        if let edge { i.leading = edge + 16 }
        return i
    }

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
            if type.isAccessibilitySize {
                VStack(spacing: 0) { ForEach(pieces) { DayRow(piece: $0, day: day, past: past) } }.background(Color.surface)
            } else {
                Patchwork(items: pieces, key: day.key) { i, p, o in DayPieceView(piece: p, outline: o, day: day, past: past, quiet: lapShown, lead: i == 0) }
                    .frame(height: height)
                    .background(past ? Color.batting : .clear)
                    .overlay { if lapShown { Rectangle().inset(by: 4).trim(from: 0, to: lap).stroke(Color.ink, style: Stroke.stitch(2.4)).allowsHitTesting(false).transition(.opacity) } }
            }
        }
        .onChange(of: settled) { _, done in if done, !past { celebrate() } }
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
    var workout: Workout? { piece.commitment.workoutID.flatMap(app.store.workout) }
    var running: Bool { app.store.activeSession != nil && app.store.activeSession?.workoutID == workout?.id }

    func tap() {
        if piece.outcome == .pending {
            if let workout { app.start(workout) } else { app.store.log(id, on: day, .kept); Haptics.sew() }
        } else if undoes { app.store.clearLog(id, on: day); Haptics.soft() }
    }
    /// A finished workout isn't undone by a stray tap.
    var undoes: Bool { if case .kept = piece.outcome { workout == nil } else { true } }
    var hint: String { piece.outcome == .pending ? (workout == nil ? "Marks it kept" : "Starts the workout") : undoes ? "Undoes it" : "" }

    @ViewBuilder var menu: some View {
        if let workout, piece.outcome == .pending {
            Button(running ? "Back to it" : "Start", systemImage: "play.fill") { app.start(workout) }
            ForEach((app.store.plan?.workouts ?? []).filter { $0.id != workout.id }) { w in Button("Do \(w.title) instead") { app.start(w) } }
            Divider()
        }
        LogMenu(commitment: piece.commitment, day: day)
    }
}

private struct DayPieceView: View {
    @Environment(AppModel.self) private var app
    let piece: DayPiece, outline: PieceOutline, day: Day, past: Bool, quiet: Bool
    /// The biggest piece.
    let lead: Bool

    private var sewn: Sewn { Sewn(piece.outcome) }
    /// While a kept piece is unpicked, its words stay light until the cloth under them has gone.
    @State private var fading: Color?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var ink: Color {
        switch sewn {
        case .kept: piece.cloth.ink
        case .partly: piece.cloth.ink
        case .blank: .white
        default: .ink
        }
    }

    var body: some View {
        let act = PieceActions(app: app, piece: piece, day: day), workout = act.workout, shape = outline.path
        let hero = lead && workout != nil && !past
        ClothPiece(outline: outline, cloth: piece.cloth, sewn: sewn, quiet: quiet) {
            if hero, !snug, let m = workout?.lead, sewn != .excused {
                FigureSilhouette(movement: m, color: sewn == .kept ? piece.cloth.ink.opacity(0.92) : piece.cloth.digit)
                    .frame(width: outline.bounds.width * 0.42, height: outline.bounds.height * 0.34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(outline.textInsets).padding(.trailing, Space.xl)
                    .padding(.top, sewn == .open ? 0 : Space.xl)
            }
            if hero, sewn == .open {
                // Only the button starts it; the rest of the piece takes a long press.
                words(workout, big: true, act).contentShape(shape).contextMenu { act.menu }
            } else if past, sewn == .blank {
                Menu { act.menu } label: { words(workout, big: false, act).contentShape(shape) }
            } else {
                words(workout, big: hero, act).contentShape(shape).gesture(ShortTap(action: act.tap)).contextMenu { act.menu }
            }
        }
        .onChange(of: sewn) { old, new in
            guard old == .kept, new == .open, !reduceMotion else { return fading = nil }
            fading = piece.cloth.ink
            Task { try? await Task.sleep(for: .seconds(0.22)); fading = nil }
        }
        .contentShape(.contextMenuPreview, shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(piece.commitment.title).accessibilityValue(app.said(piece, on: day))
        .accessibilityHint(act.hint).accessibilityAddTraits(.isButton).accessibilityAction { act.tap() }
        .accessibilityActions { LogMenu(commitment: piece.commitment, day: day) }
        .accessibilityIdentifier("piece-\(piece.commitment.id)")
    }

    /// On a crowded day even the workout's piece is small: just its name and the button then.
    private var snug: Bool { outline.bounds.height < 190 || outline.bounds.width < 170 }

    /// Roughly how far up (or down) the words reach.
    private func band(_ big: Bool) -> ClosedRange<CGFloat> {
        let b = outline.bounds, tall = min(b.height - 28, big ? 150 : 62)
        return sewn == .partly ? 14...max(15, 14 + tall) : max(0, b.height - 14 - tall)...max(1, b.height - 14)
    }

    private func words(_ workout: Workout?, big lead: Bool, _ act: PieceActions) -> some View {
        let big = lead && !snug, start = lead && sewn == .open
        return VStack(alignment: .leading, spacing: big ? 3 : 2) {
            if sewn == .kept {
                Image(systemName: "checkmark").font(.icon(big ? 20 : 15, .heavy)).frame(maxWidth: .infinity, alignment: .trailing)
            }
            // On a half-sewn piece the cloth is top left, so the words go there.
            if sewn != .partly { Spacer(minLength: 0) }
            Text(workout?.title ?? piece.commitment.title).display(big ? 32 : outline.bounds.height < 90 ? 16 : 19)
                .lineLimit(big ? 2 : start ? 1 : 3).minimumScaleFactor(0.65).multilineTextAlignment(.leading)
            if big || !start, let d = app.detail(piece, on: day) {
                Text(d).font(.ui(big ? .subheadline : .footnote)).opacity(0.9).lineLimit(big ? 2 : outline.bounds.height < 110 ? 1 : 2).minimumScaleFactor(0.8).multilineTextAlignment(.leading).monospacedDigit()
            }
            if sewn == .partly { Spacer(minLength: 0) }
            if start, let workout {
                Button(act.running ? "Back to it" : "Start") { app.start(workout) }.buttonStyle(.cloth(piece.cloth, height: big ? 48 : 44)).frame(maxWidth: 156).padding(.top, big ? Space.s : Space.hair)
                    .accessibilityIdentifier("start-workout")
            }
        }
        .foregroundStyle(fading ?? ink)
        .padding(outline.insets(wordsAt: band(big)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The words change at once; a button's own fade would show both sets on the new cloth.
        .transaction { $0.animation = nil; $0.disablesAnimations = true }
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

    var body: some View {
        let act = PieceActions(app: app, piece: piece, day: day)
        HStack(spacing: Space.m) {
            Button(action: act.tap) {
                HStack(spacing: Space.m) {
                    Swatch(cloth: piece.cloth, sewn: Sewn(piece.outcome), size: 44)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(act.workout?.title ?? piece.commitment.title).display(18, .bold)
                        Text(app.said(piece, on: day)).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint(act.hint)
            Menu { act.menu } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect) }.accessibilityLabel("More for \(piece.commitment.title)")
        }
        .foregroundStyle(.ink).padding(.horizontal, Space.page).padding(.vertical, Space.m)
    }
}

struct LogMenu: View {
    @Environment(AppModel.self) private var app
    let commitment: Commitment, day: Day

    var body: some View {
        Button("Kept", systemImage: "checkmark") { app.store.log(commitment.id, on: day, .kept); Haptics.sew() }
        Button("Partly", systemImage: "circle.lefthalf.filled") { app.store.log(commitment.id, on: day, .partial, fraction: 0.5); Haptics.sew() }
        Button("Missed", systemImage: "square.dashed") { app.store.log(commitment.id, on: day, .missed); Haptics.soft() }
        Button("Doesn't count today", systemImage: "xmark") { app.store.log(commitment.id, on: day, .excused); Haptics.soft() }
        if app.store.entry(commitment.id, on: day) != nil { Button("Clear", systemImage: "arrow.uturn.backward") { app.store.clearLog(commitment.id, on: day); Haptics.soft() } }
    }
}

extension Workout {
    /// The first main exercise we can show.
    var lead: Movement? {
        let main = blocks.filter { !["warmup", "cooldown"].contains($0.role.lowercased().filter(\.isLetter)) }
        return main.flatMap(\.exercises).lazy.compactMap(\.demo).first
    }
    var setCount: Int { blocks.reduce(0) { $0 + $1.exercises.reduce(0) { $0 + $1.sets.count } } }
    /// "52 min, 13 sets"
    var shape: String { [minutes.map { "\($0) min" }, "\(setCount) set\(setCount == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: ", ") }
}

extension AppModel {
    /// The line under a piece's name: progress while it's open, what happened once it isn't.
    /// State and detail in words, without saying the same thing twice.
    func said(_ p: DayPiece, on day: Day) -> String {
        guard let d = detail(p, on: day), d != p.outcome.spoken else { return p.outcome.spoken }
        return "\(p.outcome.spoken), \(d)"
    }

    func detail(_ p: DayPiece, on day: Day) -> String? {
        let c = p.commitment, entry = store.entry(c.id, on: day)
        switch p.outcome {
        case .honestMiss: return "Missed"
        case .excused: return "Doesn't count"
        case .unlogged: return "Not logged"
        case .kept(let f):
            if f < 1 { return "Partly" }
            if c.isWorkout, let s = store.sessions.last(where: { $0.day == day && !$0.isActive && $0.doneCount > 0 }) {
                return "\(max(1, Int((s.endedAt ?? s.startedAt).timeIntervalSince(s.startedAt) / 60))) min, \(s.doneCount) of \(s.totalCount) sets"
            }
            let noted = entry?.source == "auto" ? entry?.note.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) } : nil
            // A number only when it really meets the promise; their word for it is enough otherwise.
            guard let check = c.check, let v = noted ?? measured(check, on: day), v >= check.min ?? 0, v <= check.max ?? .infinity else { return "Kept" }
            return amount(v.rounded(), check.metric)
        case .pending:
            if let w = c.workoutID.flatMap(store.workout) { return w.shape }
            guard let check = c.check, let goal = check.min ?? check.max else { return c.detail }
            return measured(check, on: day).map { "\(Fmt.number($0.rounded())) of \(amount(goal, check.metric))" } ?? c.detail
        }
    }

    private func measured(_ check: AutoCheck, on day: Day) -> Double? {
        check.source == "food" ? (store.foods(on: day).isEmpty ? nil : store.nutrients(on: day)[check.metric] ?? 0) : store.readings[check.metric]?[day]
    }

    private func amount(_ v: Double, _ metric: String?) -> String {
        if metric == "sleep_hours" { let m = Int((v * 60).rounded()); return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min" }
        return "\(Fmt.number(v)) \(metric.map(unit) ?? "")".trimmingCharacters(in: .whitespaces)
    }

    /// "protein_g" → "g"
    func unit(_ metric: String) -> String {
        if let t = store.plan?.nutrition?.targets.first(where: { $0.key == metric }) { return t.unit }
        return switch metric {
        case "steps": "steps"
        case "sleep_hours": "hours"
        case "kcal", "active_kcal": "kcal"
        default: metric.hasSuffix("_g") ? "g" : metric.hasSuffix("_minutes") ? "min" : metric.hasSuffix("_ml") ? "ml" : ""
        }
    }
}
