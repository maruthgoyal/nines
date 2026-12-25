@testable import Coach
import XCTest

final class MealTests: XCTestCase {
    private let mon = Day.today
    private func plan(_ recipes: [Recipe], _ meals: [PlannedMeal]) -> MealPlan { MealPlan(title: "Week", meals: meals, recipes: recipes) }
    private func recipe(_ id: String, _ ingredients: [Ingredient], portions: Int = 1, steps: [String] = []) -> Recipe { Recipe(id: id, title: id.capitalized, portions: portions, ingredients: ingredients, steps: steps) }
    private func avoids(_ what: String, _ ingredient: String) -> Bool { Avoid(name: what, allergy: true).isIn(ingredient) }

    // MARK: Allergies

    /// With the largest text all the days are under each other, and the page opens at the one that counts now.
    @MainActor func testMealsOpensAtToday() {
        let r = Recipe(title: "Chili"), p = plan([r], [-2, -1, 1, 3].map { PlannedMeal(day: Day.today.adding($0), recipeID: r.id) })
        XCTAssertEqual(MealsScreen.opensAt(p), Day.today.adding(1), "nothing is planned today, so the next day")
        XCTAssertEqual(MealsScreen.opensAt(p, today: Day.today.adding(-1)), Day.today.adding(-1))
        XCTAssertEqual(MealsScreen.opensAt(p, today: Day.today.adding(9)), Day.today.adding(3), "all over: the last")
        XCTAssertNil(MealsScreen.opensAt(plan([r], [])))
    }

    func testAllergiesAreFoundByWhatFoodsAre() {
        for (a, i) in [("nuts", "Toasted almonds"), ("tree nuts", "walnut halves"), ("nuts", "peanuts"), ("Peanuts", "peanut butter"), ("peanut allergy", "Satay sauce"), ("dairy", "Greek yogurt"), ("lactose", "grated Parmesan"), ("milk", "Crème fraîche"),
                       ("gluten", "panko breadcrumbs"), ("wheat", "flour tortillas"), ("eggs", "2 large eggs"), ("egg", "mayo"), ("shellfish", "king prawns"), ("seafood", "anchovies"), ("seafood", "crab"), ("fish", "Worcestershire sauce"),
                       ("soy", "firm tofu"), ("sesame", "tahini"), ("pork", "bacon bits"), ("cilantro", "Fresh cilantro"), ("bell pepper", "red bell peppers"), ("mushrooms", "Mushroom"), ("dairy", "coconut milk and cream"), ("nuts", "nutmeg and cashews")] { XCTAssertTrue(avoids(a, i), "\(a): \(i)") }
        for (a, i) in [("nuts", "nutmeg"), ("nuts", "coconut milk"), ("nuts", "butternut squash"), ("tree nuts", "peanuts"), ("dairy", "coconut milk"), ("dairy", "peanut butter"), ("dairy", "oat milk"), ("dairy", "butter beans"), ("egg", "eggplant"),
                       ("gluten", "corn tortillas"), ("gluten", "gluten-free pasta"), ("gluten", "buckwheat"), ("fish", "shellfish"), ("pork", "graham crackers"), ("soy", "beef"), ("cilantro", "parsley")] { XCTAssertFalse(avoids(a, i), "\(a): \(i)") }
    }

    func testAPlanWithAnAllergenIsRefusedAndTheUncheckableIsSaid() {
        let p = plan([recipe("bowl", [.init(name: "Cashews", amount: 30, unit: "g"), .init(name: "Curry paste")])], [.init(day: mon, recipeID: "bowl"), .init(day: mon, title: "Pad thai with peanuts")])
        let nuts = [Avoid(name: "nuts", allergy: true), Avoid(name: "peanuts", allergy: true)]
        XCTAssertEqual(p.problems(avoiding: nuts).count, 3, "\(p.problems(avoiding: nuts))"); XCTAssertTrue(p.problems(avoiding: []).isEmpty)
        XCTAssertEqual(p.checked(nuts).labels.map(\.food), ["Curry paste"], "what's refused needs no label"); XCTAssertTrue(p.checked([.init(name: "olives")]).labels.isEmpty)
    }

    // MARK: How long it keeps

