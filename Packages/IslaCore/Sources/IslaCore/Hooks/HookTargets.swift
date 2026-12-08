import Foundation

/// An agent whose hooks Isla can install, and exactly what it writes there.
public enum HookTarget: String, CaseIterable, Sendable {
    case claude, codex, gemini, cursor, opencode

    public var kind: AgentKind {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .gemini: .gemini
        case .cursor: .cursor
        case .opencode: .opencode
        }
    }

    /// The agent's own folder; Isla never creates it (that would make the agent look installed).
    public func home(_ base: URL) -> URL {
        switch self {
        case .claude:
            if let custom = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"], !custom.isEmpty {
                return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
            }
            return base.appending(path: ".claude", directoryHint: .isDirectory)
        case .codex:
            if let custom = ProcessInfo.processInfo.environment["CODEX_HOME"], !custom.isEmpty {
                return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
            }
            return base.appending(path: ".codex", directoryHint: .isDirectory)
        case .gemini: return base.appending(path: ".gemini", directoryHint: .isDirectory)
        case .cursor: return base.appending(path: ".cursor", directoryHint: .isDirectory)
        case .opencode: return base.appending(path: ".config/opencode", directoryHint: .isDirectory)
        }
    }

    public func configFile(_ base: URL) -> URL {
        switch self {
        case .claude, .gemini: home(base).appending(path: "settings.json")
        case .codex, .cursor: home(base).appending(path: "hooks.json")
        case .opencode: home(base).appending(path: "plugins/\(OpenCodePlugin.fileName)")
        }
    }

    public func isAgentInstalled(_ base: URL) -> Bool {
        FileManager.default.fileExists(atPath: home(base).path)
    }

    /// Whether Isla can answer this agent's permission requests (others are followed, not answered).
    public var answersApprovals: Bool { self == .claude || self == .codex || self == .opencode }

    /// Every hook to install. `claudeVersion` gates events older Claude Code builds reject.
    public func specs(helper: String, claudeVersion: [Int]? = nil) -> [HookSpec] {
        let name = rawValue
        func spec(_ event: String, matcher: String? = nil, blocking: Bool = false, timeout: Int) -> HookSpec {
            HookSpec(event: event, matcher: matcher,
                     command: HookConfigMerge.command(helper: helper, agent: name, event: event, blocking: blocking),
                     timeout: timeout)
        }
        switch self {
        case .claude:
            var specs = [
                spec("SessionStart", timeout: 5), spec("SessionEnd", timeout: 5),
                spec("UserPromptSubmit", timeout: 5),
                spec("PreToolUse", matcher: "*", timeout: 5), spec("PostToolUse", matcher: "*", timeout: 5),
                spec("Notification", matcher: "*", timeout: 5),
                spec("PermissionRequest", matcher: "*", blocking: true, timeout: 86_400),
                spec("Stop", timeout: 5), spec("SubagentStop", timeout: 5), spec("PreCompact", timeout: 5),
            ]
            let version = claudeVersion ?? []
            if version.lexicographicallyPrecedes([2, 1, 78]) == false, !version.isEmpty {
                specs += [spec("StopFailure", timeout: 5), spec("SubagentStart", timeout: 5)]
            }
            if version.lexicographicallyPrecedes([2, 1, 89]) == false, !version.isEmpty {
                specs.append(spec("PostToolUseFailure", matcher: "*", timeout: 5))
            }
            return specs
        case .codex:
            // Codex asks the person to trust every new or changed hook in /hooks: keep these stable.
            // SessionEnd and Interrupt are capped at 3 s.
            return [
                spec("SessionStart", matcher: "startup|resume|clear|compact|fork", timeout: 5), spec("SessionEnd", timeout: 3),
                spec("UserPromptSubmit", timeout: 5),
                spec("PreToolUse", timeout: 5), spec("PostToolUse", timeout: 5),
                spec("PermissionRequest", blocking: true, timeout: 86_400),
                spec("PreCompact", timeout: 5), spec("PostCompact", timeout: 5),
                spec("SubagentStart", timeout: 5), spec("SubagentStop", timeout: 5),
                spec("Stop", timeout: 5), spec("Interrupt", timeout: 3),
            ]
        case .gemini:
            // Milliseconds. Observed only: an "allow" from a hook doesn't skip Gemini's own prompt.
            return ["SessionStart", "SessionEnd", "BeforeAgent", "AfterAgent", "BeforeTool", "AfterTool", "Notification", "PreCompress"]
                .map { event in
                    var item = spec(event, matcher: "*", timeout: event == "SessionEnd" ? 2_000 : 5_000)
                    item.name = "isla"
                    return item
                }
        case .cursor:
            // Grok Build (formerly Cursor). Observed only: before* hooks that wait would hold every
            // tool call, and an answer Cursor can't read blocks it.
            return ["sessionStart", "sessionEnd", "beforeSubmitPrompt", "postToolUse", "postToolUseFailure",
                    "afterShellExecution", "afterFileEdit", "subagentStop", "preCompact", "afterAgentResponse", "stop"]
                .map { HookSpec(event: $0, command: HookConfigMerge.command(helper: helper, agent: name, event: $0)) }
        case .opencode:
            // A plugin, not hook commands (see OpenCodePlugin).
            return []
        }
    }

    // MARK: Install / uninstall

    public enum Status: Equatable, Sendable {
        case agentMissing, notInstalled, installed, outdated
    }

    public func status(base: URL, helper: String, claudeVersion: [Int]? = nil) -> Status {
        guard isAgentInstalled(base) else { return .agentMissing }
        if self == .opencode {
            guard let current = try? String(contentsOf: configFile(base), encoding: .utf8) else { return .notInstalled }
            return current == OpenCodePlugin.source ? .installed : .outdated
        }
        guard let settings = try? HookConfigMerge.read(configFile(base)) else { return .notInstalled }
        let found = self == .cursor ? CursorHooksMerge.installed(in: settings) : HookConfigMerge.installed(in: settings)
        if found.isEmpty { return .notInstalled }
        let wanted = specs(helper: helper, claudeVersion: claudeVersion)
        let current = Set(found.flatMap { event, commands in commands.map { "\(event)|\($0)" } })
        return current == Set(wanted.map { "\($0.event)|\($0.command)" }) ? .installed : .outdated
    }

    public enum InstallError: Error, Equatable { case agentMissing, foreignFile }

    public func install(base: URL, helper: String, claudeVersion: [Int]? = nil) throws {
        // Never create config folders for an agent that isn't there.
        guard isAgentInstalled(base) else { throw InstallError.agentMissing }
        let url = configFile(base)
        if self == .opencode {
            // Only ever replace our own file; one we can't read counts as someone else's.
            if FileManager.default.fileExists(atPath: url.path) {
                let current = try? String(contentsOf: url, encoding: .utf8)
                guard current?.hasPrefix("// Managed by Isla") == true else { throw InstallError.foreignFile }
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(OpenCodePlugin.source.utf8).write(to: url, options: .atomic)
            return
        }
        let settings = try HookConfigMerge.read(url)
        let wanted = specs(helper: helper, claudeVersion: claudeVersion)
        let updated = self == .cursor ? CursorHooksMerge.install(wanted, into: settings) : HookConfigMerge.install(wanted, into: settings)
        if !HookConfigMerge.sameDocument(settings, updated) { try HookConfigMerge.write(updated, to: url) }
    }

    public func uninstall(base: URL) throws {
        let url = configFile(base)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        if self == .opencode {
            // Only ever remove our own file.
            let current = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            if current.hasPrefix("// Managed by Isla") { try FileManager.default.removeItem(at: url) }
            return
        }
        let settings = try HookConfigMerge.read(url)
        let updated = self == .cursor ? CursorHooksMerge.uninstall(from: settings) : HookConfigMerge.uninstall(from: settings)
        if !HookConfigMerge.sameDocument(settings, updated) { try HookConfigMerge.write(updated, to: url) }
    }
}

