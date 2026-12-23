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
        var s: Set<HKObjectType> = [HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis), HKCategoryType(.mindfulSession)]
        for m in HealthMetric.allCases { if let q = m.quantity { s.insert(HKQuantityType(q.0)) } }
        return s
    }()
    private static let foodTypes: [(String, HKQuantityTypeIdentifier, HKUnit)] = [
        ("kcal", .dietaryEnergyConsumed, .kilocalorie()), ("protein_g", .dietaryProtein, .gram()),
        ("carbs_g", .dietaryCarbohydrates, .gram()), ("fat_g", .dietaryFatTotal, .gram()), ("fiber_g", .dietaryFiber, .gram()),
    ]
    private static let writes: Set<HKSampleType> = Set(foodTypes.map { HKQuantityType($0.1) as HKSampleType }).union([HKObjectType.workoutType()])

    func connect() async throws {
        guard Self.available else { throw StoreError("Apple Health isn't available on this device.") }
        try await hk.requestAuthorization(toShare: Self.writes, read: Self.reads)
    }

    /// iOS never says that reading was refused. But when saving was refused too and there's nothing to read, it's a no.
    func sharesNothing() async -> Bool {
        guard Self.writes.allSatisfy({ hk.authorizationStatus(for: $0) != .sharingAuthorized }) else { return false }
        for m in [HealthMetric.steps, .sleep_hours, .active_kcal, .body_weight_kg, .resting_heart_rate] { if let v = try? await daily(m, days: 30), !v.isEmpty { return false } }
        let from = Day.today.adding(-90).start
        return ((try? await samples(.workoutType(), from: from)) ?? []).isEmpty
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

    /// The read_health tool.
    func read(_ metrics: [String], days: Int) async throws -> JSON {
        var out: [JSON.Member] = []
        for name in metrics {
            guard let m = HealthMetric(rawValue: name) else { continue }
            if m == .workouts {
                let w = try await samples(.workoutType(), from: Day.today.adding(1 - days).start).compactMap { $0 as? HKWorkout }
                guard !w.isEmpty else { out.append(.init(key: name, value: "No data. It may not be tracked, or access to it is off.")); continue }
                out.append(.init(key: name, value: .array(w.suffix(60).map { w in
                    ["day": .string(Day(containing: w.startDate).key), "type": .num(Int(w.workoutActivityType.rawValue)), "name": .string(w.workoutActivityType.label), "minutes": .num((w.duration / 60).rounded()), "source": .string(w.sourceRevision.source.name)]
                })))
                continue
            }
            let d = try await daily(m, days: days)
            out.append(.init(key: name, value: d.isEmpty ? "No data. It may not be tracked, or access to it is off." : .object(d.sorted { $0.key < $1.key }.map { .init(key: $0.key.key, value: .num($0.value)) })))
        }
        return .object(out)
    }

    func save(_ s: Session) async throws {
        guard let end = s.endedAt, end > s.startedAt, hk.authorizationStatus(for: .workoutType()) == .sharingAuthorized else { return }
        let c = HKWorkoutConfiguration()
        // The coach can program anything, so only call it strength when something was lifted.
        c.activityType = s.volume > 0 ? .traditionalStrengthTraining : .other
        let b = HKWorkoutBuilder(healthStore: hk, configuration: c, device: .local())
        try await b.beginCollection(at: s.startedAt)
        try await b.addMetadata([HKMetadataKeyWorkoutBrandName: s.title, HKMetadataKeyExternalUUID: s.id])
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
    func removeSamples() async throws {
        for t: HKSampleType in [HKQuantityType(.stepCount), HKQuantityType(.restingHeartRate), HKQuantityType(.bodyMass), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()] + Self.writes.filter({ $0 is HKQuantityType }) {
            _ = try? await hk.deleteObjects(of: t, predicate: HKQuery.predicateForObjects(from: .default()))
        }
    }
}
#endif

private extension HKWorkoutActivityType {
    var label: String {
        switch self {
        case .running: "Running"
        case .walking: "Walking"
        case .cycling: "Cycling"
        case .swimming: "Swimming"
        case .yoga: "Yoga"
        case .hiking: "Hiking"
        case .rowing: "Rowing"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength"
        case .highIntensityIntervalTraining: "HIIT"
        case .coreTraining: "Core"
        case .climbing: "Climbing"
        case .tennis: "Tennis"
        case .soccer: "Football (soccer)"
        case .basketball: "Basketball"
        default: "Other"
        }
    }
}
