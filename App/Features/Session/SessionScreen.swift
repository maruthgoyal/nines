import Combine
import SwiftUI

/// One thing at a time: this exercise, this set, done or missed.
struct SessionScreen: View {
    @Environment(AppModel.self) private var app
    @State private var showList = false
    @State private var finished: Session?
    @State private var confirmEnd = false
    /// What was asked for in the list. It waits until the list is gone.
    @State private var afterList: (() -> Void)?
    /// The set they already did before opening this.
    @State private var late: String?
    /// The finished set whose numbers they're changing.
    @State private var fixing: String?
    @State private var felt: Asking?
    private struct Asking: Identifiable { var id: String { setID ?? "" }; let setID: String?, cloth: Cloth }

    var body: some View {
        @Bindable var app = app
        ZStack {
            Color.canvas.ignoresSafeArea()
            if let f = finished { SessionSummary(session: f) { app.showSession = false } }
            else if let s = app.store.activeSession { live(s) }
            else { Color.clear.onAppear { end() } }
        }
        .foregroundStyle(Color.ink)
        .animation(.standard, value: finished?.id)
        .sheet(item: $app.sheet) { SheetContent(sheet: $0) }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; app.handsFree.cover(app.sheet != nil) }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; app.handsFree.cover(true) }
        // The bar can't be seen from a chat or the camera, which may want the microphone too.
        .onChange(of: app.sheet != nil) { _, up in app.handsFree.cover(up) }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in app.tick() }
    }

    /// The coach can finish or discard the session too, so check history before closing.
    private func end() {
        if let last = app.store.sessions.last, let at = last.endedAt, at.timeIntervalSinceNow > -10 { finished = last } else { app.showSession = false }
    }

    @ViewBuilder private func live(_ s: Session) -> some View {
        Group {
            if let id = late, let step = s.step(id), step.set.status == .pending { HowFarView(session: s, step: step, isLate: true) { late = nil } }
            else if let id = fixing ?? s.howFar, let step = s.step(id), step.set.status == .done { HowFarView(session: s, step: step) { fixing = nil }.id(id) }
            else if s.current == nil { AllDone(session: s, minimise: minimise, finish: finish) { menu(s) } }
            else if let t = s.timer, t.kind == .rest { RestView(session: s, timer: t, minimise: minimise, change: { fixing = t.setID }) { menu(s) }.id(t.setID) }
            else if let t = s.timer, t.kind == .count, let step = s.step(t.setID) { CountUpView(session: s, step: step, timer: t, minimise: minimise) { showList = true } }
            else if let t = s.timer, let step = s.step(t.setID) { HoldView(session: s, step: step, timer: t, minimise: minimise) { showList = true } }
            else if let step = s.current { StepView(session: s, step: step, minimise: minimise, already: { late = step.id }, showAll: { showList = true }).id(step.exercise.slot ?? step.exercise.id) }
        }
        // Past this size the numbers and buttons no longer fit on a screen together.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .transition(.opacity)
        .animation(.quick, value: s.timer?.kind).animation(.standard, value: s.current.map { $0.exercise.slot ?? $0.exercise.id })
        .animation(.standard, value: s.howFar).animation(.standard, value: late).animation(.standard, value: fixing)
        .sheet(item: $felt) { FeltSheet(setID: $0.setID, cloth: $0.cloth) }
        .sheet(isPresented: $showList) { let next = afterList; afterList = nil; next?() } content: { SessionList(end: { afterList = { confirmEnd = true }; showList = false }, felt: { afterList = { askFelt(s) }; showList = false }) }
        .question("End this workout?", isPresented: $confirmEnd, message: s.totalCount == 1 && s.doneCount == 1 ? "All done." : "\(s.doneCount) of \(s.totalCount) sets done.", stay: "Keep going",
                  answers: [Answer("Finish and log it") { finish() }, Answer("Discard it", .erases) { app.store.discardSession(); app.showSession = false }])
    }

    private func minimise() { app.showSession = false }

    private func menu(_ s: Session) -> some View {
        SolidMenu {
            Button("All exercises", systemImage: "list.bullet") { showList = true }
            if s.steps.contains(where: { $0.set.finishedAt != nil }) { Button("Undo last set", systemImage: "arrow.uturn.backward") { try? app.store.updateSession { $0.undo() }; Haptics.soft() } }
            Button("Say how it felt", systemImage: "text.bubble") { askFelt(s) }
            Button("Form check", systemImage: "video") { app.sheet = .formCheck(exercise: s.current?.exercise.name) }
            Button("End workout", systemImage: "flag.checkered") { confirmEnd = true }
        } label: { Image(systemName: "ellipsis").font(.icon(20, .bold)).frame(width: 48, height: 48, alignment: .trailing).contentShape(.rect) }
            .foregroundStyle(.ink).accessibilityLabel("More")
    }

    /// About the set they just did, or the one they're on.
    private func askFelt(_ s: Session) {
        let last = s.steps.filter { $0.set.status == .done }.max { ($0.set.finishedAt ?? .distantPast) < ($1.set.finishedAt ?? .distantPast) }
        let step = s.current == nil ? nil : last ?? s.current
        Task { try? await Task.sleep(for: .seconds(0.1)); felt = .init(setID: step?.id, cloth: step.flatMap { s.cloths[$0.exercise.id] } ?? .teal) }
    }

    private func finish() {
        guard let s = try? app.store.finishSession() else { return }
        Haptics.success()
        finished = s
    }
}

// MARK: - Shared pieces

