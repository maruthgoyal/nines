import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        // Re-read the day now and then so the screen turns over by itself.
        TimelineView(.everyMinute) { _ in content(.today) }
    }

    private func content(_ today: Day) -> some View {
        let due = app.store.due(on: today)
        let training = due.filter { $0.commitment.isWorkout && $0.commitment.workoutID.flatMap(app.store.workout) != nil }
        let rest = due.filter { d in !training.contains { $0.commitment.id == d.commitment.id } }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    header(today)
                    ForEach(training, id: \.commitment.id) { t in WorkoutCard(workout: app.store.workout(t.commitment.workoutID!)!, commitment: t.commitment, outcome: t.outcome, day: today) }
                    if !rest.isEmpty {
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle(training.isEmpty ? "Today" : "Also today", detail: "\(rest.filter { if case .kept = $0.outcome { true } else { false } }.count) of \(rest.count)")
                            VStack(spacing: 0) {
                                ForEach(Array(rest.enumerated()), id: \.element.commitment.id) { i, d in
                                    if i > 0 { Divider().padding(.leading, 62) }
                                    PromiseRow(commitment: d.commitment, outcome: d.outcome, day: today)
                                }
                            }
                            .background(Color.surface, in: .corner(.card))
                        }
                    }
                    if due.isEmpty { Text("Nothing due today. Rest is part of it.").foregroundStyle(.inkSoft).card() }
                    BlankDay(day: today.adding(-1))
                    if app.store.plan?.nutrition != nil || !app.store.foods(on: today).isEmpty { FoodCard(day: today) }
                    HonestButton(day: today)
                }
                .padding(.horizontal, Space.l).padding(.top, Space.xs).padding(.bottom, Space.xxl)
            }
            .background(Color.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Settings", systemImage: "gearshape") { app.sheet = .settings } }
            }
            .toolbarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func header(_ today: Day) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if app.store.isDemo { DemoTag() }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(today.date.formatted(.dateTime.weekday(.wide))).font(.display(.largeTitle))
                    Text(today.date.formatted(.dateTime.day().month(.wide))).font(.ui(.title3)).foregroundStyle(.inkSoft)
                }
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                Spacer()
                if let r = app.store.engine().reliability().rate {
                    Button { app.tab = .progress } label: {
                        VStack(alignment: .trailing, spacing: 0) {
                            NinesText(rate: r, size: 30)
                            Text("reliable").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                    }
                    .buttonStyle(.plain).accessibilityHint("Opens progress")
                }
            }
            if let m = app.store.chat.last(where: { $0.role == .coach && !$0.text.isEmpty }), Day(containing: m.at) == today {
                Button { app.tab = .coach } label: {
                    HStack(alignment: .top, spacing: Space.s) {
                        Image(systemName: "bubble.left.fill").font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.top, Space.hair)
                        Text(m.text).multilineTextAlignment(.leading).lineLimit(3)
                        Spacer(minLength: 0)
                    }
                    .padding(Space.m).background(Color.surface, in: .corner(.bubble))
                }
                .buttonStyle(.plain).accessibilityHint("Opens the chat")
            }
        }
    }
}

private struct WorkoutCard: View {
    @Environment(AppModel.self) private var app
    let workout: Workout, commitment: Commitment, outcome: Occurrence.Outcome, day: Day

