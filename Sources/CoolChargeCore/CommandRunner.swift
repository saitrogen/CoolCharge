import Foundation

public struct CommandResult: Sendable {
    public let exitStatus: Int32
    public let standardOutput: Data
    public let standardError: Data

    public var outputText: String { String(decoding: standardOutput, as: UTF8.self) }
    public var errorText: String { String(decoding: standardError, as: UTF8.self) }
}

public enum CommandRunnerError: LocalizedError, Equatable {
    case timedOut(command: String, seconds: TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .timedOut(let command, let seconds):
            "\(command) did not finish within \(String(format: "%g", seconds)) seconds."
        }
    }
}

/// Runs an executable with a time limit. Both pipes are drained while the
/// process runs, so a large output cannot block it. A non-zero exit is returned
/// in the result; only a launch failure or a timeout throws.
public enum CommandRunner {
    public static let defaultTimeout: TimeInterval = 10
    public static let defaultBlockingTimeout: TimeInterval = 2

    public static func run(
        _ executableURL: URL,
        arguments: [String] = [],
        timeout: TimeInterval = defaultTimeout
    ) async throws -> CommandResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result {
                    try runBlocking(executableURL, arguments: arguments, timeout: timeout)
                })
            }
        }
    }

    /// For sleep and quit handlers. Blocks the calling thread without running
    /// its run loop, so no other event can be handled re-entrantly.
    public static func runBlocking(
        _ executableURL: URL,
        arguments: [String] = [],
        timeout: TimeInterval = defaultBlockingTimeout
    ) throws -> CommandResult {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()

        var streams = [output, errors].map { PipeReader($0.fileHandleForReading.fileDescriptor) }
        let deadline = DispatchTime.now() + timeout

        while process.isRunning {
            guard DispatchTime.now() < deadline else {
                stop(process, draining: &streams)
                throw CommandRunnerError.timedOut(
                    command: executableURL.lastPathComponent,
                    seconds: timeout
                )
            }
            drain(&streams, waitingMilliseconds: 10)
        }
        // Everything the process wrote is now buffered. Do not wait for EOF:
        // a child of the process can keep the pipe open.
        drain(&streams, waitingMilliseconds: 0)

        return CommandResult(
            exitStatus: process.terminationStatus,
            standardOutput: streams[0].data,
            standardError: streams[1].data
        )
    }

    private static func stop(_ process: Process, draining streams: inout [PipeReader]) {
        process.terminate()
        wait(for: process, seconds: 0.2, draining: &streams)
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            wait(for: process, seconds: 0.5, draining: &streams)
        }
    }

    private static func wait(for process: Process, seconds: TimeInterval, draining streams: inout [PipeReader]) {
        let deadline = DispatchTime.now() + seconds
        while process.isRunning && DispatchTime.now() < deadline {
            drain(&streams, waitingMilliseconds: 10)
        }
    }

    private static func drain(_ streams: inout [PipeReader], waitingMilliseconds: Int32) {
        // poll ignores negative descriptors, which marks streams at EOF.
        var descriptors = streams.map { pollfd(fd: $0.descriptor, events: Int16(POLLIN), revents: 0) }
        _ = poll(&descriptors, nfds_t(descriptors.count), waitingMilliseconds)
        for index in streams.indices {
            streams[index].readAvailable()
        }
    }
}

private struct PipeReader {
    var descriptor: Int32
    var data = Data()

    init(_ descriptor: Int32) {
        self.descriptor = descriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
    }

    mutating func readAvailable() {
        guard descriptor >= 0 else { return }
        var buffer = [UInt8](repeating: 0, count: 65_536)
        // Bounded so a process that never stops writing cannot defeat the timeout.
        for _ in 0..<64 {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 {
                data.append(contentsOf: buffer[0..<count])
            } else {
                if count == 0 { descriptor = -1 }
                return
            }
        }
    }
}
