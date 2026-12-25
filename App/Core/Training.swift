import Foundation

// General pieces for any kind of training. The coach decides what they add up to:
// a marathon, a triathlon, a ski season or getting back on the stairs.

// MARK: - Sports

/// The kinds of training Apple Health knows, by one plain name each.
enum Sport {
    /// Apple Health's number for each. Where two names share a number, the first is the one used when reading.
    static let table: [(name: String, health: UInt)] = [
        ("running", 37), ("walking", 52), ("cycling", 13), ("swimming", 46), ("hiking", 24), ("rowing", 35), ("triathlon", 82),
        ("strength", 50), ("functional strength", 20), ("core", 59), ("intervals", 63), ("cross training", 11), ("mixed cardio", 73), ("elliptical", 16),
        ("stair climber", 44), ("stairs", 68), ("step training", 69), ("jump rope", 64), ("track and field", 49), ("hand cycling", 74), ("wheelchair walk pace", 70), ("wheelchair run pace", 71),
        ("yoga", 57), ("pilates", 66), ("barre", 58), ("flexibility", 62), ("tai chi", 72), ("mind and body", 29), ("recovery", 33), ("physical therapy", 33), ("cooldown", 80),
        ("cardio dance", 77), ("social dance", 78), ("gymnastics", 22), ("climbing", 9),
        ("boxing", 8), ("kickboxing", 65), ("martial arts", 28), ("wrestling", 56), ("fencing", 18),
        ("cross-country skiing", 60), ("downhill skiing", 61), ("snowboarding", 67), ("snow sports", 40), ("skating", 39), ("curling", 12),
        ("water fitness", 53), ("water polo", 54), ("water sports", 55), ("paddling", 31), ("sailing", 38), ("surfing", 45), ("diving", 84),
        ("soccer", 41), ("basketball", 6), ("volleyball", 51), ("tennis", 48), ("table tennis", 47), ("pickleball", 79), ("badminton", 4), ("squash", 43), ("racquetball", 34),
        ("american football", 1), ("australian football", 3), ("rugby", 36), ("hockey", 25), ("lacrosse", 27), ("handball", 23), ("cricket", 10), ("baseball", 5), ("softball", 42),
        ("golf", 21), ("disc sports", 75), ("bowling", 7), ("archery", 2), ("horse riding", 17), ("fishing", 19), ("hunting", 26), ("play", 32), ("fitness gaming", 76), ("transition", 83), ("other", 3000),
    ]
    static let names = table.map(\.name)

    /// The ones that get you somewhere, so how far is worth asking even when only a time was planned.
    static func goesFar(_ name: String?) -> Bool {
        guard let name else { return false }
        return ["running", "walking", "cycling", "swimming", "hiking", "rowing", "triathlon", "hand cycling", "wheelchair walk pace", "wheelchair run pace", "track and field", "elliptical", "cross-country skiing", "downhill skiing", "snowboarding", "skating", "paddling", "sailing", "horse riding"].contains { same($0, name) }
    }

    static func health(_ name: String) -> UInt? { let n = name.lowercased(); return table.first { $0.name == n }?.health }
    static func name(health: UInt) -> String? { table.first { $0.health == health }?.name }
    /// "physical therapy" and "recovery" are one thing to Apple Health.
    static func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame || (health(a) != nil && health(a) == health(b)) }
}

// MARK: - Distance

/// How a distance is shown. What's saved is always meters.
enum DistanceUnit: String, Codable, CaseIterable, Sendable {
    case m, km, mi, yd

    var meters: Double {
        switch self {
        case .m: 1
        case .km: 1000
        case .mi: 1609.344
        case .yd: 0.9144
        }
    }

    /// What people measure a run in where they live.
    static func usual(_ region: Locale.Region?) -> DistanceUnit { ["US", "GB"].contains(region?.identifier) ? .mi : .km }

    /// Laps and carries stay in meters. A run is in their unit.
    static func fitting(_ meters: Double, home: DistanceUnit) -> DistanceUnit { meters < (home == .mi ? DistanceUnit.mi.meters : 1000) - 0.5 ? .m : home }
}

extension Profile {
    /// Kilometers or miles.
    var distance: DistanceUnit { distanceUnit ?? .usual(Locale.autoupdatingCurrent.region) }
}

// MARK: - The road

/// Where the plan is heading: dates that matter, and the stretches on the way there.
struct Road: Codable, Equatable {
    var events: [Event] = []
    var stretches: [Stretch] = []

    var isEmpty: Bool { events.isEmpty && stretches.isEmpty }

    /// A race, a trip, a scan.
    struct Event: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var day: Day
        var note: String?

