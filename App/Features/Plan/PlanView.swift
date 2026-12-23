import SwiftUI

struct PlanView: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(AppModel.self) private var app
    @State private var restoring: PlanVersion?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    if let p = app.store.plan {
                        week
                        VStack(alignment: .leading, spacing: Space.xxl) {
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text(p.title).display(28).fixedSize(horizontal: false, vertical: true)
                                Text(p.summary).foregroundStyle(.inkSoft)
                            }
                            if !p.workouts.isEmpty { workouts(p.workouts) }
                            if let n = p.nutrition { nutrition(n) }
                            if !app.store.profile.goals.isEmpty { goals }
                            history
                            Button("Change something") { app.ask("I'd like to change ") }.buttonStyle(.quiet)
                        }
                        .padding(.horizontal, Space.page)
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            ScreenTitle("No plan yet")
                            Text("Tell your coach what you're after and they'll put one together.").foregroundStyle(.inkSoft)
                            Button("Talk to your coach") { app.tab = .coach }.buttonStyle(.primary)
                        }
                        .padding(.horizontal, Space.page)
                    }
                }
                .padding(.top, Space.s).padding(.bottom, Space.xxl)
            }
            .background(Color.canvas.ignoresSafeArea())
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Workout.self) { WorkoutDetail(id: $0.id) }
            .confirmationDialog("Go back to this plan?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible, presenting: restoring) { v in
                Button("Use this plan") { try? app.store.restorePlan(v.id) }
            } message: { v in Text("Before: \(v.reason). What you've logged stays as it is.") }
        }
    }

    /// The next seven days, each as the block it will be.
    private var week: some View {
        let recent = app.store.planVersions.last.flatMap { $0.date > .now.addingTimeInterval(-7 * 86400) ? $0.reason : nil }
        return VStack(alignment: .leading, spacing: Space.l) {
            ScreenTitle("Next seven days").padding(.horizontal, Space.page)
            if let recent { CoachTexts(texts: [recent]).padding(.horizontal, Space.l) }
            VStack(spacing: 1) { ForEach(1..<8, id: \.self) { day(Day.today.adding($0)) } }
        }
    }

    @ViewBuilder private func day(_ d: Day) -> some View {
        let p = app.store.pieces(on: d), w = p.lazy.compactMap { $0.commitment.workoutID }.compactMap(app.store.workout).first
        let name = w?.title ?? (p.isEmpty ? "Nothing due" : p.first { $0.commitment.isWorkout }?.commitment.title ?? "Rest from training")
        let detail = (p.isEmpty ? "A day off" : "\(p.count) promise\(p.count == 1 ? "" : "s")") + (app.store.isChanged(d) ? ", changed by coach" : "")
        let big = type >= .accessibility1
        let row = HStack(alignment: big ? .top : .center, spacing: Space.l) {
            SmallDay(pieces: p, day: d, seam: 1.8, ahead: true).frame(width: 74, height: 72).background(p.isEmpty ? Color.restCloth.opacity(0.5) : .clear)
            VStack(alignment: .leading, spacing: Space.hair) {
                if big { Text(d.date.formatted(.dateTime.weekday(.wide))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
                Text(name).display(20)
                Text(detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !big { Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
        }
        .padding(.trailing, Space.page).contentShape(.rect).accessibilityElement(children: .combine)
        if let w { NavigationLink(value: w) { row }.buttonStyle(.plain) } else { row }
    }

    private func workouts(_ w: [Workout]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Workouts")
            ForEach(w) { w in
                NavigationLink(value: w) {
                    HStack(spacing: Space.m) {
                        SmallCabin(cabin: Session(workout: w).cabin).frame(width: 48, height: 48)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Text(w.title).font(.ui(.headline))
                            Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: ", ")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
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
                        Text(w.title).display(30)
                        Text([w.minutes.map { "\($0) min" }, w.focus].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.inkSoft)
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
            .safeAreaInset(edge: .bottom) { Button("Start workout") { app.start(w) }.buttonStyle(.cloth(app.store.commitments.first { $0.workoutID == w.id }?.cloth ?? .teal)).padding(.horizontal, Space.page).padding(.bottom, Space.s) }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Change this workout", systemImage: "square.and.pencil") { app.ask("In \(w.title), I'd like to ") } } }
        }
    }

    private func row(_ e: Exercise) -> some View {
        let m = e.demo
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
