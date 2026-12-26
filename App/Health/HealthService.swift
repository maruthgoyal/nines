import Foundation
import HealthKit

enum HealthMetric: String, CaseIterable, Sendable {
    case steps, active_kcal, exercise_minutes, sleep_hours, mindful_minutes, water_ml
    case resting_heart_rate, hrv_ms, vo2_max, body_weight_kg, body_fat_percent, lean_mass_kg, dietary_kcal, dietary_protein_g, workouts

    /// Quantity type, unit, and whether a day adds up or averages.
    var quantity: (HKQuantityTypeIdentifier, HKUnit, Bool)? {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        return switch self {
        case .steps: (.stepCount, .count(), true)
        case .active_kcal: (.activeEnergyBurned, .kilocalorie(), true)
        case .exercise_minutes: (.appleExerciseTime, .minute(), true)
        case .water_ml: (.dietaryWater, .literUnit(with: .milli), true)
        case .dietary_kcal: (.dietaryEnergyConsumed, .kilocalorie(), true)
        case .dietary_protein_g: (.dietaryProtein, .gram(), true)
        case .resting_heart_rate: (.restingHeartRate, perMinute, false)
        case .hrv_ms: (.heartRateVariabilitySDNN, .secondUnit(with: .milli), false)
        case .vo2_max: (.vo2Max, HKUnit(from: "ml/kg*min"), false)
        case .body_weight_kg: (.bodyMass, .gramUnit(with: .kilo), false)
        case .body_fat_percent: (.bodyFatPercentage, .percent(), false)
        case .lean_mass_kg: (.leanBodyMass, .gramUnit(with: .kilo), false)
        case .sleep_hours, .mindful_minutes, .workouts: nil
        }
    }
}

/// Apple Health in and out. Most wearables and apps sync here, so this is also how
/// Whoop, Oura, Garmin, Strava and smart scales reach the coach.
final class HealthService: Sendable {
    let hk = HKHealthStore()
    static var available: Bool { HKHealthStore.isHealthDataAvailable() }

