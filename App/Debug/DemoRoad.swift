#if DEBUG
import Foundation

/// Made-up roads for pictures and tests: `-road marathon|tri|rehab|week|between|event|over|year|few|sessions`, and `-set distance|repeats|versions|ask|askoptions|end`.
@MainActor
enum DemoRoad {
    static func fill(_ store: Store, _ kind: String, today: Day = .today) {
        func week(_ n: Int, _ d: Int) -> Day { today.weekStart.adding(n * 7 + d) }
        var sessions: [PlannedSession] = [], promises: [Commitment] = [], workouts: [Workout] = [], road = Road()
        func promise(_ id: String, _ title: String, _ cloth: Cloth, _ schedule: Schedule? = nil, from: Int, workout: String? = nil) {
            var c = Commitment(id: id, title: title, kind: "workout", workoutID: workout, phases: [.init(from: week(from, 0), schedule: schedule ?? .dates([]))])
            c.cloth = cloth
            if schedule == nil { c.plannedFrom = week(from, 0) }
            promises.append(c)
        }
        func add(_ p: String, _ n: Int, _ d: Int, _ title: String, _ sport: String?, km: Double? = nil, min: Int, _ target: String? = nil) {
            sessions.append(PlannedSession(id: "\(p)-\(n)-\(d)", promiseID: p, day: week(n, d), title: title, sport: sport, meters: km.map { $0 * 1000 }, distanceUnit: km == nil ? nil : .km, seconds: min * 60, target: target))
        }
        func bands(_ id: String, _ title: String, _ minutes: Int) -> Workout { Workout(id: id, title: title, minutes: minutes, blocks: [Block(title: "Main", role: "main", exercises: [Exercise(name: "Goblet squat", movement: "goblet-squat", sets: (0..<3).map { _ in WorkSet(reps: 10, load: "red band", rest: 60) })])]) }
        var skip = Set<String>(), silent = Set<String>()

        switch kind {
        case "tri":
            promise("swim", "Swimming", .sky, from: -5); promise("ride", "Cycling", .mustard, from: -5); promise("run", "Running", .teal, from: -5)
            for n in -5...7 {
                let k = n == 7 ? 0.5 : n == 6 ? 0.8 : 1 + Double(n + 5) * 0.08 - (n % 4 == 2 ? 0.3 : 0)
                add("swim", n, 0, "Swim technique", "swimming", km: 1.5, min: Int(45 * k), "easy"); add("ride", n, 1, "Turbo ride", "cycling", min: Int(75 * k), "steady"); add("run", n, 2, "Tempo run", "running", km: 9, min: Int(50 * k), "5:10 /km")
                add("run", n, 4, "Easy run", "running", min: Int(35 * k)); add("ride", n, 5, "Long ride", "cycling", min: Int(105 * k), "zone 2"); add("swim", n, 6, "Open water swim", "swimming", min: Int(45 * k), "easy")
            }
            road = Road(events: [.init(title: "Pool relay", day: week(4, 6)), .init(title: "Lakeside Triathlon", day: week(7, 6))], stretches: [.init(title: "Base", from: week(-5, 0), to: week(-1, 6), focus: "Get used to three sports."), .init(title: "Build", from: week(0, 0), to: week(5, 6), focus: "First bricks. Legs will feel odd, that's fine."), .init(title: "Taper", from: week(6, 0), to: week(7, 6))])
        case "rehab":
            workouts = [bands("bands", "Band work", 10)]
            promise("knee", "Knee work", .teal, from: -2); promise("walk", "Walking", .lilac, from: -2)
            for n in -2...2 {
                let up = Double(n + 2) * 0.2 + 0.8
                for d in [0, 2, 4] { add("knee", n, d, d == 4 ? "Band work and steps" : "Band work", "recovery", min: Int(15 * up), d == 4 ? "with a chair" : "red band") }
                add("walk", n, 1, "Walk", "walking", min: Int(35 * up), "flat"); add("walk", n, 6, "Walk", "walking", min: Int(45 * up), "flat")
            }
            skip = ["walk--1-6"]
            road = Road(stretches: [.init(title: "Bend", from: week(-2, 0), to: week(-1, 6), focus: "Bend a little further."), .init(title: "Back to stairs", from: week(0, 0), to: week(2, 6), focus: "One step at a time, holding the rail.")])
        case "event": road = Road(events: [.init(title: "DEXA scan", day: today.adding(12))])
        case "year":
            promise("run", "Running", .teal, from: -20); promise("ride", "Cycling", .mustard, from: -20)
            for n in -20...31 { add("run", n, 2, "Run", "running", min: 90 + n % 4 * 25); add("ride", n, 5, "Ride", "cycling", min: 150 + n % 4 * 40 + n * 2) }
            road = Road(events: [.init(title: "Half", day: week(8, 6)), .init(title: "Ironman", day: week(31, 6))], stretches: [.init(title: "Base", from: week(-20, 0), to: week(-5, 6)), .init(title: "Build", from: week(-4, 0), to: week(15, 6)), .init(title: "Peak", from: week(16, 0), to: week(28, 6)), .init(title: "Taper", from: week(29, 0), to: week(31, 6))])
        default:
            let few = kind == "few", first = few ? -1 : -8, last = few ? 14 : 7, planned = few ? 1 : last
            workouts = [bands("lift", "Strength", 30)]
            promise("run", "Running", .crimson, from: first); promise("lift", "Strength", .mustard, .weekdays([1, 5]), from: first, workout: "lift")
            for n in first...planned {
                let k = n == 7 ? 0.7 : n == 6 ? 0.75 : 0.75 + Double(n + 8) * 0.045 - (abs(n) % 4 == 1 ? 0.22 : 0)
                add("run", n, 1, "Intervals", "running", km: 8, min: Int(50 * k), "4:20 /km"); add("run", n, 2, "Easy run", "running", km: 8, min: Int(45 * k), "easy")
                add("run", n, 3, "Easy run", "running", km: 8, min: Int(45 * k), "easy"); add("run", n, 6, "Long run", "running", km: 26 * k, min: Int(150 * k), "zone 2")
            }
            skip = ["run--4-6", "run--2-2"]; silent = ["run--7-3"]
            let race = kind == "over" ? today.adding(-3) : kind == "raceday" ? today : kind == "tomorrow" ? today.adding(1) : week(last, 6)
            road = Road(events: [.init(title: "Tune-up half", day: week(2, 6), note: "Practice race morning"), .init(title: "Riverside Marathon", day: race, note: "Start easy")].filter { kind != "over" || $0.day < today }, stretches: [
                .init(title: "Base", from: week(first, 0), to: week(few ? 3 : -4, 6), focus: "Easy miles, most days."), .init(title: "Build", from: week(few ? 4 : -3, 0), to: week(few ? 9 : 3, 6), focus: "Long runs grow. Everything else stays easy."),
                .init(title: "Peak", from: week(few ? 10 : 4, 0), to: week(few ? 11 : 5, 6), focus: "The biggest weeks."), .init(title: "Taper", from: week(few ? 12 : 6, 0), to: week(last, 6), focus: "Less running, fresh legs."),
            ])
            if kind == "week" { road.events = [] }
            if kind == "between" { road.events = []; road.stretches = [road.stretches[3]] }
            if kind == "over" { road.stretches = [road.stretches[0]] }
            if kind == "sessions" { for i in sessions.indices where sessions[i].promiseID == "run" { sessions[i].seconds = nil } }
        }
        store.changePlan(reason: "Mapped the road ahead") { p in
            p.commitments = p.commitments.filter { !$0.isWorkout } + promises
            p.workouts = workouts; p.road = road; p.sessions = sessions
            p.settleSessions(today: week(-21, 0))
        }
        // What came of the past weeks.
        for c in store.commitments where promises.contains(where: { $0.id == c.id }) {
            for o in store.engine(today: today).occurrences(of: c, in: week(-21, 0)...today.adding(-1)) {
                let id = "\(c.id)-\(today.weekStart.days(until: o.day.weekStart) / 7)-\(o.day.weekday - 1)", s = store.plan?.planned(c.id, on: o.day)
                if silent.contains(id) { continue }
                if skip.contains(id) { store.log(c.id, on: o.day, .missed) } else { store.log(c.id, on: o.day, .kept, seconds: s?.seconds, meters: s?.meters) }
            }
        }
    }

