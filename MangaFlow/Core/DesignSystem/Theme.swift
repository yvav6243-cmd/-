import SwiftUI

enum AppThemePreference: String, CaseIterable, Codable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Системная"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum AccentPalette: String, CaseIterable, Codable, Identifiable {
    case indigo = "indigo"
    case crimson = "crimson"
    case emerald = "emerald"
    case amber = "amber"
    case ocean = "ocean"
    case monochrome = "monochrome"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .indigo: return "Индиго"
        case .crimson: return "Киноварь"
        case .emerald: return "Нефрит"
        case .amber: return "Янтарь"
        case .ocean: return "Кобальт"
        case .monochrome: return "Графит"
        }
    }

    var color: Color {
        switch self {
        case .indigo:
            return Color(red: 0.36, green: 0.41, blue: 0.96)
        case .crimson:
            return Color(red: 0.90, green: 0.25, blue: 0.35)
        case .emerald:
            return Color(red: 0.14, green: 0.72, blue: 0.54)
        case .amber:
            return Color(red: 0.93, green: 0.58, blue: 0.14)
        case .ocean:
            return Color(red: 0.12, green: 0.56, blue: 0.94)
        case .monochrome:
            return Color.primary
        }
    }
}

enum ReaderBackgroundTheme: String, CaseIterable, Codable, Identifiable {
    case pureBlack = "pureBlack"
    case charcoal = "charcoal"
    case sepia = "sepia"
    case paperWhite = "paperWhite"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pureBlack: return "OLED Чёрный"
        case .charcoal: return "Графитовый"
        case .sepia: return "Тёплая бумага"
        case .paperWhite: return "Чистый белый"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .pureBlack:
            return .black
        case .charcoal:
            return Color(red: 0.08, green: 0.08, blue: 0.10)
        case .sepia:
            return Color(red: 0.95, green: 0.92, blue: 0.85)
        case .paperWhite:
            return .white
        }
    }

    var foregroundColor: Color {
        switch self {
        case .pureBlack, .charcoal:
            return .white
        case .sepia:
            return Color(red: 0.20, green: 0.16, blue: 0.12)
        case .paperWhite:
            return .black
        }
    }
}

enum DesignTokens {
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 32
    }

    enum Radius {
        static let xs: CGFloat = 8
        static let sm: CGFloat = 12
        static let md: CGFloat = 16
        static let lg: CGFloat = 22
        static let pill: CGFloat = 999
    }

    static let posterAspectRatio: CGFloat = 0.70
}
