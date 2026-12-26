import Foundation

/// A stretch of days they were reliable for, sewn into one picture.
struct Milestone: Codable, Equatable, Identifiable {
    /// The big ones come once a year. The month comes back every month.
    enum Kind: String, Codable, CaseIterable {
        case week, twoWeeks, month, quarter, half, year
        var days: Int { switch self { case .week: 7; case .twoWeeks: 14; case .month: 30; case .quarter: 90; case .half: 180; case .year: 365 } }
        var isBig: Bool { days >= 90 }
    }

    /// Something that came of it, over the same days.
    struct Win: Codable, Equatable, Identifiable {
        var id: String { label }
        var label: String
        var from: String?
        var to: String
        /// About their body, so it's left out of the shared picture unless they put it in.
        var isBody = false
        var spoken: String { from.map { "\(label), from \($0) to \(to)" } ?? "\(label), \(to)" }
    }

    var id = newID()
    var kind: Kind
    /// Which month or which year it is. The others count years.
    var number: Int
    /// Which of the monthly pictures, counting only those they've had.
    var picture = 0
    /// Its last day.
    var day: Day
    /// One for each day, oldest first. See `Patch`.
    var patches: [String]
    var kept: Double
    var due: Int
    var wins: [Win] = []
    /// It took the place of that month's own quilt.
    var isMonth = false
    var seen = false

    var rate: Double { due > 0 ? kept / Double(due) : 0 }
    var design: QuiltDesign { Self.design(kind, picture) }
    var title: String { Self.title(kind, number) }

    static func design(_ kind: Kind, _ picture: Int) -> QuiltDesign {
        switch kind {
        case .week: .bars
        case .twoWeeks: .housetop
        case .month: QuiltDesign.months[picture % QuiltDesign.months.count]
        case .quarter: .ninePatch
        case .half: .logCabin
        case .year: .sunshine
        }
    }

    static func title(_ kind: Kind, _ number: Int) -> String {
        switch kind {
        case .week: "1 week"
        case .twoWeeks: "2 weeks"
        case .month: number == 1 ? "1 month" : "Month \(number)"
        case .quarter: number == 1 ? "3 months" : "3 more months"
        case .half: number == 1 ? "6 months" : "6 more months"
        case .year: number == 1 ? "1 year" : "\(number) years"
        }
    }
}

/// What one day looks like in a big quilt.
enum Patch: Equatable {
    /// The cloths of what was kept.
    case kept([Cloth])
    /// Promises were due and none was kept, and they said so.
    case missed
    /// Nobody said anything.
    case blank
    /// Nothing was due.
    case rest

    init(_ pieces: [(cloth: Cloth, outcome: Occurrence.Outcome)]) {
        let kept = pieces.compactMap { p -> Cloth? in if case .kept(let f) = p.outcome, f > 0 { p.cloth } else { nil } }
        self = !kept.isEmpty ? .kept(kept) : pieces.contains { $0.outcome == .honestMiss } ? .missed : pieces.contains { $0.outcome == .unlogged } ? .blank : .rest
    }

    /// A letter for each cloth, or a mark. A year of these is short enough to save as it is.
    var code: String {
        switch self {
        case .kept(let c): String(c.map { Character(UnicodeScalar(97 + UInt8(Cloth.allCases.firstIndex(of: $0)!))) })
        case .missed: "-"
        case .blank: "."
        case .rest: "_"
        }
    }
    init(code: String) {
        switch code {
        case "-": self = .missed
        case ".": self = .blank
        default:
            let c = code.utf8.compactMap { b -> Cloth? in let i = Int(b) - 97; return Cloth.allCases.indices.contains(i) ? Cloth.allCases[i] : nil }
            self = c.isEmpty ? .rest : .kept(c)
        }
    }
}

/// When a quilt is finished: the last so many days were kept at their own target. A miss doesn't start anything over,
/// it only weighs on the days it's part of. Finished quilts are theirs for good.
struct MilestoneRules {
    /// What was due and kept on each day, from the first day anything was.
    let start: Day
    let days: [Reliability]
    let target: Double
    var done: [Milestone]

