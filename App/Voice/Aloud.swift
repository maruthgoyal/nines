import Foundation

/// Writes a line the way it's said, because the coach's voice trips over digits and short forms: "8-10 reps at 62.5 lb" is
/// "eight to ten reps at sixty-two point five pounds". `Spoken` goes the other way.
enum Aloud {
    static func words(_ line: String) -> String {
        var s = line.precomposedStringWithCanonicalMapping
        for (a, b) in [("’", "'"), ("‘", "'"), ("“", ""), ("”", ""), ("\"", ""), ("…", "."), ("−", "-"), ("×", "x"), ("½", " 1/2"), ("¼", " 1/4"), ("¾", " 3/4"), ("⅓", " 1/3"), ("⅔", " 2/3"), ("°F", " degrees"), ("°C", " degrees"), ("°", " degrees"), ("&", " and "), ("%", " percent"), ("~", "about ")] { s = s.replacingOccurrences(of: a, with: b) }
        for (word, said) in names { s = swap(s, "\\b\(word)\\b", ignoresCase: true) { _ in said } }
        s = swap(s, #"\b(RPE|RIR|RDL|TRX|GHD)(s?)(?:\b|(?=[0-9]))"#) { $0[1].map(String.init).joined(separator: " ") + ($0[2].isEmpty ? "" : "'s") }
        s = swap(s, #"(?<=[A-Z])(?=[0-9])"#) { _ in " " }
        // 1,200
        s = swap(s, #"(?<=[0-9]),(?=[0-9]{3}\b)"#) { _ in "" }
        // 6:30, 6:00 PM
        s = swap(s, #"\b([0-9]{1,2}):([0-9]{2})(?: ?([AaPp])\.?[Mm]\b\.?)?"#) { m in
            let half = m[3].isEmpty ? "" : " \(m[3].uppercased()) M", hour = whole(m[1])
            return m[2] == "00" ? hour + (half.isEmpty ? " o'clock" : half) : "\(hour) \(m[2].hasPrefix("0") ? "oh " : "")\(whole(m[2]))\(half)"
        }
        s = swap(s, #"(?<=[0-9]) ?([AaPp])\.?[Mm]\b"#) { " \($0[1].uppercased()) M" }
        // 1 1/2, 3/4
        s = swap(s, #"(?:\b([0-9]+) +)?\b([123])/([234])\b(?!/)"#) { m in
            guard let part = parts["\(m[2])/\(m[3])"] else { return m[0] }
            return m[1].isEmpty ? part : "\(m[1]) and \(part)"
        }
        // 8-10, 3x10
        s = swap(s, #"(?<=[0-9]) ?[-–—] ?(?=\.?[0-9])"#) { _ in " to " }
        s = swap(s, #"(?<=[0-9]) ?x ?(?=[0-9])"#) { _ in " by " }
        s = swap(s, #"(?<=[0-9])x\b"#) { _ in " times" }
        s = swap(s, "(?<=[0-9])/(?=[0-9])") { _ in " out of " }
        // One pound, two pounds
        s = swap(s, #"(?<![0-9.])([0-9]*\.?[0-9]+) ?(\#(units.keys.sorted { $0.count > $1.count }.joined(separator: "|")))\b\.?(?=( +[A-Z])?)"#) { m in
            let unit = units[m[2]]!, end = m[0].hasSuffix(".") && (m[3].isEmpty == false) ? "." : ""
            return "\(m[1]) \(m[1] == "1" ? unit.one : unit.many)\(end)"
        }
        // Half a pound was "a half lb" by now.
        s = swap(s, #"\b(lbs?|kgs?|oz|tsp|tbsp|mins?)\b\.?"#) { units[$0[1]]!.many }
        s = swap(s, #"\b([0-9]+)(st|nd|rd|th)\b"#) { m in Int(m[1]).flatMap { $0 < order.count ? order[$0] : nil } ?? m[1] }
        s = swap(s, #"([0-9]*)\.([0-9]+)"#) { m in "\(m[1].isEmpty ? "zero" : whole(m[1])) point \(m[2].map { whole(String($0)) }.joined(separator: " "))" }
        s = swap(s, "[0-9]+") { whole($0[0]) }
        // Nothing here is read out, but some of it is a pause.
        s = swap(s, #" *[;:()\[\]–—]+ *"#) { _ in ", " }
        s = s.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US")).replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "+", with: " plus ")
        s = swap(s, #"(, *)+(?=[.,!?]|$)"#) { _ in "" }
        s = swap(s, #" +(?=[.,!?])"#) { _ in "" }
        s = swap(s, #"\s+"#) { _ in " " }.trimmingCharacters(in: .whitespaces)
        if let end = s.last, !".!?".contains(end) { s += "." }
        return s
    }

    /// Names it gets wrong as they're written.
    private static let names = [("Pallof", "Pal-off"), ("gochujang", "go-choo-jahng"), ("EZ", "easy"), ("kcal", "calories")]
    private static let parts = ["1/2": "a half", "1/3": "a third", "2/3": "two thirds", "1/4": "a quarter", "3/4": "three quarters"]
    private static let units: [String: (one: String, many: String)] = [
        "lb": ("pound", "pounds"), "lbs": ("pound", "pounds"), "kg": ("kilo", "kilos"), "kgs": ("kilo", "kilos"), "g": ("gram", "grams"), "oz": ("ounce", "ounces"),
        "ml": ("milliliter", "milliliters"), "cm": ("centimeter", "centimeters"), "m": ("meter", "meters"), "km": ("kilometer", "kilometers"), "mi": ("mile", "miles"),
        "s": ("second", "seconds"), "sec": ("second", "seconds"), "min": ("minute", "minutes"), "mins": ("minute", "minutes"), "hr": ("hour", "hours"), "hrs": ("hour", "hours"),
        "tsp": ("teaspoon", "teaspoons"), "tbsp": ("tablespoon", "tablespoons"),
    ]
    private static let order = ["zeroth", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth"]

    /// 155 is "one fifty-five", as people say it over a bar.
    private static func whole(_ digits: String) -> String {
        guard let n = Int(digits) else { return digits.map { whole(String($0)) }.joined(separator: " ") }
        if (101...999).contains(n), n % 100 != 0 { return "\(spell(n / 100)) \(n % 100 < 10 ? "oh " : "")\(spell(n % 100))" }
        return spell(n)
    }
    private static func spell(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .spellOut; f.locale = Locale(identifier: "en_US")
        return f.string(from: n as NSNumber) ?? "\(n)"
    }

    /// Changes each match. The first text is all of it and the others are its groups, empty where there's none.
    private static func swap(_ s: String, _ pattern: String, ignoresCase: Bool = false, _ change: ([String]) -> String) -> String {
        let re = try! NSRegularExpression(pattern: pattern, options: ignoresCase ? .caseInsensitive : []), all = s as NSString
        var out = "", at = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: all.length)) {
            out += all.substring(with: NSRange(location: at, length: m.range.location - at))
            out += change((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : all.substring(with: m.range(at: $0)) })
            at = m.range.location + m.range.length
        }
        return out + all.substring(from: at)
    }
}
