import Foundation

/// The most useful thing the last four weeks say: a promise that keeps slipping on the same weekday.
struct SlipPattern: Equatable {
    let commitmentID: String, title: String, weekday: Int
    let misses: Int, total: Int

    var headline: String { "\(Day.fullName(weekday: weekday))s are the weak spot" }
    var detail: String {
        let day = Day.fullName(weekday: weekday)
        let what = misses < total ? "\(misses) of \(total) misses on \(title) were \(day)s." : total == 1 ? "The one miss on \(title) was a \(day)." : total == 2 ? "Both misses on \(title) were \(day)s." : "All \(total) misses on \(title) were \(day)s."
        return "\(what) Want a \(day) default?"
    }

    static func find(_ e: ReliabilityEngine) -> SlipPattern? {
        e.commitments.filter { $0.isCurrent(e.today) }.compactMap { c -> SlipPattern? in
            let due = e.occurrences(of: c, in: e.window(28))
            // Only ever due on one weekday? Then that day proves nothing.
            guard Set(due.map(\.day.weekday)).count > 1 else { return nil }
            let missed = due.filter { o in
                switch o.outcome { case .honestMiss, .unlogged: true; default: false }
            }
            let days = Dictionary(grouping: missed, by: \.day.weekday)
            guard let worst = days.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), worst.value.count >= 2,
                  Double(worst.value.count) >= 0.6 * Double(missed.count) else { return nil }
            return .init(commitmentID: c.id, title: c.title.label(), weekday: worst.key, misses: worst.value.count, total: missed.count)
        }
        .max { ($0.misses, $1.title) < ($1.misses, $0.title) }
    }
}

extension Store {
    /// Whether a plan change in the last week made this coming day different.
    func isChanged(_ day: Day, now: Date = .now) -> Bool {
        guard let plan, let old = planVersions.first(where: { $0.date > now.addingTimeInterval(-7 * 86400) })?.plan else { return false }
        // Planning days that nobody had planned yet isn't changing them.
        let first = Set(plan.commitments.filter { c in c.plannedFrom != nil && !(old.sessions ?? []).contains { $0.promiseID == c.id && $0.day >= .today && $0.day <= Day.today.adding(7) } }.map(\.id))
        func shape(_ p: Plan) -> ([String], [Workout], [PlannedSession]) {
            let ids = Set(ReliabilityEngine(commitments: p.commitments, entries: [LogEntry](), today: .today).occurrences(in: day...day).map(\.commitmentID)).subtracting(first)
            let planned = (p.sessions ?? []).filter { $0.day == day && ids.contains($0.promiseID) }
            return (ids.sorted(), p.workouts.filter { w in planned.contains { $0.workoutID == w.id } || p.commitments.contains { c in ids.contains(c.id) && c.workoutID == w.id && !planned.contains { $0.promiseID == c.id } } }, planned)
        }
        let a = shape(old), b = shape(plan)
        return a.0 != b.0 || a.1 != b.1 || a.2 != b.2
    }
}

extension Day {
    /// 1 is Monday.
    static func fullName(weekday: Int) -> String { ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][weekday - 1] }
}
