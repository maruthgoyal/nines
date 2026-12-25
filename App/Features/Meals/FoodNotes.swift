import SwiftUI

/// "Check the label for nuts". Plain ink with an outlined tag: something to do, not an alarm.
struct LabelNote: View {
    let text: String
    var icon = "tag"
    /// Which ones, in quieter words under it.
    var detail: String?
    init(_ text: String, icon: String = "tag", detail: String? = nil) { self.text = text; self.icon = icon; self.detail = detail }
    /// Something in it that they can't have.
    init(no text: String) { self.init(text, icon: "xmark.circle") }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).font(.ui(.subheadline, .medium)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(text).font(.ui(.subheadline, .medium))
                if let detail { Text(detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            }
            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What a plan's food check found, in the order it matters.
struct FoodNotes: View {
    let plan: MealPlan, check: FoodCheck
    /// Which labels, not just how many.
    var named = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let s = check.summary(in: plan) { LabelNote(no: s).accessibilityIdentifier("food-refused") }
            if let c = FoodCheck.count(check.labels) {
                LabelNote(c, detail: named ? check.labels.map(\.food).joined(separator: ", ").lowercased().capitalizedFirst : nil).accessibilityIdentifier("food-labels")
            }
            if let a = check.askNote { LabelNote(a) }
            if let o = check.onlyWordNote { LabelNote(o).accessibilityIdentifier("food-only-word") }
        }
    }
    static func isEmpty(_ c: FoodCheck, _ p: MealPlan) -> Bool { c.labels.isEmpty && c.asks.isEmpty && c.onlyWords.isEmpty && c.waiting(in: p).isEmpty }
}

extension MealPlan {
    /// Its own part of the check, for a recipe's page or a suggestion.
    static func checking(_ r: Recipe, _ avoid: [Avoid]) -> FoodCheck { MealPlan(title: r.title, recipes: [r]).checked(avoid) }
}
