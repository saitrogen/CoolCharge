import Foundation

/// Chooses how frequently CoolCharge should refresh battery telemetry.
///
/// macOS refreshes battery telemetry about every 60 seconds, so faster polls mostly
/// re-read one sample. The visible menu and a connected battery close to the thermal
/// threshold poll more often only to pick up each new sample sooner.
public enum TelemetryPollingPolicy {
    public static let visibleInterval: TimeInterval = 5
    public static let nearLimitInterval: TimeInterval = 20
    public static let backgroundInterval: TimeInterval = 60
    public static let defaultNearLimitDelta: Double = 2

    public static func interval(
        menuPresented: Bool,
        reading: BatteryReading?,
        temperatureLimit: Double,
        nearLimitDelta: Double = defaultNearLimitDelta
    ) -> TimeInterval {
        if menuPresented {
            return visibleInterval
        }

        guard let reading,
              reading.isConnected,
              reading.temperatureCelsius >= temperatureLimit - max(0, nearLimitDelta)
        else {
            return backgroundInterval
        }

        return nearLimitInterval
    }
}