    private static let reads: Set<HKObjectType> = {
        var s: Set<HKObjectType> = [HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis), HKCategoryType(.mindfulSession), HKQuantityType(.heartRate)]
        for d in distances { s.insert(HKQuantityType(d.type)) }
        for m in HealthMetric.allCases { if let q = m.quantity { s.insert(HKQuantityType(q.0)) } }
        return s
    }()
    /// Apple Health keeps distance by sport.
    private static let distances: [(type: HKQuantityTypeIdentifier, sports: [String])] = [
        (.distanceWalkingRunning, ["running", "walking", "hiking", "track and field"]), (.distanceCycling, ["cycling", "hand cycling"]), (.distanceSwimming, ["swimming"]), (.distanceRowing, ["rowing"]),
        (.distancePaddleSports, ["paddling"]), (.distanceWheelchair, ["wheelchair walk pace", "wheelchair run pace"]), (.distanceCrossCountrySkiing, ["cross-country skiing"]), (.distanceDownhillSnowSports, ["downhill skiing", "snowboarding"]), (.distanceSkatingSports, ["skating"]),
    ]
    private static func distance(of sport: String) -> HKQuantityType? { distances.first { $0.sports.contains { Sport.same($0, sport) } }.map { HKQuantityType($0.type) } }
    private static let foodTypes: [(String, HKQuantityTypeIdentifier, HKUnit)] = [
        ("kcal", .dietaryEnergyConsumed, .kilocalorie()), ("protein_g", .dietaryProtein, .gram()),
        ("carbs_g", .dietaryCarbohydrates, .gram()), ("fat_g", .dietaryFatTotal, .gram()), ("fiber_g", .dietaryFiber, .gram()),
    ]
    private static let writes: Set<HKSampleType> = Set(foodTypes.map { HKQuantityType($0.1) as HKSampleType }).union([HKObjectType.workoutType()]).union(distances.map { HKQuantityType($0.type) })

    func connect() async throws {
        guard Self.available else { throw StoreError("Apple Health isn't available on this device.") }
        try await hk.requestAuthorization(toShare: Self.writes, read: Self.reads)
    }

    /// iOS never says that reading was refused. But when saving was refused too and there's nothing to read, it's a no.
    func sharesNothing() async -> Bool {
        guard Self.writes.allSatisfy({ hk.authorizationStatus(for: $0) != .sharingAuthorized }) else { return false }
        for m in [HealthMetric.steps, .sleep_hours, .active_kcal, .body_weight_kg, .resting_heart_rate] {
            do { if try await !daily(m, days: 30).isEmpty { return false } }
            // Still locked away, right after the phone was. That says nothing about what's shared.
            catch HKError.errorDatabaseInaccessible { return false }
            catch {}
        }
        let from = Day.today.adding(-90).start
        return ((try? await samples(.workoutType(), from: from)) ?? []).isEmpty
    }
    /// There's something new to ask for, such as distance after an update.
    func hasMoreToAsk() async -> Bool {
        guard Self.available, let status = try? await hk.statusForAuthorizationRequest(toShare: Self.writes, read: Self.reads) else { return false }
        return status == .shouldRequest
    }
    var canSaveWorkouts: Bool { hk.authorizationStatus(for: .workoutType()) == .sharingAuthorized }

    /// Daily values keyed by app day.
    func daily(_ metric: HealthMetric, days: Int, today: Day = .today) async throws -> [Day: Double] {
        let from = today.adding(1 - days).start
        if metric == .sleep_hours { return try await sleep(from: from) }
        if metric == .mindful_minutes {
            let s = try await samples(HKCategoryType(.mindfulSession), from: from)
            return s.reduce(into: [:]) { $0[Day(containing: $1.startDate), default: 0] += $1.endDate.timeIntervalSince($1.startDate) / 60 }
        }
        guard let (id, unit, sums) = metric.quantity else { return [:] }
        let q = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: from, end: nil)),
            options: sums ? .cumulativeSum : .discreteAverage, anchorDate: from, intervalComponents: DateComponents(day: 1))
        var out: [Day: Double] = [:]
        try await q.result(for: hk).enumerateStatistics(from: from, to: .now) { s, _ in
            guard let v = (sums ? s.sumQuantity() : s.averageQuantity())?.doubleValue(for: unit) else { return }
            out[Day(containing: s.startDate.addingTimeInterval(3600))] = metric == .body_fat_percent ? v * 100 : v
        }
        return out
    }

    private func samples(_ type: HKSampleType, from: Date) async throws -> [HKSample] {
        try await HKSampleQueryDescriptor(predicates: [.sample(type: type, predicate: HKQuery.predicateForSamples(withStart: from, end: nil))], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: hk)
    }

    /// Time asleep, credited to the day you woke up. Overlapping sources (watch and ring) count once.
    private func sleep(from: Date) async throws -> [Day: Double] {
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let s = try await samples(HKCategoryType(.sleepAnalysis), from: from.addingTimeInterval(-12 * 3600))
            .compactMap { $0 as? HKCategorySample }.filter { asleep.contains($0.value) }
        return Self.sleepHours(s.map { DateInterval(start: $0.startDate, end: $0.endDate) }).filter { $0.key.start >= from }
    }

    static func sleepHours(_ intervals: [DateInterval]) -> [Day: Double] {
        var merged: [DateInterval] = []
        for i in intervals.sorted(by: { $0.start < $1.start }) {
            if let l = merged.last, i.start <= l.end { merged[merged.count - 1] = DateInterval(start: l.start, end: max(l.end, i.end)) } else { merged.append(i) }
        }
        // Group by the night: anything ending before 6pm belongs to that date.
        return merged.reduce(into: [:]) { out, i in
            let shifted = i.end.addingTimeInterval(6 * 3600)
            let c = Day.calendar.dateComponents([.year, .month, .day], from: shifted)
            if let d = Day(String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)) { out[d, default: 0] += i.duration / 3600 }
        }
    }

    // MARK: Workouts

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
            if Set(e.parts!.map(\.sport)).count < 2 { e.parts = nil }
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
    func read(_ metrics: [String], days: Int, home: DistanceUnit) async throws -> JSON {
        var out: [JSON.Member] = []
        for name in metrics {
            guard let m = HealthMetric(rawValue: name) else { continue }
            if m == .workouts {
                let w = try await efforts(days: days)
                guard !w.isEmpty else { out.append(.init(key: name, value: "No data. It may not be tracked, or access to it is off.")); continue }
                out.append(.init(key: name, value: .array(w.suffix(60).map { w in
                    Self.json(w, home: home)
                })))
                continue
            }
            let d = try await daily(m, days: days)
            out.append(.init(key: name, value: d.isEmpty ? "No data. It may not be tracked, or access to it is off." : .object(d.sorted { $0.key < $1.key }.map { .init(key: $0.key.key, value: .num($0.value)) })))
        }
        return .object(out)
    }

    /// The time a workout is saved with. Nil when nothing was done, or when it can't be true: Health ends the app over a sample that lasts for days.
    static func span(_ s: Session) -> DateInterval? {
        guard s.doneCount > 0, let end = s.stoppedAt, end > s.startedAt, end.timeIntervalSince(s.startedAt) < 86_400 else { return nil }
        return DateInterval(start: s.startedAt, end: end)
    }

    func save(_ s: Session) async throws {
        guard let end = Self.span(s)?.end, hk.authorizationStatus(for: .workoutType()) == .sharingAuthorized else { return }
        let c = HKWorkoutConfiguration()
        // The coach can program anything, so only call it strength when something was lifted.
        let sports = Set(s.steps.filter { $0.set.status == .done }.compactMap(\.exercise.sport)), effort = s.effort
        let sport = sports.count == 1 ? sports.first : nil
        c.activityType = sport.flatMap(Sport.health).flatMap(HKWorkoutActivityType.init) ?? (s.volume > 0 ? .traditionalStrengthTraining : .other)
        // Logged afterwards: it didn't happen while this was open.
        if let took = effort.seconds, Double(took) > end.timeIntervalSince(s.startedAt) + 120 { return }
        // The watch has it already.
        let there = (try? await samples(.workoutType(), from: s.startedAt.addingTimeInterval(-12 * 3600))) ?? []
        if there.contains(where: { $0.sourceRevision.source != .default() && Effort(id: "", sport: "", start: $0.startDate, end: $0.endDate, seconds: 0, source: "").overlaps(s.startedAt, end) }) { return }
        let b = HKWorkoutBuilder(healthStore: hk, configuration: c, device: .local())
        try await b.beginCollection(at: s.startedAt)
        try await b.addMetadata([HKMetadataKeyWorkoutBrandName: s.title, HKMetadataKeyExternalUUID: s.id])
        if let sport, let m = effort.meters, m > 0, let type = Self.distance(of: sport), hk.authorizationStatus(for: type) == .sharingAuthorized {
            try await b.addSamples([HKQuantitySample(type: type, quantity: HKQuantity(unit: .meter(), doubleValue: m), start: s.startedAt, end: end)])
        }
        try await b.endCollection(at: end)
        try await b.finishWorkout()
    }

    func save(_ f: FoodEntry) async throws {
        let samples = Self.foodTypes.compactMap { key, id, unit -> HKSample? in
            guard let v = f.nutrients[key], v > 0, hk.authorizationStatus(for: HKQuantityType(id)) == .sharingAuthorized else { return nil }
            return HKQuantitySample(type: HKQuantityType(id), quantity: HKQuantity(unit: unit, doubleValue: v), start: f.at, end: f.at, metadata: [HKMetadataKeyFoodType: f.title, HKMetadataKeyExternalUUID: f.id])
        }
        if !samples.isEmpty { try await hk.save(samples) }
    }
}

