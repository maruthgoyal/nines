import Foundation

/// Sample plan and history for demo mode. Lives in its own database, never mixed with real data.
enum DemoData {
    static var plan: JSON {
        #if DEBUG
        // `-duetoday 1`: the training day and the walk also fall on today, so a test finds them on any day of the week.
        if Sandbox.name != nil, UserDefaults.standard.bool(forKey: "duetoday") { return due(on: Day.today.weekday) }
        #endif
        return usual
    }

    #if DEBUG
    static func due(on weekday: Int) -> JSON {
        var plan = usual
        plan["promises"] = .array((usual["promises"]?.array ?? []).map { promise in
            guard var schedule = promise["schedule"], let days = schedule["weekdays"]?.array?.compactMap(\.int) else { return promise }
            schedule["weekdays"] = .array(Set(days + [weekday]).sorted().map { .number(String($0)) })
            var promise = promise
            promise["schedule"] = schedule
            return promise
        })
        return plan
    }
    #endif

    private static let usual: JSON = [
        "title": "Strong, on your worst week",
        "summary": "Three short full-body sessions and a few daily basics that fit a busy week.",
        "promises": [
            ["id": "train", "title": "Train", "detail": "About 40 minutes. A short one still counts.", "kind": "workout", "symbol": "dumbbell.fill", "workout_id": "full-a", "schedule": ["type": "weekdays", "weekdays": [1, 3, 5]]],
            ["id": "protein", "title": "Hit your protein", "detail": "130 g or more", "kind": "nutrition", "symbol": "fork.knife", "schedule": ["type": "every_days", "every_days": 1], "check": ["source": "food", "metric": "protein_g", "min": 130]],
            ["id": "walk", "title": "Walk after lunch", "detail": "Ten minutes, phone away", "kind": "habit", "symbol": "figure.walk", "schedule": ["type": "weekdays", "weekdays": [1, 2, 3, 4, 5]]],
            ["id": "sleep", "title": "In bed by 11", "kind": "sleep", "symbol": "moon.fill", "schedule": ["type": "every_days", "every_days": 1]],
        ],
        "workouts": [
            ["id": "full-a", "title": "Full body A", "focus": "Squat, push, pull", "minutes": 40, "blocks": [
                ["title": "Warm-up", "role": "warmup", "exercises": [
                    ["name": "Cat-cow", "movement": "cat-cow", "cue": "Move with your breath", "sets": [["seconds": 40]]],
                    ["name": "Bodyweight squat", "movement": "bodyweight-squat", "cue": "Loosen up, no rush", "sets": [["reps": 10]]],
                    ["name": "Arm circles", "movement": "arm-circles", "sets": [["seconds": 30]]],
                ]],
                ["title": "Main work", "role": "main", "exercises": [
                    ["name": "Goblet squat", "movement": "goblet-squat", "cue": "Elbows inside your knees", "sets": [["count": 3, "reps": 8, "reps_max": 10, "weight": 20, "rest": 90]]],
                    ["name": "Dumbbell bench press", "movement": "dumbbell-bench-press", "cue": "Shoulder blades pinned", "sets": [["count": 3, "reps": 8, "reps_max": 10, "weight": 18, "rest": 90]]],
                    ["name": "One-arm dumbbell row", "movement": "one-arm-dumbbell-row", "cue": "Pull to your hip", "sets": [["count": 3, "reps": 10, "weight": 20, "side": "each side", "rest": 75]]],
                    ["name": "Plank", "movement": "plank", "cue": "Squeeze your glutes, keep breathing", "sets": [["count": 3, "seconds": 40, "rest": 45]]],
                ]],
                ["title": "Cool-down", "role": "cooldown", "exercises": [
                    ["name": "Half-kneeling hip flexor stretch", "movement": "hip-flexor-stretch", "sets": [["seconds": 40, "side": "left"], ["seconds": 40, "side": "right"]]],
                    ["name": "Child's pose", "movement": "childs-pose", "cue": "Slow breaths into your back", "sets": [["seconds": 60]]],
                ]],
            ]],
            ["id": "full-b", "title": "Full body B", "focus": "Hinge, press, carry", "minutes": 40, "blocks": [
                ["title": "Warm-up", "role": "warmup", "exercises": [
                    ["name": "Glute bridge", "movement": "glute-bridge", "sets": [["reps": 12]]],
                    ["name": "Bird dog", "movement": "bird-dog", "sets": [["reps": 8, "side": "each side"]]],
                ]],
                ["title": "Main work", "role": "main", "exercises": [
                    ["name": "Romanian deadlift", "movement": "romanian-deadlift", "cue": "Hips back, not down", "bar": ["sides": 2], "sets": [["count": 3, "reps": 8, "weight": 50, "rest": 120]]],
                ]],
                ["title": "Superset", "role": "main", "alternate": true, "exercises": [
                    ["name": "Dumbbell shoulder press", "movement": "dumbbell-shoulder-press", "sets": [["count": 3, "reps": 10, "weight": 12]]],
                    ["name": "Farmer's carry", "cue": "Tall and tight, small steps", "sets": [["count": 3, "seconds": 40, "weight": 24, "rest": 75]]],
                ]],
                ["title": "Cool-down", "role": "cooldown", "exercises": [["name": "Standing forward fold", "movement": "standing-forward-fold", "sets": [["seconds": 60]]]]],
            ]],
        ],
        "nutrition": [
            "summary": "Protein first, plants at most meals, and nothing is banned.",
            "targets": [["key": "protein_g", "label": "Protein", "unit": "g", "min": 130], ["key": "kcal", "label": "Energy", "unit": "kcal", "min": 2100, "max": 2500]],
            "guidelines": [["heading": "Protein at every meal", "text": "About a palm and a half each time. Spread over the day it's easier to hit than one huge dinner."], ["heading": "Two fists of veg by dinner"], ["heading": "Drinks count too", "text": "Nobody's judging, but a couple of juices or beers can be a whole meal's worth of energy."]],
            "meals": [["title": "Greek yogurt, berries, oats", "detail": "Two minutes, eaten standing up", "nutrients": ["kcal": 430, "protein_g": 34]], ["title": "Chicken burrito bowl", "nutrients": ["kcal": 690, "protein_g": 48]]],
        ],
    ]

