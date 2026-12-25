import shutil,sys
P=__file__.rsplit('/',1)[0]
shutil.copy(P+'/Effort.swift','App/Core/Effort.swift')
def ed(f,rs):
    s=open(f).read()
    for x,y in rs:
        assert s.count(x)==1,(f,x,s.count(x)); s=s.replace(x,y)
    open(f,'w').write(s)
s=open('App/Health/HealthService.swift').read()
i=s.index('\nprivate extension HKWorkoutActivityType'); s=s[:i]
open('App/Health/HealthService.swift','w').write(s)
ed('App/Health/HealthService.swift',[
('''HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis), HKCategoryType(.mindfulSession)]
''','''HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis), HKCategoryType(.mindfulSession), HKQuantityType(.heartRate)]
        for d in distances { s.insert(HKQuantityType(d.type)) }
'''),
('''    private static let foodTypes:''','''    /// Apple Health keeps distance by sport.
    private static let distances: [(type: HKQuantityTypeIdentifier, sports: [String])] = [
        (.distanceWalkingRunning, ["running", "walking", "hiking", "track and field"]), (.distanceCycling, ["cycling", "hand cycling"]), (.distanceSwimming, ["swimming"]), (.distanceRowing, ["rowing"]),
        (.distancePaddleSports, ["paddling"]), (.distanceWheelchair, ["wheelchair walk pace", "wheelchair run pace"]), (.distanceCrossCountrySkiing, ["cross-country skiing"]), (.distanceDownhillSnowSports, ["downhill skiing", "snowboarding"]), (.distanceSkatingSports, ["skating"]),
    ]
    private static func distance(of sport: String) -> HKQuantityType? { distances.first { $0.sports.contains { Sport.same($0, sport) } }.map { HKQuantityType($0.type) } }
    private static let foodTypes:'''),
('''.union([HKObjectType.workoutType()])
''','''.union([HKObjectType.workoutType()]).union(distances.map { HKQuantityType($0.type) })
'''),
('''    var canSaveWorkouts''','''    /// There's something new to ask for, such as distance after an update.
    func hasMoreToAsk() async -> Bool { Self.available && (try? await hk.statusForAuthorizationRequest(toShare: Self.writes, read: Self.reads)) == .shouldRequest }
    var canSaveWorkouts'''),
('''                let w = try await samples(.workoutType(), from: Day.today.adding(1 - days).start).compactMap { $0 as? HKWorkout }
''','''                let w = try await efforts(days: days)
'''),
('''                    ["day": .string(Day(containing: w.startDate).key), "type": .num(Int(w.workoutActivityType.rawValue)), "name": .string(w.workoutActivityType.label), "minutes": .num((w.duration / 60).rounded()), "source": .string(w.sourceRevision.source.name)]
                })))''','''                    Self.json(w, home: home)
                })))'''),
('''func read(_ metrics: [String], days: Int) async''','''func read(_ metrics: [String], days: Int, home: DistanceUnit) async'''),
('''    /// The read_health tool.
''','''    // MARK: Workouts

    func efforts(days: Int, today: Day = .today) async throws -> [Effort] {
        try await samples(.workoutType(), from: today.adding(1 - days).start).compactMap { $0 as? HKWorkout }.map(Self.effort)
    }

    private static func effort(_ w: HKWorkout) -> Effort {
        let name = Sport.name(health: w.workoutActivityType.rawValue) ?? "other"
        var e = Effort(id: w.uuid.uuidString, sport: name, start: w.startDate, end: w.endDate, seconds: w.duration, source: w.sourceRevision.source.name, ours: w.sourceRevision.source == .default())
        fill(&e) { w.statistics(for: $0) }
        e.climb = (w.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity)?.doubleValue(for: .meter())
        // Watches mark laps, or else the stretches they split it into.
        let marks = w.workoutEvents ?? [], laps = marks.filter { $0.type == .lap }
        let lapLength = (w.metadata?[HKMetadataKeyLapLength] as? HKQuantity)?.doubleValue(for: .meter())
        let split = (laps.isEmpty ? marks.filter { $0.type == .segment } : laps).filter { $0.dateInterval.duration > 0 }
        if split.count > 1 { e.laps = split.map { .init(seconds: $0.dateInterval.duration, meters: laps.isEmpty ? nil : lapLength) } }
        if w.workoutActivities.count > 1 {
            e.parts = w.workoutActivities.compactMap { a in
                guard let end = a.endDate, a.workoutConfiguration.activityType != .transition else { return nil }
                var p = Effort(id: a.uuid.uuidString, sport: Sport.name(health: a.workoutConfiguration.activityType.rawValue) ?? "other", start: a.startDate, end: end, seconds: a.duration, source: e.source, ours: e.ours)
                fill(&p) { a.statistics(for: $0) }
                return p
            }
            // One sport in two halves is still one workout.
            if Set(e.parts!.map(\\.sport)).count < 2 { e.parts = nil }
        }
        return e
    }
    private static func fill(_ e: inout Effort, _ stats: (HKQuantityType) -> HKStatistics?) {
        let beats = HKUnit.count().unitDivided(by: .minute())
        if let d = distance(of: e.sport) { e.meters = stats(d)?.sumQuantity()?.doubleValue(for: .meter()) }
        if e.meters == 0 { e.meters = nil }
        let heart = stats(HKQuantityType(.heartRate))
        e.heart = heart?.averageQuantity()?.doubleValue(for: beats); e.topHeart = heart?.maximumQuantity()?.doubleValue(for: beats)
        e.kcal = stats(HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
    }

    static func json(_ e: Effort, home: DistanceUnit) -> JSON {
        func whole(_ v: Double?) -> JSON? { v.map { .num($0.rounded()) } }
        return .obj(["day": .string(e.day.key), "sport": .string(e.sport), "minutes": .num((e.seconds / 60).rounded()), "meters": whole(e.meters), "pace": Pace.text(e.sport, meters: e.meters, seconds: e.seconds, home: home).map(JSON.string),
                     "heart_average": whole(e.heart), "heart_highest": whole(e.topHeart), "active_kcal": whole(e.kcal), "climb_meters": whole(e.climb),
                     // A long pool swim has hundreds.
                     "laps": e.laps.map { l in .array(l.prefix(40).map { .obj(["seconds": .num($0.seconds.rounded()), "meters": whole($0.meters)]) }) }, "lap_count": e.laps.map { .num($0.count) },
                     "parts": e.parts.map { .array($0.map { json($0, home: home) }) }, "source": .string(e.source), "saved_by_this_app": e.ours ? true : nil])
    }

    /// The read_health tool.
'''),
('''        c.activityType = s.volume > 0 ? .traditionalStrengthTraining : .other
''','''        let sports = Set(s.steps.filter { $0.set.status == .done }.compactMap(\\.exercise.sport)), effort = s.effort
        let sport = sports.count == 1 ? sports.first : nil
        c.activityType = sport.flatMap(Sport.health).flatMap(HKWorkoutActivityType.init) ?? (s.volume > 0 ? .traditionalStrengthTraining : .other)
        // Logged afterwards: it didn't happen while this was open.
        if let took = effort.seconds, Double(took) > end.timeIntervalSince(s.startedAt) + 120 { return }
        // The watch has it already.
        let there = (try? await samples(.workoutType(), from: s.startedAt.addingTimeInterval(-12 * 3600))) ?? []
        if there.contains(where: { $0.sourceRevision.source != .default() && Effort(id: "", sport: "", start: $0.startDate, end: $0.endDate, seconds: 0, source: "").overlaps(s.startedAt, end) }) { return }
'''),
('''        try await b.endCollection(at: end)
''','''        if let sport, let m = effort.meters, m > 0, let type = Self.distance(of: sport), hk.authorizationStatus(for: type) == .sharingAuthorized {
            try await b.addSamples([HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: m), start: s.startedAt, end: end)])
        }
        try await b.endCollection(at: end)
'''),
])
ed('App/Core/Store.swift',[('''        let id = "\\(commitmentID)@\\(day.key)"
        entries[id] = nil''','''        let id = "\\(commitmentID)@\\(day.key)"
        // Taken back by hand, so Apple Health shouldn't put it right back.
        if entries[id]?.source == "health" { updatePrefs { $0.letGo = Array((($0.letGo ?? []) + [id]).suffix(40)) } }
        entries[id] = nil''')])
