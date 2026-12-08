import AppKit
import IslaCore
import SwiftUI

/// What the closed notch shows, from most to least important.
enum ClosedActivity: Equatable {
    case none
    case music
    case agents(Int)
    /// An agent stopped to ask for permission or a reply.
    case needsYou(AgentKind, Int)
    /// An agent is blocked on a permission or question Isla can answer.
    case approval(AgentKind, Int)
    case toast(Toast)
}

/// Owns every service and wires their events into the notch.
@MainActor
@Observable
final class AppState {
    let settings: AppSettings

    init(settings: AppSettings? = nil) {
        self.settings = settings ?? AppSettings()
    }
    let notch = NotchModel()
    let media = MediaService()
    let lyrics = LyricsService()
    let agents = AgentMonitor()
    let hooks = HookCenter()
    let agentHooks = AgentHooks()
    let usage = UsageStore()
    let battery = BatteryService()
    let shelf = ShelfStore()
    let keepAwake = KeepAwake()
    let lidMode = LidMode()
    let proximity = ProximityLock()
    let borders = BordersService()

    /// Colors in use right now (the music theme follows the artwork).
    var themeColors: ThemeColors {
        ThemeColors.resolve(settings.theme, artworkAccent: media.track == nil ? nil : media.accent)
    }

    @ObservationIgnored private var windowController: NotchWindowController?
    @ObservationIgnored private var settingsWindow: SettingsWindowController?
    @ObservationIgnored private(set) var wallpaper: WallpaperController?
    @ObservationIgnored private var lockScreen: LockScreenController?
    @ObservationIgnored private var stillTask: Task<Void, Never>?
    @ObservationIgnored private var welcome: WelcomeWindowController?
    /// Set by the lock screen controller while the Mac is locked.
    var isLocked = false

    /// True for a few seconds after the song changes or is paused/resumed: music gets the
    /// closed notch briefly even while agents work.
    private(set) var musicSpotlight = false
    @ObservationIgnored private var spotlightTask: Task<Void, Never>?
    static let musicSpotlightSeconds: Double = 5

    /// Agents come first; music shows when nothing is working, or briefly after a change.
    var closedActivity: ClosedActivity {
        if let approval = hooks.approvals.first { return .approval(approval.kind, hooks.approvals.count) }
        if let toast = notch.toast { return .toast(toast) }
        if settings.showAgentsWhenClosed, let waiting = agents.sessions.first(where: { $0.activity == .needsYou }) {
            return .needsYou(waiting.kind, agents.needsYouCount)
        }
        let working = settings.showAgentsWhenClosed ? agents.workingCount : 0
        let track = media.track
        let musicOn = settings.showMusicWhenClosed && track != nil && (track?.isPlaying == true || musicSpotlight)
        if working > 0, !(musicSpotlight && musicOn) { return .agents(working) }
        if musicOn { return .music }
        return .none
    }

