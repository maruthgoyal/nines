import shutil
P=__file__.rsplit('/',1)[0]
for a,b in [('Effort+Session.swift','App/Core/EffortSession.swift'),('DistanceSet.swift','App/Features/Session/DistanceSet.swift'),('Versions.swift','App/Features/Session/Versions.swift'),('FeltCard.swift','App/Features/Session/FeltCard.swift')]: shutil.copy(P+'/'+a,b)
def ed(f,rs):
    s=open(f).read()
    for x,y in rs:
        assert s.count(x)==1,(f,x,s.count(x)); s=s.replace(x,y)
    open(f,'w').write(s)
ed('App/Core/Models.swift',[('''    static func duration(_ s: Int)''','''    /// For typing in: no separators between thousands.
    static func plain(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }
    static func duration(_ s: Int)''')])
ed('App/Core/Session.swift',[
('''    var felt: [Felt]?
    /// Reps done''','''    var felt: [Felt]?
    /// Questions they answered or skipped.
    var asked: [String]?
    /// The set whose real distance is still worth asking for.
    var howFar: String?
    /// Reps done'''),
('''        guard let t = timer, t.kind == .count else { return }
''','''        guard let t = timer, t.kind == .count else { return }
        if step(t.setID)?.asksHowFar == true { howFar = t.setID }
'''),
('''        timer = nil
        focus = last.id''','''        timer = nil
        if howFar == last.id { howFar = nil }
        focus = last.id'''),
])
ed('App/Core/AppModel.swift',[
('$0.startHold(leadIn: 3) } }; await self?.settleLockScreen() }','''$0.startTimer() } }; await self?.settleLockScreen() }
        SessionActions.pause = { [weak self] in try? self?.store.updateSession { if $0.timer?.isPaused == true { $0.resumeTimer() } else { $0.pauseTimer() } }; await self?.settleLockScreen() }'''),
('''    func tick() {''','''    /// What their watch has for this workout: the same sport, at the same time, or earlier today when they're logging it late.
    func recorded(_ sport: String, for s: Session, late: Bool) async -> Effort? {
        guard store.prefs.healthConnected, !store.isDemo, let all = try? await health.efforts(days: 2) else { return nil }
        let mine = Effort.once(all.filter { !$0.ours }.flatMap { [$0] + ($0.parts ?? []) }).filter { Sport.same($0.sport, sport) && $0.day == s.day }
        return late ? mine.last : mine.last { $0.overlaps(s.startedAt, .now) }
    }

    /// Keeps how something felt. Pain goes to the coach straight away, the rest with the finished workout.
    func feel(_ f: Felt, set setID: String? = nil, _ more: (inout Session) -> Void = { _ in }) {
        _ = try? store.updateSession { $0.feel(f, set: setID); more(&$0) }
        guard f.what.caseInsensitiveCompare("pain") == .orderedSame, f.score ?? 1 > 0, let s = store.activeSession else { return }
        let step = setID.flatMap(s.step)
        coach.notify("In the middle of \\(s.title)\\(step.map { ", after set \\($0.number) of \\($0.exercise.name)" } ?? ""), they said: \\(f.line). If something should change, change it now and say so in one short text. If not, a few kind words at most.")
    }

    func tick() {'''),
('missed\\(s.note.map { ". Their note: \\($0)" } ?? "").','missed\\(s.note.map { ". Their note: \\($0)" } ?? "")\\(s.saidFelt.isEmpty ? "" : ". How it felt: \\(s.saidFelt.joined(separator: "; "))").'),
])
ed('App/Core/EffortSession.swift',[('''    /// The answer, if there is one.''','''    /// Everything they said about how it felt.
    var saidFelt: [String] { steps.flatMap { s in (s.set.felt ?? []).map { "\\(s.exercise.name): \\($0.line)" } } + (felt ?? []).map(\\.line) }

    /// The answer, if there is one.''')])
