import Foundation
import Testing
@testable import CoolChargeCore

struct ChargePolicyTests {
    private let policy = ChargePolicy(
        targetPercentage: 80,
        temperatureLimit: 35,
        resumeTemperatureDelta: 2,
        minimumHoldDuration: 300,
        requiredCoolReadings: 2
    )

    @Test func hotBatteryEntersThermalHoldAtCurrentLevel() {
        let now = Date(timeIntervalSince1970: 1_000)
        let decision = policy.evaluate(reading: reading(percent: 52, temperature: 35), mode: .automatic, now: now)

        #expect(decision == PolicyDecision(
            mode: .thermalHold(since: now, heldAt: 52, coolReadings: 0),
            command: .hold(at: 52)
        ))
    }

    @Test func thermalHoldDoesNotResumeBeforeFiveMinutes() {
        let start = Date(timeIntervalSince1970: 1_000)
        let decision = policy.evaluate(
            reading: reading(percent: 52, temperature: 33),
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 1),
            now: start.addingTimeInterval(299)
        )

        #expect(decision == PolicyDecision(
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 2),
            command: .none
        ))
    }

    @Test func thermalHoldDoesNotResumeInsideHysteresisBand() {
        let start = Date(timeIntervalSince1970: 1_000)
        let decision = policy.evaluate(
            reading: reading(percent: 52, temperature: 34),
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 1),
            now: start.addingTimeInterval(300)
        )

        #expect(decision == PolicyDecision(
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 0),
            command: .none
        ))
    }

    @Test func thermalHoldRequiresTwoConsecutiveCoolReadings() {
        let start = Date(timeIntervalSince1970: 1_000)
        let first = policy.evaluate(
            reading: reading(percent: 52, temperature: 33),
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 0),
            now: start.addingTimeInterval(300)
        )

        #expect(first == PolicyDecision(
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 1),
            command: .none
        ))

        let second = policy.evaluate(
            reading: reading(percent: 52, temperature: 32.9),
            mode: first.mode,
            now: start.addingTimeInterval(315)
        )

        #expect(second == PolicyDecision(mode: .automatic, command: .charge(to: 80)))
    }

    @Test func warmerReadingResetsCoolConfirmation() {
        let start = Date(timeIntervalSince1970: 1_000)
        let decision = policy.evaluate(
            reading: reading(percent: 52, temperature: 33.5),
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 1),
            now: start.addingTimeInterval(315)
        )

        #expect(decision == PolicyDecision(
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 0),
            command: .none
        ))
    }

    @Test func manualHoldStaysHeldEvenAfterCooling() {
        let decision = policy.evaluate(
            reading: reading(percent: 60, temperature: 30),
            mode: .manualHold(heldAt: 60)
        )

        #expect(decision == PolicyDecision(mode: .manualHold(heldAt: 60), command: .none))
    }

    @Test func overrideContinuesChargingWhileHot() {
        let decision = policy.evaluate(
            reading: reading(percent: 45, temperature: 42),
            mode: .override(target: 80)
        )

        #expect(decision == PolicyDecision(mode: .override(target: 80), command: .none))
    }

    @Test func aFullRushIsKeptUntilTheUserLeaves() {
        let done = policy.evaluate(
            reading: reading(percent: 100, temperature: 42), mode: .override(target: 100), now: Date(timeIntervalSince1970: 0)
        )
        #expect(done == PolicyDecision(
            mode: .overrideDone(target: 100, since: Date(timeIntervalSince1970: 0)), command: .charge(to: 100)
        ))
        let normal = PolicyDecision(mode: .automatic, command: .charge(to: 80))
        let at = { (hours: Double, connected: Bool) in
            policy.evaluate(
                reading: reading(percent: 100, temperature: 30, isConnected: connected), mode: done.mode,
                now: Date(timeIntervalSince1970: hours * 3_600)
            )
        }
        #expect(at(2.9, true) == PolicyDecision(mode: done.mode, command: .none))
        #expect(at(3, true) == normal)
        #expect(at(1, false) == normal)
    }

    @Test func aRushToTheNormalTargetEndsThere() {
        #expect(policy.evaluate(reading: reading(percent: 80, temperature: 42), mode: .override(target: 80))
            == PolicyDecision(mode: .automatic, command: .charge(to: 80)))
    }

    @Test func resumeAutomaticAboveTargetRestoresTargetEvenWhenHot() {
        let decision = policy.resumeAutomatic(
            reading: reading(percent: 90, temperature: 42)
        )

        #expect(decision == PolicyDecision(mode: .automatic, command: .charge(to: 80)))
    }

    @Test func disconnectRestoresNormalTarget() {
        let decision = policy.evaluate(
            reading: reading(percent: 60, temperature: 30, isConnected: false),
            mode: .manualHold(heldAt: 60)
        )

        #expect(decision == PolicyDecision(mode: .automatic, command: .charge(to: 80)))
    }

    @Test func readingSampleDateDefaultsToNil() {
        #expect(reading(percent: 50, temperature: 30).sampleDate == nil)
    }

    @Test(arguments: [(7, 13), (12, 13), (13, 13), (52, 52)])
    func holdLevelsNeverGoBelowBackendMinimum(percent: Int, limit: Int) {
        let now = Date(timeIntervalSince1970: 1_000)

        #expect(ChargePolicy.minimumLimit == 13)
        #expect(policy.enterManualHold(reading: reading(percent: percent, temperature: 30)).command == .hold(at: limit))
        #expect(policy.evaluate(reading: reading(percent: percent, temperature: 40), mode: .automatic, now: now).command == .hold(at: limit))
        #expect(policy.resumeAutomatic(reading: reading(percent: percent, temperature: 40), now: now).command == .hold(at: limit))
    }

    @Test(arguments: [33.0, 34.0])
    func repeatedSampleNeitherCountsNorResetsCoolReadings(temperature: Double) {
        let start = Date(timeIntervalSince1970: 1_000)
        let mode = ControlMode.thermalHold(since: start, heldAt: 52, coolReadings: 1)
        let decision = policy.evaluate(
            reading: reading(percent: 52, temperature: temperature),
            mode: mode,
            now: start.addingTimeInterval(600),
            isNewSample: false
        )

        #expect(decision == PolicyDecision(mode: mode, command: .none))
    }

    @Test func confirmedCoolingResumesOnRepeatedSampleOnceMinimumHoldEnds() {
        let start = Date(timeIntervalSince1970: 1_000)
        let decision = policy.evaluate(
            reading: reading(percent: 52, temperature: 32),
            mode: .thermalHold(since: start, heldAt: 52, coolReadings: 2),
            now: start.addingTimeInterval(300),
            isNewSample: false
        )

        #expect(decision == PolicyDecision(mode: .automatic, command: .charge(to: 80)))
    }

    @Test(arguments: [
        (ControlMode.thermalHold(since: .distantPast, heldAt: 52, coolReadings: 0), 60, 30.0, true, 52),
        (ControlMode.manualHold(heldAt: 7), 7, 30.0, true, 13),
        (ControlMode.override(target: 100), 50, 42.0, true, 100),
        (ControlMode.automatic, 50, 42.0, false, 50),
        (ControlMode.automatic, 50, 30.0, false, 53),
        (ControlMode.automatic, 50, 35.0, true, 50),
        (ControlMode.automatic, 7, 40.0, true, 13),
        (ControlMode.automatic, 50, 30.0, true, 53),
        (ControlMode.automatic, 78, 30.0, true, 80),
        (ControlMode.automatic, 5, 30.0, true, 13),
        (ControlMode.automatic, 80, 42.0, true, 80),
        (ControlMode.automatic, 90, 42.0, true, 80),
    ])
    func unattendedLimitIsSafeWithoutTemperatureMonitoring(
        mode: ControlMode, percent: Int, temperature: Double, isConnected: Bool, limit: Int
    ) {
        #expect(policy.unattendedLimit(
            reading: reading(percent: percent, temperature: temperature, isConnected: isConnected),
            mode: mode,
            target: 80
        ) == limit)
    }

    private func reading(
        percent: Int,
        temperature: Double,
        isConnected: Bool = true
    ) -> BatteryReading {
        BatteryReading(
            percentage: percent,
            temperatureCelsius: temperature,
            isConnected: isConnected,
            isCharging: true,
            cycleCount: 17
        )
    }
}

struct UnattendedStepTests {
    @Test func nativeControlNeedsALargerStepToStartCharging() {
        let reading = BatteryReading(
            percentage: 50, temperatureCelsius: 25, isConnected: true, isCharging: true, cycleCount: 1
        )
        let policy = ChargePolicy()
        let native = ChargePolicy.unattendedStep(nativeControl: true)
        #expect(policy.unattendedLimit(reading: reading, mode: .automatic, target: 80) == 53)
        #expect(policy.unattendedLimit(reading: reading, mode: .automatic, target: 80, step: native) == 56)
    }
}