    /// Eight weeks of believable, imperfect history behind the demo plan.
    @MainActor
    static func seedHistory(_ store: Store, today: Day = .today) { store.records.together { fill(store, today: today) } }

    @MainActor private static func fill(_ store: Store, today: Day) {
        guard store.isDemo, store.entries.isEmpty else { return }
        let start = today.adding(-56)
        store.changePlan(reason: "Demo history", versioned: false) { p in
            for i in p.commitments.indices { if var s = p.commitments[i].phases.first?.schedule { if case .everyDays(let n, _) = s { s = .everyDays(n, from: start) }; p.commitments[i].phases = [.init(from: start, schedule: s)] } }
        }
        var rng = Seeded(state: 11)
        for c in store.commitments {
            for o in store.engine(today: today).occurrences(of: c, in: start...today.adding(-1)) {
                let age = Double(o.day.days(until: today))
                let odds = 0.985 - age / 56 * 0.24 - (c.id == "sleep" ? 0.03 : 0)
                let roll = Double.random(in: 0...1, using: &rng)
                // Saturdays are where protein slips, so there's something for the coach to spot.
                if c.id == "protein", age < 29 { store.log(c.id, on: o.day, o.day.weekday == 6 ? .missed : .kept); continue }
                if o.day == today.adding(-1) { store.log(c.id, on: o.day, .kept); continue }
                if roll < odds { store.log(c.id, on: o.day, .kept) }
                else if roll < odds + 0.03 { store.log(c.id, on: o.day, .partial, fraction: 0.5) }
                else if age < 30 || roll < odds + 0.12 { store.log(c.id, on: o.day, .missed, source: "honest") }
            }
        }
        store.ownBadDay(on: today.adding(-9))
        guard let a = store.workout("full-a"), let b = store.workout("full-b"), let train = store.commitment("train") else { return }
        let trained = store.engine(today: today).occurrences(of: train, in: start...today.adding(-1)).filter { if case .kept = $0.outcome { true } else { false } }.map(\.day)
        for (n, day) in trained.enumerated() {
            // They take turns, and the last one done was B.
            var s = Session(workout: (trained.count - n).isMultiple(of: 2) ? a : b, day: day, now: day.date.addingTimeInterval(6 * 3600))
            let length = Double.random(in: 34...46, using: &rng) * 60, steps = s.steps
            for (i, step) in steps.enumerated() {
                let w = step.set.weight.map { $0 - max(0, Double(16 - n)) * ($0 > 30 ? 1.25 : 0.5) }
                s.mark(step.id, .done, reps: step.set.reps, weight: w.map { ($0 * 2).rounded() / 2 }, now: s.startedAt.addingTimeInterval(length * Double(i + 1) / Double(steps.count)))
            }
            s.timer = nil
            s.endedAt = s.startedAt.addingTimeInterval(length)
            store.importSession(s)
        }
        takeTurns(store, [a, b], today: today)
        for i in 0..<14 {
            let d = today.adding(-i)
            let meals: [(String, Double, Double, Int)] = i == 0 ? [("Greek yogurt, berries, oats", 430, 34, 8)] : [("Greek yogurt, berries, oats", 430, 34, 8), ("Chicken burrito bowl", 690, 48, 13), ("Salmon, potatoes, greens", 720, 52, 19)]
            for (t, k, p, h) in meals where i == 0 || h != 19 || d.weekday != 6 {
                let at = Calendar.current.date(bySettingHour: h, minute: 10, second: 0, of: d.date)!
                store.saveFood(FoodEntry(at: min(at, .now), title: t, nutrients: ["kcal": k, "protein_g": p], estimated: true))
            }
        }
        let lifting = store.due(on: today, today: today).contains { $0.commitment.isWorkout }
        for t in [lifting ? "full body today. start light, build up" : "no workout today. let your legs recover", "you're at 34 g protein, make lunch count"] { store.appendChat(ChatMessage(role: .coach, text: t)) }
        for w in 0...8 {
            let at = today.adding(-7 * w).date
            store.saveMeasurement(Measurement(name: "body weight", value: 82.4 + Double(w) * 0.22 + Double.random(in: -0.4...0.4, using: &rng), unit: "kg", at: min(at, .now), source: "Demo"))
        }
        store.saveMeasurement(Measurement(name: "body fat", value: 21.8, unit: "%", at: today.adding(-50).date, source: "Demo"))
        store.saveMeasurement(Measurement(name: "body fat", value: 20.9, unit: "%", at: today.adding(-4).date, source: "Demo"))
        store.sewMilestones(today: today)
        store.sawMilestones()
    }

    /// Twelve weeks of training days from today, each with the next workout in turn.
    @MainActor private static func takeTurns(_ store: Store, _ workouts: [Workout], today: Day) {
        store.changePlan(reason: "Demo sessions", versioned: false) { p in
            guard let i = p.commitments.firstIndex(where: { $0.id == "train" }) else { return }
            let c = p.commitments[i], days = (0..<84).map(today.adding).filter { d in if case .weekdays(let w)? = c.schedule(on: d) { w.contains(d.weekday) } else { false } }
            p.commitments[i].plannedFrom = today; p.commitments[i].setSchedule(.dates([]), from: today)
            p.sessions = days.enumerated().map { n, d in let w = workouts[n % workouts.count]; return PlannedSession(promiseID: c.id, day: d, title: w.title, workoutID: w.id) }
            p.settleSessions(today: today)
        }
    }

    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}
