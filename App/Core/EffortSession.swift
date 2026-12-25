import Foundation

// What a session needs for distances, long efforts and questions about how it went.

extension Session.Step {
    /// Counts up from Start to Done: anything with a distance, and long efforts of a sport. A pose or a plank counts down.
    var countsUp: Bool { self.set.reps == nil && !self.set.isOpenEnded && (self.set.meters != nil || (exercise.sport != nil && (self.set.seconds ?? 0) >= 600)) }
    /// One distance in the whole exercise, so the real one is worth asking for. Repeats don't ask.
    var asksHowFar: Bool { countsUp && self.set.meters != nil && exercise.sets.count == 1 }
}

extension Session {
    /// Starts whichever timer the current set needs.
    mutating func startTimer(now: Date = .now) {
        guard let c = current else { return }
        if c.countsUp { startCount(now: now) } else { startHold(now: now) }
    }

    /// The real distance of a set that's done. Nil means they don't know, which is never less.
    /// Where only a time was planned a distance is extra, and leaving it out says nothing.
    mutating func setEffort(_ setID: String, meters: Double?, unit: DistanceUnit? = nil, seconds: Int?) {
        _ = edit(setID) { s in
            s.actualMeters = meters; s.distanceUnknown = meters == nil && s.meters != nil ? true : nil
            if s.meters == nil, meters != nil, let unit { s.distanceUnit = unit }
            if let seconds { s.actualSeconds = seconds }
        }
        if howFar == setID { howFar = nil }
    }

    // MARK: Questions

    struct Question: Equatable, Identifiable {
        var id: String { q.id }
        let q: FeltQuestion
        /// Nil for the whole workout.
        let setID: String?
        let cloth: Cloth
    }

    private func isAsked(_ q: FeltQuestion) -> Bool { asked?.contains(q.id) == true }

    /// An exercise in all the versions they did it in. Its questions come once for all of them.
    private func parts(of e: Exercise) -> [Exercise] { blocks.flatMap(\.exercises).filter { $0.id == e.id || ($0.slot != nil && $0.slot == e.slot) } }

    /// What to ask in the rest after a set: once for each exercise, when its last set is done.
    func questions(after setID: String) -> [Question] {
        guard let s = step(setID), s.set.status == .done, !parts(of: s.exercise).contains(where: { $0.sets.contains { $0.status == .pending } }) else { return [] }
        return (s.exercise.ask ?? []).map { Question(q: $0, setID: setID, cloth: cloths[s.exercise.id] ?? .teal) }
    }
    /// What's left to ask at the end: exercises that had no rest to ask in, then the workout itself.
    var lastQuestions: [Question] {
        var seen = Set<String>()
        return blocks.flatMap(\.exercises).flatMap { e -> [Question] in
            // Of several versions, the last one they did asks.
            guard let e = parts(of: e).last(where: { $0.sets.contains { $0.status == .done } }), let last = e.sets.last(where: { $0.status == .done }) else { return [] }
            return (e.ask ?? []).filter { !isAsked($0) && seen.insert($0.id).inserted }.map { Question(q: $0, setID: last.id, cloth: cloths[e.id] ?? .teal) }
        } + (ask ?? []).map { Question(q: $0, setID: nil, cloth: cabin.centre.first?.cloth ?? .teal) }
    }

    /// Everything they said about how it felt.
    var saidFelt: [String] { steps.flatMap { s in (s.set.felt ?? []).map { "\(s.exercise.name): \($0.line)" } } + (felt ?? []).map(\.line) }

    /// The answer, if there is one. It's kept under the question's own id, so changing it changes that one.
    func answer(_ q: Question) -> Felt? { (q.setID.map { step($0)?.set.felt } ?? felt)?.first { $0.id == q.id } }

