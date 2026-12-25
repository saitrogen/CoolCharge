import AppKit
import Combine
import Sparkle

/// In-app updates through Sparkle. Does nothing when updates cannot work: outside an
/// app bundle, or in a build without a real public signing key.
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var canCheckForUpdates = false

    private let userDriverDelegate = MenuBarUserDriverDelegate()
    private let controller: SPUStandardUpdaterController?

    init() {
        guard Self.isConfigured(Bundle.main) else {
            controller = nil
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: userDriverDelegate
        )
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates)
            .assign(to: &$canCheckForUpdates)
    }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            guard let updater = controller?.updater else { return }
            objectWillChange.send()
            updater.automaticallyChecksForUpdates = newValue
        }
    }

    /// Not observable on its own; views refresh it when `canCheckForUpdates` changes.
    var lastCheck: Date? {
        controller?.updater.lastUpdateCheckDate
    }

    func checkForUpdates() {
        guard let controller else { return }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    private static func isConfigured(_ bundle: Bundle) -> Bool {
        guard bundle.bundleURL.pathExtension == "app",
              let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        else { return false }
        // The placeholder is not valid base64, so it fails here too.
        return Data(base64Encoded: key)?.count == 32
    }
}

/// A menu-bar app has no Dock icon, so an update window would open behind other apps.
/// Sparkle calls these on the main thread.
private final class MenuBarUserDriverDelegate: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        if handleShowingUpdate {
            MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true) }
        }
    }

    func standardUserDriverWillShowModalAlert() {
        MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true) }
    }
}
