import AppKit
import IslaCore
import os

/// Where an agent's terminal is: enough to bring back its exact tab or pane.
struct TerminalLocation: Equatable {
    var environment: [String: String]
    var tty: String?
    var cwd: String?

    var program: String { (environment["TERM_PROGRAM"] ?? "").lowercased() }
    var bundleID: String? { environment["__CFBundleIdentifier"] }
}

/// Focuses the exact tab, pane or window an agent runs in.
/// - tmux, WezTerm and kitty are driven through their own CLIs: no permission needed.
/// - iTerm2, Terminal and Ghostty need AppleScript, which macOS asks about once; that only
///   happens when the person turned it on in Settings.
enum TerminalFocus {
    private static let log = Logger(subsystem: "com.feli24a.isla", category: "jump")

    /// Variables read from a running agent when no hook reported them.
    static let environmentKeys = Set(HookContext.environmentKeys)

    /// Location of an agent process found by the scanner (no hooks needed).
    static func location(ofAgent pid: pid_t, ancestors: [pid_t], cwd: String?) -> TerminalLocation {
        TerminalLocation(
            environment: ProcessLineage.environment(of: pid, keys: environmentKeys),
            tty: ProcessLineage.firstTTY(in: [pid] + ancestors),
            cwd: cwd
        )
    }

