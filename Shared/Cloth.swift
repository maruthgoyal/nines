import Foundation

/// Which promise or which exercise something is. Never whether it went well.
enum Cloth: String, Codable, CaseIterable, Identifiable, Sendable {
    // Also the order ties are settled in when the app picks one.
    case teal, crimson, plum, navy, sky, pink, mustard, lilac

    var id: String { rawValue }

    /// Main exercises in a workout, in order. Warm-ups are crimson and cool-downs plum.
    static let exercises: [Cloth] = [.teal, .mustard, .sky, .pink, .navy, .lilac]

    /// The one used least, so blocks stay as varied as they can.
    static func leastUsed(in used: [Cloth]) -> Cloth {
        allCases.enumerated().min { a, b in
            let (m, n) = (used.count { $0 == a.element }, used.count { $0 == b.element })
            return m == n ? a.offset < b.offset : m < n
        }!.element
    }
}
