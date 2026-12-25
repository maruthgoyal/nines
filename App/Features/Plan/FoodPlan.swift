import SwiftUI

private extension Store {
    /// The numbers today's promises go by.
    var tracked: [String] { commitments.filter { $0.isActive(on: .today) }.compactMap { $0.check?.metric } }
}

/// The food side of the plan at a glance: a line, up to four numbers, and a way to the rest.
struct FoodPlanCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        if let n = app.store.plan?.nutrition, !n.isBlank {
            let targets = n.glance(tracked: app.store.tracked)
            VStack(alignment: .leading, spacing: 0) {
                Text("Food").display(20).accessibilityAddTraits(.isHeader)
                if let s = n.summary.glance(Limit.summary) { Text(s).font(.ui(.subheadline)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true).padding(.top, Space.xs).accessibilityIdentifier("food-summary") }
                VStack(spacing: 0) {
                    ForEach(targets) { TargetRow(target: $0); Divider() }
                    NavigationLink { FoodDetails() } label: {
                        HStack { Text("Details"); Spacer(); Image(systemName: "chevron.right").font(.icon(14, .bold)).foregroundStyle(.inkSoft) }.frame(minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("food-details")
                }
                .padding(.top, Space.xs)
            }
            .padding(.horizontal, Space.l).padding(.top, Space.l).padding(.bottom, Space.xs).background(Color.surface, in: .corner(.card))
            .accessibilityElement(children: .contain).accessibilityIdentifier("food-card")
        }
    }
}

private struct TargetRow: View {
    let target: NutritionPlan.Target
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        // One above the other once both don't fit in a row.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Space.m))
        layout {
            Text(target.label.label(Limit.name))
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
            Text(target.amount.tied).display(17, .bold).monospacedDigit().fixedSize(horizontal: !type.isAccessibilitySize, vertical: true)
        }
        .padding(.vertical, Space.xs).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// Everything behind that card.
struct FoodDetails: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var open: Set<String> = []

    var body: some View {
        if let n = app.store.plan?.nutrition { content(n) } else { Color.canvas.onAppear { dismiss() } }
    }

    private func content(_ n: NutritionPlan) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                VStack(alignment: .leading, spacing: 0) {
                    Button { dismiss() } label: { Image(systemName: "chevron.left").font(.icon(19, .bold)).frame(width: 44, height: 44, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Back")
                    Text("Food").display(32).accessibilityAddTraits(.isHeader)
                    if let s = n.summary.glance(.max) ?? (n.summary.isEmpty ? nil : n.summary) { Text(s).foregroundStyle(.inkSoft).padding(.top, Space.xs) }
                }
                if !n.targets.isEmpty {
                    rows(n.ordered(tracked: app.store.tracked)) { _, t in TargetRow(target: t).padding(.horizontal, Space.l) }.accessibilityElement(children: .contain).accessibilityIdentifier("food-targets")
                }
                // Always open: this is the part that can make someone ill.
                if !app.store.avoids.isEmpty {
                    section("Avoid") { rows(app.store.avoids) { _, a in
                        HStack(alignment: .firstTextBaseline) { Text(a.name.capitalizedFirst); Spacer(minLength: Space.m); if a.allergy == true { Text("Allergy").font(.ui(.subheadline)).foregroundStyle(.inkSoft) } }.padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 44).accessibilityElement(children: .combine)
                    } }
                }
                if !n.guidelines.isEmpty { section("How your coach is thinking") { rows(n.guidelines) { i, g in let g = Guideline(g); fold("guideline-\(i)", g.heading ?? "Note \(i + 1)", g.text) } } }
                // The real ones are in Meals once there's a plan.
                if app.store.mealPlan == nil, !n.meals.isEmpty {
                    section("Meals that fit") { rows(n.meals) { i, m in
                        let title = m.title.label(), whole = title == m.title.asTitle, d = m.detail ?? ""
                        // Short ones say it all. Longer ones fold, like the notes above, with nothing left out.
                        if d.count <= Limit.line, whole {
                            VStack(alignment: .leading, spacing: Space.hair) { Text(title); if !d.isEmpty { Text(d).font(.ui(.subheadline)).foregroundStyle(.inkSoft) } }
                                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, Space.l).padding(.vertical, Space.s)
                        } else { fold("meal-\(i)", title, whole ? d : "\(m.title)\n\(d)") }
                    } }
                }
                Button("Change it") { app.ask("change my food plan: ") }.buttonStyle(.quiet).accessibilityIdentifier("change-food")
            }
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
    }

    private func section(_ title: String, @ViewBuilder _ body: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.m) { SectionTitle(title); body() }
    }
    private func rows<T>(_ all: [T], @ViewBuilder _ row: @escaping (Int, T) -> some View) -> some View {
        VStack(spacing: 0) { ForEach(Array(all.enumerated()), id: \.offset) { i, t in if i > 0 { Divider().padding(.leading, Space.l) }; row(i, t) } }.background(Color.surface, in: .corner(.card))
    }

    @ViewBuilder private func fold(_ id: String, _ title: String, _ text: String?) -> some View {
        let isOpen = open.contains(id)
        if let t = text {
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.quick) { if isOpen { open.remove(id) } else { open.insert(id) } } } label: {
                    HStack(spacing: Space.m) { Text(title).multilineTextAlignment(.leading); Spacer(minLength: 0); Image(systemName: "chevron.down").font(.icon(14, .bold)).foregroundStyle(.inkSoft).rotationEffect(.degrees(isOpen ? 180 : 0)) }
                        .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 48).contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "Open" : "Folded").accessibilityIdentifier(id)
                if isOpen { Text(t).font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.horizontal, Space.l).padding(.bottom, Space.l) }
            }
        } else { Text(title).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).padding(.horizontal, Space.l) }
    }
}

/// Under a name that was too long to show whole: the way to all of it. Nothing at all for a name that fits.
struct WholeName: View {
    let name: String
    init(_ name: String) { self.name = name }
    var body: some View { if name.label() != name { Folded(name, 0).font(.ui(.subheadline)).foregroundStyle(.inkSoft) } }
}

/// Text from the coach that may be from before there were limits. Too long, it shows its first sentence if that fits, and the rest with a tap.
struct Folded: View {
    let text: String, limit: Int
    /// What stands there when not even the first sentence fits.
    var instead: String?
    @State private var isOpen = false
    init(_ text: String, _ limit: Int, instead: String? = nil) { self.text = text; self.limit = limit; self.instead = instead }

    var body: some View {
        if text.count <= limit { Text(text).fixedSize(horizontal: false, vertical: true) }
        else {
            VStack(alignment: .leading, spacing: 0) {
                if isOpen { Text(text).fixedSize(horizontal: false, vertical: true) } else if let s = text.glance(limit) ?? instead { Text(s).fixedSize(horizontal: false, vertical: true) }
                Button(isOpen ? "Show less" : "Read all of it") { withAnimation(.quick) { isOpen.toggle() } }.buttonStyle(.plain).font(.ui(.subheadline, .semibold)).foregroundStyle(.ink).frame(minHeight: 44).contentShape(.rect)
            }
        }
    }
}