    func testNothingIsPlannedPastFourDaysInTheFridge() {
        let r = recipe("chili", [.init(name: "Beans")])
        func check(_ day: Int, freeze: Bool? = nil, keeps: Int? = nil, freezes: Bool? = nil) -> Int { var r = r; r.keepsDays = keeps; r.freezes = freezes; return plan([r], [.init(day: mon.adding(day), recipeID: "chili", cookOn: mon, freeze: freeze)]).problems(avoiding: []).count }
        XCTAssertEqual(check(4), 0); XCTAssertEqual(check(5), 1); XCTAssertEqual(check(5, freeze: true), 0); XCTAssertEqual(check(5, keeps: 9), 1, "the coach can't stretch it")
        XCTAssertEqual(check(3, keeps: 2), 1); XCTAssertEqual(check(2, keeps: 2), 0); XCTAssertEqual(check(9, freeze: true, freezes: false), 1)
        XCTAssertEqual(plan([r], [.init(day: mon, recipeID: "chili", cookOn: mon.adding(1))]).problems(avoiding: []).count, 1)
    }

    func testAPortionGoesOff() {
        var m = PlannedMeal(day: mon, recipeID: "chili", place: .fridge, cookedOn: mon.adding(-4))
        let p = plan([recipe("chili", [])], [m]); XCTAssertFalse(p.isTooOld(m))
        m.cookedOn = mon.adding(-5); XCTAssertTrue(p.isTooOld(m)); m.place = .freezer; XCTAssertFalse(p.isTooOld(m)); m.place = .fridge; m.state = .eaten; XCTAssertFalse(p.isTooOld(m))
    }

    func testPoultryNeedsATemperature() {
        let c = [Ingredient(name: "Chicken thighs", amount: 1, unit: "lb")]
        XCTAssertEqual(recipe("a", c, steps: ["Roast for 25 minutes."]).problems.count, 1); XCTAssertEqual(recipe("a", c, steps: ["Roast until 165°F in the middle."]).problems, [])
        XCTAssertEqual(recipe("a", [.init(name: "Chicken stock")], steps: ["Simmer."]).problems, []); XCTAssertEqual(recipe("a", [.init(name: "Chickpeas")], steps: ["Simmer."]).problems, [])
    }

    // MARK: Groceries

    func testTheListIsTheSumOfTheMeals() {
        let bowl = recipe("bowl", [.init(name: "Chicken thighs", amount: 1, unit: "lb", aisle: "meat"), .init(name: "Rice", amount: 1, unit: "cup", aisle: "pantry"), .init(name: "Salt", atHome: true)], portions: 2)
        let chili = recipe("chili", [.init(name: "chicken thigh", amount: 8, unit: "oz", aisle: "Meat"), .init(name: "Black beans", amount: 1.5, unit: "cans", aisle: "canned"), .init(name: "rice", amount: 2, unit: "bags")])
        var p = plan([bowl, chili], [.init(day: mon, recipeID: "bowl", portions: 2), .init(day: mon.adding(1), recipeID: "bowl"), .init(day: mon, recipeID: "chili"), .init(day: mon, recipeID: "chili", state: .skipped)])
        func item(_ n: String) -> Groceries.Item? { p.groceries.items.first { $0.name == n } }
        XCTAssertEqual(item("Chicken thighs")?.amount, "2 lb"); XCTAssertEqual(item("Chicken thighs")?.recipes, ["bowl", "chili"]); XCTAssertEqual(item("Black beans")?.amount, "2 cans", "whole cans")
        XCTAssertEqual(item("Rice")?.amount, "1½ cups + 2 bags", "these can't be added"); XCTAssertNil(item("Salt")); XCTAssertEqual(p.groceries.atHome.map(\.name), ["Salt"])
        XCTAssertEqual(p.groceries.aisles.map(\.name), ["Meat", "Canned", "Pantry"])
        p.ranOut.insert("salt"); XCTAssertNotNil(item("Salt")); XCTAssertEqual(p.groceries.aisles.last?.name, "Everything else")
        p.recipes[0].cook = 6; XCTAssertEqual(item("Chicken thighs")?.amount, "3½ lb")
    }

    func testTicksSurviveAndMoreShowsAsMore() {
        var p = plan([recipe("eggs", [.init(name: "Eggs", amount: 3), .init(name: "Rice", amount: 200, unit: "g")])], [.init(day: mon, recipeID: "eggs")])
        p.tick("egg", true); p.extras = [.init(id: "x", name: "Foil")]; p.tick("x", true)
        XCTAssertEqual(p.groceries.ticked, 2); XCTAssertEqual(p.groceries.count, 3)
        p.meals.append(.init(day: mon.adding(1), recipeID: "eggs"))
        let egg = p.groceries.items.first { $0.name == "Eggs" }!
        XCTAssertFalse(egg.ticked); XCTAssertEqual(egg.more, "3"); XCTAssertEqual(egg.amount, "3"); p.tick("egg", true); XCTAssertTrue(p.groceries.items.first { $0.name == "Eggs" }!.ticked)
        p.meals.removeLast(); XCTAssertTrue(p.groceries.items.first { $0.name == "Eggs" }!.ticked, "less is still enough")
        XCTAssertEqual(p.groceries.text, "Everything else\n- Rice, 200 g"); p.tick("egg", false); XCTAssertTrue(p.groceries.text.contains("Eggs, 3"))
    }