ed('App/Features/Session/SessionScreen.swift',[
('''    @State private var confirmEnd = false
''','''    @State private var confirmEnd = false
    /// The set they already did before opening this.
    @State private var late: String?
    /// The finished set whose numbers they're changing.
    @State private var fixing: String?
    @State private var felt: Asking?
    private struct Asking: Identifiable { var id: String { setID ?? "" }; let setID: String?, cloth: Cloth }
'''),
('''            if s.current == nil { AllDone(session: s, minimise: minimise, finish: finish) }
''','''            if let id = late, let step = s.step(id), step.set.status == .pending { HowFarView(session: s, step: step, isLate: true) { late = nil } }
            else if let id = fixing ?? s.howFar, let step = s.step(id), step.set.status == .done { HowFarView(session: s, step: step) { fixing = nil }.id(id) }
            else if s.current == nil { AllDone(session: s, minimise: minimise, finish: finish) { menu(s) } }
'''),
('RestView(session: s, timer: t, minimise: minimise) { menu(s) } }','RestView(session: s, timer: t, minimise: minimise, change: { fixing = t.setID }) { menu(s) } }'),
('''            else if let t = s.timer, let step = s.step(t.setID) { HoldView''','''            else if let t = s.timer, t.kind == .count, let step = s.step(t.setID) { CountUpView(session: s, step: step, timer: t, minimise: minimise) { showList = true } }
            else if let t = s.timer, let step = s.step(t.setID) { HoldView'''),
('''StepView(session: s, step: step, minimise: minimise) { showList = true }.id(step.exercise.id) }''','''StepView(session: s, step: step, minimise: minimise, already: { late = step.id }, showAll: { showList = true }).id(step.exercise.slot ?? step.exercise.id) }'''),
('''.animation(.standard, value: s.current?.exercise.id)
''','''.animation(.standard, value: s.current.map { $0.exercise.slot ?? $0.exercise.id })
        .animation(.standard, value: s.howFar).animation(.standard, value: late).animation(.standard, value: fixing)
        .sheet(item: $felt) { FeltSheet(setID: $0.setID, cloth: $0.cloth) }
'''),
('SessionList { showList = false; confirmEnd = true } }','SessionList(end: { showList = false; confirmEnd = true }, felt: { showList = false; askFelt(s) }) }'),
('''            Button("Form check"''','''            Button("Say how it felt", systemImage: "text.bubble") { askFelt(s) }
            Button("Form check"'''),
('''    private func finish() {''','''    /// About the set they just did, or the one they're on.
    private func askFelt(_ s: Session) {
        let last = s.steps.filter { $0.set.status == .done }.max { ($0.set.finishedAt ?? .distantPast) < ($1.set.finishedAt ?? .distantPast) }
        let step = s.current == nil ? nil : last ?? s.current
        Task { try? await Task.sleep(for: .seconds(0.1)); felt = .init(setID: step?.id, cloth: step.flatMap { s.cloths[$0.exercise.id] } ?? .teal) }
    }

    private func finish() {'''),
('private struct Minimise: View {','struct Minimise: View {'),('private struct CabinTile: View {','struct CabinTile: View {'),
('private extension Session.Step {','extension Session.Step {'),
('''    var hint: String? { (exercise.cue ?? block.note)''','''    var hint: String? { (exercise.when ?? exercise.cue ?? block.note)'''),
('''        let place = ["Set \\(number) of \\(exercise.sets.count)", self.set.side, self.set.reps == nil && !self.set.isOpenEnded ? nil : self.set.label,''','''        let place = [countsUp && exercise.sets.count == 1 ? nil : "Set \\(number) of \\(exercise.sets.count)", self.set.side, self.set.reps == nil && !self.set.isOpenEnded ? nil : self.set.label,'''),
('''        return place + "."
''','''        return place.isEmpty ? "" : place.capitalizedFirst + "."
'''),
('''    var line: String { place + (hint.map { " \\($0)" } ?? "") }''','''    var line: String { [place, hint].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }'''),
('''    let session: Session, step: Session.Step
    let minimise: () -> Void, showAll: () -> Void
    @State private var waited: String?''','''    let session: Session, step: Session.Step
    let minimise: () -> Void, already: () -> Void, showAll: () -> Void
    @State private var waited: String?'''),
('''            if n < 5 || app.handsFree.isOn { VoiceRow { if n < 2, let last''','''            if n < 5 || app.handsFree.isOn { VoiceRow { if n < 5, step.asksHowFar { alreadyDid } else if n < 2, let last'''),
('''                VoiceRow {
                    if demo == nil {''','''                VoiceRow {
                    if step.asksHowFar { alreadyDid } else if demo == nil {'''),
('''    @ViewBuilder private var askHowLoaded: some View {''','''    private var alreadyDid: some View {
        Button(action: already) { Text("Already did it").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).font(.ui(.subheadline, .medium)).accessibilityIdentifier("already-did-it")
    }

    @ViewBuilder private var askHowLoaded: some View {'''),
('''            HStack(alignment: .top) { Minimise(ink: cloth.ink, run: minimise); Spacer(); CabinTile(session: session, open: showAll) }
                .padding(.horizontal, Space.s).safeAreaPadding(.top, 58)
        }''','''            HStack(alignment: .top) { Minimise(ink: cloth.ink, run: minimise); Spacer(); CabinTile(session: session, open: showAll) }
                .padding(.horizontal, Space.s).safeAreaPadding(.top, 58)
        }
        .overlay(alignment: .bottom) { if VersionRow.isNeeded(step.exercise) { VersionRow(exercise: step.exercise, ink: cloth.ink, on: cloth.isDeep ? Cloth.pink.ink : .white).padding(.bottom, Space.l) } }'''),
('''        let hasWeight = (set.weight ?? 0) > 0
        return HStack(''','''        let hasWeight = (set.weight ?? 0) > 0, load = hasWeight ? nil : set.load
        // At the largest sizes there isn't room for words beside the number.
        let layout = load != nil && type >= .accessibility1 ? AnyLayout(VStackLayout(spacing: Space.m)) : AnyLayout(HStackLayout(alignment: load == nil ? .top : .center, spacing: Space.m))
        return Group { if step.countsUp { EffortTarget(set: set) } else { layout {'''),
('''(alignment: .top, spacing: Space.m) {
            if set.reps != nil || set.isOpenEnded {''','''
            if set.reps != nil || set.isOpenEnded {'''),
('''up: { adjust(weight: load(true) ?? w + jump) })
            }
        }''','''up: { adjust(weight: load(true) ?? w + jump) })
            }
            if let load { Text(load.capitalizedFirst).display(24).multilineTextAlignment(.center).minimumScaleFactor(0.7).frame(maxWidth: .infinity) }
        } } }'''),
('''            if set.isHold {
                Button { Haptics.tap(); try? app.store.updateSession { $0.startHold() } }''','''            if set.isHold || step.countsUp {
                Button { Haptics.tap(); try? app.store.updateSession { $0.startTimer() } }'''),
('''        let sets = app.store.lastSets''','''        // In the middle of repeats, the one before says more than last week.
        if step.countsUp, step.number > 1, let s = step.exercise.sets.prefix(step.number - 1).last(where: { $0.status == .done }), let t = s.actualSeconds { return "Last one \\(Fmt.clock(t))" }
        let sets = app.store.lastSets'''),
('''    let minimise: () -> Void
    @ViewBuilder var menu: MenuButton

    var body: some View {
        VStack(spacing: 0) {
            HStack { Minimise(run: minimise); Spacer(); menu }.padding(.horizontal, Space.s)
            CabinView(cabin''','''    let minimise: () -> Void, change: () -> Void
    @ViewBuilder var menu: MenuButton
    @Environment(\\.dynamicTypeSize) private var type
    @State private var questions: [Session.Question] = []

    private var big: Bool { type >= .accessibility1 }

    var body: some View {
        VStack(spacing: 0) {
            HStack { Minimise(run: minimise); Spacer(); menu }.padding(.horizontal, Space.s)
            // Too much for one screen at the largest sizes: it scrolls, and the buttons stay.
            if big, !questions.isEmpty || last != nil || next.map({ VersionRow.isNeeded($0.exercise) }) == true { ScrollView { VStack(spacing: 0) { middle }.padding(.bottom, Space.l) } } else { middle; Spacer(minLength: Space.l) }
            VStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Button("+30 s") { try? app.store.updateSession { $0.extendTimer(by: 30) }; Haptics.tick() }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityLabel("Add 30 seconds")
                    Button("Skip rest") { try? app.store.updateSession { $0.timer = nil } }.buttonStyle(.primary)
                }
                VoiceRow { }
            }
            .padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
        .onCanvas()
        // Holds sound off elsewhere; a finished set only needs the needle.
        .onAppear {
            if abs(timer.startedAt.timeIntervalSinceNow) < 1.5 { Haptics.sew() }
            questions = session.questions(after: timer.setID).filter { session.asked?.contains($0.id) != true }
        }
        // Skipping the rest skips them too.
        .onDisappear { let ids = questions.map(\\.id); if !ids.isEmpty, app.store.activeSession?.id == session.id, app.store.activeSession?.timer?.setID != timer.setID { try? app.store.updateSession { $0.close(ids) } } }
    }

    private var next: Session.Step? { session.current }
    /// The repeat they just did, with its real time.
    private var last: String? {
        guard let s = session.step(timer.setID), s.countsUp, s.set.status == .done, let t = s.set.actualSeconds else { return nil }
        return "Last one: " + (s.set.shownMeters.map { "\\(Fmt.distance($0, s.set.distanceUnit)) in " } ?? "") + Fmt.clock(t)
    }

    @ViewBuilder private var middle: some View {
            if !questions.isEmpty {
                FeltCard(session: session, questions: questions) { withAnimation(.standard) { questions = [] } }.padding(.horizontal, Space.page).padding(.top, Space.l)
                if !big { Spacer(minLength: Space.m) }
            }
            CabinView(cabin'''),
('''                .frame(maxWidth: .infinity).layoutPriority(-1)
            TimelineView(.animation(minimumInterval: 0.1, paused: timer.pausedRemaining''','''                .frame(maxWidth: questions.isEmpty ? .infinity : 76).frame(maxWidth: .infinity).layoutPriority(-1)
            TimelineView(.animation(minimumInterval: 0.1, paused: timer.pausedRemaining'''),
('''            .padding(.horizontal, Space.page).padding(.top, Space.l)
            if let n = session.current {
                let same = session.step(timer.setID)?.exercise.id == n.exercise.id''','''            .padding(.horizontal, Space.page).padding(.top, Space.l)
            if let last {
                HStack(spacing: Space.m) { Text(last).monospacedDigit(); Button(action: change) { Text("Change").underline().frame(minHeight: 44).contentShape(.rect) }.buttonStyle(.plain).accessibilityIdentifier("change-last"); Spacer(minLength: 0) }.padding(.horizontal, Space.page).padding(.top, Space.xs)
            }
            if let n = session.current {
                let was = session.step(timer.setID)?.exercise, same = was?.id == n.exercise.id || (was?.slot != nil && was?.slot == n.exercise.slot)'''),
('''.padding(.horizontal, Space.page).padding(.top, Space.xs).accessibilityIdentifier("plate-change")
                }
            }
            Spacer(minLength: Space.l)
            VStack(spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Button("+30 s") { try? app.store.updateSession { $0.extendTimer(by: 30) }; Haptics.tick() }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.29 }.accessibilityLabel("Add 30 seconds")
                    Button("Skip rest") { try? app.store.updateSession { $0.timer = nil } }.buttonStyle(.primary)
                }
                VoiceRow { }
            }
            .padding(.horizontal, Space.page).padding(.bottom, Space.s)
        }
        .onCanvas()
        // Holds sound off elsewhere; a finished set only needs the needle.
        .onAppear { if abs(timer.startedAt.timeIntervalSinceNow) < 1.5 { Haptics.sew() } }
    }
''','''.padding(.horizontal, Space.page).padding(.top, Space.xs).accessibilityIdentifier("plate-change")
                }
                if VersionRow.isNeeded(n.exercise) { VersionRow(exercise: n.exercise).padding(.top, Space.m) }
            }
    }
'''),
('''    /// The cloth's own ink as the button, so it reads on any of them.
    private struct OnCloth: ButtonStyle {
        let cloth: Cloth
        func makeBody(configuration: Configuration) -> some View {
            configuration.label.display(20, .bold).foregroundStyle(cloth.isDeep ? Cloth.pink.ink : .white)
                .frame(maxWidth: .infinity, minHeight: 60).background(cloth.ink, in: .corner(.button)).opacity(configuration.isPressed ? 0.85 : 1)
        }
    }
}
''','''}

/// The cloth's own ink as the button, so it reads on any of them.
struct OnCloth: ButtonStyle {
    let cloth: Cloth
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.display(20, .bold).foregroundStyle(cloth.isDeep ? Cloth.pink.ink : .white)
            .frame(maxWidth: .infinity, minHeight: 60).background(cloth.ink, in: .corner(.button)).opacity(configuration.isPressed ? 0.85 : 1)
    }
}
'''),
('''private struct AllDone: View {
    @Environment(AppModel.self) private var app
    let session: Session
    let minimise: () -> Void, finish: () -> Void
''','''private struct AllDone<MenuButton: View>: View {
    @Environment(AppModel.self) private var app
    let session: Session
    let minimise: () -> Void, finish: () -> Void
    @ViewBuilder var menu: MenuButton
    @State private var questions: [Session.Question] = []
'''),
('''            HStack { Minimise(run: minimise); Spacer() }.padding(.horizontal, Space.s)
            CabinView(cabin''','''            HStack { Minimise(run: minimise); Spacer(); menu }.padding(.horizontal, Space.s)
            if !questions.isEmpty { ScrollView { FeltCard(session: session, questions: questions) { withAnimation(.standard) { questions = [] } }.padding(.horizontal, Space.page) }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: true).layoutPriority(1) }
            CabinView(cabin'''),
('''                .frame(maxWidth: .infinity).layoutPriority(-1).accessibilityElement().accessibilityLabel("Your block")''','''                .frame(maxWidth: questions.isEmpty ? .infinity : 76).frame(maxWidth: .infinity).layoutPriority(-1).accessibilityElement().accessibilityLabel("Your block")'''),
('''        .onCanvas().onAppear { Haptics.sew() }
''','''        .onCanvas().onAppear { Haptics.sew(); questions = session.lastQuestions.filter { session.asked?.contains($0.id) != true } }
'''),
('''    @Environment(\\.dismiss) private var dismiss
    let end: () -> Void
''','''    @Environment(\\.dismiss) private var dismiss
    let end: () -> Void, felt: () -> Void
'''),
('''                            Button("End workout", action: end).buttonStyle(.primary)''','''                            Button("Say how it felt", action: felt).buttonStyle(.quiet).accessibilityIdentifier("say-how-it-felt")
                            Button("End workout", action: end).buttonStyle(.primary)'''),
])
ed('App/CoachApp.swift',[('''                      if let t = s.timer, t.pausedRemaining == nil, t.endsAt > .now {''','''                      if let t = s.timer, t.kind == .count {
                        Group { if let so = t.pausedElapsed { Text(Fmt.clock(Int(so))) } else { Text(timerInterval: t.startedAt...Date.distantFuture, countsDown: false) } }.multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing).frame(width: type.isAccessibilitySize ? nil : 72, alignment: .trailing)
                      } else if let t = s.timer, t.pausedRemaining == nil, t.endsAt > .now {''')])
