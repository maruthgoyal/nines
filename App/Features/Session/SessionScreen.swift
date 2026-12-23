import Combine
import SwiftUI

/// One thing at a time: this exercise, this set, done or missed.
struct SessionScreen: View {
    @Environment(AppModel.self) private var app
    @State private var showList = false
    @State private var finished: Session?
    @State private var confirmEnd = false

    var body: some View {
        @Bindable var app = app
        ZStack {
            Color.canvas.ignoresSafeArea()
            if let f = finished { SessionSummary(session: f) { app.showSession = false } }
            else if let s = app.store.activeSession { live(s) }
            else { Color.clear.onAppear { end() } }
        }
        .animation(.standard, value: finished?.id)
        .sheet(item: $app.sheet) { SheetContent(sheet: $0) }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in app.tick() }
    }

    /// The coach can finish or discard the session too, so check history before closing.
    private func end() {
        if let last = app.store.sessions.last, let at = last.endedAt, at.timeIntervalSinceNow > -10 { finished = last } else { app.showSession = false }
    }

    @ViewBuilder private func live(_ s: Session) -> some View {
        VStack(spacing: 0) {
            header(s)
            SetBar(session: s).padding(.horizontal, Space.xl).padding(.top, Space.xs)
            if let step = s.current { StepView(session: s, step: step).id(step.exercise.id).transition(.opacity) } else { AllDone(session: s, finish: finish) }
        }
        .animation(.standard, value: s.current?.exercise.id)
        .sheet(isPresented: $showList) { SessionList(finish: { showList = false; finish() }) }
        .confirmationDialog("End this workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("Finish and log it") { finish() }
            Button("Discard it", role: .destructive) { app.store.discardSession(); app.showSession = false }
        } message: { Text("\(s.doneCount) of \(s.totalCount) sets done.") }
    }

    private func header(_ s: Session) -> some View {
        HStack {
            Button { app.showSession = false } label: { Image(systemName: "chevron.down").frame(width: 44, height: 44).contentShape(.circle) }.accessibilityLabel("Minimise")
            Spacer()
            VStack(spacing: Space.hair) {
                Text(s.title).font(.ui(.headline)).lineLimit(1)
                Text(timerInterval: s.startedAt...Date.distantFuture, countsDown: false).font(.ui(.caption)).foregroundStyle(.inkSoft).monospacedDigit().multilineTextAlignment(.center)
            }
            Spacer()
            Menu {
                Button("All exercises", systemImage: "list.bullet") { showList = true }
                if s.steps.contains(where: { $0.set.finishedAt != nil }) { Button("Undo last set", systemImage: "arrow.uturn.backward") { try? app.store.updateSession { $0.undo() } } }
                Button("Form check", systemImage: "video") { app.sheet = .formCheck(exercise: s.current?.exercise.name) }
                Button("End workout", systemImage: "flag.checkered") { confirmEnd = true }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.circle) }.accessibilityLabel("More")
        }
        .font(.ui(.headline)).foregroundStyle(.ink).padding(.horizontal, Space.m)
    }

    private func finish() {
        guard let s = try? app.store.finishSession() else { return }
        Haptics.success()
        finished = s
    }
}

/// Every set as one segment, grouped by block.
struct SetBar: View {
    let session: Session

    var body: some View {
        let steps = session.steps, now = session.current?.id
        HStack(spacing: Space.s) {
            ForEach(session.blocks) { b in
                let mine = steps.filter { $0.block.id == b.id }
                HStack(spacing: 2.5) {
                    ForEach(mine) { s in
                        Capsule().fill(s.set.status == .done ? Color.accent : s.id == now ? .ink : s.set.status == .missed ? .inkGhost : Color.hairline).frame(height: 5)
                    }
                }
                .layoutPriority(Double(mine.count))
            }
        }
        .accessibilityElement().accessibilityLabel("\(session.doneCount) of \(session.totalCount) sets done, \(session.missedCount) missed")
    }
}

private struct StepView: View {
    @Environment(AppModel.self) private var app
    let session: Session
    let step: Session.Step
    @State private var reps: Int?
    @State private var weight: Double?

