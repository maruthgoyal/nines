#if DEBUG
import Foundation

/// A plan as wordy as the coach could make it before its text had limits. `-long 1` puts it in place of the demo's.
enum LongText {
    static let why = "You've told me that evenings are chaos and that you end up picking at whatever the kids leave, so the whole idea here is to get most of your protein in before four in the afternoon, when you still have some say in it. "
    /// About `n` characters, in sentences too long to stand anywhere by themselves.
    static func words(_ n: Int) -> String { String(String(repeating: why, count: n / why.count + 1).prefix(n)) }

    static var nutrition: NutritionPlan {
        NutritionPlan(
            summary: "This is a high-protein, mostly whole-food approach that keeps a small calorie deficit on rest days and sits around maintenance on training days so that your lifts keep moving. We're not banning anything. You told me that strict rules make you quit by the second week, so there's room for a beer and a dessert. The numbers below are targets for an average day and not something to hit perfectly. If you're ever unsure, get the protein first and let the rest fall where it falls.",
            targets: [
                .init(key: "carbs_g", label: "Carbs", unit: "g", min: 220, max: 280), .init(key: "fat_g", label: "Fat", unit: "g", min: 60, max: 80),
                .init(key: "kcal", label: "Calories on an average day", unit: "kcal", min: 2300, max: 2500), .init(key: "protein_g", label: "Protein", unit: "g", min: 160, max: 180),
                .init(key: "fiber_g", label: "Fiber", unit: "g", min: 30), .init(key: "water_ml", label: "Water, coffee and tea included", unit: "ml", min: 2500),
            ],
            guidelines: (0..<12).map { ["Protein first. ", "Front-load the day because by the evening you're tired and the kitchen is full of snacks. ", "Plan the weekend before it starts, not when it's already happening to you. "][$0 % 3] + why + "Don't overthink it: two eggs and a tub of yogurt is most of the way there." },
            meals: (1...8).map { .init(title: "Example meal \($0): Greek yogurt with berries, oats and a scoop of whey", detail: why + "Swap the berries for whatever fruit is cheap that week, and use skyr if the shop is out of Greek yogurt.", nutrients: ["kcal": 480, "protein_g": 42]) })
    }

    @MainActor static func fill(_ store: Store) {
        store.changePlan(reason: words(2000), versioned: true) { p in
            p.title = words(2000); p.summary = words(2000); p.nutrition = nutrition
            for i in p.workouts.indices { p.workouts[i].focus = words(2000) }
            // `-road marathon -long 1`
            for i in (p.road?.events ?? []).indices { p.road!.events[i].title = words(2000); p.road!.events[i].note = words(2000) }
            for i in (p.road?.stretches ?? []).indices { p.road!.stretches[i].title = words(2000); p.road!.stretches[i].focus = words(2000) }
            for i in (p.sessions ?? []).indices { p.sessions![i].title = words(2000); p.sessions![i].note = words(2000); p.sessions![i].target = words(2000) }
        }
    }
}
#endif
