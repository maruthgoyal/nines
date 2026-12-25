import Foundation

// Meals someone means to eat. Not promises: skipping one is never a miss and never touches reliability.

struct Ingredient: Codable, Equatable, Hashable {
    var name: String
    /// nil for "to taste".
    var amount: Double?
    /// "g", "lb", "cup", "can"… nil for things you count, such as eggs.
    var unit: String?
    var aisle: String?
    /// Salt, oil and the like. Offered, but not put on the list.
    var atHome: Bool?
}

struct Recipe: Codable, Equatable, Identifiable {
    var id = newID()
    var title: String
    var minutes: Int?
    /// How many the amounts below make.
    var portions = 1
    var ingredients: [Ingredient] = []
    var steps: [String] = []
    /// For one portion, with the same keys as logged food.
    var nutrients: [String: Double] = [:]
    /// Days it keeps in the fridge once cooked. Never counted as more than four.
    var keepsDays: Int?
    var freezes: Bool?
    var cloth: Cloth?
    /// Where it came from, if that's a web page.
    var source: String?
    /// How many to cook, when that's more than are planned.
    var cook: Int?

    /// US food safety guidance: cooked food keeps 3 to 4 days in the fridge.
    static let mostFridgeDays = 4
    var fridgeDays: Int { min(max(keepsDays ?? Self.mostFridgeDays, 0), Self.mostFridgeDays) }
}

struct PlannedMeal: Codable, Equatable, Identifiable {
    enum State: String, Codable { case planned, eaten, replaced, skipped, open }
    enum Place: String, Codable { case toCook, fridge, freezer }

    var id = newID()
    var day: Day
    /// "Lunch", "After training", or nothing.
    var label: String?
    var recipeID: String?
    /// For a meal without a recipe, such as eating out.
    var title: String?
    var portions = 1
    var state = State.planned
    var place = Place.toCook
    /// The day it's to be cooked, when that isn't the day it's eaten.
    var cookOn: Day?
    /// The day it was.
    var cookedOn: Day?
    /// It's to be frozen, or was.
    var freeze: Bool?
    var foodID: String?

    var isWaiting: Bool { state == .planned }
    var isFrozen: Bool { place == .freezer || (place == .toCook && freeze == true) }
    /// It was made and not eaten, or is still to be made.
    var needsFood: Bool { state == .planned || state == .eaten || cookedOn != nil }
}

/// A cooking session worked out across recipes, so the oven and the hob overlap.
struct PrepSession: Codable, Equatable, Identifiable {
    var id = newID()
    var title: String
    var day: Day
    var steps: [Step]
    /// Running and finished timers, by step.
    var timers: [Timer] = []
    var startedAt: Date?
    var finishedAt: Date?
    /// Just this recipe, cooked from its own page.
    var single: String?

    struct Step: Codable, Equatable, Identifiable {
        var id = newID()
        /// nil for setting up and clearing away.
        var recipeID: String?
        var title: String
        /// Amounts and what to do, one per line.
        var lines: [String] = []
        /// Starts when the step is done.
        var minutes: Int?
        /// What the timer is called: "Chicken, oven".
        var timer: String?
        /// What to look at when it rings: "Chicken: 165°F in the middle".
        var check: String?
        var done: Bool?
        var skipped: Bool?
        var isOver: Bool { done == true || skipped == true }
    }
    struct Timer: Codable, Equatable, Identifiable {
        /// The step that started it.
        var id: String
        var title: String
        var startedAt: Date
        var endsAt: Date
        var seen: Bool?
        func isRinging(_ now: Date) -> Bool { endsAt <= now && seen != true }
    }

    var current: Step? { steps.first { !$0.isOver } }
    var isOver: Bool { finishedAt != nil || current == nil }
    func running(_ now: Date = .now) -> [Timer] { timers.filter { $0.endsAt > now }.sorted { $0.endsAt < $1.endsAt } }
    func ringing(_ now: Date = .now) -> [Timer] { timers.filter { $0.isRinging(now) }.sorted { $0.endsAt < $1.endsAt } }

    mutating func finish(_ id: String, now: Date = .now) {
        guard let i = steps.firstIndex(where: { $0.id == id }), !steps[i].isOver else { return }
        if startedAt == nil { startedAt = now }
        steps[i].done = true
        if let m = steps[i].minutes, m > 0 { timers.append(.init(id: id, title: steps[i].timer ?? steps[i].title, startedAt: now, endsAt: now.addingTimeInterval(Double(m) * 60))) }
    }
    mutating func skip(_ id: String) { if let i = steps.firstIndex(where: { $0.id == id }), !steps[i].isOver { steps[i].skipped = true } }
    mutating func back() {
        guard let i = steps.lastIndex(where: \.isOver) else { return }
        let id = steps[i].id
        steps[i].done = nil; steps[i].skipped = nil; timers.removeAll { $0.id == id }
    }
    /// Not ready yet. Counts from now, not from when it rang.
    mutating func more(_ timer: String, minutes: Int, now: Date = .now) {
        guard let i = timers.firstIndex(where: { $0.id == timer }) else { return }
        timers[i].startedAt = now; timers[i].endsAt = now.addingTimeInterval(Double(minutes) * 60); timers[i].seen = nil
    }
    /// Under way, with something to show for it. One left behind half a day ago isn't.
    func isUnderWay(_ now: Date = .now) -> Bool { finishedAt == nil && steps.contains(where: \.isOver) && (startedAt.map { now.timeIntervalSince($0) < 12 * 3600 } ?? false) }
    mutating func heard(_ timer: String) { if let i = timers.firstIndex(where: { $0.id == timer }) { timers[i].seen = true } }
}

