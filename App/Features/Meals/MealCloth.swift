import SwiftUI

extension PlannedMeal {
    /// Never the miss stitches: a meal that didn't happen is only left out.
    var sewn: Sewn { switch state { case .planned: .open; case .eaten: .kept; case .replaced, .skipped: .excused; case .open: .blank } }
    var isLeftOut: Bool { state == .replaced || state == .skipped }
}

extension MealPlan {
    func cloth(_ m: PlannedMeal) -> Cloth { recipe(m.recipeID)?.cloth ?? .lilac }
    /// "Wednesday lunch, chicken burrito bowl, in the fridge"
    func spoken(_ m: PlannedMeal) -> String { "\(m.day.date.formatted(.dateTime.weekday(.wide)))\(m.label.map { " \($0.lowercased())" } ?? ""), \(title(m)), \(standing(m).lowercased())" }

    /// What there is to say about where it is.
    func standing(_ m: PlannedMeal, today: Day = .today) -> String {
        switch m.state {
        case .eaten: return "Eaten"
        case .replaced: return "Had something else"
        case .skipped: return "Skipped"
        case .open: return "Nothing planned"
        case .planned:
            if m.recipeID == nil { return "Planned" }
            if isTooOld(m, on: today), let c = m.cookedOn { return "In the fridge \(c.days(until: today)) days. Bin it." }
            if m.isFrozen, m.cookedOn != nil { return "In the freezer" }
            if m.place == .fridge { return lastDay(m) == today ? "In the fridge, eat it today" : "In the fridge" }
            if let c = m.cookOn, c != m.day { return c < today ? "Not cooked yet" : c == today ? "In today's prep" : "In \(c.date.formatted(.dateTime.weekday(.wide)))'s prep" }
            return recipe(m.recipeID)?.minutes.map { "\($0) min to cook" } ?? "To cook"
        }
    }
}

extension GraphicsContext {
    /// With its print and a line of stitches once it's eaten, when there's room for them.
    func sewMeal(_ o: PieceOutline, _ cloth: Cloth, _ sewn: Sewn, seam: CGFloat) {
        sew(o, cloth, sewn, seam: seam)
        let cut = o.inset(seam / 2), b = cut.bounds
        guard sewn == .kept, min(b.width, b.height) >= 40 else { return }
        if !cloth.isDeep {
            var c = self
            c.clip(to: cut.path)
            for second in cloth == .lilac ? [false, true] : [false] { c.fill(Print(cloth: cloth, second: second).path(in: b), with: .color(.white.opacity(Print.strength(cloth)))) }
        }
        stroke(cut.inset(5).path, with: .color(cloth.stitch), style: Stroke.stitch())
    }
}

/// The week as cloth: a column for each day, cut into that day's number of meals.
struct WeekCloth: View {
    let plan: MealPlan
    var seam: CGFloat = 2.4
    var wobble: CGFloat = 5

    /// Corners are shared by neighbours, so the seams meet.
    static func outlines(_ plan: MealPlan, in size: CGSize, wobble: CGFloat) -> [(meal: PlannedMeal, outline: PieceOutline)] {
        let days = plan.days, wide = size.width / CGFloat(max(days.count, 1))
        return days.enumerated().flatMap { c, day -> [(PlannedMeal, PieceOutline)] in
            let meals = plan.meals(on: day), tall = size.height / CGFloat(max(meals.count, 1))
            func corner(_ col: Int, _ y: CGFloat, _ inside: Bool) -> CGPoint {
                var r = SeededRandom("\(plan.id)-\(col)-\(Int(y))")
                let edgeX = col == 0 || col == days.count
                return CGPoint(x: CGFloat(col) * wide + (edgeX ? 0 : CGFloat(r.jitter(wobble * 0.5))), y: y + (inside ? CGFloat(r.jitter(wobble)) : 0))
            }
            return meals.enumerated().map { i, m in
                let top = CGFloat(i) * tall, end = top + tall, a = i > 0, b = i < meals.count - 1
                return (m, PieceOutline(points: [corner(c, top, a), corner(c + 1, top, a), corner(c + 1, end, b), corner(c, end, b)]))
            }
        }
    }

    var body: some View {
        Canvas { g, s in
            for (m, o) in Self.outlines(plan, in: s, wobble: wobble) where m.state != .open { g.sewMeal(o, plan.cloth(m), m.sewn, seam: seam) }
        }
        .accessibilityHidden(true)
    }
}

/// One meal's cloth on its own.
struct MealSwatch: View {
    let plan: MealPlan, meal: PlannedMeal
    var size: CGFloat = 56
    var body: some View {
        ZStack {
            Canvas { g, s in
                var r = SeededRandom(meal.id)
                func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s.width + CGFloat(r.jitter(s.width * 0.03)) * (x == 0 ? -1 : 1), y: y * s.height + CGFloat(r.jitter(s.height * 0.03))) }
                g.sewMeal(PieceOutline(points: [p(0.03, 0.03), p(0.97, 0.03), p(0.97, 0.97), p(0.03, 0.97)]), plan.cloth(meal), meal.sewn, seam: 0)
            }
            if meal.state == .planned, meal.isFrozen { Image(systemName: "snowflake").font(.icon(size * 0.34, .semibold)).foregroundStyle(.ink) }
            if meal.state == .open { Image(systemName: "plus").font(.icon(size * 0.34, .semibold)).foregroundStyle(.inkSoft) }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

// MARK: - In the chat

struct MealPlanCard: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var problem: String?
    @State private var steady = Steady()

