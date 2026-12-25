import Foundation

/// An amount in units that can be added up, or kept apart when they can't: "1 cup + 2 cans".
struct Amounts: Equatable {
    /// By kind of unit: "g", "ml", "" for things you count, or the unit's own word.
    private(set) var parts: [String: Double] = [:]
    /// Whether they think in pounds and cups.
    private var isUS = false

    private static let mass = ["g": 1, "gram": 1, "kg": 1000, "kilo": 1000, "kilogram": 1000, "oz": 28.3495, "ounce": 28.3495, "lb": 453.592, "pound": 453.592]
    private static let volume = ["ml": 1, "milliliter": 1, "millilitre": 1, "l": 1000, "liter": 1000, "litre": 1000, "tsp": 4.92892, "teaspoon": 4.92892, "tbsp": 14.7868, "tablespoon": 14.7868, "cup": 236.588, "fl oz": 29.5735]
    private static let us: Set = ["oz", "ounce", "lb", "pound", "tsp", "teaspoon", "tbsp", "tablespoon", "cup", "fl oz"]

    init() {}
    init(saved: [String: Double]) { parts = saved }
    init(_ amount: Double?, _ unit: String?) {
        guard let amount, amount > 0 else { return }
        var u = (unit ?? "").lowercased().trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        if let one = ["loaves": "loaf", "bunches": "bunch", "boxes": "box", "pouches": "pouch", "dashes": "dash", "pinches": "pinch"][u] { u = one } else if u.count > 3, u.hasSuffix("s") { u.removeLast() } else if u == "lbs" { u = "lb" }
        if ["piece", "whole", "each", "item", "count", "large", "medium", "small"].contains(u) { u = "" }
        isUS = Self.us.contains(u)
        if let k = Self.mass[u] { parts["g"] = amount * k } else if let k = Self.volume[u] { parts["ml"] = amount * k } else { parts[u] = amount }
    }

    static func + (a: Amounts, b: Amounts) -> Amounts {
        var out = a
        out.parts.merge(b.parts, uniquingKeysWith: +)
        out.isUS = a.isUS || b.isUS
        return out
    }
    static func * (a: Amounts, k: Double) -> Amounts { var out = a; out.parts = a.parts.mapValues { $0 * k }; return out }

    /// What's still missing when some was bought already. A little less than a hundredth more isn't.
    func beyond(_ had: [String: Double]) -> Amounts {
        var out = self
        out.parts = parts.reduce(into: [:]) { o, p in
            // Three whole cans were bought for 2.4 of them, so 2.8 needs no more.
            let whole = Self.isCounted(p.key), up = { (v: Double) in whole ? (v - 0.001).rounded(.up) : v }
            let more = up(p.value) - up(had[p.key] ?? 0); if more > max(0.001, p.value * 0.01) { o[p.key] = more }
        }
        return out
    }
    var isEmpty: Bool { parts.isEmpty }
    /// Cans, jars, bunches and whole vegetables. Nobody opens 2.4 cans.
    private static func isCounted(_ unit: String) -> Bool { unit != "g" && unit != "ml" }
    /// To the nearest half, but never to nothing, and a recipe's own quarter of an onion stays one.
    private static func half(_ v: Double) -> Double { v < 1 && (abs(v - 0.25) < 0.01 || abs(v - 0.75) < 0.01) ? v : max(0.5, (v * 2).rounded() / 2) }
    /// What a recipe asks for once it's been rounded for a kitchen, so that shopping covers it.
    var asCooked: Amounts { var out = self; out.parts = parts.reduce(into: [:]) { $0[$1.key] = Self.isCounted($1.key) ? max($1.value, Self.half($1.value)) : $1.value }; return out }

