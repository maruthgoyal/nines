import SwiftUI

struct TodayView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var today = Day.today

    var body: some View {
        // The screen turns over by itself, but only when the day does: a redraw every minute rebuilt an open menu and lost the tap on it.
        content(today)
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in turn() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in turn() }
            .onChange(of: phase) { turn() }
            .onChange(of: app.tab, initial: true) { if app.tab == .today, app.store.profile.toured == false { app.startTour() } }
            // Neither of those comes at 3 AM, when the day here turns over.
            .task(id: today) {
                while !Task.isCancelled, today == .today { try? await Task.sleep(for: .seconds(max(1, today.end.timeIntervalSinceNow))) }
                turn()
            }
    }

    private func turn() { if today != .today { today = .today } }

    private func content(_ today: Day) -> some View {
        let due = app.store.pieces(on: today)
        return ScrollView {
            VStack(alignment: .leading, spacing: due.isEmpty ? 20 : Space.xl) {
              VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.s) {
                    if app.store.isDemo { DemoTag().padding(.horizontal, Space.page) }
                    header(today).padding(.horizontal, Space.page)
                    if due.isEmpty { Rest(today: today).padding(.top, 2) } else { DayBlockView(day: today) }
                }
                CookedButton(day: today).padding(.horizontal, Space.page)
                if app.store.profile.toured == nil, !due.isEmpty, app.store.activeSession == nil { TourCard().padding(.horizontal, Space.page) }
                LatestTexts(day: today)
              }
                TodayMeal().padding(.horizontal, Space.page)
                if app.store.plan?.nutrition != nil || app.store.mealPlan != nil || !app.store.foods(on: today).isEmpty { FoodCard(day: today).padding(.horizontal, Space.page) }
                Yesterday(day: today.adding(-1))
            }
            .padding(.top, Space.xs).padding(.bottom, Space.xl)
        }
        .onCanvas().underBar()
    }

    private func header(_ today: Day) -> some View {
        ScreenTitle(title: today.date.formatted(.dateTime.weekday(.wide))) {
            if let r = app.store.engine().reliability().rate {
                Button { app.tab = .progress } label: { NinesText(rate: r, size: 30) }.buttonStyle(.plain).accessibilityHint("Your reliability. Opens the quilt")
            }
        }
    }

    /// Asleep under everything they've kept. Its words stand in for the day line.
    private struct Rest: View {
        @Environment(AppModel.self) private var app
        @Environment(\.dynamicTypeSize) private var type
        let today: Day

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Sleeper(days: app.store.restCloths(today: today), isShown: app.tab == .today && !app.showSession && app.sheet == nil && app.openPrep == nil, low: type.isAccessibilitySize)
                VStack(alignment: .leading, spacing: Space.xs) {
                    // As big as fits above the bar with the drawing, on the smallest phone too.
                    Text("Nothing due today").display(26, .bold, most: 40)
                    Text(app.store.restLine(today: today)).font(.ui(.callout)).foregroundStyle(.inkSoft)
                }
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, Space.page)
                .accessibilityElement(children: .combine).accessibilityIdentifier("rest-day")
            }
        }
    }
}

/// The last thing your coach said today, beside its mark. Until there is one, a plain line about the day.
private struct LatestTexts: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        let said = app.store.latestTexts(on: day)
        if !said.isEmpty {
            Button { app.tab = .coach } label: { CoachTexts(texts: said.map(\.text)) }
                .buttonStyle(.plain).padding(.horizontal, Space.l).accessibilityHint("Opens the chat").accessibilityIdentifier("coach-texts")
        } else if let line = app.store.dayLine(on: day) {
            Text(line).font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.horizontal, Space.page).accessibilityIdentifier("day-line")
        }
    }
}

/// A run of texts from the coach.
struct CoachTexts: View {
    let texts: [String]
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        // Beside large words the mark would leave room for one or two a line.
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: Space.s))
        layout {
            CoachMark()
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(texts.enumerated()), id: \.offset) { _, t in
                    Text(t).font(.ui(.body)).foregroundStyle(.ink).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(Color.surface, in: .corner(.bubble))
                }
            }
            if !type.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

