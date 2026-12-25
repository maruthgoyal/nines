@testable import Coach
import XCTest

/// What someone can't eat is found in code, whatever the coach wrote.
final class AvoidTests: XCTestCase {
    private func allergy(_ n: String...) -> [Avoid] { n.map { Avoid(name: $0, allergy: true) } }
    private func recipe(_ ingredients: [String], title: String = "Bowl", steps: [String] = [], id: String = "r") -> Recipe { Recipe(id: id, title: title, ingredients: ingredients.map { Ingredient(name: $0) }, steps: steps) }
    private func plan(_ r: Recipe...) -> MealPlan { MealPlan(title: "Week", meals: r.map { .init(day: .today, recipeID: $0.id) }, recipes: r) }
    private func refused(_ avoid: String, _ food: String) -> Bool { !plan(recipe([food])).problems(avoiding: allergy(avoid)).isEmpty }
    private func labels(_ p: MealPlan, _ a: [Avoid]) -> [String] { p.checked(a).labels.map { "\($0.food): \($0.avoids.joined(separator: ", "))" } }

    // MARK: 1. Other names

    func testASpecificFoodIsFoundUnderItsOtherNames() {
        for (a, i) in [("shrimp", "King prawns"), ("shrimp", "Breaded scampi"), ("prawns", "shrimp"), ("almonds", "Marzipan"), ("almond", "frangipane"), ("almonds", "Amaretto"), ("cheese", "Mature cheddar"), ("cheese", "Feta"),
                       ("hazelnuts", "Nutella"), ("squid", "Calamari"), ("salmon", "Lox"), ("tuna", "Ahi"), ("yogurt", "Skyr"), ("butter", "Ghee"), ("pine nuts", "Pesto"), ("anchovies", "Worcestershire sauce"), ("wheat", "Couscous"), ("corn", "Polenta"), ("king prawns", "shrimp"), ("cow's milk", "Butter"), ("celiac disease", "Barley"), ("red meat", "Lamb mince")] { XCTAssertTrue(refused(a, i), "\(a): \(i)") }
        for (a, i) in [("shrimp", "Salmon"), ("almonds", "Walnuts"), ("cheese", "Milk"), ("butter", "Peanut butter"), ("salmon", "Cod"), ("wheat", "Rice"), ("coconut milk", "Milk"), ("corn", "Peppercorns"), ("red meat", "Chicken thighs")] { XCTAssertFalse(refused(a, i), "\(a): \(i)") }
    }

    // MARK: 2. Several in one

    func testSeveralFoodsInOneNameAreAllChecked() {
        for (a, foods) in [("nuts and eggs", ["Cashews", "Mayo"]), ("peanuts, shellfish", ["Satay sauce", "Crab"]), ("Dairy/gluten", ["Butter", "Pasta"]), ("severe allergy to nuts & soy", ["Almonds", "Tofu"]), ("nuts (especially cashews)", ["Walnuts", "Cashews"]), ("fish or sesame", ["Cod", "Tahini"])] {
            for f in foods { XCTAssertTrue(refused(a, f), "\(a): \(f)") }
        }
        XCTAssertEqual(Avoid.split([.init(name: "nuts and eggs", allergy: true), .init(name: "Eggs")]).map(\.name), ["nuts", "eggs"], "each once, and still an allergy")
        XCTAssertEqual(Avoid.split([.init(name: "half and half", allergy: true), .init(name: "peanut butter")]).map(\.name), ["half and half", "peanut butter"])
    }

    @MainActor func testTheyreSplitWhenSavedAndWhenSavedBefore() async throws {
        let s = Store(records: try RecordStore(name: nil)), tools = Toolbox(store: s, services: ToolServices(open: { _ in }))
        _ = await tools.call("set_foods_to_avoid", ["foods": [["name": "nuts and eggs", "allergy": true]]])
        XCTAssertEqual(s.profile.avoid?.map(\.name), ["nuts", "eggs"])
        s.updateProfile { $0.avoid = [.init(name: "peanuts, shellfish", allergy: true)] }
        XCTAssertEqual(s.avoids.map(\.name), ["peanuts", "shellfish"])
        XCTAssertThrowsError(try s.suggest(plan(recipe(["Prawns"]))))
    }

    // MARK: 3. Steps

    func testStepsAndPrepAreChecked() {
        let nuts = allergy("nuts")
        XCTAssertEqual(plan(recipe(["Rice"], steps: ["Fill the bowls.", "Top with peanuts."])).problems(avoiding: nuts).count, 1)
        XCTAssertEqual(plan(recipe(["Rice noodles"], title: "Peanut noodles")).problems(avoiding: nuts).count, 1, "the name gives it away")
        for s in [PrepSession.Step(recipeID: "r", title: "Finish", lines: ["2 tbsp chopped almonds"]), .init(title: "Toast the cashews")] {
            var p = plan(recipe(["Rice"])); p.prep = [.init(title: "Sunday", day: .today, steps: [s])]
            XCTAssertEqual(p.problems(avoiding: nuts).count, 1, s.title)
        }
    }

