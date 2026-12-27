import CoolChargeCore
import Foundation
import Testing
@testable import CoolCharge

@MainActor
struct StartTemperatureTests {
    @Test func aLowerStartTemperatureKeepsThePauseUntilItIsReached() async throws {
        let rig = try Rig(percentage: 50, temperature: 28)
        rig.model.resumeTemperature = 30
        await rig.cycle()
        rig.set(temperature: 36)
        await rig.cycle()
        #expect(rig.batt.limit == 50)
        for _ in 0..<3 {
            rig.advance(200); rig.set(temperature: 32)
            await rig.cycle()
        }
        #expect(rig.batt.limit == 50)
        for _ in 0..<2 {
            rig.advance(60); rig.set(temperature: 30)
            await rig.cycle()
        }
        #expect(rig.batt.limit == 80)
    }

    @Test func aWarmRoomCannotBlockChargingForever() async throws {
        let rig = try Rig(percentage: 50, temperature: 36)
        rig.model.resumeTemperature = 29
        await rig.cycle()
        rig.advance(19 * 60); rig.set(temperature: 32)
        await rig.cycle()
        rig.advance(30); rig.set(temperature: 32)
        await rig.cycle()
        #expect(rig.batt.limit == 50)
        for _ in 0..<2 {
            rig.advance(60); rig.set(temperature: 32)
            await rig.cycle()
        }
        #expect(rig.batt.limit == 80)
    }

    @Test func afterTheLongestWaitAHotBatteryStillWaits() async throws {
        let rig = try Rig(percentage: 50, temperature: 36)
        rig.model.resumeTemperature = 29
        await rig.cycle()
        for _ in 0..<4 {
            rig.advance(1_200); rig.set(temperature: 34)
            await rig.cycle()
        }
        #expect(rig.batt.limit == 50)
    }

    @Test(arguments: [(33.0, 50), (30.0, 80)])
    func plugInWaitsOnlyForAWarmBattery(temperature: Double, limit: Int) async throws {
        let rig = try Rig(percentage: 50, temperature: temperature)
        rig.model.resumeTemperature = 30
        rig.battery.connect(false)
        await rig.cycle()
        await rig.cycle()
        rig.battery.connect(true)
        await rig.cycle()
        #expect(rig.batt.limit == limit)
    }

    @Test func rushIgnoresTheStartTemperature() async throws {
        let rig = try Rig(percentage: 50, temperature: 34)
        rig.model.resumeTemperature = 30
        rig.battery.connect(false)
        await rig.cycle()
        rig.model.rush(to: 100)
        rig.battery.connect(true)
        await rig.cycle()
        rig.advance(60); rig.set(temperature: 34)
        await rig.cycle()
        #expect(rig.batt.limit == 100)
    }

    @Test func theStartStaysBelowThePauseTemperature() async throws {
        let rig = try Rig(percentage: 50, temperature: 28)
        #expect(rig.model.resumeTemperature == 33)
        rig.model.temperatureLimit = 38
        #expect(rig.model.resumeTemperature == 36)
        rig.model.resumeTemperature = 32
        rig.model.temperatureLimit = 31
        #expect(rig.model.resumeTemperature == 29)
        rig.model.temperatureLimit = 35
        #expect(rig.model.resumeTemperature == 32)
    }
}