struct Minimise: View {
    var ink = Color.ink, name = "Minimise"
    let run: () -> Void
    var body: some View {
        Button(action: run) { Image(systemName: "chevron.down").font(.icon(20, .bold)).frame(width: 48, height: 48, alignment: .leading).contentShape(.rect) }
            .buttonStyle(.plain).foregroundStyle(ink).accessibilityLabel(name)
    }
}

/// The top of every screen with a chevron that puts it away: right under the status bar, on the page's own margins,
/// with what's in the other corner on the same line.
struct TopRow<Middle: View, Corner: View>: View {
    var ink = Color.ink, name = "Minimise"
    let minimise: () -> Void
    @ViewBuilder var middle: Middle
    @ViewBuilder var corner: Corner
    static var height: CGFloat { 60 }
    var body: some View {
        HStack(spacing: 0) { Minimise(ink: ink, name: name, run: minimise); Spacer(minLength: 0); middle; Spacer(minLength: 0); corner }.frame(height: Self.height).padding(.horizontal, Space.page)
    }
}
extension TopRow where Middle == EmptyView {
    init(ink: Color = .ink, name: String = "Minimise", minimise: @escaping () -> Void, @ViewBuilder corner: () -> Corner) { self.ink = ink; self.name = name; self.minimise = minimise; middle = EmptyView(); self.corner = corner() }
}

/// How the block is coming along. Opens every set.
struct CabinTile: View {
    let session: Session
    /// The cloth it lies on.
    var on: Cloth?
    let open: () -> Void
    var body: some View {
        Button(action: open) {
            SmallCabin(cabin: session.cabin, on: on).frame(width: 52, height: 52).padding(Space.xs).background(Color.surface, in: .corner(.button))
        }
        .buttonStyle(.plain).accessibilityLabel("All exercises").accessibilityValue(session.spoken).accessibilityIdentifier("all-exercises")
    }
}

extension Session {
    var spoken: String {
        // One run or ride isn't "1 of 1 sets".
        if totalCount == 1, doneCount == 1 { return "all done" }
        return "\(doneCount) of \(totalCount) sets done" + (missedCount > 0 ? ", \(missedCount) missed" : "")
    }
    /// The same, for what's sewn into the block.
    var pieces: String { totalCount == 1 && doneCount == 1 ? "One piece" : "\(doneCount) of \(totalCount) pieces" }
    /// By the clock, or by what they logged when that's more: a run marked afterwards took longer than marking it.
    var minutes: Int { max(1, Int((stoppedAt ?? .now).timeIntervalSince(startedAt) / 60), steps.reduce(0) { $0 + ($1.set.status == .done ? $1.set.actualSeconds ?? 0 : 0) } / 60) }
    /// "26 km in 41:25", when that's all there was to do.
    var distance: String? {
        guard totalCount == 1, doneCount == 1, let s = steps.first?.set, let m = s.actualMeters, let t = s.actualSeconds, t > 0 else { return nil }
        return "\(Fmt.distance(m, s.distanceUnit)) in \(Fmt.clock(t))".tied
    }
}

extension Session {
    /// Whoever does the only exercise there is, for a block of one piece.
    @MainActor func figure(_ store: Store) -> Movement? { totalCount == 1 ? steps.first.flatMap { store.demo($0.exercise) } : nil }
}

extension Session.Step {
    /// "Set 3 of 4, each side, aim for 8 to 10. Knees out, chest tall."
    /// The place alone is a label, so it takes no full stop.
    var line: String { hint.map { [place, $0].filter { !$0.isEmpty }.joined(separator: " ") } ?? (place.hasSuffix(".") ? String(place.dropLast()) : place) }
    /// A note from before there were limits is all there under All exercises.
    var hint: String? { (exercise.when ?? exercise.cue ?? block.note).map { $0.glance(Limit.line) ?? "There's a note in your exercises" }.map { $0 + ($0.last?.isPunctuation == true ? "" : ".") } }
    var place: String {
        let place = [exercise.sets.count == 1 ? nil : "Set \(number) of \(exercise.sets.count)", self.set.side?.glance(Limit.name), self.set.reps == nil && !self.set.isOpenEnded ? nil : self.set.label?.glance(Limit.name), self.set.aim, self.set.rpe.map { "RPE \(Fmt.number($0))" }].compactMap { $0 }.joined(separator: ", ")
        return place.isEmpty ? "" : place.capitalizedFirst + "."
    }
}

/// Content that takes what it needs, under a stage that takes the rest.
private struct Staged<Stage: View, Details: View, Actions: View>: View {
    @ViewBuilder var stage: Stage
    @ViewBuilder var details: Details
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            stage.frame(minHeight: 180, maxHeight: .infinity)
            details.fixedSize(horizontal: false, vertical: true)
            actions
        }
        .ignoresSafeArea(edges: .top)
    }
}

// MARK: - A set