    /// Whether the days that end at `i` are good enough.
    func passes(_ n: Int, endingAt i: Int) -> Bool {
        let r = sum(n, endingAt: i)
        // A week off isn't a week of anything.
        guard i + 1 >= n, r.due >= 3, r.due * 14 >= n, let rate = r.rate else { return false }
        return rate >= target - 1e-9
    }
    func sum(_ n: Int, endingAt i: Int) -> Reliability {
        var out = Reliability()
        // On the day a quilt is finished, the next one has no days yet.
        guard i >= 0, n > 0 else { return out }
        for r in days[max(0, i + 1 - n)...i] { out.due += r.due; out.kept += r.kept }
        return out
    }

    private func index(_ m: Milestone) -> Int { start.days(until: m.day) }
    /// Days of the running year, which starts over with each year's quilt.
    private func since(_ m: Milestone?, _ i: Int) -> Int { i - (m.map(index) ?? -1) }
    private var cycle: [Milestone] { done.lastIndex { $0.kind == .year }.map { Array(done[($0 + 1)...]) } ?? done }

    /// How many days `kind` still needs on day `i`, going by the calendar alone. Nil when it isn't up.
    func wait(_ kind: Milestone.Kind, at i: Int) -> Int? {
        let passed: Int
        switch kind {
        case .week, .twoWeeks:
            guard !done.contains(where: { $0.kind.days >= kind.days }) else { return nil }
            passed = i + 1
        case .month: passed = since(done.last { $0.isMonth }, i)
        case .quarter, .half, .year:
            guard !cycle.contains(where: { $0.kind.isBig && $0.kind.days >= kind.days }) else { return nil }
            passed = since(done.last { $0.kind == .year }, i)
        }
        return max(0, kind.days - passed)
    }

    func number(_ kind: Milestone.Kind) -> Int { (kind == .month ? done.count(where: \.isMonth) : done.count { $0.kind == kind }) + 1 }

    var picture: Int { done.count { $0.kind == .month } }

    /// What's finished on day `i`, the biggest only.
    func reached(at i: Int) -> (kind: Milestone.Kind, number: Int, isMonth: Bool)? {
        guard let kind = Milestone.Kind.allCases.last(where: { wait($0, at: i) == 0 && passes($0.days, endingAt: i) }) else { return nil }
        // A big one close to the month's own is that month's too, or there'd be two in a few days.
        return (kind, number(kind), kind == .month || (kind.isBig && since(done.last { $0.isMonth }, i) >= 15))
    }

    /// What they're sewing now, on day `i`.
    func next(at i: Int) -> (kind: Milestone.Kind, wait: Int) {
        let all = Milestone.Kind.allCases.compactMap { k in wait(k, at: i).map { (kind: k, wait: $0) } }
        // Of those waiting only for better days, the smallest is closest.
        return all.first { $0.wait == 0 } ?? all.reversed().min { $0.wait < $1.wait }!
    }
}

/// The quilt they're working on.
struct QuiltInProgress: Equatable {
    var kind: Milestone.Kind
    var number: Int
    var picture = 0
    /// The days sewn so far, oldest first.
    var patches: [String]
    var wait: Int
    /// Over the days it's made of. Nil before anything was due.
    var rate: Double?
    var target: Double

    var design: QuiltDesign { Milestone.design(kind, picture) }
    var title: String { Milestone.title(kind, number) }
    var isBehind: Bool { rate.map { $0 < target - 1e-9 } ?? false }
    var line: String {
        if wait == 0 { return rate == nil || !isBehind ? "Almost there. Keep what's due." : "You're at \(Fmt.percent(rate!)). It's done at \(Fmt.percent(target))." }
        let left = "\(wait) day\(wait == 1 ? "" : "s") to go"
        return isBehind ? "\(left). You're at \(Fmt.percent(rate!)), and it takes \(Fmt.percent(target))." : "\(left) at \(Fmt.percent(target)) or better."
    }
}

extension Store {
    private struct Sewn { var rules: MilestoneRules, patches: [Patch], last: Int }

    /// Every day since the quilt began. Today only counts once nothing on it is open.
    private func sewn(today: Day) -> Sewn? {
        // Nothing looks back further than a year, and a long history shouldn't slow the screen down.
        guard let start = quiltStart(today: today).map({ max($0, today.adding(-800)) }) else { return nil }
        let cloths = Dictionary(commitments.map { ($0.id, $0.cloth ?? .teal) }, uniquingKeysWith: { a, _ in a })
        let byDay = Dictionary(grouping: engine(today: today).occurrences(in: start...today), by: \.day)
        var days: [Reliability] = [], patches: [Patch] = [], d = start
        while d <= today {
            let all = byDay[d] ?? []
            if d == today, all.contains(where: { $0.outcome == .pending }) { break }
            days.append(Reliability(all))
            patches.append(Patch(all.map { (cloths[$0.commitmentID] ?? .teal, $0.outcome) }))
            d = d.adding(1)
        }
        return Sewn(rules: MilestoneRules(start: start, days: days, target: profile.reliabilityTarget, done: milestones), patches: patches, last: days.count - 1)
    }

