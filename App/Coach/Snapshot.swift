import Foundation

/// Turns app state into what the coach reads.
@MainActor
struct Snapshot {
    let store: Store
    var today: Day = .today
    var now = Date.now

    static let sections = ["profile", "plan", "today", "calendar", "live_workout", "reliability", "milestones", "promise_log", "workout_history", "food", "meals", "measurements", "check_ins", "plan_versions", "settings"]

    static func session(_ s: Session) -> JSON {
        .obj(["id": .string(s.id), "workout_id": s.workoutID.map(JSON.string), "title": .string(s.title), "day": .string(s.day.key),
              "status": .string(s.isActive ? "running" : "finished"),
              "minutes_in": .num(((s.stoppedAt ?? .now).timeIntervalSince(s.startedAt) / 60).rounded()),
              "sets_done": .num(s.doneCount), "sets_missed": .num(s.missedCount), "sets_total": .num(s.totalCount),
              "current_set_id": s.isActive ? s.current.map { .string($0.id) } : nil,
              "current_set_starts_at_reps": s.isActive ? s.current.flatMap { s.shown($0).actualReps }.map { .num($0) } : nil,
              "timer": s.timer.map { $0.kind == .count ? ["kind": "count_up", "seconds_so_far": .num($0.elapsed(at: .now).rounded())] : ["kind": .string($0.kind.rawValue), "seconds_left": .num($0.remaining(at: .now).rounded())] },
              "note": s.note.map(JSON.string), "felt": s.felt.map(JSON.encoding), "blocks": .encoding(s.blocks.map(slim))])
    }

    /// Options by name only: the live workout goes along with every message.
    private struct Slim: Encodable {
        struct Option: Encodable { var id: String, label: String, when: String?, name: String }
        var exercise: Exercise, options: [Option]?
        enum CodingKeys: String, CodingKey { case options }
        func encode(to e: Encoder) throws {
            try exercise.encode(to: e)
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encodeIfPresent(options, forKey: .options)
        }
    }
    private struct SlimBlock: Encodable { var id: String, title: String, role: String, alternate: Bool, note: String?, exercises: [Slim] }
    private static func slim(_ b: Block) -> SlimBlock {
        SlimBlock(id: b.id, title: b.title, role: b.role, alternate: b.alternate, note: b.note, exercises: b.exercises.map { e in
            var plain = e
            plain.options = nil
            return Slim(exercise: plain, options: e.options.map { $0.map { .init(id: $0.id, label: $0.label, when: $0.when, name: $0.exercise.name) } })
        })
    }

    /// The next date, the stretch they're in, and the week ahead.
    private func ahead(_ plan: Plan) -> [String] {
        var out: [String] = []
        if let r = plan.road {
            let event = r.nextEvent(from: today).map { e in "\(e.title) [\(e.id)] on \(e.day.key), " + (e.day == today ? "today" : "in \(today.days(until: e.day)) days") }
            let stretch = r.stretch(on: today).map { "\($0.title) [\($0.id)], week \($0.week(on: today)) of \($0.weeks), until \($0.to.key)" }
            if event != nil || stretch != nil { out.append("Road: " + [stretch, event].compactMap { $0 }.joined(separator: ". Next: ")) }
        }
        let planned = plan.commitments.filter { $0.plannedFrom != nil && $0.isCurrent(today) }
        guard !planned.isEmpty else { return out }
        let sessions = (plan.sessions ?? []).filter { s in s.day >= today && planned.contains { $0.id == s.promiseID && $0.isActive(on: s.day) } }
        let week = sessions.filter { $0.day < today.adding(7) }
        out.append("Planned in the next 7 days: " + (week.isEmpty ? "nothing" : week.map { s in "\(s.day.key) \(s.title)\(s.outline.map { ", \($0)" } ?? "") [\(s.id)]" }.joined(separator: "; ")))
        for c in planned {
            let last = sessions.last { $0.promiseID == c.id }?.day
            if last.map({ today.days(until: $0) < 14 }) ?? true { out.append("\(c.title) [\(c.id)] is planned " + (last.map { "only until \($0.key)." } ?? "for no day from here on.")) }
        }
        return out
    }

