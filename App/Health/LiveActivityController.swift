import ActivityKit
import Foundation

@MainActor
final class LiveActivityController {
    private var activity: Activity<SessionActivityAttributes>?

    /// Mirrors the session. Call on every change; it starts, updates and ends the activity.
    func sync(_ session: Session?) {
        guard let session, session.isActive else { return end() }
        let state = Self.state(session)
        // Goes stale if the app is killed, so the Lock Screen never shows a dead timer as live.
        let content = ActivityContent(state: state, staleDate: .now.addingTimeInterval(3600))
        if activity == nil { activity = Activity<SessionActivityAttributes>.activities.first }
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: SessionActivityAttributes(title: session.title), content: content)
        }
    }

    private func end() {
        let running = Activity<SessionActivityAttributes>.activities
        activity = nil
        Task { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    static func state(_ s: Session) -> SessionActivityAttributes.ContentState {
        let step = s.current
        var mode: SessionActivityAttributes.ContentState.Mode = step == nil ? .finished : .set
        if let t = s.timer { mode = t.pausedRemaining != nil ? .paused : t.kind == .rest ? .rest : .hold }
        // During a rest the current set is the one coming up.
        let resting = s.timer.flatMap { s.step($0.setID)?.exercise.id }
        let after = step.map { $0.exercise.id == resting ? "set \($0.number), \($0.set.summary)" : "\($0.exercise.name), \($0.set.summary)" }
        return .init(mode: mode, setID: step?.id ?? "", exercise: step?.exercise.name ?? "All sets done",
                     position: step.map { "Set \($0.number) of \($0.exercise.sets.count)" } ?? "Open the app to finish",
                     target: step?.set.summary ?? "", timerStart: s.timer?.startedAt, timerEnd: s.timer?.endsAt,
                     pausedText: s.timer?.pausedRemaining.map { Fmt.clock(Int($0.rounded(.up))) },
                     next: after, done: s.doneCount, missed: s.missedCount, total: s.totalCount, isTimed: step?.set.isHold ?? false,
                     cabin: s.cabin, cloth: step.flatMap { s.cloths[$0.exercise.id] } ?? .teal)
    }
}
