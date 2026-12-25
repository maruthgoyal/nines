import Foundation

extension Store {
    var mealPlan: MealPlan? { mealPlans.last { $0.state == .active } }
    var suggestedMeals: MealPlan? { mealPlans.last { $0.state == .suggested } }
    /// One food each, also for what was saved as "nuts and eggs".
    var avoids: [Avoid] { Avoid.split(profile.avoid ?? []) }

    private func put(_ p: MealPlan) {
        if let i = mealPlans.firstIndex(where: { $0.id == p.id }) { mealPlans[i] = p } else { mealPlans.append(p) }
        records.put(.mealPlan, key: p.id, order: p.createdAt.timeIntervalSince1970, p)
        onMeals?()
    }

    /// Changes a plan, or changes nothing: whatever would leave something unsafe in it is refused with the reason.
    /// Problems it already had, such as a new allergy, don't stop other changes.
    @discardableResult
    func changeMeals(_ id: String? = nil, _ change: (inout MealPlan) throws -> Void) throws -> MealPlan {
        guard var p = id == nil ? mealPlan ?? suggestedMeals : mealPlans.first(where: { $0.id == id }) else { throw StoreError(id == nil ? "There's no meal plan yet." : "No meal plan with id \(id!).") }
        let before = Set(p.problems(avoiding: avoids)), was = p
        try change(&p)
        p.fillCloths()
        let new = p.problems(avoiding: avoids).filter { !before.contains($0) } + p.checked(avoids).planned(in: p, since: was)
        guard new.isEmpty else { throw StoreError(new.prefix(8).joined(separator: "\n")) }
        p.meals.sort { $0.day < $1.day }
        put(p)
        return p
    }

    /// Waits for a yes. Only the latest suggestion is kept.
    func suggest(_ plan: MealPlan) throws {
        var p = plan
        p.state = .suggested
        p.fillCloths()
        let wrong = p.problems(avoiding: avoids)
        guard wrong.isEmpty else { throw StoreError(wrong.prefix(8).joined(separator: "\n")) }
        for old in mealPlans where old.state == .suggested && old.id != p.id { mealPlans.removeAll { $0.id == old.id }; records.delete(.mealPlan, key: old.id) }
        p.meals.sort { $0.day < $1.day }
        put(p)
    }

    /// "Use it". What they put on the grocery list themselves comes along.
    func useMeals(_ id: String) throws {
        guard var p = mealPlans.first(where: { $0.id == id }) else { throw StoreError("No meal plan with id \(id).") }
        guard p.state != .active else { return }
        let wrong = p.problems(avoiding: avoids)
        guard wrong.isEmpty else { throw StoreError(wrong.prefix(8).joined(separator: "\n")) }
        if var old = mealPlan {
            p.extras = old.extras.filter { $0.ticked != true } + p.extras
            old.state = .past
            put(old)
        }
        p.state = .active
        put(p)
    }
    /// A recipe suggested on its own goes into the plan they already have, on the first day that has room for it.
    func addSuggested(_ one: MealPlan) throws {
        try changeMeals(mealPlan?.id) { p in
            for r in one.recipes where p.recipe(r.id) == nil { var r = r; r.cloth = nil; p.recipes.append(r) }
            for m in one.meals {
                // An open meal is the place for it. Otherwise it's one more.
                if let i = p.meals.firstIndex(where: { $0.state == .open && $0.day >= m.day }) { var n = m; n.id = p.meals[i].id; n.day = p.meals[i].day; n.label = p.meals[i].label; p.meals[i] = n } else { var n = m; n.id = newID(); p.meals.append(n) }
            }
        }
        if var done = mealPlans.first(where: { $0.id == one.id }) { done.state = .past; put(done) }
    }
    func endMeals() { if var p = mealPlan { p.state = .past; put(p) } }

    /// The next one that hasn't been dealt with today.
    var nextMeal: PlannedMeal? { mealPlan?.meals(on: .today).first { $0.isWaiting } }