private struct StepView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    let session: Session, step: Session.Step
    let minimise: () -> Void, already: () -> Void, showAll: () -> Void
    @State private var waited: String?

    private var set: WorkSet { session.shown(step) }
    private var cloth: Cloth { session.cloths[step.exercise.id] ?? .teal }
    private var loading: Loading? { app.store.profile.loading(set, of: step.exercise) }

    /// In the middle of repeats, the one before says more than last week.
    private var place: String { [step.place, step.countsUp ? step.exercise.sets.prefix(step.number - 1).last { $0.status == .done }?.actualSeconds.map { "Last one \(Fmt.clock($0))." } : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
    private var line: String { [place, step.hint].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }

    /// The size the name would have if there were room.
    @ScaledMetric(relativeTo: .largeTitle) private var nameSize: CGFloat = 34
    /// How much has given way to large text.
    @State private var given = 0

    var body: some View {
        Group { if type >= .accessibility1 { large } else { usualSize } }
            .onChange(of: step.id, initial: true) { _, id in waited = app.store.demo(step.exercise) == nil ? id : nil }
    }

    // MARK: Large text

    /// Reps, weight, Missed and Done stay on the screen whatever the size. What gives way for them, in order: the figure's
    /// height, the figure, the cue and last time, the name's size, the drawing of the bar, and last the row with the coach.
    /// What moved is under the buttons, a scroll away.
    private var large: some View {
        GeometryReader { g in
            let inset = g.safeAreaInsets.top, all = g.size.height + inset
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ViewThatFits(in: .vertical) {
                        screenful(0, inset); screenful(1, inset); screenful(2, inset); screenful(3, inset); screenful(4, inset); screenful(5, inset); screenful(6, inset)
                        // Only a very long name or target on the smallest phone. The buttons still stay, on a solid ground.
                        VStack(spacing: 0) { ScrollView { top(6, inset); words(6) }.scrollBounceBehavior(.basedOnSize).fades(height: 12); bottom(6).background(Color.canvas) }.preference(key: Given.self, value: 6)
                    }
                    .frame(height: all, alignment: .top)
                    VStack(alignment: .leading, spacing: Space.l) {
                        if given >= 3 {
                            if let hint = step.hint { Text(hint) }
                            if let last = lastTime { Text(last).monospacedDigit() }
                            askHowLoaded
                        }
                        if given >= 6, !app.handsFree.isOn { VoiceRow { } }
                    }
                    .foregroundStyle(.inkSoft).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.vertical, given >= 3 ? Space.l : 0)
                }
            }
            .scrollBounceBehavior(.basedOnSize).ignoresSafeArea(edges: .top)
            .scrollIndicatorsFlash(trigger: step.id)
        }
        .onPreferenceChange(Given.self) { given = $0 }
    }

    private struct Given: PreferenceKey {
        static let defaultValue = 0
        static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
    }

    private func screenful(_ n: Int, _ inset: CGFloat) -> some View {
        VStack(spacing: 0) { top(n, inset); words(n); Spacer(minLength: 0); bottom(n) }.preference(key: Given.self, value: n)
    }

    @ViewBuilder private func top(_ n: Int, _ inset: CGFloat) -> some View {
        if n > 1 {
            corner.padding(.top, inset).background(cloth.floor)
            versions
        } else {
            // With versions under it, 100 points of it go between the buttons in the corners.
            let least: CGFloat = VersionRow.isNeeded(step.exercise) ? (n == 0 ? 250 : 200) : n == 0 ? 190 : 120
            picture(top: 28, inset).frame(minHeight: least, idealHeight: least, maxHeight: .infinity)
        }
        band(drawing: n < 5)
    }

    private func words(_ n: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { app.sheet = .movement(demo?.id ?? step.exercise.name) } label: { name(n).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityAddTraits(.isHeader).accessibilityHint("Shows how it's done").accessibilityIdentifier("exercise-name")
            Text((n < 3 ? line : place).tied).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, Space.xs)
            target.padding(.vertical, n < 3 ? 22 : Space.s)
            if n < 3 { askHowLoaded }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, n < 3 ? Space.xl : Space.m)
    }

    @ViewBuilder private func name(_ n: Int) -> some View {
        let text = Text(step.exercise.name.label()).display(34)
        if n < 4 { text.fixedSize(horizontal: false, vertical: true) } else {
            let least = min(1, 28 / nameSize)
            ViewThatFits(in: .horizontal) {
                ForEach([1, 0.9, 0.8, 0.7, 0.6, 0.5].filter { $0 > least } + [least], id: \.self) { k in Text(step.exercise.name.label()).display(34 * k).lineLimit(1).fixedSize() }
                Text(step.exercise.name.label()).display(34 * least).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func bottom(_ n: Int) -> some View {
        VStack(spacing: Space.s) {
            buttons
            if step.countsUp { alreadyDid.frame(maxWidth: .infinity) }
            if n < 6 || app.handsFree.isOn { VoiceRow { if n < 3, let last = lastTime { Text(last.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit() } } }
        }
        .padding(.horizontal, Space.page).padding(.bottom, Space.s)
    }

    private var alreadyDid: some View {
        Button(action: already) { Text("Already did it").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).font(.ui(.subheadline, .medium)).accessibilityIdentifier("already-did-it")
    }

    @ViewBuilder private var askHowLoaded: some View {
        if (set.weight ?? 0) > 0, step.exercise.mayUsePlates, app.store.profile.bar(for: step.exercise) == nil { AskHowLoaded(exercise: step.exercise, unit: set.weightUnit ?? "kg").padding(.bottom, Space.l) }
    }

    // MARK: The usual sizes

    private var usualSize: some View { GeometryReader { g in usualSize(g.safeAreaInsets.top) } }

    private func usualSize(_ inset: CGFloat) -> some View {
        Staged { stage(inset) } details: {
            VStack(alignment: .leading, spacing: 0) {
                Text(step.exercise.name.label()).display(34).lineLimit(2).minimumScaleFactor(0.7).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(line.tied).foregroundStyle(.inkSoft).lineLimit(3).padding(.top, Space.xs)
                target.padding(.vertical, 22)
                askHowLoaded
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.xl)
        } actions: {
            VStack(spacing: Space.m) {
                buttons
                // Hands-free takes the row it's usually in.
                if step.countsUp, app.handsFree.isOn { alreadyDid }
                VoiceRow {
                    if step.countsUp { alreadyDid } else if demo == nil {
                        Button { app.sheet = .movement(step.exercise.name) } label: { Text("See the steps").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).font(.ui(.subheadline, .medium)).foregroundStyle(.inkSoft)
                    } else if let last = lastTime { Text(last.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit() }
                }
            }
            .padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
    }

    @ViewBuilder private func band(snug: Bool = false, drawing: Bool = true) -> some View {
        if let loading { PlateBand(loading: loading, snug: snug, drawing: drawing, wanted: set.actualWeight ?? set.weight ?? 0, unit: set.weightUnit ?? "kg", cloth: cloth) { adjust(weight: $0) } }
    }

    private func stage(_ inset: CGFloat) -> some View {
        GeometryReader { g in
            // On the smallest phones the plates would leave the figure too little room to copy. It then goes up between
            // the buttons in the corners instead of staying under them.
            let snug = loading != nil && g.size.height < 400
            VStack(spacing: 0) {
                picture(top: snug || g.size.height < 300 ? 28 : 72, inset)
                band(snug: snug)
            }
        }
    }

    /// One that's finished in the middle of a set waits for the next rest, so nothing jumps while they lift.
    private var demo: Movement? { waited == step.id ? nil : app.store.demo(step.exercise) }

    /// Where Minimise and the block are, on a stage this wide.
    private static func corners(_ width: CGFloat, _ inset: CGFloat) -> [CGRect] { [CGRect(x: Space.page, y: inset + 6, width: 24, height: 48), CGRect(x: width - 60 - Space.page, y: inset, width: 60, height: 60)] }

    private var corner: some View { TopRow(ink: cloth.ink, minimise: minimise) { CabinTile(session: session, on: cloth, open: showAll) } }

    private func picture(top: CGFloat, _ inset: CGFloat) -> some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                figure(top: top, inset)
                // On the floor in front of the figure, so it never covers its feet.
                versions
            }
            corner.padding(.top, inset)
        }
    }

    @ViewBuilder private var versions: some View {
        if VersionRow.isNeeded(step.exercise) {
            VersionRow(exercise: step.exercise, ink: cloth.ink, on: cloth.isDeep ? Cloth.pink.ink : .white).padding(.bottom, Space.m).padding(.top, Space.xs).background(cloth.floor)
        }
    }

    @ViewBuilder private func figure(top: CGFloat, _ inset: CGFloat) -> some View {
        if let demo {
            Button { app.sheet = .movement(demo.id) } label: { FigureStage(movement: demo, cloth: cloth, top: top, corners: { Self.corners($0, inset) }).contentShape(.rect) }
                .buttonStyle(.plain).accessibilityLabel("\(demo.name) in 3D")
        } else {
            PatternStage(name: step.exercise.name, cloth: cloth, top: top)
        }
    }

    private var target: some View {
        let hasWeight = (set.weight ?? 0) > 0, load = hasWeight ? nil : set.load
        // At the largest sizes there isn't room for words beside the number.
        let layout = load != nil && type >= .accessibility1 ? AnyLayout(VStackLayout(spacing: Space.m)) : AnyLayout(HStackLayout(alignment: load == nil ? .top : .center, spacing: Space.m))
        return Group { if step.countsUp { EffortTarget(set: set) } else { layout {
            if set.reps != nil || set.isOpenEnded {
                let n = set.actualReps
                Adjuster(value: n.map(String.init) ?? "–", unit: "reps", shares: hasWeight, down: { adjust(reps: max(0, (n ?? 0) - 1)) }, up: { adjust(reps: (n ?? 0) + 1) })
            } else {
                Text(set.headline).display(58, .black).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).frame(maxWidth: .infinity, alignment: hasWeight ? .center : .leading)
            }
            if hasWeight {
                let w = set.actualWeight ?? set.weight!, unit = set.weightUnit ?? "kg", jump = unit == "lb" ? 5 : 2.5
                let bar = app.store.profile.bar(for: step.exercise), rack = app.store.profile.rack(unit)
                // On a bar, each tap goes to the next weight their plates can make.
                let load = { (up: Bool) in bar.flatMap { $0.sides == 0 ? nil : (Loading.next(from: w, up: up, bar: $0, rack: rack) ?? w) } }
                Adjuster(value: Fmt.number(w), unit: unit, shares: set.reps != nil || set.isOpenEnded, down: { adjust(weight: load(false) ?? max(0, w - jump)) }, up: { adjust(weight: load(true) ?? w + jump) })
            }
            if let load { Text(load.capitalizedFirst).display(24).multilineTextAlignment(.center).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
        } } }
    }

    /// Kept with the workout, so the Lock Screen shows and logs the same number.
    private func adjust(reps: Int? = nil, weight: Double? = nil) { try? app.store.updateSession { $0.adjust(step.id, reps: reps, weight: weight) } }

    @ViewBuilder private var buttons: some View {
        if let c = app.handsFree.choice, c.setID == step.id {
            HStack(spacing: Space.m) { ForEach([c.a, c.b], id: \.self) { n in Button("\(n) reps") { app.handsFree.choose(n) }.buttonStyle(.cloth(cloth)) } }
        } else { usual }
    }

    private var usual: some View {
        HStack(spacing: Space.m) {
            Button("Missed") { app.mark(step.id, .missed) }.buttonStyle(.admit).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }
            if set.isHold || step.countsUp {
                Button { Haptics.tap(); try? app.store.updateSession { $0.startTimer() } } label: { Label("Start", systemImage: "play.fill") }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("hold-start")
            } else {
                Button { app.mark(step.id, .done) } label: { Label("Done", systemImage: "checkmark") }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("set-done")
            }
        }
    }

    private var lastTime: String? {
        let sets = app.store.lastSets(named: step.exercise.name)
        guard !sets.isEmpty else { return nil }
        return "Last time \(sets[min(step.number - 1, sets.count - 1)].summary)"
    }
}

private struct Adjuster: View {
    @Environment(\.dynamicTypeSize) private var type
    let value: String, unit: String
    /// Next to another one there's no room for big buttons beside the number: they go under it.
    var shares = false
    let down: () -> Void, up: () -> Void

    var body: some View {
        let big = type >= .accessibility1
        let under = big && shares, layout = under ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
        layout {
            if big, !under { large("minus", down).padding(.top, Space.s) } else if !big { step("minus", down) }
            VStack(spacing: 0) {
                // Three digits shrink; keep their line as tall as one's.
                Text("0").display(58, .black).hidden().frame(maxWidth: .infinity)
                    .overlay { Text(value).display(58, .black).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.4) }
                Text(unit).font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.top, -12)
            }
            .frame(maxWidth: .infinity)
            if under { HStack(spacing: Space.m) { large("minus", down); large("plus", up) } } else if big { large("plus", up).padding(.top, Space.s) } else { step("plus", up) }
        }
        .frame(maxWidth: .infinity)
        .animation(.quick, value: value)
        .accessibilityElement(children: .ignore).accessibilityLabel(unit).accessibilityValue(value)
        .accessibilityAdjustableAction { $0 == .increment ? up() : down() }
    }
    private func large(_ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tick(); run() } label: { NudgeMark(symbol: symbol) }.buttonStyle(.plain).buttonRepeatBehavior(.enabled)
    }
    private func step(_ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.tick(); run() } label: { Image(systemName: symbol).font(.icon(20, .semibold)).foregroundStyle(.inkSoft).frame(width: 40, height: 68).contentShape(.rect) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled)
    }
}

