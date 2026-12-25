import Foundation

/// What someone said in the middle of a workout, worked out here on the phone. Anything it isn't sure of
/// it asks about, and anything it doesn't know it leaves alone: talk in a gym isn't meant for the app.
enum Spoken: Equatable {
    /// Reps and weight only when they said them. Plain "done" logs what's on screen.
    case done(reps: Int?, weight: Double?)
    case missed
    case start
    case skipRest
    case moreRest
    case undo
    case again
    /// Past a step of cooking without doing it.
    case skipStep
    case stop
    /// Two numbers that sound alike, and either could be right.
    case unsure(Int, Int, weight: Double?)

    enum Moment: Equatable {
        /// What the screen shows. `counted` is false for a set that isn't measured in reps, such as a distance.
        case set(reps: Int?, weight: Double?, counted: Bool = true)
        case hold
        case holding
        case rest
        /// Cooking: a step on screen, or a timer that has gone off.
        case step
        case ringing
        /// After "Was that 8 or 18?"
        case choosing(Int, Int)
    }

    static func read(_ heard: String, at moment: Moment) -> Spoken? {
        let words = Self.words(heard)
        guard !words.isEmpty else { return nil }
        let set = Set(words)
        // A long sentence is somebody talking, not a command.
        guard words.count <= 9 else { return nil }
        // "I'm not done", "don't stop"
        let no = !set.isDisjoint(with: ["not", "don't", "dont", "isn't", "wasn't", "never", "almost", "nearly", "until", "when", "after"])
        guard !no else { return nil }

        if words == ["stop"] || has(words, ["stop", "listening"]) || has(words, ["stop", "talking"]) || has(words, ["voice", "off"]) { return .stop }
        if set.contains("undo") || has(words, ["that's", "wrong"]) || has(words, ["take", "that", "back"]) { return .undo }
        if set.contains("repeat") || has(words, ["say", "that", "again"]) || has(words, ["say", "it", "again"]) || words == ["what"] || has(words, ["what's", "next"]) { return .again }

        switch moment {
        case .choosing(let a, let b):
            let n = numbers(words).compactMap(whole)
            if n.contains(a) != n.contains(b) { return .done(reps: n.contains(a) ? a : b, weight: nil) }
            if set.contains("first") { return .done(reps: a, weight: nil) }
            if set.contains("second") || set.contains("last") { return .done(reps: b, weight: nil) }
            return set.contains("missed") ? .missed : nil
        case .rest:
            if set.contains("skip") || words == ["ready"] || has(words, ["i'm", "ready"]) || words == ["next"] || words == ["go"] || has(words, ["let's", "go"]) { return .skipRest }
            if set.contains("more"), !set.isDisjoint(with: ["time", "rest", "seconds"]) { return .moreRest }
            if set.contains("add"), numbers(words) == [30] { return .moreRest }
            return nil
        case .step:
            if set.contains("skip") { return .skipStep }
            return isDone(words) || words == ["next"] || words == ["next", "step"] ? .done(reps: nil, weight: nil) : nil
        case .ringing:
            if set.contains("more"), words == ["more"] || !set.isDisjoint(with: ["time", "minutes", "five", "5"]) { return .moreRest }
            return isDone(words) || has(words, ["it's", "ready"]) || has(words, ["it's", "out"]) || words == ["ready"] ? .done(reps: nil, weight: nil) : nil
        case .hold:
            if set.contains("missed") { return .missed }
            return !set.isDisjoint(with: ["start", "go", "begin", "ready"]) ? .start : nil
        case .holding:
            return isDone(words) ? .done(reps: nil, weight: nil) : nil
        case .set(let shown, let weight, let counted):
            return finished(words, shown: shown, weight: weight, counted: counted)
        }
    }

    private static func isDone(_ w: [String]) -> Bool { !Set(w).isDisjoint(with: ["done", "finished"]) || has(w, ["got", "it"]) || has(w, ["got", "them", "all"]) }

