import Foundation

/// Ordered JSON. Claude's conversation history has to be replayed exactly as it
/// was received (thinking blocks are bound to the bytes around them), so object
/// key order and number literals survive a round trip. Foundation's don't.
indirect enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([JSON])
    case object([Member])

    struct Member: Equatable, Sendable {
        var key: String
        var value: JSON
    }

    subscript(key: String) -> JSON? {
        get {
            guard case .object(let m) = self else { return nil }
            return m.first { $0.key == key }?.value
        }
        set {
            guard case .object(var m) = self else { return }
            if let i = m.firstIndex(where: { $0.key == key }) {
                if let newValue { m[i].value = newValue } else { m.remove(at: i) }
            } else if let newValue {
                m.append(.init(key: key, value: newValue))
            }
            self = .object(m)
        }
    }

    var string: String? { if case .string(let s) = self { s } else { nil } }
    var bool: Bool? { if case .bool(let b) = self { b } else { nil } }
    var double: Double? { if case .number(let n) = self { Double(n) } else { nil } }
    var int: Int? { double.flatMap { $0 == $0.rounded() && abs($0) < 1e15 ? Int($0) : nil } }
    var array: [JSON]? { if case .array(let a) = self { a } else { nil } }
    var members: [Member]? { if case .object(let m) = self { m } else { nil } }

    /// Builds an object, leaving out nil values.
    static func obj(_ pairs: KeyValuePairs<String, JSON?>) -> JSON {
        .object(pairs.compactMap { k, v in v.map { Member(key: k, value: $0) } })
    }
}

extension JSON: ExpressibleByStringLiteral, ExpressibleByStringInterpolation, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    init(stringLiteral value: String) { self = .string(value) }
    init(integerLiteral value: Int) { self = .number(String(value)) }
    init(floatLiteral value: Double) { self = .num(value) }
    init(booleanLiteral value: Bool) { self = .bool(value) }
    init(arrayLiteral elements: JSON...) { self = .array(elements) }
    init(dictionaryLiteral elements: (String, JSON)...) { self = .object(elements.map { Member(key: $0.0, value: $0.1) }) }

    static func num(_ d: Double) -> JSON {
        guard d.isFinite else { return .null }
        return .number(d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : String((d * 1000).rounded() / 1000))
    }
    static func num(_ i: Int) -> JSON { .number(String(i)) }
}

// MARK: - Writing

extension JSON {
    var text: String {
        var out = ""
        write(to: &out)
        return out
    }
    var data: Data { Data(text.utf8) }

    private func write(to out: inout String) {
        switch self {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += n
        case .string(let s): JSON.quote(s, to: &out)
        case .array(let a):
            out += "["
            for (i, v) in a.enumerated() {
                if i > 0 { out += "," }
                v.write(to: &out)
            }
            out += "]"
        case .object(let m):
            out += "{"
            for (i, v) in m.enumerated() {
                if i > 0 { out += "," }
                JSON.quote(v.key, to: &out)
                out += ":"
                v.value.write(to: &out)
            }
            out += "}"
        }
    }

    private static func quote(_ s: String, to out: inout String) {
        out += "\""
        // Base64 payloads are megabytes long: skip the per-character walk when nothing needs escaping.
        if s.utf8.contains(where: { $0 < 0x20 || $0 == 0x22 || $0 == 0x5C }) {
            for u in s.unicodeScalars {
                switch u {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\r": out += "\\r"
                case "\t": out += "\\t"
                default:
                    if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
                }
            }
        } else {
            out += s
        }
        out += "\""
    }
}

// MARK: - Strict parsing

extension JSON {
    struct ParseError: Error, LocalizedError {
        let offset: Int
        let reason: String
        var errorDescription: String? { "Invalid JSON at byte \(offset): \(reason)" }
    }

    init(parsing text: String) throws { try self.init(parsing: Data(text.utf8)) }

    init(parsing data: Data) throws {
        var p = Parser(bytes: [UInt8](data))
        p.skip()
        self = try p.value(depth: 0)
        p.skip()
        guard p.i == p.bytes.count else { throw p.fail("trailing characters") }
    }

    private struct Parser {
        let bytes: [UInt8]
        var i = 0

        func fail(_ r: String) -> ParseError { ParseError(offset: i, reason: r) }

        mutating func skip() {
            while i < bytes.count, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[i]) { i += 1 }
        }

