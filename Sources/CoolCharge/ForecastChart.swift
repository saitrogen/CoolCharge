import CoolChargeCore
import SwiftUI

/// Solid line: recorded charge. Dotted line: expected charge. Orange: cooling pauses.
struct ForecastChart: View {
    let forecast: ChargeForecast
    let theme: PanelTheme
    @State private var pointer: CGFloat?

    private var now: Date { forecast.now }
    private let axisHeight: CGFloat = 22

    var body: some View {
        GeometryReader { geometry in
            let plot = Plot(forecast: forecast, size: geometry.size, axisHeight: axisHeight)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in draw(in: &context, plot: plot) }
                axisLabels(plot)
                targetLabel(plot)
                marker(plot)
                if let pointer { inspector(plot, x: pointer) }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location): pointer = location.x
                case .ended: pointer = nil
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Charge over time")
        .accessibilityValue(accessibilityValue)
    }

    private func draw(in context: inout GraphicsContext, plot: Plot) {
        for segment in forecast.pastSegments where segment.count > 1 {
            let points = ChargeForecast.outline(of: segment).map { plot.point($0.date, Double($0.percentage)) }
            var area = Path()
            area.addLines([CGPoint(x: points[0].x, y: plot.base)] + points + [CGPoint(x: points.last!.x, y: plot.base)])
            area.closeSubpath()
            context.fill(area, with: .color(theme.cool.opacity(0.2)))
            var line = Path()
            line.addLines(points)
            context.stroke(line, with: .color(theme.cool), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
        }

        for pause in forecast.pauses {
            let points = forecast.past.filter { pause.contains($0.date) }.map { plot.point($0.date, Double($0.percentage)) }
            guard let first = points.first, let last = points.last else { continue }
            var line = Path()
            line.move(to: first)
            line.addLine(to: CGPoint(x: max(last.x, first.x + 3), y: last.y))
            context.stroke(line, with: .color(theme.heat), style: StrokeStyle(lineWidth: 6))
        }

        if forecast.future.count > 1 {
            var line = Path()
            line.addLines(forecast.future.map { plot.point($0.date, $0.percentage) })
            context.stroke(line, with: .color(theme.cool), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [0.5, 6]))
        }

        context.fill(Path(CGRect(x: 0, y: plot.base, width: plot.size.width, height: 1)), with: .color(theme.line))
    }

    private func marker(_ plot: Plot) -> some View {
        let level = forecast.future.first?.percentage ?? Double(forecast.past.last?.percentage ?? 50)
        return Circle()
            .fill(isCooling ? theme.heat : theme.cool)
            .overlay(Circle().stroke(theme.background, lineWidth: 3))
            .frame(width: 16, height: 16)
            .position(plot.point(now, level))
    }

    private var isCooling: Bool {
        if case .cooling = forecast.state { return true }
        return false
    }

    @ViewBuilder
    private func targetLabel(_ plot: Plot) -> some View {
        if let arrival = forecast.arrival, arrival.date <= forecast.domain.upperBound, pointer == nil {
            let point = plot.point(arrival.date, arrival.percentage)
            Text("\(Int(arrival.percentage))%")
                .font(.system(size: 11))
                .foregroundStyle(theme.quietInk)
                .position(x: min(plot.size.width - 22, point.x + 8), y: point.y - 12)
        }
    }

    private func axisLabels(_ plot: Plot) -> some View {
        let nowX = plot.x(now)
        let hour = Date.FormatStyle.dateTime.hour()
        return ZStack {
            Text("Now").fontWeight(.semibold).foregroundStyle(theme.ink).position(x: nowX, y: plot.labelY)
            ForEach(plot.hourTicks(avoiding: nowX), id: \.self) { date in
                Text(date.formatted(hour)).foregroundStyle(theme.quietInk).position(x: plot.x(date), y: plot.labelY)
            }
        }
        .font(.system(size: 11))
    }

    /// Follows the pointer over recorded data and over the expected path.
    @ViewBuilder
    private func inspector(_ plot: Plot, x: CGFloat) -> some View {
        let date = plot.date(x)
        if let detail = detail(at: date) {
            let point = plot.point(detail.date, detail.level)
            Path { $0.move(to: CGPoint(x: point.x, y: 24)); $0.addLine(to: CGPoint(x: point.x, y: plot.base)) }
                .stroke(theme.quietInk.opacity(0.6), lineWidth: 1)
            Text(detail.text)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(theme.ink)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(theme.well, in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
                .position(x: min(plot.size.width - 84, max(84, point.x)), y: 12)
        }
    }

    private func detail(at date: Date) -> (date: Date, level: Double, text: String)? {
        if date <= now {
            guard let sample = forecast.sample(near: date) else { return nil }
            let time = sample.date.formatted(date: .omitted, time: .shortened)
            let suffix = sample.isPaused ? ", cooling" : ""
            return (sample.date, Double(sample.percentage),
                    "\(time)  \(sample.percentage)%  \(String(format: "%.1f°C", sample.temperature))\(suffix)")
        }
        guard let level = forecast.expectedLevel(at: date) else { return nil }
        return (date, level, "about \(date.formatted(date: .omitted, time: .shortened))  \(Int(level.rounded()))%")
    }

    private var accessibilityValue: String {
        guard let arrival = forecast.arrival else { return "No change expected" }
        return "\(Int(arrival.percentage)) percent at about \(arrival.date.formatted(date: .omitted, time: .shortened))"
    }

    private struct Plot {
        let size: CGSize
        let base: CGFloat
        private let domain: ClosedRange<Date>
        private let levels: ClosedRange<Double>

        init(forecast: ChargeForecast, size: CGSize, axisHeight: CGFloat) {
            self.size = size
            base = size.height - axisHeight
            domain = forecast.domain
            let values = forecast.past.map { Double($0.percentage) } + forecast.future.map(\.percentage)
            let low = values.min() ?? 0, high = values.max() ?? 100
            // At least 40 points tall, so a 1% change does not look like a cliff.
            let middle = (low + high) / 2, half = max(20, (high - low) / 2)
            levels = (middle - half)...(middle + half)
        }

        var labelY: CGFloat { size.height - 9 }

        func x(_ date: Date) -> CGFloat {
            size.width * date.timeIntervalSince(domain.lowerBound) / domain.upperBound.timeIntervalSince(domain.lowerBound)
        }

        func date(_ x: CGFloat) -> Date {
            domain.lowerBound + domain.upperBound.timeIntervalSince(domain.lowerBound) * x / max(1, size.width)
        }

        func point(_ date: Date, _ level: Double) -> CGPoint {
            let top: CGFloat = 34, bottom = base - 16
            let share = (level - levels.lowerBound) / (levels.upperBound - levels.lowerBound)
            return CGPoint(x: x(date), y: bottom - (bottom - top) * share)
        }

        func hourTicks(avoiding nowX: CGFloat) -> [Date] {
            let hours = domain.upperBound.timeIntervalSince(domain.lowerBound) / 3_600
            let step = hours > 14 ? 6 : hours > 7 ? 3 : 1
            let calendar = Calendar.current
            let start = calendar.startOfDay(for: domain.lowerBound)
            return (0...40).compactMap { calendar.date(byAdding: .hour, value: $0 * step, to: start) }
                .filter { domain.contains($0) && x($0) > 20 && x($0) < size.width - 20 && abs(x($0) - nowX) > 40 }
        }
    }
}
