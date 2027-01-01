import CoreGraphics
import Foundation

// The domain is deliberately loose. The app is opinionated about how things look,
// the coach decides what they are: roles, kinds, nutrients and metrics are plain
// strings the coach makes up, never enums the app would have to approve.

func newID() -> String { String(UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "").prefix(10)) }

// MARK: - Person

struct Profile: Codable, Equatable {
    var name = ""
    var goals: [Goal] = []
    /// Anything the coach should always keep in mind: injuries, equipment, schedule, tastes.
    var facts: [Fact] = []
    var weightUnit = "kg"
    /// Missing means what's usual where they live. See `distance`.
    var distanceUnit: DistanceUnit?
    /// What counts as reliable for this person right now. 0.9 is one nine.
    var reliabilityTarget = 0.9
    var onboarded = false
    /// They saw the first plan and said yes to it.
    var committed = false
    /// The practice run on Today. Missing for people from before it, who are asked once. false means it's still to come.
    var toured: Bool?
    /// Bar and plates by unit, "kg" or "lb". Missing means the usual ones.
    var racks: [String: Rack]?
    /// How an exercise is loaded, by lowercased name, when the plan itself doesn't say.
    var bars: [String: BarLoad]?
    /// What they can't or won't eat. nil means nobody has asked yet; empty means there's nothing.
    var avoid: [Avoid]?

    struct Goal: Codable, Equatable, Identifiable {
        var id = newID()
        var title: String
        var why: String?
        var by: Day?
    }
    struct Fact: Codable, Equatable, Identifiable {
        var id = newID()
        var text: String
        var date = Date.now
    }
}

struct Prefs: Codable, Equatable {
    var proactive = true
    var notifications = false
    var saveWorkoutsToHealth = true
    var healthConnected = false
    var calendarConnected = false
    /// Timers only. The coach's texts have their own switch.
    var sounds = true
    /// Missing in settings saved before it existed, which means on.
    var messageSound: Bool?
    var playsMessageSound: Bool { messageSound ?? true }
    /// Hands-free in workouts. Missing in older settings: voice and listening are there to turn on, never on by themselves.
    var voice: Bool?
    var listen: Bool?
    var voiceAlways: Bool?
    var hasVoice: Bool { voice ?? true }
    var listens: Bool { listen ?? true }
    var effort = "medium"
    var lastHeartbeat: Date?
    /// Days they took back after Apple Health had filled them in: "promise@day".
    var letGo: [String]?
    /// Asked once whether Health may share distance and heart rate too.
    var askedForSport: Bool?
}

// MARK: - Commitments

/// Something in your control that you said you'd do.
struct Commitment: Codable, Equatable, Identifiable {
    var id = newID()
    var title: String
    var detail: String?
    /// Free text. "workout" and "nutrition" get extra UI; anything else is just a promise.
    var kind: String
    var symbol: String?
    var workoutID: String?
    var check: AutoCheck?
    /// Rule changes never rewrite the past: each phase applies from its day onward,
    /// and a phase without a schedule means paused or retired.
    var phases: [Phase]
    /// Since this day it's due on exactly the days it has sessions planned. Missing means it has a schedule like any other.
    var plannedFrom: Day?
    /// Missing in plans saved before cloths; the store fills it in.
    var cloth: Cloth?

    struct Phase: Codable, Equatable {
        var from: Day
        var schedule: Schedule?
    }

    func schedule(on day: Day) -> Schedule? { phases.last { $0.from <= day }?.schedule }
    func isActive(on day: Day) -> Bool { schedule(on: day) != nil }

    mutating func setSchedule(_ s: Schedule?, from day: Day) {
        phases.removeAll { $0.from >= day }
        if phases.last?.schedule != s || phases.isEmpty { phases.append(.init(from: day, schedule: s)) }
    }