    func testAmountsRead() {
        func t(_ n: Double, _ u: String?) -> String? { Amounts(n, u).text(shop: true) }
        XCTAssertEqual(t(1.1, "kg"), "1.1 kg"); XCTAssertEqual(t(455, "g"), "460 g"); XCTAssertEqual(t(12, "oz"), "12 oz"); XCTAssertEqual(t(20, "ounces"), "1¼ lb"); XCTAssertEqual(t(3, "tsp"), "1 tbsp"); XCTAssertEqual(t(2, "bunch"), "2 bunches"); XCTAssertEqual(t(0.5, nil), "1"); XCTAssertEqual(t(1, "cans"), "1 can"); XCTAssertNil(t(0, "g"))
        XCTAssertEqual((Amounts(1, "cup") + Amounts(8, "tbsp")).text(shop: true), "1½ cups"); XCTAssertEqual(Amounts(1.25, "lb").text(shop: false), "1.25 lb")
    }

    func testAKitchenDoesntOpenAFifthOfACan() {
        func k(_ n: Double, _ u: String?) -> String? { Amounts(n, u).kitchen }
        XCTAssertEqual(k(2.4, "can"), "2½ cans"); XCTAssertEqual(k(1.2, "jar"), "1 jar"); XCTAssertEqual(k(2.4, nil), "2½"); XCTAssertEqual(k(0.1, "can"), "½ can"); XCTAssertEqual(k(0.2, nil), "½"); XCTAssertEqual(k(0.25, nil), "¼"); XCTAssertEqual(k(3, nil), "3")
        XCTAssertEqual(k(1.6, "cup"), "1⅔ cups"); XCTAssertEqual(k(2.4, "lb"), "2½ lb"); XCTAssertEqual(k(0.9, "tsp"), "1 tsp"); XCTAssertEqual(k(0.03, "tsp"), "⅛ tsp"); XCTAssertEqual(k(1.2, "kg"), "1.2 kg")
        // Four recipes that each say 2½ need ten, though the sums say nine.
        let r = (0..<4).map { recipe("r\($0)", [.init(name: "Black beans", amount: 2.25, unit: "can")]) }
        var p = plan(r, r.map { .init(day: mon, recipeID: $0.id) }); XCTAssertEqual(p.groceries.items.first?.amount, "10 cans")
        // One more can than they have is one more. A bit more of one they've opened isn't.
        p = plan([recipe("a", [.init(name: "Beans", amount: 1.2, unit: "can")], portions: 1)], [.init(day: mon, recipeID: "a", portions: 2)]); p.tick("bean", true); p.recipes[0].ingredients[0].amount = 1.4
        XCTAssertTrue(p.groceries.items[0].ticked); p.recipes[0].ingredients[0].amount = 1.6; XCTAssertEqual(p.groceries.items[0].more, "1 can")
    }

    func testAllergiesCoverWhatPeopleMeanByThem() {
        for (avoid, food) in [("nuts", "Peanut butter"), ("nut allergy", "Chestnuts"), ("shellfish", "Crawfish"), ("fish", "Red snapper"), ("soy", "Soybeans"), ("dairy", "Burrata"), ("sesame", "Za'atar"), ("gluten", "Filo pastry"), ("eggs", "Hollandaise"), ("pork", "Pepperoni")] { XCTAssertTrue(Avoid(name: avoid, allergy: true).isIn(food), "\(avoid): \(food)") }
        for (avoid, food) in [("tree nuts", "Peanut butter"), ("nuts", "Coconut milk"), ("nuts", "Nutmeg"), ("nuts", "Water chestnuts"), ("fish", "Shellfish"), ("eggs", "Eggplant")] { XCTAssertFalse(Avoid(name: avoid, allergy: true).isIn(food), "\(avoid): \(food)") }
    }

