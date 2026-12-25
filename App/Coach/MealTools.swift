import Foundation

/// Meals, recipes, prep and groceries for the coach. What's unsafe is refused by the store, whatever the coach thinks.
extension Toolbox {
    private static let recipeSpec = S.object([
        "id": S.string("Short and readable, e.g. turkey-chili. Meals and prep steps point to it. Keep it to change a recipe."),
        "title": S.string(limit: Limit.name), "minutes": S.integer("Start to finish.", min: 1, max: 1440),
        "portions": S.integer("How many the amounts below make.", min: 1, max: 40),
        "ingredients": S.array(S.object([
            "name": S.string("The plain food, named the same way in every recipe so amounts add up: chicken thighs, not 'juicy thighs, trimmed'.", limit: Limit.exercise),
            "amount": S.number(min: 0), "unit": S.string("g, kg, ml, l, oz, lb, cup, tbsp, tsp, can, bunch… Leave out for things you count, like eggs.", limit: Limit.value),
            "aisle": S.string("Where a shop keeps it: Produce, Meat, Fish, Dairy, Frozen, Pantry, Bakery.", limit: Limit.name),
            "at_home": S.bool("true for salt, pepper, oil and other things they probably have."),
        ], required: ["name"]), "Every ingredient, including sauces and garnish: allergies are checked against these, and against the steps.", min: 1),
        "steps": S.array(S.string(limit: Limit.step), "Three to eight. A step that cooks poultry ends with \"165°F in the middle\", never with time alone.", min: 1),
        "nutrients": S.map("For one portion, your best estimate: the same keys as log_food, always with kcal and protein_g."),
        "keeps_days": S.integer("In the fridge once cooked. 4 at most; 2 for fish.", min: 0, max: 4), "freezes": S.bool("false when it doesn't freeze well."),
        "source": S.string("The page's address, when it came from the web."),
        "cloth": S.string("Leave out unless they ask.", oneOf: Cloth.allCases.map(\.rawValue)),
    ], required: ["id", "title", "portions", "ingredients", "steps", "nutrients"])

    private static let mealSpec = S.object([
        "day": S.string("YYYY-MM-DD."), "label": S.string("Free text such as Lunch or After training. Leave it out if they don't think that way.", limit: Limit.name),
        "recipe_id": S.string("A recipe in this plan."), "title": S.string("For a meal without a recipe, such as eating out.", limit: Limit.name),
        "portions": S.integer("How many of the recipe's portions this meal uses. More than 1 when others eat too.", min: 1, max: 20),
        "cook_on": S.string("YYYY-MM-DD, when it's cooked ahead. At most 4 days before it's eaten unless freeze is true."),
        "freeze": S.bool("This portion waits in the freezer."), "open": S.bool("Left open on purpose, nothing planned."),
    ], required: ["day"])

    private struct IngredientIn: Decodable { var name: String, amount: Double?, unit: String?, aisle: String?, at_home: Bool? }
    private struct RecipeIn: Decodable {
        var id: String, title: String, minutes: Int?, portions: Int, ingredients: [IngredientIn], steps: [String], nutrients: [String: Double], keeps_days: Int?, freezes: Bool?, source: String?, cloth: Cloth?
        func recipe(updating old: Recipe?) -> Recipe {
            // Only a real web address: it's shown as a link.
            let link = source.flatMap { s in URL(string: s).flatMap { ["https", "http"].contains($0.scheme?.lowercased()) && $0.host() != nil ? s : nil } }
            return Recipe(id: id, title: title, minutes: minutes, portions: portions, ingredients: ingredients.map { .init(name: $0.name, amount: $0.amount == 0 ? nil : $0.amount, unit: $0.unit, aisle: $0.aisle, atHome: $0.at_home) }, steps: steps,
                          nutrients: nutrients, keepsDays: keeps_days, freezes: freezes, cloth: cloth ?? old?.cloth, source: link, cook: old?.cook)
        }
    }
    private struct MealIn: Decodable {
        var day: Day, label: String?, recipe_id: String?, title: String?, portions: Int?, cook_on: Day?, freeze: Bool?, open: Bool?
        func meal() throws -> PlannedMeal {
            guard open == true || recipe_id != nil || title?.isEmpty == false else { throw StoreError("The meal on \(day.key) needs a recipe_id, a title, or open: true.") }
            return PlannedMeal(day: day, label: label, recipeID: open == true ? nil : recipe_id, title: title, portions: portions ?? 1, state: open == true ? .open : .planned, cookOn: cook_on, freeze: freeze)
        }
    }

