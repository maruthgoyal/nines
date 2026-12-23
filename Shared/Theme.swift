import SwiftUI

// The whole look lives here and in FigureLook.swift: colour, type, spacing, corners,
// materials, motion and haptics, for the app and the Live Activity. Screens only name
// roles ("accent", "card", "quick"), so a new design changes these values, not the screens.
//
// Two values have to be repeated outside Swift: AccentColor (app and widget catalogs)
// and LaunchBackground, which iOS reads before any code runs.

enum Brand {
    /// Comes from APP_DISPLAY_NAME in Config/App.xcconfig.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Coach"
}

// MARK: - Colour

extension Color {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func ui(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }

    /// Means "kept" or "do this next", nothing else.
    static let accent = dynamic(0xF0440A, 0xFF5C22)
    static let onAccent = Color.white
    /// Behind everything, then cards, then things on cards.
    static let canvas = dynamic(0xF5F5F6, 0x000000)
    static let surface = dynamic(0xFFFFFF, 0x151517)
    static let raised = dynamic(0xEDEDEF, 0x232326)
    static let hairline = dynamic(0xE3E3E6, 0x2A2A2E)
    static let ink = Color(uiColor: .label)
    static let inkSoft = Color(uiColor: .secondaryLabel)
    static let inkFaint = Color(uiColor: .tertiaryLabel)

    /// Nothing logged yet, or the unfilled part of something.
    static let inkGhost = Color(uiColor: .secondaryLabel).opacity(0.45)
    static let accentSoft = accent.opacity(0.22)
    /// Marks drawn over a photo or video.
    static let onPhoto = Color.white.opacity(0.9)
    static let photoScrim = Color.black.opacity(0.6)

    /// The Lock Screen card is always dark.
    static let live = Color.black.opacity(0.85)
    static let liveInk = Color.white
    static let liveInkSoft = Color.white.opacity(0.6)
    static let liveRaised = Color.white.opacity(0.18)
}

extension ShapeStyle where Self == Color {
    static var accent: Color { Color.accent }
    static var onAccent: Color { Color.onAccent }
    static var ink: Color { Color.ink }
    static var inkSoft: Color { Color.inkSoft }
    static var inkFaint: Color { Color.inkFaint }
    static var inkGhost: Color { Color.inkGhost }
    static var liveInk: Color { Color.liveInk }
    static var liveInkSoft: Color { Color.liveInkSoft }
}

// MARK: - Type. Everything scales with Dynamic Type.

extension Font {
    static func ui(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        weight.map { .system(style, weight: $0) } ?? .system(style)
    }
    /// Titles and big numbers.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font { .system(style, weight: weight).width(.expanded) }
    static func display(size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight).width(.expanded) }
    static func icon(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static let code = Font.system(.body, design: .monospaced)
}

// MARK: - Space and corners

enum Space {
    static let hair: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

enum Corner: CGFloat {
    case small = 12, bubble = 20, field = 22, card = 24, hero = 28
}

extension Shape where Self == RoundedRectangle {
    static func corner(_ c: Corner) -> RoundedRectangle { RoundedRectangle(cornerRadius: c.rawValue, style: .continuous) }
}

enum Stroke {
    static let fine: CGFloat = 1, line: CGFloat = 2, ring: CGFloat = 5, dial: CGFloat = 9
}

// MARK: - Materials

extension View {
    /// Controls that float over content.
    func floating(_ shape: some Shape, interactive: Bool = true) -> some View { glassEffect(interactive ? .regular.interactive() : .regular, in: shape) }
}

extension ShapeStyle where Self == Material {
    /// Behind buttons pinned to an edge or laid over a photo.
    static var overlay: Material { .bar }
}

// MARK: - Motion

extension Animation {
    /// Presses and small state changes.
    static let quick = Animation.snappy(duration: 0.2)
    /// Things moving or swapping within a screen.
    static let standard = Animation.smooth(duration: 0.35)
    /// Whole screens arriving.
    static let reveal = Animation.smooth(duration: 0.5)
    static let celebrate = Animation.bouncy(duration: 0.6)
}

// MARK: - Haptics

@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}
