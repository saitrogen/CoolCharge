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

/// Four fixed places, so the right one is found without reading.
struct ModePicker: View {
    let selection: PanelMode
    let theme: PanelTheme
    let onSelect: (PanelMode) -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 4) {
            ForEach(PanelMode.allCases, id: \.self) { mode in
                let isSelected = mode == selection
                Button { if !isSelected { onSelect(mode) } } label: {
                    VStack(spacing: 5) {
                        Image(systemName: mode.symbol).font(.system(size: 14, weight: .medium)).frame(height: 17)
                        Text(mode.title)
                            .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(isSelected ? theme.onCool : theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(isSelected ? theme.cool : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(mode.explanation)
                .accessibilityHint(mode.explanation)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(theme.well, in: RoundedRectangle(cornerRadius: 10))
        .opacity(isEnabled ? 1 : 0.5)
    }
}

private extension PanelMode {
    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .adapterOnly: "Adapter only"
        case .desk: "Desk"
        case .rush: "Rush"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: "snowflake"
        case .adapterOnly: "powerplug.fill"
        case .desk: "desktopcomputer"
        case .rush: "hare.fill"
        }
    }

    var explanation: String {
        switch self {
        case .automatic: "Charges, and pauses when the battery is warm"
        case .adapterOnly: "Leaves the battery alone; the adapter runs the Mac"
        case .desk: "Rests at a lower level for long days on the charger"
        case .rush: "Charges without cooling breaks when you leave soon"
        }
    }
}

struct ChipStyle: ButtonStyle {
    let theme: PanelTheme
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(theme.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(theme.well, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isSelected ? theme.cool : .clear, lineWidth: 2))
            .brightness(configuration.isPressed ? -0.08 : 0)
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

extension View {
    func chipMenu(_ theme: PanelTheme) -> some View {
        menuStyle(.button).menuIndicator(.hidden).buttonStyle(ChipStyle(theme: theme)).fixedSize()
    }
}
