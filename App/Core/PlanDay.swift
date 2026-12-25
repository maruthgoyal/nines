import Foundation

/// A day to come on Plan: only what belongs to that day, and what to call it.
/// "Four times a week, whenever" belongs to the week, so it has a line of its own instead, see `WeekLine`.
struct PlanDay: Equatable {
    var pieces: [DayPiece] = []
    /// Promises with a workout set for this day.
    var set: Set<String> = []
    var workout: Workout?
    var title = "", detail = ""
    /// Nothing due and nothing still to find a day for.
    var isRest = false
}

/// What's left of a "so many times a week" promise in one week.
struct WeekLine: Equatable, Identifiable {
    var id: String { commitment.id }
    var commitment: Commitment
    var left: Int
    /// Some are done or have a day already.
    var isUnderWay: Bool

    var text: String {
        let times = isUnderWay ? "\(left) more time\(left == 1 ? "" : "s")" : left == 1 ? "once" : "\(left) times"
        return "\(commitment.title.label()) \(times), any day\(left == 1 ? "" : "s")"
    }
    /// What a tap starts typing to the coach.
    var ask: String { "pick days for \(commitment.isWorkout ? "my workouts" : commitment.title.label()): " }
}

extension Store {
    private func isAnyDay(_ c: Commitment, _ day: Day) -> Bool {
        guard case .timesPerWeek? = c.schedule(on: day) else { return false }
        return plan?.planned(c.id, on: day) == nil
    }

    func weekLine(_ c: Commitment, in week: Day, today: Day = .today) -> WeekLine? {
        let days = week.weekStart...week.weekStart.adding(6)
        let all = engine(today: today).occurrences(of: c, in: days)
        let left = all.count { $0.outcome == .pending && isAnyDay(c, $0.day) }
        guard left > 0 else { return nil }
        let begun = all.contains { o in
            if case .kept = o.outcome { return true }
            return o.outcome == .pending && !isAnyDay(c, o.day)
        }
        return WeekLine(commitment: c, left: left, isUnderWay: begun)
    }

    /// The lines above a day: one for each promise that counts for its week, when it's the first of the days shown there.
    func weekLines(above day: Day, in shown: [Day], today: Day = .today) -> [WeekLine] {
        guard day == shown.first(where: { $0.weekStart == day.weekStart }) else { return [] }
        let lines = commitments.compactMap { weekLine($0, in: day, today: today) }
        return lines.filter(\.commitment.isWorkout) + lines.filter { !$0.commitment.isWorkout }
    }

    func planDay(_ day: Day, today: Day = .today) -> PlanDay {
        var out = PlanDay(pieces: pieces(on: day, today: today).filter { $0.outcome != .pending || !isAnyDay($0.commitment, day) })
        let mine = out.pieces.map(\.commitment)
        out.set = Set(mine.filter { $0.isWorkout && (plan?.planned($0.id, on: day) != nil || workout(for: $0, on: day) != nil) }.map(\.id))
        let promises = "\(mine.count) promise\(mine.count == 1 ? "" : "s")", count = mine.isEmpty ? "Nothing due" : promises
        let train = mine.first { workout(for: $0, on: day) != nil } ?? mine.first { out.set.contains($0.id) } ?? mine.first(where: \.isWorkout)
        out.workout = train.flatMap { workout(for: $0, on: day) }
        if let train {
            let planned = plan?.planned(train.id, on: day)
            // With no workout to name, a promise that falls on this very day still says what it is, like Run.
            out.title = (planned?.title ?? out.workout?.title ?? train.title).label()
            out.detail = planned?.outline?.glance(Limit.line) ?? promises
            return out
        }
        let week = (0..<7).map(day.weekStart.adding)
        let trains = commitments.filter { c in c.isWorkout && week.contains { c.isActive(on: $0) } }
        if trains.isEmpty, let first = mine.first {
            // Nobody who doesn't train is told there's no workout.
            out.title = mine.count == 1 ? first.title.label() : promises
            out.detail = mine.count == 1 ? promises : "\(first.title.label()) and \(mine.count - 1) more"
        } else {
            let open = trains.contains { stillNeedsDays($0, in: day, today: today) }
            out.title = open ? "No workout set" : "Rest day"; out.isRest = !open && mine.isEmpty
            out.detail = count
        }
        return out
    }

    /// Whether that week still has workouts without a day, so an empty day isn't rest yet.
    private func stillNeedsDays(_ c: Commitment, in week: Day, today: Day) -> Bool {
        if weekLine(c, in: week, today: today) != nil { return true }
        // Planned day by day, and nobody has got to this week.
        guard c.plannedFrom != nil else { return false }
        return engine(today: today).occurrences(of: c, in: week.weekStart...week.weekStart.adding(6)).isEmpty
    }
}