/// Yesterday, only while it has gaps. Two taps from being the truth.
private struct Yesterday: View {
    @Environment(AppModel.self) private var app
    let day: Day
    @State private var filling = false

    var body: some View {
        let gaps = app.store.pieces(on: day).count { $0.outcome == .unlogged }
        if gaps > 0 || filling {
            VStack(alignment: .leading, spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.hair) {
                    SectionTitle("Yesterday")
                    Text(gaps == 0 ? "All filled in." : gaps == 1 ? "One gap. Tap it and say how it went." : "\(gaps) gaps. Tap one and say how it went.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                }
                .padding(.horizontal, Space.page)
                DayBlockView(day: day, height: 300, past: true)
                CookedButton(day: day).padding(.horizontal, Space.page)
            }
            // Stays put while you're filling it in, even after the last gap closes.
            .onAppear { filling = true }
        }
    }
}

private struct FoodCard: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        let foods = app.store.foods(on: day), totals = app.store.nutrients(on: day)
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("Food")
                if let id = app.store.mealPlan?.id {
                    Button { app.sheet = .meals(id) } label: { HStack(alignment: .firstTextBaseline, spacing: Space.xs) { Text("Meals"); Image(systemName: "chevron.right").font(.icon(12, .bold)) }.font(.ui(.subheadline, .semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
                        .buttonStyle(.plain).accessibilityLabel("Meals").accessibilityHint("Opens the whole week").accessibilityIdentifier("today-meals")
                }
            }
            VStack(alignment: .leading, spacing: Space.l) {
                if let targets = app.store.plan?.nutrition?.targets, !targets.isEmpty, !foods.isEmpty {
                    ForEach(targets.prefix(4)) { t in TargetBar(target: t, value: totals[t.key] ?? 0, parts: foods.map { $0.nutrients[t.key] ?? 0 }, cloth: app.store.commitments.first { $0.check?.metric == t.key && $0.isActive(on: day) }?.cloth) }
                }
                ForEach(foods) { f in FoodRow(food: f) }
                Button { app.sheet = .food } label: { Label("Add food", systemImage: "camera.fill") }.buttonStyle(.quiet)
            }
            .card()
        }
    }
}

private struct FoodRow: View {
    @Environment(AppModel.self) private var app
    let food: FoodEntry
    var body: some View {
        HStack(spacing: Space.m) {
            if let a = food.attachmentID { AttachmentThumb(attachment: Attachment(id: a, kind: .image, name: food.title, mime: "image/jpeg"), size: 44) }
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(food.title.label()).font(.ui(.subheadline, .medium))
                Text([food.nutrients["kcal"].map { "\(food.estimated ? "about " : "")\(Fmt.number($0.rounded())) kcal" }, food.nutrients["protein_g"].map { "\(Fmt.number($0.rounded())) g protein" }].compactMap { $0 }.joined(separator: ", ").tied)
                    .font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Spacer()
            SolidMenu {
                Button("Ask coach to fix it", systemImage: "bubble.left") { app.ask("About the \(food.title) I logged: ") }
                Button("Remove", systemImage: "trash", role: .destructive) { app.store.deleteFood(food.id) }
            } label: { Image(systemName: "ellipsis").frame(width: 44, height: 36).foregroundStyle(.inkFaint) }
                .accessibilityLabel("More")
        }
    }
}

/// A strip of cloth that grows by a piece with everything you eat.
struct TargetBar: View {
    let target: NutritionPlan.Target, value: Double
    var parts: [Double] = []
    /// Only when a promise tracks this number. Otherwise it's just a number.
    var cloth: Cloth?

