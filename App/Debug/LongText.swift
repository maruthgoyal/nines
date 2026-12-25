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

    private static func fill(_ blocks: inout [Block], _ atLimits: Bool) {
        func t(_ limit: Int) -> String { atLimits ? words(limit) : words(2000) }
        for b in blocks.indices {
            blocks[b].title = t(Limit.name); blocks[b].note = t(Limit.line)
            for e in blocks[b].exercises.indices {
                blocks[b].exercises[e].name = t(Limit.exercise); blocks[b].exercises[e].cue = t(Limit.line)
                // Questions have had limits from the start.
                for q in (blocks[b].exercises[e].ask ?? []).indices {
                    let old = blocks[b].exercises[e].ask![q]
                    blocks[b].exercises[e].ask![q].text = words(Limit.line); blocks[b].exercises[e].ask![q].options = old.options.map { $0.map { _ in words(Limit.answer) } }
                    blocks[b].exercises[e].ask![q].low = old.low.map { _ in words(Limit.end) }; blocks[b].exercises[e].ask![q].high = old.high.map { _ in words(Limit.end) }
                }
                for s in blocks[b].exercises[e].sets.indices where blocks[b].exercises[e].sets[s].label != nil { blocks[b].exercises[e].sets[s].label = t(Limit.target) }
                for o in (blocks[b].exercises[e].options ?? []).indices { blocks[b].exercises[e].options![o].label = t(Limit.version); blocks[b].exercises[e].options![o].when = t(Limit.line); blocks[b].exercises[e].options![o].exercise.name = t(Limit.exercise) }
            }
        }
    }
    /// The workout they're in the middle of. `-set versions -wordy old`
    @MainActor static func fillSession(_ store: Store, atLimits: Bool) { try? store.updateSession { fill(&$0.blocks, atLimits) } }

    /// Every text the coach can put on a screen, as long as it may be now or as long as it could once get. Steps keep their cooking temperature, at the very end.
    @MainActor static func fillAll(_ store: Store, atLimits: Bool) {
        func t(_ limit: Int) -> String { atLimits ? words(limit) : words(2000) }
        let hot = " It's ready when the middle reads 165°F."
        func step(_ limit: Int) -> String { let n = atLimits ? limit : 2000; return words(n - hot.count - 1) + "." + hot }
        store.changePlan(reason: t(Limit.line)) { p in
            p.title = t(Limit.exercise); p.summary = t(Limit.summary)
            for i in p.commitments.indices { p.commitments[i].title = t(Limit.name); p.commitments[i].detail = t(Limit.line) }
            for i in p.workouts.indices { p.workouts[i].title = t(Limit.name); p.workouts[i].focus = t(Limit.line); fill(&p.workouts[i].blocks, atLimits) }
            p.nutrition?.summary = t(Limit.summary)
            for i in (p.road?.events ?? []).indices { p.road!.events[i].title = t(Limit.name); p.road!.events[i].note = t(Limit.line) }
            for i in (p.road?.stretches ?? []).indices { p.road!.stretches[i].title = t(Limit.name); p.road!.stretches[i].focus = t(Limit.line) }
            for i in (p.sessions ?? []).indices { p.sessions![i].title = t(Limit.name); p.sessions![i].note = t(Limit.line); p.sessions![i].target = t(Limit.target) }
            if let n = p.nutrition { for i in n.targets.indices { p.nutrition?.targets[i].label = t(Limit.name) } }
        }
        store.updateProfile { $0.facts = (0..<3).map { _ in .init(text: t(Limit.step)) } }
        for f in store.foods { var f = f; f.title = t(Limit.name); f.detail = t(Limit.step); store.saveFood(f) }
        for m in store.mealPlans {
            _ = try? store.changeMeals(m.id) { p in
                p.title = t(Limit.name)
                for i in p.meals.indices { if p.meals[i].title != nil { p.meals[i].title = t(Limit.name) }; p.meals[i].label = p.meals[i].label.map { _ in t(Limit.name) } }
                for i in p.recipes.indices { p.recipes[i].title = t(Limit.name); p.recipes[i].steps = p.recipes[i].steps.map { _ in step(Limit.step) } }
                for i in p.prep.indices {
                    p.prep[i].title = t(Limit.name)
                    for s in p.prep[i].steps.indices { p.prep[i].steps[s].title = t(Limit.name); p.prep[i].steps[s].lines = [step(Limit.line)]; p.prep[i].steps[s].timer = t(Limit.name); p.prep[i].steps[s].check = step(Limit.line) }
                    for s in p.prep[i].timers.indices { p.prep[i].timers[s].title = t(Limit.name) }
                }
            }
        }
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
