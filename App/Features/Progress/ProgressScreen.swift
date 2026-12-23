import Charts
import SwiftUI

/// What you control comes first and biggest. Results live at the bottom, on purpose.
struct ProgressScreen: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let e = app.store.engine(), r = e.reliability()
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if let rate = r.rate {
                        hero(r, rate)
                        VStack(alignment: .leading, spacing: 12) { SectionTitle("Last four weeks"); DayGrid(engine: e).card() }
                        habits(e, r)
                        VStack(alignment: .leading, spacing: 12) { SectionTitle("By promise"); promises(e) }
                        let trend = e.trend()
                        if trend.count > 2 { VStack(alignment: .leading, spacing: 12) { SectionTitle("Over time"); TrendChart(points: trend, target: app.store.profile.reliabilityTarget).card() } }
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Nothing to count yet").font(.display(.title))
                            Text("Keep your first promise and it shows up here.").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 4)
                    }
                    results
                    sessions
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
            }
            .background(Color.canvas.ignoresSafeArea())
            .navigationTitle("Progress").toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { PromiseDetail(id: $0) }
        }
    }

    private func hero(_ r: Reliability, _ rate: Double) -> some View {
        let target = app.store.profile.reliabilityTarget, left = r.budgetLeft(target: target)
        return VStack(alignment: .leading, spacing: 10) {
            NinesText(rate: rate, size: 88)
            Text("You kept \(Fmt.number(r.kept)) of \(r.due) promises in the last 28 days.").font(.title3)
            Group {
                if left >= 1 { Text("You can miss \(Int(left)) more and still hit \(Fmt.percent(target)).") }
                else if left >= 0 { Text("Right on your \(Fmt.percent(target)) target. No room for a miss.") }
                else {
                    let n = r.keepsNeeded(for: target)
                    Text("Keep the next \(n) and you're at \(Fmt.percent(target)).")
                }
            }
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private func habits(_ e: ReliabilityEngine, _ r: Reliability) -> some View {
        let b = e.bounceBack()
        return HStack(alignment: .top, spacing: 12) {
            stat(r.honesty.map(Fmt.percent) ?? "–", "Honest", "of days on the record, good or bad")
            stat(b.misses > 0 ? "\(b.bounced) of \(b.misses)" : "–", "Bounced back", "times you kept the next one after a miss")
        }
        .fixedSize(horizontal: false, vertical: true)
    }
    private func stat(_ v: String, _ t: String, _ d: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(v).font(.display(.title2)).monospacedDigit()
            Text(t).font(.subheadline.weight(.semibold)).padding(.top, 4)
            Text(d).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .card(16)
    }

    private func promises(_ e: ReliabilityEngine) -> some View {
        let rows = app.store.commitments.map { ($0, e.reliability(of: $0)) }.filter { $0.1.rate != nil }.sorted { $0.1.rate! < $1.1.rate! }
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.0.id) { i, x in
                if i > 0 { Divider().padding(.leading, 18) }
                NavigationLink(value: x.0.id) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(x.0.title).font(.headline)
                            Spacer()
                            Text(Fmt.percent(x.1.rate!)).font(.headline).monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        GeometryReader { g in
                            Capsule().fill(Color.raised)
                            Capsule().fill(Color.ember).frame(width: max(6, g.size.width * x.1.rate!))
                        }
                        .frame(height: 6).accessibilityHidden(true)
                    }
                    .padding(18).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
    }

    // MARK: Results

    @ViewBuilder private var results: some View {
        let groups = Dictionary(grouping: app.store.measurements, by: \.name).sorted { $0.value.count > $1.value.count }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Results")
                Text("These follow from the promises. Check in on them, don't chase them.").font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 4)
                VStack(spacing: 0) {
                    ForEach(Array(groups.prefix(8).enumerated()), id: \.element.key) { i, g in
                        if i > 0 { Divider().padding(.leading, 18) }
                        ResultRow(name: g.key, values: g.value)
                    }
                }
                .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
            }
        }
    }

    @ViewBuilder private var sessions: some View {
        let done = app.store.sessions.filter { !$0.isActive }.suffix(8).reversed()
        if !done.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Workouts done", detail: "\(app.store.sessions.filter { !$0.isActive }.count)")
                VStack(spacing: 0) {
                    ForEach(Array(done.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().padding(.leading, 18) }
                        NavigationLink { SessionDetail(session: s) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.title).font(.headline)
                                    Text(s.day.friendly).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text("\(s.doneCount) of \(s.totalCount) sets").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(18).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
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
        VStack(alignment: .leading, spacing: 14) {
            Grid(horizontalSpacing: 0, verticalSpacing: 10) {
                GridRow { ForEach(Day.weekdayNames, id: \.self) { Text($0.prefix(1)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity) } }
                ForEach(0..<4, id: \.self) { w in
                    GridRow { ForEach(0..<7, id: \.self) { d in cell(start.adding(w * 7 + d), days[start.adding(w * 7 + d)]) } }
                }
            }
            if let picked { detail(picked) } else { legend }
        }
        .animation(.snappy, value: picked)
    }

    private func cell(_ day: Day, _ r: Reliability?) -> some View {
        let future = day > .today, rate = r?.rate
        return Button { picked = picked == day ? nil : day; Haptics.soft() } label: {
            ZStack {
                if future { Circle().fill(Color.raised).frame(width: 6, height: 6) }
                else if let rate {
                    Circle().stroke(Color.raised, lineWidth: 5).padding(2.5)
                    if rate >= 1 { Circle().fill(Color.ember) }
                    else { Circle().trim(from: 0, to: rate).stroke(Color.ember, style: .init(lineWidth: 5, lineCap: .butt)).rotationEffect(.degrees(-90)).padding(2.5) }
                } else { Circle().stroke(Color.raised, lineWidth: 5).padding(2.5) }
            }
            .frame(width: 30, height: 30).padding(4)
            .overlay { if picked == day { Circle().strokeBorder(Color.primary, lineWidth: 2) } else if day == .today { Circle().strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1) } }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(future)
        .accessibilityLabel(day.friendly).accessibilityValue(rate.map { "\(Fmt.percent($0)) kept" } ?? "Nothing due")
    }

    private var legend: some View {
        Text("A full circle is a day you kept everything. Tap one to see it.").font(.footnote).foregroundStyle(.secondary)
    }

    private func detail(_ day: Day) -> some View {
        let due = app.store.due(on: day)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(day.friendly).font(.subheadline.weight(.semibold))
                if app.store.honestDays[day] != nil { Text("Honest day").font(.footnote).foregroundStyle(.secondary) }
            }
            if due.isEmpty { Text("Nothing was due.").font(.subheadline).foregroundStyle(.secondary) }
            ForEach(due, id: \.commitment.id) { d in
                Menu { LogMenu(commitment: d.commitment, day: day) } label: {
                    HStack(spacing: 10) {
                        OutcomeMark(outcome: d.outcome, size: 13)
                        Text(d.commitment.title).foregroundStyle(.primary)
                        Spacer()
                        Text(d.outcome.spoken).foregroundStyle(.secondary)
                    }
                    .font(.subheadline).frame(minHeight: 32).contentShape(.rect)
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
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Fmt.percent(shown.value.rate ?? 0)).font(.display(.title2)).monospacedDigit()
                Text("28 days to \(shown.day.date.formatted(.dateTime.day().month()))").font(.footnote).foregroundStyle(.secondary)
            }
            Chart {
                RuleMark(y: .value("Target", target)).foregroundStyle(Color.secondary.opacity(0.6)).lineStyle(.init(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading, spacing: 2) { Text("Target \(Fmt.percent(target))").font(.caption2).foregroundStyle(.secondary) }
                ForEach(points, id: \.day) { p in
                    LineMark(x: .value("Day", p.day.date), y: .value("Reliability", p.value.rate ?? 0)).foregroundStyle(Color.ember).lineStyle(.init(lineWidth: 2.5, lineCap: .round, lineJoin: .round)).interpolationMethod(.monotone)
                }
                if near != nil { RuleMark(x: .value("Day", shown.day.date)).foregroundStyle(Color.hairline) }
                PointMark(x: .value("Day", shown.day.date), y: .value("Reliability", shown.value.rate ?? 0)).foregroundStyle(Color.ember).symbolSize(90)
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
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name.capitalizedFirst).font(.headline)
                Text(values.count > 1 && abs(change) >= 0.05 ? "\(change > 0 ? "Up" : "Down") \(Fmt.number(abs(change))) \(last.unit) since \(first.at.formatted(.dateTime.day().month()))" : last.at.formatted(.dateTime.day().month()))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if values.count > 2 {
                let lo = values.map(\.value).min()!, hi = values.map(\.value).max()!, pad = max((hi - lo) * 0.2, 0.1)
                Chart(values) { v in LineMark(x: .value("Date", v.at), y: .value(name, v.value)).foregroundStyle(Color.secondary).lineStyle(.init(lineWidth: 2, lineCap: .round)) }
                    .chartXAxis(.hidden).chartYAxis(.hidden).chartYScale(domain: lo - pad...hi + pad).frame(width: 70, height: 30).accessibilityHidden(true)
            }
            Text("\(Fmt.number(last.value)) \(last.unit)").font(.headline).monospacedDigit()
        }
        .padding(18)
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
                VStack(alignment: .leading, spacing: 26) {
                    VStack(alignment: .leading, spacing: 8) {
                        NinesText(rate: r.rate ?? 0, size: 64)
                        Text("\(Fmt.number(r.kept)) of \(r.due) in the last 28 days").font(.title3)
                        Text([c.schedule(on: .today)?.label ?? "Paused", c.detail].compactMap { $0 }.joined(separator: ". ")).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 4)
                    if (r.rate ?? 1) < app.store.profile.reliabilityTarget {
                        Button("Make this easier to keep") { app.tab = .coach; app.coach.send("\"\(c.title)\" keeps slipping. How do we make it easier to keep?") }.buttonStyle(.quiet)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(past.enumerated()), id: \.element.id) { i, o in
                            if i > 0 { Divider().padding(.leading, 46) }
                            Menu { LogMenu(commitment: c, day: o.day) } label: {
                                HStack(spacing: 14) {
                                    OutcomeMark(outcome: o.outcome, size: 14)
                                    Text(o.day.friendly).foregroundStyle(.primary)
                                    Spacer()
                                    Text(o.outcome.spoken).foregroundStyle(.secondary)
                                }
                                .font(.subheadline).padding(.horizontal, 18).frame(minHeight: 48).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .background(Color.surface, in: .rect(cornerRadius: 24, style: .continuous))
                }
                .padding(16)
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
            VStack(alignment: .leading, spacing: 26) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.title).font(.display(.title))
                    Text("\(session.day.friendly), \(Fmt.duration(Int((session.endedAt ?? session.startedAt).timeIntervalSince(session.startedAt)) / 60 * 60))").foregroundStyle(.secondary)
                    if let n = session.note { Text(n).padding(.top, 6) }
                }
                .padding(.horizontal, 4)
                ForEach(session.blocks) { b in
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(b.title)
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(b.exercises) { e in
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(e.name).font(.headline)
                                    ForEach(e.sets) { s in
                                        HStack(spacing: 10) {
                                            OutcomeMark(outcome: s.status == .done ? .kept(1) : s.status == .missed ? .honestMiss : .unlogged, size: 12)
                                            Text(s.summary).monospacedDigit().foregroundStyle(s.status == .done ? .primary : .secondary)
                                        }
                                        .font(.subheadline).accessibilityElement(children: .combine)
                                    }
                                }
                            }
                        }
                        .card()
                    }
                }
            }
            .padding(16)
        }
        .background(Color.canvas.ignoresSafeArea())
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Delete workout", systemImage: "trash") { confirm = true } } }
        .confirmationDialog("Delete this workout?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { app.store.deleteSession(session.id); dismiss() }
        } message: { Text("The sets are gone for good. The promise stays as logged.") }
    }
}
