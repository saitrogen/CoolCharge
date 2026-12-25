import Foundation
import Testing
@testable import CoolChargeCore

struct ChargeForecastTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func chargingArrivesAtTheMeasuredSpeed() {
        let forecast = make(percentage: 50, isCharging: true, rate: 30)
        #expect(forecast.state == .charging(to: 80))
        #expect(forecast.arrival == .init(date: now + 3_600, percentage: 80))
        #expect(forecast.future.map(\.percentage) == [50, 80, 80])
        #expect(forecast.expectedLevel(at: now + 1_800) == 65)
        #expect(forecast.expectedLevel(at: now - 60) == nil)
    }

    @Test func coolingWaitsForTheHoldBeforeItRises() {
        let hold = ControlMode.thermalHold(since: now - 120, heldAt: 60, coolReadings: 0)
        let forecast = make(percentage: 60, mode: hold, rate: 20)
        #expect(forecast.state == .cooling(until: now + 180))
        #expect(forecast.future[1] == .init(date: now + 180, percentage: 60))
        #expect(forecast.arrival?.date == now + 180 + 3_600)
    }

    @Test func aLongCoolingHoldGivesNoTime() {
        let hold = ControlMode.thermalHold(since: now - 900, heldAt: 60, coolReadings: 0)
        #expect(make(percentage: 60, mode: hold).state == .cooling(until: nil))
    }

    @Test func aHotBatteryAfterTheHoldPromisesNoTime() {
        let hold = ControlMode.thermalHold(since: now - 3_600, heldAt: 60, coolReadings: 0)
        #expect(make(percentage: 60, mode: hold, temperature: 42).arrival == nil)
        #expect(make(percentage: 60, mode: hold, temperature: 32).arrival != nil)
    }

    @Test func samplesOutOfOrderDoNotCrash() {
        let samples = [sample(-60, 60, paused: true), sample(-600, 60), sample(-300, 60, paused: true)]
        #expect(make(percentage: 60, samples: samples).pauses == [(now - 300)...(now - 60)])
    }

    @Test func aboveTheTargetNothingIsPlanned() {
        let plan = ChargePlan(effectiveTarget: 80, phase: .resting, chargeStart: now + 60, deadline: now + 4_000)
        #expect(make(percentage: 90, plan: plan).state == .atTarget)
    }

    @Test func aRushSlowsDownNearFull() {
        #expect(ChargeForecast.rushDuration(from: 50, to: 80, percentPerHour: 60) == 1_800)
        #expect(ChargeForecast.rushDuration(from: 50, to: 100, percentPerHour: 60) == 1_800 + 2_400)
        #expect(ChargeForecast.rushDuration(from: 90, to: 100, percentPerHour: 60) == 1_200)
        #expect(ChargeForecast.rushDuration(from: 90, to: 80, percentPerHour: nil) == 0)
        let forecast = make(percentage: 50, isCharging: true, mode: .override(target: 100))
        #expect(forecast.state == .boosting(to: 100))
        #expect(forecast.future.map(\.percentage) == [50, 80, 100, 100])
        #expect(forecast.arrival?.date == now + 4_200)
    }

    @Test func connectedTimeCountsBackToTheLastUnplug() {
        var samples = (0..<5).map { sample(Double($0 - 5) * 3_600, 80) }
        #expect(HistorySample.connectedDuration(samples, now: now) == 5 * 3_600)
        samples[2].isConnected = false
        #expect(HistorySample.connectedDuration(samples, now: now) == 2 * 3_600)
        #expect(HistorySample.connectedDuration([], now: now) == 0)
    }

    @Test func restingShowsTheWholeWayToTheDeadline() {
        let plan = ChargePlan(
            effectiveTarget: 60, phase: .resting, chargeStart: now + 36_000, deadline: now + 40_000
        )
        let forecast = make(percentage: 60, plan: plan, rate: 25)
        #expect(forecast.state == .resting(start: now + 36_000, deadline: now + 40_000))
        #expect(forecast.domain.upperBound == now + 41_800)
        #expect(forecast.arrival?.percentage == 80)
    }

    @Test func onBatteryPromisesNothing() {
        let forecast = make(percentage: 50, isConnected: false)
        #expect(forecast.state == .onBattery)
        #expect(forecast.future.isEmpty)
        #expect(forecast.arrival == nil)
    }

    @Test func aSmallDropBelowTheTargetIsStillAtTarget() {
        #expect(make(percentage: 78).state == .atTarget)
        #expect(make(percentage: 77).state == .waiting)
    }

    @Test func slowChargingStopsAtTheEdgeOfTheChart() {
        let forecast = make(percentage: 20, isCharging: true, rate: 5)
        #expect(forecast.future.last == .init(date: now + 14_400, percentage: 40))
        #expect(forecast.domain == (now - 7_200)...(now + 14_400))
        #expect(forecast.arrival?.date == now + 12 * 3_600)
    }

    @Test func pausesAndGapsComeOnlyFromRecordedData() {
        let samples = [
            sample(-3_600, 50), sample(-3_540, 52, paused: true), sample(-3_480, 52, paused: true),
            sample(-3_420, 52), sample(-600, 60, paused: true), sample(-540, 60, paused: true),
        ]
        let forecast = make(percentage: 60, samples: samples)
        #expect(forecast.pauses == [(now - 3_540)...(now - 3_420), (now - 600)...(now - 540)])
        #expect(forecast.pastSegments.map(\.count) == [4, 2])
        #expect(forecast.sample(near: now - 2_000) == nil)
        #expect(forecast.sample(near: now - 3_590)?.percentage == 50)
    }

    @Test func aSteadySlopeIsNotDrawnAsStairs() {
        let slope = (0..<40).map { sample(Double($0) * 60, 80 - $0 / 4) }
        #expect(ChargeForecast.outline(of: slope).map(\.percentage) == Array((71...80).reversed()) + [71])
        let level = (0..<40).map { sample(Double($0) * 60, 60) }
        #expect(ChargeForecast.outline(of: level) == [level[0], level[39]])
        let pause = [sample(0, 50), sample(60, 52, paused: true), sample(300, 52, paused: true), sample(360, 53)]
        #expect(ChargeForecast.outline(of: pause) == pause)
    }

    private func sample(_ offset: TimeInterval, _ percentage: Int, paused: Bool = false) -> HistorySample {
        HistorySample(
            date: now + offset, percentage: percentage, temperature: 30, isConnected: true,
            isCharging: !paused, limit: 35, isPaused: paused
        )
    }

    private func make(
        percentage: Int, isConnected: Bool = true, isCharging: Bool = false, mode: ControlMode = .automatic,
        plan: ChargePlan = ChargePlan(effectiveTarget: 80, phase: .standard), rate: Double? = nil,
        samples: [HistorySample] = [], temperature: Double = 30
    ) -> ChargeForecast {
        ChargeForecast.make(
            samples: samples,
            reading: BatteryReading(
                percentage: percentage, temperatureCelsius: temperature, isConnected: isConnected,
                isCharging: isCharging, cycleCount: 1
            ),
            mode: mode, plan: plan, fullTarget: 80, percentPerHour: rate, minimumHoldDuration: 300,
            resumeTemperature: 33, now: now
        )
    }
}