        init(id: String = newID(), title: String, day: Day, note: String? = nil) { self.id = id; self.title = title; self.day = day; self.note = note }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
            title = try c.decode(String.self, forKey: .title)
            day = try c.decode(Day.self, forKey: .day)
            note = try c.decodeIfPresent(String.self, forKey: .note)
        }
    }

    /// A few weeks with one idea: "Base", "Taper", "Back to stairs". First and last day both count.
    struct Stretch: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var from: Day
        var to: Day
        var focus: String?

        init(id: String = newID(), title: String, from: Day, to: Day, focus: String? = nil) { self.id = id; self.title = title; self.from = from; self.to = to; self.focus = focus }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
            title = try c.decode(String.self, forKey: .title)
            from = try c.decode(Day.self, forKey: .from)
            to = try c.decode(Day.self, forKey: .to)
            focus = try c.decodeIfPresent(String.self, forKey: .focus)
        }

        /// Counted from its first day, whatever weekday that is.
        var weeks: Int { from.days(until: to) / 7 + 1 }
        func week(on day: Day) -> Int { from.days(until: day) / 7 + 1 }
    }

    func stretch(on day: Day) -> Stretch? { stretches.first { $0.from <= day && day <= $0.to } }
    /// Where it's all heading: the last event ahead. One on the way there takes over for its own day and the day before.
    func headline(on day: Day) -> Event? {
        if let e = nextEvent(from: day), day.days(until: e.day) <= 1 { return e }
        return events.filter { $0.day >= day }.max { $0.day < $1.day }
    }
    func nextEvent(from day: Day) -> Event? { events.filter { $0.day >= day }.min { $0.day < $1.day } }

    /// What's wrong with it, in words the coach can act on.
    var problem: String? {
        for (what, ids) in [("events", events.map(\.id)), ("stretches", stretches.map(\.id))] where Set(ids).count < ids.count { return "Two \(what) share an id." }
        if let s = stretches.first(where: { $0.to < $0.from }) { return "\(s.title) ends before it starts." }
        let all = stretches.sorted { $0.from < $1.from }
        for (a, b) in zip(all, all.dropFirst()) where b.from <= a.to { return "\(a.title) and \(b.title) overlap: \(a.title) ends \(a.to.key), \(b.title) starts \(b.from.key)." }
        return nil
    }

    mutating func sort() { events.sort { $0.day < $1.day }; stretches.sort { $0.from < $1.from } }
}

// MARK: - Planned sessions

/// One promise on one day, and what it is that day. A line is enough; the detail can come nearer the time.
struct PlannedSession: Codable, Equatable, Identifiable {
    var id = newID()
    var promiseID: String
    var day: Day
    var title: String
    var note: String?
    var sport: String?
    var meters: Double?
    var distanceUnit: DistanceUnit?
    var seconds: Int?
    /// Free text: "easy", "zone 2", "5:10 /km".
    var target: String?
    var workoutID: String?

    enum CodingKeys: String, CodingKey {
        case id, day, title, note, sport, meters, seconds, target
        case promiseID = "promise_id", distanceUnit = "distance_unit", workoutID = "workout_id"
    }

    /// "16 km, 1 h 30 min, easy"
    var outline: String? {
        let parts = [meters.map { Fmt.distance($0, distanceUnit) }, seconds.map(Fmt.duration), target?.glance(Limit.target)].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static let prefix = "planned-"
    /// The outline as something they can start. Nil when there's nothing in it to do but tick it off.
    /// Its ids stay the same each time, so it can be compared.
    var outlineWorkout: Workout? {
        guard sport != nil || meters != nil || seconds != nil else { return nil }
        // By sport, so sixteen long runs share one animation and one "last time".
        let set = WorkSet(id: id + "-set", seconds: seconds, meters: meters, distanceUnit: distanceUnit, label: target)
        let exercise = Exercise(id: id + "-exercise", name: sport?.capitalizedFirst ?? title, sets: [set], sport: sport)
        return Workout(id: Self.prefix + id, title: title, minutes: seconds.map { max(1, $0 / 60) }, blocks: [Block(id: id + "-block", title: title, role: "main", note: note, exercises: [exercise])])
    }

    /// How much of what was planned was done, by distance or else by time. Nil when no amount was planned or measured.
    func fraction(meters done: Double?, seconds took: Int?) -> Double? {
        if let meters, meters > 0 { return done.map { $0 / meters } }
        if let seconds, seconds > 0 { return took.map { Double($0) / Double(seconds) } }
        return nil
    }
    /// Nine tenths is the whole thing. Less is partly kept, with the true share.
    static func credit(_ fraction: Double?) -> (status: LogEntry.Status, fraction: Double?) {
        guard let f = fraction, f < 0.9 - 1e-9 else { return (.kept, nil) }
        return f > 0 ? (.partial, f) : (.missed, nil)
    }
}

extension Plan {
    func planned(_ promiseID: String, on day: Day) -> PlannedSession? { sessions?.first { $0.promiseID == promiseID && $0.day == day } }

