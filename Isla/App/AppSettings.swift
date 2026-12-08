import Foundation

enum NotchStyle: String, CaseIterable, Identifiable {
    case black
    case glass

    var id: String { rawValue }
    var title: String {
        switch self {
        case .black: String(localized: "Negro")
        case .glass: String(localized: "Vidrio")
        }
    }
}

/// The UI language. Applied through the app's `AppleLanguages` default, so it takes effect on next launch.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case spanish
    case english

    var id: String { rawValue }
    /// Language names stay in their own language so anyone can find theirs.
    var title: String {
        switch self {
        case .system: String(localized: "Automático")
        case .spanish: "Español"
        case .english: "English"
        }
    }

    var code: String? {
        switch self {
        case .system: nil
        case .spanish: "es"
        case .english: "en"
        }
    }

    /// The localization this choice ends up using ("es" or "en").
    var resolvedCode: String {
        if let code { return code }
        let system = UserDefaults(suiteName: UserDefaults.globalDomain)?.stringArray(forKey: "AppleLanguages") ?? Locale.preferredLanguages
        return Bundle.preferredLocalizations(from: ["es", "en"], forPreferences: system).first ?? "es"
    }
}

/// User preferences, persisted in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var style: NotchStyle { didSet { defaults.set(style.rawValue, forKey: Key.style) } }
    var openOnHover: Bool { didSet { defaults.set(openOnHover, forKey: Key.openOnHover) } }
    var showMusicWhenClosed: Bool { didSet { defaults.set(showMusicWhenClosed, forKey: Key.showMusic) } }
    var showAgentsWhenClosed: Bool { didSet { defaults.set(showAgentsWhenClosed, forKey: Key.showAgents) } }
    var notifyAgentFinished: Bool { didSet { defaults.set(notifyAgentFinished, forKey: Key.notifyAgent) } }
    var soundOnAgentFinished: Bool { didSet { defaults.set(soundOnAgentFinished, forKey: Key.soundAgent) } }
    var notifyCharging: Bool { didSet { defaults.set(notifyCharging, forKey: Key.notifyCharging) } }
    var notifyHeadphones: Bool { didSet { defaults.set(notifyHeadphones, forKey: Key.notifyHeadphones) } }
    var lyricsEnabled: Bool { didSet { defaults.set(lyricsEnabled, forKey: Key.lyrics) } }
    var haptics: Bool { didSet { defaults.set(haptics, forKey: Key.haptics) } }
    var theme: ThemeID { didSet { defaults.set(theme.rawValue, forKey: Key.theme) } }
    var glassClear: Bool { didSet { defaults.set(glassClear, forKey: Key.glassClear) } }
    var glassVariant: Int { didSet { defaults.set(glassVariant, forKey: Key.glassVariant) } }
    var glassTinted: Bool { didSet { defaults.set(glassTinted, forKey: Key.glassTinted) } }
    var wallpaperEnabled: Bool { didSet { defaults.set(wallpaperEnabled, forKey: Key.wallpaper) } }
    var wallpaperMotion: Bool { didSet { defaults.set(wallpaperMotion, forKey: Key.wallpaperMotion) } }
    var lockScreenEnabled: Bool { didSet { defaults.set(lockScreenEnabled, forKey: Key.lockScreen) } }
    var bordersEnabled: Bool { didSet { defaults.set(bordersEnabled, forKey: Key.borders) } }
    var notifyNeedsYou: Bool { didSet { defaults.set(notifyNeedsYou, forKey: Key.notifyNeedsYou) } }
    /// Permission requests and questions from agents with Isla's hooks are answered in the notch.
    var approveFromNotch: Bool { didSet { defaults.set(approveFromNotch, forKey: Key.approveFromNotch) } }
    /// Jump to the exact iTerm2/Terminal/Ghostty tab (macOS asks once to let Isla control it).
    var exactTabJump: Bool { didSet { defaults.set(exactTabJump, forKey: Key.exactTabJump) } }
    var keepAwakeForAgents: Bool { didSet { defaults.set(keepAwakeForAgents, forKey: Key.keepAwakeForAgents) } }
    var notifyUsageLimits: Bool { didSet { defaults.set(notifyUsageLimits, forKey: Key.notifyUsage) } }
    var phonePush: Bool { didSet { defaults.set(phonePush, forKey: Key.phonePush) } }
    var phoneTopic: String { didSet { defaults.set(phoneTopic, forKey: Key.phoneTopic) } }
    var phoneOnlyWhenAway: Bool { didSet { defaults.set(phoneOnlyWhenAway, forKey: Key.phoneOnlyWhenAway) } }
    var phoneIncludeProject: Bool { didSet { defaults.set(phoneIncludeProject, forKey: Key.phoneIncludeProject) } }
    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: Key.language)
            Self.apply(language, to: defaults)
        }
    }

    /// True when the chosen language differs from the one this launch is showing.
    var needsRestart: Bool { language.resolvedCode != Bundle.main.preferredLocalizations.first }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Checked before registering defaults: a stored value means a previous version ran.
        let isExistingInstall = [Key.theme, Key.style, Key.phoneTopic, "welcomeShown"].contains { defaults.object(forKey: $0) != nil }
        if let saved = defaults.string(forKey: Key.language).flatMap(AppLanguage.init(rawValue:)) {
            language = saved
        } else if isExistingInstall {
            // Isla was Spanish-only before: keep existing users in Spanish whatever the system says.
            language = .spanish
            defaults.set(AppLanguage.spanish.rawValue, forKey: Key.language)
            Self.apply(.spanish, to: defaults)
        } else {
            language = .system
        }
        defaults.register(defaults: [
            Key.style: NotchStyle.glass.rawValue,
            Key.theme: ThemeID.music.rawValue,
            Key.glassClear: false,
            Key.glassVariant: 11,
            Key.glassTinted: true,
            Key.wallpaper: false,
            Key.wallpaperMotion: true,
            Key.lockScreen: true,
            Key.borders: false,
            Key.openOnHover: true,
            Key.showMusic: true,
            Key.showAgents: true,
            Key.notifyAgent: true,
            Key.soundAgent: false,
            Key.notifyCharging: true,
            Key.notifyHeadphones: true,
            Key.lyrics: true,
            Key.haptics: true,
            Key.notifyNeedsYou: true,
            Key.approveFromNotch: true,
            Key.exactTabJump: false,
            Key.keepAwakeForAgents: true,
            Key.notifyUsage: true,
            Key.phonePush: false,
            Key.phoneOnlyWhenAway: true,
            Key.phoneIncludeProject: false,
        ])
        style = NotchStyle(rawValue: defaults.string(forKey: Key.style) ?? "") ?? .black
        openOnHover = defaults.bool(forKey: Key.openOnHover)
        showMusicWhenClosed = defaults.bool(forKey: Key.showMusic)
        showAgentsWhenClosed = defaults.bool(forKey: Key.showAgents)
        notifyAgentFinished = defaults.bool(forKey: Key.notifyAgent)
        soundOnAgentFinished = defaults.bool(forKey: Key.soundAgent)
        notifyCharging = defaults.bool(forKey: Key.notifyCharging)
        notifyHeadphones = defaults.bool(forKey: Key.notifyHeadphones)
        lyricsEnabled = defaults.bool(forKey: Key.lyrics)
        haptics = defaults.bool(forKey: Key.haptics)
        theme = ThemeID(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? .music
        glassClear = defaults.bool(forKey: Key.glassClear)
        glassVariant = defaults.integer(forKey: Key.glassVariant)
        glassTinted = defaults.bool(forKey: Key.glassTinted)
        wallpaperEnabled = defaults.bool(forKey: Key.wallpaper)
        wallpaperMotion = defaults.bool(forKey: Key.wallpaperMotion)
        lockScreenEnabled = defaults.bool(forKey: Key.lockScreen)
        bordersEnabled = defaults.bool(forKey: Key.borders)
        notifyNeedsYou = defaults.bool(forKey: Key.notifyNeedsYou)
        approveFromNotch = defaults.bool(forKey: Key.approveFromNotch)
        exactTabJump = defaults.bool(forKey: Key.exactTabJump)
        keepAwakeForAgents = defaults.bool(forKey: Key.keepAwakeForAgents)
        notifyUsageLimits = defaults.bool(forKey: Key.notifyUsage)
        phonePush = defaults.bool(forKey: Key.phonePush)
        phoneOnlyWhenAway = defaults.bool(forKey: Key.phoneOnlyWhenAway)
        phoneIncludeProject = defaults.bool(forKey: Key.phoneIncludeProject)
        // The private topic is made once and kept, so the phone stays subscribed.
        if let topic = defaults.string(forKey: Key.phoneTopic), PhonePush.isValid(topic) {
            phoneTopic = topic
        } else {
            phoneTopic = PhonePush.newTopic()
            defaults.set(phoneTopic, forKey: Key.phoneTopic)
        }
    }

    /// Writes or clears the app's `AppleLanguages`, which picks the localization at launch.
    private static func apply(_ language: AppLanguage, to defaults: UserDefaults) {
        if let code = language.code {
            defaults.set([code], forKey: Key.appleLanguages)
        } else {
            defaults.removeObject(forKey: Key.appleLanguages)
        }
    }

    private enum Key {
        static let language = "language"
        static let appleLanguages = "AppleLanguages"
        static let style = "style"
        static let openOnHover = "openOnHover"
        static let showMusic = "showMusicWhenClosed"
        static let showAgents = "showAgentsWhenClosed"
        static let notifyAgent = "notifyAgentFinished"
        static let soundAgent = "soundOnAgentFinished"
        static let notifyCharging = "notifyCharging"
        static let notifyHeadphones = "notifyHeadphones"
        static let lyrics = "lyricsEnabled"
        static let haptics = "haptics"
        static let theme = "theme"
        static let glassClear = "glassClear"
        static let glassVariant = "glassVariant"
        static let glassTinted = "glassTinted"
        static let wallpaper = "wallpaperEnabled"
        static let wallpaperMotion = "wallpaperMotion"
        static let lockScreen = "lockScreenEnabled"
        static let borders = "bordersEnabled"
        static let notifyNeedsYou = "notifyNeedsYou"
        static let approveFromNotch = "approveFromNotch"
        static let exactTabJump = "exactTabJump"
        static let keepAwakeForAgents = "keepAwakeForAgents"
        static let notifyUsage = "notifyUsageLimits"
        static let phonePush = "phonePush"
        static let phoneTopic = "phoneTopic"
        static let phoneOnlyWhenAway = "phoneOnlyWhenAway"
        static let phoneIncludeProject = "phoneIncludeProject"
    }
}
