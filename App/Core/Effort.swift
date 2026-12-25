import Foundation

/// Something they did, as their watch or their usual app recorded it.
struct Effort: Codable, Equatable, Identifiable {
    var id: String
    /// One of `Sport`'s names.
    var sport: String
    var start: Date
    var end: Date
    /// Time moving, which is less than start to end when it was paused.
    var seconds: Double
    var meters: Double?
    var heart: Double?
    var topHeart: Double?
    var kcal: Double?
    /// Meters up.
    var climb: Double?
    var laps: [Lap]?
    var source: String
    /// This app wrote it.
    var ours = false
    /// The sports in a multi-sport workout, one by one.
    var parts: [Effort]?

    struct Lap: Codable, Equatable { var seconds: Double; var meters: Double? }

    var day: Day { Day(containing: start) }

    /// The same effort seen by two devices: the same sport, at the same time.
    func isSame(as o: Effort) -> Bool { Sport.same(sport, o.sport) && overlaps(o.start, o.end) }
    /// At least half of the shorter one.
    func overlaps(_ from: Date, _ to: Date) -> Bool {
        let shared = min(end, to).timeIntervalSince(max(start, from)), short = min(end.timeIntervalSince(start), to.timeIntervalSince(from))
        return shared > 0 && shared >= short / 2
    }

    /// Two recordings of one effort count once. The one that knows the distance is kept, or else the longer one.
    static func once(_ all: [Effort]) -> [Effort] {
        var out: [Effort] = []
        for e in all.sorted(by: { ($0.start, $0.id) < ($1.start, $1.id) }) {
            guard let at = out.firstIndex(where: { $0.isSame(as: e) }) else { out.append(e); continue }
            let old = out[at], better = (e.meters != nil) != (old.meters != nil) ? e.meters != nil : e.seconds > old.seconds
            if better { out[at] = e }
        }
        return out
    }
}

enum Pace {
    /// "5:24 /km", "28.1 km/h" or "1:52 /100 m", whichever that sport is measured in. Nil for the others.
    static func text(_ sport: String?, meters: Double?, seconds: Double?, home: DistanceUnit, unit: DistanceUnit? = nil) -> String? {
        // Under a meter or over a week isn't a pace, only a slip of the finger.
        guard let sport, let meters, let seconds, meters >= 1, seconds > 0, seconds < 604_800 else { return nil }
        func per(_ m: Double, _ name: String) -> String { Fmt.clock(Int((seconds / meters * m).rounded())) + " /" + name }
        // In the unit the distance is written in, when that's one for long distances.
        let long = unit == .mi || unit == .km ? unit! : home == .mi ? DistanceUnit.mi : .km
        if ["running", "walking", "hiking"].contains(where: { Sport.same($0, sport) }) { return per(long.meters, long.rawValue) }
        if ["cycling", "hand cycling"].contains(where: { Sport.same($0, sport) }) { return String(format: "%.1f ", meters / long.meters / (seconds / 3600)) + (long == .mi ? "mph" : "km/h") }
        if Sport.same("swimming", sport) { return unit == .yd ? per(100 * DistanceUnit.yd.meters, "100 yd") : per(100, "100 m") }
        return nil
    }
}

extension Store {
    /// What a promise asks for on a day, when it's an amount: a distance, or else a time.
    private func asked(_ c: Commitment, on day: Day) -> PlannedSession {
        let s = plan?.planned(c.id, on: day), sport = sport(of: c, on: day)
        if let s, s.meters != nil || s.seconds != nil { return s }
        var out = PlannedSession(promiseID: c.id, day: day, title: c.title)
        let sets = (workout(for: c, on: day)?.exercises ?? []).filter { e in e.sport.map { a in sport.map { Sport.same(a, $0) } == true } == true }.flatMap(\.sets)
        guard !sets.isEmpty else { return out }
        if sets.allSatisfy({ $0.meters != nil }) { out.meters = sets.reduce(0) { $0 + $1.meters! }; out.distanceUnit = sets[0].distanceUnit }
        else if sets.allSatisfy({ $0.seconds != nil }) { out.seconds = sets.reduce(0) { $0 + $1.seconds! } }
        return out
    }