// MARK: - Rest: the block so far, and a countdown

private struct RestView<MenuButton: View>: View {
    @Environment(AppModel.self) private var app
    let session: Session, timer: Session.SetTimer
    let minimise: () -> Void, change: () -> Void
    @ViewBuilder var menu: MenuButton
    @Environment(\.dynamicTypeSize) private var type
    @State private var questions: [Session.Question] = []
    /// One of them is waiting for an answer.
    @State private var asks = false

    private var big: Bool { type >= .accessibility1 }
    /// A question takes the whole screen at the largest sizes. The time then goes up between the buttons in the corners.
    private var timeOnTop: Bool { big && asks && !questions.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            TopRow(minimise: minimise) {
                if timeOnTop {
                    TimelineView(.animation(minimumInterval: 0.1, paused: timer.pausedRemaining != nil)) { t in
                        Text(Fmt.clock(Int(timer.remaining(at: t.date).rounded(.up)))).display(34).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            .accessibilityLabel("Rest").accessibilityValue(Fmt.clock(Int(timer.remaining(at: t.date).rounded(.up)))).accessibilityIdentifier("rest-time")
                    }
                }
            } corner: { menu }
            // Too much for one screen at the largest sizes: it scrolls, and the buttons stay.
            if !scrolls { middle(block: .infinity); Spacer(minLength: Space.l) }
            else if !questions.isEmpty { scrolling { middle(block: timeOnTop ? nil : 76) } }
            // The block gives way to the versions where there's no room for both.
            else { ViewThatFits(in: .vertical) { VStack(spacing: 0) { middle(block: 140); Spacer(minLength: Space.l) }; scrolling { middle(block: versions ? nil : 140) } } }
            VStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Button("+30 s") { try? app.store.updateSession { $0.extendTimer(by: 30) }; Haptics.tick() }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityLabel("Add 30 seconds")
                    Button("Skip rest") { try? app.store.updateSession { $0.timer = nil } }.buttonStyle(.primary)
                }
                VoiceRow { }
            }
            .padding(.horizontal, Space.page).padding(.top, scrolls ? Space.s : 0).padding(.bottom, Space.s).pinned()
        }
        .onCanvas()
        // Holds sound off elsewhere; a finished set only needs the needle.
        .onAppear {
            if abs(timer.startedAt.timeIntervalSinceNow) < 1.5 { Haptics.sew() }
            questions = session.questions(after: timer.setID).filter { session.asked?.contains($0.id) != true }
            asks = !questions.isEmpty
        }
        // Skipping the rest skips them too. Undoing the set doesn't: they come again when it's done.
        .onDisappear {
            let ids = questions.map(\.id)
            guard !ids.isEmpty, let now = app.store.activeSession, now.id == session.id, now.timer?.setID != timer.setID, now.step(timer.setID)?.set.status == .done else { return }
            try? app.store.updateSession { $0.close(ids) }
        }
    }

    private var next: Session.Step? { session.current }
    private var scrolls: Bool { big && (!questions.isEmpty || last != nil || versions) }
    private var versions: Bool { next.map { VersionRow.isNeeded($0.exercise) } == true }
    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View { ScrollView { VStack(spacing: 0) { content() }.padding(.bottom, Space.xl) }.fades() }
    /// The repeat they just did, with its real time.
    private var last: String? {
        guard let s = session.step(timer.setID), s.countsUp, s.set.status == .done, let t = s.set.actualSeconds else { return nil }
        return "Last one: " + (s.set.shownMeters.map { "\(Fmt.distance($0, s.set.distanceUnit)) in " } ?? "") + Fmt.clock(t)
    }

    /// `block` is how wide the block may get. Nil leaves it out.
    @ViewBuilder private func middle(block: CGFloat?) -> some View {
            if !questions.isEmpty {
                FeltCard(session: session, questions: questions, finished: { withAnimation(.standard) { questions = [] } }, isOpen: $asks).padding(.horizontal, Space.page).padding(.top, Space.l)
                if !big { Color.clear.frame(height: Space.m) }
            }
            if let block {
                CabinView(cabin: session.cabin, fresh: abs(timer.startedAt.timeIntervalSinceNow) < 1.5 ? timer.setID : nil)
                    .accessibilityElement().accessibilityLabel("Your block").accessibilityValue(session.spoken)
                    .frame(maxWidth: questions.isEmpty ? block : big ? 76 : 240, minHeight: 76).frame(maxWidth: .infinity).layoutPriority(-1)
            }
            if !timeOnTop { TimelineView(.animation(minimumInterval: 0.1, paused: timer.pausedRemaining != nil)) { t in
                let left = timer.remaining(at: t.date)
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(Fmt.clock(Int(left.rounded(.up)))).display(76, .black).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                        Spacer()
                        Text("Rest").display(22, .bold).foregroundStyle(.inkSoft)
                    }
                    .accessibilityElement(children: .combine)
                    StitchRow(progress: left / max(timer.length, 1))
                }
            }
            .padding(.horizontal, Space.page).padding(.top, Space.l) }
            if let last {
                let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.m))
                layout { Text(last.tied).monospacedDigit(); Button(action: change) { Text("Change").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityIdentifier("change-last") }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.xs)
            }
            if let n = session.current {
                Text("Next: \(session.shown(n).named(n.exercise.name.label()))".tied).foregroundStyle(.inkSoft).monospacedDigit()
                    .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.m)
                if let change = app.store.profile.plateChange(in: session, after: timer.setID) {
                    Text(change).display(22, .bold).monospacedDigit().lineLimit(2).minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.xs).accessibilityIdentifier("plate-change")
                }
                if VersionRow.isNeeded(n.exercise) { VersionRow(exercise: n.exercise).padding(.top, Space.m) }
            }
    }
}