/// Cursor's flat format: `{"version": 1, "hooks": {"event": [{"command": "…"}]}}`.
public enum CursorHooksMerge {
    public static func install(_ specs: [HookSpec], into settings: [String: Any]) -> [String: Any] {
        var result = uninstall(from: settings)
        if result["version"] == nil { result["version"] = 1 }
        var hooks = result["hooks"] as? [String: Any] ?? [:]
        for spec in specs {
            var entries = hooks[spec.event] as? [Any] ?? []
            entries.append(["command": spec.command])
            hooks[spec.event] = entries
        }
        result["hooks"] = hooks
        return result
    }

    public static func uninstall(from settings: [String: Any]) -> [String: Any] {
        var result = settings
        guard let hooks = settings["hooks"] as? [String: Any] else { return result }
        var cleaned: [String: Any] = [:]
        for (event, value) in hooks {
            guard let entries = value as? [Any] else { cleaned[event] = value; continue }
            let kept = entries.filter { entry in
                guard let command = (entry as? [String: Any])?["command"] as? String else { return true }
                return !HookConfigMerge.isIsla(command)
            }
            if !kept.isEmpty { cleaned[event] = kept }
        }
        result["hooks"] = cleaned.isEmpty ? nil : cleaned
        return result
    }

    public static func installed(in settings: [String: Any]) -> [String: [String]] {
        guard let hooks = settings["hooks"] as? [String: Any] else { return [:] }
        var found: [String: [String]] = [:]
        for (event, value) in hooks {
            for entry in value as? [Any] ?? [] {
                if let command = (entry as? [String: Any])?["command"] as? String, HookConfigMerge.isIsla(command) {
                    found[event, default: []].append(command)
                }
            }
        }
        return found
    }
}
