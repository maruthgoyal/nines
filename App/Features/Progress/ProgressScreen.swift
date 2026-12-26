import Charts
import SwiftUI

/// Four weeks sewn together. What you control comes first and biggest; results live at the bottom, on purpose.
struct ProgressScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let e = app.store.engine(), r = e.reliability()
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.xxl) {
                        if let rate = r.rate { hero(rate) } else { empty }
                        QuiltGrid().padding(.top, -Space.l).id("quilt")
                        MilestoneShelf()
                        if r.rate != nil {
                            VStack(alignment: .leading, spacing: Space.xl) {
                                insight(e)
                                promises(e)
                                line(r).font(.ui(.headline))
                            }
                            .padding(.horizontal, Space.page).padding(.top, -Space.s)
                            habits(e, r).padding(.horizontal, Space.page)
                            let trend = e.trend()
                            if trend.count > 2 { VStack(alignment: .leading, spacing: Space.m) { SectionTitle("Over time"); TrendChart(points: trend, target: app.store.profile.reliabilityTarget).card() }.padding(.horizontal, Space.page) }
                        }
                        results.padding(.horizontal, Space.page)
                        sessions.padding(.horizontal, Space.page)
                    }
                    .padding(.top, Space.s).padding(.bottom, Space.xxl)
                }
                .onChange(of: app.quiltDay, initial: true) { _, d in if d != nil { withAnimation { scroll.scrollTo("quilt", anchor: .center) } } }
            }
            .onCanvas().underBar()
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { PromiseDetail(id: $0) }
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            ScreenTitle("Your quilt")
            Text("Nothing sewn yet. Keep your first promise and it shows up here.").foregroundStyle(.inkSoft)
        }
        .padding(.horizontal, Space.page)
    }

    private func hero(_ rate: Double) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline) { NinesText(rate: rate); Spacer(); Text("of what was\nin your control").accessibilityLabel("of what was in your control").multilineTextAlignment(.trailing) }
            VStack(alignment: .leading) { NinesText(rate: rate, size: 60); Text("of what was in your control") }
        }
        .font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.horizontal, Space.page)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
    }

    private func line(_ r: Reliability) -> Text {
        let target = app.store.profile.reliabilityTarget, left = r.budgetLeft(target: target), goal = Fmt.percent(target)
        if left >= 1 { return Text("You can miss \(Int(left)) more and still hit \(goal).") }
        if left >= 0 { return Text("You're on target. One miss takes you under \(goal).") }
        return Text("Keep the next \(r.keepsNeeded(for: target)) and you're at \(goal).")
    }

    @ViewBuilder private func insight(_ e: ReliabilityEngine) -> some View {
        if let s = SlipPattern.find(e) {
            let day = Day.fullName(weekday: s.weekday)
            Button { app.tab = .coach; app.coach.send("\"\(s.title)\" keeps slipping on \(day)s. What would make \(day)s easier?") } label: {
                Patched(spacing: Space.l) {
                    Swatch(cloth: .teal, sewn: .missed, size: 46)
                } words: {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(s.headline).display(19)
                        Text(s.detail).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).card()
            }
            .buttonStyle(.plain).accessibilityHint("Asks your coach")
        }
    }

    private func promises(_ e: ReliabilityEngine) -> some View {
        let rows = app.store.commitments.map { ($0, e.reliability(of: $0)) }.filter { $0.1.rate != nil }.sorted { $0.1.rate! < $1.1.rate! }
        return VStack(spacing: 0) {
            ForEach(rows, id: \.0.id) { c, r in
                NavigationLink(value: c.id) {
                    Patched {
                        Swatch(cloth: c.cloth ?? .teal)
                    } words: {
                        Ends {
                            Text(c.title.label())
                        } last: {
                            HStack(spacing: Space.m) {
                                Text("\(Fmt.number(r.kept)) of \(r.due)").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                                Text(Fmt.precise(r.rate!)).display(17).frame(minWidth: 52, alignment: .trailing)
                            }
                        }
                    }
                    .monospacedDigit().frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func habits(_ e: ReliabilityEngine, _ r: Reliability) -> some View {
        let b = e.bounceBack()
        return HStack(alignment: .top, spacing: Space.m) {
            stat(r.honesty.map(Fmt.percent) ?? "–", "Honest", "of promises on the record, kept or missed")
            stat(b.misses > 0 ? "\(b.bounced) of \(b.misses)" : "–", "Bounced back", "times you kept the next one after a miss")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private func stat(_ v: String, _ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(v).display(28)
            Text(t).font(.ui(.subheadline, .semibold))
            Text(d).font(.ui(.footnote)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .card(Space.l).accessibilityElement(children: .combine)
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let groups = Dictionary(grouping: app.store.measurements, by: \.name).sorted { $0.value.count > $1.value.count }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("Results")
                Text("These follow from the promises. Check in on them, don't chase them.").font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                VStack(spacing: 0) {
                    ForEach(Array(groups.prefix(8).enumerated()), id: \.element.key) { i, g in
                        if i > 0 { Divider().padding(.leading, Space.l) }
                        ResultRow(name: g.key, values: g.value)
                    }
                }
                .background(Color.surface, in: .corner(.card))
            }
        }
    }

    @ViewBuilder private var sessions: some View {
        let done = app.store.sessions.filter { !$0.isActive }.suffix(8).reversed()
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("Workouts done", detail: "\(app.store.sessions.filter { !$0.isActive }.count)")
                VStack(spacing: 0) {
                    ForEach(Array(done.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().padding(.leading, Space.l) }
                        NavigationLink { SessionDetail(session: s) } label: {
                            Patched {
                                SmallCabin(cabin: s.cabin).frame(width: 44, height: 44)
                            } words: {
                                Ends {
                                    VStack(alignment: .leading, spacing: Space.hair) {
                                        Text(s.title.label()).font(.ui(.headline))
                                        Text(s.day.friendly).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                                    }
                                } last: { Text("\(s.doneCount) of \(s.totalCount) sets").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                            } end: {
                                Image(systemName: "chevron.right").font(.ui(.footnote, .semibold)).foregroundStyle(.inkFaint)
                            }
                            .padding(Space.l).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color.surface, in: .corner(.card))
            }
        }
    }
}

/// A place in the quilt for a day, stitched but empty. Neighbours share their lines, so none is drawn twice.
struct EmptyPatch: View {
    static let height: CGFloat = 62
    /// Which of the 28 it is.
    let i: Int
    init(at i: Int) { self.i = i }

    var body: some View {
        Canvas { g, s in
            var p = Path()
            func line(_ a: CGPoint, _ b: CGPoint) { p.move(to: a); p.addLine(to: b) }
            line(.init(x: 0, y: 0.75), .init(x: s.width, y: 0.75))
            if i % 7 > 0 { line(.init(x: 0.75, y: 0), .init(x: 0.75, y: s.height)) }
            if i >= 21 { line(.init(x: 0, y: s.height - 0.75), .init(x: s.width, y: s.height - 0.75)) }
            g.stroke(p, with: .color(.inkSoft.opacity(0.35)), style: .init(lineWidth: 1.5, lineCap: .round, dash: [5, 5]))
        }
        .frame(height: Self.height).accessibilityHidden(true)
    }
}

/// The last 28 days, seven across, on dark batting. Gaps are where nothing was sewn. Days before their first promise came due are only stitched outlines.
private struct QuiltGrid: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let days = (0..<28).map { Day.today.adding($0 - 27) }, start = app.store.quiltStart()
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: 0) {
                ForEach(days.prefix(7), id: \.self) { Text($0.date.formatted(.dateTime.weekday(.narrow))).font(.ui(.footnote, .semibold)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity) }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element) { i, d in
                    if let start, d >= start { cell(d, open: d.adding(-7) < start) }
                    else { EmptyPatch(at: i).overlay { if i == 27 { Rectangle().inset(by: 1.25).stroke(Color.ink, lineWidth: 2.5) } } }
                }
            }
            if let d = app.quiltDay, days.contains(d) { detail(d) }
            else if start != nil { Text("Tap a day to open it.").font(.ui(.footnote)).foregroundStyle(.inkSoft).padding(.horizontal, Space.page).padding(.top, Space.xs) }
        }
        .animation(.quick, value: app.quiltDay)
    }

    /// `open`: nothing but outlines above it, so today's ring can't be white.
    private func cell(_ day: Day, open: Bool) -> some View {
        let p = app.store.pieces(on: day), picked = app.quiltDay == day, r = Reliability(p.map { .init(commitmentID: $0.id, day: day, outcome: $0.outcome) })
        return Button { app.quiltDay = picked ? nil : day; Haptics.tick() } label: {
            // A day of rest is part of the quilt. A day before the plan began isn't.
            SmallDay(pieces: p, day: day).background(p.isEmpty && app.store.planStart.map { day >= $0 } == true ? Color.restCloth : .batting).frame(height: EmptyPatch.height)
                .overlay { Rectangle().stroke(Color.batting, lineWidth: 1) }
                .overlay { if picked { Rectangle().inset(by: 1.5).stroke(Cloth.mustard.color, lineWidth: 3) } else if day == .today { Rectangle().inset(by: 1.25).stroke(open ? Color.ink : .white, lineWidth: 2.5) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.friendly).accessibilityValue(p.isEmpty ? "Nothing due" : r.due == 0 ? "Nothing settled yet" : "\(Fmt.number(r.kept)) of \(r.due) kept").accessibilityAddTraits(picked ? .isSelected : [])
    }

    private func detail(_ day: Day) -> some View {
        let due = app.store.pieces(on: day)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(day.friendly).display(20)
                if app.store.honestDays[day] != nil { Text("You called it cooked").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
                Spacer()
                Button("Close", systemImage: "xmark") { app.quiltDay = nil }.labelStyle(.iconOnly).foregroundStyle(.inkSoft).frame(width: 44, height: 44)
            }
            if due.isEmpty { Text("Nothing was due.").foregroundStyle(.inkSoft) }
            ForEach(due) { d in
                SolidMenu { LogMenu(commitment: d.commitment, day: day) } label: {
                    Patched {
                        Swatch(cloth: d.cloth, sewn: Sewn(d.outcome))
                    } words: {
                        Ends { Text(d.commitment.title.label()).foregroundStyle(.ink) } last: { Text(d.outcome.spoken).font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
                    }
                    .frame(minHeight: 44).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.page)
    }
}

private struct TrendChart: View {
    let points: [(day: Day, value: Reliability)]
    let target: Double
    @State private var selected: Date?

    private var near: (day: Day, value: Reliability)? {
        guard let selected else { return nil }
        return points.min { abs($0.day.date.timeIntervalSince(selected)) < abs($1.day.date.timeIntervalSince(selected)) }
    }

    var body: some View {
        let shown = near ?? points.last!, low = min(0.5, (points.compactMap(\.value.rate).min() ?? 0.5) - 0.05)
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(Fmt.precise(shown.value.rate ?? 0)).display(24).monospacedDigit()
                Text("28 days to \(shown.day.date.formatted(.dateTime.day().month())). The dashes are your \(Fmt.percent(target)) target.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Chart {
                // The words above say the target.
                RuleMark(y: .value("Target", target)).foregroundStyle(Color.hairline).lineStyle(.init(lineWidth: Stroke.fine, dash: [4, 4])).accessibilityHidden(true)
                ForEach(points, id: \.day) { p in
                    LineMark(x: .value("Day", p.day.date), y: .value("Reliability", p.value.rate ?? 0)).foregroundStyle(Color.ink).lineStyle(.init(lineWidth: Stroke.line, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
                }
                if near != nil { RuleMark(x: .value("Day", shown.day.date)).foregroundStyle(Color.hairline).accessibilityHidden(true) }
                PointMark(x: .value("Day", shown.day.date), y: .value("Reliability", shown.value.rate ?? 0)).foregroundStyle(Color.ink).symbolSize(90)
            }
            .chartYScale(domain: low...1.0)
            .chartYAxis { AxisMarks(values: [0.5, 0.75, 1]) { v in AxisGridLine().foregroundStyle(Color.hairline); AxisValueLabel { Text(Fmt.percent(v.as(Double.self) ?? 0)) } } }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisValueLabel(format: .dateTime.day().month()) } }
            .chartXSelection(value: $selected)
            .frame(height: 180)
            .accessibilityLabel("Reliability over time")
        }
    }
}

private struct ResultRow: View {
    let name: String, values: [Measurement]

    var body: some View {
        let last = values.last!, first = values.first!, change = last.value - first.value
        HStack(spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(name.capitalizedFirst).font(.ui(.headline))
                Text(values.count > 1 && abs(change) >= 0.05 ? "\(change > 0 ? "Up" : "Down") \(Fmt.change(abs(change), last.unit)) since \(first.at.formatted(.dateTime.day().month()))" : last.at.formatted(.dateTime.day().month()))
                    .font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Spacer()
            if values.count > 2 {
                let lo = values.map(\.value).min()!, hi = values.map(\.value).max()!, pad = max((hi - lo) * 0.2, 0.1)
                Chart(values) { v in LineMark(x: .value("Date", v.at), y: .value(name, v.value)).foregroundStyle(Color.inkSoft).lineStyle(.init(lineWidth: Stroke.line, lineCap: .round)) }
                    .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: lo - pad...hi + pad).frame(width: 70, height: 30).accessibilityHidden(true)
            }
            Text(Fmt.amount(last.value, last.unit)).font(.ui(.headline))
        }
        .padding(Space.l)
    }
}

private struct PromiseDetail: View {
    @Environment(AppModel.self) private var app
    let id: String

    var body: some View {
        if let c = app.store.commitment(id) {
            let e = app.store.engine(), r = e.reliability(of: c)
            let past = e.occurrences(of: c, in: e.window(56)).filter { $0.outcome != .pending }.reversed()
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: 0) {
                        BackButton()
                        Text(c.title.label()).display(32).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        WholeName(c.title)
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        NinesText(rate: r.rate ?? 0, size: 64)
                        Text("\(Fmt.number(r.kept)) of \(r.due) in the last 28 days").font(.ui(.title3))
                        Text([c.schedule(on: .today)?.label ?? "Paused", c.detail.flatMap { $0.count <= Limit.line ? $0 : nil }].compactMap { $0 }.joined(separator: ". ")).foregroundStyle(.inkSoft)
                        if let d = c.detail, d.count > Limit.line { Folded(d, Limit.line).foregroundStyle(.inkSoft) }
                        WholeName(c.title)
                    }
                    .padding(.horizontal, Space.xs)
                    if (r.rate ?? 1) < app.store.profile.reliabilityTarget {
                        Button("Make this easier to keep") { app.tab = .coach; app.coach.send("\"\(c.title.label())\" keeps slipping. How do we make it easier to keep?") }.buttonStyle(.quiet)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(past.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().padding(.leading, 50) }
                            SolidMenu { LogMenu(commitment: c, day: o.day) } label: {
                                Patched {
                                    Swatch(cloth: c.cloth ?? .teal, sewn: Sewn(o.outcome), size: 22)
                                } words: {
                                    Ends { Text(o.day.friendly).foregroundStyle(.ink) } last: { Text(o.outcome.spoken).foregroundStyle(.inkSoft) }
                                }
                                .padding(.vertical, Space.s)
                                .font(.ui(.subheadline)).padding(.horizontal, Space.l).frame(minHeight: 48).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.surface, in: .corner(.card))
                }
                .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xxl)
            }
            .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
        }
    }
}