    /// A workout that's open on one of the new kinds of set.
    static func start(_ store: Store, _ kind: String) {
        func one(_ e: Exercise, _ title: String) -> Workout { Workout(title: title, blocks: [Block(title: title, role: "main", exercises: [e])]) }
        let knee = FeltQuestion(text: "How's the left knee?", what: "pain", place: "left knee", low: "no pain", high: "worst it gets"), effort = FeltQuestion(text: "How was that one?", what: "effort", options: ["Too easy", "About right", "Tough", "Had to stop"])
        func sets(_ n: Int, _ reps: Int, _ load: String?) -> [WorkSet] { (0..<n).map { _ in WorkSet(reps: reps, load: load, rest: 90) } }
        var squat = Exercise(name: "Band squat", movement: "goblet-squat", cue: "Knees push out into the band.", sets: sets(3, 10, "red band"))
        squat.options = [.init(id: "easy", label: "Easier", when: "For days you're tired.", exercise: Exercise(name: "Half squat", movement: "goblet-squat", sets: sets(3, 8, "yellow band"))),
                         .init(id: "chair", label: "With a chair", when: "For days the knee is sore.", exercise: Exercise(name: "Sit to stand", sets: sets(3, 8, "no band"))),
                         .init(id: "hard", label: "Harder", when: "When ten feels easy.", exercise: Exercise(name: "Slow squat", movement: "goblet-squat", sets: sets(3, 12, "blue band")))]
        let w: Workout = switch kind {
        case "distance": one(Exercise(name: "Long run", cue: "Slow enough to talk the whole way.", sets: [WorkSet(meters: 26000, distanceUnit: .km, label: "zone 2")], sport: "running"), "Long run")
        case "repeats": one(Exercise(name: "800 m repeats", cue: "Same effort every time.", sets: (0..<6).map { _ in WorkSet(seconds: 208, meters: 800, label: "4:20 /km", rest: 90) }, sport: "running"), "Intervals")
        case "time": one(Exercise(name: "Endurance ride", sets: [WorkSet(seconds: 5400, label: "zone 2, legs light")], sport: "cycling"), "Ride")
        default: one(squat, "Light bands")
        }
        var s = w
        // Something to rest for: the questions come when an exercise is over.
        if kind.hasPrefix("ask") { s.blocks[0].exercises.append(Exercise(name: "Heel raise", movement: "calf-raise", sets: sets(2, 12, nil))) }
        if kind == "ask" || kind == "end" { s.blocks[0].exercises[0].ask = [knee] }
        if kind == "askoptions" { s.blocks[0].exercises[0].ask = [effort, knee] }
        if kind == "end" { s.ask = [FeltQuestion(text: "How did the whole session feel?", what: "session", options: ["Good", "Fine", "Rough", "Something hurts"])] }
        _ = try? store.startWorkout(s)
    }
}
#endif
