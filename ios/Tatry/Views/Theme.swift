import SwiftUI

enum Theme {
    static let spruceHex: UInt32 = 0x1F5E4A
    /// selected leg / point of the planned route
    static let highlightHex: UInt32 = 0xFF7A1A
    static let routeHex: UInt32 = 0x5B36D6

    /// accent for text, links, bordered buttons, chart lines: dark spruce green, in dark mode a light
    /// green (the dark one was unreadable on dark backgrounds)
    static let spruce = dynamic(light: spruceHex, dark: 0x74C9A3)
    /// the dark green itself – for fills under white symbols / text
    static let spruceDeep = Color(hex: spruceHex)
    /// planned route as text / chart lines (lighter in dark mode)
    static let route = dynamic(light: routeHex, dark: 0xA48FFF)
    /// planned route as a fill under white text (prominent buttons)
    static let routeFill = Color(hex: routeHex)

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        func ui(_ h: UInt32) -> UIColor {
            UIColor(red: CGFloat((h >> 16) & 0xFF) / 255, green: CGFloat((h >> 8) & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1)
        }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
    }
    static let granite = Color(hex: 0x3A3F46)
    static let restricted = Color(hex: 0x9B3E93)
    static let unmarked = Color(hex: 0x6B3F1D)

    static let trailHex: [String: UInt32] = [
        "red": 0xE53935, "blue": 0x1E63D6, "green": 0x2E9B46, "yellow": 0xF2C12E, "black": 0x222222,
    ]

    static func trail(_ name: String) -> Color { Color(hex: trailHex[name] ?? 0x888888) }

    static func color(for kind: TrailKind) -> Color {
        switch kind {
        case .marked: spruce
        case .unmarked: unmarked
        case .restricted: restricted
        case .viaFerrata: .black
        case .track, .road, .street: .gray
        case .climb: Color(hex: 0xB03A2E)
        case .abandoned: Color(hex: 0x8C7A66)
        }
    }

    static func color(for type: POIType) -> Color {
        switch type {
        case .peak: granite
        case .saddle: Color(hex: 0x5B6170)
        case .lake: Color(hex: 0x2A9DB0)
        case .hut: Color(hex: 0xB8432F)
        case .waterfall: Color(hex: 0x2A9FD6)
        case .guidepost: Color(hex: 0xD9A400)
        case .spring: Color(hex: 0x2A9DB0)
        case .rescue: Color(hex: 0xD93B3B)
        default: Color(hex: 0x56677A)
        }
    }

    static func colorName(_ name: String) -> String {
        switch name {
        case "red": String(localized: "červená")
        case "blue": String(localized: "modrá")
        case "green": String(localized: "zelená")
        case "yellow": String(localized: "žlutá")
        case "black": String(localized: "černá")
        default: name
        }
    }

    static func flag(_ country: String) -> String { country == "PL" ? "🇵🇱" : "🇸🇰" }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, opacity: opacity)
    }
}