struct SessionDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let session: Session
    @State private var confirm = false

    var body: some View {
        let cloths = session.cloths
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                VStack(alignment: .leading, spacing: Space.s) {
                    HStack { BackButton(); Spacer(); PageButton("Delete workout", "trash") { confirm = true } }
                    SmallCabin(cabin: session.cabin, seam: 2).frame(width: 240, height: 240)
                }
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(session.title.label()).display(30)
                    WholeName(session.title)
                    Text("\(session.day.friendly), \(Fmt.duration(Int((session.stoppedAt ?? session.startedAt).timeIntervalSince(session.startedAt)) / 60 * 60))").foregroundStyle(.inkSoft)
                    if let n = session.note { Text(n).padding(.top, Space.xs) }
                }
                ForEach(session.blocks) { b in
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionTitle(b.title.label())
                        VStack(alignment: .leading, spacing: Space.l) {
                            ForEach(b.exercises) { e in
                                VStack(alignment: .leading, spacing: Space.s) {
                                    Text(e.name.label()).font(.ui(.headline))
                                    WholeName(e.name)
                                    ForEach(e.sets) { s in
                                        HStack(spacing: Space.s) {
                                            Swatch(cloth: cloths[e.id] ?? .teal, sewn: Sewn(s.status), size: 16)
                                            Text(s.summary).accessibilityValue(s.status == .done ? "done" : s.status == .missed ? "missed" : "not done").foregroundStyle(s.status == .done ? .ink : .inkSoft)
                                        }
                                        .font(.ui(.subheadline)).accessibilityElement(children: .combine)
                                    }
                                }
                            }
                        }
                        .card()
                    }
                }
            }
            .padding(.horizontal, Space.page).padding(.top, Space.s).padding(.bottom, Space.xxl)
        }
        .onCanvas().underBar().toolbarVisibility(.hidden, for: .navigationBar)
        .question("Delete this workout?", isPresented: $confirm, message: "The sets are gone for good. The promise stays as logged.", stay: "Keep it",
                  answers: [Answer("Delete it", .erases) { app.store.deleteSession(session.id); dismiss() }])
    }
}
