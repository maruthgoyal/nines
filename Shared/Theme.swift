import SwiftUI

// The whole look lives here, in FigureLook.swift and in Fabric.swift: colour, type, spacing,
// corners, motion and haptics, for the app and the Live Activity. Screens only name roles.
//
// Two values have to be repeated outside Swift: AccentColor (app and widget catalogs, the
// same as ink) and LaunchBackground (canvas), which iOS reads before any code runs.

enum Brand {
    /// Comes from APP_DISPLAY_NAME in Config/App.xcconfig.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Coach"
}

// MARK: - Colour

/// A colour in light and in dark.
struct Hue: Hashable {
    var light: UInt32, dark: UInt32
    init(_ light: UInt32, _ dark: UInt32) { self.light = light; self.dark = dark }

    /// `amount` of this over `other`.
    func over(_ other: Hue, light a: Double, dark b: Double) -> Hue { Hue(Self.mix(light, other.light, a), Self.mix(dark, other.dark, b)) }
    func darkened(_ amount: Double) -> Hue { over(Hue(0, 0), light: 1 - amount, dark: 1 - amount) }

    private static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        [16, 8, 0].reduce(0) { out, s in
            out | UInt32((Double(a >> UInt32(s) & 255) * t + Double(b >> UInt32(s) & 255) * (1 - t)).rounded()) << UInt32(s)
        }
    }

    var ui: UIColor {
        func c(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        let (l, d) = (c(light), c(dark))
        return UIColor { $0.userInterfaceStyle == .dark ? d : l }
    }
    var color: Color { Color(ui) }

    static let canvas = Hue(0xF3F0F2, 0x140E12), surface = Hue(0xFFFFFF, 0x231A20), raised = Hue(0xE7E1E5, 0x33272E), hairline = Hue(0xDDD5DA, 0x3A2D35)
    static let ink = Hue(0x1D1519, 0xF7F1F4), inkSoft = Hue(0x6B5E66, 0xB3A4AD)
    static let plainCloth = Hue(0xFFFFFF, 0x4A3B44), missStitch = Hue(0x1D1519, 0xE9DDE3), restCloth = Hue(0xD2D0D1, 0x4A4849), restInk = Hue(0x524E50, 0xD2CED0), batting = Hue(0x1D1519, 0x140E12)
}

extension Color {
    /// Behind everything, then cards, then things on cards.
    static let canvas = Hue.canvas.color
    static let surface = Hue.surface.color
    static let raised = Hue.raised.color
    static let hairline = Hue.hairline.color
    /// Text, and any action that has no cloth of its own. What's written on it is `canvas`.
    static let ink = Hue.ink.color
    static let inkSoft = Hue.inkSoft.color
    /// Chevrons and other marks that only hint.
    static let inkFaint = Hue.inkSoft.color.opacity(0.65)

    /// A miss, sewn in and stitched where you can see it.
    static let plainCloth = Hue.plainCloth.color
    static let missStitch = Hue.missStitch.color
    /// Doesn't count today: a plain grey, since every other piece has a colour, with its words greyed out too.
    static let restCloth = Hue.restCloth.color
    static let restInk = Hue.restInk.color
    /// What shows through where nothing was sewn.
    static let batting = Hue.batting.color
    /// The chosen tab.
    static let chosen = Hue(0xE7E1E5, 0x4A3B44).color
    static let switchOff = Hue(0xD9D2D6, 0x4A4046).color

    static let onPhoto = Color.white.opacity(0.9)
    static let photoScrim = Color.black.opacity(0.6)

    /// The Lock Screen card is always dark.
    static let live = Hue(0x1D1519, 0x1D1519).color
}

extension ShapeStyle where Self == Color {
    static var canvas: Color { Color.canvas }
    static var ink: Color { Color.ink }
    static var inkSoft: Color { Color.inkSoft }
    static var inkFaint: Color { Color.inkFaint }
}

