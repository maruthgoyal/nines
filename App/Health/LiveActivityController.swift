import ActivityKit
import Foundation

@MainActor
final class LiveActivityController {
    private var activity: Activity<SessionActivityAttributes>?
    /// On their way out. They still look active for a moment, so a workout started right after must not adopt one.
    private var ending: Set<String> = []
    private var last: Task<Void, Never>?

    /// Mirrors the session. Call on every change; it starts, updates and ends the activity.
    func sync(_ session: Session?, profile: Profile = Profile(), micOn: Bool = false) {
        guard let session, session.isActive else { return end() }
        var state = Self.state(session, profile: profile)
        state.micOn = micOn ? true : nil
        // When the app may not stay awake, going stale is what moves the Lock Screen on, a minute or two late.
        let content = ActivityContent(state: state, staleDate: state.isTiming ? state.timerEnd : .now.addingTimeInterval(3600))
        if activity == nil { activity = Activity<SessionActivityAttributes>.activities.first { !ending.contains($0.id) } }
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            inOrder { await activity.update(content) }
        } else if ActivityAuthorizationInfo().areActivitiesEnabled {
            activity = try? Activity.request(attributes: SessionActivityAttributes(title: session.title.label()), content: content)
        }
    }

    private func end() {
        let running = Activity<SessionActivityAttributes>.activities
        activity = nil
        ending.formUnion(running.map(\.id))
        inOrder { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
    }

    var isShowing: Bool { activity?.activityState == .active || activity?.activityState == .stale }

    /// iOS puts the app back to sleep the moment a button's intent returns, so those wait for this.
    func settle() async { await last?.value }

    /// Quick taps must land in the order they were made.
    private func inOrder(_ work: @escaping () async -> Void) {
        last = Task { [last] in await last?.value; await work() }
    }

    static func state(_ s: Session, profile: Profile = Profile()) -> SessionActivityAttributes.ContentState {
        let step = s.current
        var mode: SessionActivityAttributes.ContentState.Mode = step == nil ? .finished : .set
        if let t = s.timer { mode = t.isPaused ? .paused : t.kind == .rest ? .rest : t.kind == .count ? .count : .hold }
        // During a rest the current set is the one coming up.
        let set = step.map(s.shown)
        let after = step.map { set!.named($0.exercise.name.label()) }
        let last = s.timer.flatMap { $0.kind == .rest ? s.step($0.setID) : nil }.flatMap { l in l.countsUp ? l.set.shownMeters.flatMap { m in l.set.actualSeconds.map { "\(Fmt.distance(m, l.set.distanceUnit)) in \(Fmt.clock($0))" } } : nil }
        // Nothing to count when there's only one.
        let alone = step?.exercise.sets.count == 1, held = alone && step?.set.isHold == true && step?.countsUp == false
        return .init(mode: mode, setID: step?.id ?? "", exercise: step?.exercise.name.label() ?? "All sets done",
                     position: step.map { held ? "Hold for \(set!.summary)" : alone ? "" : "Set \($0.number) of \($0.exercise.sets.count)" } ?? "Open the app to finish",
                     // While one of several repeats runs, which one it is and how fast matter most.
                     target: held ? "" : mode == .count && !alone ? set?.label ?? "" : set?.summary ?? "", plates: step.flatMap { profile.plates(set!, of: $0.exercise) }, plateChange: s.timer.flatMap { $0.kind == .rest ? profile.plateChange(in: s, after: $0.setID) : nil }, last: last, countsUp: step?.countsUp == true ? true : nil, timerStart: s.timer?.startedAt, timerEnd: s.timer?.endsAt,
                     pausedText: s.timer.flatMap { t in t.pausedElapsed.map { Fmt.clock(Int($0)) } ?? t.pausedRemaining.map { Fmt.clock(Int($0.rounded(.up))) } },
                     next: after, figure: s.totalCount == 1 ? step?.exercise.demo?.id : nil, done: s.doneCount, missed: s.missedCount, total: s.totalCount, isTimed: step.map { $0.set.isHold || $0.countsUp } ?? false,
                     cabin: s.cabin, cloth: step.flatMap { s.cloths[$0.exercise.id] } ?? .teal)
    }
}
