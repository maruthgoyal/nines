import SwiftUI

/// The week's food. A plan that's only suggested can be looked through here too.
struct MealsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    /// nil follows the plan in use.
    var id: String?
    var inSheet = false
    @State private var day: Day?
    @State private var changing: PlannedMeal?
    @State private var problem: String?
    @State private var cooking: Cooking?
    @State private var opened = false

    struct Cooking: Identifiable, Hashable { let id: String }

    private var plan: MealPlan? { id.map { i in app.store.mealPlans.first { $0.id == i } } ?? app.store.mealPlan }

    var body: some View {
        ScrollViewReader { scroll in ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                if let p = plan { filled(p) } else { VStack(alignment: .leading, spacing: Space.l) { bar(nil); NoMealPlan() }.padding(.horizontal, Space.page) }
            }
            .padding(.top, big ? 0 : Space.s).padding(.bottom, Space.xxl)
        }
        // Every day is on the page then, and the ones that are over come first.
        .task {
            guard big, !opened, let p = plan else { return }
            opened = true
            // The page has no height yet while it's being pushed, and a scroll then goes nowhere.
            try? await Task.sleep(for: .milliseconds(50))
            if let d = Self.opensAt(p), d != p.days.first(where: { !p.meals(on: $0).isEmpty }) { scroll.scrollTo(d, anchor: .top) }
        }
        }
        .onCanvas().toolbarVisibility(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { if big { leave.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, inSheet ? Space.l : 0).background(Color.canvas) } }
        .sheet(item: $changing) { m in if let p = plan { MealSwap(planID: p.id, mealID: m.id).environment(app) } }
        .fullScreenCover(item: $cooking) { PrepScreen(prepID: $0.id).environment(app) }
        .fades(plan?.state == .suggested).safeAreaInset(edge: .bottom, spacing: 0) {
            if let p = plan, p.state == .suggested {
                Button("Use it") { do { try app.store.useMeals(p.id); Haptics.success(); if inSheet { app.sheet = nil } } catch { problem = error.localizedDescription } }
                    .buttonStyle(.primary).padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.m)
                    // The list fades out above it, or its next title reads as the button's own.
                    .pinned()
            }
        }
        .underBar()
    }

    /// Where the page starts when all the days are under each other: today, or the next day with something on it.
    static func opensAt(_ p: MealPlan, today: Day = .today) -> Day? {
        let days = p.days.filter { !p.meals(on: $0).isEmpty }
        return days.first { $0 >= today } ?? days.last
    }

    /// At the largest sizes the page can open halfway down, so this stays in sight.
    private var leave: some View { PageButton(inSheet ? "Close" : "Back", inSheet ? "xmark" : "chevron.left", edge: .leading) { dismiss() } }
    private var big: Bool { type >= .accessibility1 }

    private func bar(_ p: MealPlan?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !big { leave }
            ScreenTitle(title: p.map { $0.state == .active ? "Meals" : $0.title.label() } ?? "Meals") {
                if p?.state == .active { Button("Change it") { app.sheet = nil; app.ask("Can you change my meals: ") }.buttonStyle(QuietButton(height: 46)).fixedSize() }
            }
        }
    }

    @ViewBuilder private func filled(_ p: MealPlan) -> some View {
        let check = p.checked(app.store.avoids)
        let chosen = day ?? (p.days.contains(.today) ? .today : p.days.first ?? .today)
        bar(p).padding(.horizontal, Space.page)
        if !FoodNotes.isEmpty(check, p) {
            VStack(alignment: .leading, spacing: Space.m) {
                FoodNotes(plan: p, check: check, named: true)
                if !check.waiting(in: p).isEmpty { Button("Swap them") { app.sheet = nil; app.ask("Can you swap the meals I can't have? ") }.buttonStyle(QuietButton(height: 46)).fixedSize().accessibilityIdentifier("swap-refused") }
            }
            .padding(.horizontal, Space.page)
        }
        if let problem { Text(problem).font(.ui(.subheadline, .medium)).padding(.horizontal, Space.page) }
        if type >= .accessibility1 {
            ForEach(p.days, id: \.self) { d in if !p.meals(on: d).isEmpty { list(p, d, check).id(d) } }
        } else {
            week(p, chosen)
            list(p, chosen, check)
        }
        if p.state == .active, let s = app.store.missedPrep { MissedPrep(prep: s).padding(.horizontal, Space.page) }
        if p.state == .active { tiles(p).padding(.horizontal, Space.page) }
        recipes(p).padding(.horizontal, Space.page)
    }

    // MARK: The week

    private func week(_ p: MealPlan, _ chosen: Day) -> some View {
        let days = p.days
        return GeometryReader { g in
            let wide = days.count > 7 ? CGFloat(days.count) * 56 : g.size.width, col = wide / CGFloat(max(days.count, 1))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    VStack(spacing: Space.s) {
                        HStack(spacing: 0) {
                            ForEach(days, id: \.self) { d in
                                Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.ui(.footnote, d == chosen ? .bold : .medium)).foregroundStyle(d == chosen ? .ink : .inkSoft).lineLimit(1).minimumScaleFactor(0.6).frame(width: col).id(d)
                            }
                        }
                        .accessibilityHidden(true)
                        ZStack(alignment: .topLeading) {
                            WeekCloth(plan: p)
                            ForEach(WeekCloth.outlines(p, in: .init(width: wide, height: 216), wobble: 0), id: \.meal.id) { m, o in
                                Button { day = m.day; if m.state == .open { changing = m } } label: {
                                    ZStack {
                                        Color.clear
                                        if m.state == .open { Image(systemName: "plus").font(.icon(15, .semibold)).foregroundStyle(.inkSoft) }
                                        else if m.isFrozen, m.isWaiting { Image(systemName: "snowflake").font(.icon(15, .semibold)).foregroundStyle(.ink) }
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain).frame(width: o.bounds.width, height: o.bounds.height).offset(x: o.bounds.minX, y: o.bounds.minY)
                                .holdMenu(Path(CGRect(origin: .zero, size: o.bounds.size)), when: p.state == .active) { menu(p, m) }
                                .accessibilityLabel(p.spoken(m)).accessibilityHint(m.state == .open ? "Asks for ideas" : "Shows the day").accessibilityIdentifier("week-\(m.id)")
                            }
                            if let i = days.firstIndex(of: chosen) { Rectangle().strokeBorder(Color.ink, lineWidth: 3).frame(width: col, height: 216).offset(x: CGFloat(i) * col).allowsHitTesting(false).accessibilityHidden(true) }
                        }
                        .frame(width: wide, height: 216, alignment: .topLeading)
                    }
                }
                .scrollIndicators(.hidden).scrollDisabled(days.count <= 7).onAppear { reader.scrollTo(chosen, anchor: .center) }
            }
        }
        .frame(height: 244)
    }

    // MARK: A day

    private func list(_ p: MealPlan, _ d: Day, _ check: FoodCheck) -> some View {
        let meals = p.meals(on: d), protein = meals.compactMap { p.recipe($0.recipeID)?.nutrients["protein_g"] }.reduce(0, +)
        return VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle(d.date.formatted(.dateTime.weekday(.wide)), detail: protein > 0 ? "about \(Fmt.number(protein.rounded())) g protein" : nil)
            if meals.isEmpty { Text("Nothing planned.").foregroundStyle(.inkSoft) }
            else {
                VStack(spacing: 0) {
                    ForEach(Array(meals.enumerated()), id: \.element.id) { i, m in
                        if i > 0 { Divider().padding(.leading, Space.l) }
                        MealRow(plan: p, meal: m, no: m.isWaiting ? FoodCheck.warning(check.meal(m)) : nil, change: { changing = m }, cook: { cook(p, m) }, failed: { problem = $0 }).holdMenu(when: p.state == .active) { menu(p, m) }
                    }
                }
                .background(Color.surface, in: .corner(.card))
            }
        }
        .padding(.horizontal, Space.page)
    }

    /// The recipe on its own, a step at a time.
    private func cook(_ p: MealPlan, _ m: PlannedMeal) {
        guard let r = p.recipe(m.recipeID) else { return }
        do { cooking = .init(id: try app.store.cookThis(r.id)) } catch { problem = error.localizedDescription }
    }

    @ViewBuilder private func menu(_ p: MealPlan, _ m: PlannedMeal) -> some View {
        if p.state == .active {
            if m.isWaiting || m.state == .open {
                Button(m.state == .open ? "Get ideas" : "Swap or move", systemImage: "arrow.left.arrow.right") { changing = m }
                if m.isWaiting { Button("Skip it", systemImage: "xmark") { attempt { try app.store.skipMeal(m.id) } } }
            } else { Button("Undo", systemImage: "arrow.uturn.backward") { attempt { try app.store.undoMeal(m.id) } } }
        }
    }
    private func attempt(_ run: () throws -> Void) { do { problem = nil; try run(); Haptics.soft() } catch { problem = error.localizedDescription } }

    // MARK: Prep, groceries, recipes

    private func tiles(_ p: MealPlan) -> some View {
        let g = p.groceries, prep = p.prep.last { $0.finishedAt == nil } ?? p.prep.last, done = prep.map { s in s.steps.count(where: \.isOver) } ?? 0
        let layout = type >= .accessibility1 ? AnyLayout(VStackLayout(spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.s))
        return layout {
            if let s = prep {
                Button { cooking = .init(id: s.id) } label: {
                    tile("Prep", s.finishedAt != nil ? "\(s.day.date.formatted(.dateTime.weekday(.wide)))'s is done" : done > 0 ? "\(done) of \(s.steps.count) steps" : "\(s.day.date.formatted(.dateTime.weekday(.wide))), \(s.steps.count) steps", s.finishedAt != nil ? 1 : Double(done) / Double(max(s.steps.count, 1)))
                }
                .buttonStyle(.plain).allowsHitTesting(s.finishedAt == nil).accessibilityIdentifier("prep")
            }
            NavigationLink { GroceriesScreen() } label: { tile("Groceries", g.count == 0 ? "Nothing to buy" : g.ticked == g.count ? "All \(g.count) bought" : "\(g.ticked) of \(g.count) bought", g.count == 0 ? 1 : Double(g.ticked) / Double(g.count)) }
                .buttonStyle(.plain).accessibilityIdentifier("groceries")
        }
    }
    private func tile(_ title: String, _ detail: String, _ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).display(19, .bold)
            Text(detail).font(.ui(.footnote)).foregroundStyle(.inkSoft).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: Space.xs)
            StitchRow(progress: progress, width: 3.5)
        }
        .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading).card(Space.l).contentShape(.rect)
    }

    private func recipes(_ p: MealPlan) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if !p.recipes.isEmpty {
                SectionTitle(p.days.count > 1 ? "The recipes" : "The recipe")
                VStack(spacing: 0) {
                    ForEach(Array(p.recipes.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Divider().padding(.leading, Space.l) }
                        NavigationLink { RecipeScreen(planID: p.id, recipeID: r.id) } label: {
                            let name = Text(r.title.label()).font(.ui(.body, .semibold)).multilineTextAlignment(.leading)
                            let days = HStack(spacing: 3) { ForEach(p.meals.filter { $0.recipeID == r.id }.prefix(7)) { MealSwatch(plan: p, meal: $0, size: 18) } }
                            let arrow = Image(systemName: "chevron.right").font(.icon(13, .bold)).foregroundStyle(.inkSoft)
                            Group {
                                if type.isAccessibilitySize { Patched { days } words: { name } end: { arrow }.padding(.vertical, Space.m) }
                                else { HStack(spacing: Space.m) { name; Spacer(minLength: Space.s); days; arrow } }
                            }
                            .padding(.horizontal, Space.l).frame(minHeight: 60).contentShape(.rect)
                        }
                        .buttonStyle(.plain).accessibilityIdentifier("recipe-\(r.id)")
                    }
                }
                .background(Color.surface, in: .corner(.card))
            }
        }
    }
}

