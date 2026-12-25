import Foundation
import Testing
@testable import CoolChargeCore

private let shell = URL(fileURLWithPath: "/bin/sh")

@Test func capturesStandardOutput() async throws {
    let result = try await CommandRunner.run(URL(fileURLWithPath: "/bin/echo"), arguments: ["hello"])
    #expect(result.exitStatus == 0)
    #expect(result.outputText == "hello\n")
    #expect(result.standardError.isEmpty)
}

@Test func drainsLargeOutputOnBothPipes() async throws {
    let script = "head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2"
    let result = try await CommandRunner.run(shell, arguments: ["-c", script])
    #expect(result.exitStatus == 0)
    #expect(result.standardOutput.count == 300_000)
    #expect(result.standardError.count == 300_000)
}

@Test func returnsNonZeroExitWithMessage() throws {
    let result = try CommandRunner.runBlocking(shell, arguments: ["-c", "echo bad >&2; exit 3"])
    #expect(result.exitStatus == 3)
    #expect(result.errorText == "bad\n")
}

@Test func timesOutSlowCommand() async {
    let start = Date()
    await #expect(throws: CommandRunnerError.timedOut(command: "sleep", seconds: 0.3)) {
        try await CommandRunner.run(URL(fileURLWithPath: "/bin/sleep"), arguments: ["20"], timeout: 0.3)
    }
    #expect(Date().timeIntervalSince(start) < 5)
}

@Test func killsCommandThatIgnoresTerminate() {
    let start = Date()
    #expect(throws: CommandRunnerError.self) {
        try CommandRunner.runBlocking(shell, arguments: ["-c", "trap '' TERM; while :; do :; done"], timeout: 0.3)
    }
    #expect(Date().timeIntervalSince(start) < 5)
}

@Test func doesNotWaitForBackgroundChildHoldingThePipe() throws {
    let result = try CommandRunner.runBlocking(shell, arguments: ["-c", "sleep 3 & echo done"])
    #expect(result.outputText == "done\n")
}

@MainActor @Test func blockingRunWorksOnMainThread() throws {
    let result = try CommandRunner.runBlocking(URL(fileURLWithPath: "/bin/echo"), arguments: ["main"])
    #expect(result.outputText == "main\n")
}

@Test func missingExecutableThrows() {
    #expect(throws: (any Error).self) {
        try CommandRunner.runBlocking(URL(fileURLWithPath: "/nonexistent/tool"))
    }
}
