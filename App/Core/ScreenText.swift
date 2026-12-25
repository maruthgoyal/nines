import Foundation

/// How long the coach's text on a screen may be, in characters. Screens show labels and numbers; explaining happens in chat.
/// Never for what the person typed: that's kept and shown in full.
enum Limit {
    static let name = 28, exercise = 40, line = 60, summary = 80, value = 16, step = 120, heading = 40, folded = 240
    /// Beside a set's number, on a version's button, on an answer, and at each end of a scale.
    static let target = 24, version = 16, answer = 24, end = 16
}

extension String {
    /// The whole text if it fits, else its first sentence if that does. Never cut in the middle of a thought.
    func glance(_ limit: Int) -> String? {
        let all = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !all.isEmpty else { return nil }
        if all.count <= limit, !all.contains(where: \.isNewline) { return all }
        return firstSentence.flatMap { $0.count <= limit ? $0 : nil }
    }

    var firstSentence: String? {
        var out: String?
        enumerateSubstrings(in: startIndex..., options: .bySentences) { s, _, _, stop in
            let s = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !s.isEmpty { out = s; stop = true }
        }
        return out
    }

    /// 165 is the one temperature in it, so it can stand there by itself.
    var isOnly165: Bool { Set(split { !$0.isNumber }.filter { $0.count > 2 }) == ["165"] }

    /// A title has no full stop, also when an old note ends in one. Three of them mean something else.
    var asTitle: String { hasSuffix(".") && !hasSuffix("..") ? String(dropLast()) : self }

    /// Numbers stay on the same line as their unit: "51 g", "2 h 46". Only for showing, never for saving or reading back.
    var tied: String { replacing(/([0-9½¼¾⅓⅔⅛]) (?=(?:g|kg|mg|mcg|lb|oz|ml|l|km|mi|m|yd|cm|ft|h|min|s|kcal|cal|cups?|tbsp|tsp|cans?|hours?|days?|sets?|steps?|promises?|bpm)\b)/) { "\($0.1)\u{A0}" }.replacing(/([0-9]\u{A0}h) (?=[0-5]?[0-9]\b)/) { "\($0.1)\u{A0}" }.replacing(/([0-9])[ \u{A0}]%/) { "\($0.1)%" } }

    /// A letter at the end never stands alone on a line. Only for showing.
    var paired: String { replacing(/\ (\p{L})$/) { "\u{A0}\($0.1)" } }

    /// For a name, which has to say something: its first sentence or part of one, or as many whole words as fit.
    func label(_ limit: Int = Limit.exercise) -> String { name(limit).asTitle }

    private func name(_ limit: Int) -> String {
        if let s = glance(limit) { return s }
        let all = trimmingCharacters(in: .whitespacesAndNewlines), end: Set<Character> = [",", ";", ":", "(", "\n", "–", "—"]
        let part = all.prefix { !end.contains($0) }.trimmingCharacters(in: .whitespaces)
        if !part.isEmpty, part.count <= limit { return part }
        var out = ""
        for w in all.split(whereSeparator: \.isWhitespace) {
            guard out.count + w.count + 1 <= limit else { break }
            out += (out.isEmpty ? "" : " ") + w
        }
        return out.isEmpty ? String(all.prefix(limit)) : out
    }
}

/// Something to keep in mind about food: a few words that always show, and the rest folded.
/// Saved as one text, heading and then a new line, so plans from before headings still open, and so do new plans in older versions of the app.
struct Guideline: Equatable {
    var heading: String?
    var text: String?

    init(_ saved: String) {
        let all = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cut = all.firstIndex(where: \.isNewline), all[..<cut].count <= Limit.heading {
            heading = String(all[..<cut]).trimmingCharacters(in: .whitespaces).asTitle
            text = String(all[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if all.count <= Limit.heading { heading = all.asTitle }
        else if let s = all.firstSentence, s.count <= Limit.heading {
            heading = s.asTitle
            text = String(all.dropFirst(s.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        } else { text = all }
        if text?.isEmpty == true { text = nil }
    }

    static func saved(heading: String, text: String?) -> String {
        let h = heading.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return h }
        return "\(h)\n\(t)"
    }
}

extension NutritionPlan {
    /// What a promise tracks first, then protein, then energy.
    func ordered(tracked: [String]) -> [Target] {
        func rank(_ t: Target) -> Int { tracked.contains(t.key) ? 0 : t.key == "protein_g" ? 1 : t.key == "kcal" ? 2 : 3 }
        return targets.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
    /// There's room for four on the card.
    func glance(tracked: [String]) -> [Target] { Array(ordered(tracked: tracked).prefix(4)) }
    var isBlank: Bool { summary.glance(.max) == nil && targets.isEmpty && guidelines.isEmpty && meals.isEmpty }
}

extension NutritionPlan.Target {
    var amount: String {
        // A unit that's really a sentence has no place beside a number.
        let u = unit.count > Limit.value ? "" : unit == "%" ? "%" : " \(unit)"
        return switch (min, max) {
        case (let a?, let b?): "\(Fmt.number(a))–\(Fmt.number(b))\(u)"
        case (let a?, nil): "\(Fmt.number(a))\(u) or more"
        case (nil, let b?): "up to \(Fmt.number(b))\(u)"
        default: "–"
        }
    }
}