struct MealRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    let plan: MealPlan, meal: PlannedMeal
    /// Why they can't have it any more.
    let no: String?
    let change: () -> Void, cook: () -> Void, failed: (String) -> Void
    /// On a day's own page nothing is marked as eaten.
    var marks = true

    var body: some View {
        let layout = type >= .accessibility1 ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.m)) : AnyLayout(HStackLayout(spacing: Space.m))
        layout {
            if let r = plan.recipe(meal.recipeID) { NavigationLink { RecipeScreen(planID: plan.id, recipeID: r.id) } label: { words }.buttonStyle(.plain) }
            else { Button(action: change) { words }.buttonStyle(.plain).disabled(plan.state != .active) }
            if plan.state == .active { action }
        }
        .padding(.horizontal, Space.m).padding(.vertical, Space.m).accessibilityElement(children: .contain)
    }
    private var words: some View {
        Patched {
            MealSwatch(plan: plan, meal: meal)
        } words: {
            VStack(alignment: .leading, spacing: 1) {
                if let l = meal.label { Text(l.label()).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                Text(meal.state == .open ? "Open" : plan.title(meal).label()).display(18, .bold)
                // The tick beside it says it's eaten.
                if let s = meal.state == .eaten ? plan.recipe(meal.recipeID)?.nutrients["protein_g"].map({ "\(Fmt.number($0.rounded())) g protein" }) : plan.standing(meal) { Text(s.tied).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                if let no { LabelNote(no: no).padding(.top, Space.hair) }
            }
            .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(.rect).accessibilityElement(children: .combine)
    }
    @ViewBuilder private var action: some View {
        let cloth = plan.cloth(meal)
        switch meal.state {
        case .eaten: Label("Eaten", systemImage: "checkmark").font(.ui(.subheadline, .semibold))
        case .open: Button("Ideas", action: change).buttonStyle(QuietButton(height: 46)).fixedSize()
        case .planned:
            if no != nil { Button("Swap", action: change).buttonStyle(QuietButton(height: 46)).fixedSize().accessibilityIdentifier("swap-\(meal.id)") }
            else if plan.isTooOld(meal) { Button("Bin it") { do { try app.store.skipMeal(meal.id) } catch { failed(error.localizedDescription) } }.buttonStyle(QuietButton(height: 46)).fixedSize() }
            else if meal.day > .today || !marks { EmptyView() }
            else if meal.recipeID != nil, meal.place == .toCook { Button("Cook", action: cook).buttonStyle(.cloth(cloth, height: 46)).fixedSize().accessibilityIdentifier("cook-\(meal.id)") }
            else { Button("Ate it") { do { try app.store.ate(meal.id); Haptics.success() } catch { failed(error.localizedDescription) } }.buttonStyle(.cloth(cloth, height: 46)).fixedSize().accessibilityIdentifier("ate-\(meal.id)") }
        default: EmptyView()
        }
    }
}

/// Before there's a plan: on Meals, and at the end of Plan.
struct NoMealPlan: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Food, sorted for the week").display(20)
                Text("Your coach plans it, you shop once and cook once.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            HStack(spacing: Space.s) {
                Button("Plan my week") { ask("Can you plan my meals for the week?") }.buttonStyle(SolidButton(height: 50)).accessibilityIdentifier("plan-meals")
                Button("Just one meal") { ask("What should I cook next? Just one meal.") }.buttonStyle(QuietButton(height: 50))
            }
        }
        .card()
    }
    private func ask(_ s: String) { app.sheet = nil; app.tab = .coach; app.coach.send(s) }
}

