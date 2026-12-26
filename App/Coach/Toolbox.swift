import Foundation

/// What a tool did: the result Claude reads, and what the person sees of it.
struct ToolOutcome {
    var result: JSON
    /// Small line in the chat, e.g. "Swapped bench for floor press".
    var activity: (symbol: String, text: String)?
    /// The promise that line is about.
    var about: String?
    var message: ChatMessage?

    init(_ result: JSON = "Done.", activity: (String, String)? = nil, about: String? = nil, message: ChatMessage? = nil) {
        self.result = result
        self.about = about
        self.activity = activity.map { (symbol: $0.0, text: $0.1) }
        self.message = message
    }
}

struct CoachTool {
    let name: String
    let description: String
    let schema: JSON
    let run: @MainActor (JSON) async throws -> ToolOutcome

    init<Input: Decodable>(_ name: String, _ description: String, _ schema: JSON, _ run: @escaping @MainActor (Input) async throws -> ToolOutcome) {
        self.name = name
        self.description = description
        self.schema = schema
        self.run = { json in try await run(json.decode(Input.self)) }
    }

    var definition: JSON {
        .obj(["name": .string(name), "description": .string(description), "input_schema": schema, "eager_input_streaming": true])
    }
}

enum Screen: String, CaseIterable { case today, plan, coach, progress, workout, food, form_check, settings }

/// Doors out of the store that some tools need. Tests and demo mode leave them at their defaults.
@MainActor
struct ToolServices {
    var open: (Screen) -> Void = { _ in }
    var readHealth: ([String], Int) async throws -> JSON = { _, _ in throw StoreError("Apple Health isn't connected. Offer the connect_health card.") }
    var readCalendar: (Int) async throws -> JSON = { _ in throw StoreError("The calendar isn't connected. Offer the connect_calendar card.") }
    /// Has an animation made for an exercise. With a complaint, made again.
    var animate: (String, String?) -> Void = { _, _ in }
}

@MainActor
struct Toolbox {
    let store: Store
    var services = ToolServices()
    var today: () -> Day = { .today }

    /// How often in a row a tool was turned down only for long text.
    private final class Tries { var count: [String: Int] = [:] }
    private let tries = Tries()

    static let webSearch: JSON = ["type": "web_search_20260318", "name": "web_search", "max_uses": 6]

    /// Runs a tool call. Never throws: Claude gets a readable error and can fix its own mistake.
    func call(_ name: String, _ input: JSON) async -> (outcome: ToolOutcome, isError: Bool) {
        guard let tool = tools.first(where: { $0.name == name }) else { return (.init(.string("There's no tool called \(name).")), true) }
        let problems = S.problems(input, against: tool.schema)
        guard problems.isEmpty else { return (.init(.string("Nothing was changed. Fix these and call again:\n" + problems.prefix(12).joined(separator: "\n"))), true) }
        let long = S.tooLong(input, against: tool.schema, unless: isOld)
        // Twice is enough. Every screen can hold long text, and a wordy plan beats no plan.
        if !long.isEmpty, tries.count[name, default: 0] < 2 {
            tries.count[name, default: 0] += 1
            return (.init(.string("Nothing was changed: some of the text is too long for a screen. Say it shorter instead of cutting it off, keep the rest as it was, and call again. Explaining belongs in chat.\n" + long.joined(separator: "\n"))), true)
        }
        tries.count[name] = nil
        let strange = Self.unknownSports(input)
        guard strange.isEmpty else { return (.init(.string("Nothing was changed. No sport is called \(strange.sorted().joined(separator: ", ")). Leave it out, or use one of: \(Sport.names.joined(separator: ", ")).")), true) }
        do {
            var out = try await tool.run(normalize(input))
            // Told straight away, while the plan is still in hand.
            if ["set_plan", "save_workout", "edit_workout", "start_workout", "restore_plan", "set_plates", "set_bars"].contains(name) {
                let cant = store.cantLoad((store.plan?.workouts.flatMap(\.exercises) ?? []) + (store.activeSession?.blocks.flatMap(\.exercises) ?? []))
                if !cant.isEmpty, case .object = out.result { out.result["cant_load_with_their_plates"] = .array(cant.prefix(12).map(JSON.string)) }
            }
            return (out, false)
        } catch let e as DecodingError {
            return (.init(.string("Nothing was changed. " + Self.explain(e))), true)
        } catch {
            return (.init(.string("Nothing was changed. " + error.localizedDescription)), true)
        }
    }

    /// Text that's already saved, or that they typed themselves, may stay as long as it is. That way an old plan can be changed without rewriting it.
    private func isOld(_ s: String) -> Bool {
        func has(_ j: JSON) -> Bool { j.string == s || j.array?.contains(where: has) == true || j.members?.contains { has($0.value) } == true }
        return store.chat.contains { $0.role == .user && $0.text.contains(s) }
            || store.plan.map { has(.encoding($0)) || $0.nutrition?.guidelines.contains { $0.contains(s) } == true } == true
            || store.mealPlans.contains { has(.encoding($0)) } || store.activeSession.map { has(.encoding($0)) } == true
            || store.checkIns.contains { $0.message == s } || store.foods.contains { $0.title == s || $0.detail == s }
    }

