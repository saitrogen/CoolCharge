import CoolChargeCore
import Foundation

enum BatteryReaderError: LocalizedError {
    case commandFailed(String)
    case incompleteReading

    var errorDescription: String? {
        switch self {
        case .commandFailed(let message): message
        case .incompleteReading: "macOS returned an incomplete battery reading."
        }
    }
}

protocol TelemetrySource: Sendable {
    func read() async throws -> BatteryReading
}

struct BatteryReader: TelemetrySource {
    func read() async throws -> BatteryReading {
        let result = try await CommandRunner.run(
            URL(fileURLWithPath: "/usr/sbin/ioreg"),
            arguments: ["-r", "-n", "AppleSmartBattery", "-d", "1"]
        )
        guard result.exitStatus == 0 else {
            let message = result.errorText.trimmingCharacters(in: .whitespacesAndNewlines)
            throw BatteryReaderError.commandFailed(message.isEmpty ? "Unable to read the battery." : message)
        }
        guard let reading = IORegBatteryParser.reading(from: result.outputText) else {
            throw BatteryReaderError.incompleteReading
        }
        return reading
    }
}
