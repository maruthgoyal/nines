import SwiftUI

enum Brand {
    /// Comes from APP_DISPLAY_NAME in Config/App.xcconfig.
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Coach"
}

extension Color {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func ui(_ h: UInt32) -> UIColor { UIColor(red: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
    /// The one accent. It means "kept" or "do this next", nothing else.
    static let ember = dynamic(0xF0440A, 0xFF5C22)
    static let canvas = dynamic(0xF5F5F6, 0x000000)
    static let surface = dynamic(0xFFFFFF, 0x151517)
    static let raised = dynamic(0xEDEDEF, 0x232326)
    static let hairline = dynamic(0xE3E3E6, 0x2A2A2E)
}

extension Font {
    /// Wide numerals and titles give the app its voice. Scales with Dynamic Type.
    static func display(_ style: Font.TextStyle, _ weight: Font.Weight = .bold) -> Font { .system(style, weight: weight).width(.expanded) }
}