    private static func explain(_ e: DecodingError) -> String {
        switch e {
        case .dataCorrupted(let c), .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c):
            let path = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
            return path.isEmpty ? c.debugDescription : "\(path): \(c.debugDescription)"
        @unknown default: return e.localizedDescription
        }
    }

    private static func unknownSports(_ j: JSON) -> Set<String> {
        switch j {
        case .array(let a): a.reduce(into: []) { $0.formUnion(unknownSports($1)) }
        case .object(let m): m.reduce(into: []) { out, m in
            if m.key == "sport", let s = m.value.string { if !s.isEmpty, Sport.health(s) == nil { out.insert(s) } } else { out.formUnion(unknownSports(m.value)) }
        }
        default: []
        }
    }

    /// Expands {"count": 4} set shorthand and fills in the person's units.
    func normalize(_ j: JSON) -> JSON {
        switch j {
        case .array(let a): return .array(a.map(normalize))
        case .object(var members):
            // Kilometers show by themselves. Whoever runs miles gets miles, and laps under one stay in meters.
            if let m = members.first(where: { $0.key == "meters" })?.value.double, m >= 1000, !members.contains(where: { $0.key == "distance_unit" }) {
                let unit = DistanceUnit.fitting(m, home: store.profile.distance)
                if unit != .km { members.append(.init(key: "distance_unit", value: .string(unit.rawValue))) }
            }
            return .object(members.map { m in
                guard m.key == "sets", let sets = m.value.array else { return .init(key: m.key, value: normalize(m.value)) }
                let expanded = sets.flatMap { s -> [JSON] in
                    var s = s
                    let n = min(max(s["count"]?.int ?? 1, 1), 50)
                    s["count"] = nil
                    if s["weight"] != nil, s["weight_unit"] == nil { s["weight_unit"] = .string(store.profile.weightUnit) }
                    return Array(repeating: normalize(s), count: n)
                }
                return .init(key: m.key, value: .array(expanded))
            })
        default: return j
        }
    }

    // MARK: Shared schemas

    private static let day = S.string("Day as YYYY-MM-DD. Defaults to today.")

    private static let schedule = S.object([
        "type": S.string("planned is due on exactly the days you give it with plan_sessions, for a build where each week differs or workouts that take turns. The others repeat.", oneOf: ["weekdays", "every_days", "times_per_week", "dates", "planned"]),
        "weekdays": S.array(S.integer(min: 1, max: 7), "For weekdays: 1 = Monday to 7 = Sunday."),
        "every_days": S.integer("For every_days: 1 is daily, 2 is every other day.", min: 1, max: 365),
        "from": S.string("For every_days: the day counting starts, YYYY-MM-DD."),
        "times": S.integer("For times_per_week: how many, on any days they like.", min: 1, max: 7),
        "dates": S.array(S.string(), "For dates: YYYY-MM-DD."),
    ], required: ["type"])

    private static let setSpec = S.object([
        "count": S.integer("Repeat this set this many times. Use instead of writing identical sets.", min: 1, max: 50),
        "reps": S.integer(min: 1, max: 1000),
        "reps_max": S.integer("Top of a rep range.", min: 1, max: 1000),
        "weight": S.number("Total weight. For a barbell that includes the bar; for one loaded end, such as a landmine, only the plates. Plan weights their plates can make.", min: 0),
        "weight_unit": S.string("Defaults to their unit."),
        "seconds": S.integer("Timed work: holds, carries, intervals, stretches. The app runs the timer.", min: 1, max: 86_400),
        "meters": S.number("Any distance, always in meters. 1 mile is 1609.34, 1 yard 0.9144.", min: 0),
        "distance_unit": distanceUnit,
        "load": S.string("Resistance that isn't a number, e.g. red band, light band doubled.", limit: Limit.name),
        "rpe": S.number(min: 1, max: 10),
        "side": S.string("e.g. left, right, each side", limit: Limit.name),
        "label": S.string("Anything the other fields can't say. Always on screen, so it's the place for a target: AMRAP, tempo 3-1-1, zone 2, 5:10 /km.", limit: Limit.target),
        "rest": S.integer("Seconds of rest after this set. The app runs the timer.", min: 0, max: 3600),
    ])

    /// Every place a change says why. It lands on their screen, in chat or under What changed on Plan, so it's written to them.
    static let reason = S.string("What changed or why, as a short past-tense line. They read it on screen, so write it to them: Swapped bench for floor press, no 17.5s at your gym. Never write about them as he, she, they or by name.", limit: Limit.line)

    private static let distanceUnit = S.string("How it's shown. Leave it out for their usual one.", oneOf: DistanceUnit.allCases.map(\.rawValue))
    private static let sport = S.string("The kind of training, by Apple Health's name for it: running, walking, cycling, swimming, rowing, hiking, yoga, strength, physical therapy, and so on. A wrong one gets you the whole list. It matches the session to what their watch records, so set it on cardio.")

    private static let ask = S.array(S.object([
        "text": S.string("Short, e.g. How's the knee?", limit: Limit.line), "what": S.string("What the answer is saved as: pain, effort, energy, or your own word.", limit: Limit.value), "where": S.string("e.g. left knee", limit: Limit.name),
        "options": S.array(S.string(limit: Limit.answer), "Answers to tap. Leave out for a scale from 0 to 10.", min: 2, max: 5),
        "low": S.string("For a scale, what 0 means, e.g. no pain.", limit: Limit.end), "high": S.string("What 10 means, e.g. worst it gets.", limit: Limit.end),
    ], required: ["text", "what"]), "Only what you'll act on. They can always skip it.", max: 3)

    /// The same exercise without the explanations, for its other versions.
    private static let plain = S.object([
        "name": S.string(limit: Limit.exercise), "movement": S.string(), "cue": S.string(limit: Limit.line), "sport": S.string(),
        "sets": S.array(S.object([
            "count": S.integer(min: 1, max: 50), "reps": S.integer(min: 1, max: 1000), "reps_max": S.integer(min: 1, max: 1000), "weight": S.number(min: 0), "weight_unit": S.string(), "seconds": S.integer(min: 1, max: 86_400),
            "meters": S.number(min: 0), "distance_unit": S.string(oneOf: DistanceUnit.allCases.map(\.rawValue)), "load": S.string(limit: Limit.name), "rpe": S.number(min: 1, max: 10), "side": S.string(limit: Limit.name), "label": S.string(limit: Limit.target), "rest": S.integer(min: 0, max: 3600),
        ]), min: 1),
        "bar": S.object(["weight": S.number(min: 0, max: 500), "sides": S.integer(min: 0, max: 2)], required: ["sides"]),
    ], required: ["name", "sets"], "Its fields work like the exercise's own.")

    private static let exercise = S.object([
        "id": S.string("Leave out for new exercises."),
        "name": S.string(limit: Limit.exercise),
        "movement": S.string("3D demo to show. Only set it when the demo is the same movement and equipment. Leave it out otherwise and the app has one made for it, so use the exercise's full, specific name.", oneOf: MovementLibrary.keys),
        "cue": S.string("One short thing to think about.", limit: Limit.line),
        "sets": S.array(setSpec, min: 1),
        "bar": bar,
        "sport": sport,
        "options": S.array(S.object([
            "label": S.string("e.g. Easier, With a chair, Harder, Indoors", limit: Limit.version), "when": S.string("When to use it, e.g. For days the knee is sore. Shown in place of the cue.", limit: Limit.line), "exercise": plain,
        ], required: ["label", "exercise"]), "Other versions they can switch to with one tap mid-workout, without waiting for you.", max: 4),
        "ask": ask,
    ], required: ["name", "sets"])

    private static let bar = S.object([
        "weight": S.number("Empty weight of the bar, sled or carriage, in the sets' unit. Leave it out for their usual bar. 0 when only the plates count.", min: 0, max: 500),
        "sides": S.integer("2 for plates on both ends or sides, 1 for one end such as a landmine or T-bar, where only the plates count, 0 for no plates: dumbbells, cables, machines with a pin.", min: 0, max: 2),
    ], required: ["sides"], "How it's loaded, so the app can show which plates to put on. Set it on every weighted exercise. The weight on a set is the total, bar included.")

    private static let block = S.object([
        "id": S.string("Leave out for new blocks."),
        "title": S.string("e.g. Warm-up, Main lift, Finisher", limit: Limit.name),
        "role": S.string("warmup, main, cooldown, or your own word."),
        "alternate": S.bool("true rotates through the exercises set by set: supersets, circuits."),
        "note": S.string("Shown to them while they do the block.", limit: Limit.line),
        "exercises": S.array(exercise, min: 1),
    ], required: ["title", "role", "exercises"])

    private static let workout = S.object([
        "id": S.string("Keep the same id to update a workout. Choose a short readable one for new workouts, e.g. push-a."),
        "title": S.string(limit: Limit.name),
        "focus": S.string("A few words, e.g. Chest and triceps.", limit: Limit.line),
        "minutes": S.integer("Realistic length with rest.", min: 1, max: 1440),
        "blocks": S.array(block, "Include a warm-up and a cool-down unless there's a reason not to.", min: 1),
        "ask": ask,
    ], required: ["id", "title", "blocks"])

    private static let promise = S.object([
        "id": S.string("Keep the id to change an existing promise and its history. Leave out for new ones."),
        "title": S.string("Something fully in their control, e.g. Train, Hit protein, In bed by 11. Never an outcome like a weight or a PR.", limit: Limit.name),
        "detail": S.string("One short line.", limit: Limit.line),
        "kind": S.string("workout for any kind of training, nutrition, sleep, habit, or your own word. Food promises must be nutrition so the one-tap honest button covers them."),
        "symbol": S.string("SF Symbol name."),
        "workout_id": S.string("The workout this promise starts, the same one every time. Finishing it keeps the promise. Workouts that take turns, like A and B or push, pull and legs, go on their days instead: schedule type planned, then plan_sessions. With times_per_week, change this to the next one after each workout."),
        "schedule": schedule,
        "check": S.object([
            "source": S.string("health reads Apple Health. food reads what they log here.", oneOf: ["health", "food"]),
            "metric": S.string("For health: steps, active_kcal, exercise_minutes, sleep_hours, mindful_minutes, water_ml. For food: a nutrient key such as protein_g."),
            "min": S.number(), "max": S.number(),
        ], required: ["source", "metric"], "Lets it tick itself off from data."),
        "cloth": S.string("The fabric that stands for this promise in their quilt. Leave it out unless they ask; the app picks one and keeps it.", oneOf: Cloth.allCases.map(\.rawValue)),
    ], required: ["title", "kind", "schedule"])

    /// A change can leave out what stays. A new plan can't.
    private static func nutrition(isNew: Bool) -> JSON {
        S.object([
            "summary": S.string("The approach in one sentence. It's on a card right above the targets, so don't repeat those.", limit: Limit.summary),
            "targets": S.array(S.object([
                "key": S.string("Nutrient key used on food logs: kcal, protein_g, carbs_g, fat_g, fiber_g, or your own."),
                "label": S.string("e.g. Protein", limit: Limit.name), "unit": S.string("e.g. g", limit: 8), "min": S.number(), "max": S.number(),
            ], required: ["key", "label", "unit"]), "The first four show on the card."),
            "guidelines": S.array(S.object(["heading": S.string("A few words that say it all by themselves.", limit: Limit.heading), "text": S.string("More about it, only seen when they tap the heading.", limit: Limit.folded)], required: ["heading"]), "Only what matters most.", max: 3),
            "meals": S.array(S.object(["title": S.string(limit: Limit.name), "detail": S.string(limit: Limit.line), "nutrients": S.map("Nutrient key to amount.")], required: ["title"]), "Examples. Leave them out when they have a meal plan.", max: 3),
        ], required: isNew ? ["summary"] : [])
    }

    // MARK: Inputs

    private struct PromiseInput: Decodable {
        var id: String?, title: String, detail: String?, kind: String, symbol: String?, workout_id: String?
        var schedule: Due
        var check: AutoCheck?
        var cloth: Cloth?

        /// "planned" isn't a schedule of its own: it's the days of its sessions.
        struct Due: Decodable {
            var planned = false, schedule = Schedule.dates([])
            init(from d: Decoder) throws {
                struct Kind: Decodable { var type: String }
                guard try Kind(from: d).type != "planned" else { planned = true; return }
                schedule = try Schedule(from: d)
                if schedule == .dates([]) { throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "dates needs at least one day")) }
            }
        }

        func commitment(updating old: Commitment?, from day: Day) -> Commitment {
            var c = old ?? Commitment(id: id ?? newID(), title: title, kind: kind, phases: [])
            c.title = title; c.detail = detail; c.kind = kind; c.symbol = symbol; c.workoutID = workout_id; c.check = check
            if !schedule.planned { c.plannedFrom = nil; c.setSchedule(schedule.schedule, from: day) }
            // Saved again, it keeps its days and its pauses.
            else if c.plannedFrom == nil || !c.isCurrent(day) { c.plannedFrom = day; c.setSchedule(.dates([]), from: day) }
            return c
        }
    }
    private struct NutritionInput: Decodable {
        struct Point: Decodable { var heading: String, text: String? }
        var summary: String?, targets: [NutritionPlan.Target]?, guidelines: [Point]?, meals: [NutritionPlan.Meal]?
        /// What's left out stays as it was.
        func plan(changing old: NutritionPlan? = nil) -> NutritionPlan {
            .init(summary: summary ?? old?.summary ?? "", targets: targets ?? old?.targets ?? [], guidelines: guidelines?.map { Guideline.saved(heading: $0.heading, text: $0.text) } ?? old?.guidelines ?? [], meals: meals ?? old?.meals ?? [])
        }
    }
    private struct Empty: Decodable {}

    /// A promise already settled today still counts today, so it ends tomorrow.
    private func lastDay(of c: Commitment) -> Day { store.entry(c.id, on: today()) == nil ? today() : today().adding(1) }

    private func promise(for workoutID: String?) -> String? { workoutID.flatMap { id in store.commitments.first { $0.workoutID == id }?.id } }

    private func requireWorkout(_ id: String?, in workouts: [Workout]) throws {
        if let id, !workouts.contains(where: { $0.id == id }) { throw StoreError("There's no workout with id \(id). Create it first or leave workout_id out.") }
    }
    func day(_ d: Day?) throws -> Day {
        let d = d ?? today()
        guard d <= today().adding(1) else { throw StoreError("\(d.key) is in the future.") }
        return d
    }

    // MARK: Tools

    var tools: [CoachTool] { reading + planning + training + logging + cooking + talking }

    private var reading: [CoachTool] {
        struct ReadInput: Decodable { var sections: [String]; var days: Int? }
        struct HealthInput: Decodable { var metrics: [String]; var days: Int? }
        struct CalendarInput: Decodable { var days: Int? }
        return [
            CoachTool("read_data", "Read anything the app knows, with ids. You already get a short snapshot with every message, so use this for detail and history.", S.object([
                "sections": S.array(S.string(oneOf: Snapshot.sections), min: 1),
                "days": S.integer("How far back for logs and history, and both ways for calendar. Default 14.", min: 1, max: 400),
            ], required: ["sections"])) { (i: ReadInput) in
                .init(Snapshot(store: store, today: today()).read(i.sections, days: i.days ?? 14))
            },
            CoachTool("read_health", "Daily values from Apple Health, which also carries data from Whoop, Oura, Garmin, Strava, scales and other apps that sync to it.", S.object([
                "metrics": S.array(S.string(oneOf: HealthMetric.allCases.map(\.rawValue)), min: 1),
                "days": S.integer("Default 14.", min: 1, max: 365),
            ], required: ["metrics"])) { (i: HealthInput) in
                .init(try await services.readHealth(i.metrics, i.days ?? 14), activity: ("heart", "Checked Apple Health"))
            },
            CoachTool("read_calendar", "Busy times from their calendar, to fit training around real life.", S.object(["days": S.integer("Days ahead. Default 7.", min: 1, max: 30)])) { (i: CalendarInput) in
                .init(try await services.readCalendar(i.days ?? 7), activity: ("calendar", "Checked your calendar"))
            },
        ]
    }

    private var planning: [CoachTool] { plan + road }

    private func isSettled(_ promise: String, _ d: Day) -> Bool { d < today() || (d == today() && store.entry(promise, on: d) != nil) }
    private func brief(_ s: PlannedSession) -> JSON { .obj(["id": .string(s.id), "day": .string(s.day.key), "title": .string(s.title)]) }

    private var road: [CoachTool] {
        struct RoadInput: Decodable { var events: [Road.Event]?; var stretches: [Road.Stretch]?; var reason: String? }
        struct Sessions: Decodable {
            var sessions: [S]?; var remove_ids: [String]?; var reason: String?
            struct S: Decodable { var id: String?, promise_id: String?, day: Day?, title: String?, note: String?, sport: String?, meters: Double?, distance_unit: DistanceUnit?, seconds: Int?, target: String?, workout_id: String? }
        }
        return [
            CoachTool("set_road", "Where the plan is heading, for anything with a date or a long build: a race, a season, getting back after surgery. It shows on Plan as a strip of weeks with the training in it. Leave out a list to keep it, send one to replace it, send both empty to take the road away.", S.object([
                "events": S.array(S.object(["id": S.string("Keep it when you change one."), "title": S.string("e.g. Riverside Marathon", limit: Limit.name), "day": S.string("YYYY-MM-DD"), "note": S.string(limit: Limit.line)], required: ["title", "day"]), "Dates that matter: a race, a tune-up, a trip, a scan."),
                "stretches": S.array(S.object(["id": S.string("Keep it when you change one."), "title": S.string("e.g. Base, Build, Taper, Back to stairs", limit: Limit.name), "from": S.string("First day, YYYY-MM-DD."), "to": S.string("Last day, YYYY-MM-DD."), "focus": S.string("What these weeks are for.", limit: Limit.line)], required: ["title", "from", "to"]), "Weeks with one idea. They can't overlap. Gaps are fine."),
                "reason": Self.reason,
            ])) { (i: RoadInput) in
                guard i.events != nil || i.stretches != nil else { throw StoreError("Pass events, stretches or both.") }
                var next = store.plan?.road ?? Road()
                if let e = i.events { next.events = e }
                if let s = i.stretches { next.stretches = s }
                if let p = next.problem { throw StoreError(p) }
                next.sort()
                let days = next.events.map(\.day) + next.stretches.flatMap { [$0.from, $0.to] }
                if let a = days.min(), let b = days.max(), a.days(until: b) > 1100 { throw StoreError("That's more than three years. Plan the part that matters now.") }
                store.changePlan(reason: i.reason ?? "Changed the road ahead") { $0.road = next.isEmpty ? nil : next }
                return .init(.obj(["ok": true, "road": store.plan?.road.map(JSON.encoding)]), activity: ("point.topleft.down.to.point.bottomright.curvepath", next.isEmpty ? "Took the road away" : "Mapped the road ahead"))
            },
            CoachTool("plan_sessions", "Say what a promise is on given days: one session per promise per day, all or nothing. The promise needs schedule type planned, and is then due on exactly these days. An outline is enough (title, sport, and a distance or a time), so sketch the weeks far out in a line each and give the next week or two a workout_id where they need detail. Days before today can't change.", S.object([
                "sessions": S.array(S.object([
                    "id": S.string("Only to change one. What you leave out stays, and an empty text clears it. A new distance or time takes the place of both."),
                    "promise_id": S.string("Needed for a new one."), "day": S.string("YYYY-MM-DD. Needed for a new one."), "title": S.string("e.g. Long run. Needed for a new one.", limit: Limit.name),
                    "note": S.string("One thing to keep in mind.", limit: Limit.line), "sport": Self.sport,
                    "meters": S.number("Always in meters. 1 mile is 1609.34, 1 yard 0.9144.", min: 1), "distance_unit": Self.distanceUnit, "seconds": S.integer("Planned time.", min: 1, max: 86_400),
                    "target": S.string("How it should feel or go: easy, zone 2, 5:10 /km.", limit: Limit.target), "workout_id": S.string("A workout in the plan, for the detail."),
                ])),
                "remove_ids": S.array(S.string()), "reason": Self.reason,
            ])) { (i: Sessions) in
                guard i.sessions?.isEmpty == false || i.remove_ids?.isEmpty == false else { throw StoreError("Pass sessions, remove_ids or both.") }
                guard let plan = store.plan else { throw StoreError("There's no plan yet.") }
                var all = plan.sessions ?? []
                @MainActor func find(_ id: String) throws -> Int {
                    guard let at = all.firstIndex(where: { $0.id == id }) else { throw StoreError("No planned session with id \(id). Leave id out to add one.") }
                    guard !isSettled(all[at].promiseID, all[at].day) else { throw StoreError("\(all[at].title) on \(all[at].day.key) has already been settled, so it stays as it was.") }
                    return at
                }
                for id in i.remove_ids ?? [] { all.remove(at: try find(id)) }
                var touched: [String] = []
                for s in i.sessions ?? [] {
                    let at = try s.id.map { try find($0) }
                    var n: PlannedSession
                    if let at { n = all[at] } else {
                        guard let p = s.promise_id, let d = s.day, let t = s.title, !t.isEmpty else { throw StoreError("A new session needs promise_id, day and title.") }
                        n = PlannedSession(promiseID: p, day: d, title: t)
                    }
                    func text(_ new: String?, _ old: String?) -> String? { new.map { $0.isEmpty ? nil : $0 } ?? old }
                    n.promiseID = s.promise_id ?? n.promiseID; n.day = s.day ?? n.day; n.title = text(s.title, n.title) ?? n.title
                    n.note = text(s.note, n.note); n.sport = text(s.sport, n.sport)?.lowercased(); n.target = text(s.target, n.target); n.workoutID = text(s.workout_id, n.workoutID)
                    if s.meters != nil || s.seconds != nil { n.meters = s.meters; n.seconds = s.seconds; n.distanceUnit = s.distance_unit } else if let u = s.distance_unit { n.distanceUnit = u }
                    guard let c = store.commitment(n.promiseID) else { throw StoreError("No promise with id \(n.promiseID).") }
                    guard let from = c.plannedFrom, c.isCurrent(today()) else { throw StoreError("\(c.title) isn't planned day by day. Save it with schedule type planned first.") }
                    guard !isSettled(c.id, n.day) else { throw StoreError(n.day < today() ? "\(n.day.key) is over." : "\(c.title) is already settled today. Plan it from tomorrow.") }
                    guard n.day >= from else { throw StoreError("\(c.title) only starts on \(from.key).") }
                    guard today().days(until: n.day) <= 1100 else { throw StoreError("\(n.day.key) is too far ahead.") }
                    try requireWorkout(n.workoutID, in: plan.workouts)
                    if let at { all[at] = n } else { all.append(n) }
                    touched.append(n.id)
                }
                for (_, same) in Dictionary(grouping: all, by: { "\($0.promiseID)@\($0.day.key)" }) where same.count > 1 {
                    throw StoreError("\(same.map(\.title).joined(separator: " and ")) are the same promise on \(same[0].day.key). Two sports in a day are two promises, or one workout with two exercises.")
                }
                let gone = i.remove_ids?.count ?? 0
                func line() -> String {
                    if touched.isEmpty { return gone == 1 ? "Took out a session" : "Took out \(gone) sessions" }
                    guard touched.count == 1, let s = all.first(where: { $0.id == touched[0] }) else { return "Planned \(touched.count) sessions" }
                    return "\(s.title), \(s.day.friendly.lowercased())"
                }
                let said = line()
                store.changePlan(reason: i.reason ?? said) { p in p.sessions = all; p.settleSessions(today: today()) }
                let now = (store.plan?.sessions ?? []).filter { touched.contains($0.id) }
                let skipped = now.filter { store.commitment($0.promiseID)?.isActive(on: $0.day) == false }
                return .init(.obj(["ok": true, "sessions": .array(now.map(brief)), "skipped_by_a_pause": skipped.isEmpty ? nil : .array(skipped.map(brief))]),
                             activity: ("calendar", said), about: Set(now.map(\.promiseID)).count == 1 ? now[0].promiseID : nil)
            },
        ]
    }

    private var plan: [CoachTool] {
        struct PlanInput: Decodable {
            var title: String, summary: String, reason: String?, starts_on: Day?
            var promises: [PromiseInput], workouts: [Workout]?, nutrition: NutritionInput?
        }
        struct SavePromise: Decodable { var promise: PromiseInput; var from: Day? }
        struct IDReason: Decodable { var id: String; var reason: String? }
        struct Resume: Decodable { var promise_ids: [String]? }
        struct Pause: Decodable { var promise_ids: [String]?; var from: Day?; var resume_on: Day }
        struct SaveWorkout: Decodable { var workout: Workout; var reason: String? }
        struct NutritionChange: Decodable { var nutrition: NutritionInput?; var reason: String? }

        return [
            CoachTool("set_plan", "Create the whole plan or replace it. For smaller changes use the narrower tools. Promises you leave out are retired; matching ids or titles keep their history. The road stays, and so do the sessions of promises that are still planned. Every version is saved and can be restored.", S.object([
                "title": S.string("Short and theirs, e.g. Strong for ski season.", limit: Limit.exercise),
                "summary": S.string("One line: what this is. Why it fits them belongs in chat.", limit: Limit.summary),
                "promises": S.array(Self.promise, "The few things they'll be measured on. Three to five is plenty to start: reliability comes from promises they can keep on a bad day.", min: 1),
                "workouts": S.array(Self.workout),
                "nutrition": Self.nutrition(isNew: true),
                "starts_on": S.string("YYYY-MM-DD. Defaults to today."),
                "reason": Self.reason,
            ], required: ["title", "summary", "promises"])) { (i: PlanInput) in
                let start = max(i.starts_on ?? today(), today())
                var workouts = i.workouts ?? []
                guard Set(workouts.map(\.id)).count == workouts.count else { throw StoreError("Two workouts share an id.") }
                let ids = i.promises.compactMap(\.id)
                guard Set(ids).count == ids.count else { throw StoreError("Two promises share an id.") }
                for w in workouts.indices { workouts[w].blocks.makeIDsUnique() }
                for p in i.promises { try requireWorkout(p.workout_id, in: workouts) }
                let replacing = store.plan != nil
                store.changePlan(reason: i.reason ?? "New plan") { plan in
                    var remaining = plan.commitments
                    var next: [Commitment] = i.promises.map { p in
                        let match = remaining.firstIndex { $0.id == p.id } ?? remaining.firstIndex { c in
                            // One that another promise asks for by its id isn't free, whatever it's called. Two would end up with the same id.
                            !ids.contains(c.id) && c.title.caseInsensitiveCompare(p.title) == .orderedSame
                        }
                        return p.commitment(updating: match.map { remaining.remove(at: $0) }, from: start)
                    }
                    for (n, p) in i.promises.enumerated() where p.cloth != nil { next[n].cloth = p.cloth }
                    next += remaining.map { c in
                        var c = c
                        c.setSchedule(nil, from: lastDay(of: c))
                        return c
                    }
                    plan = Plan(title: i.title, summary: i.summary, commitments: next, workouts: workouts, nutrition: i.nutrition?.plan(), road: plan.road, sessions: plan.sessions)
                    plan.settleSessions(today: today())
                }
                return .init(["ok": true, "promises": .array(store.commitments.filter { $0.isActive(on: start) }.map { ["id": .string($0.id), "title": .string($0.title)] })],
                             activity: ("checklist", replacing ? "Rebuilt your plan" : "Built your plan"))
            },
            CoachTool("save_promise", "Add a promise or change one. Past days keep the schedule they had.", S.object(["promise": Self.promise, "from": Self.day], required: ["promise"])) { (i: SavePromise) in
                try requireWorkout(i.promise.workout_id, in: store.plan?.workouts ?? [])
                let old = i.promise.id.flatMap(store.commitment)
                if i.promise.id != nil, old == nil { throw StoreError("No promise with that id. Leave id out to add a new one.") }
                let new = i.promise.commitment(updating: old, from: max(i.from ?? today(), today()))
                store.changePlan(reason: old == nil ? "Added \(new.title)" : "Changed \(new.title)") { p in
                    if let at = p.commitments.firstIndex(where: { $0.id == new.id }) { p.commitments[at] = new } else { p.commitments.append(new) }
                    if let cloth = i.promise.cloth { p.commitments.choose(cloth, for: new.id) }
                    p.settleSessions(today: today())
                }
                return .init(["ok": true, "id": .string(new.id)], activity: ("checkmark.circle", old == nil ? "Added \(new.title)" : "Updated \(new.title)"), about: new.id)
            },
            CoachTool("retire_promise", "Stop a promise from here on. Its history stays.", S.object(["id": S.string(), "reason": Self.reason], required: ["id"])) { (i: IDReason) in
                guard let c = store.commitment(i.id) else { throw StoreError("No promise with id \(i.id).") }
                store.changePlan(reason: i.reason ?? "Dropped \(c.title)") { p in
                    p.commitments[p.commitments.firstIndex { $0.id == i.id }!].setSchedule(nil, from: lastDay(of: c))
                    p.settleSessions(today: today())
                }
                return .init(activity: ("minus.circle", "Dropped \(c.title)"), about: c.id)
            },
            CoachTool("pause_promises", "Pause for travel, illness or injury so those days don't count against them. Call again to move the end of a pause; resume_promises lifts one. For a single day use log_promise with excused.", S.object([
                "promise_ids": S.array(S.string(), "Leave out to pause everything."),
                "from": Self.day, "resume_on": S.string("First day back, YYYY-MM-DD."),
            ], required: ["resume_on"])) { (i: Pause) in
                let from = max(i.from ?? today(), today())
                guard i.resume_on > from else { throw StoreError("resume_on has to be after the pause starts.") }
                for id in i.promise_ids ?? [] where store.commitment(id) == nil { throw StoreError("No promise with id \(id).") }
                var all = store.commitments
                let paused = all.indices.filter { i.promise_ids?.contains(all[$0].id) ?? true }.filter { all[$0].pause(from: from, until: i.resume_on) }.map { all[$0].title }
                guard !paused.isEmpty else { throw StoreError("None of those promises has anything to pause.") }
                store.changePlan(reason: "Paused until \(i.resume_on.friendly)") { $0.commitments = all }
                let skipped = (store.plan?.sessions ?? []).filter { $0.day >= from && $0.day < i.resume_on && i.promise_ids?.contains($0.promiseID) ?? true && !isSettled($0.promiseID, $0.day) }
                return .init(.obj(["paused": .array(paused.map(JSON.string)), "sessions_skipped": skipped.isEmpty ? nil : .array(skipped.map(brief))]), activity: ("pause.circle", "Paused until \(i.resume_on.friendly)"))
            },
            CoachTool("resume_promises", "Lift a pause: ends one under way from today, or calls off one that hasn't begun. History and schedule stay as they were.", S.object([
                "promise_ids": S.array(S.string(), "Leave out to resume everything that's paused."),
            ])) { (i: Resume) in
                for id in i.promise_ids ?? [] where store.commitment(id) == nil { throw StoreError("No promise with id \(id).") }
                var all = store.commitments
                let back = all.indices.filter { i.promise_ids?.contains(all[$0].id) ?? true }.filter { all[$0].resume(on: today()) }.map { all[$0].title }
                guard !back.isEmpty else { throw StoreError("None of those promises is paused.") }
                store.changePlan(reason: "Lifted the pause") { $0.commitments = all }
                return .init(["resumed": .array(back.map(JSON.string))], activity: ("play.circle", back.count == 1 ? "\(back[0]) is back on" : "\(back.count) promises are back on"))
            },
            CoachTool("save_workout", "Create or fully rewrite one planned workout. To change the workout running right now use edit_workout with target live.", S.object(["workout": Self.workout, "reason": Self.reason], required: ["workout"])) { (i: SaveWorkout) in
                var w = i.workout
                w.blocks.makeIDsUnique()
                let exists = store.workout(w.id) != nil
                store.changePlan(reason: i.reason ?? "\(exists ? "Rewrote" : "Added") \(w.title)") { p in
                    if let at = p.workouts.firstIndex(where: { $0.id == w.id }) { p.workouts[at] = w } else { p.workouts.append(w) }
                }
                return .init(["ok": true, "id": .string(w.id)], activity: ("dumbbell", exists ? "Rewrote \(w.title)" : "Added \(w.title)"), about: promise(for: w.id))
            },
            CoachTool("delete_workout", "Remove a planned workout. Promises that start it lose the link but stay.", S.object(["id": S.string(), "reason": Self.reason], required: ["id"])) { (i: IDReason) in
                guard let w = store.workout(i.id) else { throw StoreError("No workout with id \(i.id).") }
                store.changePlan(reason: i.reason ?? "Removed \(w.title)") { p in
                    p.workouts.removeAll { $0.id == i.id }
                    for n in p.commitments.indices where p.commitments[n].workoutID == i.id { p.commitments[n].workoutID = nil }
                    p.settleSessions(today: today())
                }
                return .init(activity: ("trash", "Removed \(w.title)"))
            },
            CoachTool("set_nutrition", "Change the food side of the plan. Inside nutrition, whatever you leave out stays as it was, so only send what changes. A list you send replaces that list. Leave out nutrition itself to remove all of it.", S.object(["nutrition": Self.nutrition(isNew: false), "reason": Self.reason])) { (i: NutritionChange) in
                store.changePlan(reason: i.reason ?? "Changed nutrition") { p in p.nutrition = i.nutrition?.plan(changing: p.nutrition) }
                return .init(activity: ("fork.knife", i.nutrition == nil ? "Removed nutrition targets" : "Updated your nutrition"))
            },
            CoachTool("restore_plan", "Go back to a saved plan version. Get ids from read_data plan_versions.", S.object(["id": S.string()], required: ["id"])) { (i: IDReason) in
                try store.restorePlan(i.id, today: today())
                return .init(activity: ("arrow.uturn.backward", "Went back to an earlier plan"))
            },
        ]
    }

    private var training: [CoachTool] {
        struct Start: Decodable { var workout_id: String?; var workout: Workout?; var session_id: String? }
        struct Edit: Decodable { var target: String; var edits: [Op]; var summary: String }
        struct Op: Decodable {
            var op: String
            var exercise_id: String?, block_id: String?, after_exercise_id: String?, position: Int?
            var exercise: Exercise?, block: Block?, blocks: [Block]?, sets: [WorkSet]?, option_id: String?
            var title: String?, note: String?, alternate: Bool?

            func edit() throws -> WorkoutEdit {
                func need<T>(_ v: T?, _ name: String) throws -> T {
                    guard let v else { throw StoreError("\(op) needs \(name).") }
                    return v
                }
                switch op {
                case "replace_exercise": return try .replaceExercise(id: need(exercise_id, "exercise_id"), with: need(exercise, "exercise"))
                case "add_exercise": return try .addExercise(blockID: need(block_id, "block_id"), afterID: after_exercise_id, need(exercise, "exercise"))
                case "remove_exercise": return try .removeExercise(id: need(exercise_id, "exercise_id"))
                case "move_exercise": return try .moveExercise(id: need(exercise_id, "exercise_id"), blockID: need(block_id, "block_id"), position: need(position, "position"))
                case "set_sets": return try .setSets(exerciseID: need(exercise_id, "exercise_id"), need(sets, "sets"))
                case "add_block": return try .addBlock(need(block, "block"), position: position)
                case "remove_block": return try .removeBlock(id: need(block_id, "block_id"))
                case "update_block": return try .updateBlock(id: need(block_id, "block_id"), title: title, note: note, alternate: alternate)
                default: return try .replaceAll(need(blocks, "blocks"))
                }
            }
        }
        struct Mark: Decodable { var set_id: String?; var status: WorkSet.Status; var reps: Int?; var weight: Double?; var seconds: Int?; var meters: Double?; var distance_unknown: Bool? }
        struct Timer: Decodable { var action: String; var seconds: Int? }
        struct Finish: Decodable { var note: String?; var discard: Bool? }
        struct Focus: Decodable { var set_id: String }
        struct Offer: Decodable { var exercise_id: String; var exercise: Exercise }
        struct SessionID: Decodable { var id: String }
        struct Feeling: Decodable {
            var what: String, place: String?, score: Double?, note: String?, set_id: String?, session_id: String?
            enum CodingKeys: String, CodingKey { case what, score, note, set_id, session_id, place = "where" }
        }

        func live() -> JSON { store.activeSession.map { Snapshot.session($0) } ?? .null }

        return [
            CoachTool("start_workout", "Start a session and open it. Pass a planned session's id, a planned workout's id, or a full workout for something one-off.", S.object(["session_id": S.string(), "workout_id": S.string(), "workout": Self.workout])) { (i: Start) in
                var w: Workout
                if let one = i.workout { w = one; if store.workout(one.id) == nil { w.blocks.makeIDsUnique() } }
                else if let id = i.session_id {
                    guard let s = store.plan?.sessions?.first(where: { $0.id == id }) else { throw StoreError("No planned session with id \(id).") }
                    guard let planned = store.workout(of: s) else { throw StoreError("\(s.title) has nothing to start. Give it a sport, a distance, a time or a workout.") }
                    w = planned
                }
                else if let id = i.workout_id, let planned = store.workout(id) { w = planned }
                else { throw StoreError("Pass workout_id for a planned workout, or a full workout.") }
                try store.startWorkout(w)
                services.open(.workout)
                return .init(live(), activity: ("play.circle", "Started \(w.title)"), about: store.activeSession?.promiseID ?? promise(for: w.id))
            },
            CoachTool("edit_workout", "Change a workout in any way: swap, add, cut, reorder, change weights, turn it into a circuit, or start over with replace_all. target live changes only the session running now. A workout id changes the plan for next time. Finished sets are always kept. set_sets replaces the sets not done yet. When the reason is worth knowing while they train, like a weight their gym doesn't have, put it in that exercise's cue too.", S.object([
                "target": S.string("live, or a planned workout's id."),
                "summary": Self.reason,
                "edits": S.array(S.object([
                    "op": S.string(oneOf: ["replace_exercise", "add_exercise", "remove_exercise", "move_exercise", "set_sets", "add_block", "remove_block", "update_block", "replace_all", "use_option"]),
                    "exercise_id": S.string(), "block_id": S.string(), "after_exercise_id": S.string(), "position": S.integer("From 0.", min: 0), "option_id": S.string("For use_option, live only: switches the exercise to one of its options, or back with \(ExerciseOption.planned)."),
                    "exercise": Self.exercise, "block": Self.block, "blocks": S.array(Self.block, min: 1), "sets": S.array(Self.setSpec, min: 1),
                    "title": S.string(limit: Limit.name), "note": S.string(limit: Limit.line), "alternate": S.bool(),
                ], required: ["op"]), "Applied in order, all or nothing.", min: 1),
            ], required: ["target", "summary", "edits"])) { (i: Edit) in
                // Switching to an option is something you do in a workout, not a change to one.
                let edits = try i.edits.map { $0.op == "use_option" ? nil : try $0.edit() }
                if i.target == "live" {
                    try store.updateSession { s in
                        for (e, op) in zip(edits, i.edits) {
                            if let e { try e.apply(to: &s.blocks); continue }
                            guard let x = op.exercise_id, let o = op.option_id else { throw StoreError("use_option needs exercise_id and option_id.") }
                            guard s.use(o, for: x) else { throw StoreError("That exercise can't switch to option \(o): it isn't there, it's already in use, or no sets are left.") }
                        }
                        if let t = s.timer, t.kind != .rest, s.step(t.setID)?.set.status != .pending { s.timer = nil }
                    }
                    return .init(live(), activity: ("arrow.triangle.2.circlepath", i.summary), about: promise(for: store.activeSession?.workoutID))
                }
                guard store.workout(i.target) != nil else { throw StoreError("No workout with id \(i.target). Use live for the one running now.") }
                try store.changePlan(reason: i.summary) { p in
                    let at = p.workouts.firstIndex { $0.id == i.target }!
                    for e in edits {
                        guard let e else { throw StoreError("use_option only works on the live workout.") }
                        try e.apply(to: &p.workouts[at].blocks)
                    }
                }
                return .init(.encoding(store.workout(i.target)!), activity: ("arrow.triangle.2.circlepath", i.summary), about: promise(for: i.target))
            },
            CoachTool("offer_swap", "Mid-workout, offer to trade one exercise for another. They see both side by side with Keep and Swap, and nothing changes until they tap. The new exercise takes over the sets not done yet, so only include those. Use it when they're unsure or you have a better idea. When they've clearly told you to change it, use edit_workout instead.", S.object([
                "exercise_id": S.string("The one in the live session to replace."), "exercise": Self.exercise,
            ], required: ["exercise_id", "exercise"])) { (i: Offer) in
                guard let s = store.activeSession else { throw StoreError("There's no workout running right now.") }
                guard let old = s.blocks.flatMap(\.exercises).first(where: { $0.id == i.exercise_id }) else { throw StoreError("No exercise with id \(i.exercise_id) in the live session.") }
                guard old.sets.contains(where: { $0.status == .pending }) else { throw StoreError("\(old.name) is already finished.") }
                var m = ChatMessage(role: .coach, text: "")
                m.link = .swap(.init(exerciseID: old.id, old: old.name, oldMovement: old.movement, new: i.exercise))
                return .init("Shown. They haven't chosen yet; the next snapshot tells you which way they went.", message: m)
            },
            CoachTool("mark_set", "Mark a set in the live session, or fix one. Leave set_id out for the current set. A set that's still to do starts at the reps they just did: give it other reps or weight with status pending when you have a reason to, and the rest keeps running.", S.object([
                "set_id": S.string(), "status": S.string("pending un-does it.", oneOf: ["done", "missed", "pending"]),
                "reps": S.integer(min: 0), "weight": S.number(min: 0), "seconds": S.integer(min: 0), "meters": S.number("The real distance, in meters.", min: 0), "distance_unknown": S.bool("They did it but don't know how far. It still counts in full."),
            ], required: ["status"])) { (i: Mark) in
                try store.updateSession { s in
                    guard let id = i.set_id ?? s.current?.id else { throw StoreError("Every set is already finished.") }
                    if i.status == .pending, i.reps != nil || i.weight != nil {
                        guard let step = s.step(id) else { throw StoreError("No set with id \(id).") }
                        if step.set.status != .pending { s.mark(id, .pending) }
                        s.adjust(id, reps: i.reps, weight: i.weight)
                        return
                    }
                    guard s.mark(id, i.status, reps: i.reps, weight: i.weight, seconds: i.seconds, meters: i.meters, distanceUnknown: i.distance_unknown == true) else { throw StoreError("No set with id \(id).") }
                }
                return .init(live(), activity: i.status == .pending && (i.reps != nil || i.weight != nil) ? ("slider.horizontal.3", "Changed a set") : ("checkmark", "Marked a set \(i.status.rawValue)"))
            },
            CoachTool("jump_to_set", "Move the live session to a different set.", S.object(["set_id": S.string()], required: ["set_id"])) { (i: Focus) in
                try store.updateSession { s in
                    guard s.step(i.set_id)?.set.status == .pending else { throw StoreError("That set doesn't exist or is already finished.") }
                    s.focus = i.set_id
                    s.timer = nil
                }
                return .init(live())
            },
            CoachTool("control_timer", "Run the live session's timer.", S.object([
                "action": S.string("add changes the running timer by seconds, which can be negative.", oneOf: ["start_hold", "start_rest", "pause", "resume", "stop", "add"]),
                "seconds": S.integer("For start_rest and add.", min: -3600, max: 3600),
            ], required: ["action"])) { (i: Timer) in
                try store.updateSession { s in
                    switch i.action {
                    case "start_hold":
                        guard let c = s.current, c.set.seconds != nil || c.countsUp else { throw StoreError("The current set isn't timed.") }
                        s.startTimer()
                    case "start_rest":
                        guard let n = i.seconds, n > 0 else { throw StoreError("start_rest needs seconds.") }
                        s.startRest(seconds: n)
                    case "pause": s.pauseTimer()
                    case "resume": s.resumeTimer()
                    case "add": s.extendTimer(by: Double(i.seconds ?? 0))
                    default: s.timer = nil
                    }
                }
                return .init(live(), activity: ("timer", "Adjusted the timer"))
            },
            CoachTool("finish_workout", "End the live session and log it. discard throws it away as if it never started: only when they ask.", S.object(["note": S.string("Something worth remembering next time. They see it on this workout in Progress, so write it to them, never about them."), "discard": S.bool()])) { (i: Finish) in
                if i.discard == true {
                    guard store.activeSession != nil else { throw StoreError("There's no workout running right now.") }
                    store.discardSession()
                    return .init(activity: ("xmark.circle", "Discarded the workout"))
                }
                let s = try store.finishSession(note: i.note)
                return .init(Snapshot.session(s), activity: ("flag.checkered", "Finished \(s.title)"), about: promise(for: s.workoutID))
            },
            CoachTool("log_felt", "Keep how a workout or a set felt when they tell you, so you can look back at it: pain, effort, energy, anything. The same thing about the same place replaces what was there.", S.object([
                "what": S.string("pain, effort, energy, or your own word. Use the same word each time.", limit: Limit.value), "where": S.string("e.g. left knee", limit: Limit.name), "score": S.number("0 is none, 10 the most.", min: 0, max: 10), "note": S.string("In their words.", limit: Limit.step),
                "set_id": S.string("Leave out for the whole workout."), "session_id": S.string("Leave out for the one running, or else the last one."),
            ], required: ["what"])) { (i: Feeling) in
                let s = i.session_id.map(store.session) ?? i.set_id.map { id in store.sessions.last { $0.step(id) != nil } } ?? store.activeSession ?? store.sessions.last
                guard let s else { throw StoreError("There's no workout to keep that with.") }
                try store.feel(Felt(what: i.what, place: i.place, score: i.score, note: i.note, by: "coach"), session: s.id, set: i.set_id)
                return .init(["ok": true, "session_id": .string(s.id), "title": .string(s.title), "day": .string(s.day.key)], activity: ("text.bubble", "Noted how it felt"))
            },
            CoachTool("delete_workout_record", "Delete a finished session from history. Only when they ask.", S.object(["id": S.string()], required: ["id"])) { (i: SessionID) in
                guard store.session(i.id) != nil else { throw StoreError("No session with id \(i.id).") }
                store.deleteSession(i.id)
                return .init(activity: ("trash", "Deleted a workout from history"))
            },
        ]
    }

    private var logging: [CoachTool] {
        struct LogPromise: Decodable { var promise_id: String; var day: Day?; var status: String; var fraction: Double?; var note: String? }
        struct Misses: Decodable { var all: Bool?; var promise_ids: [String]?; var day: Day?; var note: String?; var undo: Bool? }
        struct Food: Decodable { var id: String?; var title: String; var detail: String?; var nutrients: [String: Double]; var estimated: Bool; var at: Date? }
        struct ID: Decodable { var id: String }
        struct Measures: Decodable {
            var measurements: [M]
            struct M: Decodable { var id: String?; var name: String; var value: Double; var unit: String; var date: Day?; var source: String?; var note: String? }
        }
        return [
            CoachTool("log_promise", "Record how a promise went. excused means it shouldn't count (sick, travel, your call). clear removes the log.", S.object([
                "promise_id": S.string(), "day": Self.day,
                "status": S.string(oneOf: ["kept", "partial", "missed", "excused", "clear"]),
                "fraction": S.number("For partial, 0 to 1.", min: 0, max: 1), "note": S.string(),
            ], required: ["promise_id", "status"])) { (i: LogPromise) in
                guard let c = store.commitment(i.promise_id) else { throw StoreError("No promise with id \(i.promise_id).") }
                let d = try day(i.day)
                if let s = LogEntry.Status(rawValue: i.status) { store.log(c.id, on: d, s, fraction: i.fraction, note: i.note, source: "coach") } else { store.clearLog(c.id, on: d) }
                let word = i.status == "clear" ? "Cleared" : i.status.capitalized
                return .init(activity: (i.status == "kept" ? "checkmark.circle.fill" : "circle.dotted", "\(word): \(c.title)\(d == today() ? "" : ", \(d.friendly.lowercased())")"), about: c.id)
            },
            CoachTool("log_misses", "Put open promises on the record as honest misses, the same as their Can't and '\(HonestDay.label)' buttons. Name the ones that aren't happening, or set all when the whole day is gone, which covers every kind of promise still open. Settled ones and a workout under way are never touched. undo takes the same ones back. No lecture: saying it is the win.", S.object([
                "all": S.bool("Everything still open that day."), "promise_ids": S.array(S.string(), "Only these.", min: 1),
                "day": Self.day, "note": S.string(), "undo": S.bool(),
            ])) { (i: Misses) in
                let d = try day(i.day)
                guard (i.all == true) != (i.promise_ids != nil) else { throw StoreError("Pass either all or promise_ids.") }
                for id in i.promise_ids ?? [] where store.commitment(id) == nil { throw StoreError("No promise with id \(id).") }
                @MainActor func names(_ ids: [String]) -> String { ids.compactMap { store.commitment($0)?.title }.joined(separator: ", ") }
                if i.undo == true {
                    if let ids = i.promise_ids { for id in ids where store.entry(id, on: d)?.status == .missed { store.clearLog(id, on: d) } } else { store.undoBadDay(on: d) }
                    return .init(activity: ("arrow.uturn.backward", i.promise_ids.map { "Took back: \(names($0))" } ?? "Took that back"), about: i.promise_ids?.first)
                }
                if let ids = i.promise_ids {
                    let open = Set(store.missable(on: d).map(\.id)), can = ids.filter(open.contains)
                    guard !can.isEmpty else { throw StoreError("None of those is still open on \(d.key). Use log_promise to change one that's already logged.") }
                    for id in can { store.log(id, on: d, .missed, note: i.note, source: "honest") }
                    return .init(["missed": .array(can.map(JSON.string))], activity: ("square.dashed", "Missed: \(names(can))"), about: can.first)
                }
                let made = store.ownBadDay(on: d, note: i.note)
                return .init(["missed": .array(made.map(JSON.string))], activity: ("square.dashed", made.isEmpty ? "Nothing was left open" : "\(made.count) logged as missed"))
            },
            CoachTool("log_food", "Log food or fix a logged one (pass its id). Work out nutrients from a photo, a description, a label or web search. One entry per meal.", S.object([
                "id": S.string("Only to update an entry."), "title": S.string("Short, e.g. Chicken burrito bowl", limit: Limit.name),
                "detail": S.string("Portions you assumed, so they can correct you.", limit: Limit.step),
                "nutrients": S.map("Totals as nutrient key to amount, e.g. {\"kcal\": 640, \"protein_g\": 42, \"carbs_g\": 60, \"fat_g\": 22}. Always include every key the nutrition targets use."),
                "estimated": S.bool("false only if it came from a label or a published source."),
                "at": S.string("When they ate, as local YYYY-MM-DDTHH:MM. Defaults to now."),
            ], required: ["title", "nutrients", "estimated"])) { (i: Food) in
                guard i.nutrients.values.allSatisfy({ $0 >= 0 && $0 < 100_000 }) else { throw StoreError("Nutrient amounts look wrong.") }
                let old = i.id.flatMap { id in store.foods.first { $0.id == id } }
                if i.id != nil, old == nil { throw StoreError("No food entry with that id.") }
                let at = i.at ?? old?.at ?? .now
                guard Day(containing: at) <= today() else { throw StoreError("That time is in the future.") }
                let photo = store.chat.last { $0.role == .user }?.attachments.first { $0.kind == .image }?.id
                let f = FoodEntry(id: old?.id ?? newID(), at: at, title: i.title, detail: i.detail, nutrients: i.nutrients, estimated: i.estimated, attachmentID: old?.attachmentID ?? photo)
                store.saveFood(f)
                return .init(["ok": true, "id": .string(f.id), "day_totals": .encoding(store.nutrients(on: f.day))],
                             activity: ("fork.knife", "\(old == nil ? "Logged" : "Fixed") \(i.title)\(i.nutrients["kcal"].map { " · \(i.estimated ? "~" : "")\(Fmt.number($0)) kcal" } ?? "")"))
            },
            CoachTool("delete_food", "Remove a food entry.", S.object(["id": S.string()], required: ["id"])) { (i: ID) in
                guard let f = store.foods.first(where: { $0.id == i.id }) else { throw StoreError("No food entry with id \(i.id).") }
                store.deleteFood(i.id)
                return .init(activity: ("trash", "Removed \(f.title)"))
            },
            CoachTool("save_measurements", "Store body measurements and test results, such as numbers read from a DEXA scan or blood test. These are outcomes: worth tracking, never part of reliability.", S.object([
                "measurements": S.array(S.object([
                    "id": S.string("Only to fix an existing one."),
                    "name": S.string("Lowercase and consistent over time, e.g. body weight, body fat, lean mass, bone density.", limit: Limit.exercise),
                    "value": S.number(), "unit": S.string(limit: Limit.value), "date": S.string("Date it was measured, YYYY-MM-DD, not today's date for an old report."),
                    "source": S.string("e.g. DEXA scan", limit: Limit.name), "note": S.string(limit: Limit.step),
                ], required: ["name", "value", "unit"]), min: 1),
            ], required: ["measurements"])) { (i: Measures) in
                for m in i.measurements where m.id != nil && !store.measurements.contains(where: { $0.id == m.id }) { throw StoreError("No measurement with id \(m.id!).") }
                // All the days first, so one that's wrong can't leave half of them saved.
                for (m, d) in zip(i.measurements, try i.measurements.map { try day($0.date) }) {
                    store.saveMeasurement(Measurement(id: m.id ?? newID(), name: m.name.lowercased(), value: m.value, unit: m.unit, at: d == today() ? .now : d.date, source: m.source ?? "coach", note: m.note))
                }
                return .init(activity: ("ruler", i.measurements.count == 1 ? "Saved \(i.measurements[0].name)" : "Saved \(i.measurements.count) measurements"))
            },
            CoachTool("delete_measurement", "Remove a measurement.", S.object(["id": S.string()], required: ["id"])) { (i: ID) in
                guard store.measurements.contains(where: { $0.id == i.id }) else { throw StoreError("No measurement with id \(i.id).") }
                store.deleteMeasurement(i.id)
                return .init(activity: ("trash", "Removed a measurement"))
            },
        ]
    }

    private var talking: [CoachTool] {
        struct Ask: Decodable { var question: String; var options: [String]?; var multiple: Bool?; var placeholder: String? }
        struct ProfileInput: Decodable {
            var name: String?, weight_unit: String?, distance_unit: DistanceUnit?, reliability_target: Double?, goals: [G]?
            struct G: Decodable { var title: String; var why: String?; var by: Day? }
        }
        struct Gym: Decodable { var unit: String?; var bar: Double?; var plates: [Rack.Plate]? }
        struct Bars: Decodable {
            var exercises: [E]
            struct E: Decodable { var name: String; var bar: BarLoad }
        }
        struct Remember: Decodable { var add: [String]?; var forget_ids: [String]? }
        struct CheckInInput: Decodable { var id: String?; var at: Date; var message: String; var follow_up: String?; var repeat_days: Int? }
        struct ID: Decodable { var id: String }
        struct Card: Decodable { var card: String; var movement: String?; var exercise: String?; var workout_id: String? }
        struct Remake: Decodable { var exercise: String; var problem: String }
        struct Open: Decodable { var screen: String }
        struct Mark: Decodable { var frame: Int; var side: String; var part: String; var turn: Double }
        struct Settings: Decodable { var proactive: Bool?; var save_workouts_to_health: Bool?; var timer_sounds: Bool?; var message_sound: Bool?; var voice_in_workouts: Bool?; var voice_listens: Bool?; var voice_every_workout: Bool? }

        return [
            CoachTool("ask", "Ask one question with tappable answers. They can always type instead. The answer comes back as their next message, so end your turn after calling this. Don't repeat the question in text.", S.object([
                "question": S.string("Short, how you'd text it."), "options": S.array(S.string("Under 30 characters."), "Two to six likely answers."),
                "multiple": S.bool("Let them pick several."), "placeholder": S.string("Hint for typing their own."),
            ], required: ["question"])) { (i: Ask) in
                var options: [String] = []
                for o in (i.options ?? []).map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !o.isEmpty && !options.contains(o) { options.append(o) }
                // Never tell someone to pick from choices that aren't there.
                if options.count < 2, i.options != nil || i.multiple == true {
                    throw StoreError("Nothing was shown: a question with choices needs at least two different, non-empty options. Ask again with options, or leave out options and multiple for an open question.")
                }
                return .init("Shown. Their answer will be the next message. End your turn now.",
                      message: ChatMessage(role: .coach, text: i.question, question: .init(options: options, multiple: i.multiple ?? false, placeholder: i.placeholder)))
            },
            CoachTool("update_profile", "Update who they are and what they want. goals replaces the full list.", S.object([
                "name": S.string(), "weight_unit": S.string(oneOf: ["kg", "lb"]), "distance_unit": S.string("What they measure a run in.", oneOf: ["km", "mi"]),
                "reliability_target": S.number("Share of promises to keep, 0.5 to 0.999. Start around 0.8 to 0.9 and raise it as they earn it.", min: 0.5, max: 0.999),
                "goals": S.array(S.object(["title": S.string(), "why": S.string("Their real reason, in their words."), "by": S.string("YYYY-MM-DD")], required: ["title"])),
            ])) { (i: ProfileInput) in
                store.updateProfile { p in
                    if let n = i.name { p.name = n }
                    if let u = i.weight_unit { p.weightUnit = u }
                    if let u = i.distance_unit { p.distanceUnit = u }
                    if let t = i.reliability_target { p.reliabilityTarget = t }
                    if let g = i.goals { p.goals = g.map { .init(title: $0.title, why: $0.why, by: $0.by) } }
                }
                return .init(activity: i.goals != nil ? ("scope", "Saved your goals") : nil)
            },
            CoachTool("set_plates", "Save the bar and plates they train with, so the app can work out what goes on each side. Leave out what you don't know. Without this it assumes an Olympic bar and a full set of plates.", S.object([
                "unit": S.string("Defaults to their unit.", oneOf: ["kg", "lb"]),
                "bar": S.number("Empty weight of their usual bar.", min: 0, max: 100),
                "plates": S.array(S.object(["weight": S.number(min: 0.25, max: 100), "pairs": S.integer("How many pairs they have. Leave it out for plenty.", min: 1, max: 50)], required: ["weight"]), "Every size they have. Replaces the whole list.", min: 1),
            ])) { (i: Gym) in
                let unit = i.unit ?? store.profile.weightUnit
                var r = store.profile.rack(unit)
                if let b = i.bar { r.bar = b }
                if let p = i.plates { r.plates = p.sorted { $0.weight > $1.weight } }
                store.setRack(r, unit: unit)
                return .init(["ok": true, "unit": .string(unit), "rack": .encoding(r)], activity: ("circle.circle", "Saved your bar and plates"))
            },
            CoachTool("set_bars", "Say how exercises already in the plan are loaded, without rewriting them. Use it when the snapshot lists exercises whose loading isn't known. It's remembered by exercise name.", S.object([
                "exercises": S.array(S.object(["name": S.string("Exactly as in the plan."), "bar": Self.bar], required: ["name", "bar"]), min: 1),
            ], required: ["exercises"])) { (i: Bars) in
                for e in i.exercises { store.setBar(e.bar, for: e.name) }
                return .init(["ok": true, "still_unknown": .array(store.unknownBars.map(JSON.string))])
            },
            CoachTool("remember", "Your long-term memory. Save anything a good coach would never forget: injuries, equipment, schedule, foods they hate, what motivates them. Older chat drops out of view; this doesn't. They can read it in Settings, so write it to them: Your gym has no 17.5s. Never write about them as he, she, they or by name.", S.object([
                "add": S.array(S.string("One fact. Split a long one up.", limit: Limit.step)), "forget_ids": S.array(S.string()),
            ])) { (i: Remember) in
                store.updateProfile { p in
                    p.facts.removeAll { i.forget_ids?.contains($0.id) ?? false }
                    p.facts += (i.add ?? []).map { .init(text: $0) }
                }
                return .init(["ok": true, "facts": .encoding(store.profile.facts.suffix(max(i.add?.count ?? 0, 1)))], activity: i.add?.isEmpty == false ? ("brain", "Noted") : nil)
            },
            CoachTool("schedule_check_in", "Reach out later on your own. message is sent word for word as a notification, so write it now as if you were texting them then. Use follow_up for what you want to look at when they next open the app after it.", S.object([
                "id": S.string("Only to change an existing one."), "at": S.string("Local YYYY-MM-DDTHH:MM."), "message": S.string("One short text. A phone shows about two lines of it.", limit: Limit.step),
                "follow_up": S.string(), "repeat_days": S.integer("7 is weekly.", min: 1, max: 90),
            ], required: ["at", "message"])) { (i: CheckInInput) in
                guard i.at > .now else { throw StoreError("That time has already passed.") }
                if let id = i.id, !store.checkIns.contains(where: { $0.id == id }) { throw StoreError("No check-in with id \(id).") }
                let c = CheckIn(id: i.id ?? newID(), at: i.at, message: i.message, followUp: i.follow_up, repeatDays: i.repeat_days)
                store.saveCheckIn(c)
                let when = i.at.formatted(.dateTime.weekday(.abbreviated).hour().minute())
                guard store.prefs.notifications else {
                    return .init(["ok": true, "id": .string(c.id), "notifications_on": false, "warning": "Notifications are off, so nothing will reach their phone. This only shows up in the chat when they next open the app after that time. Say so plainly, or offer the connect_notifications card. Never tell them you'll text or ping them."],
                                 activity: ("bell.slash", "Saved for \(when), but notifications are off"))
                }
                return .init(["ok": true, "id": .string(c.id), "notifications_on": true], activity: ("bell", "Check-in set for \(when)"))
            },
            CoachTool("cancel_check_in", "Cancel a check-in that no longer makes sense.", S.object(["id": S.string()], required: ["id"])) { (i: ID) in
                guard store.checkIns.contains(where: { $0.id == i.id }) else { throw StoreError("No check-in with id \(i.id).") }
                store.deleteCheckIn(i.id)
                return .init(activity: ("bell.slash", "Cancelled a check-in"))
            },
            CoachTool("show_card", "Put a native card in the chat: a 3D demo they can spin around, the plan, a workout with a start button, or a button to connect a data source.", S.object([
                "card": S.string(oneOf: ["movement", "plan", "workout", "connect_health", "connect_notifications", "connect_calendar"]),
                "movement": S.string("For a demo the app comes with.", oneOf: MovementLibrary.keys), "exercise": S.string("For any other exercise: its full name. If it has no animation yet, one is made and appears in the card.", limit: Limit.exercise), "workout_id": S.string(),
            ], required: ["card"])) { (i: Card) in
                var m = ChatMessage(role: .coach, text: "")
                switch i.card {
                case "movement":
                    guard let k = i.movement ?? i.exercise, !Drill.key(k).isEmpty else { throw StoreError("Which movement or exercise?") }
                    m.link = .movement(k)
                    if store.demo(k) == nil { services.animate(k, nil) }
                case "plan":
                    guard store.plan != nil else { throw StoreError("There's no plan yet.") }
                    m.link = .plan
                case "workout":
                    guard let id = i.workout_id, store.workout(id) != nil else { throw StoreError("Pass the id of a planned workout.") }
                    m.link = .workout(id)
                default: m.link = .connect(String(i.card.dropFirst("connect_".count)))
                }
                return .init("Shown.", message: m)
            },
            CoachTool("remake_animation", "Make a made-up exercise animation again, when they say it looks wrong. Not for the demos the app comes with.", S.object([
                "exercise": S.string("Its name."), "problem": S.string("What's wrong with it, as they put it."),
            ], required: ["exercise", "problem"])) { (i: Remake) in
                guard store.drill(i.exercise) != nil else { throw StoreError("There's no animation that was made for \(i.exercise).") }
                services.animate(i.exercise, i.problem)
                return .init("It's being made again. That takes a minute or two and shows up by itself.", activity: ("figure.walk", "Making the \(i.exercise) animation again"))
            },
            CoachTool("mark_form", "After a form check, draw your one main fix on one of their frames: the part that's off turns pink, with a dashed line where it should be. Only when you can see that part clearly in the frame.", S.object([
                "frame": S.integer("Frame number, from 1.", min: 1, max: 12), "side": S.string("Their left or right, whichever is nearer the camera.", oneOf: ["left", "right"]),
                "part": S.string("torso turns about the hip, thigh about the knee, shin about the ankle, upper_arm about the shoulder, forearm about the elbow.", oneOf: ["torso", "thigh", "shin", "upper_arm", "forearm"]),
                "turn": S.number("Degrees to turn it, positive is clockwise as seen in the picture.", min: -90, max: 90),
            ], required: ["frame", "side", "part", "turn"])) { (i: Mark) in
                guard let m = store.chat.last(where: { $0.joints != nil }), let joints = m.joints else { throw StoreError("There's no form check to draw on.") }
                guard joints.indices.contains(i.frame - 1), m.attachments.indices.contains(i.frame - 1) else { throw StoreError("That form check has \(joints.count) frames.") }
                let (pivot, end) = ["torso": ("Hip", "Shoulder"), "thigh": ("Knee", "Hip"), "shin": ("Ankle", "Knee"), "upper_arm": ("Shoulder", "Elbow"), "forearm": ("Elbow", "Wrist")][i.part]!
                let found = joints[i.frame - 1]
                guard found[i.side + pivot] != nil, found[i.side + end] != nil else { throw StoreError("The \(i.side) \(i.part) wasn't found in frame \(i.frame). Try another frame or side.") }
                var c = ChatMessage(role: .coach, text: "")
                c.link = .form(.init(attachmentID: m.attachments[i.frame - 1].id, joints: found, pivot: i.side + pivot, end: i.side + end, turn: i.turn))
                return .init("Shown.", message: c)
            },
            CoachTool("open_screen", "Take them to a screen.", S.object(["screen": S.string(oneOf: Screen.allCases.map(\.rawValue))], required: ["screen"])) { (i: Open) in
                services.open(Screen(rawValue: i.screen)!)
                return .init()
            },
            CoachTool("update_settings", "Change app settings when they ask.", S.object([
                "proactive": S.bool("Whether you may message first."), "save_workouts_to_health": S.bool(), "timer_sounds": S.bool("When a rest or hold ends."), "message_sound": S.bool("When you text them."),
                "voice_in_workouts": S.bool("Hands-free: reads out sets, rest and plates once they tap the headphones in a workout."), "voice_listens": S.bool("Hands-free also hears done, reps or missed. Off means it only talks."), "voice_every_workout": S.bool("Hands-free starts by itself."),
            ])) { (i: Settings) in
                store.updatePrefs { p in
                    if let v = i.proactive { p.proactive = v }
                    if let v = i.save_workouts_to_health { p.saveWorkoutsToHealth = v }
                    if let v = i.timer_sounds { p.sounds = v }
                    if let v = i.message_sound { p.messageSound = v }
                    if let v = i.voice_in_workouts { p.voice = v }
                    if let v = i.voice_listens { p.listen = v }
                    if let v = i.voice_every_workout { p.voiceAlways = v }
                }
                return .init(activity: ("gearshape", "Changed settings"))
            },
            CoachTool("finish_onboarding", "Call once the first plan is saved. Shows the plan reveal, where they commit to it.", S.object([:])) { (_: Empty) in
                guard store.plan != nil else { throw StoreError("Save a plan with set_plan first.") }
                store.updateProfile { $0.onboarded = true; if $0.toured == nil { $0.toured = false } }
                return .init("The plan reveal is on screen. Keep any closing message to one short line.")
            },
        ]
    }
}