// MARK: - Hold: one stitch a second

private struct HoldView: View {
    @Environment(AppModel.self) private var app
    let session: Session, step: Session.Step, timer: Session.SetTimer
    let minimise: () -> Void, showAll: () -> Void

    private var cloth: Cloth { session.cloths[step.exercise.id] ?? .teal }
    private var paused: Bool { timer.pausedRemaining != nil }

    var body: some View {
        let ink = cloth.ink
        VStack(alignment: .leading, spacing: 0) {
            TopRow(ink: ink, minimise: minimise) { CabinTile(session: session, on: cloth, open: showAll) }.padding(.horizontal, -Space.page)
            Text(step.exercise.name.label()).display(34).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader).padding(.top, Space.m)
            Text(step.line.tied).lineLimit(2).padding(.top, Space.xs)
            Spacer(minLength: Space.m)
            TimelineView(.animation(minimumInterval: 0.05, paused: paused)) { t in
                let lead = paused ? 0 : max(0, timer.startedAt.timeIntervalSince(t.date))
                let left = min(timer.remaining(at: t.date), timer.length), number = Int((lead > 0 ? lead : left).rounded(.up))
                // Laid over the square, not beside it, so large text shrinks to fit inside the stitches.
                StitchSquare(seconds: timer.length, passed: timer.length - left, color: ink).overlay {
                    VStack(spacing: 0) {
                        if let m = app.store.demo(step.exercise) { FigureSilhouette(movement: m, color: ink).frame(maxWidth: 170, maxHeight: 78).opacity(lead > 0 ? 0.4 : 1) }
                        Text(number >= 100 ? Fmt.clock(number) : "\(number)").display(number >= 100 ? 84 : 132, .black, tracking: 0).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4).contentTransition(.numericText(countsDown: true))
                        Text(lead > 0 ? "Get set" : paused ? "Paused" : number >= 100 ? "left" : number == 1 ? "second left" : "seconds left").dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    }
                    .padding(Space.xl)
                }
                .onChange(of: number) { _, n in if n > 0, n <= 5, lead == 0 { Haptics.tick() } }
                .accessibilityElement(children: .ignore).accessibilityLabel(lead > 0 ? "Get set" : paused ? "Paused" : "Holding").accessibilityValue("\(number) seconds").accessibilityAddTraits(.updatesFrequently)
            }
            .frame(maxWidth: 330).frame(maxWidth: .infinity)
            Spacer(minLength: Space.l)
            HStack(spacing: Space.m) {
                Button { try? app.store.updateSession { paused ? $0.resumeTimer() : $0.pauseTimer() }; Haptics.tap() } label: { Image(systemName: paused ? "play.fill" : "pause.fill") }
                    .buttonStyle(EdgeButton(ink: ink)).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityLabel(paused ? "Resume" : "Pause")
                Button("Stop here") { try? app.store.updateSession { $0.stopHold() }; Haptics.tap() }.buttonStyle(OnCloth(cloth: cloth))
            }
            if app.handsFree.isOn { HandsFreeBar().padding(.vertical, Space.s).foregroundStyle(Color.ink) }
            else { HStack { Spacer(); HeadphonesButton() }.frame(minHeight: 48).padding(.top, Space.m).padding(.bottom, Space.s) }
        }
        .foregroundStyle(ink).padding(.horizontal, Space.page)
        .background(cloth.color.ignoresSafeArea())
    }

}

