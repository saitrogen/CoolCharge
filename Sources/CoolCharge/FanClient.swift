import CoolChargeCore
import Foundation

/// The fan commands the app needs. Tests use a simulated backend.
protocol FanBackend: Sendable {
    var hasFans: Bool { get }
    var isInstalled: Bool { get }
    func speed() -> Double?
    func send(level: Int?) async throws -> FanStatus
    func sendBlocking(level: Int?) throws
    func install() async throws
    func remove() async throws
}

enum FanClientError: LocalizedError {
    case badReply, noHelper, notAllowed, failed(String)

    var errorDescription: String? {
        switch self {
        case .badReply: "The fan helper gave no clear answer."
        case .noHelper: "This copy of CoolCharge has no fan helper."
        case .notAllowed: "Fan control was not changed."
        case .failed(let message): message
        }
    }
}

struct FanClient: FanBackend {
    private static let helperPath = "/Library/PrivilegedHelperTools/\(FanProtocol.label)"
    private static let plistPath = "/Library/LaunchDaemons/\(FanProtocol.label).plist"

    var hasFans: Bool { Fans() != nil }
    var isInstalled: Bool { FileManager.default.fileExists(atPath: Self.plistPath) }
    func speed() -> Double? { Fans()?.speed }

    func send(level: Int?) async throws -> FanStatus {
        try await Task.detached(priority: .utility) { try Self.exchange(level: level) }.value
    }

    func sendBlocking(level: Int?) throws { _ = try Self.exchange(level: level) }

    private static func exchange(level: Int?) throws -> FanStatus {
        guard let status = FanStatus(line: try FanSocket.send(FanProtocol.request(level: level))) else {
            throw FanClientError.badReply
        }
        return status
    }

    func install() async throws {
        let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/CoolChargeFan").path
        guard FileManager.default.isExecutableFile(atPath: source) else { throw FanClientError.noHelper }
        try await Self.runAsAdministrator(
            Self.installScript(source: source, owner: getuid()),
            prompt: "CoolCharge wants to install a small helper that controls the fan speed."
        )
    }

    func remove() async throws {
        try await Self.runAsAdministrator(
            "\(Self.stopCommand); rm -f \(Self.plistPath) \(Self.helperPath)",
            prompt: "CoolCharge wants to remove its fan helper."
        )
    }

    /// Stopping the helper gives the fans back to macOS.
    private static let stopCommand = "/bin/launchctl bootout system/\(FanProtocol.label) 2>/dev/null || true"

    static func installScript(source: String, owner: uid_t) -> String {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>Label</key><string>\(FanProtocol.label)</string>
        <key>ProgramArguments</key><array><string>\(helperPath)</string><string>\(owner)</string></array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
        </dict></plist>
        """
        // The helper is copied to a place only root can change, so no other program can replace it.
        return """
        set -e
        \(stopCommand)
        /usr/bin/install -d -m 755 -o root -g wheel /Library/PrivilegedHelperTools
        rm -f \(helperPath) \(plistPath)
        /usr/bin/install -m 755 -o root -g wheel \(quoted(source)) \(helperPath)
        /usr/bin/xattr -d com.apple.quarantine \(helperPath) 2>/dev/null || true
        printf '%s\\n' \(quoted(plist)) > \(plistPath)
        /usr/sbin/chown root:wheel \(plistPath)
        /bin/chmod 644 \(plistPath)
        for attempt in 1 2 3 4 5; do
          /bin/launchctl bootstrap system \(plistPath) && exit 0
          sleep 1
        done
        exit 1
        """
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// macOS shows its own password window. CoolCharge never sees the password.
    private static func runAsAdministrator(_ script: String, prompt: String) async throws {
        let result = try await CommandRunner.run(
            URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: [
                "-e", "on run argv",
                "-e", "do shell script (item 1 of argv) with prompt (item 2 of argv) with administrator privileges",
                "-e", "end run", script, prompt
            ],
            timeout: 300
        )
        guard result.exitStatus != 0 else { return }
        if result.errorText.contains("-128") { throw FanClientError.notAllowed }
        throw FanClientError.failed("The fan helper could not be changed. " + result.errorText.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
