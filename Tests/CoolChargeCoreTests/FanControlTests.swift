import Foundation
import Testing
@testable import CoolChargeCore

struct FanControlTests {
    @Test(arguments: [(29.0, false, false), (34, false, true), (32, false, false), (32, true, true), (31, true, false)])
    func aRestingBatteryIsCooledOnlyWhileWarm(temperature: Double, isRunning: Bool, runs: Bool) {
        let reading = BatteryReading(percentage: 80, temperatureCelsius: temperature, isConnected: true, isCharging: false, cycleCount: 1)
        let level = FanPolicy.level(reading: reading, mode: .automatic, level: 60, rushLevel: 100, coolTemperature: 33, isRunning: isRunning)
        #expect((level != nil) == runs)
    }

    @Test(arguments: [(Int?.none, Double?.some(99), Int?.none), (40, nil, nil), (40, 60, 40), (40, 95, 50), (40, 110, 100), (100, 50, 100)])
    func aHotChipRaisesTheSpeed(requested: Int?, chip: Double?, level: Int?) {
        #expect(FanGuard.level(requested: requested, chipTemperature: chip) == level)
    }

    @Test func onlyValidRequestsAreAccepted() {
        #expect(FanProtocol.parse("set 60\n") == .some(60))
        #expect(FanProtocol.parse("auto\n") == .some(nil))
        for bad in ["", "set", "set 0", "set 29", "set 101", "set -5", "set 60 1", "stop", "set 6e1"] {
            #expect(FanProtocol.parse(bad) == nil, "\(bad)")
        }
    }

    @Test func statusRoundTrips() {
        for status in [FanStatus(level: 60, isWorking: true), FanStatus(level: nil, isWorking: false)] {
            #expect(FanStatus(line: status.line) == status)
        }
        #expect(FanStatus(line: "hello") == nil)
    }

    @Test func speedStaysInTheRangeOfTheFan() {
        #expect(FanGuard.speed(level: 100, minimum: 1_200, maximum: 5_800) == 5_800)
        #expect(FanGuard.speed(level: 200, minimum: 1_200, maximum: 5_800) == 5_800)
        #expect(FanGuard.speed(level: 50, minimum: 1_200, maximum: 5_800) == 3_500)
    }
}
