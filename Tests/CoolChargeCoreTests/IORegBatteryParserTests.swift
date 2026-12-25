import Foundation
import Testing
@testable import CoolChargeCore

// Trimmed ioreg output. Serial numbers and device identifiers are omitted.
private let fixture = """
+-o AppleSmartBattery  <class AppleSmartBattery>
    {
      "BatteryData" = {"UpdateTime"=1111111111,"DesignCapacity"=6075}
      "CurrentCapacity" = 80
      "Temperature" = 3032
      "CycleCount" = 42
      "ExternalConnected" = Yes
      "IsCharging" = No
      "Amperage" = 18446744073709551198
      "Voltage" = 11650
      "AdapterDetails" = {"Watts"=67}
      "UpdateTime" = 1798190454
      "PowerTelemetryData" = {"SystemPowerIn"=12500,"SystemLoad"=9000,"UpdateTime"=2222222222}
      "AppleRawCurrentCapacity" = 4800
      "AppleRawMaxCapacity" = 6120
      "DesignCapacity" = 6075
    }
"""

@Test func parsesIORegFixture() throws {
    let reading = try #require(IORegBatteryParser.reading(from: fixture))
    #expect(reading.percentage == 80)
    #expect(abs(reading.temperatureCelsius - 30.05) < 0.001)
    #expect(reading.isConnected)
    #expect(!reading.isCharging)
    #expect(reading.batteryCurrentMilliamps == -418)
    #expect(reading.adapterRatedWatts == 67)
    #expect(reading.adapterInputWatts == 12.5)
    #expect(reading.fullCapacityMilliampHours == 6120)
    #expect(reading.sampleDate == Date(timeIntervalSince1970: 1_798_190_454))
}

@Test func ignoresNestedUpdateTime() throws {
    let text = fixture.replacingOccurrences(of: "  \"UpdateTime\" = 1798190454\n", with: "")
    let reading = try #require(IORegBatteryParser.reading(from: text))
    #expect(reading.sampleDate == nil)
}

@Test func rejectsIncompleteIORegOutput() {
    #expect(IORegBatteryParser.reading(from: "\"CurrentCapacity\" = 80") == nil)
}
