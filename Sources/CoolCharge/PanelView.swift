import CoolChargeCore
import SwiftUI

/// Answers one question: is my battery okay, and what happens next?
struct PanelView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updates: UpdateController
    @Environment(\.colorScheme) private var colorScheme

    private var theme: PanelTheme { PanelTheme(colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let reading = model.reading, let forecast = model.forecast {
                headline(reading, PanelText(forecast: forecast, model: model))
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                ForecastChart(forecast: forecast, theme: theme)
                    .frame(height: 158)
                    .padding(.top, 6)
            } else {
                ProgressView("Reading the battery")
                    .frame(maxWidth: .infinity, minHeight: 210)
            }
            if let problem = model.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.ink)
                    .lineLimit(3)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            actions.padding(16)
        }
        .frame(width: 336)
        .background(theme.background)
    }

    private func headline(_ reading: BatteryReading, _ text: PanelText) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(text.title)
                Spacer()
                Text("\(reading.percentage)%").monospacedDigit()
            }
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(theme.ink)

            HStack(alignment: .firstTextBaseline) {
                Text(text.detail).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Text(String(format: "%.1f°C", reading.temperatureCelsius))
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.system(size: 12.5))
            .foregroundStyle(theme.quietInk)
        }
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            mainButton
                .buttonStyle(PanelButtonStyle(theme: theme, isPrimary: true, isQuiet: isChargingAutomatically))

            Menu {
                Button("Hold at this level") { model.holdNow() }
                    .disabled(!canCommand || !isConnected || isManualHold)
                Button("Charge to 100%") { model.chargeNow(to: 100) }
                    .disabled(!canCommand || !isConnected)
                Divider()
                Button("Battery details…") { showSettings(.battery) }
                Button("Check for updates…") { updates.checkForUpdates() }
                    .disabled(!updates.canCheckForUpdates)
                Divider()
                Button("Quit CoolCharge") { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(PanelButtonStyle(theme: theme))
            .fixedSize()
            .accessibilityLabel("More actions")

            Button { showSettings(.charging) } label: { Image(systemName: "gearshape") }
                .buttonStyle(PanelButtonStyle(theme: theme))
                .accessibilityLabel("Settings")
        }
    }

    @ViewBuilder
    private var mainButton: some View {
        if model.reading != nil, !model.chargeControlReady, model.backendSetupState != .checking {
            Button("Finish setup") { showSettings(.setup) }
        } else {
            switch model.mode {
            case .override, .manualHold:
                Button("Back to automatic") { model.resumeAutomatic() }.disabled(!canCommand)
            case .automatic, .thermalHold:
                let isFull = (model.reading?.percentage ?? 0) >= model.targetPercentage
                Button(isFull ? "Charge to 100%" : isChargingAutomatically ? "Skip cooling breaks" : "Charge now") {
                    model.chargeNow(to: isFull ? 100 : model.targetPercentage)
                }
                .disabled(!canCommand || !isConnected || model.reading?.percentage == 100)
                .help(isConnected ? "Charges now, even if the battery is warm" : "Connect the charger first")
            }
        }
    }

    /// Skipping the breaks is allowed, but it must not look like the recommended choice.
    private var isChargingAutomatically: Bool {
        model.mode == .automatic && model.reading?.isCharging == true && model.chargeControlReady
    }

    private var isManualHold: Bool {
        if case .manualHold = model.mode { return true }
        return false
    }

    private var canCommand: Bool { model.chargeControlReady && !model.isCommandPending }
    private var isConnected: Bool { model.reading?.isConnected == true }

    private func showSettings(_ tab: SettingsTab) {
        SettingsWindow.shared.show(tab, model: model, updates: updates)
    }
}

/// The words for each state.
@MainActor
struct PanelText {
    let title: String
    let detail: String

    init(forecast: ChargeForecast, model: AppModel) {
        let arrival = forecast.arrival.map {
            "\(Int($0.percentage))% at about \($0.date.formatted(date: .omitted, time: .shortened))"
        }
        guard model.chargeControlReady || model.backendSetupState == .checking else {
            title = "Watching only"
            detail = model.setupAttentionSummary
            return
        }
        switch forecast.state {
        case .onBattery:
            title = "On battery"
            detail = Int(forecast.level) < model.plugInTarget
                ? "Plug in to charge to \(model.plugInTarget)%"
                : "No need to plug in now"
        case .charging:
            title = "Charging"
            detail = arrival ?? "Almost at \(model.automaticTarget)%"
        case .cooling(let until?):
            title = "Cooling down"
            let minutes = max(1, Int((until.timeIntervalSince(forecast.now) / 60).rounded(.up)))
            detail = "Charging can continue in \(minutes) \(minutes == 1 ? "minute" : "minutes")"
        case .cooling(nil):
            title = "Cooling down"
            detail = String(format: "Charging continues at %.0f°C", model.resumeTemperature)
        case .resting(let start?, let deadline?):
            title = "Resting"
            let time = { (date: Date) in date.formatted(date: .omitted, time: .shortened) }
            detail = "Starts at \(time(start)) to be ready by \(time(deadline))"
        case .resting:
            title = "Resting"
            detail = "Desk mode is on, the adapter runs the Mac"
        case .atTarget:
            title = "Charged"
            detail = "The adapter runs the Mac"
        case .onHold:
            title = "On hold"
            detail = "Stays here until you unplug or go back"
        case .boosting(let target):
            title = "Charging now"
            detail = arrival.map { "\($0), heat rule off" } ?? "To \(target)%, heat rule off"
        case .waiting:
            title = "Plugged in"
            detail = "Charging has not started yet"
        }
    }
}