    // MARK: One meal

    private func edit(_ id: String, _ change: (inout PlannedMeal) -> Void) throws {
        guard let plan = mealPlans.last(where: { $0.meals.contains { $0.id == id } }) else { throw StoreError("No planned meal with id \(id).") }
        try changeMeals(plan.id) { p in change(&p.meals[p.meals.firstIndex { $0.id == id }!]) }
    }

    /// Logs it as food, which is what any food promise looks at. The meal itself is never a promise.
    @discardableResult
    func ate(_ id: String, at: Date = .now) throws -> FoodEntry {
        guard let p = mealPlans.last(where: { $0.meals.contains { $0.id == id } }), let m = p.meals.first(where: { $0.id == id }) else { throw StoreError("No planned meal with id \(id).") }
        if m.state == .eaten, let f = foods.first(where: { $0.id == m.foodID }) { return f }
        guard m.state != .open else { throw StoreError("Nothing is planned there. Log it as food instead.") }
        let r = p.recipe(m.recipeID), food = FoodEntry(at: at, title: p.title(m), detail: m.label, nutrients: r?.nutrients ?? [:], estimated: true)
        try edit(id) { $0.state = .eaten; $0.foodID = food.id }
        saveFood(food)
        return food
    }
    /// They had something else, which is already logged.
    func replaced(_ id: String, with foodID: String?) throws { try edit(id) { $0.state = .replaced; $0.foodID = foodID } }
    func skipMeal(_ id: String) throws { try edit(id) { $0.state = .skipped } }
    func moveMeal(_ id: String, to day: Day) throws {
        try edit(id) { m in
            // Cooked fresh stays cooked fresh.
            if m.place == .toCook, m.cookOn == nil || m.cookOn! > day { m.cookOn = nil }
            m.day = day
        }
    }
    func leaveOpen(_ id: String) throws { try edit(id) { $0.state = .open; $0.recipeID = nil; $0.title = nil; $0.cookOn = nil; $0.cookedOn = nil; $0.freeze = nil; $0.place = .toCook } }
    func swapMeal(_ id: String, for r: Recipe) throws {
        guard let plan = mealPlans.last(where: { $0.meals.contains { $0.id == id } }) else { throw StoreError("No planned meal with id \(id).") }
        try changeMeals(plan.id) { p in
            if p.recipe(r.id) == nil { var r = r; r.cloth = nil; r.cook = nil; p.recipes.append(r) }
            let at = p.meals.firstIndex { $0.id == id }!, old = p.meals[at]
            p.meals[at] = PlannedMeal(id: old.id, day: old.day, label: old.label, recipeID: r.id, portions: old.portions)
        }
    }
    /// One recipe a step at a time, on the same screen as a prep session.
    func cookThis(_ recipe: String, on day: Day = .today) throws -> String {
        guard let plan = mealPlan, let r = plan.recipe(recipe) else { throw StoreError("That recipe isn't in the plan you're using.") }
        if let no = FoodCheck.warning(plan.checked(avoids).recipe(recipe)) { throw StoreError(no) }
        if let s = plan.prep.last(where: { $0.finishedAt == nil && $0.single == recipe }) { return s.id }
        let s = PrepSession(title: r.title, day: day, steps: r.steps.map { .init(recipeID: r.id, title: $0) }, single: recipe)
        try changeMeals(plan.id) { p in p.prep.removeAll { $0.single != nil && $0.startedAt == nil }; p.prep.append(s) }
        return s.id
    }
    /// Back to planned. Takes the food it logged off the record again.
    func undoMeal(_ id: String) throws {
        guard let m = mealPlans.flatMap(\.meals).first(where: { $0.id == id }) else { throw StoreError("No planned meal with id \(id).") }
        try edit(id) { $0.state = .planned; $0.foodID = nil }
        if m.state == .eaten, let f = m.foodID { deleteFood(f) }
    }
    func thaw(_ id: String, on day: Day = .today) throws { try edit(id) { $0.place = .fridge; $0.freeze = nil; $0.cookedOn = day } }