/// No miss and no guilt: what it was for is still to be eaten.
struct MissedPrep: View {
    @Environment(AppModel.self) private var app
    /// Opened over the whole app, since this card is gone the moment the prep moves to today.
    let prep: PrepSession
    @State private var problem: String?

    var body: some View {
        let n = Set((app.store.mealPlan?.uncooked(prep) ?? []).compactMap(\.recipeID)).count
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text("\(prep.day.date.formatted(.dateTime.weekday(.wide))) got away from you").display(20)
                Text(problem ?? "Cook \(n == 1 ? "one thing" : "\(["two", "three", "four", "five"].indices.contains(n - 2) ? ["two", "three", "four", "five"][n - 2] : "\(n)") things") tonight, or go simpler this week.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            Pair {
                Button("Cook tonight") { do { try app.store.prepTonight(prep.id); app.sheet = nil; app.openPrep = prep.id } catch { problem = error.localizedDescription } }.buttonStyle(SolidButton(height: 50)).accessibilityIdentifier("cook-tonight")
                Button("Go simpler") { app.sheet = nil; app.tab = .coach; app.coach.send("\(prep.title) didn't happen. Can you make the rest of the week simpler?") }.buttonStyle(QuietButton(height: 50))
            }
        }
        .card()
    }
}

struct MealsSheet: View {
    let id: String?
    var body: some View { NavigationStack { MealsScreen(id: id, inSheet: true) } }
}