    /// Fractions the way a recipe has them: "½ cup".
    var kitchen: String? {
        var a = self
        a.parts = parts.reduce(into: [:]) { $0[$1.key] = Self.isCounted($1.key) ? Self.half($1.value) : $1.value }
        return a.text(shop: false).map { s in
            let w = s.split(separator: " ").map(String.init)
            return w.indices.map { i -> String in
                guard let d = Double(w[i]), d < 10, d != d.rounded() else { return w[i] }
                let unit = i + 1 < w.count ? w[i + 1] : ""
                // Scales read decimals of a kilo. Spoons and cups come in these.
                guard !["kg", "l", "g", "ml"].contains(unit) else { return w[i] }
                let whole = Int(d), part = d - Double(whole)
                var signs: [(Double, String)] = [(0, ""), (0.25, "¼"), (0.33, "⅓"), (0.5, "½"), (0.67, "⅔"), (0.75, "¾"), (1, "")]
                if whole == 0 { signs[0] = (0.125, "⅛") }
                if unit.hasPrefix("lb") || unit == "oz" { signs.removeAll { $0.1 == "⅓" || $0.1 == "⅔" } }
                let f = signs.min { abs($0.0 - part) < abs($1.0 - part) }!
                return f.0 == 1 ? "\(whole + 1)" : (whole > 0 ? "\(whole)" : "") + f.1
            }.joined(separator: " ")
        }
    }

    /// `shop` rounds up to what you can buy: whole cans, quarter pounds.
    func text(shop: Bool) -> String? {
        guard !parts.isEmpty else { return nil }
        func up(_ v: Double, _ step: Double) -> Double { shop ? (v / step - 0.001).rounded(.up) * step : v }
        func n(_ v: Double) -> String { if shop, v < 10 { for (part, sign) in [(0.25, "¼"), (0.5, "½"), (0.75, "¾")] where abs(v - v.rounded(.down) - part) < 0.01 { return (v >= 1 ? "\(Int(v))" : "") + sign } }; return v.formatted(.number.precision(.fractionLength(0...(v < 10 ? 2 : 0))).grouping(.never)) }
        let lines = parts.sorted { ($0.key == "g" ? 0 : $0.key == "ml" ? 1 : 2, $0.key) < ($1.key == "g" ? 0 : $1.key == "ml" ? 1 : 2, $1.key) }.map { unit, v -> String in
            switch unit {
            case "g" where isUS: return v < 453.592 * 0.95 ? "\(n(up(v / 28.3495, 1))) oz" : "\(n(up(v / 453.592, 0.25))) lb"
            case "g": return v < 1000 ? "\(n(up(v, 10))) g" : "\(n(up(v / 1000, 0.1))) kg"
            case "ml" where isUS: return v < 14.7 ? "\(n(up(v / 4.92892, 0.5))) tsp" : v < 58 ? "\(n(up(v / 14.7868, 0.5))) tbsp" : { let c = up(v / 236.588, 0.25); return "\(n(c)) \(c > 1 ? "cups" : "cup")" }()
            case "ml": return v < 1000 ? "\(n(up(v, 10))) ml" : "\(n(up(v / 1000, 0.1))) l"
            case "": return n(up(v, 1))
            default: let c = up(v, 1); return "\(n(c)) \(unit)\(c > 1 && !unit.hasSuffix("s") ? (["bunch", "box", "pouch", "dash", "pinch"].contains(unit) ? "es" : unit == "loaf" ? "" : "s") : "")".replacingOccurrences(of: "loaf", with: c > 1 ? "loaves" : "loaf")
            }
        }
        return lines.joined(separator: " + ")
    }
}

struct Groceries: Equatable {
    struct Item: Equatable, Identifiable {
        let id: String
        let name: String
        /// To buy, in shop sizes. nil when no recipe says how much.
        let amount: String?
        let recipes: [String]
        let ticked: Bool
        /// Bought once, and then the plan asked for more: how much more.
        let more: String?
        fileprivate let total: Amounts
    }
    struct Aisle: Equatable, Identifiable { let name: String; let items: [Item]; var id: String { name } }

    let aisles: [Aisle]
    /// Probably in the cupboard already.
    let atHome: [Item]
    let extras: [MealPlan.Extra]

