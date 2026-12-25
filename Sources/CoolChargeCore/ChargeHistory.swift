import Foundation

public struct HistorySample: Codable, Equatable, Sendable {
    public var date: Date
    public var percentage: Int
    public var temperature: Double
    public var isConnected: Bool
    public var isCharging: Bool
    /// Pause temperature in force when the sample was taken.
    public var limit: Double
    /// A cooling hold was active.
    public var isPaused: Bool

    public init(
        date: Date,
        percentage: Int,
        temperature: Double,
        isConnected: Bool,
        isCharging: Bool,
        limit: Double,
        isPaused: Bool
    ) {
        self.date = date
        self.percentage = percentage
        self.temperature = temperature
        self.isConnected = isConnected
        self.isCharging = isCharging
        self.limit = limit
        self.isPaused = isPaused
    }
}

/// Local history in JSON Lines format: one sample per line, appended only.
public actor ChargeHistoryStore {
    private let fileURL: URL
    private let retention: TimeInterval
    private static let newline: UInt8 = 0x0A

    public init(fileURL: URL, retentionDays: Int = 30) {
        self.fileURL = fileURL
        self.retention = TimeInterval(max(1, retentionDays)) * 86_400
    }

    public func append(_ sample: HistorySample) throws {
        var line = try JSONEncoder().encode(sample)
        line.append(Self.newline)

        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let descriptor = open(fileURL.path, O_RDWR | O_CREAT | O_APPEND, 0o644)
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        // A crash can leave half a line. Do not glue the new sample to it.
        let end = try handle.seekToEnd()
        if end > 0 {
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1)?.first != Self.newline {
                line.insert(Self.newline, at: 0)
            }
        }
        try handle.write(contentsOf: line)
    }

    /// Returns the retained samples, oldest first. Unreadable lines are skipped.
    public func load() throws -> [HistorySample] {
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }

        let cutoff = Date().addingTimeInterval(-retention)
        let decoder = JSONDecoder()
        var samples: [HistorySample] = []
        var retained = Data()
        var expired = false

        for line in data.split(separator: Self.newline) {
            guard let sample = try? decoder.decode(HistorySample.self, from: Data(line)) else { continue }
            if sample.date < cutoff {
                expired = true
            } else {
                samples.append(sample)
                retained.append(contentsOf: line)
                retained.append(Self.newline)
            }
        }

        if expired {
            // Pruning is housekeeping. If it fails, the old file stays whole.
            try? retained.write(to: fileURL, options: .atomic)
        }
        return samples.sorted { $0.date < $1.date }
    }
}

/// Totals for the samples in a period.
///
/// Time is counted between two neighbouring samples only when they are at most
/// three minutes apart, and it takes the state of the earlier sample. Longer
/// gaps (sleep, app closed) are unknown time and are never counted.
public struct HistorySummary: Equatable, Sendable {
    /// Longest gap between samples that still counts as observed time.
    public static let maximumGap: TimeInterval = 180

    public var chargingMinutes: Double
    /// Charging at or above the pause temperature in force.
    public var hotChargingMinutes: Double
    public var peakTemperature: Double?
    /// Weighted by time.
    public var averageChargingTemperature: Double?
    public var pauseCount: Int
    /// Overall charging speed, cooling pauses included.
    ///
    /// Counts observed, plugged-in time in which the battery was charging or in a
    /// cooling hold, and the net percentage change in that time. Time at a target
    /// (neither charging nor cooling, or already at 100%) is left out. Nil until
    /// there are at least 15 counted minutes and 5% gained.
    public var percentPerHour: Double?
    /// Speed while really charging, without pauses and below 80%, where charging is fast.
    /// Nil until there are at least 5 counted minutes and 5% gained.
    public var chargingPercentPerHour: Double?

    public static func make(from samples: [HistorySample], since: Date) -> HistorySummary {
        let ordered = samples.filter { $0.date >= since }.sorted { $0.date < $1.date }
        var charging: TimeInterval = 0
        var hot: TimeInterval = 0
        var temperatureSeconds = 0.0
        var pauses = 0
        var progressTime: TimeInterval = 0
        var gained = 0
        var fastTime: TimeInterval = 0
        var fastGained = 0

        for (earlier, later) in zip(ordered, ordered.dropFirst()) {
            if !earlier.isPaused && later.isPaused { pauses += 1 }

            let gap = later.date.timeIntervalSince(earlier.date)
            guard gap <= maximumGap else { continue }

            if earlier.isCharging {
                charging += gap
                temperatureSeconds += earlier.temperature * gap
                if earlier.temperature >= earlier.limit { hot += gap }
                if later.isConnected && later.percentage <= 80 {
                    fastTime += gap
                    fastGained += later.percentage - earlier.percentage
                }
            }
            if earlier.isConnected && later.isConnected
                && (earlier.isCharging || earlier.isPaused)
                && earlier.percentage < 100
            {
                progressTime += gap
                gained += later.percentage - earlier.percentage
            }
        }

        return HistorySummary(
            chargingMinutes: charging / 60,
            hotChargingMinutes: hot / 60,
            peakTemperature: ordered.map(\.temperature).max(),
            averageChargingTemperature: charging > 0 ? temperatureSeconds / charging : nil,
            pauseCount: pauses,
            percentPerHour: progressTime >= 900 && gained >= 5
                ? Double(gained) / (progressTime / 3_600)
                : nil,
            chargingPercentPerHour: fastTime >= 300 && fastGained >= 5
                ? Double(fastGained) / (fastTime / 3_600)
                : nil
        )
    }
}

extension HistorySample {
    /// How long the charger has been connected without a break, as far as recorded.
    public static func connectedDuration(_ samples: [HistorySample], now: Date) -> TimeInterval {
        var start: HistorySample?
        for sample in samples.sorted(by: { $0.date > $1.date }) {
            guard sample.isConnected else { break }
            // After a long silence, a different level means the charger may have been away.
            if let later = start, later.date.timeIntervalSince(sample.date) > ChargeForecast.maximumGap,
               abs(later.percentage - sample.percentage) > 2 { break }
            start = sample
        }
        return start.map { max(0, now.timeIntervalSince($0.date)) } ?? 0
    }
}

/// Prepares samples for a line chart.
public enum HistorySeries {
    /// Splits samples (oldest first) at gaps, so a line never crosses missing
    /// data, and thins long series to about `maximumPoints`. The lowest and
    /// highest temperature of every time slice survive the thinning.
    public static func segments(
        _ samples: [HistorySample],
        maximumPoints: Int = 300
    ) -> [[HistorySample]] {
        var segments: [[HistorySample]] = []
        for sample in samples {
            if let previous = segments.last?.last,
               sample.date.timeIntervalSince(previous.date) <= HistorySummary.maximumGap {
                segments[segments.count - 1].append(sample)
            } else {
                segments.append([sample])
            }
        }

        guard samples.count > maximumPoints,
              let first = samples.first?.date,
              let last = samples.last?.date
        else { return segments }

        let slice = max(1, last.timeIntervalSince(first) / Double(max(1, maximumPoints / 2)))
        return segments.map { segment in
            var kept: Set<Int> = [0, segment.count - 1]
            let slices = Dictionary(grouping: segment.indices) {
                Int(segment[$0].date.timeIntervalSince(first) / slice)
            }
            for indices in slices.values {
                if let low = indices.min(by: { segment[$0].temperature < segment[$1].temperature }) {
                    kept.insert(low)
                }
                if let high = indices.max(by: { segment[$0].temperature < segment[$1].temperature }) {
                    kept.insert(high)
                }
            }
            return kept.sorted().map { segment[$0] }
        }
    }
}