/// On the Plan tab, under the next seven days.
struct MealsRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type

    /// At the top of Plan, as a card, so it doesn't look like one more day.
    var body: some View {
        if let p = app.store.mealPlan {
            NavigationLink { MealsScreen() } label: {
                row(chevron: true, p.checked(app.store.avoids).summary(in: p) ?? p.meals.first { $0.isWaiting && $0.day >= .today }.map { "Next: \(p.title($0).label().lowercasedFirst)" } ?? "Nothing planned after today") {
                    WeekCloth(plan: p, seam: 1.2, wobble: 1.5)
                } end: { EmptyView() }
                .contentShape(.rect).accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain).accessibilityIdentifier("meals")
        } else if let p = app.store.suggestedMeals, p.single != true, p.unfinished != true, p.meals.contains(where: { $0.day >= .today }) {
            // It only asks for a yes, and asking for another one would throw it away.
            row("A week to say yes to") { WeekCloth(plan: p, seam: 1.2, wobble: 1.5) } end: {
                Button("Look") { app.sheet = .meals(p.id) }.buttonStyle(SolidButton(height: 44)).fixedSize().accessibilityIdentifier("look-meals")
            }
        } else {
            row("No plan yet") {
                // Seven days with nothing sewn on yet.
                VStack(spacing: 1.5) { ForEach([0..<2, 2..<5, 5..<7], id: \.self) { row in HStack(spacing: 1.5) { ForEach(row, id: \.self) { i in Rectangle().fill(Cloth.allCases[i % Cloth.allCases.count].open) } } } }.accessibilityHidden(true)
            } end: {
                Button("Plan them") { app.tab = .coach; app.coach.send("Can you plan my meals for the week?") }.buttonStyle(SolidButton(height: 44)).fixedSize().accessibilityIdentifier("plan-meals")
            }
        }
    }

    private func row(chevron: Bool = false, _ line: String, @ViewBuilder cloth: () -> some View, @ViewBuilder end: () -> some View) -> some View {
        // At the largest sizes the words need the whole width.
        let big = type >= .accessibility1
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.m)) : AnyLayout(HStackLayout(spacing: Space.m))
        return layout {
            HStack {
                cloth().frame(width: 74, height: 72).clipShape(.rect(cornerRadius: 4))
                if big, chevron { Spacer(); arrow }
            }
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text("Meals").display(20)
                    Text(line).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if !big { end(); if chevron { arrow } }
            }
            if big { end() }
        }
        .padding(Space.m).background(Color.surface, in: .corner(.card))
    }
    private var arrow: some View { Image(systemName: "chevron.right").font(.icon(14, .bold)).foregroundStyle(.inkSoft) }
}

extension Binding where Value == String? {
    var identified: Binding<MealsScreen.Cooking?> { .init(get: { wrappedValue.map { .init(id: $0) } }, set: { wrappedValue = $0?.id }) }
}

extension String { var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() } }

// MARK: - One recipe

