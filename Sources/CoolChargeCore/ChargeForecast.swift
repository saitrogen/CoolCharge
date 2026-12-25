import Foundation

/// What the battery is doing now, in the terms a person would use.
public enum ChargeState: Equatable, Sendable {
    case onBattery
    case charging(to: Int)
    /// `until` is nil after the minimum hold, when only the temperature decides.
    case cooling(until: Date?)
    case resting(start: Date?, deadline: Date?)
    case atTarget
    case onHold
    /// A rush; the temperature rule is ignored.
    case boosting(to: Int)
    case boostDone(at: Int)
    /// Connected and below the target, but no charging has started.
    case waiting
}

/// The recent past and the expected near future of the charge level.
public struct ChargeForecast: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var date: Date
        public var percentage: Double

        public init(date: Date, percentage: Double) {
            self.date = date
            self.percentage = percentage
        }
    }

    static let longPast: TimeInterval = 6 * 3_600
    static let longFuture: TimeInterval = 4 * 3_600
    /// During a charge the chart zooms in, so that five-minute cooling pauses are visible.
    static let closePast: TimeInterval = 2 * 3_600
    static let closeFuture: TimeInterval = 1.25 * 3_600
    /// On battery a sample is saved every 5 minutes. A longer silence means sleep or a closed app.
    public static let maximumGap: TimeInterval = 12 * 60

    public var now: Date
    public var level: Double
    public var state: ChargeState
    public var domain: ClosedRange<Date>
    public var past: [HistorySample]
    /// Cooling pauses that were observed in `past`.
    public var pauses: [ClosedRange<Date>]
    /// Empty when nothing can be said honestly, for example on battery.
    public var future: [Point]
    /// When the charge reaches the level it is heading for.
    public var arrival: Point?

    public static func make(
        samples: [HistorySample],
        reading: BatteryReading,
        mode: ControlMode,
        plan: ChargePlan,
        fullTarget: Int,
        percentPerHour: Double?,
        rushPercentPerHour: Double? = nil,
        minimumHoldDuration: TimeInterval,
        resumeTemperature: Double,
        now: Date
    ) -> ChargeForecast {
        let state = state(
            reading: reading, mode: mode, plan: plan, fullTarget: fullTarget,
            minimumHoldDuration: minimumHoldDuration, now: now
        )
        let rate = percentPerHour.flatMap { $0.isFinite ? min(80, max(5, $0)) : nil } ?? 25
        let level = Double(reading.percentage)

        let isClose = switch state {
        case .charging, .cooling, .boosting: true
        case .onBattery, .resting, .atTarget, .onHold, .waiting, .boostDone: false
        }
        let begin = now - (isClose ? closePast : longPast)
        let past = samples.filter { $0.date >= begin && $0.date <= now }
            .sorted { $0.date < $1.date }  // The clock can move back.
        var end = now + (isClose ? closeFuture : longFuture)
        if case .resting(_, let deadline?) = state {
            end = max(end, min(deadline + 1_800, now + 24 * 3_600))
        }

        let route: (start: Date, target: Int)? = switch state {
        case .charging(let target), .boosting(let target): (now, target)
        case .cooling(let until?): (until, plan.effectiveTarget)
        // After the minimum hold only the temperature decides, so a warm battery has no known time.
        case .cooling(nil):
            reading.temperatureCelsius <= resumeTemperature ? (now + 120, plan.effectiveTarget) : nil
        case .resting(let start?, _): (max(now, start), fullTarget)
        case .onBattery, .resting, .atTarget, .onHold, .waiting, .boostDone: nil
        }
        let duration = { (target: Int) -> TimeInterval in
            if case .boosting = state {
                return rushDuration(from: reading.percentage, to: target, percentPerHour: rushPercentPerHour)
            }
            return (Double(target) - level) / rate * 3_600
        }

        if isClose, let route {
            let finish = route.start + duration(route.target)
            end = min(max(end, finish + 1_200), now + longFuture)
        }

        var future: [Point] = []
        var arrival: Point?
        if let route, Double(route.target) > level {
            let finish = route.start + duration(route.target)
            let reached = Point(date: finish, percentage: Double(route.target))
            arrival = reached
            future = [Point(date: now, percentage: level)]
            if route.start > now { future.append(Point(date: route.start, percentage: level)) }
            if case .boosting = state, level < 80, route.target > 80 {
                future.append(Point(date: now + duration(80), percentage: 80))
            }
            if finish < end {
                future += [reached, Point(date: end, percentage: reached.percentage)]
            } else {
                // Cut the line at the edge of the chart, on the way to the first point beyond it.
                let beyond = future.first { $0.date > end } ?? reached
                future = future.filter { $0.date <= end }
                let from = future.last ?? reached
                let share = end.timeIntervalSince(from.date) / beyond.date.timeIntervalSince(from.date)
                future.append(Point(
                    date: end,
                    percentage: from.percentage + (beyond.percentage - from.percentage) * min(1, max(0, share))
                ))
            }
        } else if state != .onBattery, state != .waiting {
            future = [Point(date: now, percentage: level), Point(date: end, percentage: level)]
        }

        return ChargeForecast(
            now: now, level: level, state: state, domain: begin...end, past: past,
            pauses: pauses(in: past), future: future, arrival: arrival
        )
    }

    /// The time a charge takes without cooling pauses. Lithium batteries slow down near full;
    /// half speed above 80% is an estimate, so always show the result as "about".
    public static func rushDuration(from level: Int, to target: Int, percentPerHour: Double?) -> TimeInterval {
        let rate = percentPerHour.flatMap { $0.isFinite ? min(120, max(10, $0)) : nil } ?? 60
        let fast = max(0, min(80, target) - level)
        let slow = max(0, target - max(80, level))
        return ((Double(fast) / rate + Double(slow) / (rate / 2)) * 3_600).rounded()
    }

    /// The observed sample closest to `date`, or nil where nothing was recorded.
    public func sample(near date: Date) -> HistorySample? {
        past.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            .flatMap { abs($0.date.timeIntervalSince(date)) <= Self.maximumGap / 2 ? $0 : nil }
    }

    /// The expected level at `date`, or nil outside the forecast.
    public func expectedLevel(at date: Date) -> Double? {
        for (from, to) in zip(future, future.dropFirst()) where from.date <= date && date <= to.date {
            let span = to.date.timeIntervalSince(from.date)
            guard span > 0 else { return to.percentage }
            return from.percentage + (to.percentage - from.percentage) * date.timeIntervalSince(from.date) / span
        }
        return nil
    }

    /// `past` split where nothing was recorded, so a line never invents data.
    public var pastSegments: [[HistorySample]] {
        past.reduce(into: []) { segments, sample in
            if let last = segments.last?.last, sample.date.timeIntervalSince(last.date) <= Self.maximumGap {
                segments[segments.count - 1].append(sample)
            } else {
                segments.append([sample])
            }
        }
    }

    /// The few samples that describe the shape of a segment. The battery reports whole percents,
    /// so drawing every sample would turn a steady slope into stairs.
    public static func outline(of segment: [HistorySample]) -> [HistorySample] {
        var result: [HistorySample] = []
        var runStart = 0
        for index in segment.indices {
            let isLast = index == segment.count - 1
            let runEnds = isLast || segment[index + 1].percentage != segment[runStart].percentage
                || segment[index + 1].isPaused != segment[runStart].isPaused
            guard runEnds else { continue }
            result.append(segment[runStart])
            let isLevel = segment[index].date.timeIntervalSince(segment[runStart].date) > 900
            if index > runStart, isLast || isLevel || segment[runStart].isPaused { result.append(segment[index]) }
            runStart = index + 1
        }
        return result
    }

    private static func state(
        reading: BatteryReading, mode: ControlMode, plan: ChargePlan, fullTarget: Int,
        minimumHoldDuration: TimeInterval, now: Date
    ) -> ChargeState {
        guard reading.isConnected else { return .onBattery }
        switch mode {
        case .manualHold: return .onHold
        case .override(let target): return .boosting(to: target)
        case .overrideDone(let target, _): return .boostDone(at: target)
        case .thermalHold(let since, _, _):
            let until = since + minimumHoldDuration
            return .cooling(until: until > now ? until : nil)
        case .automatic: break
        }
        // `batt` lets the charge fall 2% before it charges again, so 78% still counts as 80%.
        let reachesTarget = reading.percentage >= plan.effectiveTarget - 2 && !reading.isCharging
        if plan.phase == .resting, reachesTarget, reading.percentage < fullTarget - 2 {
            return .resting(start: plan.chargeStart, deadline: plan.deadline)
        }
        if reachesTarget || reading.percentage >= fullTarget { return .atTarget }
        return reading.isCharging ? .charging(to: plan.effectiveTarget) : .waiting
    }

    private static func pauses(in samples: [HistorySample]) -> [ClosedRange<Date>] {
        var result: [ClosedRange<Date>] = []
        var start: Date?
        var previous: Date?
        for sample in samples {
            let isGap = previous.map { sample.date.timeIntervalSince($0) > maximumGap } ?? false
            if let begin = start, let last = previous, !sample.isPaused || isGap {
                result.append(begin...(isGap ? last : sample.date))
                start = nil
            }
            if sample.isPaused, start == nil { start = sample.date }
            previous = sample.date
        }
        if let start, let previous { result.append(start...previous) }
        return result
    }
}
