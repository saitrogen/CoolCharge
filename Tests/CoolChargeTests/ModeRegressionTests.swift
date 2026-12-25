import CoolChargeCore
import Foundation
import Testing
@testable import CoolCharge

@MainActor
struct ModeRegressionTests {
    private func settle() async throws { try await Task.sleep(for: .milliseconds(150)) }

    @Test func rushButtonAboveRememberedTarget() async throws {
        let rig = try Rig(percentage: 85, temperature: 37)
        rig.model.targetPercentage = 90
        rig.model.rush(to: 80) // remembered choice (nothing sent yet: no reading)
        await rig.cycle()
        rig.model.select(.rush)
        try await settle()
        await rig.cycle()
        #expect(rig.model.panelMode == .rush)
        #expect(rig.batt.limit >= 90)
    }

    @Test func fullRushExpiresAcrossSleep() async throws {
        let rig = try Rig(percentage: 60, temperature: 30)
        await rig.cycle()
        rig.model.select(.rush); try await settle()
        rig.advance(3_600); rig.set(percentage: 100)
        await rig.cycle()
        rig.model.prepareForSleep()
        rig.advance(8 * 3_600) // background wake, sensor not refreshed
        await rig.cycle()
        #expect(rig.batt.limit == 80)
    }

    /// Choosing Rush, closing the lid and then plugging in is a clear request.
    @Test func armedRushStartsAsleepOnlyWithAFreshReading() async throws {
        let rig = try Rig(percentage: 40, temperature: 30)
        rig.battery.connect(false)
        await rig.cycle()
        rig.model.rush(to: 100)
        rig.model.prepareForSleep()
        rig.advance(3_600); rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit <= 43)
        rig.set(temperature: 30)
        await rig.cycle()
        #expect(rig.batt.limit == 100)
    }

    @Test func aLoosePlugDoesNotCancelARush() async throws {
        let rig = try Rig(percentage: 60, temperature: 37)
        await rig.cycle()
        rig.model.rush(to: 100); try await settle()
        rig.battery.connect(false)
        await rig.cycle()
        #expect(rig.batt.limit == 80)
        rig.advance(20); rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit == 100)

        rig.battery.connect(false)
        await rig.cycle()
        rig.advance(600); rig.set(); rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit == 60)
        #expect(rig.model.panelMode == .automatic)
    }

    @Test func pluggedHoursIgnoreALongSilence() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let s = HistorySample(date: now - 48 * 3_600, percentage: 80, temperature: 30, isConnected: true, isCharging: false, limit: 35, isPaused: false)
        var t = s; t.date = now; t.percentage = 30
        #expect(HistorySample.connectedDuration([s, t], now: now) < 6 * 3_600)
    }

    @Test func slowRushForecast() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reading = BatteryReading(percentage: 20, temperatureCelsius: 30, isConnected: true, isCharging: true, cycleCount: 1)
        let f = ChargeForecast.make(samples: [], reading: reading, mode: .override(target: 100),
            plan: ChargePlan(effectiveTarget: 80, phase: .standard), fullTarget: 80, percentPerHour: nil,
            rushPercentPerHour: 10, minimumHoldDuration: 300, resumeTemperature: 33, now: now)
        #expect(f.expectedLevel(at: f.domain.upperBound) == 60)
    }
}