struct RecipeScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.dismiss) private var dismiss
    let planID: String, recipeID: String
    @State private var problem: String?
    @State private var said: String?
    @State private var changing: PlannedMeal?
    @State private var cooking: MealsScreen.Cooking?

    var body: some View {
        if let p = app.store.mealPlans.first(where: { $0.id == planID }), let r = p.recipe(recipeID) { content(p, r) } else { Color.canvas.onAppear { dismiss() } }
    }

    private func content(_ p: MealPlan, _ r: Recipe) -> some View {
        let mine = p.meals.filter { $0.recipeID == r.id }, n = max(p.cooking(r), 1), check = MealPlan.checking(r, app.store.avoids), no = FoodCheck.warning(check.hits), cooked = mine.contains { $0.isWaiting && $0.place != .toCook && !p.isTooOld($0) }, ready = mine.first { $0.isWaiting && $0.place == .fridge && !p.isTooOld($0) && $0.day <= .today }
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        BackButton()
                        Spacer()
                        if p.state == .active, let next = mine.first(where: { $0.isWaiting && $0.day >= .today }) { Button("Swap it") { changing = next }.buttonStyle(.plain).display(17, .bold).frame(minHeight: 44) }
                    }
                    Text(r.title.label()).display(32).accessibilityAddTraits(.isHeader)
                    WholeName(r.title)
                    Text([r.minutes.map { "\($0) min." }, about(r)].compactMap { $0 }.joined(separator: " ")).foregroundStyle(.inkSoft).padding(.top, Space.xs)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        if let no { LabelNote(no: no).accessibilityIdentifier("recipe-refused") }
                        if let c = FoodCheck.count(check.labels) { LabelNote(c).accessibilityIdentifier("recipe-labels") }
                        if let o = check.onlyWordNote { LabelNote(o) }
                    }
                    .padding(.top, Space.s)
                }
                .padding(.horizontal, Space.page)
                if !mine.isEmpty { strip(p, mine) }
                VStack(alignment: .leading, spacing: Space.m) {
                    HStack {
                        Text("For \(n) portion\(n == 1 ? "" : "s")").display(22)
                        Spacer()
                        ForEach([(-1, "minus", "Fewer portions"), (1, "plus", "More portions")], id: \.0) { by, icon, name in
                            Button { portions(p, r, n + by) } label: { Image(systemName: icon).font(.icon(16, .bold)).frame(width: 48, height: 46).background(Color.raised, in: .corner(.button)) }
                                .buttonStyle(.plain).disabled(p.state != .active || (by < 0 && n <= max(p.planned(r.id), 1))).opacity(p.state != .active || (by < 0 && n <= max(p.planned(r.id), 1)) ? 0.4 : 1).accessibilityLabel(name)
                        }
                    }
                    if let said { Text(said).font(.ui(.subheadline, .medium)) }
                    VStack(spacing: 0) {
                        ForEach(Array(r.ingredients.enumerated()), id: \.offset) { i, g in
                            if i > 0 { Divider().padding(.leading, Space.l) }
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(g.name.capitalizedFirst)
                                    if let l = check.label(g.name) { LabelNote(l.note) }
                                }
                                Spacer(minLength: Space.m)
                                Text((Amounts(g.amount, g.unit) * (Double(n) / Double(max(r.portions, 1)))).kitchen?.tied ?? "").font(.ui(.body, .semibold)).multilineTextAlignment(.trailing)
                            }
                            .padding(.horizontal, Space.l).padding(.vertical, Space.s).frame(minHeight: 48).accessibilityElement(children: .combine)
                        }
                    }
                    .background(Color.surface, in: .corner(.card))
                }
                .padding(.horizontal, Space.page)
                VStack(alignment: .leading, spacing: Space.m) {
                    Text("How").display(22).accessibilityAddTraits(.isHeader)
                    ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: Space.m) { Text("\(i + 1)").display(20).frame(width: 24, alignment: .leading)
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(s)
                                // Something only the step mentions has no row of its own above.
                                ForEach(check.labels.filter { l in !r.ingredients.contains { Groceries.key($0.name) == l.id } && Groceries.key(s).contains(l.id) }) { LabelNote("\($0.note), \($0.food.lowercased())") }
                            }
                        }.accessibilityElement(children: .combine)
                    }
                    if let u = r.source.flatMap(URL.init(string:)) { Link("From \(u.host() ?? "the web")", destination: u).font(.ui(.subheadline, .semibold)).frame(minHeight: 44) }
                    if ready != nil, no == nil, p.state == .active, type.isAccessibilitySize { Button("Cook again") { cook(r) }.buttonStyle(.quiet) }
                    Text("Nutrition is an estimate.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
                }
                .padding(.horizontal, Space.page)
            }
            .padding(.top, Space.s).padding(.bottom, Space.xl)
        }
        .onCanvas().clearTop().toolbarVisibility(.hidden, for: .navigationBar)
        .fades(p.state == .active).safeAreaInset(edge: .bottom, spacing: 0) {
            if p.state == .active {
                VStack(spacing: Space.s) {
                    if let problem { Text(problem).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                    Pair {
                        if no != nil {
                            if let next = mine.first(where: { $0.isWaiting && $0.day >= .today }) { Button("Have something else") { changing = next }.buttonStyle(.quiet).accessibilityIdentifier("recipe-swap") }
                        } else if let m = ready {
                            if !type.isAccessibilitySize { Button("Cook again") { cook(r) }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.36 } }
                            Button("Ate \(m.day == .today ? "today" : m.day.date.formatted(.dateTime.weekday(.wide)))'s") { do { try app.store.ate(m.id); Haptics.success() } catch { problem = error.localizedDescription } }.buttonStyle(SolidButton(cloth: p.cloth(m), most: 34))
                        } else if cooked { Button("Cook again") { cook(r) }.buttonStyle(.quiet).accessibilityIdentifier("cook-this")
                        } else { Button("Cook this") { cook(r) }.buttonStyle(.cloth(r.cloth ?? .teal)).accessibilityIdentifier("cook-this") }
                    }
                }
                .padding(.horizontal, Space.page).padding(.vertical, Space.s).pinned()
            }
        }
        .sheet(item: $changing) { m in MealSwap(planID: planID, mealID: m.id).environment(app) }
        .fullScreenCover(item: $cooking) { PrepScreen(prepID: $0.id).environment(app) }
        .onAppear { app.onRecipe = true }.onDisappear { app.onRecipe = false }
    }

    private func about(_ r: Recipe) -> String? {
        let parts = [r.nutrients["protein_g"].map { "\(Fmt.number($0.rounded())) g protein" }, r.nutrients["kcal"].map { "\(Fmt.number($0.rounded())) kcal" }].compactMap { $0 }
        return parts.isEmpty ? nil : "About \(parts.joined(separator: " and ")) each".tied
    }
    private func cook(_ r: Recipe) { do { cooking = .init(id: try app.store.cookThis(r.id)) } catch { problem = error.localizedDescription } }

    private func portions(_ p: MealPlan, _ r: Recipe, _ n: Int) {
        let before = p.groceries
        do {
            let after = try app.store.changeMeals(p.id) { $0.recipes[$0.recipes.firstIndex { $0.id == r.id }!].cook = n }.groceries
            Haptics.tick()
            let changed = after.items.filter { i in i.recipes.contains(r.id) && before.items.first { $0.id == i.id }?.amount != i.amount }
            said = changed.isEmpty ? nil : "Now on your list: \(changed.prefix(3).compactMap { i in i.amount.map { "\(i.name.lowercased()) (\($0))" } }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))\(changed.count > 3 ? " and more" : "")."
        } catch { problem = error.localizedDescription }
    }

    /// The cloth, cut into its portions.
    private func strip(_ p: MealPlan, _ meals: [PlannedMeal]) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    Canvas { c, s in
                        for (i, m) in meals.enumerated() { c.sewMeal(piece(i, meals.count, s), p.cloth(m), m.sewn, seam: 2.4) }
                    }
                    HStack(spacing: 0) {
                        ForEach(meals) { m in
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Spacer()
                                if m.state == .eaten { Image(systemName: "checkmark") } else if m.isFrozen, m.isWaiting { Image(systemName: "snowflake") }
                                Text(m.day.date.formatted(.dateTime.weekday(.abbreviated))).display(16, .bold).lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .font(.icon(15, .bold)).foregroundStyle(m.state == .eaten ? p.cloth(m).ink : .ink).padding(.leading, 12).padding(.bottom, 14).frame(width: g.size.width / CGFloat(meals.count), alignment: .leading)
                            .accessibilityElement(children: .ignore).accessibilityLabel(p.spoken(m))
                        }
                    }
                }
            }
            .frame(height: 150).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            let frozen = meals.filter { $0.isFrozen && $0.isWaiting }
            if let r = p.recipe(meals.first?.recipeID) {
                Text("Keeps \(r.fridgeDays) day\(r.fridgeDays == 1 ? "" : "s").\(frozen.isEmpty ? "" : " \(frozen.map { $0.day.date.formatted(.dateTime.weekday(.wide)) }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))'s \(frozen[0].cookedOn == nil ? "goes" : "is") in the freezer.")").font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.horizontal, Space.page)
            }
        }
    }
    private func piece(_ i: Int, _ n: Int, _ s: CGSize) -> PieceOutline {
        let w = s.width / CGFloat(n)
        func x(_ c: Int, _ row: String) -> CGFloat { var r = SeededRandom("\(recipeID)-\(c)-\(row)"); return CGFloat(c) * w + (c == 0 || c == n ? 0 : CGFloat(r.jitter(5))) }
        return PieceOutline(points: [.init(x: x(i, "a"), y: 0), .init(x: x(i + 1, "a"), y: 0), .init(x: x(i + 1, "b"), y: s.height), .init(x: x(i, "b"), y: s.height)])
    }
}