    func testRawPoultryByAnotherNameStillNeedsItsTemperature() {
        func r(_ i: String) -> Recipe { Recipe(id: "r", title: "R", minutes: 20, portions: 1, ingredients: [.init(name: i, amount: 1)], steps: ["Fry until brown."], nutrients: [:]) }
        for i in ["Chicken sausages", "Turkey burger", "Ground turkey"] { XCTAssertFalse(r(i).problems.isEmpty, i) }
        for i in ["Chicken stock", "Turkey gravy", "Chicken bouillon cube"] { XCTAssertTrue(r(i).problems.isEmpty, i) }
    }

    @MainActor func testStoppingHalfwayDoesNotCallItCooked() async throws {
        let s = Store(records: try RecordStore(name: nil)); await DemoMeals.fill(s, "prep")
        let id = try XCTUnwrap(s.activePrep?.id); try s.finishPrep(id)
        // The bowls and the oats were half made, and the chili wasn't in its boxes yet.
        XCTAssertTrue(s.mealPlan!.meals.allSatisfy { $0.place == .toCook }, "\(s.mealPlan!.meals.filter { $0.place != .toCook }.map(\.recipeID))"); XCTAssertNil(s.activePrep)
    }

    func testAmountsLineUpAndUncookedFoodSaysSo() {
        XCTAssertEqual(PrepScreen.rows(["In each one", "½ cup oats", "1 tbsp chia", "Middle shelf", "2 cans kidney beans", "1 onion, chopped"]),
                       [.words("In each one"), .amounts([.init(amount: "½ cup", of: "oats"), .init(amount: "1 tbsp", of: "chia")]), .words("Middle shelf"), .amounts([.init(amount: "2 cans", of: "kidney beans"), .init(amount: "1", of: "onion, chopped")])])
        let p = plan([recipe("chili", [.init(name: "Beans")])], [.init(day: mon.adding(2), recipeID: "chili", cookOn: mon)])
        XCTAssertEqual(p.standing(p.meals[0], today: mon), "In today's prep"); XCTAssertEqual(p.standing(p.meals[0], today: mon.adding(1)), "Not cooked yet")
        XCTAssertEqual(p.standing(p.meals[0], today: mon.adding(-1)), "In \(mon.date.formatted(.dateTime.weekday(.wide)))'s prep")
    }

    // MARK: The sample week

    @MainActor func testTheSampleWeekPassesEveryCheckInEachState() async throws {
        for state in ["suggested", "open", "prep", "soon", "ring", "active", "frozen", "missed", "shopped"] {
            let s = Store(records: try RecordStore(name: nil)); await DemoMeals.fill(s, state)
            let p = try XCTUnwrap(state == "suggested" ? s.suggestedMeals : s.mealPlan, state)
            XCTAssertEqual(p.problems(avoiding: s.avoids), [], state); XCTAssertEqual(p.prep.first?.steps.count, 12, state)
            XCTAssertEqual(p.meals.count { $0.state != .open }, 18, state); XCTAssertEqual(p.meals.count { $0.cookOn != nil || $0.cookedOn != nil }, state == "shopped" ? 12 : 13, state)
            if state == "suggested" { XCTAssertNil(s.mealPlan); XCTAssertEqual(p.groceries.count, 19, "\(p.groceries.items.map(\.name))") }
            if state == "ring" { XCTAssertEqual(s.activePrep?.ringing().map(\.title), ["Chicken, oven"]); XCTAssertEqual(s.activePrep?.running().count, 1) }
            if state == "active" { XCTAssertEqual(s.nextMeal.map(p.title), "Chicken burrito bowl"); XCTAssertEqual(s.nextMeal?.place, .fridge); XCTAssertEqual(p.groceries.ticked, p.groceries.count) }
            if state == "missed" { XCTAssertEqual(s.nextMeal?.place, .toCook) }
        }
    }