    /// Takes a break, or moves the end of one. False when there's nothing left to pause.
    mutating func pause(from: Day, until back: Day) -> Bool {
        let next = phases.first { $0.from > back && $0.schedule != nil }
        guard let s = schedule(on: back) ?? next?.schedule else { return false }
        // Changes already planned for after the break stay.
        let later = phases.filter { $0.from > back && ($0 != next || schedule(on: back) != nil) }
        let begun = phases.contains { $0.from <= from }
        phases.removeAll { $0.from >= from }
        if begun, phases.isEmpty || phases.last?.schedule != nil { phases.append(.init(from: from, schedule: nil)) }
        phases.append(.init(from: back, schedule: s))
        phases += later
        return true
    }

    /// Ends a break early, or calls off one that hasn't begun.
    mutating func resume(on day: Day) -> Bool {
        var changed = false
        while let i = phases.indices.dropLast().first(where: { phases[$0].schedule == nil && phases[$0 + 1].schedule != nil && phases[$0 + 1].from > day }) {
            if phases[i].from < day { phases[i + 1].from = day }
            else {
                if i > 0, phases[i - 1].schedule == phases[i + 1].schedule { phases.remove(at: i + 1) } else { phases[i + 1].from = phases[i].from }
                phases.remove(at: i)
            }
            changed = true
        }
        return changed
    }

    var isNutrition: Bool { kind.lowercased() == "nutrition" }
    var isWorkout: Bool { workoutID != nil || kind.lowercased() == "workout" }
}

/// Lets a promise tick itself off from data that already exists.
struct AutoCheck: Codable, Equatable {
    var source: String   // "health" or "food"
    var metric: String   // e.g. "steps", "sleep_hours", "protein_g"
    var min: Double?
    var max: Double?
}

enum Schedule: Equatable, Sendable {
    case weekdays(Set<Int>)
    case everyDays(Int, from: Day)
    case timesPerWeek(Int)
    case dates(Set<Day>)

    var label: String {
        switch self {
        case .weekdays(let d) where d.count == 7: "Every day"
        case .weekdays(let d) where d == [1, 2, 3, 4, 5]: "Weekdays"
        case .weekdays(let d): d.sorted().map { Day.weekdayNames[$0 - 1] }.joined(separator: " · ")
        case .everyDays(1, _): "Every day"
        case .everyDays(let n, _): "Every \(n) days"
        case .timesPerWeek(let n): n == 1 ? "Once a week" : "\(n)× a week"
        case .dates(let d) where d.isEmpty: "No days yet"
        case .dates(let d): d.count == 1 ? d.first!.friendly : "\(d.count) set days"
        }
    }
}

extension Schedule: Codable {
    private struct Wire: Codable {
        var type: String
        var weekdays: [Int]?
        var every_days: Int?
        var from: Day?
        var times: Int?
        var dates: [Day]?
    }

    init(from decoder: Decoder) throws {
        let w = try Wire(from: decoder)
        func bad(_ m: String) -> DecodingError { .dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: m)) }
        switch w.type {
        case "weekdays":
            guard let d = w.weekdays, !d.isEmpty, d.allSatisfy({ (1...7).contains($0) }) else { throw bad("weekdays needs numbers 1 (Mon) to 7 (Sun)") }
            self = .weekdays(Set(d))
        case "every_days":
            guard let n = w.every_days, (1...365).contains(n) else { throw bad("every_days must be 1 to 365") }
            self = .everyDays(n, from: w.from ?? .today)
        case "times_per_week":
            guard let n = w.times, (1...7).contains(n) else { throw bad("times must be 1 to 7") }
            self = .timesPerWeek(n)
        case "dates":
            // None at all is fine here: a promise planned day by day may have nothing planned yet.
            guard let d = w.dates else { throw bad("dates needs a list of days") }
            self = .dates(Set(d))
        default: throw bad("unknown schedule type \(w.type)")
        }
    }

    func encode(to encoder: Encoder) throws {
        var w: Wire
        switch self {
        case .weekdays(let d): w = Wire(type: "weekdays"); w.weekdays = d.sorted()
        case .everyDays(let n, let f): w = Wire(type: "every_days"); w.every_days = n; w.from = f
        case .timesPerWeek(let n): w = Wire(type: "times_per_week"); w.times = n
        case .dates(let d): w = Wire(type: "dates"); w.dates = d.sorted()
        }
        try w.encode(to: encoder)
    }
}

