import Foundation

/// Small builder for JSON Schema, in a fixed order so the cached prompt prefix never shifts.
enum S {
    static func string(_ d: String? = nil, oneOf: [String]? = nil, limit: Int? = nil) -> JSON {
        .obj(["type": "string", "description": d.map(JSON.string), "enum": oneOf.map { .array($0.map(JSON.string)) }, "maxLength": limit.map { .num($0) }])
    }
    static func number(_ d: String? = nil, min: Double? = nil, max: Double? = nil) -> JSON {
        .obj(["type": "number", "description": d.map(JSON.string), "minimum": min.map { .num($0) }, "maximum": max.map { .num($0) }])
    }
    static func integer(_ d: String? = nil, min: Int? = nil, max: Int? = nil) -> JSON {
        .obj(["type": "integer", "description": d.map(JSON.string), "minimum": min.map { .num($0) }, "maximum": max.map { .num($0) }])
    }
    static func bool(_ d: String? = nil) -> JSON { .obj(["type": "boolean", "description": d.map(JSON.string)]) }
    static func array(_ items: JSON, _ d: String? = nil, min: Int? = nil, max: Int? = nil) -> JSON {
        .obj(["type": "array", "description": d.map(JSON.string), "items": items, "minItems": min.map { .num($0) }, "maxItems": max.map { .num($0) }])
    }
    static func object(_ properties: KeyValuePairs<String, JSON>, required: [String] = [], _ d: String? = nil) -> JSON {
        .obj(["type": "object", "description": d.map(JSON.string),
              "properties": .object(properties.map { .init(key: $0, value: $1) }),
              "required": .array(required.map(JSON.string)), "additionalProperties": false])
    }
    static func map(_ d: String) -> JSON { ["type": "object", "description": .string(d), "additionalProperties": ["type": "number"]] }

    /// Text that's too long for its place on screen, and lists with too many rows. Every one of them, so they can be fixed in one go.
    static func tooLong(_ value: JSON, against schema: JSON, at path: String = "input", unless isOld: (String) -> Bool) -> [String] {
        if let s = value.string, let max = schema["maxLength"]?.int {
            return s.count > max && !isOld(s) ? ["\(path) is \(s.count) characters, and there's room for \(max)"] : []
        }
        if let a = value.array {
            var out = a.enumerated().flatMap { tooLong($1, against: schema["items"] ?? [:], at: "\(path)[\($0)]", unless: isOld) }
            if let max = schema["maxItems"]?.int, a.count > max { out.append("\(path) has \(a.count) items, and there's room for \(max)") }
            return out
        }
        let props = schema["properties"]?.members ?? []
        return (value.members ?? []).flatMap { m in props.first { $0.key == m.key }.map { tooLong(m.value, against: $0.value, at: "\(path).\(m.key)", unless: isOld) } ?? [] }
    }

    /// Tool input streams in unvalidated, so everything is checked here before anything runs.
    static func problems(_ value: JSON, against schema: JSON, at path: String = "input") -> [String] {
        switch schema["type"]?.string {
        case "object":
            guard let members = value.members else { return ["\(path) must be an object"] }
            let props = schema["properties"]?.members ?? []
            var out = (schema["required"]?.array ?? []).compactMap { r -> String? in
                guard let k = r.string else { return nil }
                return value[k] == nil || value[k] == .null ? "\(path).\(k) is required" : nil
            }
            for m in members {
                if let p = props.first(where: { $0.key == m.key }) {
                    if m.value != .null { out += problems(m.value, against: p.value, at: "\(path).\(m.key)") }
                } else if let extra = schema["additionalProperties"] {
                    if extra == false { out.append("\(path).\(m.key) isn't a known field") }
                    else if extra.members != nil { out += problems(m.value, against: extra, at: "\(path).\(m.key)") }
                }
            }
            return out
        case "array":
            guard let a = value.array else { return ["\(path) must be a list"] }
            var out = a.enumerated().flatMap { problems($1, against: schema["items"] ?? [:], at: "\(path)[\($0)]") }
            if let min = schema["minItems"]?.int, a.count < min { out.append("\(path) needs at least \(min) item\(min == 1 ? "" : "s")") }
            return out
        case "string":
            guard let s = value.string else { return ["\(path) must be text"] }
            if let options = schema["enum"]?.array, !options.contains(.string(s)) {
                return ["\(path) must be one of: \(options.compactMap(\.string).joined(separator: ", "))"]
            }
            return []
        case "number", "integer":
            guard let d = value.double, d.isFinite else { return ["\(path) must be a number"] }
            if schema["type"] == "integer", value.int == nil { return ["\(path) must be a whole number"] }
            if let m = schema["minimum"]?.double, d < m { return ["\(path) must be at least \(Fmt.number(m))"] }
            if let m = schema["maximum"]?.double, d > m { return ["\(path) must be at most \(Fmt.number(m))"] }
            return []
        case "boolean": return value.bool == nil ? ["\(path) must be true or false"] : []
        default: return []
        }
    }
}