# Lock Screen
ed('Shared/SessionActivity.swift',[
('case set, hold, rest, paused, finished }','case set, hold, rest, paused, finished, count }'),
('''        /// Hands-free is listening.''','''        /// "800 m in 3:27", during the rest after it.
        var last: String?
        /// It counts up, or will: the buttons are in its own cloth, and Pause is one of them.
        var countsUp: Bool?
        /// Hands-free is listening.'''),
('''    static var startHold: ((_ setID: String) async -> Void)?
''','''    static var startHold: ((_ setID: String) async -> Void)?
    static var pause: (() async -> Void)?
'''),
('''struct StartHoldIntent''','''struct PauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await SessionActions.pause?()
        return .result()
    }
}

struct StartHoldIntent'''),
])
ed('App/Health/LiveActivityController.swift',[
('t.pausedRemaining != nil ? .paused : t.kind == .rest ? .rest : .hold }','t.isPaused ? .paused : t.kind == .rest ? .rest : t.kind == .count ? .count : .hold }'),
('''        return .init(mode''','''        let last = s.timer.flatMap { $0.kind == .rest ? s.step($0.setID) : nil }.flatMap { l in l.countsUp ? l.set.shownMeters.flatMap { m in l.set.actualSeconds.map { "\\(Fmt.distance(m, l.set.distanceUnit)) in \\(Fmt.clock($0))" } } : nil }
        // One long effort has no sets to count.
        let alone = step?.countsUp == true && step?.exercise.sets.count == 1
        return .init(mode'''),
('''position: step.map { "Set \\($0.number) of \\($0.exercise.sets.count)" } ?? "Open the app to finish",''','''position: step.map { alone ? "" : "Set \\($0.number) of \\($0.exercise.sets.count)" } ?? "Open the app to finish",'''),
('''$0.setID) : nil }, timerStart''','''$0.setID) : nil }, last: last, countsUp: step?.countsUp == true ? true : nil, timerStart'''),
('''s.timer?.pausedRemaining.map { Fmt.clock(Int($0.rounded(.up))) },''','''s.timer.flatMap { t in t.pausedElapsed.map { Fmt.clock(Int($0)) } ?? t.pausedRemaining.map { Fmt.clock(Int($0.rounded(.up))) } },'''),
('isTimed: step?.set.isHold ?? false','isTimed: step.map { $0.set.isHold || $0.countsUp } ?? false'),
])
ed('Widgets/SessionLiveActivity.swift',[
('''        case .rest: "Next: \\(state.upNext)"''','''        case .rest: state.last.map { "Last one: \\($0)" } ?? "Next: \\(state.upNext)"
        case .count: [state.position, state.target].filter { !$0.isEmpty }.joined(separator: ", ")'''),
('''        case .paused: "\\(state.position), paused"
        case .set: "\\(state.position), \\(state.target)"''','''        case .paused: [state.position, "paused"].filter { !$0.isEmpty }.joined(separator: ", ").capitalizedFirst
        case .set: [state.position, state.target].filter { !$0.isEmpty }.joined(separator: ", ")'''),
('''            else if state.isTiming,''','''            else if state.mode == .count, let a = state.timerStart { Text(timerInterval: a...a.addingTimeInterval(86_400), countsDown: false) }
            else if state.isTiming,'''),
('''.frame(maxWidth: size * 2.7, alignment: .trailing)
    }''','''.frame(maxWidth: size * (state.countsUp == true ? 3.6 : 2.7), alignment: .trailing)
    }'''),
('''                if state.isTimed { solid("Start timer",''','''                if state.isTimed { solid(state.countsUp == true ? "Start" : "Start timer",'''),
('''        case .paused:
            HStack(spacing: Space.s) { missed;''','''        case .count:
            HStack(spacing: Space.s) { pause("Pause"); solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .paused where state.countsUp == true:
            HStack(spacing: Space.s) { pause("Carry on"); solid("Done", "checkmark", MarkSetIntent(setID: state.setID, done: true)) }
        case .paused:
            HStack(spacing: Space.s) { missed;'''),
('''    private var missed: some View {''','''    private func pause(_ title: String) -> some View {
        Button(intent: PauseIntent()) {
            label(title, nil).overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(.white.opacity(0.8), style: Stroke.admit) }.contentShape(.rect)
        }
        .buttonStyle(.plain).frame(maxWidth: 112)
    }
    private var missed: some View {'''),
('''label(title, symbol).background(Cloth.teal.color, in''','''label(title, symbol).background(state.countsUp == true && state.cloth.isDeep ? state.cloth.color : Cloth.teal.color, in'''),
])
# Hands-free
ed('App/Voice/HandsFree.swift',[
('''        if step.set.isHold { return .hold }''','''        if step.set.isHold || step.countsUp { return .hold }'''),
('''        guard let said = Spoken.read(words, at: moment) else {''','''        // One of the other versions, by its name.
        if s.timer?.kind != .hold, s.timer?.kind != .count, let o = step.exercise.spokenChoice(words) {
            if o.id != step.exercise.using ?? ExerciseOption.planned {
                prefix = "\\(o.label)."
                _ = try? app.store.updateSession { $0.use(o.id, for: step.exercise.id) }
                follow(app.store.activeSession)
            }
            return
        }
        guard let said = Spoken.read(words, at: moment) else {'''),
('''            if s.timer?.kind == .hold { prefix''','''            if s.timer?.kind == .hold || s.timer?.kind == .count { prefix'''),
('''        case .start: try? app.store.updateSession { $0.startHold() }''','''        case .start: try? app.store.updateSession { $0.startTimer() }'''),
('''            guard t.kind == .rest else { return "Hold''','''            if t.kind == .count { return "Go. Say done when you finish." }
            guard t.kind == .rest else { return "Hold'''),
])
ed('App/Features/Session/Versions.swift',[('''    /// When to use''','''    /// The version they said, and nothing else: "easier", "with a chair", "as planned".
    func spokenChoice(_ words: String) -> ExerciseOption? {
        guard !(options ?? []).isEmpty else { return nil }
        func plain(_ s: String) -> String { s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ") }
        let said = plain(words)
        return choices.first { plain($0.label) == said }
    }
    /// When to use''')])
