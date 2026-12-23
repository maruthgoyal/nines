import SwiftUI

struct PlanView: View {
    @Environment(AppModel.self) private var app
    @State private var restoring: PlanVersion?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    if let p = app.store.plan {
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text(p.title).font(.display(.title)).fixedSize(horizontal: false, vertical: true)
                            Text(p.summary).foregroundStyle(.inkSoft)
                        }
                        .padding(.horizontal, Space.xs)
                        week
                        if !p.workouts.isEmpty { workouts(p.workouts) }
                        if let n = p.nutrition { nutrition(n) }
                        if !app.store.profile.goals.isEmpty { goals }
                        history
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            Text("No plan yet").font(.display(.title))
                            Text("Tell your coach what you're after and they'll put one together.").foregroundStyle(.inkSoft)
                            Button("Talk to your coach") { app.tab = .coach }.buttonStyle(.primary)
                        }
                    }
                }
                .padding(.horizontal, Space.l).padding(.top, Space.s).padding(.bottom, Space.xxl)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Plan").toolbarTitleDisplayMode(.inline)
            .toolbar {
                if app.store.plan != nil { ToolbarItem(placement: .topBarTrailing) { Button("Change something", systemImage: "square.and.pencil") { app.ask("I'd like to change ") } } }
            }
            .navigationDestination(for: Workout.self) { WorkoutDetail(id: $0.id) }
            .confirmationDialog("Go back to this plan?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible, presenting: restoring) { v in
                Button("Use this plan") { try? app.store.restorePlan(v.id) }
            } message: { v in Text("Before: \(v.reason). What you've logged stays as it is.") }
        }
    }

    /// Promises against the days of the week.
    private var week: some View {
        let active = app.store.commitments.filter { $0.isActive(on: .today) }
        let start = Day.today.weekStart
        let e = app.store.engine()
        return VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("This week")
            VStack(spacing: Space.l) {
                HStack(spacing: 0) {
                    Color.clear.frame(height: 1)
                    ForEach(0..<7, id: \.self) { i in
                        Text(String(Day.weekdayNames[i].prefix(1))).font(.ui(.caption, start.adding(i) == .today ? .bold : .regular)).foregroundStyle(start.adding(i) == .today ? .ink : .inkSoft).frame(width: 27)
                    }
                }
                ForEach(active) { c in
                    let o = Dictionary(e.occurrences(of: c, in: start...start.adding(6)).map { ($0.day, $0.outcome) }, uniquingKeysWith: { a, _ in a })
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: Space.hair) {
                            Text(c.title).font(.ui(.subheadline, .semibold)).lineLimit(2)
                            Text(c.schedule(on: .today)?.label ?? "").font(.ui(.caption)).foregroundStyle(.inkSoft).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(0..<7, id: \.self) { i in OutcomeMark(outcome: o[start.adding(i)], size: 14).frame(width: 27) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .card()
        }
    }

    private func workouts(_ w: [Workout]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Workouts")
            ForEach(w) { w in
                NavigationLink(value: w) {
                    HStack {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(w.title).font(.ui(.headline))
                            Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: " · ")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.ui(.subheadline, .semibold)).foregroundStyle(.inkFaint)
                    }
                    .card()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func nutrition(_ n: NutritionPlan) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Food")
            VStack(alignment: .leading, spacing: Space.l) {
                Text(n.summary)
                if !n.targets.isEmpty {
                    VStack(spacing: Space.s) {
                        ForEach(n.targets) { t in
                            HStack { Text(t.label).foregroundStyle(.inkSoft); Spacer(); Text(Self.target(t)).font(.ui(.headline)).monospacedDigit() }
                        }
                    }
                }
                if !n.guidelines.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(n.guidelines, id: \.self) { g in
                            HStack(alignment: .firstTextBaseline, spacing: Space.m) { Circle().fill(Color.inkSoft).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }; Text(g) }
                        }
                    }
                }
                ForEach(n.meals) { m in
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(m.title).font(.ui(.subheadline, .semibold))
                        if let d = m.detail { Text(d).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                }
            }
            .card()
        }
    }

    static func target(_ t: NutritionPlan.Target) -> String {
        switch (t.min, t.max) {
        case (let a?, let b?): "\(Fmt.number(a))–\(Fmt.number(b)) \(t.unit)"
        case (let a?, nil): "\(Fmt.number(a)) \(t.unit) or more"
        case (nil, let b?): "up to \(Fmt.number(b)) \(t.unit)"
        default: "–"
        }
    }

    private var goals: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Why you're doing it")
            VStack(alignment: .leading, spacing: Space.m) {
                ForEach(app.store.profile.goals) { g in
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(g.title).font(.ui(.headline))
                        if let w = g.why { Text(w).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                }
            }
            .card()
        }
    }

    @ViewBuilder private var history: some View {
        let v = app.store.planVersions.suffix(6).reversed()
        if !v.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("What changed")
                VStack(alignment: .leading, spacing: Space.m) {
                    ForEach(Array(v)) { v in
                        HStack {
                            VStack(alignment: .leading, spacing: Space.hair) {
                                Text(v.reason).font(.ui(.subheadline, .medium))
                                Text(v.date.formatted(.dateTime.day().month().hour().minute())).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                            }
                            Spacer()
                            Button("Go back") { restoring = v }.font(.ui(.subheadline, .semibold)).frame(minHeight: 44)
                        }
                    }
                }
                .card()
            }
        }
    }
}