/// What actually happened with one promise on one day.
struct LogEntry: Codable, Equatable, Identifiable {
    enum Status: String, Codable, CaseIterable { case kept, partial, missed, excused }

    var id: String { "\(commitmentID)@\(day.key)" }
    var commitmentID: String
    var day: Day
    var status: Status
    /// How much was kept when partial, 0…1.
    var fraction: Double?
    var note: String?
    /// "you", "coach", "workout", "auto", "health" for something their watch recorded, or "honest" for one tap on "Can't" or "Today's cooked".
    var source: String
    var loggedAt = Date.now
    /// How long and how far it really was, when that's known.
    var seconds: Int?
    var meters: Double?

    var credit: Double {
        switch status {
        case .kept: 1
        case .partial: min(max(fraction ?? 0.5, 0), 1)
        case .missed, .excused: 0
        }
    }
}

/// A day they closed with one tap, on the record.
struct HonestDay: Codable, Equatable, Identifiable {
    /// What the button on Today says.
    static let label = "Today's cooked"

    var id: String { day.key }
    var day: Day
    var at = Date.now
    var note: String?
    /// Entries this tap created, so undo removes exactly those.
    var createdEntries: [String] = []
}

// MARK: - Plan

struct Plan: Codable, Equatable {
    var title: String
    var summary: String
    var createdAt = Date.now
    var commitments: [Commitment] = []
    var workouts: [Workout] = []
    var nutrition: NutritionPlan?
    var road: Road?
    var sessions: [PlannedSession]?
}

struct PlanVersion: Codable, Equatable, Identifiable {
    var id = newID()
    var date = Date.now
    var reason: String
    var plan: Plan
    /// They changed it on the Plan tab, not through the coach.
    var byHand: Bool?
}

struct NutritionPlan: Codable, Equatable {
    var summary: String
    var targets: [Target] = []
    var guidelines: [String] = []
    var meals: [Meal] = []

    struct Target: Codable, Equatable, Identifiable {
        var id: String { key }
        /// Matches the keys on logged food, e.g. "kcal", "protein_g", "fiber_g".
        var key: String
        var label: String
        var unit: String
        var min: Double?
        var max: Double?
    }
    struct Meal: Codable, Equatable, Identifiable {
        var id = newID()
        var title: String
        var detail: String?
        var nutrients: [String: Double]?

        init(title: String, detail: String? = nil, nutrients: [String: Double]? = nil) {
            self.title = title; self.detail = detail; self.nutrients = nutrients
        }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
            title = try c.decode(String.self, forKey: .title)
            detail = try c.decodeIfPresent(String.self, forKey: .detail)
            nutrients = try c.decodeIfPresent([String: Double].self, forKey: .nutrients)
        }
    }
}

// MARK: - Workouts

/// Any session at all: blocks of exercises with sets, in whatever shape the coach likes.
struct Workout: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var focus: String?
    var minutes: Int?
    var blocks: [Block]
    /// What the coach wants to know when it's over.
    var ask: [FeltQuestion]?

    init(id: String = newID(), title: String, focus: String? = nil, minutes: Int? = nil, blocks: [Block], ask: [FeltQuestion]? = nil) {
        self.id = id; self.title = title; self.focus = focus; self.minutes = minutes; self.blocks = blocks; self.ask = ask
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
        title = try c.decode(String.self, forKey: .title)
        focus = try c.decodeIfPresent(String.self, forKey: .focus)
        minutes = try c.decodeIfPresent(Int.self, forKey: .minutes)
        blocks = try c.decode([Block].self, forKey: .blocks)
        ask = try c.decodeIfPresent([FeltQuestion].self, forKey: .ask)
    }

    var exercises: [Exercise] { blocks.flatMap(\.exercises) }
}

