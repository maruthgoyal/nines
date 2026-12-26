import Foundation
import HealthKit

/// Keeps the app running through a workout with the phone locked, so the Lock Screen moves on the moment a rest or hold ends.
/// Otherwise the app is asleep by then, and iOS gets round to a card that's out of date a minute or two later.
/// It's a workout to iOS, which needs leave to save workouts. Nothing it measures is kept: `HealthService.save` does that.
@MainActor
final class Awake: NSObject, HKWorkoutSessionDelegate {
    private let hk: HKHealthStore
    /// A timer has run out.
    var onTime: (() -> Void)?
    private var run: HKWorkoutSession?
    private var opening: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    /// The workout it was refused for, or that another app's took over from. It isn't tried again.
    private var refused: String?
    private var wanted: Session?

    init(_ hk: HKHealthStore) { self.hk = hk }

    /// Call on every change of the workout.
    func sync(_ s: Session?, allowed: Bool) {
        wanted = allowed && s?.isActive == true ? s : nil
        clock?.cancel()
        guard let s = wanted else { return stop() }
        if run == nil, opening == nil, refused != s.id { opening = Task { await open(s.id); opening = nil } }
        clock = Task { [weak self] in
            // Half a second behind iOS's own alert, which a timer that follows would take the place of.
            if let end = Self.end(of: s) {
                try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow) + 0.5))
                if !Task.isCancelled { self?.onTime?() }
            }
            // Someone who forgot to finish isn't training all night.
            try? await Task.sleep(for: .seconds(1800))
            if !Task.isCancelled { self?.stop() }
        }
    }

    static func end(of s: Session) -> Date? { s.timer.flatMap { $0.kind == .count || $0.isPaused ? nil : $0.endsAt } }

    private func open(_ id: String) async {
        // What was running when the app closed goes on.
        let before = try? await hk.recoverActiveWorkoutSession()
        guard wanted?.id == id else { before?.end(); return }
        if let before { before.delegate = self; run = before; return }
        let c = HKWorkoutConfiguration()
        c.activityType = .traditionalStrengthTraining
        c.locationType = .indoor
        guard let new = try? HKWorkoutSession(healthStore: hk, configuration: c) else { refused = id; return }
        new.delegate = self
        run = new
        new.startActivity(with: .now)
    }

    private func stop() {
        clock?.cancel()
        run?.end()
        run = nil
    }

    private func ended(_ s: HKWorkoutSession) {
        guard s === run else { return }
        run = nil
        refused = wanted?.id
    }

    nonisolated func workoutSession(_ s: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        if state == .ended { Task { @MainActor in ended(s) } }
    }
    nonisolated func workoutSession(_ s: HKWorkoutSession, didFailWithError error: Error) { Task { @MainActor in ended(s) } }
}
