import Foundation

public struct BatteryReading: Equatable, Sendable {
    public var percentage: Int
    public var temperatureCelsius: Double
    public var isConnected: Bool
    public var isCharging: Bool
    public var cycleCount: Int
    public var batteryCurrentMilliamps: Int
    public var batteryVoltageVolts: Double
    public var adapterInputWatts: Double
    public var adapterRatedWatts: Int
    public var systemLoadWatts: Double
    public var currentCapacityMilliampHours: Int
    public var fullCapacityMilliampHours: Int
    public var designCapacityMilliampHours: Int
    /// When macOS took this telemetry sample, if known.
    public var sampleDate: Date?

    public init(
        percentage: Int,
        temperatureCelsius: Double,
        isConnected: Bool,
        isCharging: Bool,
        cycleCount: Int,
        batteryCurrentMilliamps: Int = 0,
        batteryVoltageVolts: Double = 0,
        adapterInputWatts: Double = 0,
        adapterRatedWatts: Int = 0,
        systemLoadWatts: Double = 0,
        currentCapacityMilliampHours: Int = 0,
        fullCapacityMilliampHours: Int = 0,
        designCapacityMilliampHours: Int = 0,
        sampleDate: Date? = nil
    ) {
        self.percentage = percentage
        self.temperatureCelsius = temperatureCelsius
        self.isConnected = isConnected
        self.isCharging = isCharging
        self.cycleCount = cycleCount
        self.batteryCurrentMilliamps = batteryCurrentMilliamps
        self.batteryVoltageVolts = batteryVoltageVolts
        self.adapterInputWatts = adapterInputWatts
        self.adapterRatedWatts = adapterRatedWatts
        self.systemLoadWatts = systemLoadWatts
        self.currentCapacityMilliampHours = currentCapacityMilliampHours
        self.fullCapacityMilliampHours = fullCapacityMilliampHours
        self.designCapacityMilliampHours = designCapacityMilliampHours
        self.sampleDate = sampleDate
    }

    public var batteryPowerWatts: Double {
        Double(batteryCurrentMilliamps) * batteryVoltageVolts / 1_000
    }

    public var healthPercentage: Int {
        guard designCapacityMilliampHours > 0 else { return 0 }
        let raw = Double(fullCapacityMilliampHours) / Double(designCapacityMilliampHours) * 100
        return min(100, Int(raw.rounded()))
    }
}

public enum ControlMode: Equatable, Sendable {
    case automatic
    case thermalHold(since: Date, heldAt: Int, coolReadings: Int)
    case manualHold(heldAt: Int)
    case override(target: Int)
    /// An override above the normal target has finished. The level is kept until the user
    /// leaves, because a lower limit could drain the charge they just asked for.
    case overrideDone(target: Int, since: Date)
}

public enum PolicyCommand: Equatable, Sendable {
    case none
    case hold(at: Int)
    case charge(to: Int)
}

public struct PolicyDecision: Equatable, Sendable {
    public var mode: ControlMode
    public var command: PolicyCommand

    public init(mode: ControlMode, command: PolicyCommand) {
        self.mode = mode
        self.command = command
    }
}

public struct ChargePolicy: Sendable {
    /// The lowest limit the `batt` backend accepts.
    public static let minimumLimit = 13
    /// A full battery ages faster, so it is not kept full longer than this.
    public static let keepAfterOverride: TimeInterval = 3 * 3_600
    /// The smallest gap below the pause temperature. A smaller one would switch charging too often.
    public static let minimumResumeDelta = 2.0
    /// A warm room can keep the battery above a low start temperature for hours. After this wait,
    /// the smallest gap is enough, so that the battery always charges in the end.
    public static let maximumCoolingWait: TimeInterval = 20 * 60

    public var targetPercentage: Int
    public var temperatureLimit: Double
    public var resumeTemperatureDelta: Double
    public var minimumHoldDuration: TimeInterval
    public var requiredCoolReadings: Int

    public init(
        targetPercentage: Int = 80,
        temperatureLimit: Double = 35,
        resumeTemperatureDelta: Double = 2,
        minimumHoldDuration: TimeInterval = 300,
        requiredCoolReadings: Int = 2
    ) {
        self.targetPercentage = targetPercentage
        self.temperatureLimit = temperatureLimit
        self.resumeTemperatureDelta = max(0, resumeTemperatureDelta)
        self.minimumHoldDuration = minimumHoldDuration
        self.requiredCoolReadings = max(1, requiredCoolReadings)
    }

    public var resumeTemperature: Double {
        temperatureLimit - resumeTemperatureDelta
    }

    /// The temperature that ends a hold which began at `since`.
    public func resumeTemperature(heldSince since: Date, now: Date) -> Double {
        guard now.timeIntervalSince(since) >= Self.maximumCoolingWait else { return resumeTemperature }
        return max(resumeTemperature, temperatureLimit - Self.minimumResumeDelta)
    }

