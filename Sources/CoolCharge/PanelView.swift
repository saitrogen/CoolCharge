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
                    .frame(height: 146)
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
            ModePicker(selection: model.panelMode, theme: theme) { model.select($0) }
                .disabled(model.reading == nil || !model.chargeControlReady || model.isCommandPending)
                .padding(.horizontal, 12)
                .padding(.top, 12)
            FanRow(model: model, fans: model.fans, theme: theme)
            HStack(spacing: 6) {
                situation
                Spacer(minLength: 0)
                appMenu
            }
            .frame(minHeight: 40)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 12)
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

    /// The one line that adapts: what is useful to do or know right now.
    @ViewBuilder
    private var situation: some View {
        if model.reading != nil, !model.chargeControlReady, model.backendSetupState != .checking {
            Button("Finish setup") { showSettings(.setup) }.buttonStyle(ChipStyle(theme: theme, isSelected: true))
        } else if let reading = model.reading {
            switch model.panelMode {
            case .automatic: automaticSituation(reading)
            case .adapterOnly: note(reading.isConnected ? "Until you unplug or choose another mode" : "The battery will not charge")
            case .desk: deskOptions
            case .rush: rushOptions(reading)
            }
        }
    }

    @ViewBuilder
    private func automaticSituation(_ reading: BatteryReading) -> some View {
        if let hours = model.deskHintHours {
            note("Plugged in \(hours) hours. A lower level is easier on the battery.")
            Button("Use Desk") { model.select(.desk) }.buttonStyle(ChipStyle(theme: theme))
            Button { model.hideDeskHint() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                .buttonStyle(.plain)
                .foregroundStyle(theme.quietInk)
                .accessibilityLabel("Hide this suggestion")
                .help("Hide this suggestion for two weeks")
        } else if !reading.isConnected {
            note("Choose now what happens when you plug in")
        } else if reading.percentage < 100 {
            note("Leaving soon?")
            Button { model.rush(to: 100) } label: { rushLabel("Rush to 100%", target: 100, isConnected: true) }
                .buttonStyle(ChipStyle(theme: theme))
                .disabled(model.isCommandPending)
                .help("Charges without cooling breaks")
        }
    }

    @ViewBuilder
    private func rushOptions(_ reading: BatteryReading) -> some View {
        if case .overrideDone(let target, _) = model.mode {
            note("Kept at \(target)% until you unplug, for up to 3 hours")
        } else {
            ForEach([80, 100].filter { $0 > reading.percentage }, id: \.self) { target in
                Button { model.rush(to: target) } label: {
                    rushLabel("\(target)%", target: target, isConnected: reading.isConnected)
                }
                .buttonStyle(ChipStyle(theme: theme, isSelected: model.rushTarget == target))
                .disabled(model.isCommandPending)
                .accessibilityLabel("Rush to \(target) percent")
                .accessibilityAddTraits(model.rushTarget == target ? .isSelected : [])
            }
        }
    }

    /// Always an estimate, so the time is never shown to the minute.
    private func rushLabel(_ title: String, target: Int, isConnected: Bool) -> some View {
        let duration = model.rushDuration(to: target)
        let minutes = max(5, Int((duration / 300).rounded(.up)) * 5)
        let length = minutes < 60 ? "\(minutes) min" : minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
        return HStack(spacing: 5) {
            Text(title).fontWeight(.semibold)
            Text("~\(length)").accessibilityLabel("about \(length)").foregroundStyle(theme.quietInk)
        }
    }

    @ViewBuilder
    private var deskOptions: some View {
        Menu("Rest at \(model.restLevel)%") {
            ForEach(Array(stride(from: 40, through: 75, by: 5)), id: \.self) { level in
                Button("\(level)%") { model.restLevel = level; model.planChanged() }
            }
        }
        .chipMenu(theme)
        Menu(model.readyByEnabled ? "Ready by \(Self.time(model.readyByMinuteOfDay))" : "Ready by: off") {
            Button("Off") { model.readyByEnabled = false; model.planChanged() }
            Divider()
            ForEach(5..<13, id: \.self) { hour in
                Button(Self.time(hour * 60)) {
                    model.readyByMinuteOfDay = hour * 60
                    model.readyByEnabled = true
                    model.planChanged()
                }
            }
            Divider()
            Button("Other time…") { showSettings(.charging) }
        }
        .chipMenu(theme)
    }

    private static func time(_ minuteOfDay: Int) -> String {
        let start = Calendar.current.startOfDay(for: Date())
        let date = Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: start) ?? start
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(theme.quietInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var appMenu: some View {
        Menu {
            Button("Settings…") { showSettings(.charging) }
            Button("Battery details…") { showSettings(.battery) }
            Button("Check for updates…") { updates.checkForUpdates() }
                .disabled(!updates.canCheckForUpdates)
            Divider()
            Button("Quit CoolCharge") { NSApplication.shared.terminate(nil) }
        } label: {
            Image(systemName: "gearshape").font(.system(size: 13))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(theme.quietInk)
        .fixedSize()
        .accessibilityLabel("Settings and more")
    }

    private func showSettings(_ tab: SettingsTab) {
        SettingsWindow.shared.show(tab, model: model, updates: updates)
    }
}

/// A quick way to make the Mac quiet or cool. Hidden until the user turns fan control on.
private struct FanRow: View {
    @ObservedObject var model: AppModel
    @ObservedObject var fans: FanController
    let theme: PanelTheme

    var body: some View {
        if fans.isReady, model.reading?.isConnected == true {
            HStack(spacing: 10) {
                Image(systemName: "fan.fill").font(.system(size: 13)).foregroundStyle(theme.quietInk)
                FanSlider(level: $model.currentFanLevel, name: model.panelMode == .rush ? "Rush fan speed" : "Fan speed") {
                    model.fanLevelChanged()
                }
                Text(FanSlider.title(model.currentFanLevel))
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(theme.ink)
                    .fixedSize()
                if let speed = fans.speed {
                    Text("\(Int(speed)) RPM")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(theme.quietInk)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .help("Quiet leaves the fans to macOS")
        }
    }
}

struct FanSlider: View {
    @Binding var level: Int
    let name: String
    let onChange: () -> Void

    var body: some View {
        Slider(
            value: Binding(get: { Double(level) }, set: { level = Int(($0 / 10).rounded()) * 10 }),
            in: Double(FanPolicy.levels.lowerBound)...Double(FanPolicy.levels.upperBound)
        )
        .controlSize(.small)
        .onChange(of: level) { _ in onChange() }
        .accessibilityLabel(name)
        .accessibilityValue(Self.title(level))
    }

    static func title(_ level: Int) -> String {
        level <= FanPolicy.macOSLevel ? "Quiet" : level >= 100 ? "Full" : "\(level)%"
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
            detail = model.armedAction == .adapterOnly
                ? "Adapter only starts when you plug in"
                : model.armedAction != nil
                ? "Rush starts when you plug in"
                : Int(forecast.level) < model.plugInTarget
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
            detail = String(format: "Charging starts at %.0f°C", model.currentResumeTemperature)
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
            title = "Adapter only"
            detail = "Battery stays at about \(Int(forecast.level))%"
        case .boosting(let target):
            title = "Rushing"
            detail = "No cooling breaks, ends at \(target)%"
        case .boostDone(let target):
            title = "Ready to go"
            detail = target == 100 ? "Fully charged" : "Charged to \(target)%"
        case .waiting:
            title = "Plugged in"
            detail = "Charging has not started yet"
        }
    }
}