    /// Keeps the promises that Apple Health shows were kept. It never writes over what a person, the coach or a workout here said, and never logs a miss.
    @discardableResult
    func keep(_ efforts: [Effort], today: Day = .today) -> [LogEntry] {
        // A triathlon can be one promise, or three.
        let all = efforts.filter { !$0.ours }.flatMap { [$0] + ($0.parts ?? []) }
        var out: [LogEntry] = []
        for (day, those) in Dictionary(grouping: Effort.once(all), by: \.day) where day <= today {
            let engine = engine(today: today)
            let due = commitments.filter { c in
                guard c.check == nil, c.isActive(on: day) else { return false }
                if case .timesPerWeek? = c.schedule(on: day) { return true }
                return !engine.occurrences(of: c, in: day...day).isEmpty
            }
            var groups: [(sport: String, promises: [Commitment])] = []
            for c in due {
                guard let s = sport(of: c, on: day) else { continue }
                if let at = groups.firstIndex(where: { Sport.same($0.sport, s) }) { groups[at].promises.append(c) } else { groups.append((s, [c])) }
            }
            for g in groups { out += share(those.filter { Sport.same($0.sport, g.sport) }, between: g.promises, on: day) }
        }
        return out
    }

    private func share(_ efforts: [Effort], between promises: [Commitment], on day: Day) -> [LogEntry] {
        var left = efforts, settled = Set<String>()
        // The watch also saw what was done with this app.
        for s in sessions where s.day == day {
            guard let end = s.stoppedAt, let at = left.firstIndex(where: { $0.overlaps(s.startedAt, end) }) else { continue }
            left.remove(at: at)
            if let p = s.promiseID ?? promises.first(where: { $0.workoutID == s.workoutID })?.id { settled.insert(p) }
        }
        func size(_ s: PlannedSession, _ e: Effort) -> Double? { s.fraction(meters: e.meters, seconds: Int(e.seconds)) }
        /// Pairs each promise with the effort that comes closest to what it asked for.
        func pair(_ asked: [PlannedSession]) -> [String: [Effort]] {
            var got: [String: [Effort]] = [:]
            while true {
                var best: (promise: String, at: Int, off: Double)?
                for s in asked where got[s.promiseID] == nil {
                    for i in left.indices {
                        let off = size(s, left[i]).map { abs(Foundation.log(max($0, 0.001))) } ?? 1
                        if best.map({ off < $0.off }) ?? true { best = (s.promiseID, i, off) }
                    }
                }
                guard let best else { break }
                got[best.promise] = [left.remove(at: best.at)]
            }
            return got
        }
        // What they logged by hand was one of these too, so it can't keep another promise.
        let logged = promises.filter { c in !settled.contains(c.id) && entry(c.id, on: day).map { $0.source != "health" && $0.credit > 0 } == true }
        _ = pair(logged.map { c in
            var s = asked(c, on: day)
            if let e = entry(c.id, on: day), e.meters != nil || e.seconds != nil { s.meters = e.meters; s.seconds = e.seconds }
            return s
        })
        let open = promises.filter { c in entry(c.id, on: day).map { $0.source == "health" } ?? !(prefs.letGo ?? []).contains("\(c.id)@\(day.key)") }.map { asked($0, on: day) }
        var got = pair(open)
        // Separate efforts add up, where they're missed most.
        for e in left {
            func has(_ s: PlannedSession) -> Double { (got[s.promiseID] ?? []).reduce(0) { $0 + (size(s, $1) ?? 1) } }
            if let s = open.min(by: { has($0) < has($1) }) { got[s.promiseID, default: []].append(e) }
        }
        return open.compactMap { s in
            guard let mine = got[s.promiseID], !mine.isEmpty else { return nil }
            let meters = mine.contains { $0.meters == nil } ? nil : mine.reduce(0) { $0 + $1.meters! }, seconds = Int(mine.reduce(0) { $0 + $1.seconds }.rounded())
            let r = PlannedSession.credit(s.fraction(meters: meters, seconds: seconds))
            guard r.status != .missed, meters ?? 1 > 0 || seconds > 0 else { return nil }
            let from = mine.reduce(into: [String]()) { if !$0.contains($1.source) { $0.append($1.source) } }.joined(separator: " and ")
            let amount = meters.flatMap { $0 > 0 ? Fmt.distance(($0 / 10).rounded() * 10, s.distanceUnit ?? .fitting($0, home: home(for: s.sport))) + " in " + Fmt.clock(seconds) : nil } ?? Fmt.duration(max(60, seconds / 60 * 60))
            let note = "\(amount), \(from)"
            if let old = entry(s.promiseID, on: day), old.status == r.status, old.note == note { return nil }
            log(s.promiseID, on: day, r.status, fraction: r.fraction, note: note, source: "health", seconds: seconds, meters: meters)
            return entry(s.promiseID, on: day)
        }
    }

    /// Any sport in the plan: then Health is worth asking for distance and heart rate.
    var hasSport: Bool {
        guard let plan else { return false }
        return plan.sessions?.contains { $0.sport != nil } == true || plan.workouts.contains { $0.exercises.contains { $0.sport != nil } }
    }
}
