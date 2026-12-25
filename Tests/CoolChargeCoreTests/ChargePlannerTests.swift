import Foundation
import Testing
@testable import CoolChargeCore

struct ChargePlannerTests {
    // Defaults: (100 - 50)% at 25%/h = 2 h, plus 20 min buffer. Ready 08:00, start 05:40.
    private func planner(
        target: Int = 100,
        rest: Int? = 50,
        readyBy: Int? = 8 * 60,
        rate: Double = 25,
        zone: String = "UTC"
    ) -> ChargePlanner {
        ChargePlanner(
            target: target,
            restLevel: rest,
            readyByMinuteOfDay: readyBy,
            percentPerHour: rate,
            calendar: calendar(zone)
        )
    }

    @Test(arguments: [nil, 80, 90])
    func missingOrHighRestLevelIsStandard(rest: Int?) {
        let plan = planner(target: 80, rest: rest).plan(reading: reading(40), now: date(1, 3))

        #expect(plan == ChargePlan(effectiveTarget: 80, phase: .standard))
    }

    @Test func disconnectedIsStandard() {
        let plan = planner().plan(reading: reading(40, isConnected: false), now: date(1, 3))

        #expect(plan == ChargePlan(effectiveTarget: 100, phase: .standard))
    }

    @Test(arguments: [(30, 50), (50, 50), (70, 70), (100, 100)])
    func restingNeverForcesDischarge(percent: Int, limit: Int) {
        let plan = planner(readyBy: nil).plan(reading: reading(percent), now: date(1, 3))

        #expect(plan == ChargePlan(effectiveTarget: limit, phase: .resting))
    }

    @Test func restingAboveTargetUsesTarget() {
        let plan = planner(target: 80, readyBy: nil).plan(reading: reading(95), now: date(1, 3))

        #expect(plan.effectiveTarget == 80)
    }

    @Test func limitsBelowBackendMinimumAreRaised() {
        let plan = planner(rest: 5, readyBy: nil).plan(reading: reading(4), now: date(1, 3))

        #expect(plan.effectiveTarget == 13)
    }

    @Test func restsThenPreparesThenIsReady() {
        let planner = planner()

        #expect(planner.plan(reading: reading(50), now: date(1, 5, 39)) == ChargePlan(
            effectiveTarget: 50, phase: .resting, chargeStart: date(1, 5, 40), deadline: date(1, 8)
        ))
        #expect(planner.plan(reading: reading(50), now: date(1, 5, 40)) == ChargePlan(
            effectiveTarget: 100, phase: .preparing, chargeStart: date(1, 5, 40), deadline: date(1, 8)
        ))
        for now in [date(1, 8), date(1, 10)] {
            #expect(planner.plan(reading: reading(100), now: now) == ChargePlan(
                effectiveTarget: 100, phase: .ready, deadline: date(1, 8)
            ))
        }
        #expect(planner.plan(reading: reading(100), now: date(1, 10, 1)) == ChargePlan(
            effectiveTarget: 100, phase: .resting, chargeStart: date(2, 5, 40), deadline: date(2, 8)
        ))
    }

    // Slower, equal and much faster than the assumed rate, starting below, at and above rest.
    @Test(arguments: [10.0, 25.0, 80.0], [20, 50, 70])
    func climbingPercentageNeverFallsBackToResting(actualRate: Double, startPercent: Int) {
        let planner = planner()
        var percent = Double(startPercent)
        var hasPrepared = false
        for minute in 0..<(5 * 60) {
            let now = date(1, 3).addingTimeInterval(Double(minute) * 60)
            let plan = planner.plan(reading: reading(Int(percent)), now: now)
            if hasPrepared { #expect(plan.phase == .preparing) }
            hasPrepared = hasPrepared || plan.phase == .preparing
            if Double(plan.effectiveTarget) > percent {
                percent = min(Double(plan.effectiveTarget), percent + actualRate / 60)
            }
        }
        #expect(hasPrepared)
        if actualRate >= 25 { #expect(Int(percent) == 100) }
    }

    @Test func preparationAndReadyWindowCrossMidnight() {
        let early = planner(readyBy: 30)
        #expect(early.plan(reading: reading(50), now: date(1, 22, 30)) == ChargePlan(
            effectiveTarget: 100, phase: .preparing, chargeStart: date(1, 22, 10), deadline: date(2, 0, 30)
        ))

        let late = planner(readyBy: 23 * 60)
        #expect(late.plan(reading: reading(100), now: date(2, 0, 30)) == ChargePlan(
            effectiveTarget: 100, phase: .ready, deadline: date(1, 23)
        ))
    }

    // New York, 2026: clocks jump 02:00 -> 03:00 on 8 March and repeat 01:00 on 1 November.
    @Test func springForwardUsesElapsedTime() {
        let plan = planner(readyBy: 4 * 60, zone: "America/New_York")
            .plan(reading: reading(50), now: date(8, 0, month: 3, zone: "America/New_York"))

        #expect(plan.deadline == date(8, 8, month: 3))
        #expect(plan.chargeStart == date(8, 5, 40, month: 3))
    }

    @Test func skippedAndRepeatedDeadlinesResolveOnce() {
        let skipped = planner(readyBy: 2 * 60 + 30, zone: "America/New_York")
            .plan(reading: reading(50), now: date(8, 5, month: 3))
        #expect(skipped.deadline == date(8, 7, month: 3))

        let repeated = planner(readyBy: 60 + 30, zone: "America/New_York")
            .plan(reading: reading(50), now: date(1, 4, month: 11))
        #expect(repeated.deadline == date(1, 5, 30, month: 11))
    }

    @Test(arguments: [
        (1_000.0, 80.0), (0.0, 5.0), (-3.0, 5.0),
        (Double.nan, 25.0), (Double.infinity, 25.0), (-Double.infinity, 25.0),
    ])
    func unreasonableRatesAreClampedOrIgnored(rate: Double, used: Double) {
        let plan = planner(rate: rate).plan(reading: reading(50), now: date(1, 7, 59))

        #expect(plan.chargeStart == date(1, 8).addingTimeInterval(-(50 / used * 3_600 + 1_200)))
    }

    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 6, zone: String = "UTC") -> Date {
        calendar(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func reading(_ percent: Int, isConnected: Bool = true) -> BatteryReading {
        BatteryReading(
            percentage: percent,
            temperatureCelsius: 30,
            isConnected: isConnected,
            isCharging: isConnected,
            cycleCount: 17
        )
    }
}
