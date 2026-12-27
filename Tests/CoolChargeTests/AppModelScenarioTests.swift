import CoolChargeCore
import Foundation
import Testing
@testable import CoolCharge

/// Full app scenarios against a simulated battery and backend.
@MainActor
struct AppModelScenarioTests {
    @Test func hotBatteryPausesThenResumesAfterCooling() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        #expect(rig.batt.limit == 80)

        rig.set(percentage: 52, temperature: 36)
        await rig.cycle()
        #expect(rig.batt.limit == 52)

        rig.advance(301); rig.set(temperature: 32)
        await rig.cycle()
        #expect(rig.batt.limit == 52)
        rig.advance(60); rig.set(temperature: 32)
        await rig.cycle()
        #expect(rig.batt.limit == 80)
    }

    @Test func oneSampleReadTwiceIsNotTwoCoolReadings() async throws {
        let rig = try Rig(percentage: 50, temperature: 36)
        await rig.cycle()
        rig.advance(301); rig.set(temperature: 32)
        await rig.cycle()
        await rig.cycle()
        await rig.cycle()
        #expect(rig.batt.limit == 50)
    }

    @Test func lowBatteryHeatPauseUsesALimitTheBackendAccepts() async throws {
        let rig = try Rig(percentage: 11, temperature: 37)
        await rig.cycle()
        #expect(rig.batt.limit == 13)
        #expect(rig.batt.rejected == 0)
    }

    @Test func sleepAllowsOnlyASmallStepAndWakeRestoresTheTarget() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.model.prepareForSleep()
        #expect(rig.batt.limit == 53)

        rig.model.finishSleep()
        await rig.cycle()
        #expect(rig.batt.limit == 80)
    }

    @Test func backgroundWakeWithAnOldReadingChangesNothing() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.model.prepareForSleep()
        rig.advance(900); rig.battery.set(percentage: 53)  // sample date is still from before sleep
        await rig.cycle()
        #expect(rig.batt.limit == 53)

        rig.set(percentage: 53, temperature: 31)  // the sensor refreshed
        await rig.cycle()
        #expect(rig.batt.limit == 56)
    }

    @Test func backgroundWakeWithAHotBatteryHolds() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.model.prepareForSleep()
        rig.advance(120); rig.set(percentage: 52, temperature: 36)
        await rig.cycle()
        #expect(rig.batt.limit == 52)
        // Still asleep and cool again: a small step, never the full target.
        rig.advance(301); rig.set(temperature: 31)
        await rig.cycle()
        rig.advance(60); rig.set(temperature: 31)
        await rig.cycle()
        #expect(rig.batt.limit == 55)
    }

    @Test func quitDuringACoolingHoldRestoresTheTarget() async throws {
        let rig = try Rig(percentage: 55, temperature: 37)
        await rig.cycle()
        #expect(rig.batt.limit == 55)
        rig.model.restoreTargetBeforeQuit()
        #expect(rig.batt.limit == 80)
    }

    @Test func aLimitChangedByAnotherProgramIsCorrected() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.batt.changeFromOutside(to: 100)
        rig.advance(61)
        await rig.cycle()
        #expect(rig.batt.limit == 80)
    }

    @Test func deskModeRestsWithoutForcingADischarge() async throws {
        let rig = try Rig(percentage: 72, temperature: 30)
        rig.model.deskModeEnabled = true
        await rig.cycle()
        #expect(rig.batt.limit == 72)
        rig.set(percentage: 45)
        await rig.cycle()
        #expect(rig.batt.limit == 60)
    }

    @Test func applePolicyIsAConflictOnlyWhenBattDidNotCreateIt() async throws {
        let conflict = try Rig(percentage: 50, temperature: 30, applePolicy: .active(policyCount: 1))
        await conflict.cycle()
        #expect(!conflict.model.chargeControlReady)
        #expect(conflict.batt.limit == 100)

        let native = try Rig(
            percentage: 50, temperature: 30, applePolicy: .active(policyCount: 1), controlMode: .native
        )
        await native.cycle()
        #expect(native.model.chargeControlReady)
        native.model.prepareForSleep()
        #expect(native.batt.limit == 56)
    }
}

@MainActor
final class Rig {
    let model: AppModel
    let battery: FakeBattery
    let batt: FakeBackend
    let fans: FakeFans
    private let clock = Clock()

    init(
        percentage: Int,
        temperature: Double,
        applePolicy: AppleChargingPolicyStatus = .clear,
        controlMode: BattStatus.ControlMode = .firmware
    ) throws {
        let name = "CoolChargeTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: FileManager.default.temporaryDirectory.appendingPathComponent(name).path))
        defaults.set(true, forKey: "appleSettingsConfirmed")
        battery = FakeBattery(BatteryReading(
            percentage: percentage, temperatureCelsius: temperature, isConnected: true,
            isCharging: true, cycleCount: 10, sampleDate: clock.date
        ))
        batt = FakeBackend(controlMode: controlMode)
        fans = FakeFans()
        model = AppModel(
            defaults: defaults,
            reader: battery,
            batt: batt,
            fanBackend: fans,
            historyURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(name)/history.jsonl"),
            inspectApplePolicy: { applePolicy },
            now: { [clock] in clock.date },
            startsAutomatically: false
        )
    }