    /// Runs off the main thread; calls back with whether a precise target was focused.
    static func focus(_ location: TerminalLocation, allowAppleScript: Bool, completion: @escaping @MainActor (Bool) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let done = focusNow(location, allowAppleScript: allowAppleScript)
            Task { @MainActor in completion(done) }
        }
    }

    private static func focusNow(_ location: TerminalLocation, allowAppleScript: Bool) -> Bool {
        var outer = location
        if let pane = location.environment["TMUX_PANE"], let tmux = location.environment["TMUX"] {
            let socket = String(tmux.split(separator: ",").first ?? "")
            if let clientTTY = focusTmux(pane: pane, socket: socket) { outer.tty = clientTTY }
        }
        let program = outer.program
        if program.contains("wezterm") || outer.environment["WEZTERM_PANE"] != nil, let pane = outer.environment["WEZTERM_PANE"] {
            if run(tool: "wezterm", ["cli", "activate-pane", "--pane-id", pane]) {
                activate(bundleID: "com.github.wez.wezterm")
                return true
            }
        }
        if let socket = outer.environment["KITTY_LISTEN_ON"], let window = outer.environment["KITTY_WINDOW_ID"] {
            if run(tool: "kitten", ["@", "--to", socket, "focus-window", "--match", "id:\(window)"]) {
                activate(bundleID: "net.kovidgoyal.kitty")
                return true
            }
        }
        guard allowAppleScript else { return false }
        if program == "iterm.app" || program == "iterm2" {
            let session = outer.environment["ITERM_SESSION_ID"].flatMap { $0.split(separator: ":").last.map(String.init) }
            return osascript(iTermScript(session: session, tty: outer.tty))
        }
        if program == "apple_terminal", let tty = outer.tty {
            return osascript(terminalScript(tty: tty))
        }
        if program == "ghostty" || outer.environment["GHOSTTY_RESOURCES_DIR"] != nil, let cwd = outer.cwd {
            return osascript(ghosttyScript(cwd: cwd))
        }
        return false
    }

    // MARK: tmux

    /// Selects the pane; returns the tty of the client showing it (the real terminal tab).
    private static func focusTmux(pane: String, socket: String) -> String? {
        let base = socket.isEmpty ? [] : ["-S", socket]
        guard let target = output(tool: "tmux", base + ["display-message", "-p", "-t", pane, "#{session_name}:#{window_index}"]) else { return nil }
        let session = String(target.split(separator: ":").first ?? "")
        let clients = output(tool: "tmux", base + ["list-clients", "-F", "#{client_tty}\t#{client_session}"]) ?? ""
        let rows = clients.split(separator: "\n").map { $0.split(separator: "\t").map(String.init) }
        var clientTTY = rows.first { $0.count == 2 && $0[1] == session }?.first
        if clientTTY == nil, let any = rows.first?.first {
            // Not attached anywhere on that session: bring the first client to it.
            _ = run(tool: "tmux", base + ["switch-client", "-c", any, "-t", session])
            clientTTY = any
        }
        _ = run(tool: "tmux", base + ["select-window", "-t", pane])
        _ = run(tool: "tmux", base + ["select-pane", "-t", pane])
        return clientTTY
    }

    // MARK: AppleScript (only with permission turned on)

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func iTermScript(session: String?, tty: String?) -> String {
        let test: String
        switch (session, tty) {
        case let (session?, tty?): test = "(unique ID of s is \(quoted(session))) or (tty of s is \(quoted(tty)))"
        case let (session?, nil): test = "unique ID of s is \(quoted(session))"
        case let (nil, tty?): test = "tty of s is \(quoted(tty))"
        default: test = "false"
        }
        return """
        tell application "iTerm2"
          repeat with w in windows
            repeat with t in tabs of w
              repeat with s in sessions of t
                if \(test) then
                  if miniaturized of w then set miniaturized of w to false
                  select w
                  select t
                  select s
                  activate
                  return "ok"
                end if
              end repeat
            end repeat
          end repeat
        end tell
        """
    }

    static func terminalScript(tty: String) -> String {
        """
        tell application "Terminal"
          repeat with w in windows
            try
              repeat with t in tabs of w
                if tty of t is \(quoted(tty)) then
                  if miniaturized of w then set miniaturized of w to false
                  set selected tab of w to t
                  set index of w to 1
                  activate
                  return "ok"
                end if
              end repeat
            end try
          end repeat
        end tell
        """
    }

    static func ghosttyScript(cwd: String) -> String {
        let resolved = (cwd as NSString).resolvingSymlinksInPath
        return """
        tell application "Ghostty"
          repeat with t in terminals
            set d to working directory of t
            if d is \(quoted(cwd)) or d is \(quoted(resolved)) then
              focus t
              activate
              return "ok"
            end if
          end repeat
        end tell
        """
    }

    private static func osascript(_ script: String) -> Bool {
        // The first run waits on macOS's permission prompt: give the person time to answer it.
        output(path: "/usr/bin/osascript", ["-e", script], timeout: 60)?.contains("ok") == true
    }

    // MARK: Processes

    private static let toolFolders = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/Applications/WezTerm.app/Contents/MacOS", "/Applications/kitty.app/Contents/MacOS"]

    private static func find(_ tool: String) -> String? {
        toolFolders.map { "\($0)/\(tool)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    @discardableResult
    private static func run(tool: String, _ arguments: [String]) -> Bool {
        guard let path = find(tool) else { return false }
        return output(path: path, arguments) != nil
    }

    private static func output(tool: String, _ arguments: [String]) -> String? {
        find(tool).flatMap { output(path: $0, arguments) }
    }

    /// Output of a finished process, or nil if it failed or ran past `timeout`.
    /// The pipe is drained while the process runs, so a chatty tool can't block on a full buffer.
    private static func output(path: String, _ arguments: [String], timeout: TimeInterval = 3) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { return nil }
        let collected = Collected()
        let drained = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            collected.data = pipe.fileHandleForReading.readDataToEndOfFile()
            drained.signal()
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            log.info("\(path, privacy: .public) timed out")
            return nil
        }
        _ = drained.wait(timeout: .now() + 1)
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: collected.data, as: UTF8.self)
    }

    /// Filled by the reader before it signals; read only after that.
    private final class Collected: @unchecked Sendable { var data = Data() }

    private static func activate(bundleID: String) {
        DispatchQueue.main.async {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
        }
    }
}
