import AppKit

/// "Tapa cerrada": keeps the Mac working with the lid closed (`pmset disablesleep`).
///
/// Turning it on asks for the admin password (or Touch ID) every time. It also starts a tiny
/// root watcher that turns sleep back on by itself when:
/// - Isla turns the mode off (removes the flag file),
/// - this Isla process quits or crashes (watched by pid),
/// - the battery drops below `minimumBattery` while unplugged, or can't be read (so it can't
///   cook in a backpack).
///
/// `disablesleep` survives reboots but the watcher doesn't, so on launch Isla checks for a
/// leftover "sleep disabled" and offers to fix it (that needs the password once).
@MainActor
@Observable
final class LidMode {
    static let minimumBattery = 20
    static let pollSeconds = 5.0

    private(set) var isOn = false
    private(set) var isBusy = false
    /// True when sleep is disabled but no watcher is looking after it (e.g. after a reboot).
    private(set) var isStale = false
    /// Called when the watcher turned the mode off on its own (low battery).
    @ObservationIgnored var onAutoOff: (() -> Void)?
    /// Called when a leftover "sleep disabled" from a previous session is found.
    @ObservationIgnored var onStale: (() -> Void)?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var userTurnedOff = false

    /// Flag file the root watcher looks for.
    private static var flag: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "com.feli24a.isla", directoryHint: .isDirectory)
            .appending(path: "lid-on")
    }

    func start() {
        // Any watcher from an earlier Isla is tied to that process and cleans up within seconds.
        // Whatever is still disabled after that has nobody looking after it.
        try? FileManager.default.removeItem(at: Self.flag)
        isOn = Self.sleepDisabled()
        guard isOn else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pollSeconds + 2) { [weak self] in
            guard let self else { return }
            isOn = Self.sleepDisabled()
            isStale = isOn && !FileManager.default.fileExists(atPath: Self.flag.path)
            if isStale { onStale?() }
        }
    }

    func toggle() {
        isOn ? turnOff() : turnOn()
    }

    func turnOn() {
        guard !isBusy else { return }
        let flag = Self.flag
        do {
            try FileManager.default.createDirectory(at: flag.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: flag)
        } catch {
            NSLog("Isla: no se pudo preparar el modo tapa cerrada: \(error.localizedDescription)")
            return
        }
        userTurnedOff = false
        let script = Self.watcherScript(flag: flag.path, pid: ProcessInfo.processInfo.processIdentifier)
        if runAsAdmin(script) {
            isStale = false
        } else {
            try? FileManager.default.removeItem(at: flag)  // cancelled, wrong password or sleep not disabled
        }
        refresh()
    }

    func turnOff() {
        guard !isBusy else { return }
        userTurnedOff = true
        let watched = FileManager.default.fileExists(atPath: Self.flag.path)
        guard watched else {
            // Nobody is watching (leftover after a reboot): fix it directly.
            _ = runAsAdmin("pmset -a disablesleep 0")
            isStale = false
            refresh()
            return
        }
        try? FileManager.default.removeItem(at: Self.flag)
        isBusy = true
        // The watcher notices within a few seconds; if it somehow didn't, fix it directly.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pollSeconds + 1.5) { [weak self] in
            guard let self else { return }
            isBusy = false
            if Self.sleepDisabled() { _ = runAsAdmin("pmset -a disablesleep 0") }
            refresh()
        }
    }

    /// Re-enables sleep on quit without asking: removing the flag makes the watcher do it.
    func shutdown() {
        try? FileManager.default.removeItem(at: Self.flag)
    }

    private func refresh() {
        let wasOn = isOn
        isOn = Self.sleepDisabled()
        if isOn { startWatching() } else { stopWatching() }
        if wasOn, !isOn, !userTurnedOff { onAutoOff?() }
        if !isOn { userTurnedOff = false }
    }

    private func startWatching() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isBusy else { return }
                self.refresh()
            }
        }
        timer?.tolerance = 3
    }

    private func stopWatching() {
        timer?.invalidate()
        timer = nil
    }

    /// Shows the system password / Touch ID sheet with Isla's name. It's modal anyway,
    /// so running it on the main actor is fine.
    private func runAsAdmin(_ script: String) -> Bool {
        isBusy = true
        defer { isBusy = false }
        let source = "do shell script \"\(Self.appleScriptEscaped(script))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil
    }

    /// IOPMCopySystemPowerSettings is exported by IOKit but missing from the Swift headers.
    /// It returns the "SystemPowerSettings" dictionary, where pmset stores SleepDisabled. Looked up once.
    private typealias CopyPowerSettings = @convention(c) () -> Unmanaged<CFDictionary>?
    private static let copyPowerSettings: CopyPowerSettings? = {
        guard let iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let symbol = dlsym(iokit, "IOPMCopySystemPowerSettings") else { return nil }
        return unsafeBitCast(symbol, to: CopyPowerSettings.self)
    }()

    static func sleepDisabled() -> Bool {
        guard let copy = copyPowerSettings,
              let settings = copy()?.takeRetainedValue() as? [String: Any] else { return false }
        return (settings["SleepDisabled"] as? NSNumber)?.boolValue ?? false
    }

    /// Runs as root. The background watcher both disables sleep and restores it (on any exit,
    /// including signals), so sleep is never left disabled without it. Battery: unless pmset says
    /// "AC Power", a missing or unreadable percentage counts as low and ends the mode (fail safe).
    /// The foreground part only waits until sleep is really disabled; it fails otherwise.
    /// Its only inputs are our own flag path and pid.
    static func watcherScript(flag: String, pid: Int32) -> String {
        let quotedFlag = "'" + flag.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        ( restore() { pmset -a disablesleep 0; rm -f \(quotedFlag); }; \
        trap restore EXIT; trap 'exit 1' HUP INT TERM; \
        pmset -a disablesleep 1 || exit 1; \
        while [ -f \(quotedFlag) ] && kill -0 \(pid) 2>/dev/null; do \
        batt=$(pmset -g batt 2>/dev/null); \
        case "$batt" in *"AC Power"*) ;; *) \
        pct=$(printf '%s\\n' "$batt" | grep -Eo '[0-9]+%' | head -1 | tr -d %); \
        if [ -z "$pct" ] || [ "$pct" -lt \(minimumBattery) ]; then break; fi ;; \
        esac; \
        sleep \(Int(pollSeconds)); \
        done ) < /dev/null > /dev/null 2>&1 &
        i=0; while [ $i -lt 30 ] && ! pmset -g | grep -Eq 'SleepDisabled[[:space:]]+1'; do sleep 0.1; i=$((i+1)); done
        pmset -g | grep -Eq 'SleepDisabled[[:space:]]+1'
        """
    }

    private static func appleScriptEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}