ed('App/Core/Models.swift',[('''    var lastHeartbeat: Date?
}''','''    var lastHeartbeat: Date?
    /// Days they took back after Apple Health had filled them in: "promise@day".
    var letGo: [String]?
    /// Asked once whether Health may share distance and heart rate too.
    var askedForSport: Bool?
}'''),
('''"workout", "auto" or "honest" for one tap on "Can't" or "Today's cooked".''','''"workout", "auto", "health" for something their watch recorded, or "honest" for one tap on "Can't" or "Today's cooked".''')])
ed('App/Core/AppModel.swift',[
('health.read(m, days: d)','health.read(m, days: d, home: self?.store.profile.distance ?? .km)'),
('''        if let v = try? await health.daily(.body_weight_kg, days: 90) {''','''        if let all = try? await health.efforts(days: 7) { store.keep(all) }
        if let v = try? await health.daily(.body_weight_kg, days: 90) {'''),
])
shutil.copy(P+'/EffortTests.swift','Tests/EffortTests.swift')
ed('App/Core/AppModel.swift',[
('store.onPlan = { [weak self] in Task { await self?.syncHealth() } }','store.onPlan = { [weak self] in Task { await self?.syncHealth(); await self?.offerSport() } }'),
('''            store.updatePrefs { $0.healthConnected = true }
''','''            // That asked for everything there is.
            store.updatePrefs { $0.healthConnected = true; $0.askedForSport = true }
'''),
('''    func syncHealth() async {''','''    /// Whoever connected Health before it could share distance and heart rate gets one card about it, once there's a sport in the plan.
    private func offerSport() async {
        guard store.prefs.healthConnected, store.prefs.askedForSport == nil, !store.isDemo, store.hasSport, await health.hasMoreToAsk(), store.prefs.askedForSport == nil else { return }
        store.updatePrefs { $0.askedForSport = false }
        store.appendChat(ChatMessage(role: .coach, text: "Want me to see how far and how hard your training was? Health can share that too.", link: .connect("sport")))
    }

    func syncHealth() async {'''),
])
ed('App/Features/Chat/ChatView.swift',[('''        case "notifications":
            connection("bell.fill"''','''        case "sport":
            connection("heart.fill", "Distance and heart rate", "Allow", done: app.store.prefs.askedForSport == true) {
                busy = true
                Task { problem = await app.connectHealth(); busy = false }
            }
        case "notifications":
            connection("bell.fill"''')])
