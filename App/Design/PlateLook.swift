import SwiftUI

/// A weight plate's colour and size, set by its weight and unit. The one place either is decided.
/// Its own small set, the same in light and dark: never a cloth, and used for nothing else.
struct PlateLook: Equatable {
    enum Paint { case red, blue, yellow, green, white, gray }

    let paint: Paint, width: CGFloat, height: CGFloat

    private static let known: [String: [(weight: Double, look: PlateLook)]] = [
        "lb": [(55, .init(paint: .red, width: 50, height: 88)), (45, .init(paint: .blue, width: 50, height: 88)), (35, .init(paint: .yellow, width: 48, height: 78)), (25, .init(paint: .green, width: 46, height: 66)),
               (10, .init(paint: .white, width: 44, height: 52)), (5, .init(paint: .red, width: 40, height: 42)), (2.5, .init(paint: .gray, width: 40, height: 36))],
        "kg": [(25, .init(paint: .red, width: 50, height: 88)), (20, .init(paint: .blue, width: 50, height: 88)), (15, .init(paint: .yellow, width: 48, height: 78)), (10, .init(paint: .green, width: 44, height: 52)),
               (5, .init(paint: .white, width: 40, height: 42)), (2.5, .init(paint: .red, width: 40, height: 36)), (1.25, .init(paint: .gray, width: 40, height: 36))],
    ]

    /// Every size worth listing for a unit, heaviest first.
    static func sizes(_ unit: String) -> [Double] { (known[unit] ?? known["kg"]!).map(\.weight) }

    static func of(_ weight: Double, _ unit: String) -> PlateLook {
        let all = known[unit] ?? known["kg"]!
        if let exact = all.first(where: { $0.weight == weight }) { return exact.look }
        // Any other plate is gray, the size of the nearest lighter one.
        let near = (all.first { $0.weight < weight } ?? all.last!).look
        return PlateLook(paint: .gray, width: near.width, height: near.height)
    }

    var fill: Color {
        switch paint {
        case .red: Hue(0xD12A2F, 0xD12A2F).color
        case .blue: Hue(0x2F62D0, 0x2F62D0).color
        case .yellow: Hue(0xF6C71E, 0xF6C71E).color
        case .green: Hue(0x43AE66, 0x43AE66).color
        case .white: Self.edge
        case .gray: Hue(0xA79AA2, 0xA79AA2).color
        }
    }
    private var isDeep: Bool { paint == .red || paint == .blue }
    var number: Color { isDeep ? .white : Self.dark }
    var stitch: Color { isDeep ? .white.opacity(0.6) : Self.dark.opacity(0.42) }

    static let edge = Hue(0xF7F1F4, 0xF7F1F4).color, dark = Hue(0x1D1519, 0x1D1519).color
}
