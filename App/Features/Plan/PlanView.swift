import SwiftUI

struct PlanView: View {
    @Environment(AppModel.self) private var app
    @State private var restoring: PlanVersion?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if let p = app.store.plan {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(p.title).font(.display(.title)).fixedSize(horizontal: false, vertical: true)
                            Text(p.summary).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                        week
                        if !p.workouts.isEmpty { workouts(p.workouts) }
                        if let n = p.nutrition { nutrition(n) }
                        if !app.store.profile.goals.isEmpty { goals }
                        history
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("No plan yet").font(.display(.title))
                            Text("Tell your coach what you're after and they'll put one together.").foregroundStyle(.secondary)
                            Button("Talk to your coach") { app.tab = .coach }.buttonStyle(.primary)
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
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
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("This week")
            VStack(spacing: 16) {
                HStack(spacing: 0) {
                    Color.clear.frame(height: 1)
                    ForEach(0..<7, id: \.self) { i in
                        Text(String(Day.weekdayNames[i].prefix(1))).font(.caption.weight(start.adding(i) == .today ? .bold : .regular)).foregroundStyle(start.adding(i) == .today ? .primary : .secondary).frame(width: 27)
                    }
                }
                ForEach(active) { c in
                    let o = Dictionary(e.occurrences(of: c, in: start...start.adding(6)).map { ($0.day, $0.outcome) }, uniquingKeysWith: { a, _ in a })
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                            Text(c.schedule(on: .today)?.label ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Workouts")
            ForEach(w) { w in
                NavigationLink(value: w) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(w.title).font(.headline)
                            Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .card()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func nutrition(_ n: NutritionPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Food")
            VStack(alignment: .leading, spacing: 18) {
                Text(n.summary)
                if !n.targets.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(n.targets) { t in
                            HStack { Text(t.label).foregroundStyle(.secondary); Spacer(); Text(Self.target(t)).font(.headline).monospacedDigit() }
                        }
                    }
                }
                if !n.guidelines.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(n.guidelines, id: \.self) { g in
                            HStack(alignment: .firstTextBaseline, spacing: 12) { Circle().fill(Color.secondary).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 3 }; Text(g) }
                        }
                    }
                }
                ForEach(n.meals) { m in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.title).font(.subheadline.weight(.semibold))
                        if let d = m.detail { Text(d).font(.subheadline).foregroundStyle(.secondary) }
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
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Why you're doing it")
            VStack(alignment: .leading, spacing: 14) {
                ForEach(app.store.profile.goals) { g in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(g.title).font(.headline)
                        if let w = g.why { Text(w).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
            .card()
        }
    }

    @ViewBuilder private var history: some View {
        let v = app.store.planVersions.suffix(6).reversed()
        if !v.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("What changed")
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(v)) { v in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(v.reason).font(.subheadline.weight(.medium))
                                Text(v.date.formatted(.dateTime.day().month().hour().minute())).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Go back") { restoring = v }.font(.subheadline.weight(.semibold)).frame(minHeight: 44)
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
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(w.title).font(.display(.title))
                        Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    ForEach(w.blocks) { b in
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(b.title, detail: b.alternate ? "Alternate sets" : nil)
                            VStack(spacing: 0) {
                                ForEach(Array(b.exercises.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Divider().padding(.leading, 18) }
                                    row(e)
                                }
                            }
                            .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
                        }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 24)
            }
            .background(Color.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { Button("Start workout") { app.start(w) }.buttonStyle(.primary).padding(.horizontal, 20).padding(.bottom, 10) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Change this workout", systemImage: "square.and.pencil") { app.ask("In \(w.title), I'd like to ") } } }
        }
    }

    private func row(_ e: Exercise) -> some View {
        let m = MovementLibrary.movement(e.movement) ?? MovementLibrary.match(name: e.name)
        return Button { if let m { app.sheet = .movement(m.id) } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.name).font(.headline)
                    Text(e.shape).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if m != nil { Image(systemName: "rotate.3d").foregroundStyle(.secondary) }
            }
            .padding(18).contentShape(.rect)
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
