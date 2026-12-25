import AppKit
import SwiftUI

@main
struct CoolChargeApp: App {
    @StateObject private var model = AppModel()
    @StateObject private var updates = UpdateController()

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model, updates: updates)
                .background(MenuWindowActivityObserver(model: model))
        } label: {
            HStack(spacing: 4) {
                MenuBarBatteryIcon(
                    level: model.menuBarBatteryLevel,
                    badgeSymbol: model.menuBarBadgeSymbol
                )
                Text(model.menuBarTitle)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
            }
            .accessibilityLabel(model.menuBarAccessibilityLabel)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuWindowActivityObserver: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> ActivityView {
        let view = ActivityView()
        view.onStateChanged = { presented in
            Task { @MainActor in
                model.setMenuPresented(presented)
            }
        }
        return view
    }

    func updateNSView(_ nsView: ActivityView, context: Context) {}

    @MainActor
    final class ActivityView: NSView {
        var onStateChanged: ((Bool) -> Void)?
        private weak var observedWindow: NSWindow?
        private var notificationTokens: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observe(window: window)
        }

        private func observe(window: NSWindow?) {
            notificationTokens.forEach(NotificationCenter.default.removeObserver)
            notificationTokens.removeAll()
            observedWindow = window

            guard let window else {
                onStateChanged?(false)
                return
            }

            onStateChanged?(window.isKeyWindow)
            let center = NotificationCenter.default
            notificationTokens.append(center.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onStateChanged?(true)
                }
            })
            notificationTokens.append(center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onStateChanged?(false)
                }
            })
        }

        isolated deinit {
            notificationTokens.forEach(NotificationCenter.default.removeObserver)
        }
    }
}

private struct MenuBarBatteryIcon: View {
    let level: Double
    let badgeSymbol: String?

    private var fillWidth: CGFloat {
        let usableWidth: CGFloat = 17
        guard level > 0 else { return 0 }
        return max(1.5, usableWidth * level)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2.2)
                .strokeBorder(.primary.opacity(0.9), lineWidth: 1.2)
                .frame(width: 21, height: 10)

            RoundedRectangle(cornerRadius: 1.2)
                .fill(.primary.opacity(0.9))
                .frame(width: fillWidth, height: 6)
                .offset(x: 2)

            Capsule()
                .fill(.primary.opacity(0.75))
                .frame(width: 2, height: 5)
                .offset(x: 22)

            if let badgeSymbol {
                ZStack {
                    Circle()
                        .fill(.background)
                        .frame(width: 9, height: 9)
                    Image(systemName: badgeSymbol)
                        .font(.system(size: 5.5, weight: .bold))
                        .foregroundStyle(.primary)
                }
                .frame(width: 21, height: 10)
            }
        }
        .frame(width: 25, height: 12)
    }
}