    private var running: Bool { app.store.activeSession?.workoutID == workout.id }
    private var hero: Movement? { workout.blocks.filter { $0.role == "main" }.flatMap(\.exercises).lazy.compactMap { MovementLibrary.movement($0.movement) }.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch outcome {
            case .pending: open
            default:
                HStack(spacing: Space.m) {
                    OutcomeMark(outcome: outcome, size: 30)
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(commitment.title).font(.ui(.headline))
                        Text(outcome.spoken).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                    }
                    Spacer()
                    Menu("Change", systemImage: "ellipsis") { LogMenu(commitment: commitment, day: day) }.labelStyle(.iconOnly).frame(width: 44, height: 44).foregroundStyle(.inkSoft)
                }
                .padding(Space.l)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.surface, in: .corner(.hero)).clipShape(.corner(.hero))
    }

    private var open: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let hero, !app.showSession { FigureView(movement: hero, interactive: false).frame(height: 210).allowsHitTesting(false) }
            VStack(alignment: .leading, spacing: Space.l) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(workout.title).font(.ui(.title2, .bold))
                        Text([workout.minutes.map { "\($0) min" }, workout.focus].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.inkSoft)
                    }
                    Spacer()
                    Menu("More", systemImage: "ellipsis") {
                        ForEach((app.store.plan?.workouts ?? []).filter { $0.id != workout.id }) { w in Button("Do \(w.title) instead") { app.start(w) } }
                        Divider()
                        LogMenu(commitment: commitment, day: day)
                    }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44).foregroundStyle(.inkSoft)
                }
                Button(running ? "Back to it" : "Start workout") { app.start(workout) }.buttonStyle(.primary)
            }
            .padding(Space.xl)
        }
    }
}

struct LogMenu: View {
    @Environment(AppModel.self) private var app
    let commitment: Commitment, day: Day

    var body: some View {
        Button("Kept", systemImage: "checkmark") { app.store.log(commitment.id, on: day, .kept); Haptics.success() }
        Button("Partly", systemImage: "circle.lefthalf.filled") { app.store.log(commitment.id, on: day, .partial, fraction: 0.5) }
        Button("Missed", systemImage: "circle") { app.store.log(commitment.id, on: day, .missed) }
        Button("Doesn't count today", systemImage: "minus") { app.store.log(commitment.id, on: day, .excused) }
        if app.store.entry(commitment.id, on: day) != nil { Button("Clear", systemImage: "xmark") { app.store.clearLog(commitment.id, on: day) } }
    }
}

/// Tap the circle to keep it, tap again to undo. Everything else is one level down.
struct PromiseRow: View {
    @Environment(AppModel.self) private var app
    let commitment: Commitment, outcome: Occurrence.Outcome, day: Day

    private var isKept: Bool { if case .kept(let f) = outcome { f >= 1 } else { false } }
    private var detail: String? {
        if let e = app.store.entry(commitment.id, on: day) {
            if e.source == "auto", let n = e.note { return "\(outcome.spoken), \(n) \(commitment.check.map { app.unit($0.metric) } ?? "")" }
            if !isKept { return outcome.spoken }
        }
        return commitment.detail
    }

    var body: some View {
        HStack(spacing: Space.m) {
            Button {
                if isKept { app.store.clearLog(commitment.id, on: day); Haptics.soft() } else { app.store.log(commitment.id, on: day, .kept); Haptics.success() }
            } label: {
                ZStack {
                    if isKept { Circle().fill(Color.accent); Image(systemName: "checkmark").font(.ui(.subheadline, .heavy)).foregroundStyle(.onAccent) }
                    else if outcome == .pending { Circle().strokeBorder(Color.inkGhost, lineWidth: Stroke.line) }
                    else { OutcomeMark(outcome: outcome, size: 28) }
                }
                .frame(width: 32, height: 32).frame(width: 44, height: 52).contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel(commitment.title).accessibilityValue(outcome.spoken).accessibilityHint(isKept ? "Undo" : "Mark as kept")
            Menu { LogMenu(commitment: commitment, day: day) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(commitment.title).font(.ui(.headline)).foregroundStyle(.ink)
                        if let detail { Text(detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft).multilineTextAlignment(.leading) }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "ellipsis").font(.ui(.subheadline)).foregroundStyle(.inkFaint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, Space.s).padding(.trailing, Space.l).padding(.vertical, Space.s)
        .animation(.quick, value: isKept)
    }
}

extension AppModel {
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

/// Yesterday's silence, two taps from being the truth.
private struct BlankDay: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        let blanks = app.store.due(on: day).filter { $0.outcome == .unlogged }
        if !blanks.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("Yesterday's blanks")
                VStack(spacing: Space.m) {
                    ForEach(blanks, id: \.commitment.id) { b in
                        HStack(spacing: Space.s) {
                            Text(b.commitment.title).font(.ui(.headline))
                            Spacer()
                            small("Missed") { app.store.log(b.commitment.id, on: day, .missed); Haptics.soft() }
                            small("Kept") { app.store.log(b.commitment.id, on: day, .kept); Haptics.success() }
                        }
                    }
                }
                .card(Space.l)
            }
            .animation(.quick, value: blanks.count)
        }
    }
    private func small(_ t: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(t).font(.ui(.subheadline, .semibold)).padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.raised, in: .capsule) }.buttonStyle(.plain)
    }
}

