import AppKit
import ServiceManagement

/// Reports system sleep and wake. The handlers run synchronously on the main
/// thread, so a blocking command in `onWillSleep` finishes before sleep.
@MainActor
final class SystemEvents: NSObject {
    var onWillSleep: (() -> Void)?
    var onDidWake: (() -> Void)?

    private var center: NotificationCenter { NSWorkspace.shared.notificationCenter }

    func start() {
        stop()
        // Selector observers have no delivery queue, so they run before the
        // poster continues. They are also removed when this object is freed.
        center.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func stop() {
        center.removeObserver(self)
    }

    @objc private func willSleep() {
        onWillSleep?()
    }

    @objc private func didWake() {
        onDidWake?()
    }
}

/// "Open at Login" for the app bundle.
@MainActor
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Registered, but the user must allow it in System Settings, Login Items.
    static var requiresApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            guard !isEnabled else { return }
            try SMAppService.mainApp.register()
        } else {
            guard isEnabled || requiresApproval else { return }
            try SMAppService.mainApp.unregister()
        }
    }
}
