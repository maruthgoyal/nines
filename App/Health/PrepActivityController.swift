import ActivityKit
import Foundation

/// Mirrors the prep session on the Lock Screen, once its first step is done.
@MainActor
final class PrepActivityController {
    private var activity: Activity<PrepActivityAttributes>?
    private var ending: Set<String> = []
    private var last: Task<Void, Never>?

    func sync(_ s: PrepSession?, in p: MealPlan?) {
        guard let s, let p else { return end() }
        let state = Self.state(s, in: p), content = ActivityContent(state: state, staleDate: state.ringing == nil ? state.timers.first?.end ?? .now.addingTimeInterval(3600) : .now.addingTimeInterval(3600))
        if activity == nil { activity = Activity<PrepActivityAttributes>.activities.first { !ending.contains($0.id) } }
        if let activity, activity.activityState == .active || activity.activityState == .stale { inOrder { await activity.update(content) } }
        else if ActivityAuthorizationInfo().areActivitiesEnabled { activity = try? Activity.request(attributes: .init(title: s.title.label()), content: content) }
    }
    private func end() {
        let running = Activity<PrepActivityAttributes>.activities
        activity = nil
        ending.formUnion(running.map(\.id))
        inOrder { for a in running { await a.end(nil, dismissalPolicy: .immediate) } }
    }
    func settle() async { await last?.value }
    private func inOrder(_ work: @escaping () async -> Void) { last = Task { [last] in await last?.value; await work() } }

    static func state(_ s: PrepSession, in p: MealPlan, now: Date = .now) -> PrepActivityAttributes.ContentState {
        func timer(_ t: PrepSession.Timer) -> PrepActivityAttributes.ContentState.Timer { .init(id: t.id, name: t.title.label(Limit.name), check: s.steps.first { $0.id == t.id }?.check.map { $0.count <= Limit.line ? $0 : "Open the app to check it" }, start: t.startedAt, end: t.endsAt) }
        // Long text isn't only hard to read there, iOS turns the whole card down. A step that's cut says so, since the rest may be how hot it has to get.
        let step = s.current, cut = (step?.title.count ?? 0) > Limit.line
        return .init(stepID: step?.id, title: step?.title.label(Limit.line) ?? "All steps done", position: step.map { "Step \(s.number($0.id)) of \(s.steps.count)\(cut ? ", more in the app" : "")" } ?? "Open the app to finish",
                     timers: s.running(now).prefix(2).map(timer), ringing: s.ringing(now).first.map(timer), cabin: s.cabin(in: p, at: step?.id), cloth: s.cloth(step, in: p))
    }
}