extension Cloth {
    var hue: Hue {
        switch self {
        case .teal: Hue(0x17584F, 0x1D6B5F)
        case .crimson: Hue(0xB3173A, 0xC41F44)
        case .plum: Hue(0x4E2440, 0x6B3459)
        case .navy: Hue(0x24398A, 0x2F49B0)
        case .sky: Hue(0x6E9FD6, 0x6E9FD6)
        case .pink: Hue(0xF3A9BA, 0xF3A9BA)
        case .mustard: Hue(0xE9B324, 0xE9B324)
        case .lilac: Hue(0xC3ADDD, 0xC3ADDD)
        }
    }
    var color: Color { hue.color }
    var isDeep: Bool { switch self { case .teal, .crimson, .plum, .navy: true; default: false } }
    /// What's written on it.
    var ink: Color { isDeep ? .white : Hue(0x1D1519, 0x1D1519).color }
    var stitch: Color { isDeep ? .white.opacity(0.42) : Hue(0x1D1519, 0x1D1519).color.opacity(0.38) }
    /// Still open: the same cloth, not sewn in yet.
    var open: Color { openHue.color }
    /// Mixed, plum would pass for the grey of a day that doesn't count.
    var openHue: Hue { self == .plum ? Hue(0xDDBFD3, 0x56294A) : hue.over(.surface, light: 0.30, dark: 0.45) }
    var floor: Color { hue.darkened(0.22).color }
    /// Bright enough to be read as a digit on a dark background.
    var digit: Color {
        switch self {
        case .teal: Hue(0x17584F, 0x2F9C8B).color
        case .crimson: Hue(0xB3173A, 0xF0567A).color
        case .navy: Hue(0x24398A, 0x7C93F0).color
        default: color
        }
    }
}

// MARK: - Type. Everything scales with Dynamic Type.

enum Typeface {
    /// Names and numbers. nil is the system font. Gabarito is open source, its licence is in Settings.
    static let display: String? = "Gabarito-Regular"

    fileprivate static func font(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        display.map { .custom($0, fixedSize: size).weight(weight) } ?? .system(size: size, weight: weight, design: .rounded)
    }
}

extension Font {
    /// Everything that's read.
    static func ui(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        weight.map { .system(style, weight: $0) } ?? .system(style)
    }
    static func icon(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
    static let code = Font.system(.body, design: .monospaced)
}

/// Names and numbers.
private struct DisplayType: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight, tracking: CGFloat, most: CGFloat

    init(_ size: CGFloat, _ weight: Font.Weight, _ style: Font.TextStyle, tracking: CGFloat?, most: CGFloat) {
        self.most = most
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.tracking = tracking ?? (size >= 34 ? -0.02 : -0.01)
    }
    func body(content: Content) -> some View { content.font(Typeface.font(min(size, most), weight)).tracking(min(size, most) * tracking) }
}

extension View {
    /// Big sizes grow less, so a headline number still fits at the largest text sizes.
    func display(_ size: CGFloat, _ weight: Font.Weight = .heavy, tracking: CGFloat? = nil, most: CGFloat = .infinity) -> some View {
        modifier(DisplayType(size, weight, size >= 28 ? .largeTitle : size >= 20 ? .title3 : .body, tracking: tracking, most: most))
    }
}

// MARK: - Space and corners

enum Space {
    static let hair: CGFloat = 2, xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
    /// Left and right edge of a screen.
    static let page: CGFloat = 20
}

/// Cloth itself has square corners.
enum Corner: CGFloat {
    case button = 8, card = 14, bubble = 18
}

extension Shape where Self == RoundedRectangle {
    static func corner(_ c: Corner) -> RoundedRectangle { RoundedRectangle(cornerRadius: c.rawValue, style: .continuous) }
}

enum Stroke {
    static let fine: CGFloat = 1, line: CGFloat = 2
    /// Outline of an action that owns up to something.
    static let admit = StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 6])
    static func stitch(_ width: CGFloat = 1.6) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, dash: [5, 4]) }
    static func miss(_ width: CGFloat = 1.7) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, dash: [6, 5]) }
}

// MARK: - Motion

extension Animation {
    /// Presses and small state changes.
    static let quick = Animation.snappy(duration: 0.2)
    /// Things moving or swapping within a screen.
    static let standard = Animation.smooth(duration: 0.35)
    /// Whole screens arriving.
    static let reveal = Animation.smooth(duration: 0.5)
    /// A piece landing. A miss lands flat.
    static let sew = Animation.spring(duration: 0.18, bounce: 0.3)
    static let lay = Animation.easeOut(duration: 0.18)
    static let stitch = Animation.easeInOut(duration: 0.45)
    static let unpick = Animation.easeOut(duration: 0.2)
}

// MARK: - Haptics

@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func tap() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func tick() { UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.6) }

    private static var sewing: Task<Void, Never>?
    /// The needle: one firm tap as the piece lands, then a tick for each side.
    static func sew() {
        sewing?.cancel()
        sewing = Task {
            try? await Task.sleep(for: .seconds(0.12))
            guard !Task.isCancelled else { return }
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            for _ in 0..<4 {
                try? await Task.sleep(for: .seconds(0.11))
                guard !Task.isCancelled else { return }
                tick()
            }
        }
    }
}
