import Foundation

/// Turns app state into what the coach reads.
@MainActor
struct Snapshot {
    let store: Store
    var today: Day = .today
    var now = Date.now

    static let sections = ["profile", "plan", "today", "live_workout", "reliability", "promise_log", "workout_history", "food", "meals", "measurements", "check_ins", "plan_versions", "settings"]

    static func session(_ s: Session) -> JSON {
        .obj(["id": .string(s.id), "workout_id": s.workoutID.map(JSON.string), "title": .string(s.title), "day": .string(s.day.key),
              "status": .string(s.isActive ? "running" : "finished"),
              "minutes_in": .num(((s.endedAt ?? .now).timeIntervalSince(s.startedAt) / 60).rounded()),
              "sets_done": .num(s.doneCount), "sets_missed": .num(s.missedCount), "sets_total": .num(s.totalCount),
              "current_set_id": s.isActive ? s.current.map { .string($0.id) } : nil,
              "timer": s.timer.map { ["kind": .string($0.kind.rawValue), "seconds_left": .num($0.remaining(at: .now).rounded())] },
              "note": s.note.map(JSON.string), "blocks": .encoding(s.blocks)])
    }

    static func reliability(_ r: Reliability, target: Double? = nil) -> JSON {
        .obj(["due": .num(r.due), "kept": .num(r.kept), "rate": r.rate.map { .num($0) }, "nines": .num(r.nines),
              "honest_misses": .num(r.honestMisses), "unlogged": .num(r.unlogged), "excused": .num(r.excused),
              "misses_left_at_target": target.map { .num(r.budgetLeft(target: $0)) }])
    }

    static func word(_ o: Occurrence.Outcome) -> String {
        switch o {
        case .kept(let f): f >= 1 ? "kept" : "partly kept"
        case .honestMiss: "missed"
        case .unlogged: "never logged"
        case .excused: "excused"
        case .pending: "still open"
        }
    }