    private func spotlightMusic() {
        musicSpotlight = true
        spotlightTask?.cancel()
        spotlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.musicSpotlightSeconds))
            guard !Task.isCancelled else { return }
            self?.musicSpotlight = false
        }
    }

    /// Isla opens with the Mac by default. Done once, so turning it off in Settings sticks.
    private func enableLaunchAtLoginOnce() {
        let key = "launchAtLoginConfigured"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        do {
            try LaunchAtLogin.set(true)
            UserDefaults.standard.set(true, forKey: key)
        } catch {
            NSLog("Isla: no se pudo activar el inicio automático: \(error.localizedDescription)")
        }
    }

    @ObservationIgnored private var sleepReleaseTask: Task<Void, Never>?

    /// While agents work the Mac stays awake; released a minute after the last one stops.
    private func updateAgentKeepAwake(busy: Bool) {
        sleepReleaseTask?.cancel()
        if busy, settings.keepAwakeForAgents {
            keepAwake.agentsWorking = true
        } else if keepAwake.agentsWorking {
            let immediate = !settings.keepAwakeForAgents
            sleepReleaseTask = Task { [weak self] in
                if !immediate { try? await Task.sleep(for: .seconds(60)) }
                guard !Task.isCancelled else { return }
                self?.keepAwake.agentsWorking = false
            }
        }
    }

    /// Clicking the closed notch: a toast with an action runs it; anything else opens the notch.
    func tapClosed() {
        if case let .toast(toast) = closedActivity, let action = toast.action {
            notch.dismissToast()
            action()
        } else {
            open()
        }
    }

    /// The terminal an approval came from, to answer it there instead: the agent shows its own prompt.
    func jumpToTerminal(of approval: PendingApproval) {
        hooks.handBack(approval)
        let context = approval.envelope.context
        let session = agents.sessions.first { context.ancestors.contains($0.id) }
        session.map { AgentJump.open($0) }
        let location = TerminalLocation(environment: context.environment, tty: context.tty, cwd: context.cwd)
        TerminalFocus.focus(location, allowAppleScript: settings.exactTabJump) { _ in }
    }

    /// Opens the app the agent runs in — its exact tab when the terminal allows — or the notch.
    func jump(to session: AgentSession) {
        let opened = AgentJump.open(session)
        let hook = hooks.state(forAgentPID: session.id, kind: session.kind, cwd: session.cwd)
        let allowAppleScript = settings.exactTabJump
        let pid = session.id, ancestors = session.ancestors, cwd = session.cwd
        DispatchQueue.global(qos: .userInitiated).async {
            var location = TerminalFocus.location(ofAgent: pid, ancestors: ancestors, cwd: cwd)
            if let hook {
                location.environment.merge(hook.environment) { mine, _ in mine }
                if location.cwd == nil { location.cwd = hook.cwd }
            }
            TerminalFocus.focus(location, allowAppleScript: allowAppleScript) { [weak self] focused in
                if !opened, !focused { self?.open() }
            }
        }
    }

    func start() {
        enableLaunchAtLoginOnce()
        wireEvents()
        media.start()
        hooks.handlesApprovals = settings.approveFromNotch
        hooks.onChange = { [weak self] in
            guard let self else { return }
            agents.refresh()
            notch.showsApproval = !hooks.approvals.isEmpty
        }
        agents.hookState = { [weak self] pid, kind, cwd in self?.hooks.state(forAgentPID: pid, kind: kind, cwd: cwd) }
        HelperInstall.refresh()
        agentHooks.repairInstalled()
        hooks.start()
        agents.start()
        usage.start()
        battery.start()
        lidMode.start()
        let controller = NotchWindowController(state: self)
        windowController = controller
        controller.start()
        let wallpaper = WallpaperController(state: self)
        self.wallpaper = wallpaper
        wallpaper.start()
        let lockScreen = LockScreenController(state: self)
        self.lockScreen = lockScreen
        lockScreen.start()
        if settings.bordersEnabled { borders.apply(enabled: true, colors: themeColors) }
        if settings.wallpaperEnabled { scheduleDesktopStill() }
        watchSettings()
        if WelcomeWindowController.shouldShow {
            let welcome = WelcomeWindowController(state: self)
            self.welcome = welcome
            welcome.show()
        }
    }

    /// Reacts to setting and theme changes, wherever they come from (settings window, menu).
    private func watchSettings() {
        // New song, or play/pause: show the music for a moment.
        watch({ self.media.track.map { "\($0.key)|\($0.isPlaying)" } }) { [weak self] value in
            if value != nil { self?.spotlightMusic() }
        }
        watch({ self.agents.workingCount > 0 && self.settings.keepAwakeForAgents }) { [weak self] busy in
            self?.updateAgentKeepAwake(busy: busy)
        }
        watch({ self.settings.approveFromNotch }) { [weak self] on in
            self?.hooks.handlesApprovals = on
        }
        watch({ self.settings.wallpaperEnabled }) { [weak self] enabled in
            guard let self else { return }
            wallpaper?.update()
            if enabled { scheduleDesktopStill() } else { wallpaper?.restoreDesktop() }
        }
        watch({ self.settings.bordersEnabled }) { [weak self] enabled in
            guard let self else { return }
            borders.apply(enabled: enabled, colors: themeColors)
        }
        watch({ self.themeColors }) { [weak self] colors in
            guard let self else { return }
            borders.recolor(colors)
            if settings.wallpaperEnabled { scheduleDesktopStill(now: isLocked) }
        }
    }

    /// The real desktop picture (shown on the lock screen) follows the theme, a few seconds later.
    /// With the music theme colors change every song, so the still waits a bit while you work;
    /// on the lock screen it follows the song right away.
    func scheduleDesktopStill(now: Bool = false) {
        stillTask?.cancel()
        let delay: Duration = now ? .milliseconds(300) : (settings.theme == .music ? .seconds(20) : .seconds(3))
        stillTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.wallpaper?.applyStillToDesktop()
        }
    }

    private func watch<Value: Equatable>(_ value: @escaping @MainActor () -> Value, then action: @escaping @MainActor (Value) -> Void) {
        let before = value()
        withObservationTracking {
            _ = value()
        } onChange: { [weak self] in
            Task { @MainActor in
                let after = value()
                if after != before { action(after) }
                self?.watch(value, then: action)
            }
        }
    }

    func setMusicFocus(_ on: Bool) {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { notch.musicFocus = on }
    }

    func lockNow() {
        close()
        ScreenLock.lockNow()
    }

    func open(tab: NotchTab? = nil) { windowController?.open(tab: tab) }
    func close() { windowController?.close() }

    func showSettings() {
        let controller = settingsWindow ?? SettingsWindowController(state: self)
        settingsWindow = controller
        controller.show()
    }

    /// Phone notification through ntfy, if turned on (by default only when you're away).
    /// If you're at the Mac when an agent starts waiting, check again later: you may have left.
    private func pushToPhone(title: String, session: AgentSession, tags: [String], recheckWhileWaiting: Bool = false) {
        guard settings.phonePush else { return }
        let message = settings.phoneIncludeProject ? session.project : String(localized: "Desde tu Mac")
        guard settings.phoneOnlyWhenAway, !PhonePush.personIsAway(isLocked: isLocked) else {
            PhonePush.send(topic: settings.phoneTopic, title: title, message: message, tags: tags)
            return
        }
        guard recheckWhileWaiting else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(150))
            guard let self, settings.phonePush,
                  agents.sessions.contains(where: { $0.id == session.id && $0.activity == .needsYou }),
                  PhonePush.personIsAway(isLocked: isLocked) else { return }
            PhonePush.send(topic: settings.phoneTopic, title: title, message: message, tags: tags)
        }
    }

    private func wireEvents() {
        media.onTrackChanged = { [weak self] track in
            guard let self else { return }
            if settings.lyricsEnabled { lyrics.load(for: track) } else { lyrics.clear() }
        }
        agents.onFinished = { [weak self] session in
            guard let self else { return }
            pushToPhone(title: String(localized: "\(session.kind.displayName) terminó"), session: session, tags: ["white_check_mark"])
            guard settings.notifyAgentFinished else { return }
            notch.show(Toast(
                symbol: "checkmark.circle.fill",
                tint: .green,
                title: String(localized: "\(session.kind.displayName) terminó"),
                detail: session.project,
                trailing: nil,
                critter: session.kind,
                mood: .celebrating,
                action: { [weak self] in self?.jump(to: session) }
            ), for: 4)
            if settings.soundOnAgentFinished { NSSound(named: "Glass")?.play() }
        }
        agents.onNeedsYou = { [weak self] session in
            guard let self else { return }
            let asking = session.action?.kind == .asking
            let title = asking
                ? String(localized: "\(session.kind.displayName) tiene una pregunta")
                : String(localized: "\(session.kind.displayName) necesita permiso")
            pushToPhone(title: title, session: session, tags: ["raised_hand"], recheckWhileWaiting: true)
            guard settings.notifyNeedsYou else { return }
            notch.show(Toast(
                symbol: "hand.raised.fill",
                tint: .yellow,
                title: title,
                detail: session.project,
                trailing: nil,
                critter: session.kind,
                mood: .needsYou,
                action: { [weak self] in self?.jump(to: session) }
            ), for: 6)
            if settings.soundOnAgentFinished { NSSound(named: "Tink")?.play() }
        }
        usage.onAlert = { [weak self] provider, alert in
            guard let self, settings.notifyUsageLimits else { return }
            switch alert {
            case let .nearLimit(window, percent):
                notch.show(Toast(symbol: "gauge.with.dots.needle.67percent", tint: percent >= 95 ? .red : .orange,
                                 title: String(localized: "\(provider): usaste el \(percent)%"),
                                 detail: String(localized: "Límite de \(window)"), trailing: "\(percent)%"), for: 6)
            case let .renewed(window):
                notch.show(Toast(symbol: "arrow.clockwise.circle.fill", tint: .green,
                                 title: String(localized: "\(provider) se renovó"),
                                 detail: String(localized: "Límite de \(window): podés seguir"), trailing: nil), for: 5)
            }
        }
        lidMode.onStale = { [weak self] in
            self?.notch.show(Toast(symbol: "exclamationmark.triangle.fill", tint: .orange, title: String(localized: "Tu Mac no puede dormir"), detail: String(localized: "Quedó de la tapa cerrada: tocá la laptop para arreglarlo"), trailing: nil), for: 12)
        }
        lidMode.onAutoOff = { [weak self] in
            self?.notch.show(Toast(symbol: "laptopcomputer", tint: .orange, title: String(localized: "Tapa cerrada apagado"), detail: String(localized: "Batería baja: la Mac ya puede dormir"), trailing: nil), for: 6)
        }
        battery.onPowerConnected = { [weak self] percent in
            guard let self, settings.notifyCharging else { return }
            notch.show(Toast(symbol: "bolt.fill", tint: .green, title: String(localized: "Cargando"), detail: String(localized: "Batería al \(percent)%"), trailing: "\(percent)%"))
        }
        battery.onAccessoryConnected = { [weak self] accessory in
            guard let self, settings.notifyHeadphones else { return }
            notch.show(Toast(
                symbol: Headphones.symbol(for: accessory.name),
                tint: .white,
                title: Headphones.shortName(accessory.name),
                detail: String(localized: "Conectados"),
                trailing: "\(accessory.percent)%"
            ))
        }
    }
}
