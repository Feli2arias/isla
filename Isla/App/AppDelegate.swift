import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()

    /// No Dock icon. Done here instead of LSUIElement in Info.plist: with LSUIElement,
    /// CoreBluetooth never powers on (the auto-lock would see no phone).
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Writing to a child (codex) that already quit must not kill Isla.
        signal(SIGPIPE, SIG_IGN)
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--snapshot"), arguments.indices.contains(index + 1) {
            SnapshotRenderer.run(directory: URL(fileURLWithPath: arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        if let index = arguments.firstIndex(of: "--launch-assets"), arguments.indices.contains(index + 1) {
            SnapshotRenderer.runLaunchAssets(directory: URL(fileURLWithPath: arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        if let index = arguments.firstIndex(of: "--launch-song"), arguments.indices.contains(index + 1) {
            SnapshotRenderer.runLaunchSong(directory: URL(fileURLWithPath: arguments[index + 1]))
            NSApp.terminate(nil)
            return
        }
        if arguments.contains("--diagnose") {
            Task {
                await Diagnostics.run(verbose: arguments.contains("--verbose"))
                NSApp.terminate(nil)
            }
            return
        }
        state.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        state.keepAwake.isOn = false
        state.lidMode.shutdown()
        state.hooks.stop()
    }
}