    /// A step may call it by its short name once the ingredients have said what it is.
    func testAStepUsesTheWordsOfItsIngredients() {
        XCTAssertEqual(plan(recipe(["Coconut milk", "Dairy-free butter", "Peanut butter"], steps: ["Melt the butter.", "Pour in the milk."])).problems(avoiding: allergy("dairy")), [])
        XCTAssertEqual(plan(recipe(["Corn tortillas", "Gluten-free pasta"], steps: ["Warm the tortillas and roll them up.", "Boil the pasta, wrap the rest."])).problems(avoiding: allergy("gluten")), [])
        XCTAssertFalse(plan(recipe(["Coconut milk"], steps: ["Dairy-free spread on top, then cheese."])).problems(avoiding: allergy("dairy")).isEmpty)
        XCTAssertFalse(refused("dairy", "Dairy-free yogurt")); XCTAssertTrue(refused("dairy", "Lactose-free milk")); XCTAssertTrue(refused("dairy", "Dairy-free spread and cheddar")); XCTAssertTrue(refused("dairy", "Cheddar, dairy-free spread")); XCTAssertFalse(refused("dairy", "Yogurt (dairy-free)"))
    }

    // MARK: 4. Often in it

    func testWhatNearlyAlwaysHasItIsRefused() {
        for (a, i) in [("eggs", "Brioche buns"), ("dairy", "Brioche"), ("fish", "Caesar dressing"), ("nuts", "Dukkah"), ("sesame", "Dukkah"), ("nuts", "Baklava"), ("gluten", "Baklava"), ("eggs", "Sponge cake"), ("shellfish", "Oyster sauce"), ("soy", "Gochujang")] { XCTAssertTrue(refused(a, i), "\(a): \(i)") }
    }

    func testWhatOftenHasItIsForTheLabel() {
        for (a, i) in [("dairy", "Dark chocolate"), ("nuts", "Dark chocolate"), ("gluten", "Rolled oats"), ("eggs", "Whole wheat bread"), ("dairy", "Sourdough bread"), ("nuts", "Granola bars"), ("fish", "Kimchi"), ("shellfish", "Kimchi"), ("shellfish", "Red curry paste"), ("dairy", "Vegan cheese"), ("almonds", "Mixed nuts"), ("shrimp", "Curry paste"), ("peanuts", "Granola")] {
            XCTAssertFalse(refused(a, i), "\(a): \(i)"); XCTAssertEqual(labels(plan(recipe([i])), allergy(a)), ["\(i): \(a)"])
        }
        // Only for the allergy it matters to.
        XCTAssertEqual(labels(plan(recipe(["Rolled oats", "Dark chocolate"])), allergy("shellfish")), [])
        XCTAssertEqual(labels(plan(recipe(["Dark chocolate"])), allergy("nuts", "dairy", "fish")), ["Dark chocolate: nuts, dairy"])
        XCTAssertEqual(labels(plan(recipe(["Gluten-free oats", "Rice"])), allergy("gluten")), [])
        XCTAssertEqual(labels(plan(recipe(["Rice"], steps: ["Grate chocolate over it."])), allergy("nuts")), ["Chocolate: nuts"])
        XCTAssertEqual(plan(recipe(["Dark chocolate"])).checked([Avoid(name: "nuts")]).labels.count, 0, "a dislike isn't worth a label")
    }

    // MARK: 5. Only the word

    func testAFoodNobodyKnowsIsSaidToBeOnlyAWord() {
        let c = plan(recipe(["Rice"])).checked(allergy("kiwi", "nightshades", "nuts"))
        XCTAssertEqual(c.onlyWords, ["kiwi", "nightshades"]); XCTAssertTrue(c.notes.contains { $0.contains("Only checked for the words kiwi") }, "\(c.notes)")
        XCTAssertTrue(refused("kiwi", "2 kiwis")); XCTAssertEqual(plan(recipe(["Rice"])).checked([Avoid(name: "olives")]).onlyWords, [])
        for n in plan(recipe(["Dark chocolate", "Cashews"])).checked(allergy("nuts", "kiwi")).notes { XCTAssertNil(n.range(of: #"\bsafe\b"#, options: [.regularExpression, .caseInsensitive]), n) }
    }

    // MARK: An allergy that comes later

    @MainActor func testALaterAllergyRechecksEverything() async throws {
        let s = Store(records: try RecordStore(name: nil)); await DemoMeals.fill(s, "active")
        XCTAssertEqual(s.mealPlan!.checked(s.avoids).hits.count, 0)
        let r = await Toolbox(store: s, services: ToolServices(open: { _ in })).call("set_foods_to_avoid", ["foods": [["name": "dairy", "allergy": true]]])
        let said = "\(r.outcome)"
        XCTAssertTrue(said.contains("Chicken burrito bowl"), said); XCTAssertTrue(said.contains("freezer"), said)
        let p = s.mealPlan!, bad = p.checked(s.avoids)
        XCTAssertTrue(bad.recipe("bowl").contains { $0.what == "Cheddar" }); XCTAssertTrue(bad.recipe("chili").isEmpty)
        XCTAssertTrue(p.meals.contains { $0.recipeID == "bowl" && $0.isFrozen })
        // It can't be planned again, cooked, or offered instead. The rest of the plan still works.
        let chili = p.meals.first { $0.recipeID == "chili" && $0.isWaiting }!
        XCTAssertThrowsError(try s.swapMeal(chili.id, for: p.recipe("bowl")!)); XCTAssertThrowsError(try s.cookThis("bowl"))
        XCTAssertFalse(p.ideas(for: chili, others: [], avoiding: s.avoids).contains { ["bowl", "oats", "eggs"].contains($0.recipe.id) })
        XCTAssertNoThrow(try s.skipMeal(chili.id)); XCTAssertNoThrow(try s.leaveOpen(p.meals.first { $0.recipeID == "bowl" && $0.isWaiting }!.id))
    }
}