/// The cloth's own ink as the button, so it reads on any of them.
struct OnCloth: ButtonStyle {
    let cloth: Cloth
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(20, .bold).foregroundStyle(cloth.isDeep ? Cloth.pink.ink : .white)
            .frame(maxWidth: .infinity, minHeight: 60).background(cloth.ink, in: .corner(.button)).opacity(configuration.isPressed ? 0.85 : 1)
    }
}

// MARK: - The end

private struct AllDone<MenuButton: View>: View {
    @Environment(AppModel.self) private var app
    let session: Session
    let minimise: () -> Void, finish: () -> Void
    @ViewBuilder var menu: MenuButton
    @Environment(\.dynamicTypeSize) private var type
    @State private var questions: [Session.Question] = []

    /// At the largest sizes this scrolls between the row at the top and the buttons.
    private var big: Bool { type >= .accessibility1 }

    var body: some View {
        VStack(spacing: 0) {
            TopRow(minimise: minimise) { menu }
            if big { ScrollView { middle.padding(.top, Space.m).padding(.bottom, Space.xl) }.scrollBounceBehavior(.basedOnSize).fades() } else { middle.padding(.vertical, Space.m).layoutPriority(1); Spacer(minLength: 0) }
            HStack(spacing: Space.m) {
                Button("Undo") { try? app.store.updateSession { $0.undo() }; Haptics.soft() }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityIdentifier("undo-last")
                Button("Finish", action: finish).buttonStyle(.primary).accessibilityIdentifier("finish-workout")
            }
            .padding(.horizontal, Space.page).padding(.top, big ? Space.s : 0).padding(.bottom, Space.s).pinned()
        }
        .onCanvas().onAppear { Haptics.sew(); questions = session.lastQuestions.filter { session.asked?.contains($0.id) != true } }
    }

