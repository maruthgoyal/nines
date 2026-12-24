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
            VStack(alignment: .leading, spacing: Space.xl) {
              VStack(alignment: .leading, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.s) {
                    if app.store.isDemo { DemoTag().padding(.horizontal, Space.page) }
                    header(today).padding(.horizontal, Space.page)
                    if due.isEmpty { Rest().padding(.horizontal, Space.page) } else { DayBlockView(day: today) }
                }
                LatestTexts(day: today)
                HonestButton(day: today).padding(.horizontal, Space.page)
              }
                if app.store.plan?.nutrition != nil || !app.store.foods(on: today).isEmpty { FoodCard(day: today).padding(.horizontal, Space.page) }
                Yesterday(day: today.adding(-1))
            }
            .padding(.top, Space.xs).padding(.bottom, Space.xl)
        }
        .onCanvas()
    }

    private func header(_ today: Day) -> some View {
        ScreenTitle(title: today.date.formatted(.dateTime.weekday(.wide))) {
            if let r = app.store.engine().reliability().rate {
                Button { app.tab = .progress } label: { NinesText(rate: r, size: 30) }.buttonStyle(.plain).accessibilityHint("Your reliability. Opens the quilt")
            }
        }
    }

    private struct Rest: View {
        var body: some View {
            Text("Nothing due today. Rest is part of it.").font(.ui(.body)).foregroundStyle(.inkSoft)
                .frame(maxWidth: .infinity, minHeight: 120).background { Rectangle().fill(Color.restCloth.opacity(0.5)) }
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
    var body: some View {
        HStack(alignment: .bottom, spacing: Space.s) {
            CoachMark()
            VStack(alignment: .leading, spacing: Space.xs) {
                ForEach(Array(texts.enumerated()), id: \.offset) { _, t in
                    Text(t).font(.ui(.body)).foregroundStyle(.ink).multilineTextAlignment(.leading)
                        .padding(.horizontal, 14).padding(.vertical, 9).background(Color.surface, in: .corner(.bubble))
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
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
            SectionTitle("Food")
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
                Text(food.title).font(.ui(.subheadline, .medium))
                Text([food.nutrients["kcal"].map { "\(food.estimated ? "about " : "")\(Fmt.number($0.rounded())) kcal" }, food.nutrients["protein_g"].map { "\(Fmt.number($0.rounded())) g protein" }].compactMap { $0 }.joined(separator: ", "))
                    .font(.ui(.footnote)).foregroundStyle(.inkSoft).monospacedDigit()
            }
            Spacer()
            Menu("More", systemImage: "ellipsis") {
                Button("Ask coach to fix it") { app.ask("About the \(food.title) I logged: ") }
                Button("Remove", role: .destructive) { app.store.deleteFood(food.id) }
            }
            .labelStyle(.iconOnly).frame(width: 44, height: 36).foregroundStyle(.inkFaint)
        }
    }
}

/// A strip of cloth that grows by a piece with everything you eat.
struct TargetBar: View {
    let target: NutritionPlan.Target, value: Double
    var parts: [Double] = []
    /// Only when a promise tracks this number. Otherwise it's just a number.
    var cloth: Cloth?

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
            HStack(alignment: .firstTextBaseline) {
                Text(target.label).display(17, .bold)
                Spacer()
                Text("\(Fmt.number(value.rounded())) of \(range) \(target.unit)").font(.ui(.footnote)).foregroundStyle(.inkSoft).monospacedDigit()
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

/// One tap. No form, no lecture.
private struct HonestButton: View {
    @Environment(AppModel.self) private var app
    let day: Day

    var body: some View {
        if let h = app.store.honestDays[day] {
            HStack {
                Text(h.createdEntries.isEmpty ? "Logged. The rest of today still counts." : "Food logged as missed.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                Spacer()
                Button("Undo") { app.store.undoBadDay(on: day); Haptics.soft() }.buttonStyle(.plain).display(17, .bold).frame(minWidth: 60, minHeight: 60, alignment: .trailing).contentShape(.rect)
            }
        } else {
            Button(HonestDay.label) { app.ownBadDay() }.buttonStyle(.admit).accessibilityLabel("\(HonestDay.label). Logs the rest of today's food as missed").accessibilityIdentifier("bad-day")
        }
    }
}
