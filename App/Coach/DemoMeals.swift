import Foundation

/// A made-up week of food for demo mode and tests, in the words the coach's own tools take.
enum DemoMeals {
    private static func i(_ name: String, _ amount: Double?, _ unit: String?, _ aisle: String?, home: Bool = false) -> JSON {
        .obj(["name": .string(name), "amount": amount.map { .num($0) }, "unit": unit.map(JSON.string), "aisle": aisle.map(JSON.string), "at_home": home ? true : nil])
    }
    private static let cans = "Cans, jars and bread", dairy = "Dairy and eggs"

    static let recipes: JSON = .array([
        .obj(["id": "oats", "title": "Blueberry oats", "minutes": 10, "portions": 4, "cloth": "sky", "keeps_days": 4, "freezes": false, "nutrients": ["kcal": 420, "protein_g": 33, "carbs_g": 52, "fat_g": 9],
              "ingredients": .array([i("Oats", 2, "cup", "Pantry", home: true), i("Greek yogurt", 32, "oz", dairy), i("Milk", 1, "pint", dairy), i("Blueberries", 12, "oz", "Frozen"), i("Chia", 4, "tbsp", "Pantry", home: true)]),
              "steps": ["Half a cup of oats in each of 4 jars.", "Yogurt, milk, blueberries and a spoon of chia on top.", "Stir, lid on, fridge overnight."]]),
        .obj(["id": "bowl", "title": "Chicken burrito bowl", "minutes": 35, "portions": 5, "cloth": "teal", "keeps_days": 4, "freezes": true, "nutrients": ["kcal": 660, "protein_g": 51, "carbs_g": 68, "fat_g": 19],
              "ingredients": .array([i("Boneless chicken thighs", 2, "lb", "Meat"), i("White rice", 5.0 / 3, "cup", "Pantry", home: true), i("Black beans", 2, "can", cans), i("Bell peppers", 2, nil, "Produce"), i("Cheddar", 4, "oz", dairy), i("Salsa", 1, "jar", cans), i("Olive oil", 5, "tsp", "Pantry", home: true)]),
              "steps": ["Oven to 425°F. Oil and season the chicken on a tray.", "Rice on, 18 minutes.", "Roast the chicken 25 minutes, until the middle reads 165°F.", "Slice the peppers and warm the beans.", "Slice the chicken and fill 5 boxes. Fridge within 2 hours, freeze Friday's.", "Cheese and salsa go on when you eat."]]),
        .obj(["id": "chili", "title": "Turkey chili", "minutes": 50, "portions": 4, "cloth": "mustard", "keeps_days": 4, "freezes": true, "nutrients": ["kcal": 540, "protein_g": 46, "carbs_g": 48, "fat_g": 16],
              "ingredients": .array([i("Ground turkey, 93%", 1.5, "lb", "Meat"), i("Yellow onion", 1, nil, "Produce"), i("Bell peppers", 1, nil, "Produce"), i("Kidney beans", 2, "can", cans), i("Crushed tomatoes", 1, "can", cans), i("Chili powder", 2, "tbsp", "Pantry", home: true), i("Cumin", 2, "tsp", "Pantry", home: true)]),
              "steps": ["Brown the turkey until none of it is pink and it reads 165°F.", "Onion and pepper in, 5 minutes.", "Spices, beans and tomatoes in.", "Simmer 30 minutes with the lid half on."]]),
        .obj(["id": "salmon", "title": "Salmon and potatoes", "minutes": 30, "portions": 2, "cloth": "pink", "nutrients": ["kcal": 580, "protein_g": 42, "carbs_g": 45, "fat_g": 25],
              "ingredients": .array([i("Salmon fillets", 13, "oz", "Frozen"), i("Baby potatoes", 1.25, "lb", "Produce"), i("Broccoli", 1, "head", "Produce"), i("Butter", 1, "tbsp", dairy, home: true)]),
              "steps": ["Oven to 425°F. Potatoes in, 15 minutes.", "Salmon and broccoli on the same tray, 12 minutes.", "It's ready when the salmon flakes and reads 145°F."]]),
        .obj(["id": "eggs", "title": "Eggs on toast", "minutes": 10, "portions": 3, "cloth": "navy", "nutrients": ["kcal": 450, "protein_g": 34, "carbs_g": 34, "fat_g": 19],
              "ingredients": .array([i("Eggs", 9, nil, dairy), i("Cottage cheese", 16, "oz", dairy), i("Baby spinach", 5, "oz", "Produce"), i("Whole wheat bread", 1, "loaf", cans)]),
              "steps": ["Wilt the spinach in a pan.", "Three eggs in, stir until just set.", "On toast with cottage cheese."]]),
    ])

