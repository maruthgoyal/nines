import Foundation

/// One promise falling due on one day, and what came of it.
struct Occurrence: Equatable, Identifiable {
    enum Outcome: Equatable {
        case kept(Double)      // 0…1 credit
        case honestMiss        // you said so
        case unlogged          // the day passed in silence
        case excused           // life happened, agreed not to count
        case pending           // still time

        var isResolved: Bool { self != .pending && self != .excused }
    }
    var id: String { "\(commitmentID)@\(day.key)" }
    let commitmentID: String
    let day: Day
    let outcome: Outcome
}

/// Reliability is about what was in your control: promises kept over promises due.
/// Outcomes such as weight or strength never enter into it.
struct Reliability: Equatable {
    var due = 0
    var kept = 0.0
    var honestMisses = 0
    var unlogged = 0
    var excused = 0

    init(_ occurrences: some Sequence<Occurrence> = []) {
        for o in occurrences {
            switch o.outcome {
            case .kept(let f): due += 1; kept += f
            case .honestMiss: due += 1; honestMisses += 1
            case .unlogged: due += 1; unlogged += 1
            case .excused: excused += 1
            case .pending: break
            }
        }
    }

    var missed: Double { Double(due) - kept }
    var rate: Double? { due > 0 ? kept / Double(due) : nil }

    /// Share of due promises you put on the record either way. An honest miss
    /// costs the same reliability as silence, and earns this.
    var honesty: Double? { due > 0 ? Double(due - unlogged) / Double(due) : nil }

    /// 90% is one nine, 99% is two. A short perfect run can't claim more than its
    /// sample supports: nine for nine is one nine, ninety-nine for ninety-nine is two.
    var nines: Double {
        guard let rate else { return 0 }
        return max(0, -log10(max(1 - rate, 1 / Double(due + 1))))
    }

    /// Misses you can still afford at this target. Negative means over budget.
    func budgetLeft(target: Double) -> Double { (1 - target) * Double(due) - missed }

    /// Kept promises in a row, from here, needed to bring the rate up to the target.
    func keepsNeeded(for target: Double) -> Int {
        guard let rate, rate < target, target < 1 else { return 0 }
        return Int(((target * Double(due) - kept) / (1 - target) - 1e-9).rounded(.up))
    }
}

struct ReliabilityEngine {
    var commitments: [Commitment]
    var entries: [String: LogEntry]
    var today: Day

    init(commitments: [Commitment], entries: some Sequence<LogEntry>, today: Day = .today) {
        self.commitments = commitments
        self.entries = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        self.today = today
    }

    private func entry(_ c: Commitment, _ d: Day) -> LogEntry? { entries["\(c.id)@\(d.key)"] }

    func occurrences(in range: ClosedRange<Day>) -> [Occurrence] {
        commitments.flatMap { occurrences(of: $0, in: range) }.sorted { $0.day < $1.day }
    }

    func occurrences(of c: Commitment, in range: ClosedRange<Day>) -> [Occurrence] {
        guard let first = c.phases.first?.from else { return [] }
        var out: [Occurrence] = []
        var day = max(range.lowerBound, first)
        while day <= range.upperBound {
            switch c.schedule(on: day) {
            case .weekdays(let d)?: if d.contains(day.weekday) { out.append(fixed(c, day)) }
            case .everyDays(let n, let from)?:
                let gap = from.days(until: day)
                if gap >= 0, gap % n == 0 { out.append(fixed(c, day)) }
            case .dates(let d)?: if d.contains(day) { out.append(fixed(c, day)) }
            case .timesPerWeek(let n)?:
                // Solve each week once, on the first day of it that we visit.
                let week = flexible(c, times: n, weekStart: day.weekStart)
                let last = min(day.weekStart.adding(6), range.upperBound)
                out += week.filter { $0.day >= day && $0.day <= last }
                // Skip ahead, but stop where a different schedule takes over.
                var next = day.adding(1)
                while next <= last, c.schedule(on: next) == .timesPerWeek(n) { next = next.adding(1) }
                day = next
                continue
            case nil: break
            }
            day = day.adding(1)
        }
        return out
    }