shutil.copy(P+'/DemoRoad.swift','App/Debug/DemoRoad.swift')
ed('App/Debug/DebugLaunch.swift',[('''        // `-long 1`: a plan''','''        if let r = arg("road") { DemoRoad.fill(app.store, r) }
        // `-set versions -sets 2 -screen rest`: one of the newer kinds of set, so many done, and resting or counting. `-so 6138` is how long it's been.
        if let k = arg("set") {
            DemoRoad.start(app.store, k)
            for _ in 0..<(Int(arg("sets") ?? "0") ?? 0) { if let c = app.store.activeSession?.current { try? app.store.updateSession { $0.mark(c.id, .done, seconds: c.countsUp ? 207 : nil); if $0.current != nil { $0.timer = nil } } } }
            let so = UserDefaults.standard.double(forKey: "so")
            if arg("screen") == "count" { try? app.store.updateSession { $0.startCount(now: .now.addingTimeInterval(-so)) } }
            if arg("screen") == "howfar" { try? app.store.updateSession { $0.startCount(now: .now.addingTimeInterval(-so)); $0.stopCount() } }
            if arg("screen") == "rest" { try? app.store.updateSession { $0.startRest(seconds: 90) } }
            app.showSession = true
            return
        }
        // `-long 1`: a plan''')])
shutil.copy(P+'/RoadTextTests.swift','Tests/RoadTextTests.swift')