    private static func merge(_ new: [RecipeIn]?, into p: inout MealPlan) {
        for r in new ?? [] { if let i = p.recipes.firstIndex(where: { $0.id == r.id }) { p.recipes[i] = r.recipe(updating: p.recipes[i]) } else { p.recipes.append(r.recipe(updating: nil)) } }
    }

    private func needAnswer() throws {
        guard store.profile.avoid != nil else { throw StoreError("Ask first whether they have any food allergies, or foods they can't stand. Save the answer with set_foods_to_avoid, also when there's nothing.") }
    }
    private func result(_ p: MealPlan) -> JSON {
        let g = p.groceries, c = p.checked(store.avoids), blind = c.labels.map { "\($0.food) (\($0.avoids.joined(separator: ", ")))" } + c.asks
        return .obj(["plan": Self.brief(p), "groceries": .num(g.count), "couldnt_check_for_allergies": blind.isEmpty ? nil : .array(blind.map { .string($0) }),
                     "tell_them": blind.isEmpty && c.onlyWords.isEmpty ? nil : .string([blind.isEmpty ? nil : "Nobody can see what's inside those. Say so, and that they should read the label.", c.onlyWordNote.map { "\($0) You know what else those are in, so look yourself, and tell them it's only checked by name." }].compactMap { $0 }.joined(separator: " ") + " Never call anything safe.")])
    }
    static func brief(_ p: MealPlan) -> JSON {
        .obj(["id": .string(p.id), "title": .string(p.title), "state": .string(p.state.rawValue),
              "meals": .array(p.meals.map { m in .obj(["id": .string(m.id), "day": .string(m.day.key), "label": m.label.map(JSON.string), "what": .string(p.title(m)), "recipe_id": m.recipeID.map(JSON.string), "state": .string(m.state.rawValue), "place": m.state == .planned ? .string(m.isFrozen ? "freezer" : m.place.rawValue) : nil,
                                                       "cooked": (m.cookedOn ?? m.cookOn).map { .string($0.key) }, "too_old": p.isTooOld(m) ? true : nil]) })])
    }

