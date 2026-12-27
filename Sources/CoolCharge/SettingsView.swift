import AppKit
import CoolChargeCore
import SwiftUI

enum SettingsTab: Hashable {
    case charging, battery, app, setup
}

/// A menu-bar app has no main window, so it owns its settings window directly.
@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()

    private final class Selection: ObservableObject {
        @Published var tab: SettingsTab = .charging
    }

    private struct Root: View {
        @ObservedObject var selection: Selection
        let model: AppModel
        let updates: UpdateController

        var body: some View {
            SettingsView(model: model, updates: updates, tab: $selection.tab)
        }
    }

    private let selection = Selection()
    private var window: NSWindow?

    func show(_ tab: SettingsTab, model: AppModel, updates: UpdateController) {
        selection.tab = tab
        if window == nil {
            let root = Root(selection: selection, model: model, updates: updates)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "CoolCharge Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var updates: UpdateController
    @Binding var tab: SettingsTab
    @State private var loginEnabled = false  // Read in onAppear; the check is slow.
    @State private var loginMessage: String?

    var body: some View {
        TabView(selection: $tab) {
            charging.tabItem { Label("Charging", systemImage: "bolt") }.tag(SettingsTab.charging)
            battery.tabItem { Label("Battery", systemImage: "heart") }.tag(SettingsTab.battery)
            app.tabItem { Label("App", systemImage: "gearshape") }.tag(SettingsTab.app)
            ScrollView {
                SetupView(model: model) {
                    SettingsWindow.shared.close()
                }
                .padding(20)
            }
            .tabItem { Label("Setup", systemImage: "checkmark.shield") }.tag(SettingsTab.setup)
        }
        .frame(width: 460, height: 520)
    }

    private var charging: some View {
        Form {
            Section {
                Stepper(value: $model.targetPercentage, in: 50...100, step: 5) {
                    row("Stop charging at", value: "\(model.targetPercentage)%")
                }
                .onChange(of: model.targetPercentage) { _ in model.targetChanged() }
                Stepper(value: $model.temperatureLimit, in: 30...45, step: 1) {
                    row("Pause when the battery reaches", value: String(format: "%.0f°C", model.temperatureLimit))
                }
                .onChange(of: model.temperatureLimit) { _ in model.temperatureChanged() }
                Stepper(value: $model.resumeTemperature, in: AppModel.lowestResumeTemperature...model.highestResumeTemperature, step: 1) {
                    row("Start when it cools to", value: String(format: "%.0f°C", model.resumeTemperature))
                }
                .onChange(of: model.resumeTemperature) { _ in model.resumeTemperatureChanged() }
            } footer: {
                note(coolingNote)
            }

            FanSection(model: model, fans: model.fans)

            Section {
                Toggle("Desk mode", isOn: $model.deskModeEnabled)
                    .onChange(of: model.deskModeEnabled) { _ in model.planChanged() }
                if model.deskModeEnabled {
                    Stepper(value: $model.restLevel, in: 40...75, step: 5) {
                        row("Rest at", value: "\(model.restLevel)%")
                    }
                    .onChange(of: model.restLevel) { _ in model.planChanged() }
                    Toggle("Be ready every day", isOn: $model.readyByEnabled)
                        .onChange(of: model.readyByEnabled) { _ in model.planChanged() }
                    if model.readyByEnabled {
                        DatePicker("Reach \(model.targetPercentage)% by", selection: readyByTime, displayedComponents: .hourAndMinute)
                            .onChange(of: model.readyByMinuteOfDay) { _ in model.planChanged() }
                    }
                }
            } footer: {
                note(model.deskModeEnabled && model.readyByEnabled
                    ? "Keep the Mac awake for the most exact time. A sleeping Mac charges more slowly."
                    : "For long days on the charger. The battery rests at a lower level, which is easier on it.")
            }
        }
        .formStyle(.grouped)
    }

    private var coolingNote: String {
        let highest = String(format: "%.0f°C", model.highestResumeTemperature)
        let wait = model.resumeTemperature < model.highestResumeTemperature
            ? "A lower start is cooler but slower. If the battery cannot cool that far in 20 minutes, charging starts at \(highest)."
            : "A pause lasts at least 5 minutes."
        return wait + " Apple’s own heat protection always stays on."
    }

    private var battery: some View {
        Form {
            Section {
                HistoryCard(
                    samples: model.historySamples,
                    summary: model.historySummary,
                    temperatureLimit: model.temperatureLimit
                )
                .groupBoxStyle(PlainGroupBoxStyle())
            }
            if let reading = model.reading {
                Section {
                    row("Health", value: "\(reading.healthPercentage)%")
                    row("Charge cycles", value: "\(reading.cycleCount)")
                    row("Capacity", value: "\(reading.fullCapacityMilliampHours) of \(reading.designCapacityMilliampHours) mAh")
                    row("Adapter", value: reading.adapterRatedWatts > 0
                        ? String(format: "%.1f of %d W", reading.adapterInputWatts, reading.adapterRatedWatts)
                        : "Not connected")
                    row("Mac uses", value: String(format: "%.1f W", reading.systemLoadWatts))
                    row("Battery power", value: String(format: "%+.1f W", reading.batteryPowerWatts))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var app: some View {
        Form {
            Section {
                Toggle("Start at login", isOn: Binding(get: { loginEnabled }, set: { setLogin($0) }))
            } footer: {
                note(loginMessage ?? "Heat protection works only while CoolCharge is open.")
            }
            Section {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { updates.automaticallyChecks },
                    set: { updates.automaticallyChecks = $0 }
                ))
                HStack {
                    row("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Development")
                    Button("Check now") { updates.checkForUpdates() }.disabled(!updates.canCheckForUpdates)
                }
            } footer: {
                note("CoolCharge asks only GitHub, and you approve each update.")
            }
        }
        .formStyle(.grouped)
        .onAppear { loginEnabled = LoginItem.isEnabled }
    }

    private func row(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var readyByTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(
                    bySettingHour: model.readyByMinuteOfDay / 60, minute: model.readyByMinuteOfDay % 60, second: 0, of: Date()
                ) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                model.readyByMinuteOfDay = (parts.hour ?? 9) * 60 + (parts.minute ?? 0)
            }
        )
    }

    private func setLogin(_ enabled: Bool) {
        do {
            try LoginItem.setEnabled(enabled)
            loginMessage = LoginItem.requiresApproval ? "Allow CoolCharge in System Settings, Login Items." : nil
        } catch {
            loginMessage = error.localizedDescription
        }
        loginEnabled = LoginItem.isEnabled
    }
}

private struct FanSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var fans: FanController

    var body: some View {
        if fans.state != .noFans {
            Section {
                switch fans.state {
                case .noFans, .notInstalled:
                    setupRow("Use the fans to cool the battery", button: "Turn on…")
                case .outdated:
                    setupRow("The fan helper needs an update", button: "Update…")
                case .failed(let reason):
                    setupRow(reason, button: "Install again…")
                    removeRow
                case .ready:
                    sliderRow("Fans while charging", level: $model.fanLevel)
                    sliderRow("Fans during Rush", level: $model.rushFanLevel)
                    removeRow
                }
            } footer: {
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .onAppear { fans.updateSpeed() }
        }
    }

    private var note: String {
        if let message = fans.installMessage { return message }
        return fans.isReady
            ? "Only on wall power, while the battery charges or is warm. Quiet leaves the fans to macOS. A hot processor can make them faster."
            : "macOS asks once for your password to install a small helper. It can only set the fan speed."
    }

    private func setupRow(_ title: String, button: String) -> some View {
        HStack {
            Text(title).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if fans.isChanging { ProgressView().controlSize(.small) }
            Button(button) { Task { await fans.install(); model.refresh() } }.disabled(fans.isChanging)
        }
    }

    private var removeRow: some View {
        HStack {
            Text(fans.speed.map { String(format: "Now %.0f RPM", $0) } ?? "Fan helper").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Button("Turn off…") { Task { await fans.remove() } }.disabled(fans.isChanging)
        }
    }

    private func sliderRow(_ title: String, level: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            FanSlider(level: level, name: title) { model.fanLevelChanged() }.frame(width: 150)
            Text(FanSlider.title(level.wrappedValue)).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

/// The settings form already draws a box around each section.
private struct PlainGroupBoxStyle: GroupBoxStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            configuration.label
            configuration.content
        }
    }
}