    /// Brings the due days of every promise that's planned day by day in line with its sessions, from `today` on.
    /// Days before stay exactly as they were judged, and so do pauses.
    mutating func settleSessions(today: Day) {
        // What ended has nothing planned any more. What happened stays.
        sessions?.removeAll { s in
            s.day >= today && !(commitments.first { $0.id == s.promiseID }.map { c in c.plannedFrom != nil && (c.isActive(on: s.day) || c.phases.contains { $0.from > s.day && $0.schedule != nil }) } ?? false)
        }
        let known = Set(workouts.map(\.id))
        for i in (sessions ?? []).indices where sessions![i].day >= today && !known.contains(sessions![i].workoutID ?? "") { sessions![i].workoutID = nil }
        sessions?.sort { ($0.day, $0.promiseID) < ($1.day, $1.promiseID) }
        if sessions?.isEmpty == true { sessions = nil }
        for i in commitments.indices where commitments[i].plannedFrom != nil {
            commitments[i].setPlannedDays(Set((sessions ?? []).filter { $0.promiseID == commitments[i].id }.map(\.day)), today: today)
        }
    }
}

extension Commitment {
    /// Unlike `setSchedule`, this keeps pauses and later changes where they are.
    mutating func setPlannedDays(_ days: Set<Day>, today: Day) {
        guard let plannedFrom else { return }
        let start = max(today, plannedFrom), want = days.filter { $0 >= start }
        for i in phases.indices where phases[i].from >= start && phases[i].schedule != nil { phases[i].schedule = .dates(want) }
        // The one under way ends the day before, if its days really changed.
        guard let i = phases.lastIndex(where: { $0.from < start }), case .dates(let had)? = phases[i].schedule,
              !(phases.indices.contains(i + 1) && phases[i + 1].from == start) else { return }
        let end = phases.dropFirst(i + 1).first?.from
        func mine(_ d: Set<Day>) -> Set<Day> { d.filter { $0 >= start && (end == nil || $0 < end!) } }
        guard mine(had) != mine(want) else { return }
        phases[i].schedule = .dates(had.filter { $0 < start })
        phases.insert(.init(from: start, schedule: .dates(want)), at: i + 1)
    }
}

extension Store {
    /// What this promise is that day: the session planned for it, or the workout it always starts.
    func workout(for c: Commitment, on day: Day = .today) -> Workout? {
        guard let s = plan?.planned(c.id, on: day) else { return c.workoutID.flatMap(workout) }
        return workout(of: s)
    }
    func workout(of s: PlannedSession) -> Workout? { s.workoutID.flatMap(workout) ?? s.outlineWorkout ?? commitment(s.promiseID)?.workoutID.flatMap(workout) }

    /// The planned session a workout is, when it's started on `day`. One that's still open comes first.
    func planned(_ w: Workout, on day: Day) -> PlannedSession? {
        let all = (plan?.sessions ?? []).filter { $0.day == day && ($0.workoutID == w.id || PlannedSession.prefix + $0.id == w.id) && commitment($0.promiseID)?.isActive(on: day) == true }
        return all.first { entry($0.promiseID, on: day) == nil } ?? all.first
    }
}

// MARK: - How it felt

/// How something felt, in whatever terms matter to this person.
struct Felt: Codable, Equatable, Identifiable {
    var id: String
    /// Free text: "pain", "effort", "energy".
    var what: String
    /// "left knee"
    var place: String?
    /// 0 to 10.
    var score: Double?
    var note: String?
    /// Who said it: "you" or "coach".
    var by: String
    var at: Date

    enum CodingKeys: String, CodingKey { case id, what, score, note, by, at, place = "where" }

    init(id: String = newID(), what: String, place: String? = nil, score: Double? = nil, note: String? = nil, by: String = "you", at: Date = .now) {
        self.id = id; self.what = what; self.place = place; self.score = score; self.note = note; self.by = by; self.at = at
    }
}

/// Something the coach wants to know right there. It can always be skipped.
struct FeltQuestion: Codable, Equatable, Identifiable {
    var id: String
    var text: String
    /// What the answer is saved as.
    var what: String
    var place: String?
    /// Answers to tap. Without them it's a scale from 0 to 10.
    var options: [String]?
    /// What 0 and 10 mean: "no pain", "worst it gets".
    var low: String?
    var high: String?

