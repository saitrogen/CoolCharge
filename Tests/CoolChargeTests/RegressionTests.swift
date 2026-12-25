import CoolChargeCore
import Foundation
import Testing
@testable import CoolCharge

final class FlakyBackend: ChargeBackend, @unchecked Sendable {
    var limit = 100
    var failStatus = false
    let executableURL: URL? = URL(fileURLWithPath: "/simulated/batt")
    func setLimit(_ p: Int) async throws { limit = p }
    func setLimitBlocking(_ p: Int) throws { limit = p }
    func readStatus() async throws -> BattStatus {
        if failStatus { throw BattClientError.commandFailed("timeout") }
        return BattStatus(controlMode: .firmware, upperLimit: limit)
    }
}

@MainActor
struct RegressionTests {
    final class Clock { var date = Date(timeIntervalSince1970: 1_800_000_000) }
    let clock = Clock()
    let batt = FlakyBackend()

    func make(_ pct: Int, _ temp: Double, connected: Bool = true) throws -> (AppModel, FakeBattery) {
        let name = "CoolChargeTests.\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: FileManager.default.temporaryDirectory.appendingPathComponent(name).path))
        d.set(true, forKey: "appleSettingsConfirmed")
        let battery = FakeBattery(BatteryReading(percentage: pct, temperatureCelsius: temp, isConnected: connected,
            isCharging: connected, cycleCount: 1, sampleDate: clock.date))
        let model = AppModel(defaults: d, reader: battery, batt: batt,
            historyURL: FileManager.default.temporaryDirectory.appendingPathComponent("\(name)/h.jsonl"),
            inspectApplePolicy: { .clear }, now: { [clock] in clock.date }, startsAutomatically: false)
        return (model, battery)
    }

    @Test func sleepingUnpluggedStillLimitsTheStep() async throws {
        let (model, _) = try make(40, 36, connected: false)
        await model.performRefresh()
        model.prepareForSleep()
        #expect(batt.limit <= 43)
    }

    @Test func oneFailedStatusKeepsManualHold() async throws {
        let (model, _) = try make(50, 30)
        await model.performRefresh()
        model.select(.adapterOnly)
        try await Task.sleep(for: .milliseconds(200))
        #expect(batt.limit == 50)
        batt.failStatus = true; clock.date += 61
        await model.performRefresh()
        batt.failStatus = false; clock.date += 61
        await model.performRefresh()
        #expect(batt.limit == 50)
    }

    @Test func oneFailedStatusKeepsWarmCoolingHold() async throws {
        let (model, battery) = try make(50, 36)
        await model.performRefresh()
        #expect(batt.limit == 50)
        battery.set(temperature: 34, sampleDate: clock.date)
        batt.failStatus = true; clock.date += 61
        await model.performRefresh()
        batt.failStatus = false; clock.date += 61
        await model.performRefresh()
        #expect(batt.limit == 50)
    }

    @Test func clockSetBackDoesNotExtendHold() async throws {
        let (model, battery) = try make(50, 36)
        await model.performRefresh()
        clock.date -= 86_400
        for _ in 0..<10 {
            clock.date += 61
            battery.set(temperature: 30, sampleDate: clock.date)
            await model.performRefresh(forceReadinessCheck: true)
        }
        #expect(batt.limit == 80)
    }
}
