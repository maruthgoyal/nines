import Foundation

/// The road in weeks: how much was planned, done, missed and left open, by promise.
/// The card, the screen, VoiceOver and the coach all read these same numbers.
struct RoadWeeks: Equatable {
    /// Seconds, unless something has no time at all. Then everything counts as one each, so weeks can be compared.
    enum Measure: Equatable { case time, sessions }

    /// One promise in one week. Excused and paused days are in none of it.
    struct Part: Equatable, Identifiable {
        var id: String
        var title: String
        var cloth: Cloth
        var planned = 0.0, done = 0.0, missed = 0.0, unlogged = 0.0, open = 0.0
        /// Some of it was worked out from their usual pace.
        var isAbout = false
        /// How tall it stands: what was done, and what wasn't or hasn't been yet.
        var total: Double { done + missed + unlogged + open }
    }

    struct Week: Equatable, Identifiable {
        var id: String { start.key }
        var start: Day
        var parts: [Part]
        var events: [Road.Event]
        var stretch: Road.Stretch?
        /// Which week of the stretch this is, from 1.
        var number: Int?

        var end: Day { start.adding(6) }
        var total: Double { parts.reduce(0) { $0 + $1.total } }
        func contains(_ d: Day) -> Bool { start <= d && d <= end }
    }

    var measure = Measure.time
    var weeks: [Week] = []
    /// The week today is in, when the road has begun and isn't over.
    var now: Int?
    /// One scale for every week.
    var tallest: Double { weeks.map(\.total).max() ?? 0 }
    var today: Day

    @MainActor
    init(_ store: Store, today: Day = .today, firstWeekday: Int = Calendar.autoupdatingCurrent.firstWeekday) {
        self.today = today
        guard let plan = store.plan, let span = Self.span(plan) else { return }
        // Apple counts from Sunday, a Day from Monday.
        let first = (firstWeekday + 5) % 7 + 1
        func week(_ d: Day) -> Day { d.adding(-((d.weekday - first + 7) % 7)) }
        let starts = sequence(first: week(span.lowerBound)) { $0.adding(7) }.prefix { $0 <= span.upperBound }
        guard let begin = starts.first(where: { _ in true }) else { return }
        let count = begin.days(until: week(span.upperBound)) / 7 + 1, last = begin.adding(count * 7 - 1)

        struct Piece { var week: Int, promise: Int, seconds: Double?, about: Bool, done: Double?, outcome: Occurrence.Outcome }
        let engine = store.engine(today: today)
        var pieces: [Piece] = []
        for (i, c) in plan.commitments.enumerated() {
            for o in engine.occurrences(of: c, in: begin...last) where o.outcome != .excused {
                let session = plan.planned(c.id, on: o.day)
                guard c.isWorkout || session?.outlineWorkout != nil || session?.workoutID != nil else { continue }
                let entry = store.entry(c.id, on: o.day), sport = store.sport(of: c, on: o.day)
                func worked(_ meters: Double?) -> Double? { meters.flatMap { m in sport.flatMap { store.pace($0, today: today) }.map { $0 * m } } }
                let stated = session?.seconds.map(Double.init), minutes = store.workout(for: c, on: o.day)?.minutes.map { Double($0 * 60) }
                let planned = stated ?? worked(session?.meters) ?? minutes
                let logged = entry?.seconds.map(Double.init) ?? worked(entry?.meters)
                pieces.append(.init(week: begin.days(until: o.day) / 7, promise: i, seconds: planned ?? logged, about: stated == nil && session?.meters != nil && planned != nil || entry?.seconds == nil && entry?.meters != nil && logged != nil, done: logged, outcome: o.outcome))
            }
        }
        measure = pieces.contains { $0.seconds == nil } ? .sessions : .time
        let road = plan.road ?? Road()
        weeks = (0..<count).map { n in
            let start = begin.adding(n * 7), days = start...start.adding(6)
            let mine = Dictionary(grouping: pieces.filter { $0.week == n }, by: \.promise)
            let parts = mine.keys.sorted().map { i -> Part in
                let c = plan.commitments[i]
                var p = Part(id: c.id, title: c.title, cloth: c.cloth ?? .teal)
                for x in mine[i]! {
                    let whole = measure == .time ? x.seconds! : 1
                    p.planned += whole
                    p.isAbout = p.isAbout || (measure == .time && x.about)
                    switch x.outcome {
                    case .kept(let f):
                        p.done += measure == .time ? x.done ?? whole * f : f
                        // What a part-kept one left undone. A long one that was kept can't be missed as well.
                        p.missed += whole * (1 - f)
                    case .honestMiss: p.missed += whole
                    case .unlogged: p.unlogged += whole
                    case .pending: p.open += whole
                    case .excused: break
                    }
                }
                return p
            }
            // The stretch they're in now, or else the one with most of the week.
            func overlap(_ s: Road.Stretch) -> Int { max(0, max(s.from, start).days(until: min(s.to, start.adding(6))) + 1) }
            let stretch = (days.contains(today) ? road.stretch(on: today) : nil) ?? road.stretches.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) }
            let at = days.contains(today) && stretch.map { $0.from <= today && today <= $0.to } == true ? today : stretch.map { max($0.from, start) }
            return Week(start: start, parts: parts, events: road.events.filter { days.contains($0.day) }.sorted { $0.day < $1.day }, stretch: stretch, number: at.flatMap { stretch?.week(on: $0) })
        }
        now = weeks.firstIndex { $0.contains(today) }
    }

    /// No more than `most` weeks, with today among them.
    func around(_ most: Int) -> RoadWeeks {
        guard weeks.count > most else { return self }
        let at = now ?? (weeks[0].start > today ? 0 : weeks.count - 1), from = min(max(0, at - most / 2), weeks.count - most)
        var out = self
        out.weeks = Array(weeks[from..<from + most])
        out.now = now.map { $0 - from }
        return out
    }

    /// From the first thing on the road to the last. Planned sessions alone aren't a road.
    static func span(_ plan: Plan) -> ClosedRange<Day>? {
        guard let road = plan.road, !road.isEmpty else { return nil }
        let days = road.events.map(\.day) + road.stretches.flatMap { [$0.from, $0.to] } + (plan.sessions ?? []).map(\.day)
        return days.min()!...days.max()!
    }
}

extension Store {
    /// The one sport a promise is that day, if it's only one.
    func sport(of c: Commitment, on day: Day) -> String? {
        if let s = plan?.planned(c.id, on: day)?.sport { return s }
        let all = Set((workout(for: c, on: day)?.exercises ?? []).compactMap(\.sport))
        return all.count == 1 ? all.first : nil
    }

    /// Seconds for a meter, from their last ten efforts in a sport that have both, up to three months back.
    func pace(_ sport: String, today: Day = .today) -> Double? {
        let all = entries.values.filter { $0.day <= today && $0.day > today.adding(-90) && ($0.meters ?? 0) > 0 && ($0.seconds ?? 0) > 0 }.sorted { $0.day > $1.day }
        let mine = all.lazy.filter { e in self.commitment(e.commitmentID).flatMap { self.sport(of: $0, on: e.day) }.map { Sport.same($0, sport) } == true }.prefix(10)
        let meters = mine.reduce(0) { $0 + $1.meters! }
        return meters > 0 ? mine.reduce(0) { $0 + Double($1.seconds!) } / meters : nil
    }
}