    private var set: WorkSet { step.set }
    private var hold: Session.SetTimer? { session.timer.flatMap { $0.kind == .hold && $0.setID == step.id ? $0 : nil } }
    private var rest: Session.SetTimer? { session.timer.flatMap { $0.kind == .rest ? $0 : nil } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { g in ExerciseDemo(exercise: step.exercise, height: g.size.height) }.frame(minHeight: 150)

            VStack(spacing: Space.xs) {
                Text(step.block.title).font(.ui(.subheadline, .medium)).foregroundStyle(.inkSoft)
                Text(step.exercise.name).font(.ui(.title2, .bold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
                if let c = step.exercise.cue ?? step.block.note { Text(c).foregroundStyle(.inkSoft).multilineTextAlignment(.center) }
            }
            .padding(.horizontal, Space.xl)

            Group {
                if let rest { RestDial(timer: rest) } else if let hold { HoldDial(timer: hold) } else { target }
            }
            .frame(height: 176).frame(maxWidth: .infinity)

            actions.padding(.horizontal, Space.xl)
            footer.padding(.horizontal, Space.xl).padding(.top, Space.s).padding(.bottom, Space.s)
        }
        .onChange(of: step.id) { reps = nil; weight = nil }
    }

    // MARK: The target

    private var target: some View {
        VStack(spacing: Space.s) {
            Text(["Set \(step.number) of \(step.exercise.sets.count)", set.side, set.reps == nil ? nil : set.label, set.rpe.map { "RPE \(Fmt.number($0))" }].compactMap { $0 }.joined(separator: " · "))
                .font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
            HStack(spacing: Space.xxl) {
                if set.reps != nil {
                    Adjuster(value: reps.map(String.init) ?? set.headline, unit: "reps", down: { reps = max(0, (reps ?? set.reps!) - 1) }, up: { reps = (reps ?? set.reps!) + 1 })
                } else {
                    Text(set.headline).font(.display(.largeTitle)).monospacedDigit()
                }
                if let w = set.weight, w > 0 {
                    let unit = set.weightUnit ?? "kg", jump = unit == "lb" ? 5 : 2.5
                    Adjuster(value: Fmt.number(weight ?? w), unit: unit, down: { weight = max(0, (weight ?? w) - jump) }, up: { weight = (weight ?? w) + jump })
                }
            }
            if let last = lastTime { Text(last).font(.ui(.footnote)).foregroundStyle(.inkSoft).monospacedDigit() }
        }
    }

    private var lastTime: String? {
        let sets = app.store.lastSets(named: step.exercise.name)
        guard !sets.isEmpty else { return nil }
        return "Last time \(sets[min(step.number - 1, sets.count - 1)].summary)"
    }

    // MARK: Buttons

    @ViewBuilder private var actions: some View {
        if rest != nil {
            HStack(spacing: Space.m) {
                Button("+30s") { try? app.store.updateSession { $0.extendTimer(by: 30) } }.buttonStyle(.quiet).frame(width: 110)
                Button("Skip rest") { try? app.store.updateSession { $0.timer = nil } }.buttonStyle(.primary)
            }
        } else if let hold {
            HStack(spacing: Space.m) {
                Button(hold.pausedRemaining == nil ? "Pause" : "Resume") { try? app.store.updateSession { hold.pausedRemaining == nil ? $0.pauseTimer() : $0.resumeTimer() } }.buttonStyle(.quiet)
                Button("Stop here") { try? app.store.updateSession { $0.stopHold() }; Haptics.tap() }.buttonStyle(.primary)
            }
        } else {
            HStack(spacing: Space.m) {
                Button("Missed") { app.mark(step.id, .missed, reps: reps, weight: weight) }.buttonStyle(.quiet).frame(width: 120)
                if set.isHold {
                    Button { Haptics.tap(); try? app.store.updateSession { $0.startHold() } } label: { Label("Start \(set.headline)", systemImage: "play.fill") }.buttonStyle(.primary)
                } else {
                    Button { app.mark(step.id, .done, reps: reps, weight: weight) } label: { Label("Done", systemImage: "checkmark") }.buttonStyle(.primary)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let n = rest != nil ? session.current : session.next {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text("Next").font(.ui(.caption)).foregroundStyle(.inkSoft)
                    Text(n.exercise.id == step.exercise.id ? "Set \(n.number), \(n.set.summary)" : n.exercise.name).font(.ui(.subheadline, .medium)).lineLimit(1)
                }
            } else { Text("Last set").font(.ui(.subheadline, .medium)).foregroundStyle(.inkSoft) }
            Spacer()
            Button { app.sheet = .sessionChat } label: {
                Label("Coach", systemImage: "bubble.left.fill").font(.ui(.subheadline, .semibold)).padding(.horizontal, Space.l).frame(minHeight: 44)
            }
            .foregroundStyle(.ink).floating(.capsule)
        }
        .frame(minHeight: 48)
    }
}

private struct Adjuster: View {
    let value: String, unit: String
    let down: () -> Void, up: () -> Void

    var body: some View {
        VStack(spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(value).font(.display(.largeTitle)).monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
                Text(unit).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            HStack(spacing: 0) {
                step("minus", down)
                Divider().frame(height: 18)
                step("plus", up)
            }
            .background(Color.raised, in: .capsule)
        }
        .animation(.quick, value: value)
        .accessibilityElement(children: .ignore).accessibilityLabel(unit).accessibilityValue(value)
        .accessibilityAdjustableAction { $0 == .increment ? up() : down() }
    }
    private func step(_ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button { Haptics.soft(); run() } label: { Image(systemName: symbol).font(.ui(.subheadline, .semibold)).frame(width: 52, height: 40).contentShape(.rect) }.buttonStyle(.plain)
    }
}

private struct RestDial: View {
    let timer: Session.SetTimer
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: timer.pausedRemaining != nil)) { t in
            Dial(fraction: timer.remaining(at: t.date) / max(timer.length, 1), text: Fmt.clock(Int(timer.remaining(at: t.date).rounded(.up))), caption: "Rest", color: .ink)
        }
    }
}

