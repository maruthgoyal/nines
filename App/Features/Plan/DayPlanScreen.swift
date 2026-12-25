import SwiftUI

/// One day: its block, a row for each promise, and what's to eat.
struct DayPlanScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let day: Day
    @State private var changing: PlannedMeal?
    @State private var cooking: MealsScreen.Cooking?
    @State private var problem: String?
    /// Nothing breathes under another page.
    @State private var onTop = false

    private var big: Bool { type >= .accessibility1 }

    var body: some View {
        let plan = app.store.dayPlan(day)
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                heading(plan).padding(.horizontal, Space.page)
                if plan.ahead.isRest {
                    Sleeper(days: app.store.restCloths(), isShown: onTop && app.tab == .plan && !app.showSession && app.sheet == nil && app.openPrep == nil, low: big)
                    Text("Nothing due").display(26, .bold, most: 40).padding(.horizontal, Space.page).accessibilityIdentifier("day-rest")
                } else {
                    if !plan.rows.isEmpty { block(plan) }
                    due(plan).padding(.horizontal, Space.page)
                }
                if let p = app.store.mealPlan, !plan.meals.isEmpty { meals(p, plan.meals).padding(.horizontal, Space.page) }
                Button("Change this day") { app.ask("\(day.said()), I'd like to ") }.buttonStyle(.quiet).padding(.horizontal, Space.page).accessibilityIdentifier("change-day")
            }
            .padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
        .onAppear { onTop = true }.onDisappear { onTop = false }
        .sheet(item: $changing) { m in if let p = app.store.mealPlan { MealSwap(planID: p.id, mealID: m.id).environment(app) } }
        .fullScreenCover(item: $cooking) { PrepScreen(prepID: $0.id).environment(app) }
    }

    private func heading(_ plan: DayPlan) -> some View {
        let n = plan.rows.count, date = day.date.formatted(.dateTime.month(.abbreviated).day())
        // A rest day says it below its drawing.
        let line = date + (n > 0 ? ", \(n)\u{a0}promise\(n == 1 ? "" : "s")" : plan.ahead.isRest ? "" : ", nothing due") + (app.store.isChanged(day) ? ", changed by coach" : "")
        return VStack(alignment: .leading, spacing: 0) {
            BackButton { dismiss() }
            Text(day.date.formatted(.dateTime.weekday(.wide))).display(32).accessibilityAddTraits(.isHeader).accessibilityIdentifier("day-title")
            Text(line).foregroundStyle(.inkSoft).padding(.top, Space.xs).accessibilityIdentifier("day-count")
        }
    }

    /// The row's block, larger. A piece opens what its row opens.
    private func block(_ plan: DayPlan) -> some View {
        SmallDay(pieces: plan.ahead.pieces, day: day, seam: 2.4, ahead: plan.ahead.set)
            .overlay {
                Patchwork(items: plan.ahead.pieces, key: day.key) { _, p, o in
                    if let row = plan.rows.first(where: { $0.id == p.id }) {
                        NavigationLink(value: row.page) { Color.clear.contentShape(o.path) }.buttonStyle(.plain)
                    }
                }
            }
            // The words come first where there's little room.
            .containerRelativeFrame(.vertical) { h, _ in big ? 96 : h < 640 ? 130 : 210 }
            // The rows below say all of this.
            .accessibilityHidden(true)
    }

    @ViewBuilder private func due(_ plan: DayPlan) -> some View {
        if plan.rows.isEmpty, plan.weekly.isEmpty { Text("Nothing planned yet.").foregroundStyle(.inkSoft) }
        else {
            VStack(spacing: 0) {
                if plan.weeklyFirst { weekly(plan); if !plan.weekly.isEmpty, !plan.rows.isEmpty { Divider().padding(.leading, Space.l) } }
                ForEach(Array(plan.rows.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { Divider().padding(.leading, Space.l) }
                    NavigationLink(value: r.page) { row(r) }.buttonStyle(.plain).accessibilityIdentifier("due-\(r.id)")
                }
                if !plan.weeklyFirst, !plan.weekly.isEmpty { Divider().padding(.leading, Space.l); weekly(plan) }
            }
            .background(Color.surface, in: .corner(.card))
        }
    }

    private func weekly(_ plan: DayPlan) -> some View { ForEach(plan.weekly) { WeekLineRow(line: $0, inCard: true).padding(.vertical, Space.xs) } }

    private func row(_ r: DayPlan.Row) -> some View {
        // Once a day has begun, what happened says more than what was planned.
        let line = r.piece.outcome == .pending ? r.line : app.said(r.piece, on: day)
        let swatch = Swatch(cloth: r.piece.cloth, sewn: plan(r) ? .kept : Sewn(r.piece.outcome), size: 32)
        return HStack(spacing: Space.m) {
            if !big { swatch }
            VStack(alignment: .leading, spacing: Space.hair) {
                // Above large text, so the words get the width.
                if big { swatch.padding(.bottom, Space.xs) }
                Text(r.title).font(.ui(.headline))
                if let line { Text(line.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit() }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.icon(15, .semibold)).foregroundStyle(.inkFaint)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.m).frame(minHeight: 60).contentShape(.rect).accessibilityElement(children: .combine)
    }
    /// A workout that's set is in full colour, like its piece.
    private func plan(_ r: DayPlan.Row) -> Bool { r.piece.outcome == .pending && app.store.planDay(day).set.contains(r.id) }

    private func meals(_ p: MealPlan, _ meals: [PlannedMeal]) -> some View {
        let check = p.checked(app.store.avoids)
        return VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Meals")
            if let problem { Text(problem).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            VStack(spacing: 0) {
                ForEach(Array(meals.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Divider().padding(.leading, Space.l) }
                    MealRow(plan: p, meal: m, no: m.isWaiting ? FoodCheck.warning(check.meal(m)) : nil, change: { changing = m }, cook: { cook(p, m) }, failed: { problem = $0 }, marks: false).accessibilityIdentifier("day-meal-\(i)")
                }
            }
            .background(Color.surface, in: .corner(.card))
        }
    }
    private func cook(_ p: MealPlan, _ m: PlannedMeal) {
        guard let r = p.recipe(m.recipeID) else { return }
        do { cooking = .init(id: try app.store.cookThis(r.id)) } catch { problem = error.localizedDescription }
    }
}

struct BackButton: View {
    let run: () -> Void
    var body: some View {
        Button(action: run) { Image(systemName: "chevron.left").font(.icon(19, .bold)).frame(width: 44, height: 44, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Back")
    }
}

/// Any promise that has no page of its own: what it is that day, how often, and what the coach said. Only what there is.
struct PromisePage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let id: String, day: Day

    var body: some View {
        if let c = app.store.commitment(id) { content(c) } else { Color.canvas.onAppear { dismiss() } }
    }

    private func content(_ c: Commitment) -> some View {
        let s = app.store.plan?.planned(id, on: day), title = s?.title ?? c.title, outcome = app.store.pieces(on: day).first { $0.id == id }?.outcome
        let facts: [(String, String)] = [
            app.store.target(of: c, on: day).map { (s?.outline != nil ? "Planned" : "Target", $0) },
            c.schedule(on: day).map { ("How often", c.plannedFrom == nil ? $0.label : "Planned day by day") },
            outcome.flatMap { $0 == .pending ? nil : ("That day", $0.spoken) },
        ].compactMap { $0 }
        let note = [s?.note, c.detail].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: 0) {
                    BackButton { dismiss() }
                    HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                        Swatch(cloth: c.cloth ?? .teal, sewn: .kept, size: 26).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                        Text(title.label()).display(32).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("promise-title")
                    }
                    WholeName(title)
                    Text(day.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())).foregroundStyle(.inkSoft).padding(.top, Space.xs)
                }
                if !facts.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(facts.enumerated()), id: \.offset) { i, f in
                            if i > 0 { Divider().padding(.leading, Space.l) }
                            fact(f.0, f.1)
                        }
                    }
                    .background(Color.surface, in: .corner(.card))
                }
                if let note {
                    VStack(alignment: .leading, spacing: Space.m) { SectionTitle("From your coach"); Folded(note, Limit.folded).card() }
                }
                if c.isWorkout, day >= .today, app.store.workout(for: c, on: day) == nil {
                    Button("Ask for a workout") { app.ask("set a workout for \(title.label()) \(day.said()): ") }.buttonStyle(.quiet).accessibilityIdentifier("ask-workout")
                }
            }
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.m))
        return layout {
            Text(name)
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            Text(value.tied).display(17, .bold).monospacedDigit().multilineTextAlignment(type.isAccessibilitySize ? .leading : .trailing)
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).accessibilityElement(children: .combine)
    }
}