    private var card: some View { FeltCard(session: session, questions: questions) { withAnimation(.standard) { questions = [] } }.padding(.horizontal, Space.page) }

    @ViewBuilder private var middle: some View {
        let last = session.steps.filter { $0.set.finishedAt != nil }.max { $0.set.finishedAt! < $1.set.finishedAt! }
        VStack(alignment: .leading, spacing: Space.m) {
            if !questions.isEmpty { if big { card } else { ScrollView { card }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: true).layoutPriority(1) } }
            CabinView(cabin: session.cabin, fresh: last.flatMap { abs($0.set.finishedAt!.timeIntervalSinceNow) < 1.5 ? $0.id : nil }, figure: session.figure(app.store))
                .frame(maxWidth: big ? 200 : questions.isEmpty ? .infinity : 240, minHeight: 76).frame(maxWidth: .infinity).layoutPriority(-1).accessibilityElement().accessibilityLabel("Your block").accessibilityValue(session.spoken)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Last piece is in").display(34)
                Text("\(session.spoken.capitalizedFirst).").foregroundStyle(.inkSoft)
            }
            .padding(.horizontal, Space.page)
        }
    }
}

private struct SessionSummary: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let session: Session
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @State private var leaving = false
    @State private var picture: Image?

    private var cloth: Cloth { app.store.commitments.first { $0.workoutID != nil && $0.workoutID == session.workoutID }?.cloth ?? app.store.commitments.first(where: \.isWorkout)?.cloth ?? .teal }

    /// What's in the block, including what was missed and where it went.
    private var story: String {
        let missed = session.steps.filter { $0.set.status == .missed }, left = session.totalCount - session.doneCount - session.missedCount
        var out = "\(session.distance ?? "\(session.pieces), \(session.minutes) minute\(session.minutes == 1 ? "" : "s")")."
        if missed.count == 1 { out += " The one you missed is in there too, in plain cloth." }
        else if missed.count > 1 { out += " The \(missed.count) you missed are in there too, in plain cloth." }
        if left > 0 { out += " \(left) you didn't get to \(left == 1 ? "is" : "are") left open." }
        return out
    }

    var body: some View {
        let texts = app.store.chat.filter { $0.at > session.endedAt ?? .now && $0.role == .coach && !$0.text.isEmpty }.prefix(3).map(\.text)
        // The block gives way first. When the words need more than that, it all scrolls above the buttons.
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) {
                block.frame(minHeight: 150, idealHeight: 150).layoutPriority(-1)
                words
                Spacer(minLength: Space.l).layoutPriority(-2)
                said(texts)
                buttons
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) { block.frame(height: 200); words.padding(.bottom, Space.l); said(texts) }
            }
            .fades().safeAreaInset(edge: .bottom, spacing: 0) { buttons.padding(.top, Space.s).background(Color.canvas) }
        }
        .animation(.standard, value: texts.count)
        .task {
            let figure = session.figure(app.store)
            if let figure { await FigureSilhouette.prepare(figure) }
            let r = ImageRenderer(content: SharePicture(cabin: session.cabin, figure: figure, title: session.title.label(), story: session.pieces))
            r.scale = 3
            picture = r.uiImage.map(Image.init(uiImage:))
        }
    }

    private var block: some View {
        GeometryReader { g in
            CabinView(cabin: session.cabin, figure: session.figure(app.store))
                // Shrinks to where the training piece sits on Today.
                .scaleEffect(leaving ? 0.5 : 1, anchor: .topLeading).offset(x: leaving ? g.size.width * 0.05 : 0, y: leaving ? 80 : 0).opacity(leaving ? 0 : 1)
        }
        .aspectRatio(1, contentMode: .fit).frame(maxWidth: .infinity)
        .accessibilityElement().accessibilityLabel("Your block").accessibilityValue(session.spoken)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(session.doneCount == 0 ? "Logged. That's honest." : "That's a block.").display(36).accessibilityAddTraits(.isHeader)
            Text(story).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, Space.s)
        }
        .padding(.horizontal, Space.page).padding(.top, Space.l).opacity(leaving ? 0 : 1)
    }

    @ViewBuilder private func said(_ texts: [String]) -> some View {
        if !texts.isEmpty { CoachTexts(texts: texts).fixedSize(horizontal: false, vertical: true).padding(.horizontal, Space.page - Space.xs).padding(.bottom, Space.l).opacity(leaving ? 0 : 1).transition(.opacity) }
    }

    private var buttons: some View {
        HStack(spacing: Space.m) {
            if let picture {
                ShareLink(item: picture, preview: SharePreview(session.title.label(), image: picture)) { Text("Share") }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }
            }
            // On one line, so it's as tall as Share.
            Button(type.isAccessibilitySize ? "Sew it in" : "Sew it into today", action: sew).buttonStyle(SolidButton(cloth: cloth, most: type.isAccessibilitySize ? 34 : .infinity)).accessibilityIdentifier("sew-in")
        }
        .padding(.horizontal, Space.page).padding(.bottom, Space.s).opacity(leaving ? 0 : 1)
    }

    private func sew() {
        app.tab = .today
        guard !reduceMotion else { Haptics.success(); return close() }
        withAnimation(.easeInOut(duration: 0.5)) { leaving = true } completion: { Haptics.success(); close() }
    }
}