// MARK: - Something else instead

struct MealSwap: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let planID: String, mealID: String
    @State private var problem: String?
    @State private var fancy = ""

    var body: some View {
        if let p = app.store.mealPlans.first(where: { $0.id == planID }), let m = p.meals.first(where: { $0.id == mealID }) { content(p, m) } else { Color.canvas.onAppear { dismiss() } }
    }

    private func name(_ m: PlannedMeal) -> String { m.day.date.formatted(.dateTime.weekday(.wide)) + (m.label.map { " \($0.lowercased())" } ?? "") }

    private func content(_ p: MealPlan, _ m: PlannedMeal) -> some View {
        let ideas = p.ideas(for: m, others: app.store.mealPlans.filter { $0.id != p.id }.flatMap(\.recipes), avoiding: app.store.avoids)
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                ScreenTitle(title: name(m)) { CloseButton() }
                if m.state != .open {
                    Patched {
                        MealSwatch(plan: p, meal: m)
                    } words: {
                        VStack(alignment: .leading, spacing: Space.hair) {
                            Text(p.title(m).label()).display(20)
                            Text(p.standing(m) + (m.place == .fridge && !p.isTooOld(m) ? p.lastDay(m).map { ", eat by \($0.date.formatted(.dateTime.weekday(.wide)))" } ?? "" : "")).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).card(Space.m).accessibilityElement(children: .combine)
                }
                if !ideas.isEmpty {
                    SectionTitle("Have this instead").padding(.top, Space.s)
                    VStack(spacing: 0) {
                        ForEach(Array(ideas.enumerated()), id: \.element.recipe.id) { i, idea in
                            if i > 0 { Divider().padding(.leading, Space.l) }
                            Button { swap(p, m, idea.recipe) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: Space.hair) {
                                        Text(idea.recipe.title.label()).display(20)
                                        Text(idea.recipe.facts).foregroundStyle(.inkSoft)
                                        Text(idea.need).font(.ui(.subheadline, .semibold))
                                        if let c = FoodCheck.count(MealPlan.checking(idea.recipe, app.store.avoids).labels) { LabelNote(c) }
                                    }
                                    .multilineTextAlignment(.leading)
                                    Spacer(minLength: Space.s)
                                    Image(systemName: "chevron.right").font(.icon(14, .bold)).foregroundStyle(.inkSoft)
                                }
                                .padding(Space.l).contentShape(.rect)
                            }
                            .buttonStyle(.plain).accessibilityIdentifier("idea-\(idea.recipe.id)")
                        }
                    }
                    .background(Color.surface, in: .corner(.card))
                }
                if let o = p.checked(app.store.avoids).onlyWordNote, !ideas.isEmpty { LabelNote(o) }
                if let left = p.leftover(m) { Text(left).foregroundStyle(.inkSoft) }
                if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
                if m.state != .open {
                    Pair {
                        SolidMenu {
                            ForEach((0..<7).map(Day.today.adding).filter { $0 != m.day }, id: \.self) { d in Button(d.date.formatted(.dateTime.weekday(.wide))) { attempt { try app.store.moveMeal(m.id, to: d) } } }
                        } label: { Text("Move it").display(18, .bold).lineLimit(1).minimumScaleFactor(0.35).padding(.horizontal, Space.m).frame(maxWidth: .infinity, minHeight: 60).background(Color.raised, in: .corner(.button)) }
                        Button("Leave it open") { attempt { try app.store.leaveOpen(m.id) } }.buttonStyle(.quiet)
                    }
                }
            }
            .padding(Space.page)
        }
        .onCanvas()
        .fades().safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 0) {
                TextField("Or say what you fancy", text: $fancy).padding(.leading, Space.l).frame(minHeight: 52).onSubmit(say)
                Button(action: say) { Image(systemName: "arrow.up").font(.icon(17, .bold)).foregroundStyle(.canvas).frame(width: 44, height: 44).background(Color.ink, in: .circle) }.buttonStyle(.plain).padding(Space.xs).accessibilityLabel("Send").disabled(fancy.isEmpty).opacity(fancy.isEmpty ? 0.35 : 1)
            }
            .background(Color.surface, in: .capsule).padding(.horizontal, Space.l).padding(.vertical, Space.s).pinned()
        }
    }

    private func say() {
        guard !fancy.isEmpty, let p = app.store.mealPlans.first(where: { $0.id == planID }), let m = p.meals.first(where: { $0.id == mealID }) else { return }
        dismiss(); app.sheet = nil; app.showSession = false; app.tab = .coach
        app.coach.send("For \(name(m)) I fancy \(fancy)")
    }
    private func swap(_ p: MealPlan, _ m: PlannedMeal, _ r: Recipe) {
        let left = p.leftover(m)
        attempt { try app.store.swapMeal(m.id, for: r) }
        if let left, problem == nil { app.coach.notify("They swapped \(p.title(m)) on \(m.day.key) for \(r.title). \(left) Find a place for that portion if it makes sense, otherwise reply [quiet].") }
    }
    private func attempt(_ run: () throws -> Void) { do { problem = nil; try run(); Haptics.success(); dismiss() } catch { problem = error.localizedDescription } }
}

