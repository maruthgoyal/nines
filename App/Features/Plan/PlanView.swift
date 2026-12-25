import SwiftUI

struct PlanView: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(AppModel.self) private var app
    @State private var restoring: PlanVersion?
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    if let p = app.store.plan {
                        week
                        VStack(alignment: .leading, spacing: Space.xxl) {
                            FoodPlanCard()
                            VStack(alignment: .leading, spacing: Space.s) {
                                Text(p.title.label()).display(28).fixedSize(horizontal: false, vertical: true)
                                WholeName(p.title)
                                Folded(p.summary, Limit.summary).foregroundStyle(.inkSoft)
                            }
                            if !p.workouts.isEmpty { workouts(p.workouts) }
                            if !app.store.profile.goals.isEmpty { goals }
                            history
                            Button("Change something") { app.ask("I'd like to change ") }.buttonStyle(.quiet)
                        }
                        .padding(.horizontal, Space.page)
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            ScreenTitle("No plan yet")
                            Text("Tell your coach what you're after and they'll put one together.").foregroundStyle(.inkSoft)
                            Button("Talk to your coach") { app.tab = .coach }.buttonStyle(.primary)
                        }
                        .padding(.horizontal, Space.page)
                    }
                }
                .padding(.top, Space.s).padding(.bottom, Space.xxl)
            }
            .onCanvas().underBar()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Workout.self) { WorkoutDetail(id: $0.id) }
            .navigationDestination(for: PlanPage.self) { p in
                switch p {
                case .day(let d): DayPlanScreen(day: d)
                case .workout(let id, let promise, let day): WorkoutDetail(id: id, note: app.store.plan?.planned(promise, on: day)?.note)
                case .promise(let id, let day): PromisePage(id: id, day: day)
                case .food: FoodDetails()
                }
            }
            #if DEBUG
            .onAppear { if path.isEmpty, let p = PlanPage.asked(app.store) { path.append(p) } }
            #endif
            .question("Go back to this plan?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                      message: "Before: \(restoring?.reason.glance(Limit.summary) ?? "a change your coach made"). What you've logged stays as it is.", stay: "Keep the plan I have",
                      answers: restoring.map { v in [Answer("Use this plan") { try? app.store.restorePlan(v.id, byHand: true) }] } ?? [])
        }
    }

    /// The next seven days, each as the block it will be.
    private var week: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            ScreenTitle("Next seven days").padding(.horizontal, Space.page)
            VStack(spacing: 10) { MealsRow(); RoadCard() }.padding(.horizontal, Space.page)
            // At the largest sizes a day is as tall as the screen, and needs to end somewhere.
            VStack(spacing: type >= .accessibility1 ? 20 : 1) {
                let days = (1..<8).map(Day.today.adding), ahead = days.map { app.store.planDay($0) }
                let quilt = ahead.contains(where: \.isRest) ? app.store.restCloths() : []
                ForEach(Array(zip(days, ahead)), id: \.0) { d, a in
                    ForEach(app.store.weekLines(above: d, in: days)) { WeekLineRow(line: $0) }
                    day(d, a, quilt)
                }
            }
        }
    }

    private func day(_ d: Day, _ ahead: PlanDay, _ quilt: [[Cloth]]) -> some View {
        let p = ahead.pieces
        let name = ahead.title, detail = ahead.detail + (app.store.isChanged(d) ? ", changed by coach" : "")
        let big = type >= .accessibility1
        let cloth = Group {
            if ahead.isRest { SleeperCrop(days: quilt) }
            else { SmallDay(pieces: p, day: d, seam: 1.8, ahead: ahead.set).background(p.isEmpty ? Color.restCloth.opacity(0.5) : .clear) }
        }
        let chevron = Image(systemName: "chevron.right").font(.icon(14, .semibold)).foregroundStyle(.inkFaint)
        // Large words need the width more than the cloth and the chevron do.
        let width: CGFloat = big ? 44 : 74
        let row = HStack(alignment: big ? .top : .center, spacing: Space.l) {
            // As tall as the words, which decide the row's height.
            Color.clear.frame(width: width, height: 72)
            VStack(alignment: .leading, spacing: Space.hair) {
                if big { Text(d.date.formatted(.dateTime.weekday(.wide))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft) }
                Name(name).display(20)
                Text(detail.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
            }
            .padding(.vertical, big ? 0 : 6)
            .multilineTextAlignment(.leading)
            if !big {
                Spacer(minLength: 0)
                HStack(spacing: Space.s) {
                    Text(d.date.formatted(.dateTime.weekday(.abbreviated))).font(.ui(.subheadline, .semibold)).foregroundStyle(.inkSoft)
                    chevron
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .leading) { cloth.frame(width: width) }
        .overlay(alignment: .topTrailing) { if big { chevron } }
        .padding(.trailing, Space.page).contentShape(.rect).accessibilityElement(children: .combine)
        return NavigationLink(value: PlanPage.day(d)) { row }.buttonStyle(.plain).accessibilityHint("Shows what's due").accessibilityIdentifier("day-\(d.key)")
    }

    private func workouts(_ w: [Workout]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Workouts")
            ForEach(w) { w in
                NavigationLink(value: w) {
                    Patched {
                        SmallCabin(cabin: Session(workout: w).cabin).frame(width: 48, height: 48)
                    } words: {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            Name(w.title.label()).font(.ui(.headline))
                            Text(w.outline.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                        }
                    } end: {
                        Image(systemName: "chevron.right").font(.ui(.subheadline, .semibold)).foregroundStyle(.inkFaint)
                    }
                    .card()
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var goals: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            SectionTitle("Why you're doing it")
            VStack(alignment: .leading, spacing: Space.m) {
                ForEach(app.store.profile.goals) { g in
                    VStack(alignment: .leading, spacing: Space.hair) {
                        Text(g.title).font(.ui(.headline))
                        if let w = g.why { Text(w).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                }
            }
            .card()
        }
    }

    @ViewBuilder private var history: some View {
        let v = app.store.planVersions.suffix(6).reversed()
        if !v.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("What changed")
                VStack(alignment: .leading, spacing: Space.m) {
                    ForEach(Array(v)) { v in
                        HStack {
                            VStack(alignment: .leading, spacing: Space.hair) {
                                Folded(v.reason, Limit.summary, instead: "Changed the plan").font(.ui(.subheadline, .medium))
                                Text(v.date.formatted(.dateTime.day().month().hour().minute())).font(.ui(.footnote)).foregroundStyle(.inkSoft)
                            }
                            Spacer()
                            Button("Go back") { restoring = v }.font(.ui(.subheadline, .semibold)).frame(minHeight: 44)
                        }
                    }
                }
                .card()
            }
        }
    }
}

extension Workout: Hashable { func hash(into h: inout Hasher) { h.combine(id) } }

struct WorkoutDetail: View {
    @Environment(AppModel.self) private var app
    let id: String
    /// What the coach said about it on the day it was opened from.
    var note: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let w = app.store.workout(id) ?? app.store.plan?.sessions?.first(where: { PlannedSession.prefix + $0.id == id }).flatMap(app.store.workout(of:)) {
            let planned = Session(workout: w), cloths = planned.cloths
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            BackButton { dismiss() }
                            Spacer()
                            Button { app.ask("In \(w.title.label()), I'd like to ") } label: { Image(systemName: "square.and.pencil").font(.icon(20, .semibold)).frame(width: 44, height: 44, alignment: .trailing).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("Change this workout")
                        }
                        .padding(.bottom, -Space.xs)
                        let block = SmallCabin(cabin: planned.cabin).frame(width: 96, height: 96).accessibilityHidden(true)
                        if type.isAccessibilitySize { block.padding(.bottom, Space.s) }
                        HStack(alignment: .top, spacing: Space.l) {
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Name(w.title.label()).display(32).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                                WholeName(w.title)
                                Text(w.outline.tied).foregroundStyle(.inkSoft)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if !type.isAccessibilitySize { block }
                        }
                        if let f = w.focus, f.count > Limit.line { Folded(f, Limit.line).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                        if let note, !note.isEmpty { Folded(note, Limit.folded).padding(.top, Space.xs) }
                    }
                    ForEach(w.blocks) { b in
                        VStack(alignment: .leading, spacing: Space.m) {
                            SectionTitle(b.title.label(), detail: b.alternate ? "Alternate sets" : nil)
                            VStack(spacing: 0) {
                                ForEach(Array(b.exercises.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { Divider().padding(.leading, Space.l) }
                                    row(e, cloths[e.id] ?? .teal)
                                }
                            }
                            .background(Color.surface, in: .corner(.card))
                        }
                    }
                }
                .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xl)
            }
            .onCanvas().toolbarVisibility(.hidden, for: .navigationBar)
            // High enough to reach a card when the space between two of them is what ends up here.
            .fades(height: 72).safeAreaInset(edge: .bottom, spacing: 0) { Button("Start workout") { app.start(w) }.buttonStyle(SolidButton(cloth: app.store.commitments.first { $0.workoutID == w.id }?.cloth ?? .teal, most: 34)).padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.m).pinned() }
            .underBar()
        }
    }

    private func row(_ e: Exercise, _ cloth: Cloth) -> some View {
        Button { app.sheet = .movement(app.store.demo(e)?.id ?? e.name) } label: {
            Patched {
                Swatch(cloth: cloth, size: 28)
            } words: {
                VStack(alignment: .leading, spacing: Space.hair) {
                    Text(e.name.label()).font(.ui(.headline))
                    Text(e.shape.tied).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                }
            } end: {
                Image(systemName: "chevron.right").font(.icon(15, .semibold)).foregroundStyle(.inkFaint)
            }
            .padding(Space.l).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Shows how to do it")
    }
}

