import Foundation
import Testing
@testable import CoolChargeCore

struct ChargeHistoryStoreTests {
    private let now = Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded())

    @Test func appendsCreateTheDirectoryAndRoundTrip() async throws {
        try await withTemporaryFile { url in
            let store = ChargeHistoryStore(fileURL: url)
            #expect(try await store.load().isEmpty)

            let first = sample(at: now.addingTimeInterval(-60))
            let second = sample(at: now)
            try await store.append(first)
            try await store.append(second)

            #expect(try await store.load() == [first, second])
            #expect(try String(contentsOf: url, encoding: .utf8).split(separator: "\n").count == 2)
        }
    }

    @Test func corruptAndHalfWrittenLinesAreSkipped() async throws {
        try await withTemporaryFile { url in
            let store = ChargeHistoryStore(fileURL: url)
            let first = sample(at: now.addingTimeInterval(-60))
            let second = sample(at: now)
            try await store.append(first)
            try write("not json\n{\"date\":12,\"perc", to: url)

            try await store.append(second)

            #expect(try await store.load() == [first, second])
        }
    }

    @Test func loadPrunesExpiredSamples() async throws {
        try await withTemporaryFile { url in
            let store = ChargeHistoryStore(fileURL: url, retentionDays: 7)
            let old = sample(at: now.addingTimeInterval(-8 * 86_400))
            let kept = sample(at: now)
            try await store.append(old)
            try await store.append(kept)

            #expect(try await store.load() == [kept])
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(text.split(separator: "\n").count == 1)
            #expect(text.hasSuffix("\n"))
        }
    }

    @Test func loadLeavesTheFileAloneWhenNothingExpired() async throws {
        try await withTemporaryFile { url in
            let store = ChargeHistoryStore(fileURL: url)
            try await store.append(sample(at: now))
            try write("half a li", to: url)
            let before = try Data(contentsOf: url)

            _ = try await store.load()

            #expect(try Data(contentsOf: url) == before)
        }
    }

    @Test func failedPruneKeepsTheFileAndStillReturnsSamples() async throws {
        try await withTemporaryFile { url in
            let store = ChargeHistoryStore(fileURL: url, retentionDays: 7)
            let kept = sample(at: now)
            try await store.append(sample(at: now.addingTimeInterval(-8 * 86_400)))
            try await store.append(kept)
            let before = try Data(contentsOf: url)
            let directory = url.deletingLastPathComponent().path
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory) }

            #expect(try await store.load() == [kept])
            #expect(try Data(contentsOf: url) == before)
        }
    }

    private func sample(at date: Date) -> HistorySample {
        HistorySample(
            date: date, percentage: 50, temperature: 31.5,
            isConnected: true, isCharging: true, limit: 35, isPaused: false
        )
    }

    private func write(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }

    private func withTemporaryFile(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("cc-history-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root.appendingPathComponent("nested/history.jsonl"))
    }
}

struct HistorySummaryTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func emptyInputHasNoValues() {
        let summary = HistorySummary.make(from: [], since: start)

        #expect(summary.chargingMinutes == 0)
        #expect(summary.hotChargingMinutes == 0)
        #expect(summary.peakTemperature == nil)
        #expect(summary.averageChargingTemperature == nil)
        #expect(summary.pauseCount == 0)
        #expect(summary.percentPerHour == nil)
    }

    @Test func intervalsBelongToTheEarlierSample() {
        let summary = HistorySummary.make(from: [
            sample(0, temperature: 36),
            sample(1, temperature: 32),
            sample(4, temperature: 40, charging: false)
        ], since: start)

        #expect(summary.chargingMinutes == 4)
        #expect(summary.hotChargingMinutes == 1)
        #expect(summary.averageChargingTemperature == 33)
        #expect(summary.peakTemperature == 40)
    }

    @Test func sleepIsNeverCounted() {
        let summary = HistorySummary.make(from: [
            sample(0, temperature: 36),
            sample(3.5, temperature: 36),
            sample(500, temperature: 36)
        ], since: start)

        #expect(summary.chargingMinutes == 0)
        #expect(summary.hotChargingMinutes == 0)
    }

    @Test func hotUsesTheLimitInForceForEachSample() {
        let summary = HistorySummary.make(from: [
            sample(0, temperature: 35, limit: 35),
            sample(1, temperature: 35, limit: 38),
            sample(2, temperature: 35)
        ], since: start)

        #expect(summary.hotChargingMinutes == 1)
    }

    @Test func samplesBeforeSinceAreIgnored() {
        let summary = HistorySummary.make(from: [
            sample(0, temperature: 45),
            sample(1, temperature: 30),
            sample(2, temperature: 30)
        ], since: start.addingTimeInterval(60))

        #expect(summary.chargingMinutes == 1)
        #expect(summary.peakTemperature == 30)
    }

    @Test func pausesAreCountedOnEachStart() {
        let states = [false, true, true, false, true]
        let samples = states.enumerated().map { index, paused in
            sample(Double(index), charging: !paused, paused: paused)
        }

        #expect(HistorySummary.make(from: samples, since: start).pauseCount == 2)
    }

    @Test func speedIncludesPausesButNotTimeAtTheTarget() throws {
        // 50 to 80 percent in 66 minutes, two 10-minute pauses, then 2 hours held at 80.
        var samples: [HistorySample] = []
        for minute in 0...186 {
            let paused = (10..<20).contains(minute) || (40..<50).contains(minute)
            let chargedMinutes = minute - max(0, min(minute, 20) - 10) - max(0, min(minute, 50) - 40)
            let percentage = min(80, 50 + Int((Double(chargedMinutes) * 30 / 46).rounded(.down)))
            samples.append(sample(
                Double(minute),
                percentage: percentage,
                charging: !paused && minute < 66,
                paused: paused
            ))
        }

        let speed = try #require(HistorySummary.make(from: samples, since: start).percentPerHour)

        #expect(abs(speed - 30 / 1.1) < 0.01)
    }

    @Test func speedNeedsFifteenMinutesAndFivePercent() {
        func speed(minutes: Int, gain: Int) -> Double? {
            let samples = (0...minutes).map {
                sample(Double($0), percentage: 50 + gain * $0 / minutes)
            }
            return HistorySummary.make(from: samples, since: start).percentPerHour
        }

        #expect(speed(minutes: 14, gain: 10) == nil)
        #expect(speed(minutes: 30, gain: 4) == nil)
        #expect(speed(minutes: 15, gain: 5) == 20)
    }

    @Test func seriesBreaksAtGaps() {
        let segments = HistorySeries.segments([sample(0), sample(3), sample(10), sample(11)])

        #expect(segments.map(\.count) == [2, 2])
    }

    @Test func thinningKeepsPeaksAndEnds() {
        let samples = (0..<2_880).map {
            sample(Double($0) / 2, temperature: $0 == 1_234 ? 44 : 30 + Double($0 % 3))
        }

        let points = HistorySeries.segments(samples).flatMap { $0 }

        #expect(points.count <= 310)
        #expect(points.map(\.temperature).max() == 44)
        #expect(points.first == samples.first)
        #expect(points.last == samples.last)
    }

    private func sample(
        _ minute: Double,
        percentage: Int = 50,
        temperature: Double = 30,
        charging: Bool = true,
        limit: Double = 35,
        paused: Bool = false
    ) -> HistorySample {
        HistorySample(
            date: start.addingTimeInterval(minute * 60),
            percentage: percentage,
            temperature: temperature,
            isConnected: true,
            isCharging: charging,
            limit: limit,
            isPaused: paused
        )
    }
}
