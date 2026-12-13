import SwiftUI

struct ThemePreset: Identifiable, Hashable {
    let id: String
    let name: String
    let background: Color
    let surface: Color
    let surfaceAlt: Color
    let text: Color
    let muted: Color
    let accent: Color
    let onAccent: Color
    let isDark: Bool
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

enum Themes {
    static let all: [ThemePreset] = [
        ThemePreset(
            id: "mint", name: "ミント / ダーク",
            background: Color(hex: 0x101312), surface: Color(hex: 0x1A1E1C),
            surfaceAlt: Color(hex: 0x262C29), text: Color(hex: 0xF2F3F1),
            muted: Color(hex: 0x9AA39D), accent: Color(hex: 0x8FD0B2),
            onAccent: Color(hex: 0x102018), isDark: true
        ),
        ThemePreset(
            id: "sand", name: "サンド / ライト",
            background: Color(hex: 0xF4EFE6), surface: Color(hex: 0xFBF8F1),
            surfaceAlt: Color(hex: 0xE9E1D2), text: Color(hex: 0x2B2620),
            muted: Color(hex: 0x7A7163), accent: Color(hex: 0x9A6B2F),
            onAccent: Color(hex: 0xFFFFFF), isDark: false
        ),
        ThemePreset(
            id: "indigo", name: "インディゴ",
            background: Color(hex: 0x11131F), surface: Color(hex: 0x1B1E30),
            surfaceAlt: Color(hex: 0x272B45), text: Color(hex: 0xECEEF8),
            muted: Color(hex: 0x9AA0BC), accent: Color(hex: 0x93A5FF),
            onAccent: Color(hex: 0x12142A), isDark: true
        ),
        ThemePreset(
            id: "burgundy", name: "バーガンディ",
            background: Color(hex: 0x1B1114), surface: Color(hex: 0x28181D),
            surfaceAlt: Color(hex: 0x372228), text: Color(hex: 0xF6ECEE),
            muted: Color(hex: 0xB79AA1), accent: Color(hex: 0xE58CA0),
            onAccent: Color(hex: 0x2A1016), isDark: true
        ),
        ThemePreset(
            id: "mono", name: "モノクロ",
            background: Color(hex: 0x0E0E0E), surface: Color(hex: 0x1C1C1C),
            surfaceAlt: Color(hex: 0x2A2A2A), text: Color(hex: 0xF5F5F5),
            muted: Color(hex: 0x9B9B9B), accent: Color(hex: 0xF5F5F5),
            onAccent: Color(hex: 0x0E0E0E), isDark: true
        ),
        ThemePreset(
            id: "paper", name: "ペーパー / ライト",
            background: Color(hex: 0xFAFAF8), surface: Color(hex: 0xFFFFFF),
            surfaceAlt: Color(hex: 0xECECE8), text: Color(hex: 0x1C1C1A),
            muted: Color(hex: 0x76766F), accent: Color(hex: 0x1D7A52),
            onAccent: Color(hex: 0xFFFFFF), isDark: false
        ),
    ]

    static func preset(id: String) -> ThemePreset {
        all.first(where: { $0.id == id }) ?? all[0]
    }
}