extension Workout: Hashable { func hash(into h: inout Hasher) { h.combine(id) } }

struct WorkoutDetail: View {
    @Environment(AppModel.self) private var app
    let id: String

    var body: some View {
        if let w = app.store.workout(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(w.title).font(.display(.title))
                        Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.inkSoft)
                    }
                    .padding(.horizontal, Space.xs)
                    ForEach(w.blocks) { b in
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle(b.title, detail: b.alternate ? "Alternate sets" : nil)
                            VStack(spacing: 0) {
                                ForEach(Array(b.exercises.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Divider().padding(.leading, Space.l) }
                                    row(e)
                                }
                            }
                            .background(Color.surface, in: .corner(.card))
                        }
                    }
                }
                .padding(.horizontal, Space.l).padding(.bottom, Space.xl)
            }
            .background(Color.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { Button("Start workout") { app.start(w) }.buttonStyle(.primary).padding(.horizontal, Space.xl).padding(.bottom, Space.s) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Change this workout", systemImage: "square.and.pencil") { app.ask("In \(w.title), I'd like to ") } } }
        }
    }

    private func row(_ e: Exercise) -> some View {
        let m = MovementLibrary.movement(e.movement) ?? MovementLibrary.match(name: e.name)
        return Button { if let m { app.sheet = .movement(m.id) } } label: {
            HStack {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(e.name).font(.ui(.headline))
                    Text(e.shape).font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
                }
                Spacer()
                if m != nil { Image(systemName: "rotate.3d").foregroundStyle(.inkSoft) }
            }
            .padding(Space.l).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(m == nil).accessibilityHint(m == nil ? "No 3D demo" : "Opens the 3D demo")
    }
}

extension Exercise {
    /// "3 × 8–10 at 20 kg", or each set spelled out when they differ.
    var shape: String {
        guard let f = sets.first else { return "" }
        let same = sets.allSatisfy { $0.summary == f.summary }
        guard same else { return sets.map(\.summary).joined(separator: ", ") }
        let one = f.headline + (f.reps != nil && sets.count == 1 ? " reps" : "")
        return [sets.count > 1 ? "\(sets.count) × \(one)" : one, f.loadText.map { "at \($0)" }, f.side].compactMap { $0 }.joined(separator: " ")
    }
}
