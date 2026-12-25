import Foundation

/// Parses `ioreg -r -n AppleSmartBattery -d 1` output.
public enum IORegBatteryParser {
    /// Returns nil if the charge, temperature or cycle count is missing.
    public static func reading(from text: String) -> BatteryReading? {
        guard
            let percentage = integer(named: "CurrentCapacity", in: text),
            let rawTemperature = integer(named: "Temperature", in: text),
            let cycleCount = integer(named: "CycleCount", in: text)
        else { return nil }

        let isConnected = boolean(named: "ExternalConnected", in: text)

        return BatteryReading(
            percentage: percentage,
            temperatureCelsius: Double(rawTemperature) / 10 - 273.15,
            isConnected: isConnected,
            isCharging: boolean(named: "IsCharging", in: text),
            cycleCount: cycleCount,
            batteryCurrentMilliamps: signedInteger(named: "Amperage", in: text) ?? 0,
            batteryVoltageVolts: Double(integer(named: "Voltage", in: text) ?? 0) / 1_000,
            adapterInputWatts: Double(integer(named: "SystemPowerIn", in: text) ?? 0) / 1_000,
            adapterRatedWatts: isConnected
                ? BatteryTelemetry.integer(named: "Watts", inDictionaryNamed: "AdapterDetails", from: text) ?? 0
                : 0,
            systemLoadWatts: Double(integer(named: "SystemLoad", in: text) ?? 0) / 1_000,
            currentCapacityMilliampHours: integer(named: "AppleRawCurrentCapacity", in: text) ?? 0,
            fullCapacityMilliampHours: integer(named: "AppleRawMaxCapacity", in: text) ?? 0,
            designCapacityMilliampHours: integer(named: "DesignCapacity", in: text) ?? 0,
            sampleDate: sampleDate(in: text)
        )
    }

    /// "UpdateTime" also occurs inside nested dictionaries, which ioreg prints
    /// on one line. Only a property that starts its own line is top-level.
    private static func sampleDate(in text: String) -> Date? {
        capture(#"(?m)^[ \t|]*\"UpdateTime\"\s*=\s*(\d+)\s*$"#, in: text)
            .flatMap(TimeInterval.init)
            .map(Date.init(timeIntervalSince1970:))
    }

    private static func integer(named name: String, in text: String) -> Int? {
        capture(#"\"\#(name)\"\s*=\s*(\d+)"#, in: text).flatMap(Int.init)
    }

    private static func signedInteger(named name: String, in text: String) -> Int? {
        capture(#"\"\#(name)\"\s*=\s*(-?\d+)"#, in: text).flatMap(BatteryTelemetry.signedInt(from:))
    }

    private static func boolean(named name: String, in text: String) -> Bool {
        capture(#"\"\#(name)\"\s*=\s*(Yes|No)"#, in: text) == "Yes"
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard
            let match = expression.firstMatch(in: text, range: range),
            let captureRange = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[captureRange])
    }
}
