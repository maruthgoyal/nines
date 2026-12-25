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
        for r in recipes { for f in Avoid.found(in: r, avoid) { out.append("\(r.title) has \(f.ingredient), and they avoid \(f.avoid.name)\(f.avoid.isAllergy ? " because of an allergy" : "").") } }
        for m in meals where m.recipeID == nil && m.state != .open { for a in avoid where a.isIn(m.title ?? "") { out.append("\(m.title ?? "") on \(m.day.key) sounds like it has \(a.name), which they avoid.") } }
        return out
    }
    /// What can't be told from the ingredients. Said out loud rather than guessed.
    func unchecked(avoiding avoid: [Avoid]) -> [String] {
        guard avoid.contains(where: \.isAllergy) else { return [] }
        let plain = meals.filter { $0.recipeID == nil && $0.state != .open }.compactMap(\.title)
        let bought = recipes.flatMap { r in r.ingredients.filter { Avoid.isReadyMade($0.name) }.map(\.name) }
        return Array(Set(plain + bought)).sorted()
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

/// Something they can't or won't eat, checked against ingredient names here as well as by the coach.
struct Avoid: Codable, Equatable, Identifiable {
    var name: String
    var allergy: Bool?
    var id: String { name.lowercased() }
    var isAllergy: Bool { allergy == true }

    private static let families: [(names: [String], members: [String])] = [
        (["nut", "tree nut", "treenut"], ["nut", "almond", "cashew", "walnut", "pecan", "pistachio", "hazelnut", "macadamia", "brazil nut", "pine nut", "praline", "marzipan", "frangipane", "nutella", "pesto", "chestnut", "nougat", "amaretto"]),
        // Someone who says "nuts" may well mean peanuts too. "Tree nuts" leaves them out.
        (["nut"], ["peanut", "groundnut", "satay"]),
        (["peanut", "groundnut"], ["peanut", "groundnut", "satay"]),
        (["dairy", "milk", "lactose"], ["milk", "butter", "cream", "cheese", "yogurt", "yoghurt", "whey", "casein", "ghee", "kefir", "custard", "parmesan", "mozzarella", "cheddar", "feta", "ricotta", "halloumi", "paneer", "gouda", "brie", "mascarpone", "skyr", "quark", "buttermilk", "creme fraiche", "pesto", "burrata", "camembert", "gruyere", "provolone", "pecorino", "manchego", "stilton", "labneh", "half and half", "gelato", "ranch"]),
        (["gluten", "wheat", "coeliac", "celiac"], ["wheat", "flour", "bread", "breadcrumb", "pasta", "spaghetti", "noodle", "couscous", "bulgur", "barley", "rye", "farro", "spelt", "semolina", "seitan", "panko", "pita", "bagel", "cracker", "baguette", "bun", "roll", "naan", "sourdough", "tortilla", "soy sauce", "malt", "orzo", "macaroni", "penne", "lasagne", "lasagna", "ramen", "udon", "beer", "croissant", "crouton", "filo", "phyllo", "pastry", "pizza", "gnocchi", "matzo", "fettuccine", "linguine", "rigatoni", "fusilli", "ravioli", "wonton", "gyoza", "teriyaki"]),
        (["egg"], ["egg", "mayonnaise", "mayo", "meringue", "aioli", "hollandaise", "frittata", "omelette", "omelet"]),
        (["shellfish", "crustacean", "seafood"], ["shrimp", "prawn", "crab", "lobster", "crayfish", "langoustine", "clam", "mussel", "oyster", "scallop", "squid", "calamari", "octopus", "shellfish", "crawfish", "cockle", "whelk", "krill", "scampi", "langoustine"]),
        (["fish", "seafood"], ["fish", "salmon", "tuna", "cod", "haddock", "tilapia", "trout", "sardine", "anchovy", "mackerel", "halibut", "bass", "herring", "pollock", "worcestershire", "snapper", "grouper", "catfish", "swordfish", "monkfish", "sole", "flounder", "perch", "hake", "mahi", "barramundi", "turbot", "eel", "caviar", "roe", "kipper", "branzino", "plaice", "surimi"]),
        (["soy", "soya"], ["soy", "soya", "tofu", "tempeh", "edamame", "miso", "tamari", "soybean", "natto", "teriyaki", "hoisin"]),
        (["sesame"], ["sesame", "tahini", "hummus", "houmous", "halva", "zaatar", "za'atar", "gomasio"]),
        (["pork"], ["pork", "bacon", "ham", "prosciutto", "pancetta", "chorizo", "salami", "lard", "gelatin", "gelatine", "pepperoni", "guanciale", "mortadella", "gammon"]),
        (["meat"], ["beef", "pork", "lamb", "chicken", "turkey", "duck", "bacon", "ham", "sausage", "mince", "steak", "veal", "venison", "chorizo", "salami", "prosciutto", "pancetta", "pepperoni", "gammon", "bison", "goat", "rabbit", "goose", "quail", "guanciale", "mortadella"]),
        (["mustard"], ["mustard"]), (["celery"], ["celery", "celeriac"]), (["lupin"], ["lupin"]), (["mollusc", "mollusk"], ["clam", "mussel", "oyster", "scallop", "squid", "calamari", "octopus", "snail"]),
    ]
    /// Names that hold a word without holding the food.
    private static let harmless: [(avoid: String, name: String)] = [
        ("dairy", "coconut milk"), ("dairy", "almond milk"), ("dairy", "oat milk"), ("dairy", "soy milk"), ("dairy", "rice milk"), ("dairy", "coconut cream"), ("dairy", "peanut butter"), ("dairy", "almond butter"), ("dairy", "cashew butter"), ("dairy", "nut butter"), ("dairy", "cocoa butter"), ("dairy", "butter bean"), ("dairy", "butter lettuce"), ("dairy", "butternut"), ("dairy", "cream of tartar"), ("dairy", "dairy free"), ("dairy", "vegan"),
        ("gluten", "gluten free"), ("gluten", "corn tortilla"), ("gluten", "rice noodle"), ("gluten", "almond flour"), ("gluten", "rice flour"), ("gluten", "coconut flour"), ("gluten", "corn flour"), ("gluten", "cornflour"), ("gluten", "chickpea flour"), ("gluten", "buckwheat"), ("gluten", "chickpea pasta"), ("gluten", "lentil pasta"), ("gluten", "tapioca flour"),
        ("nut", "nutmeg"), ("nut", "coconut"), ("nut", "butternut"), ("nut", "water chestnut"), ("nut", "doughnut"), ("nut", "nut free"),
        ("egg", "eggplant"), ("egg", "egg free"), ("fish", "shellfish"),
    ]

    /// Lowercase, one of each: "Eggs" is "egg" and "Berries" is "berry".
    static func words(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en")).split { !$0.isLetter && !$0.isNumber }.map { w in
            let w = String(w)
            if w.count > 4, w.hasSuffix("ies") { return w == "anchovies" ? "anchovy" : w.dropLast(3) + "y" }
            if w.count > 4, ["oes", "shes", "ches", "sses", "xes"].contains(where: w.hasSuffix) { return String(w.dropLast(2)) }
            return w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") && !["couscous", "hummus", "houmous", "asparagus", "octopus"].contains(w) ? String(w.dropLast()) : w
        }
    }
    private static func has(_ w: [String], _ part: [String]) -> Bool { !part.isEmpty && w.count >= part.count && (0...(w.count - part.count)).contains { Array(w[$0..<($0 + part.count)]) == part } }

    func isIn(_ ingredient: String) -> Bool {
        var mine = Self.words(name).filter { !["allergy", "allergic", "allergie", "intolerance", "intolerant", "to", "free", "no", "all", "any", "product"].contains($0) }
        if mine.isEmpty { mine = Self.words(name) }
        let said = mine.joined(separator: " ")
        let family = Self.families.filter { $0.names.contains(said) }
        let kinds = Set(family.flatMap(\.names)).union([said])
        var it = Self.words(ingredient)
        // Takes the harmless part out, so "coconut milk and cream" still has cream in it.
        for h in Self.harmless where kinds.contains(h.avoid) {
            let p = Self.words(h.name)
            if h.name.hasSuffix(" free") || h.name == "vegan" { if Self.has(it, p) { return false } }
            while it.count >= p.count, let at = (0...(it.count - p.count)).first(where: { Array(it[$0..<($0 + p.count)]) == p }) { it.removeSubrange(at..<(at + p.count)) }
        }
        return Self.has(it, mine) || family.contains { $0.members.contains { Self.has(it, Self.words($0)) } }
    }

    static func found(in r: Recipe, _ avoid: [Avoid]) -> [(ingredient: String, avoid: Avoid)] {
        avoid.flatMap { a in r.ingredients.filter { a.isIn($0.name) }.map { ($0.name, a) } + (r.ingredients.isEmpty && a.isIn(r.title) ? [(r.title, a)] : []) }
    }

    /// Named after a meat without being a piece of it. A chicken sausage is still raw chicken.
    static func isMadeFrom(_ s: String) -> Bool {
        let w = words(s)
        return ["sauce", "paste", "stock", "broth", "cube", "bouillon", "seasoning", "gravy", "soup"].contains { has(w, [$0]) }
    }
    /// Its own ingredients are on a label nobody here has read.
    static func isReadyMade(_ s: String) -> Bool {
        let w = words(s)
        return ["sauce", "paste", "stock", "broth", "cube", "bouillon", "dressing", "marinade", "seasoning", "mix", "sausage", "burger", "granola", "bar", "pesto", "gravy", "curry", "soup", "protein powder", "ready meal"].contains { has(w, words($0)) }
    }
}