struct MealPlan: Codable, Equatable, Identifiable {
    enum State: String, Codable { case suggested, active, past }
    var id = newID()
    var title: String
    var state = State.suggested
    var createdAt = Date.now
    var meals: [PlannedMeal] = []
    var recipes: [Recipe] = []
    var prep: [PrepSession] = []
    /// How much of each thing they've ticked, in plain units, so more of it later shows up as more.
    var bought: [String: [String: Double]] = [:]
    /// Put on the list by hand or by the coach. They outlive the plan they were added to.
    var extras: [Extra] = []
    /// Things that are probably at home, and aren't.
    var ranOut: Set<String> = []
    /// What was on the list when all of it had been bought.
    var shopped: Set<String>?
    /// More days are on their way.
    var unfinished: Bool?
    /// One recipe, suggested on its own.
    var single: Bool?

    struct Extra: Codable, Equatable, Identifiable {
        var id = newID()
        var name: String
        var amount: String?
        var ticked: Bool?
    }

    func recipe(_ id: String?) -> Recipe? { id.flatMap { i in recipes.first { $0.id == i } } }
    func title(_ m: PlannedMeal) -> String { m.state == .open ? "Open" : recipe(m.recipeID)?.title ?? m.title ?? "Meal" }
    var days: [Day] {
        guard let a = meals.map(\.day).min(), let b = meals.map(\.day).max() else { return [] }
        return (0...max(0, min(60, a.days(until: b)))).map(a.adding)
    }
    func meals(on day: Day) -> [PlannedMeal] { meals.filter { $0.day == day } }
    /// Meals from today on that this session was to cook.
    func uncooked(_ s: PrepSession) -> [PlannedMeal] {
        let ids = Set(s.steps.compactMap(\.recipeID))
        return meals.filter { $0.isWaiting && $0.place == .toCook && $0.day >= .today && $0.recipeID.map(ids.contains) == true && $0.cookOn != nil }
    }
    /// Portions still counted on for this recipe, eaten ones too.
    func planned(_ recipe: String) -> Int { meals.filter { $0.recipeID == recipe && $0.needsFood }.reduce(0) { $0 + $1.portions } }
    func cooking(_ r: Recipe) -> Int { max(r.cook ?? 0, planned(r.id)) }

    /// Exercise order, so neighbours differ. A recipe keeps its own for the whole plan.
    mutating func fillCloths() {
        for i in recipes.indices where recipes[i].cloth == nil {
            let used = recipes.compactMap(\.cloth)
            recipes[i].cloth = Cloth.exercises.first { !used.contains($0) } ?? Cloth.exercises[i % Cloth.exercises.count]
        }
    }

    // MARK: How long food keeps

    /// The last day to eat it, or nil when it hasn't been cooked ahead or is frozen.
    func lastDay(_ m: PlannedMeal) -> Day? {
        guard let r = recipe(m.recipeID), !m.isFrozen, let cooked = m.cookedOn ?? m.cookOn else { return nil }
        return cooked.adding(r.fridgeDays)
    }
    func isTooOld(_ m: PlannedMeal, on day: Day = .today) -> Bool { m.isWaiting && m.cookedOn != nil && (lastDay(m).map { $0 < day } ?? false) }

    /// Everything that would make this plan unsafe or wrong, in words the coach can act on.
    func problems(avoiding avoid: [Avoid]) -> [String] {
        var out: [String] = []
        let ids = Set(recipes.map(\.id))
        for m in meals {
            if let id = m.recipeID, !ids.contains(id) { out.append("The meal on \(m.day.key) uses recipe \(id), which isn't in the plan.") }
            guard let r = recipe(m.recipeID), m.state != .open else { continue }
            if m.isFrozen, r.freezes == false { out.append("\(r.title) doesn't freeze, but \(m.day.key) counts on it frozen.") }
            if let cook = m.cookedOn ?? m.cookOn {
                if cook > m.day { out.append("\(r.title) on \(m.day.key) would be cooked after it's eaten.") }
                if let last = lastDay(m), m.isWaiting, last < m.day { out.append("\(r.title) cooked on \(cook.key) keeps until \(last.key), so it can't be eaten on \(m.day.key). Freeze that portion, cook again, or plan something else.") }
            }
        }
        for r in recipes { out += r.problems }
        return out + checked(avoid).problems(in: self)
    }
}

extension Recipe {
    static let poultry = ["chicken", "turkey", "duck", "goose", "quail"]
    var hasPoultry: Bool { ingredients.contains { i in !Avoid.isMadeFrom(i.name) && Self.poultry.contains { Avoid.words(i.name).contains($0) } } }
    var problems: [String] {
        var out: [String] = []
        if portions < 1 { out.append("\(title) has to make at least one portion.") }
        if ingredients.contains(where: { ($0.amount ?? 1) <= 0 || ($0.amount ?? 1) > 100_000 }) { out.append("\(title) has an amount that can't be right.") }
        if hasPoultry, !steps.isEmpty, !steps.contains(where: { $0.contains("165") }) { out.append("\(title) has poultry, so the step that cooks it has to end with \"165°F in the middle\".") }
        return out
    }
}