struct Block: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    /// "warmup", "main", "cooldown", or anything else.
    var role: String
    /// true alternates exercises set by set (supersets, circuits).
    var alternate: Bool
    var note: String?
    var exercises: [Exercise]

    init(id: String = newID(), title: String, role: String, alternate: Bool = false, note: String? = nil, exercises: [Exercise]) {
        self.id = id; self.title = title; self.role = role; self.alternate = alternate; self.note = note; self.exercises = exercises
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
        title = try c.decode(String.self, forKey: .title)
        role = try c.decodeIfPresent(String.self, forKey: .role) ?? "main"
        alternate = try c.decodeIfPresent(Bool.self, forKey: .alternate) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
        exercises = try c.decode([Exercise].self, forKey: .exercises)
    }
}

struct Exercise: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    /// Key into the 3D movement library. nil means there is no animation for this one.
    var movement: String?
    var cue: String?
    var sets: [WorkSet]
    /// Set when it's loaded with plates. nil means nobody has said.
    var bar: BarLoad?
    /// Given once a session starts, so its colour stays put when others are swapped or moved.
    var cloth: Cloth?
    /// One of `Sport.names`, or nothing special.
    var sport: String?
    /// Other versions they can switch to during the workout.
    var options: [ExerciseOption]?
    /// In a workout, the option this is. Missing until they first switch.
    var using: String?
    /// In a workout, what every version of one planned exercise shares.
    var slot: String?
    /// What the coach wants to know after it.
    var ask: [FeltQuestion]?

    init(id: String = newID(), name: String, movement: String? = nil, cue: String? = nil, sets: [WorkSet], bar: BarLoad? = nil, sport: String? = nil, options: [ExerciseOption]? = nil, ask: [FeltQuestion]? = nil) {
        self.id = id; self.name = name; self.movement = movement; self.cue = cue; self.sets = sets; self.bar = bar; self.sport = sport; self.options = options; self.ask = ask
    }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
        name = try c.decode(String.self, forKey: .name)
        movement = try c.decodeIfPresent(String.self, forKey: .movement)
        cue = try c.decodeIfPresent(String.self, forKey: .cue)
        sets = try c.decode([WorkSet].self, forKey: .sets)
        bar = try c.decodeIfPresent(BarLoad.self, forKey: .bar)
        cloth = try c.decodeIfPresent(Cloth.self, forKey: .cloth)
        sport = try c.decodeIfPresent(String.self, forKey: .sport)
        options = try c.decodeIfPresent([ExerciseOption].self, forKey: .options)
        using = try c.decodeIfPresent(String.self, forKey: .using)
        slot = try c.decodeIfPresent(String.self, forKey: .slot)
        ask = try c.decodeIfPresent([FeltQuestion].self, forKey: .ask)
    }
}

struct WorkSet: Codable, Equatable, Identifiable {
    enum Status: String, Codable { case pending, done, missed }

    var id: String
    var reps: Int?
    var repsMax: Int?
    var weight: Double?
    var weightUnit: String?
    /// A timed effort: planks, carries, intervals, stretches.
    var seconds: Int?
    var meters: Double?
    /// How `meters` is shown. Missing means meters, or kilometers from one up.
    var distanceUnit: DistanceUnit?
    /// Resistance that isn't a number: "red band", "light band, doubled".
    var load: String?
    var rpe: Double?
    /// "left", "right", "each side"…
    var side: String?
    /// Whatever the other fields can't say: "AMRAP", "tempo 3-1-1", "zone 2".
    var label: String?
    var rest: Int?

    var status: Status = .pending
    var actualReps: Int?
    var actualWeight: Double?
    var actualSeconds: Int?
    var actualMeters: Double?
    /// They did it but don't know how far. That's never less than planned.
    var distanceUnknown: Bool?
    var finishedAt: Date?
    var felt: [Felt]?

