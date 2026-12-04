import AppKit
import SwiftUI

/// Settings in a Liquid Glass window (title bar blended into the glass).
@MainActor
final class SettingsWindowController {
    private let state: AppState
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    init(state: AppState) {
        self.state = state
    }

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = String(localized: "Ajustes de Isla")
            window.titlebarAppearsTransparent = true
            window.isOpaque = false
            window.backgroundColor = .clear
            window.isReleasedWhenClosed = false
            let glass = NSGlassEffectView()
            glass.cornerRadius = 0
            let host = NSHostingView(rootView: SettingsView().environment(state))
            host.sizingOptions = []
            glass.contentView = host
            window.contentView = glass
            window.center()
            // Stop searching for Bluetooth devices when the window closes.
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.state.proximity.stopPicker()
                    // Free the hidden window; it's rebuilt the next time Settings opens.
                    DispatchQueue.main.async { self.releaseWindow() }
                }
            }
            self.window = window
        }
        state.close()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func releaseWindow() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.contentView = nil
        window = nil
    }
}