#if DEBUG
extension HealthService {
    /// Two weeks of made-up numbers for trying Health in the simulator. Day n back: 8000 + 100n steps (from two overlapping entries),
    /// 7.5 h asleep (watch and ring both reporting it), resting heart rate 58, and 80 + 0.1n kg.
    func seedSamples() async throws {
        let steps = HKQuantityType(.stepCount), rest = HKQuantityType(.restingHeartRate), mass = HKQuantityType(.bodyMass), sleep = HKCategoryType(.sleepAnalysis)
        try await hk.requestAuthorization(toShare: [steps, rest, mass, sleep], read: [steps, rest, mass, sleep])
        var s: [HKSample] = []
        for n in 0..<14 {
            let noon = Day.today.adding(-n).date, start = Day.today.adding(-n).start
            let morning = min(noon.addingTimeInterval(-3 * 3600), .now.addingTimeInterval(-7200))
            s.append(HKQuantitySample(type: steps, quantity: .init(unit: .count(), doubleValue: 5000), start: morning, end: morning.addingTimeInterval(1800)))
            s.append(HKQuantitySample(type: steps, quantity: .init(unit: .count(), doubleValue: Double(3000 + 100 * n)), start: morning.addingTimeInterval(1800), end: morning.addingTimeInterval(3600)))
            s.append(HKQuantitySample(type: rest, quantity: .init(unit: .count().unitDivided(by: .minute()), doubleValue: 58), start: morning, end: morning))
            s.append(HKQuantitySample(type: mass, quantity: .init(unit: .gramUnit(with: .kilo), doubleValue: 80 + 0.1 * Double(n)), start: morning, end: morning))
            for (a, b) in [(-4.0, 3.5), (-3.8, 3.4)] { s.append(HKCategorySample(type: sleep, value: HKCategoryValueSleepAnalysis.asleepCore.rawValue, start: start.addingTimeInterval(a * 3600), end: start.addingTimeInterval(b * 3600))) }
        }
        try await hk.save(s)
    }
    /// A made-up run this morning: 10.2 km in 55 minutes with a five-minute stop, heart at 125 and then 171, 80 m up, two laps.
    func seedRun() async throws {
        let heart = HKQuantityType(.heartRate), far = HKQuantityType(.distanceWalkingRunning)
        try await hk.requestAuthorization(toShare: [heart, far, .workoutType()], read: Self.reads)
        let c = HKWorkoutConfiguration(); c.activityType = .running
        let b = HKWorkoutBuilder(healthStore: hk, configuration: c, device: .local()), start = Date.now.addingTimeInterval(-4 * 3600), end = start.addingTimeInterval(3600)
        try await b.beginCollection(at: start)
        try await b.addMetadata([HKMetadataKeyElevationAscended: HKQuantity(unit: .meter(), doubleValue: 80)])
        let beats = HKUnit.count().unitDivided(by: .minute())
        try await b.addSamples([HKQuantitySample(type: far, quantity: .init(unit: .meter(), doubleValue: 10200), start: start, end: end)]
            + [125, 171].enumerated().map { HKQuantitySample(type: heart, quantity: .init(unit: beats, doubleValue: Double($1)), start: start.addingTimeInterval(Double($0) * 600), end: start.addingTimeInterval(Double($0) * 600)) })
        try await b.addWorkoutEvents([HKWorkoutEvent(type: .pause, dateInterval: .init(start: start.addingTimeInterval(1800), duration: 0), metadata: nil), HKWorkoutEvent(type: .resume, dateInterval: .init(start: start.addingTimeInterval(2100), duration: 0), metadata: nil),
                                      HKWorkoutEvent(type: .lap, dateInterval: .init(start: start, duration: 1700), metadata: nil), HKWorkoutEvent(type: .lap, dateInterval: .init(start: start.addingTimeInterval(2100), duration: 1500), metadata: nil)])
        try await b.endCollection(at: end)
        try await b.finishWorkout()
    }
    func removeSamples() async throws {
        for t: HKSampleType in [HKQuantityType(.stepCount), HKQuantityType(.restingHeartRate), HKQuantityType(.bodyMass), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()] + Self.writes.filter({ $0 is HKQuantityType }) {
            _ = try? await hk.deleteObjects(of: t, predicate: HKQuery.predicateForObjects(from: .default()))
        }
    }
}
#endif