    /// Whatever happens to a planned meal, the reliability score and everything it's counted from stay as they were.
    @MainActor func testPlannedMealsNeverTouchReliability() async throws {
        let s = Store(records: try RecordStore(name: nil), isDemo: true); _ = await Toolbox(store: s, services: ToolServices()).call("set_plan", DemoData.due(on: Day.today.weekday)); DemoData.seedHistory(s)
        // Eating is still food, so a promise about protein may be kept by it. That one is left out.
        func all() -> [Occurrence] { s.engine().occurrences(in: Day.today.adding(-27)...Day.today.adding(7)).filter { !$0.id.contains("protein") } }
        func score() -> [String] { all().map { "\($0)" } }
        let before = score(), rate = Reliability(all()).rate
        XCTAssertGreaterThan(before.count, 50); XCTAssertNotNil(rate)
        func same(_ what: String) { XCTAssertEqual(score(), before, what); XCTAssertEqual(Reliability(all()).rate, rate, what) }
        for state in ["suggested", "open", "prep", "active", "frozen", "missed", "shopped"] { await DemoMeals.fill(s, state); same(state) }
        await DemoMeals.fill(s, "active")
        let next = try XCTUnwrap(s.mealPlan).meals.filter(\.isWaiting)
        try s.skipMeal(next[0].id); same("skipped")
        try s.replaced(next[1].id, with: nil); same("had something else")
        try s.leaveOpen(next[2].id); same("left open")
        XCTAssertThrowsError(try s.moveMeal(next[3].id, to: Day.today.adding(9)), "past what the fridge allows"); same("not moved")
        let count = s.engine().commitments.count
        s.endMeals(); same("ended"); XCTAssertEqual(s.engine().commitments.count, count, "a plan makes no promises")
    }

    @MainActor func testAPrepThatDidntHappenMovesToTonight() async throws {
        let s = Store(records: try RecordStore(name: nil)); await DemoMeals.fill(s, "missed")
        let prep = try XCTUnwrap(s.missedPrep)
        XCTAssertEqual(s.engine().reliability().rate, Store(records: try RecordStore(name: nil)).engine().reliability().rate, "never a miss")
        try s.prepTonight(prep.id)
        XCTAssertNil(s.missedPrep); XCTAssertEqual(s.prep(prep.id)?.day, .today); XCTAssertEqual(s.mealPlan!.problems(avoiding: s.avoids), [])
        for m in s.mealPlan!.uncooked(prep) { XCTAssertEqual(m.cookOn, .today) }
        try s.changePrep(prep.id) { p in for x in p.steps { p.finish(x.id) } }; try s.finishPrep(prep.id)
        XCTAssertEqual(s.nextMeal?.place, .fridge); XCTAssertNil(s.missedPrep)
        for state in ["active", "open", "prep"] { let o = Store(records: try RecordStore(name: nil)); await DemoMeals.fill(o, state); XCTAssertNil(o.missedPrep, state) }
    }

    @MainActor func testTheDemoCoachAsksAboutAllergiesFirstAndHoldsToThem() async throws {
        func plan(_ answer: String) async throws -> Store {
            let s = Store(records: try RecordStore(name: nil), isDemo: true); s.updateProfile { $0.onboarded = true }
            let c = CoachEngine(store: s, client: DemoModel(pace: 0))
            c.send("can you plan my meals"); await c.settle(); XCTAssertTrue(s.chat.last!.text.contains("allergies")); XCTAssertNil(s.suggestedMeals)
            c.send(answer); await c.settle()
            return s
        }
        let fine = try await plan("no shellfish. hate mushrooms")
        XCTAssertEqual(fine.avoids.map(\.isAllergy), [true, false]); XCTAssertEqual(fine.suggestedMeals?.prep.count, 1); XCTAssertNil(fine.mealPlan)
        let not = try await plan("allergic to dairy")
        XCTAssertNil(not.suggestedMeals); XCTAssertEqual(not.avoids.map(\.name), ["dairy"]); XCTAssertTrue(not.chat.last!.text.contains("real coach"))
        let none = try await plan("nope"); XCTAssertNotNil(none.suggestedMeals); XCTAssertEqual(none.profile.avoid, [])
    }

    // MARK: Prep

    func testTimersStartWhenTheirStepIsDone() {
        var s = PrepSession(title: "Sunday", day: mon, steps: [.init(id: "oven", title: "Heat the oven"), .init(id: "roast", title: "Roast", minutes: 25, check: "Chicken: 165°F in the middle"), .init(id: "rice", title: "Rice", minutes: 15), .init(id: "clean", title: "Clear away")])
        let now = Date.now
        s.finish("oven", now: now); XCTAssertTrue(s.timers.isEmpty); s.finish("roast", now: now); s.finish("roast", now: now); s.finish("rice", now: now)
        XCTAssertEqual(s.running(now).map(\.id), ["rice", "roast"], "soonest first"); XCTAssertEqual(s.current?.id, "clean")
        XCTAssertEqual(s.ringing(now.addingTimeInterval(16 * 60)).map(\.id), ["rice"]); s.heard("rice"); XCTAssertTrue(s.ringing(now.addingTimeInterval(16 * 60)).isEmpty)
        s.back(); XCTAssertEqual(s.current?.id, "rice"); XCTAssertEqual(s.timers.map(\.id), ["roast"])
    }
}
