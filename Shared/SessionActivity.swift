import ActivityKit
import AppIntents
import Foundation

/// What the Lock Screen and Dynamic Island show during a workout.
struct SessionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Mode: String, Codable { case set, hold, rest, paused, finished, count }

        var mode: Mode
        var setID: String
        var exercise: String
        /// "Set 2 of 4"
        var position: String
        /// "8 × 60 kg" or "45s"
        var target: String
        /// "20 + 5 each side", when the set is loaded with plates.
        var plates: String?
        /// "Add 5 each side", during a rest.
        var plateChange: String?
        /// "800 m in 3:27", during the rest after it.
        var last: String?
        /// It counts up, or will: the buttons are in its own cloth, and Pause is one of them.
        var countsUp: Bool?
        /// Hands-free is listening.
        var micOn: Bool?
        var timerStart: Date?
        var timerEnd: Date?
        /// Set while paused, as "0:32".
        var pausedText: String?
        /// What comes after a rest: "Goblet squat, 10 × 24 kg" or "Plank, 45 s".
        var next: String?
        /// Who does it, when it's the only exercise: a block of one piece says nothing by itself.
        var figure: String?
        var done: Int
        var missed: Int
        var total: Int
        /// The set can be started as a timed hold.
        var isTimed: Bool
        var cabin: LogCabin
        /// The current exercise's.
        var cloth: Cloth

        var isTiming: Bool { mode == .rest || mode == .hold }
        /// Once its timer has run out: a rest becomes the next set, a hold is ready to be marked.
        func after(_ isStale: Bool) -> ContentState {
            guard isStale, isTiming else { return self }
            var s = self
            if mode == .hold { s.isTimed = false; s.position = "Time's up" }
            s.mode = .set; s.timerStart = nil; s.timerEnd = nil
            return s
        }
        var upNext: String { next ?? "the last bit" }
        /// What comes next in two parts: a name that may be cut, and how much of it, which never is and stays in one piece.
        var nextParts: (name: String, amount: String)? {
            guard let next, next.hasPrefix(exercise + ", ") else { return nil }
            return (exercise, String(next.dropFirst(exercise.count + 2)).replacingOccurrences(of: " ", with: "\u{A0}"))
        }
    }

    var title: String
}

/// Live Activity buttons. LiveActivityIntent runs in the app's own process, so a tap
/// on the Lock Screen goes through the same store as a tap in the app.
@MainActor
enum SessionActions {
    static var mark: ((_ setID: String, _ done: Bool) async -> Void)?
    static var skipRest: (() async -> Void)?
    static var startHold: ((_ setID: String) async -> Void)?
    static var pause: (() async -> Void)?
}

struct MarkSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Mark Set"
    static let isDiscoverable = false

    @Parameter(title: "Set") var setID: String
    @Parameter(title: "Done") var done: Bool

    init() {}
    init(setID: String, done: Bool) { self.setID = setID; self.done = done }

    func perform() async throws -> some IntentResult {
        await SessionActions.mark?(setID, done)
        return .result()
    }
}

struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip Rest"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await SessionActions.skipRest?()
        return .result()
    }
}

struct PauseIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await SessionActions.pause?()
        return .result()
    }
}

struct StartHoldIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let isDiscoverable = false

    @Parameter(title: "Set") var setID: String

    init() {}
    init(setID: String) { self.setID = setID }

    func perform() async throws -> some IntentResult {
        await SessionActions.startHold?(setID)
        return .result()
    }
}
