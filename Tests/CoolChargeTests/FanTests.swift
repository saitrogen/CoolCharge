import CoolChargeCore
import Foundation
import Testing
@testable import CoolCharge

final class FakeFans: FanBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Int?
    private var installed = true
    private var works = true
    let hasFans = true
    var isInstalled: Bool { lock.withLock { installed } }
    var level: Int? { lock.withLock { current } }
    func fail() { lock.withLock { works = false } }
    func speed() -> Double? { 2_300 }
    func send(level: Int?) async throws -> FanStatus {
        lock.withLock {
            current = works ? level : nil
            return FanStatus(level: current, isWorking: works)
        }
    }
    func sendBlocking(level: Int?) throws { lock.withLock { current = level } }
    func install() async throws { lock.withLock { installed = true } }
    func remove() async throws { lock.withLock { installed = false; current = nil } }
}

@MainActor
struct FanTests {
    @Test func chargingAndCoolingUseTheChosenSpeed() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        rig.model.fanLevel = 50
        await rig.cycle()
        #expect(rig.fans.level == 50)
        rig.set(temperature: 36)
        await rig.cycle()
        #expect(rig.batt.limit == 50)
        #expect(rig.fans.level == 50)
    }

    @Test func rushIsFullSpeedAndCanBeMadeQuiet() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.model.rush(to: 100)
        try await Task.sleep(for: .milliseconds(150))
        await rig.cycle()
        #expect(rig.fans.level == 100)
        rig.model.currentFanLevel = 30
        rig.model.fanLevelChanged()
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.fans.level == nil)
        #expect(rig.model.fanLevel == 40)
    }

    @Test func batterySleepAndQuitGiveTheFansBack() async throws {
        let rig = try Rig(percentage: 50, temperature: 36)
        await rig.cycle()
        #expect(rig.fans.level == 40)
        rig.model.prepareForSleep()
        #expect(rig.fans.level == nil)
        rig.advance(60); rig.set(temperature: 36)
        await rig.cycle()  // a background wake
        #expect(rig.fans.level == nil)
        rig.model.finishSleep()
        await rig.cycle()
        #expect(rig.fans.level == 40)
        rig.battery.connect(false)
        await rig.cycle()
        #expect(rig.fans.level == nil)
        rig.battery.connect(true)
        await rig.cycle()
        rig.model.restoreTargetBeforeQuit()
        #expect(rig.fans.level == nil)
    }

    @Test func aRefusedSpeedIsReportedAndRemovalStops() async throws {
        let rig = try Rig(percentage: 50, temperature: 36)
        rig.fans.fail()
        await rig.cycle()
        #expect(!rig.model.fans.isReady)
        await rig.model.fans.remove()
        #expect(rig.model.fans.state == .notInstalled)
    }

    @Test func theInstallScriptIsValidShell() throws {
        let script = FanClient.installScript(source: "/Applications/Cool'Charge $(x).app/fan", owner: 501)
        let check = try CommandRunner.runBlocking(URL(fileURLWithPath: "/bin/sh"), arguments: ["-n", "-c", script])
        #expect(check.exitStatus == 0)
        #expect(script.contains("'/Applications/Cool'\\''Charge $(x).app/fan'"))
    }
}
