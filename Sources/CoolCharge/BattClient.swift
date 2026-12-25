import CoolChargeCore
import Foundation

enum BattClientError: LocalizedError {
    case unavailable
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "The free batt backend is not installed. CoolCharge is monitoring only."
        case .commandFailed(let message):
            message
        }
    }
}

/// The charge-control commands the app needs. Tests use a simulated backend.
protocol ChargeBackend: Sendable {
    var executableURL: URL? { get }
    func setLimit(_ percentage: Int) async throws
    func setLimitBlocking(_ percentage: Int) throws
    func readStatus() async throws -> BattStatus
}

extension ChargeBackend {
    var isAvailable: Bool { executableURL != nil }
}

struct BattClient: ChargeBackend {
    private let candidates = [
        "/opt/homebrew/bin/batt",
        "/usr/local/bin/batt"
    ]

    var executableURL: URL? {
        candidates
            .first(where: FileManager.default.isExecutableFile(atPath:))
            .map { URL(fileURLWithPath: $0) }
    }

    func setLimit(_ percentage: Int) async throws {
        try await run(["limit", String(percentage)])
    }

    /// Blocks the caller for at most about 3 seconds. Use it only in sleep and
    /// quit handlers.
    func setLimitBlocking(_ percentage: Int) throws {
        guard let executableURL else { throw BattClientError.unavailable }
        try Self.output(of: CommandRunner.runBlocking(executableURL, arguments: ["limit", String(percentage)]))
    }

    func status() async throws -> String {
        try await run(["status"])
    }

    func readStatus() async throws -> BattStatus {
        BattStatus.parse(try await status())
    }

    @discardableResult
    private func run(_ arguments: [String]) async throws -> String {
        guard let executableURL else { throw BattClientError.unavailable }
        return try Self.output(of: await CommandRunner.run(executableURL, arguments: arguments))
    }

    @discardableResult
    private static func output(of result: CommandResult) throws -> String {
        guard result.exitStatus == 0 else {
            let message = result.errorText.isEmpty ? result.outputText : result.errorText
            throw BattClientError.commandFailed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return result.outputText
    }
}
