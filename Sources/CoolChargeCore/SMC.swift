import Foundation
import IOKit

/// Reads and writes the values of the Mac's system controller. Writing needs root.
public final class SMC {
    /// The kernel interface uses one 80-byte structure in both directions.
    private enum Offset {
        static let key = 0, size = 28, type = 32, result = 40, command = 42, index = 44, bytes = 48, total = 80
    }
    private enum Command: UInt8 { case read = 5, write = 6, keyAtIndex = 8, keyInfo = 9 }

    private var connection: io_connect_t = 0
    private var info: [String: (size: UInt32, type: String)] = [:]

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
    }

    deinit { IOServiceClose(connection) }

    public func byte(_ key: String) -> UInt8? {
        guard let info = keyInfo(key), info.size == 1 else { return nil }
        return read(key)?.first
    }

    public func float(_ key: String) -> Double? {
        guard keyInfo(key)?.type == "flt ", let bytes = read(key) else { return nil }
        let value = Double(Float(bitPattern: Self.uint32(bytes, 0)))
        return value.isFinite ? value : nil
    }

    public func write(_ key: String, byte: UInt8) -> Bool {
        guard keyInfo(key)?.size == 1 else { return false }
        return write(key, bytes: [byte])
    }

    public func write(_ key: String, float: Double) -> Bool {
        guard keyInfo(key)?.type == "flt " else { return false }
        return write(key, bytes: withUnsafeBytes(of: Float(float).bitPattern.littleEndian) { Array($0) })
    }

    /// Every key that starts with one of the prefixes.
    public func keys(withPrefixes prefixes: [String]) -> [String] {
        guard let count = read("#KEY"), count.count >= 4 else { return [] }
        let total = count.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return (0..<min(total, 10_000)).compactMap { index in
            var request = Self.request(.keyAtIndex)
            Self.put(index, in: &request, at: Offset.index)
            guard let reply = call(request) else { return nil }
            let name = Self.name(Self.uint32(reply, Offset.key))
            return prefixes.contains { name.hasPrefix($0) } ? name : nil
        }
    }

    private func keyInfo(_ key: String) -> (size: UInt32, type: String)? {
        if let known = info[key] { return known }
        guard let reply = call(Self.request(.keyInfo, key: key)) else { return nil }
        let found = (size: Self.uint32(reply, Offset.size), type: Self.name(Self.uint32(reply, Offset.type)))
        guard (1...32).contains(found.size) else { return nil }
        info[key] = found
        return found
    }

    private func read(_ key: String) -> [UInt8]? {
        guard let info = keyInfo(key) else { return nil }
        var request = Self.request(.read, key: key)
        Self.put(info.size, in: &request, at: Offset.size)
        guard let reply = call(request) else { return nil }
        return Array(reply[Offset.bytes..<Offset.bytes + Int(info.size)])
    }

    private func write(_ key: String, bytes: [UInt8]) -> Bool {
        var request = Self.request(.write, key: key)
        Self.put(UInt32(bytes.count), in: &request, at: Offset.size)
        request.replaceSubrange(Offset.bytes..<Offset.bytes + bytes.count, with: bytes)
        return call(request) != nil
    }

    private func call(_ request: [UInt8]) -> [UInt8]? {
        var reply = [UInt8](repeating: 0, count: Offset.total)
        var size = Offset.total
        let status = IOConnectCallStructMethod(connection, 2, request, request.count, &reply, &size)
        return status == kIOReturnSuccess && reply[Offset.result] == 0 ? reply : nil
    }

    private static func request(_ command: Command, key: String? = nil) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Offset.total)
        bytes[Offset.command] = command.rawValue
        if let key { put(key.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, in: &bytes, at: Offset.key) }
        return bytes
    }

    private static func put(_ value: UInt32, in bytes: inout [UInt8], at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { bytes.replaceSubrange(offset..<offset + 4, with: $0) }
    }

    private static func uint32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[offset + $1]) << (8 * UInt32($1)) }
    }

    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
    }
}
