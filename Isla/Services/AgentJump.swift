import AppKit

/// Brings the app an agent runs in (Terminal, Ghostty, VS Code, T3 Code…) to the front.
@MainActor
enum AgentJump {
    /// The nearest parent process that is a regular app.
    static func hostApp(for session: AgentSession) -> NSRunningApplication? {
        for pid in session.ancestors {
            guard let app = NSRunningApplication(processIdentifier: pid) else { continue }
            if app.activationPolicy == .regular { return app }
            // Helpers inside a bundle (e.g. "Code Helper") point to their main app.
            if let url = app.bundleURL, let main = mainApp(containing: url) { return main }
        }
        return nil
    }

    /// Returns false when no app window was found (tmux, ssh, closed terminal).
    @discardableResult
    static func open(_ session: AgentSession) -> Bool {
        guard let app = hostApp(for: session) else { return false }
        if let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        } else {
            app.activate()
        }
        return true
    }

    private static func mainApp(containing url: URL) -> NSRunningApplication? {
        let path = url.path
        guard let range = path.range(of: ".app/") else { return nil }
        let mainPath = String(path[..<range.lowerBound]) + ".app"
        return NSWorkspace.shared.runningApplications.first { $0.bundleURL?.path == mainPath && $0.activationPolicy == .regular }
    }
}