extension MealPlan {
    /// At most three. What's already cooked or bought comes first.
    func ideas(for m: PlannedMeal, others: [Recipe], avoiding avoid: [Avoid]) -> [(recipe: Recipe, need: String)] {
        var seen = Set([m.recipeID].compactMap { $0 }), out: [(Recipe, String, Int)] = []
        for r in recipes + others where seen.insert(r.id).inserted && r.problems.isEmpty && Self.checking(r, avoid).hits.isEmpty {
            var p = self
            if p.recipe(r.id) == nil { p.recipes.append(r) }
            p.meals.append(.init(day: m.day, recipeID: r.id))
            let had = Set(groceries.items.filter { $0.ticked }.map(\.id)), buy = p.groceries.items.filter { $0.recipes.contains(r.id) && !had.contains($0.id) && !$0.ticked }.map { $0.name.lowercased() }
            out.append((r, buy.isEmpty ? "Nothing to buy" : "Buy \(buy.prefix(3).joined(separator: ", "))\(buy.count > 3 ? " and \(buy.count - 3) more" : "")", buy.count))
        }
        return out.sorted { $0.2 < $1.2 }.prefix(3).map { ($0.0, $0.1) }
    }
    /// What happens to a portion that's already cooked.
    func leftover(_ m: PlannedMeal) -> String? {
        guard m.isWaiting, m.cookedOn != nil, !isTooOld(m) else { return nil }
        if m.isFrozen { return "\(title(m)): stays in the freezer." }
        return lastDay(m).map { "\(title(m)): good in the fridge until \($0.date.formatted(.dateTime.weekday(.wide)))." }
    }
}