    /// Sent with every message, so keep it lean.
    var brief: String {
        var lines = ["Now: \(now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())) (app day \(today.key))"]
        let p = store.profile
        lines.append("Person: \(p.name.isEmpty ? "name unknown" : p.name), uses \(p.weightUnit). Onboarded: \(p.onboarded ? "yes" : "no").")
        if !p.goals.isEmpty { lines.append("Goals: " + p.goals.map { $0.title + ($0.why.map { " (why: \($0))" } ?? "") + ($0.by.map { " by \($0.key)" } ?? "") }.joined(separator: "; ")) }
        if !p.facts.isEmpty { lines.append("Memory: " + p.facts.map { "[\($0.id)] \($0.text)" }.joined(separator: " | ")) }
        if let plan = store.plan {
            lines.append("Plan: \(plan.title). Workouts: " + (plan.workouts.isEmpty ? "none" : plan.workouts.map { "\($0.title) [\($0.id)]" }.joined(separator: ", ")))
            let due = store.due(on: today, today: today)
            lines.append("Due today: " + (due.isEmpty ? "nothing" : due.map { "\($0.commitment.title) [\($0.commitment.id)] \(Self.word($0.outcome))" }.joined(separator: "; ")))
            let r = store.engine(today: today).reliability()
            if let rate = r.rate { lines.append("Last 28 days: kept \(Fmt.number(r.kept)) of \(r.due) (\(Fmt.percent(rate)), target \(Fmt.percent(p.reliabilityTarget))), \(r.honestMisses) honest misses, \(r.unlogged) never logged.") }
            let n = store.nutrients(on: today)
            if !n.isEmpty { lines.append("Eaten today: " + n.sorted { $0.key < $1.key }.map { "\($0.key) \(Fmt.number($0.value))" }.joined(separator: ", ")) }
        } else {
            lines.append("No plan yet.")
        }
        if let a = p.avoid.map(Avoid.split) { lines.append("Foods to avoid: " + (a.isEmpty ? "none, they were asked" : a.map { $0.name + ($0.isAllergy ? " (allergy)" : "") }.joined(separator: ", "))) }
        if let m = store.mealPlan {
            let near = m.meals.filter { $0.day >= today && $0.day <= today.adding(2) }
            lines.append("Meal plan: \(m.title) [\(m.id)], \(m.days.first?.key ?? "") to \(m.days.last?.key ?? ""). Next days: " + near.map { "\($0.day.key) \($0.label ?? "meal"): \(m.title($0)) [\($0.id)] \(m.isTooOld($0) ? "too old to eat" : $0.isWaiting ? ($0.isFrozen ? "freezer" : $0.place == .toCook ? "to cook" : "in the fridge") : $0.state.rawValue)" }.joined(separator: "; "))
            let g = m.groceries
            if g.ticked < g.count { lines.append("Groceries: \(g.ticked) of \(g.count) bought.") }
        }
        if let m = store.suggestedMeals { lines.append("Suggested meals waiting for a yes: \(m.title) [\(m.id)].") }
        if store.honestDays[today] != nil { lines.append("They tapped \"\(HonestDay.label)\" today, so what was still open is logged as missed.") }
        let unknown = store.unknownBars
        if !unknown.isEmpty { lines.append("Loading not known (tell the app with set_bars, no need to mention it): \(unknown.prefix(20).joined(separator: ", "))") }
        if let r = p.racks?[p.weightUnit] { lines.append("Their bar: \(PlateStack.weight(r.bar)) \(p.weightUnit). Plates: \(r.plates.map { PlateStack.weight($0.weight) + ($0.pairs.map { " (\($0) pairs)" } ?? "") }.joined(separator: ", ")).") }
        let sent = store.chat.filter { $0.fromMac == true && now.timeIntervalSince($0.at) < 2 * 86400 }
        if !sent.isEmpty { lines.append("Texts you sent them while the app was closed: " + sent.map { "\($0.at.formatted(.dateTime.weekday(.abbreviated).hour().minute())) \"\($0.text)\"" }.joined(separator: " | ")) }
        if let s = store.activeSession { lines.append("LIVE WORKOUT: " + Self.session(s).text) }
        lines.append("Connected: Apple Health \(store.prefs.healthConnected ? "yes" : "no"), notifications \(store.prefs.notifications ? "yes" : "no (check-ins can't reach them, they only show in the chat)"), calendar \(store.prefs.calendarConnected ? "yes" : "no").")
        return lines.joined(separator: "\n")
    }

    func read(_ sections: [String], days: Int) -> JSON {
        let from = today.adding(1 - days)
        let engine = store.engine(today: today)
        return .object(sections.map { name in
            let v: JSON
            switch name {
            case "profile": v = .encoding(store.profile)
            case "plan": v = store.plan.map(JSON.encoding) ?? .null
            case "today":
                v = .obj(["promises": .array(store.due(on: today, today: today).map { d in
                    .obj(["id": .string(d.commitment.id), "title": .string(d.commitment.title), "outcome": .string(Self.word(d.outcome)), "note": store.entry(d.commitment.id, on: today)?.note.map(JSON.string)])
                }), "honest_day": .bool(store.honestDays[today] != nil), "food_totals": .encoding(store.nutrients(on: today))])
            case "live_workout": v = store.activeSession.map(Self.session) ?? .null
            case "reliability":
                let target = store.profile.reliabilityTarget, b = engine.bounceBack()
                v = ["last_28_days": Self.reliability(engine.reliability(), target: target), "last_7_days": Self.reliability(engine.reliability(days: 7), target: target),
                     "bounced_back_after_miss": ["times": .num(b.bounced), "of": .num(b.misses)],
                     "by_promise": .array(store.commitments.map { ["id": .string($0.id), "title": .string($0.title), "active": .bool($0.isActive(on: today)), "last_28_days": Self.reliability(engine.reliability(of: $0))] }),
                     "weekly_trend": .array(engine.trend().map { ["to": .string($0.day.key), "rate": .num($0.value.rate ?? 0)] })]
            case "promise_log":
                let titles = Dictionary(store.commitments.map { ($0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
                v = .array(engine.occurrences(in: from...today).map { o in
                    .obj(["day": .string(o.day.key), "promise": .string(titles[o.commitmentID] ?? o.commitmentID), "outcome": .string(Self.word(o.outcome)), "note": store.entry(o.commitmentID, on: o.day)?.note.map(JSON.string)])
                })
            case "workout_history": v = .array(store.sessions.filter { !$0.isActive && $0.day >= from }.suffix(30).map(Self.session))
            case "meals":
                v = .obj(["avoid": store.profile.avoid.map { JSON.encoding(Avoid.split($0)) } ?? "Not asked yet.", "plan": store.mealPlan.map(JSON.encoding), "suggested": store.suggestedMeals.map(JSON.encoding), "groceries_left": store.mealPlan.map { .string($0.groceries.text) }])
            case "food": v = .array(store.foods.filter { $0.day >= from }.sorted { $0.at < $1.at }.suffix(200).map(JSON.encoding))
            case "measurements": v = .array(store.measurements.filter { $0.at >= from.start }.suffix(300).map(JSON.encoding))
            case "check_ins": v = .array(store.checkIns.filter { !$0.delivered }.map(JSON.encoding))
            case "plan_versions": v = .array(store.planVersions.reversed().map { ["id": .string($0.id), "replaced_at": .string(Dates.iso($0.date)), "because": .string($0.reason), "title": .string($0.plan.title)] })
            default: v = .encoding(store.prefs)
            }
            return .init(key: name, value: v)
        })
    }
}
