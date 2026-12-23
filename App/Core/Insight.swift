import Foundation

/// The most useful thing the last four weeks say: a promise that keeps slipping on the same weekday.
struct SlipPattern: Equatable {
    let commitmentID: String, title: String, weekday: Int
    let misses: Int, total: Int

    static func find(_ e: ReliabilityEngine) -> SlipPattern? {
        e.commitments.filter { $0.isCurrent(e.today) }.compactMap { c -> SlipPattern? in
            let missed = e.occurrences(of: c, in: e.window(28)).filter { o in
                switch o.outcome { case .honestMiss, .unlogged: true; default: false }
            }
            let days = Dictionary(grouping: missed, by: \.day.weekday)
            guard let worst = days.max(by: { ($0.value.count, $1.key) < ($1.value.count, $0.key) }), worst.value.count >= 2,
                  Double(worst.value.count) >= 0.6 * Double(missed.count) else { return nil }
            return .init(commitmentID: c.id, title: c.title, weekday: worst.key, misses: worst.value.count, total: missed.count)
        }
        .max { ($0.misses, $1.title) < ($1.misses, $0.title) }
    }
}

extension Store {
    /// Whether a plan change in the last week made this coming day different.
    func isChanged(_ day: Day, now: Date = .now) -> Bool {
        guard let plan, let old = planVersions.first(where: { $0.date > now.addingTimeInterval(-7 * 86400) })?.plan else { return false }
        func shape(_ p: Plan) -> ([String], [Workout]) {
            let ids = Set(ReliabilityEngine(commitments: p.commitments, entries: [LogEntry](), today: .today).occurrences(in: day...day).map(\.commitmentID))
            return (ids.sorted(), p.workouts.filter { w in p.commitments.contains { ids.contains($0.id) && $0.workoutID == w.id } })
        }
        let a = shape(old), b = shape(plan)
        return a.0 != b.0 || a.1 != b.1
    }
}

extension Day {
    /// 1 is Monday.
    static func fullName(weekday: Int) -> String { ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][weekday - 1] }
}