    private func outcome(_ e: LogEntry) -> Occurrence.Outcome {
        switch e.status {
        case .kept, .partial: .kept(e.credit)
        case .missed: .honestMiss
        case .excused: .excused
        }
    }

    private func fixed(_ c: Commitment, _ day: Day) -> Occurrence {
        let o: Occurrence.Outcome = entry(c, day).map(outcome) ?? (day < today ? .unlogged : .pending)
        return .init(commitmentID: c.id, day: day, outcome: o)
    }

    /// "Three times a week, whenever": nothing is missed until the week can no longer fit it.
    private func flexible(_ c: Commitment, times: Int, weekStart: Day) -> [Occurrence] {
        let days = (0..<7).map(weekStart.adding).filter { c.schedule(on: $0) == .timesPerWeek(times) }
        let logged = days.compactMap { d in entry(c, d) }
        let excused = logged.filter { $0.status == .excused }
        let quota = max(0, min(times, days.count) - excused.count)

        let done = logged.filter { $0.credit > 0 }.sorted { $0.credit == $1.credit ? $0.day < $1.day : $0.credit > $1.credit }.prefix(quota)
        var out = done.map { Occurrence(commitmentID: c.id, day: $0.day, outcome: .kept($0.credit)) }
        out += excused.map { Occurrence(commitmentID: c.id, day: $0.day, outcome: .excused) }

        let need = quota - done.count
        let open = days.filter { $0 >= today && entry(c, $0) == nil }
        out += open.prefix(need).map { Occurrence(commitmentID: c.id, day: $0, outcome: .pending) }

        let lost = max(0, need - open.count)
        if lost > 0 {
            let past = days.filter { d in !done.contains { $0.day == d } && entry(c, d)?.status != .excused && (d < today || entry(c, d) != nil) }
            let honest = past.filter { entry(c, $0)?.status == .missed }
            let silent = past.filter { entry(c, $0) == nil }
            for d in (honest.reversed() + silent.reversed()).prefix(lost) {
                out.append(.init(commitmentID: c.id, day: d, outcome: honest.contains(d) ? .honestMiss : .unlogged))
            }
        }
        return out.sorted { $0.day < $1.day }
    }

    // MARK: Views on the data

    func window(_ days: Int, endingOn end: Day? = nil) -> ClosedRange<Day> {
        let end = end ?? today
        return end.adding(1 - days)...end
    }
    func reliability(days: Int = 28, endingOn end: Day? = nil) -> Reliability { Reliability(occurrences(in: window(days, endingOn: end))) }
    func reliability(of c: Commitment, days: Int = 28) -> Reliability { Reliability(occurrences(of: c, in: window(days))) }

    /// How often a miss was followed by keeping the very next one. Never miss twice.
    func bounceBack(days: Int = 56) -> (bounced: Int, misses: Int) {
        var bounced = 0, misses = 0
        for c in commitments {
            let run = occurrences(of: c, in: window(days)).filter(\.outcome.isResolved)
            for (a, b) in zip(run, run.dropFirst()) where a.outcome == .honestMiss || a.outcome == .unlogged {
                misses += 1
                if case .kept = b.outcome { bounced += 1 }
            }
        }
        return (bounced, misses)
    }

    /// Rolling 28-day reliability at the end of each of the last weeks. Weeks before any promise are left out.
    func trend(weeks: Int = 12) -> [(day: Day, value: Reliability)] {
        (0..<weeks).reversed().compactMap { w in
            let end = today.adding(-7 * w)
            let r = reliability(endingOn: end)
            return r.due > 0 ? (end, r) : nil
        }
    }

    func days(_ count: Int) -> [(day: Day, value: Reliability)] {
        let byDay = Dictionary(grouping: occurrences(in: window(count)), by: \.day)
        return (0..<count).map { i in
            let d = today.adding(i + 1 - count)
            return (d, Reliability(byDay[d] ?? []))
        }
    }
}
