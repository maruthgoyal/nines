import SwiftUI

extension PrepSession {
    func number(_ id: String?) -> Int { (steps.firstIndex { $0.id == id } ?? steps.count - 1) + 1 }
    /// The recipe's cloth. Setting up is the crimson centre, clearing away the plum last strip.
    func cloth(_ s: Step?, in p: MealPlan?) -> Cloth {
        if let c = p?.recipe(s?.recipeID)?.cloth { return c }
        return s != nil && s?.id == steps.last?.id && steps.count > 1 ? .plum : .crimson
    }
    func cabin(in p: MealPlan?, at id: String?) -> LogCabin {
        // A skipped step admits nothing, so it stays an open tint.
        let all = steps.map { LogCabin.Patch(id: $0.id, cloth: cloth($0, in: p), state: $0.id == id ? .now : $0.done == true ? .done : .pending) }
        let first = max(1, steps.prefix { $0.recipeID == nil }.count)
        return first >= all.count ? LogCabin(centre: Array(all.prefix(1)), strips: all.dropFirst().map { [$0] }) : LogCabin(centre: Array(all.prefix(first)), strips: all.dropFirst(first).map { [$0] })
    }
}

/// Cooking, one step at a time. The bones of a workout.
struct PrepScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    let prepID: String
    @State private var problem: String?
    @State private var chat = false
    /// Heights, to tell whether what comes next still fits.
    @State private var used: CGFloat = 0
    @State private var line: CGFloat = 0

    private var plan: MealPlan? { app.store.mealPlans.last { $0.prep.contains { $0.id == prepID } } }

    var body: some View {
        Group {
            if let p = plan, let s = p.prep.first(where: { $0.id == prepID }) {
                TimelineView(.periodic(from: .now, by: 1)) { t in content(p, s, t.date) }
                    .task(id: s.running().first?.endsAt) { await ring(s) }
            } else { Color.canvas.onAppear { dismiss() } }
        }
        .foregroundStyle(.ink).background(Color.canvas.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true; app.prepInFront = prepID; app.handsFree.cover(false) }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false; app.prepInFront = nil; app.prepChat = false; app.handsFree.stop(); app.handsFree.cover(true) }
        .onChange(of: chat) { _, up in app.prepChat = up; app.handsFree.cover(up) }
        .sheet(isPresented: $chat) { SessionChat().environment(app) }
    }

    /// Rings here when this screen is open. Otherwise the notification does.
    private func ring(_ s: PrepSession) async {
        guard let t = s.running().first else { return }
        try? await Task.sleep(for: .seconds(max(0, t.endsAt.timeIntervalSinceNow)))
        guard !Task.isCancelled else { return }
        Haptics.success()
        // The voice says it when that's on.
        if app.store.prefs.sounds, !app.handsFree.isOn || chat { Sound.timer.play() }
        AccessibilityNotification.Announcement("Time's up. \(t.title)").post()
    }

    @ViewBuilder private func content(_ p: MealPlan, _ s: PrepSession, _ now: Date) -> some View {
        let bell = s.ringing(now).first, step = bell.flatMap { b in s.steps.first { $0.id == b.id } } ?? s.current, cloth = s.cloth(step ?? s.steps.last, in: p)
        let words = VStack(alignment: .leading, spacing: Space.l) {
            if let no = FoodCheck.warning(p.checked(app.store.avoids).recipe(step?.recipeID)) { LabelNote(no: no).foregroundStyle(cloth.ink).accessibilityIdentifier("prep-refused") }
            if let bell, let step { ringing(bell, step) } else if let step { doing(step) } else { over(p, s, now) }
        }
        .foregroundStyle(cloth.ink).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page)
        let under = VStack(alignment: .leading, spacing: Space.l) {
            timers(p, s, now)
            if !s.running(now).isEmpty, !app.store.prefs.notifications { silent }
            if let problem { Text(problem).font(.ui(.subheadline, .medium)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.l)
        let after = next(s, after: bell == nil ? step : nil).map { Text("Next: \($0.title.label(Limit.line).lowercasedFirst)").foregroundStyle(.inkSoft).lineLimit(type >= .accessibility1 ? nil : 1).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Space.page).padding(.top, Space.l) }
        VStack(spacing: 0) {
            GeometryReader { g in
                ScrollView {
                    VStack(spacing: 0) {
                        VStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: Space.l) {
                            top(p, s, step, cloth)
                            words
                            Spacer(minLength: Space.xl)
                        }
                        .frame(minHeight: type >= .accessibility1 ? 0 : g.size.height * 0.68, alignment: .top)
                        .background { Rectangle().fill(cloth.color).padding(.top, -600) }
                        under
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { used = $0 }
                        // Half a line above the buttons is worse than none.
                        if used + line <= g.size.height { after }
                    }
                    .background(alignment: .top) { after.fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { line = $0 } }
                }
                .scrollBounceBehavior(.basedOnSize).fades()
            }
            VStack(spacing: Space.m) {
                actions(s, step, bell, cloth)
                if app.handsFree.prepID == s.id { HandsFreeBar { chat = true } }
                else { HStack(spacing: Space.s) {
                    let place = step.map { "Step \(s.number($0.id)) of \(s.steps.count)" } ?? "\(s.steps.count) steps"
                    // At the largest sizes it only has room for the numbers.
                    Text((type.isAccessibilitySize ? step.map { "\(s.number($0.id)) of \(s.steps.count)" } : nil) ?? place).font(.ui(.subheadline)).foregroundStyle(.inkSoft).lineLimit(1).dynamicTypeSize(...DynamicTypeSize.accessibility1).accessibilityLabel(place)
                    Spacer()
                    if step != nil { HeadphonesButton(prep: s.id) }
                    CoachChip { chat = true }
                }
                .frame(minHeight: 48) }
            }
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.s).pinned()
        }
    }

    private func top(_ p: MealPlan, _ s: PrepSession, _ step: PrepSession.Step?, _ cloth: Cloth) -> some View {
        TopRow(ink: cloth.ink, minimise: { dismiss() }) {
            StepsMenu(steps: s.steps, cabin: s.cabin(in: p, at: step?.id), back: { change { $0.back() } }, stop: finish).equatable()
        }
    }

    // MARK: On the stage

    @ViewBuilder private func doing(_ step: PrepSession.Step) -> some View {
        // A recipe's own steps are whole sentences.
        Text(step.title).display(step.title.count > 160 ? 22 : step.title.count > 34 ? 30 : 42).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader).accessibilityIdentifier("prep-step")
        VStack(alignment: .leading, spacing: Space.m) {
            ForEach(Array(Self.rows(step.lines).enumerated()), id: \.offset) { _, r in
                switch r {
                case .words(let s): Text(s).font(.ui(.title3)).fixedSize(horizontal: false, vertical: true)
                case .amounts(let all):
                    // In a column, so they can be found again from across the kitchen.
                    if type >= .accessibility1 { ForEach(Array(all.enumerated()), id: \.offset) { _, a in Text("\(Text(verbatim: a.amount).bold()) \(Text(verbatim: a.of))").font(.ui(.title3)).fixedSize(horizontal: false, vertical: true) } }
                    else {
                        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.l, verticalSpacing: Space.m) {
                            ForEach(Array(all.enumerated()), id: \.offset) { _, a in
                                GridRow { Text(a.amount).font(.ui(.title3, .bold)).fixedSize(); Text(a.of).font(.ui(.title3)).fixedSize(horizontal: false, vertical: true) }.accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func ringing(_ t: PrepSession.Timer, _ step: PrepSession.Step) -> some View {
        let check = step.check ?? "", hot = check.isOnly165
        Text(step.title).display(step.title.count > 160 ? 22 : step.title.count > 34 ? 30 : 42).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        Text(hot ? "Time's up. It's ready when the middle of the thickest piece reads" : check.isEmpty ? "Time's up." : "Time's up. \(check)").font(.ui(.title3)).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("prep-ringing")
        if hot { Text("165°F").display(76, .black) }
        // Nothing about how to check it goes missing.
        if hot, check.count > Limit.line { Text(check).font(.ui(.title3)).fixedSize(horizontal: false, vertical: true) }
    }

    @ViewBuilder private func over(_ p: MealPlan, _ s: PrepSession, _ now: Date) -> some View {
        let waiting = !s.running(now).isEmpty
        Text(waiting ? "Just the timers left" : "All done").display(42).accessibilityAddTraits(.isHeader)
        Text(waiting ? app.store.prefs.notifications ? "They ring here, and with the app closed." : "They ring here." : "Everything goes in the fridge within two hours.").font(.ui(.title3)).fixedSize(horizontal: false, vertical: true)
    }

    enum Row: Equatable { case words(String), amounts([Amount]) }
    struct Amount: Equatable { var amount: String, of: String }
    /// "½ cup oats" is an amount and what it's of. Neighbouring ones line up.
    static func rows(_ lines: [String]) -> [Row] {
        var out: [Row] = []
        for l in lines {
            guard let r = l.range(of: #"^[0-9¼½¾⅓⅔./]+( ?(cups?|tbsp|tsp|g|kg|ml|l|oz|lb|cans?)\b)? "#, options: .regularExpression), r.upperBound < l.endIndex else { out.append(.words(l)); continue }
            let a = Amount(amount: l[r].trimmingCharacters(in: .whitespaces), of: String(l[r.upperBound...]))
            if case .amounts(let before) = out.last { out[out.count - 1] = .amounts(before + [a]) } else { out.append(.amounts([a])) }
        }
        return out
    }

    // MARK: Under it

    @ViewBuilder private func timers(_ p: MealPlan, _ s: PrepSession, _ now: Date) -> some View {
        let all = s.running(now)
        if !all.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(all.prefix(3).enumerated()), id: \.element.id) { i, t in
                    if i > 0 { Divider().padding(.leading, Space.l) }
                    HStack(spacing: Space.m) {
                        Rectangle().fill(s.cloth(s.steps.first { $0.id == t.id }, in: p).color).frame(width: 30, height: 30)
                        VStack(alignment: .leading, spacing: Space.s) {
                            Text(t.title.label(Limit.name)).font(.ui(.body, .medium)).fixedSize(horizontal: false, vertical: true)
                            StitchRow(progress: now.timeIntervalSince(t.startedAt) / max(1, t.endsAt.timeIntervalSince(t.startedAt)), width: 3.5).frame(height: 5)
                        }
                        Text(Fmt.clock(Int(t.endsAt.timeIntervalSince(now).rounded(.up)))).display(30, .black).monospacedDigit().lineLimit(1).fixedSize()
                    }
                    .padding(Space.l).accessibilityElement(children: .ignore).accessibilityLabel(t.title).accessibilityValue("\(Fmt.clock(Int(t.endsAt.timeIntervalSince(now)))) left").accessibilityIdentifier("timer-\(t.id)")
                }
                if all.count > 3 { Text("\(all.count - 3) more").font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.bottom, Space.m) }
            }
            .background(Color.surface, in: .corner(.card))
        }
    }

    /// A timer nobody hears is worse than none, so this says it before they walk away.
    private var silent: some View {
        HStack {
            Text("Timers only ring while this is open.").font(.ui(.subheadline)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Ring anyway") {
                Task { if await !app.connectNotifications(), let u = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(u) } }
            }
            .buttonStyle(.plain).display(17, .bold).frame(minHeight: 44).accessibilityHint("Turns on notifications").accessibilityIdentifier("prep-notify")
        }
        .padding(.horizontal, Space.l).padding(.vertical, Space.xs).background(Color.surface, in: .corner(.card))
    }

    private func next(_ s: PrepSession, after step: PrepSession.Step?) -> PrepSession.Step? { s.steps.first { !$0.isOver && $0.id != step?.id } }

    private func actions(_ s: PrepSession, _ step: PrepSession.Step?, _ bell: PrepSession.Timer?, _ cloth: Cloth) -> some View {
        HStack(spacing: Space.m) {
            if let bell {
                Button("5 more min") { change { $0.more(bell.id, minutes: 5) } }.buttonStyle(.quiet).accessibilityIdentifier("prep-more")
                Button { change { $0.heard(bell.id) } } label: { Label("It's ready", systemImage: "checkmark") }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("prep-seen")
            } else if let step {
                Button("Skip") { change { $0.skip(step.id) }; Haptics.soft() }.buttonStyle(.quiet).containerRelativeFrame(.horizontal) { w, _ in w * 0.27 }
                Button { change { $0.finish(step.id) }; Haptics.success() } label: { Label(step.minutes.map { "Done, start \(Fmt.minutes($0))" } ?? "Done", systemImage: "checkmark") }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("prep-done")
            } else {
                if s.running().isEmpty { Button("Finish") { finish() }.buttonStyle(.cloth(cloth)).accessibilityIdentifier("prep-finish") }
                // Finishing turns the timers off, so it says so.
                else { Button("Turn the timers off") { finish() }.buttonStyle(.quiet).accessibilityIdentifier("prep-finish") }
            }
        }
    }

    private func change(_ run: (inout PrepSession) -> Void) { do { problem = nil; try app.store.changePrep(prepID, run) } catch { problem = error.localizedDescription } }
    private func finish() { do { try app.store.finishPrep(prepID); Haptics.success(); dismiss() } catch { problem = error.localizedDescription } }
}

/// The screen around it is drawn again every second. If this were too, a tap on the open menu could get lost.
private struct StepsMenu: View, Equatable {
    let steps: [PrepSession.Step], cabin: LogCabin
    let back: () -> Void, stop: () -> Void

    static func == (a: Self, b: Self) -> Bool { a.steps == b.steps && a.cabin == b.cabin }

    var body: some View {
        SolidMenu {
            if steps.contains(where: \.isOver) { Button("Back a step", systemImage: "arrow.uturn.backward", action: back) }
            Button("Stop here", systemImage: "flag.checkered", action: stop)
        } label: { SmallCabin(cabin: cabin).frame(width: 52, height: 52).padding(Space.xs).background(Color.surface, in: .corner(.button)) }
            .accessibilityLabel("Steps").accessibilityValue("\(steps.count(where: \.isOver)) of \(steps.count) done")
    }
}