    init(id: String = newID(), reps: Int? = nil, repsMax: Int? = nil, weight: Double? = nil, weightUnit: String? = nil,
         seconds: Int? = nil, meters: Double? = nil, distanceUnit: DistanceUnit? = nil, load: String? = nil, rpe: Double? = nil, side: String? = nil, label: String? = nil, rest: Int? = nil) {
        self.id = id; self.reps = reps; self.repsMax = repsMax; self.weight = weight; self.weightUnit = weightUnit
        self.seconds = seconds; self.meters = meters; self.distanceUnit = distanceUnit; self.load = load; self.rpe = rpe; self.side = side; self.label = label; self.rest = rest
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? newID()
        reps = try c.decodeIfPresent(Int.self, forKey: .reps)
        repsMax = try c.decodeIfPresent(Int.self, forKey: .repsMax)
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        weightUnit = try c.decodeIfPresent(String.self, forKey: .weightUnit)
        seconds = try c.decodeIfPresent(Int.self, forKey: .seconds)
        meters = try c.decodeIfPresent(Double.self, forKey: .meters)
        distanceUnit = try c.decodeIfPresent(DistanceUnit.self, forKey: .distanceUnit)
        load = try c.decodeIfPresent(String.self, forKey: .load)
        rpe = try c.decodeIfPresent(Double.self, forKey: .rpe)
        side = try c.decodeIfPresent(String.self, forKey: .side)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        rest = try c.decodeIfPresent(Int.self, forKey: .rest)
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .pending
        actualReps = try c.decodeIfPresent(Int.self, forKey: .actualReps)
        actualWeight = try c.decodeIfPresent(Double.self, forKey: .actualWeight)
        actualSeconds = try c.decodeIfPresent(Int.self, forKey: .actualSeconds)
        actualMeters = try c.decodeIfPresent(Double.self, forKey: .actualMeters)
        distanceUnknown = try c.decodeIfPresent(Bool.self, forKey: .distanceUnknown)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        felt = try c.decodeIfPresent([Felt].self, forKey: .felt)
    }

    enum CodingKeys: String, CodingKey {
        case id, reps, weight, seconds, meters, load, rpe, side, label, rest, status, felt
        case repsMax = "reps_max", weightUnit = "weight_unit", distanceUnit = "distance_unit", actualMeters = "actual_meters", distanceUnknown = "distance_unknown"
        case actualReps = "actual_reps", actualWeight = "actual_weight", actualSeconds = "actual_seconds", finishedAt = "finished_at"
    }

    var isHold: Bool { seconds != nil && reps == nil && meters == nil }

    /// As many as they can: no top, and maybe no number at all.
    var isOpenEnded: Bool {
        guard seconds == nil, meters == nil, let l = label?.lowercased() else { return false }
        return ["amrap", "as many", "max rep", "max effort", "to failure"].contains { l.contains($0) }
    }

    /// The one number to start from: last time's when it still fits the plan, otherwise the plan's low end.
    func startingReps(last: Int?) -> Int? {
        guard let low = reps else { return isOpenEnded ? last : nil }
        guard let last, last >= low, isOpenEnded || last <= repsMax ?? low else { return low }
        return last
    }

    /// The same work, already done. A heavier set, a back-off or one the coach changed starts from its own plan.
    func isPlanned(like next: WorkSet) -> Bool {
        guard status == .done, reps == next.reps, repsMax == next.repsMax, isOpenEnded == next.isOpenEnded else { return false }
        return weight == next.weight && load == next.load && seconds == next.seconds && meters == next.meters
    }

    /// "aim for 8 to 10", when there's more to say than one number.
    var aim: String? {
        guard let low = reps else { return nil }
        if isOpenEnded { return "aim for \(low) or more" }
        return repsMax.flatMap { $0 > low ? "aim for \(low) to \($0)" : nil }
    }

