import Foundation

/// A page on the Plan tab.
enum PlanPage: Hashable {
    case day(Day)
    /// A workout as it is for this promise on this day.
    case workout(String, promise: String, day: Day)
    case promise(String, day: Day)
    case food
}

/// Everything about one day: a row for each promise due, and where it leads.
struct DayPlan: Equatable {
    struct Row: Identifiable, Equatable {
        var id: String { piece.id }
        let piece: DayPiece
        var title: String
        /// From the plan's own numbers. The coach's note is on the row's page.
        var line: String?
        var page: PlanPage
    }
    var day: Day
    /// Training first, then the plan's order, food last.
    var rows: [Row]
    /// What still needs a day in that week. With no workout set it stands in for the workout.
    var weekly: [WeekLine]
    var meals: [PlannedMeal]
    /// The same pieces as its row on Plan.
    var ahead: PlanDay

    /// Nothing is planned for training that day, so what's left of the week comes first.
    var weeklyFirst: Bool { !rows.contains { $0.piece.commitment.isWorkout } }
}

extension Store {
    func dayPlan(_ day: Day, today: Day = .today) -> DayPlan {
        let ahead = planDay(day, today: today)
        func isFood(_ p: DayPiece) -> Bool { p.commitment.isNutrition || p.commitment.check?.source == "food" }
        let rows = (ahead.pieces.filter { !isFood($0) } + ahead.pieces.filter(isFood)).map { p in
            DayPlan.Row(piece: p, title: title(of: p.commitment, on: day), line: target(of: p.commitment, on: day), page: page(for: p.commitment, on: day))
        }
        let lines = commitments.compactMap { weekLine($0, in: day, today: today) }
        return DayPlan(day: day, rows: rows, weekly: lines.filter(\.commitment.isWorkout) + lines.filter { !$0.commitment.isWorkout }, meals: mealPlan?.meals(on: day) ?? [], ahead: ahead)
    }

    /// What a promise is called on that day: "Long run", not "Running".
    func title(of c: Commitment, on day: Day) -> String { (plan?.planned(c.id, on: day)?.title ?? workout(for: c, on: day)?.title ?? c.title).label() }

    /// Where a promise's row leads.
    func page(for c: Commitment, on day: Day) -> PlanPage {
        if let w = workout(for: c, on: day) { return .workout(w.id, promise: c.id, day: day) }
        if c.isNutrition || c.check?.source == "food", plan?.nutrition != nil { return .food }
        return .promise(c.id, day: day)
    }

    /// What it comes down to that day, in numbers: "16 km, 1 h 30", "6 exercises, about 50 min", "150 g protein". Nil when the plan has none.
    func target(of c: Commitment, on day: Day) -> String? {
        let s = plan?.planned(c.id, on: day)
        // A session with a workout of its own is that workout. Without one, its outline says it.
        if let o = s?.outline, s?.workoutID == nil { return o }
        if let w = workout(for: c, on: day) {
            let n = w.blocks.reduce(0) { $0 + $1.exercises.count }
            return ["\(n) exercise\(n == 1 ? "" : "s")", w.minutes.map { "about \(Fmt.minutes($0))" }].compactMap { $0 }.joined(separator: ", ")
        }
        if let check = c.check { return goal(check) }
        if c.isNutrition, let n = plan?.nutrition, let t = n.glance(tracked: []).first, t.min != nil || t.max != nil { return Self.goal(t) }
        return nil
    }

    private static func goal(_ t: NutritionPlan.Target) -> String {
        // A promise reads as its number: "150 g protein". Calories need no name.
        let amount = t.max == nil && t.amount.hasSuffix(" or more") ? String(t.amount.dropLast(" or more".count)) : t.amount
        return t.unit.lowercased().contains("cal") || t.label.count > Limit.name ? amount : "\(amount) \(t.label.label(Limit.name).lowercasedFirst)"
    }
    private func goal(_ check: AutoCheck) -> String? {
        if let t = plan?.nutrition?.targets.first(where: { $0.key == check.metric }) {
            // The promise's own numbers, under the name the plan gives them.
            return Self.goal(.init(key: t.key, label: t.label, unit: t.unit, min: check.min, max: check.max))
        }
        return switch (check.min, check.max) {
        case (let a?, let b?): "\(amount(a, check.metric)) to \(amount(b, check.metric))"
        case (let a?, nil): "\(amount(a, check.metric)) or more"
        case (nil, let b?): "up to \(amount(b, check.metric))"
        default: nil
        }
    }

    func amount(_ v: Double, _ metric: String?) -> String {
        if metric == "sleep_hours" { let m = Int((v * 60).rounded()); return Fmt.minutes(m) }
        return "\(Fmt.number(v)) \(metric.map(unit) ?? "")".trimmingCharacters(in: .whitespaces)
    }

    /// "protein_g" → "g"
    func unit(_ metric: String) -> String {
        if let t = plan?.nutrition?.targets.first(where: { $0.key == metric }) { return t.unit }
        return switch metric {
        case "steps": "steps"
        case "sleep_hours": "hours"
        case "kcal", "active_kcal": "kcal"
        default: metric.hasSuffix("_g") ? "g" : metric.hasSuffix("_minutes") ? "min" : metric.hasSuffix("_ml") ? "ml" : ""
        }
    }
}

extension Day {
    /// "on Sunday", or with its date once the weekday alone could mean another one.
    func said(from today: Day = .today) -> String {
        if self == today { return "today" }
        let n = today.days(until: self), name = date.formatted(.dateTime.weekday(.wide))
        return (1..<7).contains(n) ? "on \(name)" : "on \(name), \(date.formatted(.dateTime.month(.abbreviated).day()))"
    }
}