    var cooking: [CoachTool] {
        struct AvoidIn: Decodable { struct Food: Decodable { var name: String, allergy: Bool }; var foods: [Food] }
        struct Suggest: Decodable { var title: String, recipes: [RecipeIn], meals: [MealIn], more_coming: Bool?, add: Bool? }
        struct PlanID: Decodable { var id: String }
        struct Change: Decodable {
            struct One: Decodable { var action: String, meal_id: String?, day: Day?, meal: MealIn? }
            var changes: [One], recipes: [RecipeIn]?, reason: String?
        }
        struct Save: Decodable { var recipe: RecipeIn; var suggest: Bool? }
        struct StepIn: Decodable { var recipe_id: String?, title: String, lines: [String]?, minutes: Int?, timer: String?, check: String? }
        struct Prep: Decodable { var title: String, day: Day, steps: [StepIn] }
        struct Cooked: Decodable { var recipe_id: String, day: Day?, portions: Int? }
        struct List: Decodable { struct Item: Decodable { var name: String, amount: String? }; var add: [Item]?, tick: [String]?, untick: [String]?, remove: [String]?, ran_out: [String]? }

        return [
            CoachTool("set_foods_to_avoid", "Save the whole list of foods they're allergic to or can't stand. An empty list means you asked and there's nothing. Every meal is checked against it, so use plain names, one food each: peanuts, dairy, shellfish, cilantro.", S.object([
                "foods": S.array(S.object(["name": S.string(), "allergy": S.bool("true for an allergy, intolerance or anything that would make them ill.")], required: ["name", "allergy"])),
            ], required: ["foods"])) { (i: AvoidIn) in
                let foods = Avoid.split(i.foods.map { Avoid(name: $0.name.trimmingCharacters(in: .whitespaces), allergy: $0.allergy) })
                store.updateProfile { $0.avoid = foods }
                let plan = store.mealPlan, c = plan?.checked(foods), now = plan.flatMap { c?.problems(in: $0) } ?? [], sum = plan.flatMap { c?.summary(in: $0) }
                return .init(.obj(["ok": true, "in_their_current_meals": now.isEmpty ? nil : .array(now.map(JSON.string)), "tell_them": sum.map { .string("\($0) The app marks them. Offer to swap them now.") }, "only_checked_by_name": c.flatMap { $0.onlyWords.isEmpty ? nil : .array($0.onlyWords.map(JSON.string)) } ?? nil]), activity: ("leaf", foods.isEmpty ? "No foods to avoid" : "Avoiding \(foods.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))"))
            },
            CoachTool("suggest_meals", "Suggest a meal plan. They get a card with Use it and Look first, and nothing changes until they say yes. Any number of days and meals: one dinner, ten days, only lunches. Meals aren't promises. For a long plan, call it several times with a few days each: more_coming true until the last, and add true from the second on, so days appear as you go. The app works out the groceries.", S.object([
                "title": S.string("Short, e.g. A week from one Sunday.", limit: Limit.name), "recipes": S.array(Self.recipeSpec), "meals": S.array(Self.mealSpec, min: 1),
                "more_coming": S.bool("You'll call again with more days."), "add": S.bool("Adds to the suggestion you're working on, instead of starting again."),
            ], required: ["title", "recipes", "meals"])) { (i: Suggest) in
                try needAnswer()
                let adding = i.add == true ? store.suggestedMeals : nil
                if i.add == true, adding == nil { throw StoreError("There's no suggestion to add to. Leave add out.") }
                var p = adding ?? MealPlan(title: i.title)
                p.title = i.title
                Self.merge(i.recipes, into: &p)
                p.meals += try i.meals.map { try $0.meal() }
                p.unfinished = i.more_coming == true ? true : nil
                guard !p.meals.contains(where: { $0.day < today() && $0.isWaiting }) else { throw StoreError("Some of those days have already gone. Today is \(today().key).") }
                try store.suggest(p)
                var m: ChatMessage?
                if adding == nil { m = ChatMessage(role: .coach, text: ""); m!.link = .meals(p.id) }
                return .init(result(store.suggestedMeals!), message: m)
            },
            CoachTool("use_meals", "Make a suggested plan the one they follow. Only after a clear yes; usually they tap Use it.", S.object(["id": S.string()], required: ["id"])) { (i: PlanID) in
                try store.useMeals(i.id)
                return .init(result(store.mealPlan!), activity: ("fork.knife", "Using \(store.mealPlan!.title)"))
            },
            CoachTool("change_meals", "Change the meal plan they follow, or the suggestion if there's none: move, swap, skip, leave open, add or remove meals. It's all or nothing.", S.object([
                "recipes": S.array(Self.recipeSpec, "New or changed recipes these meals use."),
                "changes": S.array(S.object([
                    "action": S.string("eaten logs it as food. replaced is when they had something else, which you log with log_food.", oneOf: ["add", "move", "swap", "open", "skip", "remove", "eaten", "replaced", "undo"]),
                    "meal_id": S.string("For everything but add."), "day": S.string("For move: YYYY-MM-DD."), "meal": Self.mealSpec,
                ], required: ["action"]), min: 1),
                "reason": Self.reason,
            ], required: ["changes"])) { (i: Change) in
                try needAnswer()
                // Checked before anything is touched, so it really is all or nothing.
                let all = Set((store.mealPlan ?? store.suggestedMeals)?.meals.map(\.id) ?? [])
                for c in i.changes where c.action != "add" { guard let id = c.meal_id, all.contains(id) else { throw StoreError("\(c.action) needs the meal_id of a meal in the plan.") } }
                let logs = i.changes.filter { ["eaten", "undo"].contains($0.action) }
                let p = try store.changeMeals { p in
                    Self.merge(i.recipes, into: &p)
                    for c in i.changes where !["eaten", "undo"].contains(c.action) {
                        if c.action == "add" { guard let m = c.meal else { throw StoreError("add needs a meal.") }; p.meals.append(try m.meal()); continue }
                        // An earlier change in the same call may have taken it out.
                        guard let at = p.meals.firstIndex(where: { $0.id == c.meal_id }) else { throw StoreError("\(c.action) comes after that meal was removed. Name each meal once.") }
                        switch c.action {
                        case "move": guard let d = c.day else { throw StoreError("move needs a day.") }; if p.meals[at].place == .toCook, let k = p.meals[at].cookOn, k > d { p.meals[at].cookOn = nil }; p.meals[at].day = d
                        case "swap": guard let m = c.meal else { throw StoreError("swap needs a meal.") }; var n = try m.meal(); n.id = p.meals[at].id; n.label = n.label ?? p.meals[at].label; p.meals[at] = n
                        case "open": p.meals[at].state = .open; p.meals[at].recipeID = nil; p.meals[at].title = nil
                        case "skip": p.meals[at].state = .skipped
                        case "replaced": p.meals[at].state = .replaced
                        default: p.meals.remove(at: at)
                        }
                    }
                }
                for c in logs { if c.action == "eaten" { try store.ate(c.meal_id!) } else { try store.undoMeal(c.meal_id!) } }
                return .init(result(store.mealPlans.first { $0.id == p.id }!), activity: ("fork.knife", i.reason ?? "Changed your meals"))
            },
            CoachTool("save_recipe", "Save or change one recipe. With suggest true it's shown as a card they can add. Otherwise it goes straight into their plan.", S.object(["recipe": Self.recipeSpec, "suggest": S.bool()], required: ["recipe"])) { (i: Save) in
                try needAnswer()
                if i.suggest != true, store.mealPlan != nil {
                    let p = try store.changeMeals { Self.merge([i.recipe], into: &$0) }
                    return .init(result(p), activity: ("fork.knife", "Saved \(i.recipe.title)"))
                }
                var p = MealPlan(title: i.recipe.title)
                Self.merge([i.recipe], into: &p)
                p.meals = [.init(day: today(), recipeID: i.recipe.id)]
                p.single = true
                try store.suggest(p)
                var m = ChatMessage(role: .coach, text: "")
                m.link = .recipe(plan: p.id, id: i.recipe.id)
                return .init(result(p), message: m)
            },
            CoachTool("set_prep", "Set up one cooking session for the plan they follow, or for the one you've just suggested, worked out across its recipes so the oven and the hob overlap: start what takes longest first, and use the wait. The app shows a step at a time and runs the timers.", S.object([
                "title": S.string("e.g. Sunday prep.", limit: Limit.name), "day": S.string("YYYY-MM-DD."),
                "steps": S.array(S.object([
                    "recipe_id": S.string("Leave out for setting up and clearing away."), "title": S.string("Two to five words, read from across a kitchen.", limit: Limit.name), "lines": S.array(S.string(limit: Limit.line), "Amounts and what to do, a short line each."),
                    "minutes": S.integer("A timer that starts when they finish this step.", min: 1, max: 1440), "timer": S.string("What the timer is called, two or three words: Chicken, oven.", limit: Limit.name), "check": S.string("What to look at when it rings. For poultry: 165°F in the middle.", limit: Limit.line),
                ], required: ["title"]), min: 1),
            ], required: ["title", "day", "steps"])) { (i: Prep) in
                // Its recipes say which plan it's for.
                let ids = i.steps.compactMap(\.recipe_id), new = store.suggestedMeals.flatMap { p in ids.allSatisfy { p.recipe($0) != nil } ? p.id : nil }
                let p = try store.changeMeals(new ?? store.mealPlan?.id) { p in
                    for s in i.steps {
                        guard let id = s.recipe_id else { continue }
                        guard let r = p.recipe(id) else { throw StoreError("There's no recipe \(id) in the plan.") }
                        let words = ([s.title, s.check ?? "", s.timer ?? ""] + (s.lines ?? [])).joined(separator: " ")
                        if r.hasPoultry, s.minutes != nil, !words.contains("165"), Recipe.poultry.contains(where: { Avoid.words(words).contains($0) }) { throw StoreError("\"\(s.title)\" times poultry. Its check has to say 165°F in the middle.") }
                    }
                    p.prep.removeAll { $0.day == i.day && $0.startedAt == nil }
                    p.prep.append(.init(title: i.title, day: i.day, steps: i.steps.map { .init(recipeID: $0.recipe_id, title: $0.title, lines: $0.lines ?? [], minutes: $0.minutes, timer: $0.timer, check: $0.check) }))
                }
                return .init(["id": .string(p.prep.last!.id)], activity: ("timer", "\(i.title), \(i.steps.count) steps"))
            },
            CoachTool("mark_cooked", "They cooked a recipe, so its portions are in the fridge. Ones that would be too old by their day go in the freezer.", S.object([
                "recipe_id": S.string(), "day": S.string("YYYY-MM-DD. Defaults to today."), "portions": S.integer("Only if it wasn't all of them.", min: 1, max: 40),
            ], required: ["recipe_id"])) { (i: Cooked) in
                guard store.mealPlan != nil else { throw StoreError("They aren't following a meal plan yet. If there's a suggestion, they have to say yes to it first.") }
                try store.cooked(i.recipe_id, on: day(i.day), portions: i.portions)
                return .init(result(store.mealPlan!), activity: ("fork.knife", "\(store.mealPlan!.recipe(i.recipe_id)!.title) is cooked"))
            },
            CoachTool("change_groceries", "The list itself is worked out from the meals, so change the meals to change it. This adds other things, ticks what they've got, or moves something they've run out of onto it.", S.object([
                "add": S.array(S.object(["name": S.string(), "amount": S.string()], required: ["name"])), "tick": S.array(S.string(), "Names on the list."), "untick": S.array(S.string()),
                "remove": S.array(S.string(), "Only things that were added by hand."), "ran_out": S.array(S.string(), "Things marked as probably at home."),
            ])) { (i: List) in
                let p = try store.changeMeals(store.mealPlan?.id) { p in
                    func id(_ n: String) throws -> String {
                        let k = Groceries.key(n)
                        if let e = p.extras.first(where: { Groceries.key($0.name) == k }) { return e.id }
                        guard (p.groceries.items + p.groceries.atHome).contains(where: { $0.id == k }) else { throw StoreError("\(n) isn't on the list.") }
                        return k
                    }
                    p.extras += (i.add ?? []).map { .init(name: $0.name, amount: $0.amount) }
                    for n in i.ran_out ?? [] { p.ranOut.insert(try id(n)) }
                    for n in i.tick ?? [] { p.tick(try id(n), true) }
                    for n in i.untick ?? [] { p.tick(try id(n), false) }
                    for n in i.remove ?? [] { let k = Groceries.key(n); guard p.extras.contains(where: { Groceries.key($0.name) == k }) else { throw StoreError("\(n) comes from a recipe. Change the meal instead.") }; p.extras.removeAll { Groceries.key($0.name) == k } }
                }
                return .init(["on_the_list": .string(p.groceries.text)], activity: ("cart", i.add.map { "Added \($0.map(\.name).joined(separator: ", "))" } ?? "Changed the groceries"))
            },
        ]
    }
}