    func fresh() -> WorkSet {
        var s = self
        s.id = newID(); s.status = .pending; s.actualReps = nil; s.actualWeight = nil; s.actualSeconds = nil; s.actualMeters = nil; s.distanceUnknown = nil; s.finishedAt = nil; s.felt = nil
        return s
    }

    /// "8", "8–10", "400 m", "45s", or the coach's own label.
    var headline: String {
        if let r = actualReps ?? reps {
            if actualReps == nil, let m = repsMax, m != r { return "\(r)–\(m)" }
            return "\(r)"
        }
        if let m = shownMeters { return Fmt.distance(m, distanceUnit) }
        if let s = actualSeconds ?? seconds { return Fmt.duration(s) }
        return label ?? load ?? "Go"
    }
    /// What they did, or what's planned. Nothing when they did it and don't know, unless that leaves nothing at all to say.
    var shownMeters: Double? { distanceUnknown == true && (actualSeconds ?? seconds) != nil ? nil : actualMeters ?? meters }
    /// The time too, when the headline is a distance.
    var timeText: String? {
        guard reps == nil, actualReps == nil, shownMeters != nil else { return nil }
        return (actualSeconds ?? seconds).map(Fmt.duration)
    }
    var loadText: String? {
        guard let w = actualWeight ?? weight, w > 0 else { return nil }
        return "\(Fmt.number(w)) \(weightUnit ?? "kg")"
    }
    var summary: String {
        var parts = [headline]
        if reps != nil { parts[0] += loadText == nil ? " reps" : "" }
        if let l = loadText { parts.append("× \(l)") }
        if let side { parts.append(side) }
        return ([parts.joined(separator: " "), timeText] + [load, label].map { $0 == headline || repeatsReps($0) ? nil : $0 }).compactMap { $0 }.joined(separator: ", ")
    }
    /// "Aim for 8" says nothing more next to "8 × 115 lb".
    private func repeatsReps(_ s: String?) -> Bool {
        guard reps != nil, let s = s?.lowercased() else { return false }
        return ["aim for \(headline)", "aim for \(headline) reps", "\(headline) reps"].contains(s)
    }
    /// After the exercise's name, without what that already says: "800 m repeats, 4:20 /km".
    func named(_ name: String) -> String {
        func plain(_ s: String) -> String { s.replacingOccurrences(of: "\u{A0}", with: " ") }
        guard reps == nil, actualReps == nil, shownMeters != nil, plain(name).localizedCaseInsensitiveContains(plain(headline)) else { return "\(name), \(summary)" }
        let rest = [load, label].compactMap { $0 }.filter { $0 != headline }
        return ([name] + (rest.isEmpty ? [timeText].compactMap { $0 } : rest)).joined(separator: ", ")
    }
}

enum Fmt {
    static func number(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(0...1)).grouping(.automatic)) }
    /// "82 kg", "20.9%"
    static func amount(_ d: Double, _ unit: String) -> String { number(d) + (unit.isEmpty || unit == "%" ? "" : " ") + unit }
    /// A percentage goes up or down by points: 21% to 20% isn't 1% less.
    static func change(_ d: Double, _ unit: String) -> String { unit == "%" ? "\(number(d))\u{A0}\(number(d) == "1" ? "point" : "points")" : amount(d, unit) }
    /// For typing in: no separators between thousands.
    static func plain(_ d: Double) -> String { d.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) }
    static func duration(_ s: Int) -> String {
        if s < 90 { return "\(s)\u{A0}s" }
        if s >= 3600 { return s % 60 != 0 ? clock(s) : minutes(s / 60) }
        return s % 60 == 0 ? "\(s / 60) min" : String(format: "%d:%02d", s / 60, s % 60)
    }
    /// "45 min", "2 h", "2 h 06".
    static func minutes(_ m: Int) -> String { m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : String(format: "%d h %02d", m / 60, m % 60) }
    static func clock(_ s: Int) -> String { s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", max(s, 0) / 60, max(s, 0) % 60) }
    /// Chat timestamps. Fixed, so they stay true however long the screen is open.
    static func when(_ d: Date, now: Date = .now) -> String {
        let c = Calendar.current, time = d.formatted(date: .omitted, time: .shortened)
        if c.isDate(d, inSameDayAs: now) { return "Today \(time)" }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "Yesterday \(time)" }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
    static func distance(_ m: Double, _ unit: DistanceUnit? = nil) -> String {
        let u = unit ?? (m >= 1000 ? .km : .m)
        return "\(number(m / u.meters)) \(u.rawValue)"
    }
    /// To one decimal, rounded down for the same reason.
    static func precise(_ d: Double) -> String { number((d * 1000 + 1e-9).rounded(.down) / 10) + "%" }
    static func percent(_ d: Double) -> String {
        // Never round a miss away: 99.6% isn't 100%.
        let p = d * 100
        if p > 99, p < 100 { return String(format: "%.1f%%", (p * 10).rounded(.down) / 10) }
        return "\(Int(p.rounded()))%"
    }
}

