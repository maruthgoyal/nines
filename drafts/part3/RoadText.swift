import Foundation

/// The road in words. One place, so the card, the screen and VoiceOver say the same.
extension Road {
    var lastDay: Day? { (events.map(\.day) + stretches.map(\.to)).max() }
    /// It stays a week after its last day, then leaves Plan.
    func isShown(on day: Day) -> Bool { lastDay.map { $0.adding(7) >= day } ?? false }

    /// The big words on the card, and the line under them.
    func words(on day: Day) -> (name: String, line: String) {
        let now = stretch(on: day), next = nextEvent(from: day)
        let place = now.map { "week \($0.week(on: day)) of \($0.weeks)" }
        if let next {
            let left = day.days(until: next.day)
            guard left > 1 else { return (next.title.label(Limit.name), left == 0 ? "Today" : "Tomorrow") }
            return (next.title.label(Limit.name), "\(left) days to go" + (now.map { ". \($0.title.label(Limit.name)), \(place!)" } ?? ""))
        }
        if let now { return (now.title.label(Limit.name), place!.capitalizedFirst) }
        if let s = stretches.filter({ $0.from > day }).min(by: { $0.from < $1.from }) { return ("Your road", "Next: \(s.title.label(Limit.name)), starts \(s.from.date.formatted(.dateTime.month(.abbreviated).day()))") }
        // Behind them, for a few days more.
        let last = events.max { $0.day < $1.day }, end = stretches.max { $0.to < $1.to }
        if let last, last.day >= end?.to ?? last.day { let ago = last.day.days(until: day); return (last.title.label(Limit.name), ago == 1 ? "Yesterday" : "\(ago) days ago") }
        return (end?.title.label(Limit.name) ?? "Your road", "Finished")
    }
}

extension RoadWeeks {
    /// "1 h 35 of 4 h 50", "30 of 60 min", "3 of 5". Only what's planned for weeks that are still to come.
    func amount(_ p: Part, in w: Week) -> String {
        let ahead = w.start > today, about = p.isAbout ? "about " : ""
        guard measure == .time else { return ahead ? "\(Fmt.number(p.planned))" : "\(Fmt.number(p.done)) of \(Fmt.number(p.planned))" }
        let done = Self.minutes(p.done), planned = Self.minutes(p.planned)
        if ahead { return about + Self.long(planned) }
        return planned <= 90 && done <= 90 ? "\(about)\(done) of \(planned) min" : "\(about)\(Self.long(done)) of \(Self.long(planned))"
    }
    /// The same for VoiceOver, in whole words.
    func spoken(_ p: Part, in w: Week) -> String {
        let ahead = w.start > today, about = p.isAbout ? "about " : ""
        func say(_ v: Double) -> String {
            guard measure == .time else { return Fmt.number(v) }
            let m = Self.minutes(v), h = m / 60, rest = m % 60
            return [h > 0 ? "\(h) hour\(h == 1 ? "" : "s")" : nil, rest > 0 || h == 0 ? "\(rest) minute\(rest == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: " ")
        }
        return "\(p.title.label()) " + about + (ahead ? say(p.planned) : "\(say(p.done)) of \(say(p.planned))") + (measure == .sessions ? " sessions" : "")
    }
    func spoken(_ i: Int) -> String {
        let w = weeks[i]
        var out = ["Week \(i + 1) of \(weeks.count)" + (i == now ? ", this week" : "") + (w.stretch.map { ", \($0.title.label(Limit.name))" } ?? "")]
        out += w.events.map { "\($0.title.label(Limit.name)) on \($0.day.date.formatted(.dateTime.weekday(.wide)))" }
        out += w.parts.isEmpty ? ["Nothing planned"] : w.parts.map { spoken($0, in: w) }
        return out.joined(separator: ". ") + "."
    }
    func name(_ w: Week) -> String {
        if w.contains(today) { return "This week" }
        let f = Date.FormatStyle.dateTime.month(.abbreviated).day(), same = Calendar.current.isDate(w.start.date, equalTo: w.end.date, toGranularity: .month)
        return "\(w.start.date.formatted(f)) to \(same ? w.end.date.formatted(.dateTime.day()) : w.end.date.formatted(f))"
    }
    private static func minutes(_ s: Double) -> Int { Int((s / 60).rounded()) }
    private static func long(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)" }

    /// The training in a week, day by day.
    struct Item: Identifiable, Equatable {
        var id: String
        /// Nil when it can go on any day.
        var day: Day?
        var title: String
        var outline: String?
        var outcome: Occurrence.Outcome
        var promiseID: String
    }
    @MainActor
    func items(_ store: Store, in w: Week) -> [Item] {
        guard let plan = store.plan else { return [] }
        let engine = store.engine(today: today)
        var out: [Item] = [], any: [Item] = []
        for c in plan.commitments where w.parts.contains(where: { $0.id == c.id }) {
            var open = 0
            for o in engine.occurrences(of: c, in: w.start...w.end) where o.outcome != .excused {
                if o.outcome == .pending, case .timesPerWeek? = c.schedule(on: o.day) { open += 1; continue }
                let s = plan.planned(c.id, on: o.day), work = store.workout(for: c, on: o.day)
                out.append(.init(id: o.id, day: o.day, title: (s?.title ?? work?.title ?? c.title).label(), outline: s?.outline ?? work?.minutes.map { Fmt.duration($0 * 60) }, outcome: o.outcome, promiseID: c.id))
            }
            if open > 0 {
                let work = store.workout(for: c, on: max(today, w.start))
                any.append(.init(id: "\(c.id)@any", title: (work?.title ?? c.title).label(), outline: [work?.minutes.map { Fmt.duration($0 * 60) }, open == 1 ? "once more, any day" : "\(open) times, any day"].compactMap { $0 }.joined(separator: ", "), outcome: .pending, promiseID: c.id))
            }
        }
        return out.sorted { $0.day! < $1.day! } + any
    }
}
