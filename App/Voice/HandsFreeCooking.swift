import Foundation

/// Hands-free over a cooking session: reads the step, and takes "done", "skip" or "5 more minutes".
extension HandsFree {
    /// The step or the timer that wants an answer. Only a new one is read out.
    struct PrepMoment: Equatable {
        var step: String?, bell: Bool, timers: Bool
        /// When it rang, so one given 5 more minutes counts as new the next time.
        var rang: Date?
        init(_ s: PrepSession, now: Date = .now) {
            let t = s.ringing(now).first
            step = t?.id ?? s.current?.id; bell = t != nil; rang = t?.endsAt; timers = !s.running(now).isEmpty
        }
        static func == (a: Self, b: Self) -> Bool { a.step == b.step && a.bell == b.bell && a.rang == b.rang && (a.step != nil || a.timers == b.timers) }
    }

    static func line(_ s: PrepSession, _ m: PrepMoment) -> String {
        guard let step = s.steps.first(where: { $0.id == m.step }) else { return m.timers ? "Just the timers left. I'll tell you when they're up." : "That's every step. Everything goes in the fridge within two hours." }
        if m.bell { return (["Time's up", step.title] + (step.check.map { [aloud($0)] } ?? [])).map { $0 + "." }.joined(separator: " ") }
        var out = ([step.title] + step.lines).map(aloud)
        if let n = step.minutes { out.append("Say done and I'll time \(n) minutes") }
        return out.map { $0 + "." }.joined(separator: " ")
    }

    /// Amounts the way a person says them.
    static func aloud(_ s: String) -> String {
        var out = s
        for (a, b) in [("¼", "a quarter"), ("½", "a half"), ("¾", "three quarters"), ("⅓", "a third"), ("⅔", "two thirds")] {
            out = out.replacingOccurrences(of: "([0-9]) ?\(a)", with: "$1 and \(b)", options: .regularExpression).replacingOccurrences(of: "\(a) (cup|tsp|tbsp|lb|oz)\\b", with: "\(b) $1", options: .regularExpression).replacingOccurrences(of: a, with: b)
        }
        for (a, b) in [("tbsp", "tablespoons"), ("tsp", "teaspoons"), ("lb", "pounds"), ("oz", "ounces")] {
            out = out.replacingOccurrences(of: "\\b1 \(a)\\b", with: "1 \(b.dropLast())", options: .regularExpression).replacingOccurrences(of: "\\b\(a)\\b", with: b, options: .regularExpression)
        }
        return out.replacingOccurrences(of: "°F", with: " degrees").replacingOccurrences(of: "°C", with: " degrees")
    }
}