    func cycle() async { await model.performRefresh() }
    func advance(_ seconds: TimeInterval) { clock.date.addTimeInterval(seconds) }
    func set(percentage: Int? = nil, temperature: Double? = nil) {
        battery.set(percentage: percentage, temperature: temperature, sampleDate: clock.date)
    }

    final class Clock { var date = Date(timeIntervalSince1970: 1_800_000_000) }
}

final class FakeBattery: TelemetrySource, @unchecked Sendable {
    private let lock = NSLock()
    private var reading: BatteryReading
    init(_ reading: BatteryReading) { self.reading = reading }
    private var isFailing = false
    func connect(_ value: Bool) { lock.withLock { reading.isConnected = value; reading.isCharging = value } }
    func fail(_ value: Bool) { lock.withLock { isFailing = value } }
    func read() async throws -> BatteryReading {
        try lock.withLock {
            if isFailing { throw BatteryReaderError.incompleteReading }
            return reading
        }
    }
    func set(percentage: Int? = nil, temperature: Double? = nil, sampleDate: Date? = nil) {
        lock.withLock {
            if let percentage { reading.percentage = percentage }
            if let temperature { reading.temperatureCelsius = temperature }
            if let sampleDate { reading.sampleDate = sampleDate }
        }
    }
}

/// Rejects 10-12% like the real backend.
final class FakeBackend: ChargeBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var currentLimit = 100
    private var rejections = 0
    let controlMode: BattStatus.ControlMode
    let executableURL: URL? = URL(fileURLWithPath: "/simulated/batt")
    init(controlMode: BattStatus.ControlMode) { self.controlMode = controlMode }
    var limit: Int { lock.withLock { currentLimit } }
    var rejected: Int { lock.withLock { rejections } }
    func changeFromOutside(to value: Int) { lock.withLock { currentLimit = value } }
    func setLimit(_ percentage: Int) async throws { try setLimitBlocking(percentage) }
    func setLimitBlocking(_ percentage: Int) throws {
        try lock.withLock {
            guard percentage >= 13 else { rejections += 1; throw BattClientError.commandFailed("limit too low") }
            currentLimit = percentage
        }
    }
    func readStatus() async throws -> BattStatus { BattStatus(controlMode: controlMode, upperLimit: limit) }
}

@MainActor
struct PanelModeTests {
    private func settle() async throws { try await Task.sleep(for: .milliseconds(150)) }

    @Test func rushIgnoresHeatAndStaysFullUntilUnplugged() async throws {
        let rig = try Rig(percentage: 60, temperature: 37)
        await rig.cycle()
        #expect(rig.batt.limit == 60)
        rig.model.select(.rush)
        try await settle()
        #expect(rig.batt.limit == 100)
        #expect(rig.model.panelMode == .rush)

        rig.advance(3_600); rig.set(percentage: 100, temperature: 38)
        await rig.cycle()
        rig.advance(600); rig.set(percentage: 100)
        await rig.cycle()
        #expect(rig.batt.limit == 100)
        #expect(rig.model.panelMode == .rush)

        rig.battery.connect(false)
        await rig.cycle()
        #expect(rig.batt.limit == 80)
        #expect(rig.model.panelMode == .automatic)
    }

    @Test func aChoiceOnBatteryStartsWithTheCharger() async throws {
        let rig = try Rig(percentage: 40, temperature: 37)
        rig.battery.connect(false)
        await rig.cycle()
        rig.model.rush(to: 100)
        #expect(rig.model.panelMode == .rush)
        #expect(rig.batt.limit == 80)
        rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit == 100)
        #expect(rig.model.armedAction == nil)
    }

    @Test func anOldChoiceIsForgotten() async throws {
        let rig = try Rig(percentage: 40, temperature: 30)
        rig.battery.connect(false)
        await rig.cycle()
        rig.model.rush(to: 100)
        rig.advance(13 * 3_600); rig.set(); rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit == 80)
        #expect(rig.model.panelMode == .automatic)
    }

    @Test func modesSwitchCleanly() async throws {
        let rig = try Rig(percentage: 50, temperature: 30)
        await rig.cycle()
        rig.model.select(.adapterOnly)
        try await settle()
        #expect(rig.batt.limit == 50)
        rig.model.select(.desk)
        try await settle()
        #expect(rig.batt.limit == 60)
        #expect(rig.model.panelMode == .desk)
        rig.model.select(.automatic)
        try await settle()
        #expect(rig.batt.limit == 80)
        #expect(rig.model.panelMode == .automatic)
    }
}

@MainActor
struct PanelStateTests {
    @Test func aFailedReadingShowsAProblemOnlyUntilTheNextGoodOne() async throws {
        let rig = try Rig(percentage: 50, temperature: 30, applePolicy: .active(policyCount: 1))
        rig.battery.fail(true)
        await rig.cycle()
        #expect(rig.model.problem != nil)
        rig.battery.fail(false)
        await rig.cycle()
        #expect(rig.model.problem == nil)
        #expect(rig.model.forecast?.future.isEmpty == true)
    }
}