    /// Seven days, the first of them `start`. What can be is cooked the day before.
    static func week(from start: Day) -> JSON {
        let cook = start.adding(-1).key
        var meals: [JSON] = []
        func add(_ day: Int, _ label: String, _ recipe: String?, ahead: Bool = false, freeze: Bool = false) {
            meals.append(.obj(["day": .string(start.adding(day).key), "label": .string(label), "recipe_id": recipe.map(JSON.string), "cook_on": ahead ? .string(cook) : nil, "freeze": freeze ? true : nil, "open": recipe == nil ? true : nil]))
        }
        for d in 0..<7 {
            add(d, "Breakfast", d < 4 ? "oats" : "eggs", ahead: d < 4)
            add(d, "Lunch", d < 5 ? "bowl" : nil, ahead: d < 5, freeze: d == 4)
            switch d { case 0, 1, 3: add(d, "Dinner", "chili", ahead: true); case 2, 5: add(d, "Dinner", "salmon"); case 6: add(d, "Dinner", "chili", ahead: true, freeze: true); default: add(d, "Dinner", nil) }
        }
        return .obj(["title": "This week's food", "recipes": recipes, "meals": .array(meals)])
    }

    static func prep(on day: Day) -> JSON {
        func s(_ recipe: String?, _ title: String, _ lines: [String], _ minutes: Int? = nil, _ timer: String? = nil, _ check: String? = nil) -> JSON {
            .obj(["recipe_id": recipe.map(JSON.string), "title": .string(title), "lines": .array(lines.map(JSON.string)), "minutes": minutes.map { .num($0) }, "timer": timer.map(JSON.string), "check": check.map(JSON.string)])
        }
        return .obj(["title": .string("\(day.date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_US")))) prep"), "day": .string(day.key), "steps": .array([
            s(nil, "Oven to 425°F", ["Two trays, one big pot, 9 boxes"]),
            s("chili", "Brown the turkey", ["1½ lb turkey", "Until none of it is pink"], 8, "Turkey, pan", "165°F in the middle"),
            s("bowl", "Season the chicken", ["2 lb chicken thighs", "2 tsp olive oil", "Salt and pepper"]),
            s("bowl", "Chicken in the oven", ["Middle shelf"], 25, "Chicken, oven", "165°F in the middle"),
            s("bowl", "Rice on", ["1⅔ cups rice", "2½ cups water", "Lid on, low"], 18, "Rice, hob", "All the water is gone"),
            s("chili", "Fill the chili pot", ["1 onion, chopped", "1 bell pepper, chopped", "2 cans kidney beans", "1 can crushed tomatoes", "2 tbsp chili powder", "2 tsp cumin"], 30, "Chili, simmer", "Thick, and hot all through"),
            s("oats", "Fill 4 oat jars", ["In each one", "½ cup oats", "¾ cup Greek yogurt", "½ cup milk", "½ cup blueberries", "1 tbsp chia"]),
            s("bowl", "Slice 2 peppers", ["Thin strips"]),
            s("bowl", "Slice it and fill 5 boxes", ["Rice", "Beans", "Peppers", "Chicken"]),
            s("chili", "Fill 4 chili boxes", ["Let it stop steaming first"]),
            s(nil, "Label two for the freezer", ["Friday's bowl", "Sunday's chili"]),
            s(nil, "Fridge, and done", ["Everything in within 2 hours"]),
        ])])
    }

    #if DEBUG
    /// `-meals suggested|active|prep|soon|minute|ring|frozen|missed|shopped|open`: that state of the sample week, for pictures and tests.
    @MainActor static func fill(_ store: Store, _ state: String) async {
        let tools = Toolbox(store: store, services: ToolServices(open: { _ in }))
        func call(_ name: String, _ input: JSON) async { let r = await tools.call(name, input); if r.isError { print("MEALS \(name): \(r.outcome)") } }
        await call("set_foods_to_avoid", ["foods": [["name": "shellfish", "allergy": true], ["name": "mushrooms", "allergy": false]]])
        // The third day of the week, unless it's all still ahead.
        let ahead = ["suggested", "prep", "soon", "ring", "open", "minute"].contains(state), today = Day.today
        await call("suggest_meals", week(from: today.adding(1)))
        await call("set_prep", prep(on: today))
        guard state != "suggested", let id = store.suggestedMeals?.id else { return }
        try? store.useMeals(id)
        if ahead {
            guard state != "open", let prep = store.mealPlan?.prep.first?.id else { return }
            let now = Date.now
            // The next thing to finish starts a timer of a minute.
            if state == "minute" { try? store.changePrep(prep) { p in p.startedAt = now; p.steps[0].minutes = 1; p.steps[0].timer = "Oats, soaking"; p.steps[0].check = "Have a look at them." }; return }
            try? store.changePrep(prep) { p in
                for n in 0..<(state == "ring" ? 8 : 6) { p.finish(p.steps[n].id, now: now.addingTimeInterval(Double(n) * 60 - 1000)) }
                for t in p.timers.indices {
                    let left: Double = p.timers[t].title.hasPrefix("Chicken") ? (state == "ring" ? -2 : 580) : p.timers[t].title.hasPrefix("Chili") ? (state == "ring" ? 835 : 1450) : -5
                    if state == "soon", left > 0 { p.timers[t].endsAt = now.addingTimeInterval(left < 1000 ? 30 : 45); continue }
                    p.timers[t].endsAt = now.addingTimeInterval(left)
                    if left == -5 { p.timers[t].seen = true }
                }
            }
            return
        }
        let back = state == "frozen" ? -4 : -3
        _ = try? store.changeMeals(store.mealPlan?.id) { p in
            for m in p.meals.indices {
                p.meals[m].day = p.meals[m].day.adding(back)
                if let c = p.meals[m].cookOn { p.meals[m].cookOn = c.adding(back) }
            }
            for s in p.prep.indices { p.prep[s].day = p.prep[s].day.adding(back) }
        }
        guard state != "missed" else { return }
        if let prep = store.mealPlan?.prep.first { try? store.changePrep(prep.id) { p in for s in p.steps { p.skip(s.id) }; for i in p.steps.indices { p.steps[i].skipped = nil; p.steps[i].done = true }; p.finishedAt = .now.addingTimeInterval(Double(back) * 86400) } }
        for r in ["oats", "bowl", "chili"] { try? store.cooked(r, on: today.adding(back)) }
        for g in store.mealPlan?.groceries.items ?? [] { try? store.tick(g.id, true) }
        for m in store.mealPlan?.meals ?? [] where m.isWaiting && (m.day < today || (m.day == today && m.label == "Breakfast")) {
            if m.day == today.adding(-1), m.label == "Dinner" { try? store.skipMeal(m.id) } else { _ = try? store.ate(m.id, at: m.day.date.addingTimeInterval(m.label == "Breakfast" ? 8 * 3600 : m.label == "Lunch" ? 12.5 * 3600 : 19 * 3600)) }
        }
        if state == "shopped" {
            let quesadilla = Recipe(id: "quesadilla", title: "Black bean quesadillas", minutes: 15, portions: 1, ingredients: [.init(name: "Tortillas", amount: 1, unit: "pack", aisle: "Cans, jars and bread"), .init(name: "Lime", amount: 1, aisle: "Produce")], steps: ["Fill, fold and fry."], nutrients: ["kcal": 560, "protein_g": 35])
            if let m = store.mealPlan?.meals.first(where: { $0.day == today.adding(1) && $0.label == "Dinner" }) { try? store.swapMeal(m.id, for: quesadilla) }
        }
    }
    #endif
}