private struct FoodCard: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        let foods = app.store.foods(on: day), totals = app.store.nutrients(on: day)
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Food")
            VStack(alignment: .leading, spacing: Space.l) {
                if let targets = app.store.plan?.nutrition?.targets, !targets.isEmpty, !foods.isEmpty {
                    ForEach(targets.prefix(4)) { t in TargetBar(target: t, value: totals[t.key] ?? 0) }
                }
                ForEach(foods) { f in FoodRow(food: f) }
                Button { app.sheet = .food } label: { Label("Add food", systemImage: "camera.fill") }.buttonStyle(.quiet)
            }
            .card()
        }
    }
}

private struct FoodRow: View {
    @Environment(AppModel.self) private var app
    let food: FoodEntry
    var body: some View {
        HStack(spacing: Space.m) {
            if let a = food.attachmentID { AttachmentThumb(attachment: Attachment(id: a, kind: .image, name: food.title, mime: "image/jpeg"), size: 44) }
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(food.title).font(.ui(.subheadline, .medium))
                Text([food.nutrients["kcal"].map { "\(food.estimated ? "about " : "")\(Fmt.number($0.rounded())) kcal" }, food.nutrients["protein_g"].map { "\(Fmt.number($0.rounded())) g protein" }].compactMap { $0 }.joined(separator: ", "))
                    .font(.ui(.footnote)).foregroundStyle(.inkSoft).monospacedDigit()
            }
            Spacer()
            Menu("More", systemImage: "ellipsis") {
                Button("Ask coach to fix it") { app.ask("About the \(food.title) I logged: ") }
                Button("Remove", role: .destructive) { app.store.deleteFood(food.id) }
            }
            .labelStyle(.iconOnly).frame(width: 44, height: 36).foregroundStyle(.inkFaint)
        }
    }
}

struct TargetBar: View {
    let target: NutritionPlan.Target, value: Double

    private var goal: Double { target.min ?? target.max ?? 1 }
    private var range: String {
        switch (target.min, target.max) {
        case (let a?, let b?): "\(Fmt.number(a))–\(Fmt.number(b))"
        case (let a?, nil): Fmt.number(a)
        case (nil, let b?): "under \(Fmt.number(b))"
        default: ""
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(target.label).font(.ui(.subheadline, .medium))
                Spacer()
                Text("\(Fmt.number(value.rounded())) of \(range) \(target.unit)").font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
            }
            GeometryReader { g in
                Capsule().fill(Color.raised)
                Capsule().fill(Color.ink).frame(width: max(6, g.size.width * min(1, value / max(goal, 1))))
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// One tap. No form, no lecture.
private struct HonestButton: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        Group {
            if app.store.honestDays[day] != nil {
                HStack {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text("Logged. Good on you.").font(.ui(.headline))
                        Text("The rest of today still counts.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                    }
                    Spacer()
                    Button("Undo") { app.store.undoFuckedUp(on: day) }.font(.ui(.subheadline, .semibold)).frame(minWidth: 44, minHeight: 44)
                }
                .card()
            } else {
                Button { app.fuckedUp() } label: {
                    Text("I fucked up today").font(.ui(.headline)).foregroundStyle(.ink).frame(maxWidth: .infinity, minHeight: 56)
                        .overlay { Capsule().strokeBorder(Color.inkGhost, lineWidth: Stroke.fine) }.contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityHint("Logs today's food promises as an honest miss")
            }
        }
        .animation(.quick, value: app.store.honestDays[day] == nil)
    }
}