    /// Dinner's in the fridge: every portion of it that was still to be cooked.
    func cooked(_ recipe: String, on day: Day = .today, portions: Int? = nil) throws {
        try changeMeals { p in
            guard p.recipe(recipe) != nil else { throw StoreError("No recipe with id \(recipe) in the meal plan.") }
            let r = p.recipe(recipe)!
            var left = portions ?? .max
            for i in p.meals.indices where p.meals[i].recipeID == recipe && p.meals[i].place == .toCook && p.meals[i].isWaiting && p.meals[i].day >= day && left > 0 {
                left -= p.meals[i].portions
                // One that would be too old by then goes in the freezer, or stays to be cooked.
                let late = day.days(until: p.meals[i].day) > r.fridgeDays
                if late || p.meals[i].freeze == true {
                    guard r.freezes != false else { continue }
                    p.meals[i].place = .freezer; p.meals[i].freeze = true
                } else { p.meals[i].place = .fridge }
                p.meals[i].cookedOn = day
            }
        }
    }

    // MARK: Prep and groceries

    func changePrep(_ id: String, _ change: (inout PrepSession) -> Void) throws {
        guard let plan = mealPlans.last(where: { $0.prep.contains { $0.id == id } }) else { throw StoreError("No prep with id \(id).") }
        try changeMeals(plan.id) { p in change(&p.prep[p.prep.firstIndex { $0.id == id }!]) }
    }
    /// The one they're in the middle of.
    var activePrep: PrepSession? { mealPlan?.prep.last { $0.isUnderWay() } }
    func prep(_ id: String) -> PrepSession? { mealPlans.lazy.flatMap(\.prep).last { $0.id == id } }
    /// The day for it went by, nothing was cooked, and there are still meals that count on it.
    var missedPrep: PrepSession? {
        guard let p = mealPlan else { return nil }
        return p.prep.last { s in
            s.day < .today && s.startedAt == nil && s.finishedAt == nil && !p.uncooked(s).isEmpty && !p.prep.contains { $0.day >= .today && $0.finishedAt == nil }
        }
    }
    /// The same session, tonight. What would then sit too long goes in the freezer.
    func prepTonight(_ id: String) throws {
        try changeMeals(mealPlan?.id) { p in
            guard let i = p.prep.firstIndex(where: { $0.id == id }) else { throw StoreError("That prep is gone.") }
            let ids = Set(p.uncooked(p.prep[i]).map(\.id))
            p.prep[i].day = .today
            for m in p.meals.indices where ids.contains(p.meals[m].id) {
                p.meals[m].cookOn = .today
                if let r = p.recipe(p.meals[m].recipeID), Day.today.days(until: p.meals[m].day) > r.fridgeDays { if r.freezes == false { p.meals[m].cookOn = nil } else { p.meals[m].freeze = true } } else { p.meals[m].freeze = nil }
            }
        }
    }
    /// What it cooked is now in the fridge. A recipe they stopped halfway through isn't cooked.
    func finishPrep(_ id: String, now: Date = .now) throws {
        guard let s = mealPlans.flatMap(\.prep).first(where: { $0.id == id }) else { throw StoreError("No prep with id \(id).") }
        guard s.finishedAt == nil else { return }
        try changePrep(id) { $0.finishedAt = now }
        let half = Set(s.steps.filter { !$0.isOver }.compactMap(\.recipeID))
        for r in Set(s.steps.filter { $0.done == true }.compactMap(\.recipeID)).subtracting(half) { try cooked(r, on: Day(containing: now)) }
    }
    func tick(_ item: String, _ on: Bool) throws { try changeMeals(mealPlan?.id) { $0.tick(item, on) } }
}