extension Exercise {
    /// "3 × 8–10 at 20 kg", or each set spelled out when they differ.
    var shape: String {
        guard let f = sets.first else { return "" }
        let same = sets.allSatisfy { $0.summary == f.summary }
        guard same else { return sets.map(\.summary).joined(separator: ", ") }
        let one = f.headline + (f.reps != nil && sets.count == 1 ? " reps" : "")
        return [sets.count > 1 ? "\(sets.count) × \(one)" : one, f.loadText.map { "at \($0)" }, f.side].compactMap { $0 }.joined(separator: " ")
    }
}

/// A promise that can go on any day of the week, above the week it counts for.
struct WeekLineRow: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(AppModel.self) private var app
    let line: WeekLine
    /// Among a day's promises, in line with their names.
    var inCard = false

    var body: some View {
        let big = type >= .accessibility1
        Button { app.ask(line.ask) } label: {
            let above = big && inCard, layout = above ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs)) : AnyLayout(HStackLayout(alignment: big ? .firstTextBaseline : .center, spacing: inCard ? Space.m : Space.s))
            layout {
                Swatch(cloth: line.commitment.cloth ?? .teal, sewn: .open, size: above ? 32 : 20).frame(width: inCard ? 32 : 20)
                Text(line.text).font(.ui(.subheadline)).foregroundStyle(.inkSoft).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, inCard ? Space.l : Space.page).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Asks your coach to pick days").accessibilityIdentifier("any-day-\(line.id)")
    }
}

extension Workout {
    /// "40 min, squat, push, pull"
    @MainActor var outline: String {
        let focus = focus?.glance(Limit.line)
        return [minutes.map(Fmt.minutes), minutes == nil ? focus : focus?.midSentence].compactMap { $0 }.joined(separator: ", ")
    }
}

extension String {
    /// The same words after a comma. Only an ordinary word loses its capital, so "RDL" and "Romanian" keep theirs.
    @MainActor var midSentence: String {
        let word = String(prefix { $0.isLetter || $0 == "'" }), low = word.lowercased()
        guard let first = word.first, first.isUppercase, word.dropFirst() == low.dropFirst(), low != "i" else { return self }
        // The dictionary doesn't know a name without its capital.
        let odd = UITextChecker().rangeOfMisspelledWord(in: low, range: NSRange(location: 0, length: low.utf16.count), startingAt: 0, wrap: false, language: "en_US")
        return odd.location == NSNotFound ? low + dropFirst(word.count) : self
    }
}
