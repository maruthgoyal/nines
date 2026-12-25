import SwiftUI

/// Worked out from the recipes. Ticked things stay where they are.
struct GroceriesScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var adding = ""
    @State private var problem: String?

    var body: some View {
        ScrollView {
            if let p = app.store.mealPlan { content(p, p.groceries).padding(.horizontal, Space.page).padding(.bottom, Space.xxl) }
            else { Text("No meal plan, so nothing to buy.").foregroundStyle(.inkSoft).padding(Space.page) }
        }
        .scrollDismissesKeyboard(.interactively).onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
    }

    private func content(_ p: MealPlan, _ g: Groceries) -> some View {
        let check = p.checked(app.store.avoids)
        return VStack(alignment: .leading, spacing: Space.xl) {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.left").font(.icon(19, .bold)).frame(width: 44, height: 44, alignment: .leading).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Back")
                    Spacer()
                    ShareLink(item: g.text) { Image(systemName: "square.and.arrow.up").font(.icon(18, .semibold)).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect) }.buttonStyle(.plain).disabled(g.text.isEmpty).accessibilityLabel("Share the list")
                }
                ScreenTitle(title: "Groceries") { Text("\(g.ticked) of \(g.count)").display(19, .bold).monospacedDigit().accessibilityLabel("\(g.ticked) of \(g.count) bought").accessibilityIdentifier("bought") }
                if g.count > 0 { OnePerItem(count: g.count, done: g.ticked).frame(height: 6) }
            }
            if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
            let late = p.addedLate(g)
            if !late.isEmpty { section("\(late.count) more thing\(late.count == 1 ? "" : "s")\(p.firstDay(late).map { " for \($0.date.formatted(.dateTime.weekday(.wide)))" } ?? "")", late, p, check) }
            ForEach(g.aisles) { a in
                let items = a.items.filter { i in !late.contains { $0.id == i.id } }
                if !items.isEmpty { section(a.name.label(), items, p, check) }
            }
            if !g.extras.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    Text("Also").display(17, .bold).accessibilityAddTraits(.isHeader)
                    rows(g.extras) { e in
                        GroceryRow(name: e.name, amount: e.amount, ticked: e.ticked == true, cloths: [], spoken: "") { tick(e.id, e.ticked != true) }
                            .contextMenu { Button("Take it off", systemImage: "trash") { attempt { try app.store.changeMeals(p.id) { $0.extras.removeAll { $0.id == e.id } } } } }
                    }
                }
            }
            if !g.atHome.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    VStack(alignment: .leading, spacing: 1) { Text("Probably at home").display(17, .bold).accessibilityAddTraits(.isHeader); Text("Tap what you've run out of").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                    FlowLayout(spacing: Space.s) {
                        ForEach(g.atHome) { i in
                            Button { attempt { try app.store.changeMeals(p.id) { $0.ranOut.insert(i.id) } }; Haptics.tick() } label: { VStack(alignment: .leading, spacing: Space.hair) {
                                Text([i.name, i.amount].compactMap { $0 }.joined(separator: ", ")).font(.ui(.subheadline, .medium))
                                if let l = check.label(i.name) { LabelNote(l.note) }
                            }.padding(.vertical, Space.xs).padding(.horizontal, Space.m).frame(minHeight: 44).background(Color.surface, in: .corner(.button)) }
                                .buttonStyle(.plain).accessibilityHint("Puts it on the list")
                        }
                    }
                }
            }
            HStack(spacing: Space.s) {
                Image(systemName: "plus").font(.icon(15, .semibold)).foregroundStyle(.inkSoft)
                TextField("Add something else", text: $adding).submitLabel(.done).onSubmit(add).frame(minHeight: 56)
                if !adding.isEmpty { Button("Add", action: add).buttonStyle(.plain).display(17, .bold).frame(minWidth: 44, minHeight: 44) }
            }
            .padding(.horizontal, Space.l).background(Color.surface, in: .corner(.card))
        }
    }

    private func section(_ name: String, _ items: [Groceries.Item], _ p: MealPlan, _ check: FoodCheck) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(name).display(17, .bold).accessibilityAddTraits(.isHeader)
            rows(items) { i in
                let r = i.recipes.compactMap(p.recipe), no = check.hits.filter { $0.place == .ingredient && Groceries.key($0.what) == i.id }.map(\.avoid.name)
                GroceryRow(no: no.isEmpty ? nil : "You avoid \(FoodCheck.list(no))", note: check.label(i.name)?.note, name: i.name, amount: i.more.map { "\($0) more" } ?? i.amount, ticked: i.ticked, cloths: r.compactMap(\.cloth), spoken: r.isEmpty ? "" : "for \(r.map { $0.title.lowercased() }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))") { tick(i.id, !i.ticked) }
            }
        }
    }
    private func rows<T: Identifiable>(_ items: [T], @ViewBuilder _ row: @escaping (T) -> some View) -> some View {
        VStack(spacing: 0) { ForEach(Array(items.enumerated()), id: \.element.id) { i, x in if i > 0 { Divider().padding(.leading, 56) }; row(x) } }.background(Color.surface, in: .corner(.card))
    }
    private func tick(_ id: String, _ on: Bool) { attempt { try app.store.tick(id, on) }; Haptics.tick() }
    private func add() {
        let s = adding.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return }
        attempt { try app.store.changeMeals(app.store.mealPlan?.id) { $0.extras.append(.init(name: s.capitalizedFirst)) } }
        adding = ""
    }
    private func attempt(_ run: () throws -> Void) { do { problem = nil; try run() } catch { problem = error.localizedDescription } }

    /// One stitch per thing to buy.
    private struct OnePerItem: View {
        let count: Int, done: Int
        var body: some View {
            Canvas { g, s in
                let step = s.width / CGFloat(count), w = min(4, step * 0.4)
                for i in 0..<count {
                    let x = CGFloat(i) * step + w / 2
                    g.stroke(Path { $0.move(to: .init(x: x, y: s.height / 2)); $0.addLine(to: .init(x: max(x + 0.5, x + step - w * 2), y: s.height / 2)) }, with: .color(.ink.opacity(i < done ? 1 : 0.2)), style: .init(lineWidth: w, lineCap: .round))
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct GroceryRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    var no: String?
    var note: String?
    let name: String, amount: String?, ticked: Bool, cloths: [Cloth], spoken: String
    let tap: () -> Void

    var body: some View {
        Button(action: tap) {
            HStack(spacing: Space.m) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5).fill(ticked ? Color.ink : .clear)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(ticked ? Color.ink : .inkSoft, lineWidth: 1.6)
                    if ticked { Image(systemName: "checkmark").font(.icon(13, .bold)).foregroundStyle(.canvas) }
                }
                .frame(width: 26, height: 26)
                let layout = type >= .accessibility1 ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: Space.m))
                layout {
                    VStack(alignment: .leading, spacing: Space.xs) {
                    Text(name).foregroundStyle(ticked ? .inkSoft : .ink).multilineTextAlignment(.leading)
                        .overlay(alignment: .bottom) { Under().trim(from: 0, to: ticked ? 1 : 0).stroke(Color.ink, style: .init(lineWidth: 2, lineCap: .round, dash: [5, 4])).frame(height: 2).offset(y: 3).animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: ticked) }
                        if let no { LabelNote(no: no) } else if let note { LabelNote(note) }
                    }
                    if type < .accessibility1 { Spacer(minLength: Space.s) }
                    if let amount { Text(amount.tied).font(.ui(.subheadline, .semibold)).foregroundStyle(ticked ? .inkSoft : .ink).multilineTextAlignment(.trailing) }
                }
                if type >= .accessibility1 { Spacer(minLength: 0) }
                HStack(spacing: 3) { ForEach(Array(cloths.prefix(4).enumerated()), id: \.offset) { _, c in Rectangle().fill(c.color).frame(width: 16, height: 16) } }.frame(minWidth: 16)
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 56).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityElement(children: .ignore).accessibilityLabel([name, amount, no ?? note, spoken].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")).accessibilityAddTraits(ticked ? [.isButton, .isSelected] : .isButton).accessibilityIdentifier("buy-\(name.lowercased())")
    }
    private struct Under: Shape { func path(in r: CGRect) -> Path { Path { $0.move(to: .init(x: 1, y: r.midY)); $0.addLine(to: .init(x: r.maxX - 1, y: r.midY)) } } }
}

extension MealPlan {
    /// What a change of plan put on the list after they'd bought everything.
    func addedLate(_ g: Groceries) -> [Groceries.Item] {
        guard let shopped else { return [] }
        return g.items.filter { !$0.ticked && (!shopped.contains($0.id) || $0.more != nil) }
    }
    func firstDay(_ items: [Groceries.Item]) -> Day? {
        let r = Set(items.flatMap(\.recipes))
        return meals.filter { $0.isWaiting && $0.place == .toCook && r.contains($0.recipeID ?? "") }.map(\.day).min()
    }
}