        mutating func value(depth: Int) throws -> JSON {
            guard depth < 200 else { throw fail("nested too deeply") }
            guard i < bytes.count else { throw fail("unexpected end") }
            switch bytes[i] {
            case UInt8(ascii: "{"):
                i += 1
                var m: [Member] = []
                skip()
                if i < bytes.count, bytes[i] == UInt8(ascii: "}") { i += 1; return .object(m) }
                while true {
                    skip()
                    let k = try str()
                    skip()
                    try expect(":")
                    skip()
                    m.append(.init(key: k, value: try value(depth: depth + 1)))
                    skip()
                    guard i < bytes.count else { throw fail("unexpected end") }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    try expect("}")
                    return .object(m)
                }
            case UInt8(ascii: "["):
                i += 1
                var a: [JSON] = []
                skip()
                if i < bytes.count, bytes[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                while true {
                    skip()
                    a.append(try value(depth: depth + 1))
                    skip()
                    guard i < bytes.count else { throw fail("unexpected end") }
                    if bytes[i] == UInt8(ascii: ",") { i += 1; continue }
                    try expect("]")
                    return .array(a)
                }
            case UInt8(ascii: "\""): return .string(try str())
            case UInt8(ascii: "t"): try word("true"); return .bool(true)
            case UInt8(ascii: "f"): try word("false"); return .bool(false)
            case UInt8(ascii: "n"): try word("null"); return .null
            default:
                let start = i
                while i < bytes.count, "+-0123456789.eE".utf8.contains(bytes[i]) { i += 1 }
                let lit = String(decoding: bytes[start..<i], as: UTF8.self)
                let digits = lit.drop { $0 == "-" }
                guard let first = digits.first, first.isNumber, Double(lit) != nil,
                      first != "0" || digits.count == 1 || !digits.dropFirst().first!.isNumber else { throw fail("unexpected character") }
                return .number(lit)
            }
        }

        mutating func expect(_ c: Character) throws {
            guard i < bytes.count, bytes[i] == c.asciiValue else { throw fail("expected \(c)") }
            i += 1
        }

        mutating func word(_ w: String) throws {
            for b in w.utf8 {
                guard i < bytes.count, bytes[i] == b else { throw fail("expected \(w)") }
                i += 1
            }
        }

        mutating func str() throws -> String {
            try expect("\"")
            var out: [UInt8] = []
            while true {
                guard i < bytes.count else { throw fail("unterminated string") }
                let b = bytes[i]
                i += 1
                if b == 0x22 { break }
                guard b >= 0x20 else { throw fail("unescaped control character") }
                guard b == 0x5C else { out.append(b); continue }
                guard i < bytes.count else { throw fail("unterminated escape") }
                let e = bytes[i]
                i += 1
                switch e {
                case UInt8(ascii: "n"): out.append(0x0A)
                case UInt8(ascii: "t"): out.append(0x09)
                case UInt8(ascii: "r"): out.append(0x0D)
                case UInt8(ascii: "b"): out.append(0x08)
                case UInt8(ascii: "f"): out.append(0x0C)
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(e)
                case UInt8(ascii: "u"):
                    var code = try hex()
                    if (0xD800..<0xDC00).contains(code), i + 1 < bytes.count, bytes[i] == 0x5C, bytes[i + 1] == UInt8(ascii: "u") {
                        i += 2
                        let low = try hex()
                        code = 0x10000 + ((code - 0xD800) << 10) + ((low &- 0xDC00) & 0x3FF)
                    }
                    out.append(contentsOf: String(Character(Unicode.Scalar(code) ?? "\u{FFFD}")).utf8)
                default: throw fail("bad escape")
                }
            }
            return String(decoding: out, as: UTF8.self)
        }

        mutating func hex() throws -> UInt32 {
            guard i + 4 <= bytes.count, let v = UInt32(String(decoding: bytes[i..<i + 4], as: UTF8.self), radix: 16) else {
                throw fail("bad unicode escape")
            }
            i += 4
            return v
        }
    }
}

// MARK: - Codable bridges

extension JSON: Codable {
    /// Persisted as its own text so ordering is kept.
    init(from decoder: Decoder) throws { try self.init(parsing: decoder.singleValueContainer().decode(String.self)) }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(text)
    }

    func decode<T: Decodable>(_ type: T.Type) throws -> T { try JSON.decoder.decode(type, from: data) }

    static func encoding<T: Encodable>(_ value: T) -> JSON {
        guard let d = try? encoder.encode(value), let j = try? JSON(parsing: d) else { return .null }
        return j
    }

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let s = try dec.singleValueContainer().decode(String.self)
            if let date = Dates.parse(s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "Expected an ISO 8601 date, got \(s)"))
        }
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(Dates.iso(date))
        }
        return e
    }()
}

enum Dates {
    static func iso(_ d: Date) -> String { d.formatted(.iso8601.year().month().day().timeZone(separator: .colon).time(includingFractionalSeconds: true)) }

    /// A moment written for the coach: 24 hours, like the times it answers with, whatever the phone's own way. An American phone once had 20:27 come out as 08:27.
    static func forCoach(_ d: Date, _ day: Date.FormatStyle) -> String { d.formatted(day.hour().minute().locale(Locale(identifier: "en_GB"))) }

    /// Accepts full ISO 8601, or a local "2026-01-31T07:30" the coach might write.
    static func parse(_ s: String) -> Date? {
        if let d = try? Date(s, strategy: .iso8601.year().month().day().timeZone(separator: .colon).time(includingFractionalSeconds: true)) { return d }
        if let d = try? Date(s, strategy: .iso8601) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd'T'HH:mmXXXXX", "yyyy-MM-dd"] {
            f.dateFormat = format
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