    var body: some View {
        if let p = app.store.mealPlans.first(where: { $0.id == id }) {
            let check = p.checked(app.store.avoids), no = !check.hits.isEmpty
            VStack(alignment: .leading, spacing: 0) {
                WeekCloth(plan: p, seam: 1.8, wobble: 4).frame(height: 132).background(Color.canvas)
                VStack(alignment: .leading, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(p.title.label()).display(22)
                        Text(p.shape).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        if !FoodNotes.isEmpty(check, p) {
                            Button { app.sheet = .meals(id) } label: { FoodNotes(plan: p, check: check).frame(minHeight: 32).contentShape(.rect) }.buttonStyle(.plain).padding(.top, Space.xs).accessibilityHint("Shows which").accessibilityIdentifier("plan-notes")
                        }
                    }
                    if p.unfinished == true {
                        if app.coach.isWorking { HStack(spacing: Space.s) { CoachMark(size: 26); Text("Working out the next days").font(.ui(.subheadline)) } }
                        else { Button("Try again") { app.coach.send("Carry on with the meal plan") }.buttonStyle(.quiet) }
                    } else if p.state == .suggested {
                        HStack(spacing: Space.s) {
                            if no { Button("Change it") { app.ask("Can you take out what I can't have? ") }.buttonStyle(SolidButton(height: 50)) }
                            else { Button("Use it") { guard steady.isStill else { return }; do { try app.store.useMeals(id); Haptics.success(); app.coach.notify("They tapped Use it on \(p.title), so that's their meal plan now. If they cook ahead and it has no prep session yet, set one up. Then one short text.") } catch { problem = error.localizedDescription } }.buttonStyle(SolidButton(height: 50)).accessibilityIdentifier("use-meals") }
                            Button("Look first") { app.sheet = .meals(id) }.buttonStyle(QuietButton(height: 50))
                        }
                    } else if p.state == .active { Button("Open meals") { app.sheet = .meals(id) }.buttonStyle(SolidButton(height: 50)) }
                    else { Button("Look back") { app.sheet = .meals(id) }.buttonStyle(QuietButton(height: 50)) }
                    if let problem { Text(problem).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                }
                .padding(Space.l)
            }
            .background(Color.surface).clipShape(.corner(.card))
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { steady.moved(to: $0) }
        }
    }
}

/// Whether something has stopped moving. While the coach writes, a card slides up, and a tap meant for the line above
/// would say yes to a whole week of food.
@MainActor final class Steady {
    private var at: CGFloat?, last = Date.distantPast
    func moved(to y: CGFloat, now: Date = .now) { if let at, abs(at - y) > 4 { last = now }; at = y }
    func isStill(now: Date) -> Bool { now.timeIntervalSince(last) > 0.35 }
    var isStill: Bool { isStill(now: .now) }
}

extension MealPlan {
    /// "18 meals, 13 from one Sunday prep"
    var shape: String {
        let n = meals.count { $0.state != .open }, ahead = meals.filter { $0.state != .open && $0.cookOn != nil && $0.cookOn != $0.day }
        let by = Dictionary(grouping: ahead) { $0.cookOn! }.max { $0.value.count < $1.value.count }
        return "\(n) meal\(n == 1 ? "" : "s")" + (by.map { $0.value.count > 1 ? ", \($0.value.count) from one \($0.key.date.formatted(.dateTime.weekday(.wide))) prep" : "" } ?? "")
    }
}

/// A recipe on its own, for a yes.
struct RecipeSuggestion: View {
    @Environment(AppModel.self) private var app
    let plan: String, id: String
    @State private var problem: String?

    var body: some View {
        let mine = app.store.mealPlans.first { $0.id == plan }
        if let p = mine, let r = p.recipe(id) {
            let check = p.checked(app.store.avoids), no = FoodCheck.warning(check.hits)
            VStack(alignment: .leading, spacing: Space.s) {
                HStack(spacing: Space.m) {
                    RoundedRectangle(cornerRadius: 3).fill(Color.raised).frame(width: 56, height: 56)
                    Button { app.sheet = .meals(plan) } label: {
                        VStack(alignment: .leading, spacing: Space.hair) { Text(r.title.label()).display(19).multilineTextAlignment(.leading); Text(r.facts).font(.ui(.footnote)).foregroundStyle(.inkSoft) }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if no != nil { EmptyView() } else if p.state == .suggested { Button("Add it") { add(p, r) }.buttonStyle(SolidButton(height: 46)).fixedSize() } else { Text("Added").foregroundStyle(.inkSoft) }
                }
                if let no { LabelNote(no: no) }
                if let c = FoodCheck.count(check.labels) { LabelNote(c) }
                if let o = check.onlyWordNote { LabelNote(o) }
                if let problem { Text(problem).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
            }
            .card(Space.m)
        } else { Text("That recipe was replaced by a newer idea.").font(.ui(.subheadline)).foregroundStyle(.inkSoft).card(Space.m) }
    }

    private func add(_ p: MealPlan, _ r: Recipe) {
        do {
            if app.store.mealPlan == nil { try app.store.useMeals(p.id) }
            else { try app.store.addSuggested(p) }
            Haptics.success()
        } catch { problem = error.localizedDescription }
    }
}

extension Recipe {
    /// "25 min, about 45 g protein"
    var facts: String { [minutes.map(Fmt.minutes), nutrients["protein_g"].map { "about \(Fmt.number($0.rounded())) g protein" }].compactMap { $0 }.joined(separator: ", ").capitalizedFirst.tied }
}