    /// A set was taken back, so the exercise isn't over: its questions come again with the last set. What they said unasked stays.
    mutating func reopen(_ e: Exercise) {
        let all = parts(of: e), ids = Set(all.flatMap { $0.ask ?? [] }.map(\.id))
        guard !ids.isEmpty else { return }
        asked?.removeAll { ids.contains($0) }
        for s in all.flatMap(\.sets) where s.felt?.contains(where: { ids.contains($0.id) }) == true {
            _ = edit(s.id) { $0.felt?.removeAll { ids.contains($0.id) }; if $0.felt?.isEmpty == true { $0.felt = nil } }
        }
    }

    /// Answered or skipped: it isn't asked again.
    mutating func close(_ ids: [String]) { asked = (asked ?? []) + ids.filter { asked?.contains($0) != true } }
}

extension Felt {
    /// "Left knee 3 of 10", "Energy, Fine"
    var line: String {
        let name = (place ?? what).capitalizedFirst
        return [score.map { "\(name) \(Fmt.number($0)) of 10" } ?? name, note].compactMap { $0 }.joined(separator: ", ")
    }
}

extension WorkSet {
    /// A number and its unit, apart: "26" and "km", "3:28" and "min".
    var distanceParts: (String, String)? {
        shownMeters.map { m in
            let u = distanceUnit ?? (m >= 1000 ? .km : .m)
            return (Fmt.number(m / u.meters), u.rawValue)
        }
    }
    var timeParts: (String, String)? {
        (actualSeconds ?? seconds).map { s in s >= 3600 ? (s % 60 == 0 ? String(format: "%d:%02d", s / 3600, s / 60 % 60) : Fmt.clock(s), "hours") : s % 60 == 0 ? ("\(s / 60)", "min") : s < 60 ? ("\(s)", "seconds") : (Fmt.clock(s), "min") }
    }
}

// MARK: - One unit throughout

extension Store {
    /// Kilometers or miles, whichever this workout already uses for the sport, or else the plan does, or else they do.
    func home(for sport: String?, in session: Session? = nil) -> DistanceUnit {
        // A long distance without a unit was planned in kilometers, and says so on the screen.
        func long(_ m: Double?, _ u: DistanceUnit?) -> DistanceUnit? { u == .km || u == .mi ? u : u == nil && (m ?? 0) >= 1000 ? .km : nil }
        func used(_ e: [Exercise]) -> [(sport: String?, unit: DistanceUnit)] { e.flatMap { e in e.sets.compactMap { s in long(s.meters, s.distanceUnit).map { (e.sport, $0) } } } }
        let here = used(session?.blocks.flatMap(\.exercises) ?? [])
        let planned = (plan?.sessions ?? []).compactMap { s in long(s.meters, s.distanceUnit).map { (sport: s.sport, unit: $0) } } + used(plan?.workouts.flatMap(\.exercises) ?? [])
        for all in [here, planned] {
            if let u = (all.first { a in sport.map { Sport.same($0, a.sport ?? "") } == true } ?? all.first)?.unit { return u }
        }
        return profile.distance
    }

    /// What a set's distance is asked for and shown in.
    func unit(of step: Session.Step, in session: Session) -> DistanceUnit {
        if let u = step.set.distanceUnit { return u }
        if let m = step.set.meters { return m >= 1000 ? .km : .m }
        let sport = step.exercise.sport ?? ""
        guard ["swimming", "rowing"].contains(where: { Sport.same($0, sport) }) else { return home(for: sport, in: session) }
        // In the water it's meters, or yards where the plan counts laps in them.
        let laps = (session.blocks.flatMap(\.exercises) + (plan?.workouts.flatMap(\.exercises) ?? [])).filter { Sport.same($0.sport ?? "", sport) }.flatMap(\.sets).map(\.distanceUnit) + (plan?.sessions ?? []).filter { Sport.same($0.sport ?? "", sport) }.map(\.distanceUnit)
        return laps.contains(.yd) ? .yd : .m
    }
}
