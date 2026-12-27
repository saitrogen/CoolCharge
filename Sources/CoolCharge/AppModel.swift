import AppKit
import CoolChargeCore
import Foundation
import SwiftUI

/// The four choices on the panel.
enum PanelMode: CaseIterable {
    case automatic, adapterOnly, desk, rush
}

/// A choice made on battery. It starts when the charger is connected.
enum ArmedAction: Equatable {
    case adapterOnly
    case rush(to: Int)
}

enum BackendSetupState: Equatable {
    case checking
    case notInstalled
    case daemonUnavailable
    case ready
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var reading: BatteryReading?
    @Published private(set) var mode: ControlMode = .automatic
    @Published private(set) var message = "Reading battery…"
    /// A failure the user should see. Cleared by the next success.
    @Published private(set) var problem: String? {
        didSet { if problem != nil { problemDate = now() } }
    }
    private var problemDate = Date.distantPast
    private var isReadingProblem = false
    @Published private(set) var backendAvailable = false
    @Published private(set) var backendSetupState: BackendSetupState = .checking
    @Published private(set) var appleChargingPolicyStatus: AppleChargingPolicyStatus = .unavailable
    @Published private(set) var appleSettingsConfirmed: Bool
    @Published private(set) var isCommandPending = false
    @Published private(set) var pollingInterval: TimeInterval = TelemetryPollingPolicy.backgroundInterval
    @Published var targetPercentage: Int {
        didSet { defaults.set(targetPercentage, forKey: Keys.target) }
    }
    @Published var temperatureLimit: Double {
        didSet { defaults.set(temperatureLimit, forKey: Keys.temperature) }
    }

    /// The start temperature the user chose. Nil follows the pause temperature.
    @Published private var chosenResumeTemperature: Double? {
        didSet { defaults.set(chosenResumeTemperature, forKey: Keys.resumeTemperature) }
    }

    let fans: FanController
    /// The fan speed on wall power while the battery charges or cools.
    @Published var fanLevel: Int {
        didSet { defaults.set(fanLevel, forKey: Keys.fanLevel) }
    }
    @Published var rushFanLevel: Int {
        didSet { defaults.set(rushFanLevel, forKey: Keys.rushFanLevel) }
    }

    /// Desk mode rests the battery at `restLevel` instead of the full target.
    @Published var deskModeEnabled: Bool {
        didSet { defaults.set(deskModeEnabled, forKey: Keys.deskMode) }
    }
    @Published var restLevel: Int {
        didSet { defaults.set(restLevel, forKey: Keys.restLevel) }
    }
    @Published var readyByEnabled: Bool {
        didSet { defaults.set(readyByEnabled, forKey: Keys.readyByEnabled) }
    }
    @Published var readyByMinuteOfDay: Int {
        didSet { defaults.set(readyByMinuteOfDay, forKey: Keys.readyByMinute) }
    }
    @Published private(set) var plan: ChargePlan?
    @Published private(set) var armedAction: ArmedAction?
    private var armedAt = Date.distantPast
    /// A rush that ended because the charger was disconnected. A loose plug must not cancel it.
    private var interruptedRush: (target: Int, date: Date)?
    @Published private(set) var rushTarget: Int {
        didSet { defaults.set(rushTarget, forKey: Keys.rushTarget) }
    }
    @Published private var deskHintHiddenUntil: Date {
        didSet { defaults.set(deskHintHiddenUntil, forKey: Keys.deskHintHiddenUntil) }
    }
    @Published private(set) var backendStatus: BattStatus?
    @Published private(set) var historySamples: [HistorySample] = []
    @Published private(set) var historySummary = HistorySummary.make(from: [], since: .distantPast)

    private enum Keys {
        static let fanLevel = "fanLevel"
        static let rushFanLevel = "rushFanLevel"
        static let deskMode = "deskModeEnabled"
        static let rushTarget = "rushTarget"
        static let deskHintHiddenUntil = "deskHintHiddenUntil"
        static let restLevel = "restLevel"
        static let readyByEnabled = "readyByEnabled"
        static let readyByMinute = "readyByMinuteOfDay"
        static let target = "targetPercentage"
        static let temperature = "temperatureLimit"
        static let resumeTemperature = "resumeTemperature"
        static let appleSettingsConfirmed = "appleSettingsConfirmed"
    }