    /// Finishes whatever quilts are due, and saves them. The first look goes over everything they've ever logged, so only the newest is still to be shown.
    @discardableResult
    func sewMilestones(today: Day = .today) -> [Milestone] {
        guard var s = sewn(today: today), s.last >= 6 else { return [] }
        let first = milestones.last.map { s.rules.start.days(until: $0.day) + 1 } ?? 6
        var new: [Milestone] = []
        for i in stride(from: max(6, first), through: s.last, by: 1) {
            guard let r = s.rules.reached(at: i) else { continue }
            let n = r.kind.days, sum = s.rules.sum(n, endingAt: i), day = s.rules.start.adding(i)
            // Two phones that finish the same quilt save it as one.
            let m = Milestone(id: "\(r.kind.rawValue)-\(day.key)", kind: r.kind, number: r.number, picture: r.kind == .month ? s.rules.picture : 0, day: day, patches: s.patches[(i + 1 - n)...i].map(\.code), kept: sum.kept, due: sum.due, wins: wins(from: day.adding(1 - n), to: day), isMonth: r.isMonth)
            s.rules.done.append(m)
            new.append(m)
        }
        guard !new.isEmpty else { return [] }
        for i in new.indices.dropLast() { new[i].seen = true }
        for i in milestones.indices where !milestones[i].seen { milestones[i].seen = true; save(milestones[i]) }
        new.forEach(save)
        milestones += new
        return new
    }

    func sawMilestones() {
        for i in milestones.indices where !milestones[i].seen { milestones[i].seen = true; save(milestones[i]) }
    }
    private func save(_ m: Milestone) { records.put(.milestone, key: m.id, order: m.day.date.timeIntervalSince1970, m) }

    func quiltInProgress(today: Day = .today) -> QuiltInProgress? {
        guard planStart != nil else { return nil }
        guard let s = sewn(today: today), s.last >= 0 else { return .init(kind: .week, number: 1, patches: [], wait: 7, rate: nil, target: profile.reliabilityTarget) }
        let n = s.rules.next(at: s.last), count = min(s.last + 1, n.kind.days - n.wait)
        return .init(kind: n.kind, number: s.rules.number(n.kind), picture: n.kind == .month ? s.rules.picture : 0, patches: s.patches.suffix(count).map(\.code), wait: n.wait, rate: s.rules.sum(count, endingAt: s.last).rate, target: profile.reliabilityTarget)
    }

    // MARK: What came of it

    /// The best of what changed over those days: stronger, further, the body they said they wanted, then how much they did.
    func wins(from: Day, to: Day) -> [Milestone.Win] {
        let done = sessions.filter { !$0.isActive && $0.doneCount > 0 && $0.day >= from && $0.day <= to }.sorted { $0.startedAt < $1.startedAt }
        var out = Array(stronger(done).prefix(2)) + body(from: from, to: to).prefix(1)
        let outings = commitments.flatMap { c in entries.values.filter { $0.commitmentID == c.id && $0.day >= from && $0.day <= to } }.sorted { $0.day < $1.day }.compactMap(\.meters).filter { $0 >= 1000 }
        func far(_ m: Double) -> String { Fmt.distance(m, profile.distance) }
        if let first = outings.first, let most = outings.max() {
            if most > first * 1.05 { out.append(.init(label: "Longest distance", from: far(first), to: far(most))) }
            else if outings.count > 1 { out.append(.init(label: "Distance", to: far(outings.reduce(0, +)))) }
        }
        let trained = commitments.filter(\.isWorkout).reduce(0) { n, c in n + entries.values.count { $0.commitmentID == c.id && $0.credit > 0 && $0.day >= from && $0.day <= to } }
        let workouts = max(trained, done.count)
        if workouts > 0 { out.append(.init(label: "Workouts done", to: "\(workouts)")) }
        let unit = profile.weightUnit
        let sets = done.flatMap(\.steps).map(\.set).filter { $0.status == .done && ($0.weightUnit ?? unit) == unit }
        let moved = sets.reduce(0.0) { sum, s in
            let weight: Double = s.actualWeight ?? s.weight ?? 0, reps: Int = s.actualReps ?? s.reps ?? 0
            return sum + weight * Double(reps)
        }
        if moved >= 100 { out.append(.init(label: "Weight moved", to: Fmt.amount(moved.rounded(), unit))) }
        return Array(out.prefix(4))
    }

