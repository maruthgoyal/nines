import ActivityKit
import AppIntents
import Foundation

/// What the Lock Screen shows while someone cooks.
struct PrepActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        struct Timer: Codable, Hashable { var id: String, name: String, check: String?, start: Date, end: Date }
        /// nil once every step is done.
        var stepID: String?
        var title: String
        /// "Step 7 of 12"
        var position: String
        /// Soonest first, two at most.
        var timers: [Timer]
        /// The one that has run out.
        var ringing: Timer?
        var cabin: LogCabin
        var cloth: Cloth

        /// The app is asleep when a timer runs out, so going stale is what turns the card over.
        func after(_ isStale: Bool, now: Date = .now) -> ContentState {
            guard isStale, ringing == nil, let t = timers.first, t.end <= now.addingTimeInterval(1) else { return self }
            var s = self
            s.ringing = t; s.timers.removeFirst()
            return s
        }
    }
    var title: String
}

@MainActor
enum PrepActions {
    static var done: ((_ stepID: String) async -> Void)?
    static var seen: ((_ timerID: String) async -> Void)?
    static var more: ((_ timerID: String) async -> Void)?
}

struct PrepDoneIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Step Done"
    static let isDiscoverable = false
    @Parameter(title: "Step") var stepID: String
    init() {}
    init(stepID: String) { self.stepID = stepID }
    func perform() async throws -> some IntentResult { await PrepActions.done?(stepID); return .result() }
}

struct PrepSeenIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "It's Ready"
    static let isDiscoverable = false
    @Parameter(title: "Timer") var timerID: String
    init() {}
    init(timerID: String) { self.timerID = timerID }
    func perform() async throws -> some IntentResult { await PrepActions.seen?(timerID); return .result() }
}

struct PrepMoreIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "5 More Minutes"
    static let isDiscoverable = false
    @Parameter(title: "Timer") var timerID: String
    init() {}
    init(timerID: String) { self.timerID = timerID }
    func perform() async throws -> some IntentResult { await PrepActions.more?(timerID); return .result() }
}
