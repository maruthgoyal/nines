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
                            FoodPlanCard()
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text(p.title.label()).display(28).fixedSize(horizontal: false, vertical: true)
                                WholeName(p.title)
                                Folded(p.summary, Limit.summary).foregroundStyle(.inkSoft)
                            }
                            if !p.workouts.isEmpty { workouts(p.workouts) }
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
            .onCanvas().underBar()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Workout.self) { WorkoutDetail(id: $0.id) }
            .confirmationDialog("Go back to this plan?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }), titleVisibility: .visible, presenting: restoring) { v in
                Button("Use this plan") { try? app.store.restorePlan(v.id, byHand: true) }
            } message: { v in Text("Before: \(v.reason.glance(Limit.summary) ?? "a change your coach made"). What you've logged stays as it is.") }
        }
    }

    /// The next seven days, each as the block it will be.
    private var week: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            ScreenTitle("Next seven days").padding(.horizontal, Space.page)
            VStack(spacing: 10) { MealsRow(); RoadCard() }.padding(.horizontal, Space.page)
            // At the largest sizes a day is as tall as the screen, and needs to end somewhere.
            VStack(spacing: type >= .accessibility1 ? 20 : 1) {
                let days = (1..<8).map(Day.today.adding), ahead = days.map { app.store.planDay($0) }
                let quilt = ahead.contains(where: \.isRest) ? app.store.restCloths() : []
                ForEach(Array(zip(days, ahead)), id: \.0) { d, a in
                    ForEach(app.store.weekLines(above: d, in: days)) { line($0) }
                    day(d, a, quilt)
                }
            }
        }
    }

    /// A promise that can go on any day of the week, above the week it counts for.
    private func line(_ l: WeekLine) -> some View {
        Button { app.ask(l.ask) } label: {
            HStack(alignment: type >= .accessibility1 ? .firstTextBaseline : .center, spacing: Space.s) {
                Swatch(cloth: l.commitment.cloth ?? .teal, sewn: .open, size: 20)
                Text(l.text).font(.ui(.subheadline)).foregroundStyle(.inkSoft).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.page).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Asks your coach to pick days").accessibilityIdentifier("any-day-\(l.id)")
    }

    @ViewBuilder private func day(_ d: Day, _ ahead: PlanDay, _ quilt: [[Cloth]]) -> some View {
        let p = ahead.pieces, w = ahead.workout
        let name = ahead.title, detail = ahead.detail + (app.store.isChanged(d) ? ", changed by coach" : "")
        let big = type >= .accessibility1
        let cloth = Group {
            if ahead.isRest { SleeperCrop(days: quilt) }
            else { SmallDay(pieces: p, day: d, seam: 1.8, ahead: ahead.set).background(p.isEmpty ? Color.restCloth.opacity(0.5) : .clear) }
        }
        let row = HStack(alignment: big ? .top : .center, spacing: Space.l) {
            // As tall as the words, which decide the row's height.
            if big { Color.clear.frame(width: 74, height: 72) } else { cloth.frame(width: 74, height: 72) }
            VStack(alignment: .leading, spacing: Space.hair) {
                if big { Text(d.date.formatted(.dateTime.weekday(.wide))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
                Text(name).display(20)
                Text(detail.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if !big { Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
        }
        .background(alignment: .leading) { if big { cloth.frame(width: 74) } }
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
                            Text(w.title.label()).font(.ui(.headline))
                            Text([w.minutes.map(Fmt.minutes), w.focus?.glance(Limit.line)].compactMap { $0 }.joined(separator: ", ").tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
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
                                Folded(v.reason, Limit.summary, instead: "Changed the plan").font(.ui(.subheadline, .medium))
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
        if let w = app.store.workout(id) ?? app.store.plan?.sessions?.first(where: { PlannedSession.prefix + $0.id == id }).flatMap(app.store.workout(of:)) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(w.title.label()).display(30)
                        WholeName(w.title)
                        Text([w.minutes.map(Fmt.minutes), w.focus?.glance(Limit.line)].compactMap { $0 }.joined(separator: ", ").tied).foregroundStyle(.inkSoft)
                        if let f = w.focus, f.count > Limit.line { Folded(f, Limit.line).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                    .padding(.horizontal, Space.xs)
                    ForEach(w.blocks) { b in
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle(b.title.label(), detail: b.alternate ? "Alternate sets" : nil)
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
            .onCanvas()
            .fades().safeAreaInset(edge: .bottom, spacing: 0) { Button("Start workout") { app.start(w) }.buttonStyle(.cloth(app.store.commitments.first { $0.workoutID == w.id }?.cloth ?? .teal)).padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.m).pinned() }
            .underBar()
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Change this workout", systemImage: "square.and.pencil") { app.ask("In \(w.title.label()), I'd like to ") } } }
        }
    }

    private func row(_ e: Exercise) -> some View {
        Button { app.sheet = .movement(app.store.demo(e)?.id ?? e.name) } label: {
            HStack {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(e.name.label()).font(.ui(.headline))
                    Text(e.shape.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
                }
                Spacer()
                Image(systemName: "rotate.3d").foregroundStyle(.inkSoft)
            }
            .padding(Space.l).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Shows how to do it")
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
