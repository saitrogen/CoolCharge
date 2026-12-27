import Foundation

/// When the fans should run faster than macOS wants, and how fast. Speeds are a percentage of
/// the range between the slowest and the fastest speed of the fan.
public enum FanPolicy {
    /// The lowest choice leaves the fans to macOS, which is the quietest safe speed.
    public static let macOSLevel = 30
    public static let levels = 30...100

    /// Nil means that macOS controls the fans.
    public static func level(
        reading: BatteryReading,
        mode: ControlMode,
        level: Int,
        rushLevel: Int,
        coolTemperature: Double,
        isRunning: Bool
    ) -> Int? {
        guard reading.isConnected else { return nil }
        let chosen: Int
        switch mode {
        case .override:
            chosen = rushLevel
        case .thermalHold:
            chosen = level
        case .automatic, .manualHold, .overrideDone:
            // Without a charge, run only until the battery is cool. The gap prevents quick switching.
            let isWarm = reading.temperatureCelsius > coolTemperature - (isRunning ? 2 : 0)
            guard reading.isCharging || isWarm else { return nil }
            chosen = level
        }
        return chosen > macOSLevel ? min(100, chosen) : nil
    }
}

/// The safety rules inside the privileged helper.
public enum FanGuard {
    /// The app repeats its request at least once a minute. After this silence macOS takes over.
    public static let lease: TimeInterval = 150

    /// macOS cannot speed up a fan that is under manual control, so a hot chip raises the speed here.
    /// Without a chip temperature, manual control is not safe.
    public static func level(requested: Int?, chipTemperature: Double?) -> Int? {
        guard let requested, let chipTemperature else { return nil }
        let needed = Int(((chipTemperature - 85) / 20 * 100).rounded())
        return min(100, max(requested, needed, FanPolicy.macOSLevel))
    }

    public static func speed(level: Int, minimum: Double, maximum: Double) -> Double {
        minimum + (maximum - minimum) * Double(min(100, max(0, level))) / 100
    }
}

/// The one-line messages between the app and the helper.
public enum FanProtocol {
    /// Raise this when the helper changes, so that the app offers to install the new one.
    public static let version = 1
    public static let label = "com.sainul.coolcharge.fan"
    public static let socketPath = "/var/run/com.sainul.coolcharge.fan.sock"

    public static func request(level: Int?) -> String { level.map { "set \($0)\n" } ?? "auto\n" }

    /// Nil for anything that is not a valid request. The inner nil means macOS control.
    public static func parse(_ line: String) -> Int?? {
        let words = line.split(whereSeparator: \.isWhitespace)
        if words == ["auto"] { return .some(nil) }
        guard words.count == 2, words[0] == "set", let level = Int(words[1]), FanPolicy.levels.contains(level)
        else { return nil }
        return .some(level)
    }
}

public struct FanStatus: Equatable, Sendable {
    public var version: Int
    /// The level in force, or nil when macOS controls the fans.
    public var level: Int?
    public var isWorking: Bool

    public init(version: Int = FanProtocol.version, level: Int?, isWorking: Bool) {
        self.version = version
        self.level = level
        self.isWorking = isWorking
    }

    public var line: String { "\(version) \(isWorking ? "ok" : "failed") \(level.map(String.init) ?? "auto")\n" }

    public init?(line: String) {
        let words = line.split(whereSeparator: \.isWhitespace)
        guard words.count >= 3, let version = Int(words[0]) else { return nil }
        self.init(version: version, level: Int(words[2]), isWorking: words[1] == "ok")
    }
}

/// The fans of this Mac, through the system controller.
public final class Fans {
    private let smc: SMC
    public let count: Int
    private var chipKeys: [String]?

    public init?() {
        guard let smc = SMC(), let count = smc.byte("FNum"), (1...8).contains(count) else { return nil }
        self.smc = smc
        self.count = Int(count)
    }

    /// The speed of the fastest fan, in revolutions per minute.
    public var speed: Double? { (0..<count).compactMap { smc.float("F\($0)Ac") }.max() }

    /// The hottest processor sensor.
    public var chipTemperature: Double? {
        let keys = chipKeys ?? smc.keys(withPrefixes: ["Tp", "Te", "Tg"])
        chipKeys = keys
        return keys.compactMap { smc.float($0) }.filter { (10...130).contains($0) }.max()
    }

    /// Nil gives the fans back to macOS. Returns false when the Mac refused the change.
    public func apply(level: Int?) -> Bool {
        var isApplied = true
        for fan in 0..<count {
            let mode = "F\(fan)Md"
            guard let level, let minimum = smc.float("F\(fan)Mn"), let maximum = smc.float("F\(fan)Mx"),
                  minimum > 0, maximum > minimum
            else {
                if smc.byte(mode) != 0 { _ = smc.write(mode, byte: 0) }
                isApplied = isApplied && level == nil && smc.byte(mode) == 0
                continue
            }
            if smc.byte(mode) != 1 { _ = smc.write(mode, byte: 1) }
            let speed = FanGuard.speed(level: level, minimum: minimum, maximum: maximum)
            isApplied = smc.write("F\(fan)Tg", float: speed) && smc.byte(mode) == 1 && isApplied
        }
        return isApplied
    }
}

/// Sends one request to the helper and reads one line back. Blocks for at most about a second.
public enum FanSocket {
    public static func send(_ request: String, to path: String = FanProtocol.socketPath) throws -> String {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        defer { close(descriptor) }
        setTimeout(descriptor)
        guard withAddress(path, { connect(descriptor, $0, $1) }) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard write(descriptor, request, request.utf8.count) == request.utf8.count,
              let reply = readLine(descriptor)
        else { throw POSIXError(.EIO) }
        return reply
    }

    public static func setTimeout(_ descriptor: Int32) {
        var limit = timeval(tv_sec: 1, tv_usec: 0)
        var yes: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The messages are far shorter than the buffer and are written in one piece.
    public static func readLine(_ descriptor: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = read(descriptor, &buffer, buffer.count)
        guard count > 0, buffer[count - 1] == UInt8(ascii: "\n") else { return nil }
        return String(decoding: buffer[0..<count], as: UTF8.self)
    }

    public static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