private struct SharePicture: View {
    let cabin: LogCabin, figure: Movement?, title: String, story: String
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CabinView(cabin: cabin, figure: figure).frame(width: 360, height: 360)
            VStack(alignment: .leading, spacing: Space.xs) { Text(title).display(28); Text(story).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }.padding(Space.page)
        }
        .frame(width: 360, alignment: .leading).foregroundStyle(.ink).background(Color.canvas)
    }
}

// MARK: - Every set

private struct SessionList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let end: () -> Void, felt: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                if let s = app.store.activeSession {
                    let cloths = s.cloths, now = s.current?.id
                    VStack(alignment: .leading, spacing: Space.xl) {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ScreenTitle(title: "Exercises", beside: true) { CloseButton() }
                            HStack { Text(s.spoken); Spacer(); Text(timerInterval: s.startedAt...Date.distantFuture, countsDown: false).multilineTextAlignment(.trailing) }.font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
                        }
                        ForEach(s.blocks) { b in
                            VStack(alignment: .leading, spacing: Space.l) {
                                SectionTitle(b.title.label(), detail: b.alternate ? "Alternate sets" : nil)
                                if let n = b.note, n.count > Limit.line { Folded(n, Limit.line) }
                                ForEach(b.exercises) { e in
                                    VStack(alignment: .leading, spacing: Space.s) {
                                        Patched(spacing: Space.s) { Swatch(cloth: cloths[e.id] ?? .teal, size: 20) } words: { Text(e.name.label()).font(.ui(.headline)) }
                                        WholeName(e.name)
                                        if let c = e.cue, c.count > Limit.line { Folded(c, Limit.line) }
                                        FlowLayout { ForEach(e.sets) { chip($0, cloths[e.id] ?? .teal, $0.id == now) } }
                                    }
                                }
                            }
                        }
                        VStack(spacing: Space.m) {
                            if s.steps.contains(where: { $0.set.finishedAt != nil }) { Button("Undo last set") { try? app.store.updateSession { $0.undo() }; Haptics.soft(); dismiss() }.buttonStyle(.quiet) }
                            Button("Say how it felt", action: felt).buttonStyle(.quiet).accessibilityIdentifier("say-how-it-felt")
                            Button("End workout", action: end).buttonStyle(.primary)
                        }
                    }
                    .padding(Space.page)
                }
            }
            .onCanvas().clearTop().toolbarVisibility(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large]).presentationBackground(Color.canvas)
    }

    private func chip(_ set: WorkSet, _ cloth: Cloth, _ now: Bool) -> some View {
        Button {
            if set.status == .pending { try? app.store.updateSession { $0.focus = set.id; $0.timer = nil } }
            else { try? app.store.updateSession { $0.mark(set.id, .pending); $0.focus = set.id } }
            dismiss()
        } label: {
            Text(set.summary.tied).font(.ui(.subheadline, .semibold)).monospacedDigit()
                .foregroundStyle(set.status == .done ? cloth.ink : .ink)
                .padding(.horizontal, Space.m).frame(minHeight: 44)
                .background(set.status == .done ? cloth.color : set.status == .missed ? .plainCloth : cloth.open, in: .rect)
                .overlay {
                    if set.status == .missed { Rectangle().inset(by: 4).stroke(Color.missStitch, style: Stroke.miss(1.4)) }
                    else if now { Rectangle().inset(by: 1).stroke(Color.ink, lineWidth: 2) }
                }
        }
        .buttonStyle(.plain)
        .accessibilityValue(set.status == .done ? "Done" : set.status == .missed ? "Missed" : now ? "Current" : "Open")
        .accessibilityHint(set.status == .pending ? "Go to this set" : "Marks it as not done")
    }
}
