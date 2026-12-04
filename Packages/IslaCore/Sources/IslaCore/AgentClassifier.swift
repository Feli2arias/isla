import Foundation

public enum AgentKind: String, Sendable, CaseIterable {
    case claude
    case codex
    case gemini
    case opencode
    case cursor
    case aider
    case amp
    case copilot
    case goose
    case crush
    case qwen
    case droid

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini"
        case .opencode: "OpenCode"
        case .cursor: "Cursor"
        case .aider: "Aider"
        case .amp: "Amp"
        case .copilot: "Copilot"
        case .goose: "Goose"
        case .crush: "Crush"
        case .qwen: "Qwen"
        case .droid: "Droid"
        }
    }

    /// Claude Code and Codex leave transcripts Isla can read (exact state, current step, "needs you").
    /// The rest are followed by CPU only.
    public var readsTranscript: Bool { self == .claude || self == .codex }

    /// Closed-notch priority when several kinds are busy.
    public var priority: Int { readsTranscript ? (self == .claude ? 0 : 1) : 2 }
}

public enum AgentActivity: Sendable, Equatable {
    case working
    /// Stopped on a permission prompt or a question: waiting for the person.
    case needsYou
    case idle
}

/// Pure rules for spotting coding agents among running processes.
public enum AgentClassifier {
    /// CPU (across the agent and its children) above this means it is doing something.
    public static let workingCPUPercent = 2.0
    /// A transcript written this recently means the agent is mid-turn.
    public static let recentWriteSeconds: TimeInterval = 20

    /// Command names of the CLIs that aren't Claude or Codex. Native binaries match by name;
    /// Node/Bun/Python ones match by the script they run.
    static let commands: [String: AgentKind] = [
        "gemini": .gemini,
        "opencode": .opencode,
        "cursor-agent": .cursor,
        "aider": .aider,
        "amp": .amp,
        "copilot": .copilot,
        "goose": .goose,
        "crush": .crush,
        "qwen": .qwen,
        "droid": .droid,
    ]

    /// Package folders, for installs where the script isn't named after the command.
    static let packages: [(marker: String, kind: AgentKind)] = [
        ("/@google/gemini-cli", .gemini),
        ("/opencode-ai/", .opencode),
        ("/cursor-agent/", .cursor),
        ("/aider/", .aider),
        ("/aider_chat/", .aider),
        ("/@sourcegraph/amp", .amp),
        ("/@github/copilot", .copilot),
        ("/@qwen-code/qwen-code", .qwen),
        ("/@factory/cli", .droid),
    ]

    /// Interpreters an agent CLI may run under; for these the arguments decide.
    public static func isRuntime(_ name: String) -> Bool {
        let lower = name.lowercased()
        return ["node", "bun", "deno"].contains(lower) || lower.hasPrefix("python")
    }

    /// Names worth a closer look (the full path and arguments cost more to read).
    public static func mightBeAgent(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == "claude" || lower == "codex" || commands[lower] != nil || isRuntime(lower) { return true }
        // Claude Code's native binary is named after its version ("2.1.12").
        return !name.isEmpty && name.allSatisfy { $0.isNumber || $0 == "." }
    }

    public static func kind(name: String, path: String, arguments: [String] = []) -> AgentKind? {
        let lowerPath = path.lowercased()
        // Desktop apps (Claude.app, Cursor.app…) are not CLI agents. Codex.app's app-server is
        // handled as a background server.
        if lowerPath.contains("/claude.app/") { return nil }
        let lowerName = name.lowercased()
        let file = (lowerPath as NSString).lastPathComponent
        if lowerName == "claude" || file == "claude" || lowerPath.contains("/share/claude/versions/") { return .claude }
        if lowerName == "codex" || file == "codex" { return .codex }
        if lowerPath.contains(".app/") { return nil }
        if let kind = commands[lowerName] ?? commands[file] { return kind }
        guard isRuntime(lowerName) || isRuntime(file) else { return nil }
        return scriptKind(arguments)
    }

    /// The agent a Node/Python process is running: the first argument that isn't a flag.
    static func scriptKind(_ arguments: [String]) -> AgentKind? {
        guard let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") })?.lowercased() else { return nil }
        let base = (script as NSString).lastPathComponent
        let command = base.hasSuffix(".js") || base.hasSuffix(".mjs") || base.hasSuffix(".py") ? (base as NSString).deletingPathExtension : base
        if let kind = commands[command] { return kind }
        return packages.first { script.contains($0.marker) }?.kind
    }

    public static func activity(cpuPercent: Double, secondsSinceWrite: TimeInterval?) -> AgentActivity {
        if cpuPercent >= workingCPUPercent { return .working }
        if let seconds = secondsSinceWrite, seconds < recentWriteSeconds { return .working }
        return .idle
    }

    /// Claude Code stores transcripts in ~/.claude/projects/<cwd with non-alphanumerics as "-">.
    public static func claudeProjectFolder(for cwd: String) -> String {
        String(cwd.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" })
    }

    public static func projectName(cwd: String?, home: String = NSHomeDirectory()) -> String? {
        guard let cwd, cwd != "/", cwd != home else { return nil }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }
}