    var items: [Item] { aisles.flatMap(\.items) }
    var count: Int { items.count + extras.count }
    var ticked: Int { items.count(where: \.ticked) + extras.count { $0.ticked == true } }

    static func key(_ name: String) -> String { Avoid.words(name).joined(separator: " ") }
    /// The way round a shop, for the names coaches tend to use. Any other aisle comes after, as written.
    private static let order = ["produce", "fruit", "vegetables", "bakery", "meat", "fish", "meat and fish", "dairy", "dairy and eggs", "eggs", "frozen", "grains", "canned", "pantry", "spices"]

    /// The sum of what the planned meals need, never something the coach wrote.
    init(_ plan: MealPlan) {
        struct Need { var name: String, aisle: String?, amounts = Amounts(), recipes: [String] = [], home = true }
        var needs: [String: Need] = [:], order: [String] = []
        for r in plan.recipes {
            let n = plan.cooking(r)
            guard n > 0, r.portions > 0 else { continue }
            for i in r.ingredients {
                let k = Self.key(i.name)
                guard !k.isEmpty else { continue }
                if needs[k] == nil { needs[k] = Need(name: i.name, aisle: i.aisle); order.append(k) }
                needs[k]!.amounts = needs[k]!.amounts + (Amounts(i.amount, i.unit) * (Double(n) / Double(r.portions))).asCooked
                if !needs[k]!.recipes.contains(r.id) { needs[k]!.recipes.append(r.id) }
                needs[k]!.aisle = needs[k]!.aisle ?? i.aisle
                if i.atHome != true { needs[k]!.home = false }
            }
        }
        func item(_ k: String) -> Item {
            let n = needs[k]!, had = plan.bought[k], left = had.map { n.amounts.beyond($0) }, more = left?.isEmpty == false ? left?.text(shop: true) : nil
            return Item(id: k, name: n.name.prefix(1).uppercased() + n.name.dropFirst(), amount: more ?? n.amounts.text(shop: true), recipes: n.recipes, ticked: had != nil && more == nil, more: more, total: n.amounts)
        }
        atHome = order.filter { needs[$0]!.home && !plan.ranOut.contains($0) }.map(item)
        let list = order.filter { !needs[$0]!.home || plan.ranOut.contains($0) }
        let names = Dictionary(grouping: list) { (needs[$0]!.aisle?.trimmingCharacters(in: .whitespaces)).flatMap { $0.isEmpty ? nil : $0.prefix(1).uppercased() + $0.dropFirst().lowercased() } ?? "Everything else" }
        func place(_ n: String) -> Int { n == "Everything else" ? 99 : Self.order.firstIndex(of: n.lowercased()) ?? 50 }
        aisles = names.map { Aisle(name: $0.key, items: $0.value.map(item)) }.sorted { (place($0.name), $0.name) < (place($1.name), $1.name) }
        extras = plan.extras
    }

    /// For the share sheet, without what's already in the basket.
    var text: String {
        var out = aisles.compactMap { a -> String? in
            let left = a.items.filter { !$0.ticked }
            return left.isEmpty ? nil : ([a.name] + left.map { "- \($0.name)\($0.amount.map { ", \($0)" } ?? "")" }).joined(separator: "\n")
        }
        let more = extras.filter { $0.ticked != true }
        if !more.isEmpty { out.append((["Also"] + more.map { "- \($0.name)\($0.amount.map { ", \($0)" } ?? "")" }).joined(separator: "\n")) }
        return out.joined(separator: "\n\n")
    }
}

extension MealPlan {
    var groceries: Groceries { Groceries(self) }

    mutating func tick(_ id: String, _ on: Bool) {
        defer { let g = groceries; if on, g.count > 0, g.ticked == g.count { shopped = Set(g.items.map(\.id)) } }
        if let i = extras.firstIndex(where: { $0.id == id }) { extras[i].ticked = on ? true : nil; return }
        guard let item = (groceries.items + groceries.atHome).first(where: { $0.id == id }) else { return }
        bought[id] = on ? item.total.parts : nil
    }
}
