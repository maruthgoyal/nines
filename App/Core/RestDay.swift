import Foundation

// A day with nothing due: what's on the quilt, and what comes next.

extension Store {
    /// The day the first promise began. Days before it aren't rest, there was no plan.
    var planStart: Day? { commitments.compactMap { $0.phases.first?.from }.min() }

    /// The day the first promise came due, which is where their quilt starts. Nil until one does.
    /// Promises a new plan retired still count: their days are in the quilt.
    func quiltStart(today: Day = .today) -> Day? {
        guard var d = planStart else { return nil }
        while d <= today { if !pieces(on: d, today: today).isEmpty { return d }; d = d.adding(1) }
        return nil
    }

    /// The cloths on the rest-day quilt, a block for each day: what was really kept in the last 28 days, newest first.
    /// With nothing kept yet, the plan's own.
    func restCloths(today: Day = .today) -> [[Cloth]] {
        let kept = (0..<28).map { pieces(on: today.adding(-$0), today: today).compactMap { p -> Cloth? in
            if case .kept(let f) = p.outcome, f > 0 { p.cloth } else { nil }
        } }.filter { !$0.isEmpty }
        if !kept.isEmpty { return kept }
        let plan = commitments.filter { $0.isCurrent(today) }.map { $0.cloth ?? .teal }
        return plan.isEmpty ? [[.teal, .mustard, .pink], [.navy, .lilac, .sky]] : [plan]
    }

    /// Under "Nothing due today". Reads the same days Plan shows, so the two never disagree.
    func restLine(today: Day = .today) -> String {
        for n in 1...7 {
            let d = planDay(today.adding(n), today: today)
            // A run that falls on that day counts, also when no workout is attached.
            guard d.pieces.contains(where: \.commitment.isWorkout) else { continue }
            // Seven days on, its weekday is today's own name.
            let when = n == 1 ? "tomorrow" : n == 7 ? "in a week" : "on \(today.adding(n).date.formatted(.dateTime.weekday(.wide)))"
            return "Rest up. \(d.title) is next, \(when)."
        }
        return "Rest is part of it."
    }
}