    private static func finished(_ words: [String], shown: Int?, weight: Double?, counted: Bool) -> Spoken? {
        let all = numbers(words), missed = words.contains("missed") || words.contains("failed")
        // "Missed the last two" is a number too many to guess at.
        if missed { return numbers(words.filter { $0 != "one" }).isEmpty ? .missed : nil }
        // "One more", "two more"
        if words.contains("more") { return nil }
        guard counted || weight != nil, !all.isEmpty else { return isDone(words) ? .done(reps: nil, weight: nil) : nil }

        // "8 at 155", "8 reps with 60", "155 for 8"
        var reps: Double?, load: Double?
        if all.count == 1 {
            let i = place(of: all[0], in: words)
            let before = i > 0 ? words[i - 1] : "", rest = words[i...]
            if ["at", "with"].contains(before) || !Set(rest).isDisjoint(with: ["pounds", "pound", "lb", "lbs", "kilos", "kilo", "kg", "kilograms"]) { load = all[0] } else { reps = all[0] }
        } else if all.count == 2 {
            if words.contains("for") { load = all[0]; reps = all[1] } else if !Set(words).isDisjoint(with: ["at", "with", "reps", "rep"]) { reps = all[0]; load = all[1] } else { return nil }
        } else { return nil }
        // A bare number is only an answer on its own: "8", "just 8", "got 8".
        if all.count == 1, load == nil, !words.contains("reps"), !words.contains("rep"), !isDone(words), words.count > 2 { return nil }
        if load != nil, weight == nil { return nil }
        // A weight on its own doesn't say the set is over.
        if reps == nil, !isDone(words) { return nil }
        guard let r = reps else { return .done(reps: nil, weight: load) }
        guard counted, let n = whole(r), n <= 200 else { return nil }
        // Nothing to compare with when they do as many as they can. Undo is right there.
        guard let shown else { return .done(reps: n, weight: load) }
        if let other = alike(n).min(by: { abs($0 - shown) < abs($1 - shown) }), abs(other - shown) < abs(n - shown) { return .unsure(min(n, other), max(n, other), weight: load) }
        if far(n, from: shown) { return .unsure(min(n, shown), max(n, shown), weight: load) }
        return .done(reps: n, weight: load)
    }

    /// More than half again as many, or under half.
    private static func far(_ n: Int, from shown: Int) -> Bool { Double(n) > Double(shown) * 1.5 + 1 || Double(n) < Double(shown) * 0.5 - 1 }
    private static func whole(_ d: Double) -> Int? { d >= 0 && d < 1000 && d.rounded() == d ? Int(d) : nil }

    /// Eight, eighteen and eighty.
    static func alike(_ n: Int) -> [Int] {
        for u in 3...9 where [u, u + 10, u * 10].contains(n) { return [u, u + 10, u * 10].filter { $0 != n && !(u < 6 && $0 == u) && !(u < 6 && n == u) } }
        return []
    }

    // MARK: Words and numbers

    private static func words(_ s: String) -> [String] {
        let plain = s.lowercased().replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "-", with: " ")
        let split = plain.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == ".") }.map { $0.trimmingCharacters(in: .init(charactersIn: ".'")) }
        return split.filter { !$0.isEmpty && !["um", "uh", "ok", "okay", "hey", "coach", "please", "so", "just"].contains($0) }
    }
    private static func has(_ words: [String], _ run: [String]) -> Bool { words.count >= run.count && (0...(words.count - run.count)).contains { Array(words[$0..<($0 + run.count)]) == run } }

    private static let small = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19]
    private static let tens = ["twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90]

    /// Digits or words, with where each one starts. "One fifty five" is 155 and "sixty two and a half" is 62.5.
    private static func found(_ w: [String]) -> [(at: Int, value: Double)] {
        var out: [(Int, Double)] = [], i = 0
        while i < w.count {
            let start = i
            var v: Double?
            if let d = Double(w[i]) { v = d; i += 1 }
            else if let t = tens[w[i]] { (v, i) = under100(w, i, t) }
            else if let s = small[w[i]] {
                i += 1; v = Double(s)
                if s > 0, i < w.count, w[i] == "hundred" {
                    v = Double(s * 100); i += 1
                    if i + 1 < w.count, w[i] == "and", w[i + 1] != "a" { i += 1 }
                    if i < w.count, let t = tens[w[i]] { let r = under100(w, i, t); v! += r.0; i = r.1 } else if i < w.count, let u = small[w[i]] { v! += Double(u); i += 1 }
                } else if (1...9).contains(s), i < w.count, let t = tens[w[i]] { let r = under100(w, i, t); v = Double(s * 100) + r.0; i = r.1 }
            }
            if let n = v {
                if i + 2 < w.count, w[i] == "and", w[i + 1] == "a", w[i + 2] == "half" { v = n + 0.5; i += 3 }
                else if i + 1 < w.count, w[i] == "point", let u = small[w[i + 1]], u < 10 { v = n + Double(u) / 10; i += 2 }
                out.append((start, v!))
            } else { i += 1 }
        }
        return out
    }
    private static func under100(_ w: [String], _ i: Int, _ t: Int) -> (Double, Int) {
        if i + 1 < w.count, let u = small[w[i + 1]], (1...9).contains(u) { return (Double(t + u), i + 2) }
        return (Double(t), i + 1)
    }
    private static func numbers(_ w: [String]) -> [Double] { found(w).map(\.value) }
    private static func place(of v: Double, in w: [String]) -> Int { found(w).first { $0.value == v }?.at ?? 0 }
}
