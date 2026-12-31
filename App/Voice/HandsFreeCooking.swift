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
        guard let step = s.steps.first(where: { $0.id == m.step }) else { return m.timers ? "Just the timers left now. I'll tell you when they're up." : "That's every step done. Get everything in the fridge within 2 hours." }
        if m.bell { return "Time's up: \(step.title).\(step.check.map { " \(aloud($0))." } ?? "")" }
        // Amounts run on, "Season the chicken: 2 pounds of thighs, 2 teaspoons of olive oil", and anything else is its own sentence.
        var out = aloud(step.title), listing = false
        for line in step.lines.map(aloud) where !line.isEmpty {
            let amount = line.first!.isNumber || line.first!.isLowercase, until = line.hasPrefix("Until ")
            out += (amount ? (listing ? ", " : ": ") : until ? ", " : ". ") + (until ? "until" + line.dropFirst(5) : line)
            listing = amount
        }
        return out + "." + (step.minutes.map { " Say done, and I'll time \($0 == 1 ? "1 minute" : "\($0) minutes")." } ?? "")
    }

    /// Amounts the way a person says them: "2½ cups water" is "2 and a half cups of water".
    static func aloud(_ s: String) -> String {
        func swap(_ s: String, _ a: String, _ b: String) -> String { s.replacingOccurrences(of: a, with: b, options: .regularExpression) }
        var out = s
        for (a, b) in [("¼", "a quarter"), ("½", "a half"), ("¾", "three quarters"), ("⅓", "a third"), ("⅔", "two thirds")] {
            out = swap(out, "([0-9]) ?\(a)", "$1 and \(b)")
            out = swap(out, "\(a) (cup|tsp|tbsp|lb)\\b", a == "½" ? "half a $1" : "\(b) of a $1")
            out = swap(out, "\(a) oz\\b", a == "½" ? "half an oz" : "\(b) of an oz")
            out = out.replacingOccurrences(of: a, with: b)
        }
        for (a, b) in [("tbsp", "tablespoons"), ("tsp", "teaspoons"), ("lb", "pounds"), ("oz", "ounces")] { out = swap(swap(out, "\\b(1|an?) \(a)\\b", "$1 \(b.dropLast())"), "\\b\(a)\\b", b) }
        out = swap(out, "\\b((?:[0-9]+|half|thirds?|quarters?|an?) (?:cup|tablespoon|teaspoon|pound|ounce)s?) (?!(?:of|or|and|each|per|in|on|for|to|at|with|into|from|more|total|cans?|jars?|bags?|packs?|tins?)\\b)(?=[A-Za-z])", "$1 of ")
        return out.replacingOccurrences(of: "°F", with: " degrees").replacingOccurrences(of: "°C", with: " degrees")
    }
}
