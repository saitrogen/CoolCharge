import Charts
import CoolChargeCore
import SwiftUI

struct HistoryCard: View {
    let samples: [HistorySample]
    let summary: HistorySummary
    let temperatureLimit: Double

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: HistorySample?

    private static let window: TimeInterval = 24 * 3_600

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                tiles
                Divider()
                trend
            }
            .padding(.vertical, 3)
        } label: {
            Label("Last 7 Days", systemImage: "chart.xyaxis.line")
                .font(.subheadline.weight(.semibold))
        }
    }

    // MARK: - Stat tiles

    private var hasData: Bool { summary.peakTemperature != nil }

    private var tiles: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                tile(
                    value: hasData ? duration(summary.hotChargingMinutes) : "–",
                    label: "Charged hot"
                )
                Divider().frame(height: 38)
                tile(
                    value: summary.peakTemperature.map { String(format: "%.1f°C", $0) } ?? "–",
                    label: "Peak"
                )
                Divider().frame(height: 38)
                tile(value: hasData ? "\(summary.pauseCount)" : "–", label: "Pauses")
            }
            if summary.chargingMinutes > 0 {
                Text("Hot time is out of \(duration(summary.chargingMinutes)) of observed charging.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func tile(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.headline.monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func duration(_ minutes: Double) -> String {
        if minutes > 0 && minutes < 1 { return "<1 min" }
        let total = Int(minutes.rounded())
        if total < 60 { return "\(total) min" }
        return "\(total / 60) h \(total % 60) min"
    }

    // MARK: - 24-hour temperature line

    @ViewBuilder
    private var trend: some View {
        let now = Date()
        let start = now.addingTimeInterval(-Self.window)
        let recent = samples
            .filter { $0.date >= start && $0.date <= now }
            .sorted { $0.date < $1.date }
        let segments = HistorySeries.segments(recent)

        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Temperature · 24 hours")
                    .foregroundStyle(.primary)
                Spacer()
                if let hovered, !recent.isEmpty {
                    Text(readout(hovered))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .font(.caption)

            if segments.contains(where: { $0.count > 1 }) {
                chart(recent: recent, segments: segments, domain: start...now)
            } else {
                emptyState
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 3) {
            Text("Collecting temperature data")
                .font(.caption.weight(.medium))
            Text("The line appears after a few minutes of monitoring.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 90)
        .accessibilityElement(children: .combine)
    }

    private var lineColor: Color {
        colorScheme == .dark
            ? Color(red: 0x33 / 255, green: 0x8C / 255, blue: 0xED / 255)
            : Color(red: 0x25 / 255, green: 0x7D / 255, blue: 0xE0 / 255)
    }

    private func chart(
        recent: [HistorySample],
        segments: [[HistorySample]],
        domain: ClosedRange<Date>
    ) -> some View {
        let temperatures = recent.map(\.temperature) + [temperatureLimit]
        let low = ((temperatures.min() ?? temperatureLimit) - 1).rounded(.down)
        let high = ((temperatures.max() ?? temperatureLimit) + 2).rounded(.up)

        return Chart {
            RuleMark(y: .value("Pause limit", temperatureLimit))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .foregroundStyle(Color.secondary)

            ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                ForEach(Array(segment.enumerated()), id: \.offset) { _, sample in
                    LineMark(
                        x: .value("Time", sample.date),
                        y: .value("Temperature", sample.temperature),
                        series: .value("Run", index)
                    )
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(lineColor)
                }
                // A lone sample has no line to draw.
                if segment.count == 1, let sample = segment.first {
                    PointMark(
                        x: .value("Time", sample.date),
                        y: .value("Temperature", sample.temperature)
                    )
                    .symbolSize(12)
                    .foregroundStyle(lineColor)
                }
            }

            if let hovered {
                RuleMark(x: .value("Time", hovered.date))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                PointMark(
                    x: .value("Time", hovered.date),
                    y: .value("Temperature", hovered.temperature)
                )
                .symbolSize(110)
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                PointMark(
                    x: .value("Time", hovered.date),
                    y: .value("Temperature", hovered.temperature)
                )
                .symbolSize(50)
                .foregroundStyle(lineColor)
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: low...high)
        .chartXAxis {
            AxisMarks(values: hourTicks(in: domain)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel(format: .dateTime.hour())
            }
        }
        .chartYAxis {
            // The rule is labelled on the axis, where the line cannot cross the text.
            AxisMarks(values: [temperatureLimit]) {
                AxisValueLabel {
                    Text(String(format: "Pause %.0f°", temperatureLimit))
                        .foregroundStyle(.primary)
                }
            }
            AxisMarks(values: degreeTicks(low: low, high: high)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1))
                    .foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let degrees = value.as(Double.self) {
                        Text(String(format: "%.0f°", degrees))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle()
                    .fill(.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase else {
                            hovered = nil
                            return
                        }
                        let x = location.x - geometry[proxy.plotAreaFrame].origin.x
                        guard let date: Date = proxy.value(atX: x) else {
                            hovered = nil
                            return
                        }
                        hovered = nearest(to: date, in: recent)
                    }
            }
        }
        .frame(height: 90)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery temperature over the last 24 hours")
        .accessibilityValue(spokenSummary(recent))
    }

    /// Every sixth clock hour, leaving room for the last label at the right edge.
    private func hourTicks(in domain: ClosedRange<Date>) -> [Date] {
        let calendar = Calendar.current
        let last = domain.upperBound.addingTimeInterval(-3 * 3_600)
        return [0, 6, 12, 18]
            .flatMap { hour in
                [domain.lowerBound, domain.upperBound].compactMap {
                    calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0)
                }
            }
            .filter { $0 >= domain.lowerBound && $0 <= last }
    }

    /// Round temperatures that do not crowd the pause label.
    private func degreeTicks(low: Double, high: Double) -> [Double] {
        let step = high - low > 20 ? 10.0 : 5.0
        return Array(stride(from: (low / step).rounded(.up) * step, through: high, by: step))
            .filter { abs($0 - temperatureLimit) >= step * 0.8 }
    }

    /// Nil over a gap, so the readout never invents a value.
    private func nearest(to date: Date, in recent: [HistorySample]) -> HistorySample? {
        let distance = { (sample: HistorySample) in abs(sample.date.timeIntervalSince(date)) }
        guard let sample = recent.min(by: { distance($0) < distance($1) }),
              distance(sample) <= HistorySummary.maximumGap
        else { return nil }
        return sample
    }

    private func readout(_ sample: HistorySample) -> String {
        let time = sample.date.formatted(date: .omitted, time: .shortened)
        return "\(time) · \(String(format: "%.1f°C", sample.temperature)) · \(sample.percentage)%"
    }

    private func spokenSummary(_ recent: [HistorySample]) -> String {
        let temperatures = recent.map(\.temperature)
        guard let latest = recent.last,
              let low = temperatures.min(),
              let high = temperatures.max()
        else { return "No data" }
        return String(
            format: "Latest %.1f degrees Celsius. Lowest %.1f, highest %.1f. Pause limit %.0f.",
            latest.temperature, low, high, temperatureLimit
        )
    }
}
