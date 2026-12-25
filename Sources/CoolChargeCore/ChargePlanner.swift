import Foundation

public struct ChargePlan: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case standard, resting, preparing, ready
    }

    public var effectiveTarget: Int
    public var phase: Phase
    /// When preparation for `deadline` begins. Set while resting with a schedule and while preparing.
    public var chargeStart: Date?
    /// The ready-by time being prepared for, or, in `ready`, the one just reached.
    public var deadline: Date?

    public init(effectiveTarget: Int, phase: Phase, chargeStart: Date? = nil, deadline: Date? = nil) {
        self.effectiveTarget = effectiveTarget
        self.phase = phase
        self.chargeStart = chargeStart
        self.deadline = deadline
    }
}

/// Keeps the battery at a lower resting level and reaches the full target by a daily ready-by time.
public struct ChargePlanner: Sendable {
    public var target: Int
    public var restLevel: Int?
    public var readyByMinuteOfDay: Int?
    public var percentPerHour: Double
    public var bufferMinutes: Int
    public var readyWindowMinutes: Int
    public var calendar: Calendar

    public init(
        target: Int,
        restLevel: Int?,
        readyByMinuteOfDay: Int?,
        percentPerHour: Double = 25,
        bufferMinutes: Int = 20,
        readyWindowMinutes: Int = 120,
        calendar: Calendar = .current
    ) {
        self.target = target
        self.restLevel = restLevel
        self.readyByMinuteOfDay = readyByMinuteOfDay
        self.percentPerHour = percentPerHour
        self.bufferMinutes = bufferMinutes
        self.readyWindowMinutes = readyWindowMinutes
        self.calendar = calendar
    }

    public func plan(reading: BatteryReading, now: Date) -> ChargePlan {
        let fullTarget = limit(target)
        guard reading.isConnected, let restLevel, limit(restLevel) < fullTarget else {
            return ChargePlan(effectiveTarget: fullTarget, phase: .standard)
        }
        let rest = limit(restLevel)
        let restingTarget = max(rest, min(reading.percentage, fullTarget))

        guard let readyByMinuteOfDay, let deadlines = deadlines(minuteOfDay: readyByMinuteOfDay, around: now) else {
            return ChargePlan(effectiveTarget: restingTarget, phase: .resting)
        }

        if now.timeIntervalSince(deadlines.previous) <= Double(max(0, readyWindowMinutes)) * 60 {
            return ChargePlan(effectiveTarget: fullTarget, phase: .ready, deadline: deadlines.previous)
        }

        // Lead time deliberately ignores the current percentage, so chargeStart cannot move later while charging
        // (no preparing/resting flip-flop); below rest we are already charging to rest, so no earlier start is needed.
        let rate = percentPerHour.isFinite ? min(80, max(5, percentPerHour)) : 25
        let lead = Double(fullTarget - rest) / rate * 3_600 + Double(max(0, bufferMinutes)) * 60
        let chargeStart = deadlines.next.addingTimeInterval(-lead)
        let isPreparing = now >= chargeStart

        return ChargePlan(
            effectiveTarget: isPreparing ? fullTarget : restingTarget,
            phase: isPreparing ? .preparing : .resting,
            chargeStart: chargeStart,
            deadline: deadlines.next
        )
    }

    private func limit(_ level: Int) -> Int {
        min(100, max(ChargePolicy.minimumLimit, level))
    }

    /// The latest daily deadline at or before `now` and the first one after it.
    /// A time skipped by DST moves forward; a repeated time counts only once.
    private func deadlines(minuteOfDay: Int, around now: Date) -> (previous: Date, next: Date)? {
        let minute = (minuteOfDay % 1_440 + 1_440) % 1_440
        let time = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
        let today = calendar.startOfDay(for: now)

        let candidates = (-2...2).compactMap { offset -> Date? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return calendar.nextDate(
                after: calendar.startOfDay(for: day).addingTimeInterval(-1),
                matching: time,
                matchingPolicy: .nextTime,
                repeatedTimePolicy: .first
            )
        }

        guard let previous = candidates.filter({ $0 <= now }).max(),
              let next = candidates.filter({ $0 > now }).min()
        else { return nil }
        return (previous, next)
    }
}
