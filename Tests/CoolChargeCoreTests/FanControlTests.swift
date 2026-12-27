import Foundation
import Testing
@testable import CoolChargeCore

struct FanControlTests {
    @Test(arguments: [
        (ControlMode.automatic, true, 60, Int?.some(60)), (.manualHold(heldAt: 60), true, 60, 60),
        (.thermalHold(since: .distantPast, heldAt: 60, coolReadings: 0), true, 60, 60),
        (.override(target: 100), true, 60, 90), (.automatic, false, 60, nil), (.automatic, true, 30, nil)
    ])
    func theChosenSpeedAppliesInEveryModeOnWallPower(mode: ControlMode, isConnected: Bool, chosen: Int, level: Int?) {
        let cool = BatteryReading(percentage: 65, temperatureCelsius: 25, isConnected: isConnected, isCharging: false, cycleCount: 1)
        #expect(FanPolicy.level(reading: cool, mode: mode, level: chosen, rushLevel: 90) == level)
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