    @Environment(\.dynamicTypeSize) private var type
    private var goal: Double { max(target.min ?? target.max ?? 1, 1) }
    private var range: String {
        switch (target.min, target.max) {
        case (let a?, let b?): "\(Fmt.number(a)) to \(Fmt.number(b))"
        case (let a?, nil): Fmt.number(a)
        case (nil, let b?): "\(Fmt.number(b)) at most"
        default: ""
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.hair)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                Text(target.label.label(Limit.name)).display(17, .bold)
                if !type.isAccessibilitySize { Spacer() }
                Text("\(Fmt.number(value.rounded())) of \(range)\(target.unit.count <= Limit.value ? " \(target.unit)" : "")".tied).font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            GeometryReader { g in
                Color.raised
                HStack(spacing: 2) {
                    let used = parts.filter { $0 > 0 }, total = max(used.reduce(0, +), 0.001), width = g.size.width * min(1, value / goal)
                    ForEach(Array(used.enumerated()), id: \.offset) { _, p in
                        let w = max(0, width * p / total - 2)
                        Group { if let cloth { ClothPiece(outline: .init(CGRect(x: 0, y: 0, width: 1, height: 1), in: CGSize(width: w, height: g.size.height)), cloth: cloth, sewn: .kept, seam: 0) } else { Color.inkSoft.opacity(0.55) } }.frame(width: w)
                    }
                }
            }
            .frame(height: cloth == nil ? 12 : 36).clipped()
        }
        .accessibilityElement(children: .combine)
    }
}

/// One tap closes the rest of the day. It shows the block as it will look afterwards and says how many it covers.
/// Under a day that's over it fills the gaps instead.
private struct CookedButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let day: Day
    /// What this button filled in on a day that's over. Today remembers it in the store.
    @State private var filled: [String] = []

    private var past: Bool { day < .today }

    var body: some View {
        let open = app.store.missable(on: day), done = past ? filled.filter { app.store.entry($0, on: day)?.source == "honest" } : app.store.cooked(on: day)
        if !done.isEmpty {
            let missed = app.store.pieces(on: day).count { done.contains($0.id) && $0.outcome == .honestMiss }
            CookedRow(missed: missed) { app.uncook(done, on: day) }
        } else if open.count > 1 {
            Button { filled = app.cook(day, gently: reduceMotion) } label: { CookedLabel(pieces: app.store.pieces(on: day), day: day, open: Set(open.map(\.id)), running: app.store.pieces(on: day).contains { app.store.isRunning($0.commitment) && $0.outcome == .pending }) }
                .buttonStyle(AdmitRow()).accessibilityIdentifier("cooked")
        }
    }
}

/// Takes the button's place once it's been tapped.
struct CookedRow: View {
    let missed: Int, undo: () -> Void
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(missed == 0 ? "Not today, then" : "\(missed) logged as missed").display(18, .bold)
                Text("Tap a piece to take it back").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            Spacer()
            Button("Undo", action: undo).buttonStyle(.plain).display(17, .bold).frame(minWidth: 60, minHeight: 60, alignment: .trailing).contentShape(.rect).accessibilityIdentifier("uncook")
        }
    }
}

/// What's inside the button: today's block with every open piece in plain cloth, and how many that is.
struct CookedLabel: View {
    let pieces: [DayPiece], day: Day, open: Set<String>
    var running = false

    static func count(_ n: Int, running: Bool = false, past: Bool = false) -> String {
        past ? "Fill all \(n) gaps" : running ? "Miss the other \(n)" : n == 1 ? "Miss the last one" : n == 2 ? "Miss the last 2" : "Miss all \(n) left"
    }

    var body: some View {
        let past = day < .today
        HStack(spacing: Space.m) {
            SmallDay(pieces: pieces.map { open.contains($0.id) ? DayPiece(commitment: $0.commitment, outcome: .honestMiss) : $0 }, day: day)
                .frame(width: 38, height: 38).overlay { Rectangle().stroke(Color.inkSoft, lineWidth: 1) }
            VStack(alignment: .leading, spacing: 1) {
                Text(past ? "Missed them all" : running ? "Rest is cooked" : HonestDay.label).display(18, .bold)
                Text(Self.count(open.count, running: running, past: past)).font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.ink).padding(.horizontal, Space.m).frame(minHeight: 62).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// The same dashes as every other way of owning up.
private struct AdmitRow: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay { RoundedRectangle(cornerRadius: Corner.button.rawValue).inset(by: 1).stroke(Color.inkSoft, style: Stroke.admit) }
            .scaleEffect(configuration.isPressed ? 0.98 : 1).animation(.quick, value: configuration.isPressed)
    }
}