    public func evaluate(
        reading: BatteryReading,
        mode: ControlMode,
        now: Date = Date(),
        isNewSample: Bool = true
    ) -> PolicyDecision {
        guard reading.isConnected else {
            return PolicyDecision(mode: .automatic, command: .charge(to: targetPercentage))
        }

        switch mode {
        case .override(let target):
            if reading.percentage >= target {
                if target > targetPercentage {
                    return PolicyDecision(mode: .overrideDone(target: target, since: now), command: .charge(to: target))
                }
                return PolicyDecision(mode: .automatic, command: .charge(to: targetPercentage))
            }
            return PolicyDecision(mode: mode, command: .none)

        case .overrideDone(_, let start):
            let since = min(start, now)
            if now.timeIntervalSince(since) >= Self.keepAfterOverride {
                return PolicyDecision(mode: .automatic, command: .charge(to: targetPercentage))
            }
            return PolicyDecision(mode: mode, command: .none)

        case .manualHold:
            return PolicyDecision(mode: mode, command: .none)

        case .thermalHold(let start, let heldAt, let coolReadings):
            // If the clock moved back, count the hold from now instead of from the future.
            let since = min(start, now)
            let heldLongEnough = now.timeIntervalSince(since) >= minimumHoldDuration
            let isCool = reading.temperatureCelsius <= resumeTemperature(heldSince: since, now: now)
            let updatedCoolReadings = !isNewSample
                ? coolReadings
                : isCool ? min(requiredCoolReadings, coolReadings + 1) : 0
            if heldLongEnough && isCool && updatedCoolReadings >= requiredCoolReadings {
                return PolicyDecision(mode: .automatic, command: .charge(to: targetPercentage))
            }
            return PolicyDecision(
                mode: .thermalHold(since: since, heldAt: heldAt, coolReadings: updatedCoolReadings),
                command: .none
            )

        case .automatic:
            return automaticDecision(for: reading, now: now)
        }
    }

    public func enterManualHold(reading: BatteryReading) -> PolicyDecision {
        let level = clamped(reading.percentage)
        return PolicyDecision(mode: .manualHold(heldAt: level), command: .hold(at: level))
    }

    public func resumeAutomatic(reading: BatteryReading, now: Date = Date()) -> PolicyDecision {
        if reading.isConnected
            && reading.temperatureCelsius >= temperatureLimit
            && reading.percentage < targetPercentage
        {
            let level = clamped(reading.percentage)
            return PolicyDecision(
                mode: .thermalHold(since: now, heldAt: level, coolReadings: 0),
                command: .hold(at: level)
            )
        }
        return PolicyDecision(mode: .automatic, command: .charge(to: targetPercentage))
    }

    /// The charger was just connected. A battery that is warm from use cools down first.
    public func chargerConnected(reading: BatteryReading, now: Date = Date()) -> PolicyDecision {
        guard reading.isConnected,
              reading.temperatureCelsius > resumeTemperature,
              reading.percentage < targetPercentage
        else { return resumeAutomatic(reading: reading, now: now) }
        let level = clamped(reading.percentage)
        return PolicyDecision(
            mode: .thermalHold(since: now, heldAt: level, coolReadings: 0),
            command: .hold(at: level)
        )
    }

    public func beginOverride(target: Int) -> PolicyDecision {
        let safeTarget = clamped(target)
        return PolicyDecision(mode: .override(target: safeTarget), command: .charge(to: safeTarget))
    }

    /// The limit to leave in place just before and during sleep, when temperature cannot be watched.
    /// `step` must be large enough for the backend to start charging. See `unattendedStep`.
    public func unattendedLimit(
        reading: BatteryReading,
        mode: ControlMode,
        target: Int,
        step: Int = ChargePolicy.unattendedStep(nativeControl: false)
    ) -> Int {
        switch mode {
        case .thermalHold(_, let heldAt, _), .manualHold(let heldAt):
            return clamped(heldAt)
        case .override(let overrideTarget), .overrideDone(let overrideTarget, _):
            return clamped(overrideTarget)
        case .automatic:
            // Also when unplugged: the charger can be connected while the Mac sleeps.
            guard reading.percentage < target else { return clamped(target) }
            if reading.temperatureCelsius >= temperatureLimit {
                return clamped(reading.percentage)
            }
            return clamped(min(target, reading.percentage + max(1, step)))
        }
    }

    /// The smallest step above the current charge at which charging still starts. `batt` uses a
    /// lower limit of upper - 2. Apple's native limit on macOS 27 restarts about 5% below the limit.
    public static func unattendedStep(nativeControl: Bool) -> Int {
        nativeControl ? 6 : 3
    }

    private func automaticDecision(for reading: BatteryReading, now: Date) -> PolicyDecision {
        if reading.temperatureCelsius >= temperatureLimit && reading.percentage < targetPercentage {
            let level = clamped(reading.percentage)
            return PolicyDecision(
                mode: .thermalHold(since: now, heldAt: level, coolReadings: 0),
                command: .hold(at: level)
            )
        }
        return PolicyDecision(mode: .automatic, command: .none)
    }

    private func clamped(_ value: Int) -> Int {
        min(100, max(Self.minimumLimit, value))
    }
}