// MARK: - Today

/// The next meal that hasn't been dealt with. Its colour is the food promise's, because colour on Today means a promise.
struct TodayMeal: View {
    @Environment(AppModel.self) private var app
    @State private var just: (id: String, text: String)?
    @State private var changing: PlannedMeal?
    @State private var problem: String?

    private var cloth: Cloth? { app.store.commitments.first { $0.kind == "nutrition" && $0.isActive(on: .today) }?.cloth }

    var body: some View {
        Group {
            if let just {
                HStack {
                    Text(just.text).font(.ui(.body, .medium))
                    Spacer()
                    Button("Undo") { try? app.store.undoMeal(just.id); self.just = nil; Haptics.soft() }.buttonStyle(.plain).display(17, .bold).frame(minWidth: 44, minHeight: 44)
                }
                .card()
                .task(id: just.id) { try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { self.just = nil } }
            } else if let p = app.store.mealPlan {
                if let s = app.store.missedPrep { MissedPrep(prep: s) }
                if let m = p.thawTonight(), p.checked(app.store.avoids).meal(m).isEmpty { thaw(p, m) }
                // Nothing to eat yet from a prep that never happened.
                if let m = app.store.nextMeal, app.store.missedPrep.map({ p.uncooked($0).contains { $0.id == m.id } }) != true { card(p, m) }
            }
        }
        .animation(.standard, value: just?.id)
        .sheet(item: $changing) { m in if let p = app.store.mealPlan { MealSwap(planID: p.id, mealID: m.id).environment(app) } }
    }

    private func card(_ p: MealPlan, _ m: PlannedMeal) -> some View {
        let old = p.isTooOld(m), r = p.recipe(m.recipeID), no = FoodCheck.warning(p.checked(app.store.avoids).meal(m))
        return VStack(alignment: .leading, spacing: Space.m) {
            Button { app.sheet = .meals(nil) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text([m.label?.label(), m.label == nil ? p.standing(m) : p.standing(m).lowercasedFirst].compactMap { $0 }.joined(separator: ", ").tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        Text(p.title(m).label()).display(23)
                        if !old, let g = r?.nutrients["protein_g"] { Text("About \(Fmt.number(g.rounded())) g protein".tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.icon(15, .bold)).foregroundStyle(.inkSoft)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityHint("Opens your meals")
            if let no { LabelNote(no: no).accessibilityIdentifier("today-refused") }
            if let problem { Text(problem).font(.ui(.footnote)).foregroundStyle(.inkSoft) }
            Pair {
                if no != nil { Button("Swap it") { changing = m }.buttonStyle(SolidButton(height: 54)).accessibilityIdentifier("today-swap") }
                else if old { Button("Binned it") { do { try app.store.skipMeal(m.id) } catch { problem = error.localizedDescription } }.buttonStyle(SolidButton(height: 54)) }
                else { Button("Ate it") { ate(p, m) }.buttonStyle(SolidButton(cloth: cloth, height: 54)).accessibilityIdentifier("ate-it") }
                Button("Something else") { app.replacing = m.id; app.sheet = .food }.buttonStyle(QuietButton(height: 54)).accessibilityIdentifier("ate-something-else")
            }
        }
        .card().accessibilityElement(children: .contain).accessibilityIdentifier("today-meal")
    }

    private func thaw(_ p: MealPlan, _ m: PlannedMeal) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.hair) { Text("\(p.title(m).label()) is still frozen").display(20); Text("It's for tomorrow. Move it to the fridge tonight.").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            Pair {
                Button("Moved it") { do { try app.store.thaw(m.id); Haptics.success() } catch { problem = error.localizedDescription } }.buttonStyle(SolidButton(height: 50))
                Button("Swap it") { changing = m }.buttonStyle(QuietButton(height: 50))
            }
        }
        .card()
    }

    private func ate(_ p: MealPlan, _ m: PlannedMeal) {
        do {
            let f = try app.store.ate(m.id)
            Haptics.success()
            just = (m.id, "\(f.title) logged\(f.nutrients["protein_g"].map { ", \(Fmt.number($0.rounded())) g protein" } ?? "")".tied)
        } catch { problem = error.localizedDescription }
    }
}

extension MealPlan {
    /// So a test of the evening doesn't wait for one.
    #if DEBUG
    static let evening = UserDefaults.standard.bool(forKey: "evening")
    #else
    static let evening = false
    #endif
    /// From five in the afternoon: something for tomorrow that's still in the freezer.
    func thawTonight(_ now: Date = .now) -> PlannedMeal? {
        guard Self.evening || Day.calendar.component(.hour, from: now) >= 17 else { return nil }
        let next = Day(containing: now).adding(1)
        return meals.first { $0.day == next && $0.isWaiting && $0.place == .freezer }
    }
}