    private let defaults: UserDefaults
    private let reader: any TelemetrySource
    private let batt: any ChargeBackend
    private let inspectApplePolicy: @Sendable () -> AppleChargingPolicyStatus
    private let now: () -> Date
    private var timer: Timer?
    private var isRefreshing = false
    private var hasStarted = false
    private var menuIsPresented = false
    private var refreshRequestedAfterCurrent = false
    private var queuedReadinessCheck = false
    private var nextReadinessCheck = Date.distantPast
    private var didSynchronizeBackend = false
    private var lastRequestedLimit: Int?
    private let systemEvents = SystemEvents()
    private var terminationObserver: NSObjectProtocol?
    private let historyStore: ChargeHistoryStore
    /// True from the sleep notification until a full wake. Background wakes keep it true.
    private var isAsleep = false
    private var lastSampleDate: Date?
    /// True until the first decision after the charger is connected.
    private var awaitsCharger = false

    private static let historyDays = 7.0
    /// The app gets only short background wakes during sleep, so it checks quickly.
    private static let asleepInterval: TimeInterval = 15
    /// macOS refreshes the sensor about every 60 seconds. Older data is from before sleep.
    private static let maximumSampleAge: TimeInterval = 90

    static var historyURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CoolCharge/history.jsonl")
    }

    private let minimumHoldDuration: TimeInterval = 300
    private let requiredCoolReadings = 2

    init(
        defaults: UserDefaults = .standard,
        reader: any TelemetrySource = BatteryReader(),
        batt: any ChargeBackend = BattClient(),
        fanBackend: any FanBackend = FanClient(),
        historyURL: URL = AppModel.historyURL,
        inspectApplePolicy: @escaping @Sendable () -> AppleChargingPolicyStatus = {
            AppleChargingPolicyInspector.inspectSystemPreferences()
        },
        now: @escaping () -> Date = { Date() },
        startsAutomatically: Bool = true
    ) {
        self.defaults = defaults
        self.reader = reader
        self.batt = batt
        fans = FanController(backend: fanBackend)
        fanLevel = defaults.object(forKey: Keys.fanLevel) as? Int ?? 60
        rushFanLevel = defaults.object(forKey: Keys.rushFanLevel) as? Int ?? 100
        self.inspectApplePolicy = inspectApplePolicy
        self.now = now
        historyStore = ChargeHistoryStore(fileURL: historyURL)
        let savedTarget = defaults.integer(forKey: Keys.target)
        targetPercentage = savedTarget == 0 ? 80 : savedTarget
        let savedTemperature = defaults.double(forKey: Keys.temperature)
        temperatureLimit = savedTemperature == 0 ? 35 : savedTemperature
        chosenResumeTemperature = defaults.object(forKey: Keys.resumeTemperature) as? Double
        appleSettingsConfirmed = defaults.bool(forKey: Keys.appleSettingsConfirmed)
        deskModeEnabled = defaults.bool(forKey: Keys.deskMode)
        rushTarget = defaults.object(forKey: Keys.rushTarget) as? Int ?? 100
        deskHintHiddenUntil = defaults.object(forKey: Keys.deskHintHiddenUntil) as? Date ?? .distantPast
        let savedRestLevel = defaults.integer(forKey: Keys.restLevel)
        restLevel = savedRestLevel == 0 ? 60 : savedRestLevel
        readyByEnabled = defaults.bool(forKey: Keys.readyByEnabled)
        readyByMinuteOfDay = defaults.object(forKey: Keys.readyByMinute) as? Int ?? 9 * 60
        backendAvailable = false
        guard startsAutomatically else { return }
        Task { @MainActor [weak self] in
            self?.start()
        }
    }

    static let lowestResumeTemperature = 25.0

    var highestResumeTemperature: Double {
        temperatureLimit - ChargePolicy.minimumResumeDelta
    }

    /// Charging starts at or below this temperature, after a pause or when the charger is connected.
    var resumeTemperature: Double {
        get { min(highestResumeTemperature, max(Self.lowestResumeTemperature, chosenResumeTemperature ?? highestResumeTemperature)) }
        set { chosenResumeTemperature = newValue }
    }

    /// The temperature that ends the present pause. It rises when the battery cools too slowly.
    var currentResumeTemperature: Double {
        guard case .thermalHold(let since, _, _) = mode else { return resumeTemperature }
        return policy.resumeTemperature(heldSince: since, now: now())
    }

    var menuBarTitle: String {
        guard let reading else { return "--°" }
        return String(format: "%.0f°", reading.temperatureCelsius)
    }

    var menuBarBatteryLevel: Double {
        guard let reading else { return 0 }
        return min(1, max(0, Double(reading.percentage) / 100))
    }

    var menuBarBadgeSymbol: String? {
        guard let reading else { return nil }
        switch mode {
        case .thermalHold:
            return "snowflake"
        case .manualHold:
            return "pause.fill"
        case .overrideDone:
            return "powerplug.fill"
        case .override:
            return "bolt.fill"
        case .automatic:
            guard reading.isConnected else { return nil }
            return reading.isCharging ? "bolt.fill" : "powerplug.fill"
        }
    }

    var menuBarAccessibilityLabel: String {
        guard let reading else { return "CoolCharge is reading the battery" }
        let powerState: String
        if !reading.isConnected {
            powerState = "on battery"
        } else if reading.isCharging {
            powerState = "charging"
        } else {
            powerState = "connected to power and not charging"
        }
        return String(
            format: "Battery %d percent, %@, temperature %.1f degrees Celsius",
            reading.percentage,
            powerState,
            reading.temperatureCelsius
        )
    }

    private var formattedTemperatureLimit: String {
        String(format: "%.0f°C", temperatureLimit)
    }

    var chargeControlReady: Bool {
        backendAvailable && isControlAllowed
    }

    private var isControlAllowed: Bool {
        usesNativeControl || (appleSettingsConfirmed && !appleChargingPolicyStatus.hasActivePolicy)
    }

    /// On macOS 27, `batt` controls charging through Apple's own charge limit. That policy
    /// is then CoolCharge's own work and not a conflict.
    var usesNativeControl: Bool {
        backendStatus?.controlMode == .native
    }

    var setupIsReady: Bool {
        reading != nil && chargeControlReady
    }

    var backendSetupCommand: String {
        switch backendSetupState {
        case .checking, .ready:
            return ""
        case .notInstalled:
            return "brew install batt\nsudo brew services start batt"
        case .daemonUnavailable:
            if batt.executableURL?.path.hasPrefix("/opt/homebrew/") == true {
                return "sudo brew services start batt"
            }
            return "sudo batt install --allow-non-root-access"
        }
    }

    var setupAttentionSummary: String {
        switch backendSetupState {
        case .checking:
            return "Checking the charging backend."
        case .notInstalled:
            return "Install the batt backend to enable charging controls."
        case .daemonUnavailable:
            return "batt is installed, but its daemon is not responding."
        case .ready:
            if appleChargingPolicyStatus.hasActivePolicy {
                return "An active Apple charging policy may conflict with CoolCharge."
            }
            if !appleSettingsConfirmed {
                return "Review Apple’s battery controls before enabling CoolCharge."
            }
            return "Charging control is ready."
        }
    }

    func confirmAppleSettingsAreOff() {
        guard !appleChargingPolicyStatus.hasActivePolicy else { return }
        appleSettingsConfirmed = true
        defaults.set(true, forKey: Keys.appleSettingsConfirmed)
        didSynchronizeBackend = false
        message = "Apple charging settings confirmed"
        refresh(forceReadinessCheck: true)
    }

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        systemEvents.onWillSleep = { [weak self] in self?.prepareForSleep() }
        systemEvents.onDidWake = { [weak self] in self?.finishSleep() }
        systemEvents.onPowerSourceChange = { [weak self] in self?.refresh() }
        systemEvents.start()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.restoreTargetBeforeQuit() }
        }
        loadHistory()
        refresh(forceReadinessCheck: true)
    }

    func setMenuPresented(_ presented: Bool) {
        guard menuIsPresented != presented else { return }
        menuIsPresented = presented
        updatePollingInterval()
        if presented {
            refresh()
        } else {
            schedulePollingTimer()
        }
    }

    func refresh(forceReadinessCheck: Bool = false) {
        guard !isRefreshing else {
            refreshRequestedAfterCurrent = true
            queuedReadinessCheck = queuedReadinessCheck || forceReadinessCheck
            return
        }
        isRefreshing = true
        timer?.invalidate()
        timer = nil

        Task { @MainActor [weak self] in
            await self?.performRefresh(forceReadinessCheck: forceReadinessCheck)
        }
    }

    /// One complete cycle: read the battery, check the backend, then apply the policy.
    func performRefresh(forceReadinessCheck: Bool = false) async {
        isRefreshing = true
        defer {
            isRefreshing = false
            if refreshRequestedAfterCurrent {
                let shouldCheckReadiness = queuedReadinessCheck
                refreshRequestedAfterCurrent = false
                queuedReadinessCheck = false
                Task { @MainActor [weak self] in
                    self?.refresh(forceReadinessCheck: shouldCheckReadiness)
                }
            } else {
                schedulePollingTimer()
            }
        }
        do {
            let newReading = try await reader.read()
            let isNewSample = newReading.sampleDate == nil || newReading.sampleDate != lastSampleDate
            lastSampleDate = newReading.sampleDate
            reading = newReading
            if !newReading.isConnected { awaitsCharger = true }
            if isReadingProblem {
                isReadingProblem = false
                problem = nil
            }
            updatePollingInterval()

            let shouldCheckReadiness = forceReadinessCheck || now() >= nextReadinessCheck
                || nextReadinessCheck.timeIntervalSince(now()) > TelemetryPollingPolicy.backgroundInterval
            if shouldCheckReadiness {
                let status = try? await batt.readStatus()
                backendAvailable = status != nil
                // After a failure, the last known control mode is still the best answer.
                backendStatus = status ?? backendStatus
                // Another program changed the limit, or a late command replaced it. Send ours again.
                if let actual = status?.upperLimit, actual != lastRequestedLimit {
                    lastRequestedLimit = nil
                }
                backendSetupState = backendAvailable
                    ? .ready
                    : (batt.isAvailable ? .daemonUnavailable : .notInstalled)

                appleChargingPolicyStatus = await Task.detached(priority: .utility) { [inspectApplePolicy] in
                    inspectApplePolicy()
                }.value
                if appleChargingPolicyStatus.hasActivePolicy && !usesNativeControl {
                    appleSettingsConfirmed = false
                    defaults.set(false, forKey: Keys.appleSettingsConfirmed)
                }
                nextReadinessCheck = now().addingTimeInterval(TelemetryPollingPolicy.backgroundInterval)
            }

            if chargeControlReady {
                message = "Monitoring battery telemetry"
            } else if batt.isAvailable {
                // Keep the mode: a short backend failure must not cancel a hold or an override.
                lastRequestedLimit = nil
                if !backendAvailable {
                    message = "batt is installed — daemon setup required"
                } else if appleChargingPolicyStatus.hasActivePolicy {
                    message = "Apple charging policy detected — setup required"
                } else {
                    message = "Review Apple charging settings to finish setup"
                }
            } else {
                didSynchronizeBackend = false
                lastRequestedLimit = nil
                message = "Monitoring only — batt is not installed"
            }
            plan = planner.plan(reading: newReading, now: now())
            if isAsleep, !isFresh(newReading) {
                // A reading from before sleep must never allow more charging. The end of a
                // finished rush depends only on time, and it lowers the limit.
                if case .overrideDone = mode, chargeControlReady {
                    await applyAutomaticPolicy(to: newReading, isNewSample: false)
                }
            } else if chargeControlReady, let decision = armedDecision(for: newReading) {
                if await execute(decision, successMessage: "Your choice started with the charger") {
                    armedAction = nil
                    awaitsCharger = false
                    didSynchronizeBackend = true
                }
            } else if chargeControlReady && !didSynchronizeBackend {
                didSynchronizeBackend = await execute(
                    policy.resumeAutomatic(reading: newReading, now: now()),
                    successMessage: "Automatic temperature control enabled"
                )
            } else if chargeControlReady, awaitsCharger, newReading.isConnected, mode == .automatic {
                let decision = policy.chargerConnected(reading: newReading, now: now())
                let isWarm = decision.mode != .automatic
                if await execute(decision, successMessage: isWarm ? "Battery is warm — cooling before the charge" : message) {
                    awaitsCharger = false
                }
            } else if chargeControlReady {
                if newReading.isConnected { awaitsCharger = false }
                await applyAutomaticPolicy(to: newReading, isNewSample: isNewSample)
            }
            if isNewSample { recordHistory(newReading) }
            await updateFans()
        } catch {
            message = error.localizedDescription
            problem = message
            isReadingProblem = true
        }
    }

    private func updatePollingInterval() {
        pollingInterval = TelemetryPollingPolicy.interval(
            menuPresented: menuIsPresented,
            reading: reading,
            temperatureLimit: temperatureLimit
        )
        if isAsleep { pollingInterval = Self.asleepInterval }
    }

    private func schedulePollingTimer() {
        guard hasStarted, !isRefreshing else { return }
        timer?.invalidate()
        updatePollingInterval()
        timer = Timer.scheduledTimer(withTimeInterval: pollingInterval, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.timer = nil
                self.refresh()
            }
        }
    }

    var panelMode: PanelMode {
        switch (mode, armedAction) {
        case (.override, _), (.overrideDone, _), (_, .rush): .rush
        case (.manualHold, _), (_, .adapterOnly): .adapterOnly
        case (.automatic, _), (.thermalHold, _): deskModeEnabled ? .desk : .automatic
        }
    }

    func select(_ choice: PanelMode) {
        interruptedRush = nil
        switch choice {
        case .automatic, .desk:
            armedAction = nil
            deskModeEnabled = choice == .desk
            resumeAutomatic()
        case .adapterOnly:
            guard let reading else { return }
            guard reading.isConnected else { return arm(.adapterOnly) }
            guard chargeControlReady else { return }
            apply(policy.enterManualHold(reading: reading), successMessage: "Adapter only at \(reading.percentage)%")
        case .rush:
            let level = reading?.percentage ?? 0
            rush(to: level >= targetPercentage || level >= rushTarget ? 100 : rushTarget)
        }
    }

    /// Charges without cooling pauses. Ends at the target or when the charger is disconnected.
    func rush(to target: Int) {
        rushTarget = target
        interruptedRush = nil
        guard let reading else { return }
        guard reading.isConnected else { return arm(.rush(to: target)) }
        guard chargeControlReady else { return }
        apply(policy.beginOverride(target: target), successMessage: "Rush to \(target)%")
    }

    private func arm(_ action: ArmedAction) {
        armedAction = action
        armedAt = now()
    }

    /// An old choice must not surprise the user on another day.
    private func armedDecision(for reading: BatteryReading) -> PolicyDecision? {
        if let rush = interruptedRush, reading.isConnected {
            interruptedRush = nil
            if armedAction == nil, (0..<120).contains(now().timeIntervalSince(rush.date)) {
                return policy.beginOverride(target: rush.target)
            }
        }
        guard let armedAction else { return nil }
        guard (0..<12 * 3_600).contains(now().timeIntervalSince(armedAt)) else {
            self.armedAction = nil
            return nil
        }
        guard reading.isConnected else { return nil }
        switch armedAction {
        case .adapterOnly: return policy.enterManualHold(reading: reading)
        case .rush(let target): return policy.beginOverride(target: target)
        }
    }

    func rushDuration(to target: Int) -> TimeInterval {
        ChargeForecast.rushDuration(
            from: reading?.percentage ?? 0, to: target, percentPerHour: historySummary.chargingPercentPerHour
        )
    }

    /// Hours on the charger, when Desk mode would be the better choice.
    var deskHintHours: Int? {
        guard panelMode == .automatic, reading?.isConnected == true, now() >= deskHintHiddenUntil else { return nil }
        let hours = Int(HistorySample.connectedDuration(historySamples, now: now()) / 3_600)
        return hours >= 6 ? hours : nil
    }

    func hideDeskHint() {
        deskHintHiddenUntil = now().addingTimeInterval(14 * 86_400)
    }

    private func resumeAutomatic() {
        guard chargeControlReady, let reading else { return }
        plan = planner.plan(reading: reading, now: now())
        apply(
            policy.resumeAutomatic(reading: reading, now: now()),
            successMessage: "Automatic temperature control enabled"
        )
    }

    func targetChanged() {
        guard chargeControlReady, case .automatic = mode, let reading else {
            refresh()
            return
        }
        plan = planner.plan(reading: reading, now: now())
        apply(policy.resumeAutomatic(reading: reading, now: now()), successMessage: "Charge target set to \(targetPercentage)%")
    }

    func temperatureChanged() {
        guard chargeControlReady, case .automatic = mode, let reading else {
            refresh()
            return
        }
        apply(policy.resumeAutomatic(reading: reading, now: now()), successMessage: "Pause temperature set to \(formattedTemperatureLimit)")
    }

    /// The next pause uses the new value, and a present pause can end sooner or later.
    func resumeTemperatureChanged() {
        refresh()
    }

    /// The speed that the panel shows and changes: Rush has its own.
    var currentFanLevel: Int {
        get { panelMode == .rush ? rushFanLevel : fanLevel }
        set { if panelMode == .rush { rushFanLevel = newValue } else { fanLevel = newValue } }
    }

    func fanLevelChanged() {
        Task { await updateFans() }
    }

    private func updateFans() async {
        guard let reading, !isAsleep else { return }
        await fans.request(FanPolicy.level(
            reading: reading, mode: mode, level: fanLevel, rushLevel: rushFanLevel,
            coolTemperature: resumeTemperature, isRunning: fans.activeLevel != nil
        ))
    }

    func planChanged() {
        refresh()
    }

    private var planner: ChargePlanner {
        ChargePlanner(
            target: targetPercentage,
            restLevel: deskModeEnabled ? restLevel : nil,
            readyByMinuteOfDay: readyByEnabled ? readyByMinuteOfDay : nil,
            percentPerHour: historySummary.percentPerHour ?? 25
        )
    }

    /// The recent past and expected future of the charge, for the panel.
    var forecast: ChargeForecast? {
        guard let reading else { return nil }
        var forecast = ChargeForecast.make(
            samples: historySamples,
            reading: reading,
            mode: mode,
            plan: plan ?? planner.plan(reading: reading, now: now()),
            fullTarget: targetPercentage,
            percentPerHour: historySummary.percentPerHour,
            rushPercentPerHour: historySummary.chargingPercentPerHour,
            minimumHoldDuration: minimumHoldDuration,
            resumeTemperature: currentResumeTemperature,
            now: now()
        )
        if !chargeControlReady {
            // CoolCharge only watches, so it has no plan to show.
            forecast.future = []
            forecast.arrival = nil
        }
        return forecast
    }

    /// The level that plugging in would charge to now.
    var plugInTarget: Int {
        guard deskModeEnabled, let reading else { return targetPercentage }
        var connected = reading
        connected.isConnected = true
        return planner.plan(reading: connected, now: now()).effectiveTarget
    }

    /// The level automatic mode aims for now: the full target, or the desk-mode resting level.
    var automaticTarget: Int {
        plan?.effectiveTarget ?? targetPercentage
    }

    private var policy: ChargePolicy {
        ChargePolicy(
            targetPercentage: automaticTarget,
            temperatureLimit: temperatureLimit,
            resumeTemperatureDelta: temperatureLimit - resumeTemperature,
            minimumHoldDuration: minimumHoldDuration,
            requiredCoolReadings: requiredCoolReadings
        )
    }

    private func applyAutomaticPolicy(to reading: BatteryReading, isNewSample: Bool) async {
        let previousMode = mode
        if !reading.isConnected {
            switch mode {
            case .override(let target), .overrideDone(let target, _): interruptedRush = (target, now())
            case .automatic, .thermalHold, .manualHold: break
            }
        }
        let decision = policy.evaluate(reading: reading, mode: mode, now: now(), isNewSample: isNewSample)
        await execute(
            decision,
            successMessage: decision.command == .none
                ? message
                : automaticMessage(for: decision, from: previousMode, reading: reading)
        )
    }

    private func isFresh(_ reading: BatteryReading) -> Bool {
        guard let sampleDate = reading.sampleDate else { return false }
        return abs(now().timeIntervalSince(sampleDate)) <= Self.maximumSampleAge
    }

    /// The one place that maps a mode to the limit `batt` must enforce.
    private func requiredLimit(for mode: ControlMode) -> Int {
        if isAsleep, let reading {
            return policy.unattendedLimit(reading: reading, mode: mode, target: automaticTarget, step: ChargePolicy.unattendedStep(nativeControl: usesNativeControl))
        }
        switch mode {
        case .automatic: return automaticTarget
        case .thermalHold(_, let level, _), .manualHold(let level), .override(let level),
             .overrideDone(let level, _): return level
        }
    }

    /// Charging continues while the Mac sleeps, but nobody watches the temperature.
    /// Allow only a small step; background wakes check the heat and allow the next one.
    func prepareForSleep() {
        isAsleep = true
        fans.releaseNow()
        applyLimitNow(requiredLimit(for: mode))
        schedulePollingTimer()
    }

    func finishSleep() {
        isAsleep = false
        refresh()
    }

    /// `batt` keeps the last limit after the app closes, so never leave a cooling hold behind.
    func restoreTargetBeforeQuit() {
        fans.releaseNow()
        applyLimitNow(targetPercentage)
    }

    /// Blocks briefly, because sleep and quit do not wait for async work.
    private func applyLimitNow(_ level: Int) {
        guard isControlAllowed, didSynchronizeBackend else { return }
        guard lastRequestedLimit != level || isCommandPending else { return }
        do {
            try batt.setLimitBlocking(level)
            lastRequestedLimit = level
        } catch {
            lastRequestedLimit = nil
            message = error.localizedDescription
            problem = message
        }
    }

    private func loadHistory() {
        Task { @MainActor [weak self, historyStore] in
            guard let saved = try? await historyStore.load(), let self else { return }
            historySamples = saved + historySamples
            summarizeHistory()
        }
    }

    private func recordHistory(_ reading: BatteryReading) {
        let now = self.now()
        // On battery only a rough record is useful, so write less often.
        if !reading.isConnected, let last = historySamples.last, !last.isConnected,
           (0..<300).contains(now.timeIntervalSince(last.date)) { return }
        var isPaused = false
        if case .thermalHold = mode { isPaused = true }
        let sample = HistorySample(
            date: reading.sampleDate ?? now,
            percentage: reading.percentage,
            temperature: reading.temperatureCelsius,
            isConnected: reading.isConnected,
            isCharging: reading.isCharging,
            limit: temperatureLimit,
            isPaused: isPaused
        )
        historySamples.append(sample)
        summarizeHistory()
        Task { [historyStore] in try? await historyStore.append(sample) }
    }

    private func summarizeHistory() {
        let start = now().addingTimeInterval(-Self.historyDays * 86_400)
        historySamples.removeAll { $0.date < start }
        historySummary = HistorySummary.make(from: historySamples, since: start)
    }

    private func automaticMessage(
        for decision: PolicyDecision,
        from previousMode: ControlMode,
        reading: BatteryReading
    ) -> String {
        if case .override = previousMode {
            return "Override complete — normal target restored"
        }
        if !reading.isConnected {
            return "Charger disconnected — normal target restored"
        }
        switch decision.command {
        case .hold:
            return "Temperature limit reached — charging paused"
        case .charge(let target):
            return "Battery cooled — charging resumed toward \(target)%"
        case .none:
            return "Automatic temperature control enabled"
        }
    }

    private func apply(_ decision: PolicyDecision, successMessage: String) {
        Task { await execute(decision, successMessage: successMessage) }
    }

    @discardableResult
    private func execute(_ decision: PolicyDecision, successMessage: String) async -> Bool {
        do {
            var didSendCommand = false
            let level = requiredLimit(for: decision.mode)
            if lastRequestedLimit != level {
                guard !isCommandPending else { return false }
                isCommandPending = true
                defer { isCommandPending = false }
                try await batt.setLimit(level)
                lastRequestedLimit = level
                didSendCommand = true
            }
            mode = decision.mode
            message = successMessage
            // Leave a failed click on screen long enough to read.
            if problem != nil, didSendCommand || abs(now().timeIntervalSince(problemDate)) >= 60 { problem = nil }
            // Sleep can start while a command runs. The last word must be the limit for the new state.
            let latest = requiredLimit(for: mode)
            if didSendCommand, latest != level {
                lastRequestedLimit = nil
                applyLimitNow(latest)
            }
            if didSendCommand {
                refresh()
            }
            return true
        } catch {
            message = error.localizedDescription
            problem = message
            return false
        }
    }
}