    /// The road with what's planned and what came of it, `days` both ways.
    private func calendar(days: Int) -> JSON {
        guard let plan = store.plan else { return .null }
        let range = today.adding(-days)...today.adding(days), engine = store.engine(today: today)
        let sessions = (plan.sessions ?? []).filter { range.contains($0.day) }.map { s -> JSON in
            let c = store.commitment(s.promiseID), e = store.entry(s.promiseID, on: s.day)
            var j = JSON.encoding(s)
            let outcome = c.flatMap { engine.occurrences(of: $0, in: s.day...s.day).first?.outcome }
            j["outcome"] = .string(outcome.map(Self.word) ?? "skipped by a pause")
            if let v = e?.meters { j["done_meters"] = .num(v) }
            if let v = e?.seconds { j["done_seconds"] = .num(v) }
            if let v = e?.note { j["logged"] = .string(v) }
            return j
        }
        let all = RoadWeeks(store, today: today)
        func amount(_ v: Double) -> JSON { .num(all.measure == .time ? (v / 60).rounded() : (v * 10).rounded() / 10) }
        let weeks = all.weeks.filter { $0.end >= range.lowerBound && $0.start <= range.upperBound }.map { w -> JSON in
            .obj(["from": .string(w.start.key), "stretch": w.stretch.map { .string($0.title) }, "week_of_stretch": w.number.map { .num($0) }, "training": .array(w.parts.map { p in
                .obj(["promise": .string(p.title), "planned": amount(p.planned), "done": amount(p.done), "missed": amount(p.missed), "never_logged": amount(p.unlogged), "still_open": amount(p.open), "about": p.isAbout ? true : nil])
            })])
        }
        return .obj(["road": plan.road.map(JSON.encoding), "sessions": .array(sessions), "weeks": weeks.isEmpty ? nil : .array(weeks), "weeks_are_in": weeks.isEmpty ? nil : .string(all.measure == .time ? "minutes" : "sessions")])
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
        var lines = ["Now: \(Dates.forCoach(now, .dateTime.weekday(.wide).day().month(.wide).year())) (app day \(today.key))"]
        let p = store.profile
        lines.append("Person: \(p.name.isEmpty ? "name unknown" : p.name), uses \(p.weightUnit) and \(p.distance.rawValue). Onboarded: \(p.onboarded ? "yes" : "no").")
        if !p.goals.isEmpty { lines.append("Goals: " + p.goals.map { $0.title + ($0.why.map { " (why: \($0))" } ?? "") + ($0.by.map { " by \($0.key)" } ?? "") }.joined(separator: "; ")) }
        if !p.facts.isEmpty { lines.append("Memory: " + p.facts.map { "[\($0.id)] \($0.text)" }.joined(separator: " | ")) }
        if let plan = store.plan {
            lines.append("Plan: \(plan.title). Workouts: " + (plan.workouts.isEmpty ? "none" : plan.workouts.map { "\($0.title) [\($0.id)]" }.joined(separator: ", ")))
            lines += ahead(plan)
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
        if !sent.isEmpty { lines.append("Texts you sent them while the app was closed: " + sent.map { "\(Dates.forCoach($0.at, .dateTime.weekday(.abbreviated))) \"\($0.text)\"" }.joined(separator: " | ")) }
        if let s = store.activeSession { lines.append("LIVE WORKOUT: " + Self.session(s).text) }
        lines.append("Connected: Apple Health \(store.prefs.healthConnected ? "yes" : "no"), notifications \(store.prefs.notifications ? "yes" : "no (check-ins can't reach them, they only show in the chat)"), calendar \(store.prefs.calendarConnected ? "yes" : "no").")
        return lines.joined(separator: "\n")
    }

    private static let live = "LIVE WORKOUT: "
    private static func label(_ line: Substring) -> String { line.firstRange(of: ": ").map { String(line[..<$0.lowerBound]) } ?? String(line) }

    /// What's new in `brief` for someone who has seen an earlier one. Most of it stays the same from message to message, and a workout is long.
    static func changes(from old: String, to new: String) -> String {
        let before = old.split(separator: "\n"), after = new.split(separator: "\n"), known = Set(before), left = Set(after.map(label))
        // The time always goes along, also when two messages come in the same minute.
        var out = after.filter { !known.contains($0) || $0.hasPrefix("Now: ") }.map { line in
            guard line.hasPrefix(live), let was = before.first(where: { $0.hasPrefix(live) }), let small = changedWorkout(was.dropFirst(live.count), line.dropFirst(live.count)) else { return String(line) }
            return "LIVE WORKOUT, exercises that changed: " + small
        }
        let gone = before.map(label).filter { !left.contains($0) }
        if !gone.isEmpty { out.append("No longer so: " + gone.joined(separator: "; ")) }
        out.append("The rest is as it was.")
        return out.joined(separator: "\n")
    }

    /// The workout with only the exercises that changed. Nil when it's another workout, or exercises came, went or moved: then it's clearer whole.
    private static func changedWorkout(_ old: Substring, _ new: Substring) -> String? {
        guard let a = try? JSON(parsing: String(old)), var b = try? JSON(parsing: String(new)), a["id"] == b["id"], let was = a["blocks"]?.array, let now = b["blocks"]?.array else { return nil }
        func exercises(_ j: JSON) -> [JSON] { j["exercises"]?.array ?? [] }
        func shape(_ blocks: [JSON]) -> [[JSON?]] { blocks.map { b in [b["id"]] + exercises(b).map { $0["id"] } } }
        guard shape(was) == shape(now) else { return nil }
        b["blocks"] = .array(zip(was, now).compactMap { x, y in
            guard x != y else { return nil }
            var y = y
            y["exercises"] = .array(zip(exercises(x), exercises(y)).compactMap { $0 == $1 ? nil : $1 })
            return y
        })
        return b.text
    }

    func read(_ sections: [String], days: Int) -> JSON {
        let from = today.adding(1 - days)
        let engine = store.engine(today: today)
        return .object(sections.map { name in
            let v: JSON
            switch name {
            case "profile": v = .encoding(store.profile)
            // Months of sessions are in the calendar, a few weeks at a time.
            case "plan": v = store.plan.map { p in var p = p; p.sessions = nil; return JSON.encoding(p) } ?? .null
            case "calendar": v = calendar(days: days)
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
            case "milestones":
                v = .obj(["finished": .array(store.milestones.map { m in
                    .obj(["title": .string(m.title), "quilt": .string(m.design.name), "day": .string(m.day.key), "rate": .num(m.rate), "results": .array(m.wins.map { .string($0.spoken) })])
                }), "next": store.quiltInProgress(today: today).map { .obj(["title": .string($0.title), "quilt": .string($0.design.name), "days_to_go": .num($0.wait), "rate_so_far": $0.rate.map { .num($0) }, "rate_needed": .num($0.target)]) }])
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