    enum CodingKeys: String, CodingKey { case id, text, what, options, low, high, place = "where" }

    init(id: String = newID(), text: String, what: String, place: String? = nil, options: [String]? = nil, low: String? = nil, high: String? = nil) {
        self.id = id; self.text = text; self.what = what; self.place = place; self.options = options; self.low = low; self.high = high
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
        text = try c.decode(String.self, forKey: .text)
        what = try c.decode(String.self, forKey: .what)
        place = try c.decodeIfPresent(String.self, forKey: .place)
        options = try c.decodeIfPresent([String].self, forKey: .options)
        low = try c.decodeIfPresent(String.self, forKey: .low)
        high = try c.decodeIfPresent(String.self, forKey: .high)
    }
}

// MARK: - Other versions of an exercise

/// Another way to do an exercise, one tap away.
struct ExerciseOption: Codable, Equatable, Identifiable {
    var id: String
    /// "Easier", "With a chair", "Indoors".
    var label: String
    /// A few words on when to use it.
    var when: String?
    /// Never has options of its own.
    var exercise: Exercise

    static let planned = "as-planned"

    init(id: String = newID(), label: String, when: String? = nil, exercise: Exercise) {
        self.id = id; self.label = label; self.when = when; self.exercise = exercise
        self.exercise.options = nil
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? newID(), label: try c.decode(String.self, forKey: .label),
                  when: try c.decodeIfPresent(String.self, forKey: .when), exercise: try c.decode(Exercise.self, forKey: .exercise))
    }
}

extension Exercise {
    /// The options they could switch to now.
    var others: [ExerciseOption] { (options ?? []).filter { $0.id != using } }
    /// Itself and every option: whatever may come up on screen.
    var versions: [Exercise] { [self] + others.map(\.exercise) }
}

extension Session {
    /// Trades the sets still to do for another version of the exercise. Finished sets stay where they are.
    /// False when there's nothing left to trade.
    @discardableResult
    mutating func use(_ optionID: String, for exerciseID: String) -> Bool {
        guard let b = blocks.firstIndex(where: { $0.exercises.contains { $0.id == exerciseID } }), let e = blocks[b].exercises.firstIndex(where: { $0.id == exerciseID }) else { return false }
        let old = blocks[b].exercises[e], onIt = current?.exercise.id == exerciseID
        guard old.sets.contains(where: { $0.status == .pending }) else { return false }
        var all = old.options ?? []
        if old.using == nil {
            // The way back.
            var plain = old
            plain.sets = plain.sets.map { $0.status == .pending ? $0 : $0.fresh() }; plain.slot = nil; plain.ask = nil
            all.insert(.init(id: ExerciseOption.planned, label: "As planned", exercise: plain), at: 0)
        }
        // Numbers they changed by hand wait here for when they come back.
        let left = old.sets.filter { $0.status == .pending }
        if let was = all.firstIndex(where: { $0.id == old.using ?? ExerciseOption.planned }) { all[was].exercise.sets = all[was].exercise.sets.dropLast(left.count) + left }
        guard let pick = all.first(where: { $0.id == optionID }), pick.id != (old.using ?? ExerciseOption.planned), !pick.exercise.sets.isEmpty else { return false }
        let slot = old.slot ?? old.id
        let finished = blocks[b].exercises.filter { $0.id == old.id || $0.slot == slot }.flatMap(\.sets).count { $0.status != .pending }
        var new = pick.exercise
        new.id = newID(); new.slot = slot; new.cloth = old.cloth; new.options = all; new.using = pick.id
        new.ask = new.ask ?? old.ask
        new.sets = new.sets.dropFirst(min(finished, new.sets.count - 1)).map { var s = $0; s.id = newID(); return s }
        var kept = old
        kept.sets.removeAll { $0.status == .pending }
        kept.slot = slot
        blocks[b].exercises.replaceSubrange(e...e, with: kept.sets.isEmpty ? [new] : [kept, new])
        if let t = timer, t.kind != .rest, step(t.setID)?.set.status != .pending { timer = nil }
        if onIt { focus = new.sets[0].id }
        return true
    }

    /// How a set felt, or the whole workout. Saying the same thing about the same place again takes the earlier answer's place.
    @discardableResult
    mutating func feel(_ f: Felt, set setID: String? = nil) -> Bool {
        func put(_ all: inout [Felt]?) {
            all?.removeAll { $0.id == f.id || ($0.what.caseInsensitiveCompare(f.what) == .orderedSame && ($0.place ?? "").caseInsensitiveCompare(f.place ?? "") == .orderedSame) }
            all = (all ?? []) + [f]
        }
        guard let setID else { put(&felt); return true }
        return edit(setID) { put(&$0.felt) }
    }
}