private struct HoldDial: View {
    let timer: Session.SetTimer
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: timer.pausedRemaining != nil)) { t in
            let lead = timer.startedAt.timeIntervalSince(t.date)
            if lead > 0, timer.pausedRemaining == nil {
                Dial(fraction: 1, text: "\(Int(lead.rounded(.up)))", caption: "Get set", color: .inkSoft)
            } else {
                Dial(fraction: timer.remaining(at: t.date) / max(timer.length, 1), text: Fmt.clock(Int(min(timer.remaining(at: t.date), timer.length).rounded(.up))), caption: timer.pausedRemaining == nil ? "Hold" : "Paused", color: .accent)
            }
        }
    }
}

private struct Dial: View {
    let fraction: Double, text: String, caption: String, color: Color
    var body: some View {
        ZStack {
            Circle().stroke(Color.hairline, lineWidth: Stroke.dial)
            Circle().trim(from: 0, to: min(max(fraction, 0), 1)).stroke(color, style: .init(lineWidth: Stroke.dial, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(text).font(.display(.largeTitle)).monospacedDigit()
                Text(caption).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
        }
        .frame(width: 154, height: 154).accessibilityElement(children: .combine)
    }
}

private struct AllDone: View {
    let session: Session
    let finish: () -> Void
    var body: some View {
        VStack(spacing: Space.m) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.icon(72)).foregroundStyle(Color.accent)
            Text("That's everything").font(.display(.title))
            Text("\(session.doneCount) of \(session.totalCount) sets done").foregroundStyle(.inkSoft).monospacedDigit()
            Spacer()
            Button("Finish workout", action: finish).buttonStyle(.primary)
        }
        .padding(Space.xl)
    }
}

private struct SessionList: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let finish: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if let s = app.store.activeSession {
                    ForEach(s.blocks) { b in
                        Section(b.title) {
                            ForEach(b.exercises) { e in
                                VStack(alignment: .leading, spacing: Space.s) {
                                    Text(e.name).font(.ui(.headline))
                                    FlowLayout {
                                        ForEach(e.sets) { set in
                                            Button {
                                                if set.status == .pending { try? app.store.updateSession { $0.focus = set.id; $0.timer = nil }; dismiss() }
                                                else { try? app.store.updateSession { $0.mark(set.id, .pending); $0.focus = set.id }; dismiss() }
                                            } label: {
                                                Text(set.summary).font(.ui(.subheadline, .medium)).monospacedDigit().strikethrough(set.status == .missed)
                                                    .foregroundStyle(set.status == .done ? Color.onAccent : set.status == .missed ? .inkSoft : .ink)
                                                    .padding(.horizontal, Space.m).frame(minHeight: 36).background(set.status == .done ? Color.accent : Color.raised, in: .capsule)
                                            }
                                            .buttonStyle(.plain).accessibilityHint(set.status == .pending ? "Go to this set" : "Mark as not done")
                                        }
                                    }
                                }
                                .padding(.vertical, Space.xs)
                            }
                        }
                    }
                    Section { Button("Finish workout", action: finish) }
                }
            }
            .navigationTitle("Exercises").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct SessionSummary: View {
    @Environment(AppModel.self) private var app
    let session: Session
    let close: () -> Void
    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Spacer()
            Image(systemName: "checkmark").font(.icon(44, .heavy)).foregroundStyle(.onAccent).frame(width: 96, height: 96).background(Color.accent, in: .circle)
                .scaleEffect(appeared ? 1 : 0.4).opacity(appeared ? 1 : 0)
            Text(session.credit == .kept ? "Promise kept." : "You showed up.").font(.display(.largeTitle))
            VStack(spacing: 0) {
                stat("Sets done", "\(session.doneCount) of \(session.totalCount)")
                Divider()
                stat("Time", Fmt.duration(Int((session.endedAt ?? .now).timeIntervalSince(session.startedAt))))
                if session.volume > 0 { Divider(); stat("Moved", "\(Fmt.number(session.volume)) \(app.store.profile.weightUnit)") }
                if let r = app.store.engine().reliability().rate { Divider(); stat("Last 28 days", Fmt.percent(r)) }
            }
            .card()
            if let line = app.store.chat.last(where: { $0.at > session.endedAt ?? .now && $0.role == .coach && !$0.text.isEmpty }) { Bubble(text: line.text, mine: false).transition(.move(edge: .bottom).combined(with: .opacity)) }
            Spacer()
            Button("Close", action: close).buttonStyle(.primary)
        }
        .padding(Space.xl)
        .onAppear { withAnimation(.celebrate) { appeared = true } }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        HStack { Text(t).foregroundStyle(.inkSoft); Spacer(); Text(v).font(.ui(.headline)).monospacedDigit() }.padding(.vertical, Space.m)
    }
}
