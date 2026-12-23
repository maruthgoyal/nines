import Charts
import SwiftUI

/// What you control comes first and biggest. Results live at the bottom, on purpose.
struct ProgressScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let e = app.store.engine(), r = e.reliability()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxl) {
                    if let rate = r.rate {
                        hero(r, rate)
                        VStack(alignment: .leading, spacing: Space.m) { SectionTitle("Last four weeks"); DayGrid(engine: e).card() }
                        habits(e, r)
                        VStack(alignment: .leading, spacing: Space.m) { SectionTitle("By promise"); promises(e) }
                        let trend = e.trend()
                        if trend.count > 2 { VStack(alignment: .leading, spacing: Space.m) { SectionTitle("Over time"); TrendChart(points: trend, target: app.store.profile.reliabilityTarget).card() } }
                    } else {
                        VStack(alignment: .leading, spacing: Space.m) {
                            Text("Nothing to count yet").font(.display(.title))
                            Text("Keep your first promise and it shows up here.").foregroundStyle(.inkSoft)
                        }
                        .padding(.horizontal, Space.xs)
                    }
                    results
                    sessions
                }
                .padding(.horizontal, Space.l).padding(.top, Space.s).padding(.bottom, Space.xxl)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Progress").toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { PromiseDetail(id: $0) }
        }
    }

    private func hero(_ r: Reliability, _ rate: Double) -> some View {
        let target = app.store.profile.reliabilityTarget, left = r.budgetLeft(target: target)
        return VStack(alignment: .leading, spacing: Space.s) {
            NinesText(rate: rate, size: 88)
            Text("You kept \(Fmt.number(r.kept)) of \(r.due) promises in the last 28 days.").font(.ui(.title3))
            Group {
                if left >= 1 { Text("You can miss \(Int(left)) more and still hit \(Fmt.percent(target)).") }
                else if left >= 0 { Text("Right on your \(Fmt.percent(target)) target. No room for a miss.") }
                else {
                    let n = r.keepsNeeded(for: target)
                    Text("Keep the next \(n) and you're at \(Fmt.percent(target)).")
                }
            }
            .foregroundStyle(.inkSoft)
        }
        .padding(.horizontal, Space.xs)
    }

    private func habits(_ e: ReliabilityEngine, _ r: Reliability) -> some View {
        let b = e.bounceBack()
        return HStack(alignment: .top, spacing: Space.m) {
            stat(r.honesty.map(Fmt.percent) ?? "–", "Honest", "of days on the record, good or bad")
            stat(b.misses > 0 ? "\(b.bounced) of \(b.misses)" : "–", "Bounced back", "times you kept the next one after a miss")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private func stat(_ v: String, _ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(v).font(.display(.title2)).monospacedDigit()
            Text(t).font(.ui(.subheadline, .semibold)).padding(.top, Space.xs)
            Text(d).font(.ui(.footnote)).foregroundStyle(.inkSoft).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .card(Space.l)
    }

    private func promises(_ e: ReliabilityEngine) -> some View {
        let rows = app.store.commitments.map { ($0, e.reliability(of: $0)) }.filter { $0.1.rate != nil }.sorted { $0.1.rate! < $1.1.rate! }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, x in
                if i > 0 { Divider().padding(.leading, Space.l) }
                NavigationLink(value: x.0.id) {
                    VStack(alignment: .leading, spacing: Space.s) {
                        HStack {
                            Text(x.0.title).font(.ui(.headline))
                            Spacer()
                            Text(Fmt.percent(x.1.rate!)).font(.ui(.headline)).monospacedDigit()
                            Image(systemName: "chevron.right").font(.ui(.footnote, .semibold)).foregroundStyle(.inkFaint)
                        }
                        GeometryReader { g in
                            Capsule().fill(Color.raised)
                            Capsule().fill(Color.accent).frame(width: max(6, g.size.width * x.1.rate!))
                        }
                        .frame(height: 6).accessibilityHidden(true)
                    }
                    .padding(Space.l).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.surface, in: .corner(.card))
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let groups = Dictionary(grouping: app.store.measurements, by: \.name).sorted { $0.value.count > $1.value.count }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                SectionTitle("Results")
                Text("These follow from the promises. Check in on them, don't chase them.").font(.ui(.subheadline)).foregroundStyle(.inkSoft).padding(.horizontal, Space.xs)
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
                            HStack {
                                VStack(alignment: .leading, spacing: Space.hair) {
                                    Text(s.title).font(.ui(.headline))
                                    Text(s.day.friendly).font(.ui(.subheadline)).foregroundStyle(.inkSoft)
                                }
                                Spacer()
                                Text("\(s.doneCount) of \(s.totalCount) sets").font(.ui(.subheadline)).foregroundStyle(.inkSoft).monospacedDigit()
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

/// Four weeks as a calendar. Each day is one circle, filled by how much of it was kept.
private struct DayGrid: View {
    @Environment(AppModel.self) private var app
    let engine: ReliabilityEngine
    @State private var picked: Day?

    var body: some View {
        let start = Day.today.weekStart.adding(-21)
        let days = Dictionary(uniqueKeysWithValues: engine.days(28).map { ($0.day, $0.value) })
        VStack(alignment: .leading, spacing: Space.m) {
            Grid(horizontalSpacing: 0, verticalSpacing: Space.s) {
                GridRow { ForEach(Day.weekdayNames, id: \.self) { Text($0.prefix(1)).font(.ui(.caption)).foregroundStyle(.inkSoft).frame(maxWidth: .infinity) } }
                ForEach(0..<4, id: \.self) { w in
                    GridRow { ForEach(0..<7, id: \.self) { d in cell(start.adding(w * 7 + d), days[start.adding(w * 7 + d)]) } }
                }
            }
            if let picked { detail(picked) } else { legend }
        }
        .animation(.quick, value: picked)
    }

    private func cell(_ day: Day, _ r: Reliability?) -> some View {
        let future = day > .today, rate = r?.rate
        return Button { picked = picked == day ? nil : day; Haptics.soft() } label: {
            ZStack {
                if future { Circle().fill(Color.raised).frame(width: 6, height: 6) }
                else if let rate {
                    Circle().stroke(Color.raised, lineWidth: Stroke.ring).padding(Stroke.ring / 2)
                    if rate >= 1 { Circle().fill(Color.accent) }
                    else { Circle().trim(from: 0, to: rate).stroke(Color.accent, style: .init(lineWidth: Stroke.ring, lineCap: .butt)).rotationEffect(.degrees(-90)).padding(Stroke.ring / 2) }
                } else { Circle().stroke(Color.raised, lineWidth: Stroke.ring).padding(Stroke.ring / 2) }
            }
            .frame(width: 30, height: 30).padding(Space.xs)
            .overlay { if picked == day { Circle().strokeBorder(Color.ink, lineWidth: Stroke.line) } else if day == .today { Circle().strokeBorder(Color.inkGhost, lineWidth: Stroke.fine) } }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(future)
        .accessibilityLabel(day.friendly).accessibilityValue(rate.map { "\(Fmt.percent($0)) kept" } ?? "Nothing due")
    }

    private var legend: some View {
        Text("A full circle is a day you kept everything. Tap one to see it.").font(.ui(.footnote)).foregroundStyle(.inkSoft)
    }

    private func detail(_ day: Day) -> some View {
        let due = app.store.due(on: day)
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text(day.friendly).font(.ui(.subheadline, .semibold))
                if app.store.honestDays[day] != nil { Text("Honest day").font(.ui(.footnote)).foregroundStyle(.inkSoft) }
            }
            if due.isEmpty { Text("Nothing was due.").font(.ui(.subheadline)).foregroundStyle(.inkSoft) }
            ForEach(due, id: \.commitment.id) { d in
                Menu { LogMenu(commitment: d.commitment, day: day) } label: {
                    HStack(spacing: Space.s) {
                        OutcomeMark(outcome: d.outcome, size: 13)
                        Text(d.commitment.title).foregroundStyle(.ink)
                        Spacer()
                        Text(d.outcome.spoken).foregroundStyle(.inkSoft)
                    }
                    .font(.ui(.subheadline)).frame(minHeight: 32).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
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
                Text(Fmt.percent(shown.value.rate ?? 0)).font(.display(.title2)).monospacedDigit()
                Text("28 days to \(shown.day.date.formatted(.dateTime.day().month()))").font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Chart {
                RuleMark(y: .value("Target", target)).foregroundStyle(Color.inkGhost).lineStyle(.init(lineWidth: Stroke.fine, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: Space.hair) { Text("Target \(Fmt.percent(target))").font(.ui(.caption2)).foregroundStyle(.inkSoft) }
                ForEach(points, id: \.day) { p in
                    LineMark(x: .value("Day", p.day.date), y: .value("Reliability", p.value.rate ?? 0)).foregroundStyle(Color.accent).lineStyle(.init(lineWidth: Stroke.line, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
                }
                if near != nil { RuleMark(x: .value("Day", shown.day.date)).foregroundStyle(Color.hairline) }
                PointMark(x: .value("Day", shown.day.date), y: .value("Reliability", shown.value.rate ?? 0)).foregroundStyle(Color.accent).symbolSize(90)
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
                Text(values.count > 1 && abs(change) >= 0.05 ? "\(change > 0 ? "Up" : "Down") \(Fmt.number(abs(change))) \(last.unit) since \(first.at.formatted(.dateTime.day().month()))" : last.at.formatted(.dateTime.day().month()))
                    .font(.ui(.footnote)).foregroundStyle(.inkSoft)
            }
            Spacer()
            if values.count > 2 {
                let lo = values.map(\.value).min()!, hi = values.map(\.value).max()!, pad = max((hi - lo) * 0.2, 0.1)
                Chart(values) { v in LineMark(x: .value("Date", v.at), y: .value(name, v.value)).foregroundStyle(Color.inkSoft).lineStyle(.init(lineWidth: Stroke.line, lineCap: .round)) }
                    .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: lo - pad...hi + pad).frame(width: 70, height: 30).accessibilityHidden(true)
            }
            Text("\(Fmt.number(last.value)) \(last.unit)").font(.ui(.headline)).monospacedDigit()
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
                VStack(alignment: .leading, spacing: Space.xxl) {
                    VStack(alignment: .leading, spacing: Space.s) {
                        NinesText(rate: r.rate ?? 0, size: 64)
                        Text("\(Fmt.number(r.kept)) of \(r.due) in the last 28 days").font(.ui(.title3))
                        Text([c.schedule(on: .today)?.label ?? "Paused", c.detail].compactMap { $0 }.joined(separator: ". ")).foregroundStyle(.inkSoft)
                    }
                    .padding(.horizontal, Space.xs)
                    if (r.rate ?? 1) < app.store.profile.reliabilityTarget {
                        Button("Make this easier to keep") { app.tab = .coach; app.coach.send("\"\(c.title)\" keeps slipping. How do we make it easier to keep?") }.buttonStyle(.quiet)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(past.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().padding(.leading, 46) }
                            Menu { LogMenu(commitment: c, day: o.day) } label: {
                                HStack(spacing: Space.m) {
                                    OutcomeMark(outcome: o.outcome, size: 14)
                                    Text(o.day.friendly).foregroundStyle(.ink)
                                    Spacer()
                                    Text(o.outcome.spoken).foregroundStyle(.inkSoft)
                                }
                                .font(.ui(.subheadline)).padding(.horizontal, Space.l).frame(minHeight: 48).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.surface, in: .corner(.card))
                }
                .padding(Space.l)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle(c.title).navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct SessionDetail: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let session: Session
    @State private var confirm = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xxl) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(session.title).font(.display(.title))
                    Text("\(session.day.friendly), \(Fmt.duration(Int((session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt)) / 60 * 60))").foregroundStyle(.inkSoft)
                    if let n = session.note { Text(n).padding(.top, Space.xs) }
                }
                .padding(.horizontal, Space.xs)
                ForEach(session.blocks) { b in
                    VStack(alignment: .leading, spacing: Space.m) {
                        SectionTitle(b.title)
                        VStack(alignment: .leading, spacing: Space.l) {
                            ForEach(b.exercises) { e in
                                VStack(alignment: .leading, spacing: Space.s) {
                                    Text(e.name).font(.ui(.headline))
                                    ForEach(e.sets) { s in
                                        HStack(spacing: Space.s) {
                                            OutcomeMark(outcome: s.status == .done ? .kept(1) : s.status == .missed ? .honestMiss : .unlogged, size: 12)
                                            Text(s.summary).monospacedDigit().foregroundStyle(s.status == .done ? .ink : .inkSoft)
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
            .padding(Space.l)
        }
        .background(Color.canvas.ignoresSafeArea())
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Delete workout", systemImage: "trash") { confirm = true } } }
        .confirmationDialog("Delete this workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { app.store.deleteSession(session.id); dismiss() }
        } message: { Text("The sets are gone for good. The promise stays as logged.") }
    }
}
