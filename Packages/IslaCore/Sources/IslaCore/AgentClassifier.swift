import Foundation

public enum AgentKind: String, Sendable, CaseIterable {
    case claude
    case codex

    public var displayName: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        }
    }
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

    public static func kind(name: String, path: String) -> AgentKind? {
        let lowerPath = path.lowercased()
        // Desktop apps (Claude.app, Codex.app UI) are not CLI agents.
        if lowerPath.contains("/claude.app/") { return nil }
        let lowerName = name.lowercased()
        let file = (lowerPath as NSString).lastPathComponent
        if lowerName == "claude" || file == "claude" || lowerPath.contains("/share/claude/versions/") { return .claude }
        if lowerName == "codex" || file == "codex" { return .codex }
        return nil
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