    /// Exercises that went up, the biggest step first: by weight, or by reps or time for those without one.
    private func stronger(_ done: [Session]) -> [Milestone.Win] {
        struct Best { var name: String, value: Double, unit: String }
        var all: [String: [Best]] = [:]
        for s in done {
            for e in s.blocks.filter({ !["warmup", "cooldown"].contains($0.role.lowercased().filter(\.isLetter)) }).flatMap(\.exercises) {
                let sets = e.sets.filter { $0.status == .done && $0.shownMeters == nil }
                let best: Best? = if let w = sets.filter({ ($0.actualWeight ?? $0.weight ?? 0) > 0 }).max(by: { ($0.actualWeight ?? $0.weight!) < ($1.actualWeight ?? $1.weight!) }) {
                    Best(name: e.name, value: w.actualWeight ?? w.weight!, unit: w.weightUnit ?? profile.weightUnit)
                } else if let r = sets.compactMap({ $0.actualReps ?? $0.reps }).max() { Best(name: e.name, value: Double(r), unit: "reps") }
                else if let t = sets.compactMap({ $0.actualSeconds ?? $0.seconds }).max() { Best(name: e.name, value: Double(t), unit: "") }
                else { nil }
                if let best { all[Drill.key(e.name), default: []].append(best) }
            }
        }
        return all.values.compactMap { b -> (gain: Double, win: Milestone.Win)? in
            // The better of the last two, so one light day doesn't hide a month of work.
            guard let a = b.first, let z = b.dropFirst().suffix(2).max(by: { $0.value < $1.value }), a.unit == z.unit, z.value > a.value, a.value > 0 else { return nil }
            func text(_ v: Double) -> String { a.unit.isEmpty ? Fmt.duration(Int(v)) : a.unit == "reps" ? "\(Int(v)) reps" : "\(PlateStack.weight(v)) \(a.unit)" }
            return (z.value / a.value, .init(label: z.name, from: text(a.value), to: text(z.value)))
        }
        .sorted { ($0.gain, $1.win.label) > ($1.gain, $0.win.label) }.map(\.win)
    }

    /// Only a change they said they're after. Nobody is cheered for losing weight they never meant to lose.
    private func body(from: Day, to: Day) -> [Milestone.Win] {
        let words = Set(profile.goals.flatMap { ($0.title + " " + ($0.why ?? "")).lowercased().split { !$0.isLetter }.map(String.init) })
        let down = !words.isDisjoint(with: ["lose", "losing", "loss", "lean", "leaner", "cut", "cutting", "slim", "slimmer", "drop", "trim", "shed", "fat", "lighter"])
        let up = !words.isDisjoint(with: ["gain", "gaining", "bulk", "bulking", "muscle", "mass", "bigger", "heavier"])
        let all = Dictionary(grouping: measurements.filter { let d = Day(containing: $0.at); return d >= from && d <= to }) { $0.name.lowercased() }
        func change(_ name: String, least: Double) -> (win: Milestone.Win, by: Double)? {
            guard let m = all[name], m.count > 1, let a = m.first, let z = m.last, a.unit == z.unit else { return nil }
            // Weight jumps about from day to day, so with enough of them it's the average at either end.
            let n = m.count >= 6 ? 3 : 1
            let x = m.prefix(n).reduce(0) { $0 + $1.value } / Double(n), y = m.suffix(n).reduce(0) { $0 + $1.value } / Double(n)
            guard abs(y - x) >= least else { return nil }
            return (.init(label: name.capitalizedFirst, from: Fmt.amount(x, a.unit), to: Fmt.amount(y, a.unit), isBody: true), y - x)
        }
        var out: [Milestone.Win] = []
        if up, let c = change("lean mass", least: 0.3) ?? change("muscle mass", least: 0.3), c.by > 0 { out.append(c.win) }
        if down, let c = change("body fat", least: 0.3), c.by < 0 { out.append(c.win) }
        // Someone who wants less fat and more muscle isn't after a heavier number.
        if let c = change("body weight", least: 0.5), down ? c.by < 0 : up && c.by > 0 { out.insert(c.win, at: 0) }
        return out
    }
}
