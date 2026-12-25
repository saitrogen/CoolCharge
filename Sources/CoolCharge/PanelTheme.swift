import SwiftUI

/// Ice and heat: blue for charge, orange only for heat.
struct PanelTheme {
    let isDark: Bool

    init(_ scheme: ColorScheme) { isDark = scheme == .dark }

    var background: Color { pick(0xF5F8FA, 0x20272E) }
    var ink: Color { pick(0x17212A, 0xF1F5F7) }
    var quietInk: Color { pick(0x566673, 0xA3B1BC) }
    var line: Color { pick(0xD9E1E7, 0x37424C) }
    var well: Color { pick(0xE4EBF0, 0x151B20) }
    var cool: Color { pick(0x1A75A8, 0x58B7E8) }
    var onCool: Color { pick(0xFFFFFF, 0x10212C) }
    var heat: Color { pick(0xC76A0E, 0xF0A24A) }

    private func pick(_ light: UInt32, _ dark: UInt32) -> Color {
        let hex = isDark ? dark : light
        return Color(
            red: Double(hex >> 16 & 0xFF) / 255,
            green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

struct PanelButtonStyle: ButtonStyle {
    let theme: PanelTheme
    /// Fills the row.
    var isPrimary = false
    /// Without the accent color.
    var isQuiet = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isPrimary ? .semibold : .regular))
            .foregroundStyle(isPrimary && !isQuiet ? theme.onCool : theme.ink)
            .frame(maxWidth: isPrimary ? .infinity : nil, minHeight: 30)
            .frame(minWidth: 34)
            .background(isPrimary && !isQuiet ? theme.cool : theme.well, in: RoundedRectangle(cornerRadius: 7))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}
