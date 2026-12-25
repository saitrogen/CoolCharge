import Foundation

/// The parts of `batt status` output that CoolCharge uses.
public struct BattStatus: Equatable, Sendable {
    public enum ControlMode: Equatable, Sendable {
        case firmware
        case native
        case adapter
        case legacy
        /// The unrecognized text, or an empty string if no mode was found.
        case unknown(String)
    }

    public var controlMode: ControlMode
    /// 100 when batt reports that it is disabled.
    public var upperLimit: Int?
    /// Nil in native mode, which has no lower limit.
    public var lowerLimit: Int?

    public init(controlMode: ControlMode, upperLimit: Int? = nil, lowerLimit: Int? = nil) {
        self.controlMode = controlMode
        self.upperLimit = upperLimit
        self.lowerLimit = lowerLimit
    }

    public static func parse(_ text: String) -> BattStatus {
        // batt colors its values when it believes it writes to a terminal.
        let lines = text
            .replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        func value(_ label: String) -> String? {
            lines.first { $0.hasPrefix(label + ":") }
                .map { $0.dropFirst(label.count + 1).trimmingCharacters(in: .whitespaces) }
        }

        func percentage(_ label: String) -> Int? {
            guard
                let number = value(label)?.split(separator: "%", omittingEmptySubsequences: false).first,
                let result = Int(number),
                (0...100).contains(result)
            else { return nil }
            return result
        }

        let controlMode: ControlMode
        if let mode = value("Control mode") {
            controlMode = switch mode {
            case "firmware-managed": .firmware
            case "native macOS charge limit": .native
            case "adapter (wall power)": .adapter
            default: .unknown(mode)
            }
        } else if value("Charge control mode") == "legacy" || value("Allow charging") != nil {
            // Legacy mode prints no "Control mode" line.
            controlMode = .legacy
        } else {
            controlMode = .unknown(value("Charge control mode") ?? "")
        }

        return BattStatus(
            controlMode: controlMode,
            upperLimit: percentage("Upper limit") ?? percentage("Charge limit"),
            lowerLimit: percentage("Lower limit")
        )
    }
}