// MARK: - Logs

struct FoodEntry: Codable, Equatable, Identifiable {
    var id = newID()
    var at: Date
    var title: String
    var detail: String?
    var nutrients: [String: Double]
    var estimated: Bool
    var attachmentID: String?

    var day: Day { Day(containing: at) }
}

struct Measurement: Codable, Equatable, Identifiable {
    var id = newID()
    /// Lowercase and stable, e.g. "body weight", "body fat", "lean mass left arm".
    var name: String
    var value: Double
    var unit: String
    var at: Date
    var source: String
    var note: String?
}

/// Something the coach has decided to say, or think about, later.
struct CheckIn: Codable, Equatable, Identifiable {
    var id = newID()
    var at: Date
    /// Sent word for word as a notification and a chat message, so it works offline.
    var message: String
    /// What the coach wants to look at when the user next opens the app after this.
    var followUp: String?
    var repeatDays: Int?
    var delivered = false
    /// The promise it's about, for texts the coach leaves while the app is closed (`Away`).
    var about: String?
}

// MARK: - Chat

struct ChatMessage: Codable, Equatable, Identifiable {
    enum Role: String, Codable { case user, coach, activity, notice }

    var id = newID()
    var role: Role
    var text: String
    var at = Date.now
    var attachments: [Attachment] = []
    var question: Question?
    var link: Link?
    var symbol: String?
    var sources: [Source]?
    /// The promise an activity line is about, if it's about one.
    var commitmentID: String?
    /// Joints found in each attached still, when it's a form check. Unit square, origin bottom left.
    var joints: [[String: CGPoint]]?
    /// Sent while the app was closed. The personal app, where that's a Mac's work, uses the same name.
    var fromMac: Bool?

    struct Question: Codable, Equatable {
        var options: [String]
        var multiple = false
        var placeholder: String?
        var answered = false
    }
    /// A native card the coach can put in the chat.
    enum Link: Codable, Equatable {
        case movement(String)
        case connect(String)
        case plan
        case workout(String)
        case swap(Swap)
        case meals(String)
        case recipe(plan: String, id: String)
        case form(FormFix)
    }
    /// One frame of a form check with the part that's off, and where it should be.
    struct FormFix: Codable, Equatable {
        var attachmentID: String, joints: [String: CGPoint]
        /// The part turns about `pivot`.
        var pivot: String, end: String
        /// Degrees clockwise in the picture.
        var turn: Double
    }
    /// One exercise for another, waiting for a yes.
    struct Swap: Codable, Equatable {
        var exerciseID: String, old: String, oldMovement: String?
        var new: Exercise
        /// nil until they choose.
        var taken: Bool?
    }
    struct Source: Codable, Equatable, Hashable {
        var title: String
        var url: String
    }
}

struct Attachment: Codable, Equatable, Identifiable, Hashable {
    var id = newID()
    var kind: Kind
    var name: String
    var mime: String

    enum Kind: String, Codable { case image, pdf, text }
}
