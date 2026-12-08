import Darwin
import Foundation

/// One hook Isla wants an agent to run.
public struct HookSpec: Equatable, Sendable {
    public var event: String
    public var matcher: String?
    public var command: String
    /// How long the agent waits for the command (seconds; Gemini: milliseconds).
    public var timeout: Int?
    /// Handler name, for agents that list hooks by name (Gemini).
    public var name: String?

    public init(event: String, matcher: String? = nil, command: String, timeout: Int? = nil, name: String? = nil) {
        self.event = event
        self.matcher = matcher
        self.command = command
        self.timeout = timeout
        self.name = name
    }
}

/// Adds and removes Isla's entries in the JSON hook settings shared by Claude Code, Codex
/// (hooks.json) and Gemini CLI: `{"hooks": {"Event": [{"matcher": "…", "hooks": [{"type": "command", "command": "…"}]}]}}`.
/// Everything else in the file — including the person's own hooks — is left alone.
public enum HookConfigMerge {
    /// Any command running the helper's `hook` subcommand (path quoted or not) belongs to Isla.
    public static func isIsla(_ command: String) -> Bool {
        command.contains("isla-cli hook ") || command.contains("isla-cli' hook ")
    }

    /// The settings with Isla's previous entries replaced by `specs`.
    public static func install(_ specs: [HookSpec], into settings: [String: Any]) -> [String: Any] {
        var result = uninstall(from: settings)
        var hooks = result["hooks"] as? [String: Any] ?? [:]
        for spec in specs {
            var groups = hooks[spec.event] as? [Any] ?? []
            var handler: [String: Any] = ["type": "command", "command": spec.command]
            if let timeout = spec.timeout { handler["timeout"] = timeout }
            if let name = spec.name { handler["name"] = name }
            var group: [String: Any] = ["hooks": [handler]]
            if let matcher = spec.matcher { group["matcher"] = matcher }
            groups.append(group)
            hooks[spec.event] = groups
        }
        if !hooks.isEmpty { result["hooks"] = hooks }
        return result
    }

    /// The settings without any of Isla's entries; empty groups and events are dropped.
    public static func uninstall(from settings: [String: Any]) -> [String: Any] {
        var result = settings
        guard let hooks = settings["hooks"] as? [String: Any] else { return result }
        var cleaned: [String: Any] = [:]
        for (event, value) in hooks {
            guard let groups = value as? [Any] else {
                cleaned[event] = value
                continue
            }
            let kept: [Any] = groups.compactMap { item in
                guard var group = item as? [String: Any], let handlers = group["hooks"] as? [Any] else { return item }
                let others = handlers.filter { handler in
                    guard let command = (handler as? [String: Any])?["command"] as? String else { return true }
                    return !isIsla(command)
                }
                if others.isEmpty { return nil }
                group["hooks"] = others
                return group
            }
            if !kept.isEmpty { cleaned[event] = kept }
        }
        if cleaned.isEmpty { result["hooks"] = nil } else { result["hooks"] = cleaned }
        return result
    }

    /// Isla's entries currently in the settings: event → commands.
    public static func installed(in settings: [String: Any]) -> [String: [String]] {
        guard let hooks = settings["hooks"] as? [String: Any] else { return [:] }
        var found: [String: [String]] = [:]
        for (event, value) in hooks {
            for group in value as? [Any] ?? [] {
                for handler in (group as? [String: Any])?["hooks"] as? [Any] ?? [] {
                    if let command = (handler as? [String: Any])?["command"] as? String, isIsla(command) {
                        found[event, default: []].append(command)
                    }
                }
            }
        }
        return found
    }

    /// A shell-safe command line for the helper at `path`.
    public static func command(helper path: String, agent: String, event: String, blocking: Bool = false, timeout: Int? = nil) -> String {
        var parts = [shellQuote(path), "hook", agent, event]
        if blocking { parts.append("--blocking") }
        if let timeout { parts += ["--timeout", String(timeout)] }
        return parts.joined(separator: " ")
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Same JSON content, whatever the key order (skip rewriting files that didn't change).
    public static func sameDocument(_ lhs: [String: Any], _ rhs: [String: Any]) -> Bool {
        let encode = { (value: [String: Any]) in try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) }
        return encode(lhs) == encode(rhs)
    }

    // MARK: Files

    public enum FileError: Error, Equatable { case notJSONObject }

    public static func read(_ url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        let data = try Data(contentsOf: url)
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw FileError.notJSONObject }
        return object
    }

    /// Writes atomically, after copying the current file to `<name>.isla-backup-<timestamp>`.
    /// A symlinked config (dotfiles repos) is written through, so the link stays a link.
    /// The new file is created with the old one's permissions before it replaces it, so a
    /// 0600 settings file (it can hold tokens) is never readable by others, even briefly.
    public static func write(_ settings: [String: Any], to link: URL, now: Date = Date()) throws {
        let fileManager = FileManager.default
        let url = link.resolvingSymlinksInPath()
        let folder = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        var permissions: NSNumber?
        if fileManager.fileExists(atPath: url.path) {
            permissions = try fileManager.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
            let backup = folder.appending(path: "\(url.lastPathComponent).isla-backup-\(backupStamp(now))")
            if !fileManager.fileExists(atPath: backup.path) { try fileManager.copyItem(at: url, to: backup) }
        }
        var data = try JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        let temporary = folder.appending(path: ".\(url.lastPathComponent).isla-\(UUID().uuidString.prefix(8))")
        let attributes: [FileAttributeKey: Any] = [.posixPermissions: permissions ?? NSNumber(value: 0o600)]
        guard fileManager.createFile(atPath: temporary.path, contents: data, attributes: attributes) else {
            throw CocoaError(.fileWriteUnknown)
        }
        guard Darwin.rename(temporary.path, url.path) == 0 else {
            let code = errno
            try? fileManager.removeItem(at: temporary)
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    /// One backup per write (to the second), so every earlier version can be restored.
    static func backupStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.string(from: date)
    }
}
