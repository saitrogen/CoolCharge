import CoolChargeCore
import Foundation

/// Keeps the helper informed of the fan speed the app wants.
@MainActor
final class FanController: ObservableObject {
    enum State: Equatable { case noFans, notInstalled, outdated, ready, failed(String) }

    @Published private(set) var state: State
    /// The level in force, or nil when macOS controls the fans.
    @Published private(set) var activeLevel: Int?
    @Published private(set) var speed: Double?
    @Published private(set) var isChanging = false
    @Published private(set) var installMessage: String?

    private let backend: any FanBackend
    private var wanted: Int?
    private var isSending = false
    private var mustSendAgain = false

    init(backend: any FanBackend) {
        self.backend = backend
        state = !backend.hasFans ? .noFans : backend.isInstalled ? .ready : .notInstalled
    }

    var isReady: Bool { state == .ready }

    /// Call at least once a minute: the helper forgets an old request.
    func request(_ level: Int?) async {
        wanted = level
        guard backend.isInstalled, state != .noFans, state != .notInstalled else { return }
        guard !isSending else { mustSendAgain = true; return }
        isSending = true
        defer { isSending = false }
        repeat {
            mustSendAgain = false
            do {
                let status = try await backend.send(level: wanted)
                activeLevel = status.level
                state = status.version != FanProtocol.version ? .outdated
                    : status.isWorking ? .ready : .failed("This Mac did not accept the fan speed. macOS controls the fans.")
            } catch {
                activeLevel = nil
                state = .failed("The fan helper does not answer. macOS controls the fans.")
            }
        } while mustSendAgain
        updateSpeed()
    }

    /// Before sleep and quit.
    func releaseNow() {
        wanted = nil
        mustSendAgain = isSending
        guard backend.isInstalled, activeLevel != nil || isSending else { return }
        try? backend.sendBlocking(level: nil)
        activeLevel = nil
    }

    func updateSpeed() { speed = backend.speed() }

    func install() async { await change { try await self.backend.install() } }
    func remove() async { await change { try await self.backend.remove() } }

    private func change(_ action: () async throws -> Void) async {
        guard !isChanging else { return }
        isChanging = true
        defer { isChanging = false }
        installMessage = nil
        do {
            try await action()
        } catch {
            installMessage = error.localizedDescription
        }
        activeLevel = nil
        state = !backend.hasFans ? .noFans : backend.isInstalled ? .ready : .notInstalled
        guard state == .ready else { return }
        try? await Task.sleep(for: .milliseconds(500))  // The helper needs a moment to start.
        await request(wanted)
    }
}
