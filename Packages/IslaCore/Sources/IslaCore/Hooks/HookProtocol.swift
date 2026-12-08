import Foundation

/// The wire format between the `isla-cli hook` helper (run by an agent as its hook command) and
/// the Isla app: one JSON line from the helper, then — for blocking events only — one JSON line
/// back. The app decides; the helper only prints `stdout` and exits with `exitCode`.
public enum HookProtocol {
    public static let version = 1
    /// Longest line either side will accept (a Write tool call can carry a whole file).
    public static let maxLineBytes = 8 * 1024 * 1024
    /// For blocking events the app first sends this line once it has taken the call on its
    /// main thread (a card is about to show). No ack in `ackTimeout` → the helper passes
    /// through, so a stalled Isla never leaves an agent waiting.
    public static let ackLine = Data("{\"ack\":true}\n".utf8)
    public static let ackTimeout: TimeInterval = 3

    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(value)
        data.append(0x0A)
        return data
    }

    public static func decodeLine<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        var line = data
        while let last = line.last, last == 0x0A || last == 0x0D { line.removeLast() }
        return try JSONDecoder().decode(type, from: line)
    }
}

/// Where the hook ran: enough to find the agent's process and its exact terminal tab.
public struct HookContext: Codable, Equatable, Sendable {
    /// The helper's parent (the agent, or a shell the agent started).
    public var parentPID: Int32
    /// `parentPID` and its parents, nearest first, captured when the hook ran.
    public var ancestors: [Int32]
    public var cwd: String
    /// The agent's terminal device ("/dev/ttys012"), from the first ancestor that has one.
    public var tty: String?
    /// Terminal-identifying environment variables (whitelisted, see `HookContext.environmentKeys`).
    public var environment: [String: String]

    public init(parentPID: Int32, ancestors: [Int32] = [], cwd: String, tty: String? = nil, environment: [String: String]) {
        self.parentPID = parentPID
        self.ancestors = ancestors
        self.cwd = cwd
        self.tty = tty
        self.environment = environment
    }

    /// Only these are forwarded: they name the terminal, tab or pane, never secrets.
    public static let environmentKeys: [String] = [
        "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "__CFBundleIdentifier",
        "ITERM_SESSION_ID",
        "GHOSTTY_RESOURCES_DIR", "GHOSTTY_BIN_DIR",
        "KITTY_WINDOW_ID", "KITTY_PID", "KITTY_LISTEN_ON",
        "WEZTERM_PANE", "WEZTERM_UNIX_SOCKET",
        "WARP_IS_LOCAL_SHELL_SESSION",
        "TMUX", "TMUX_PANE", "ZELLIJ", "ZELLIJ_SESSION_NAME", "ZELLIJ_PANE_ID",
        "VSCODE_PID", "VSCODE_GIT_IPC_HANDLE", "CURSOR_TRACE_ID",
        "CLAUDE_PROJECT_DIR", "GROK_HOOK_EVENT", "LC_TERMINAL", "TERM_SESSION_ID",
    ]

    private enum CodingKeys: String, CodingKey { case parentPID, ancestors, cwd, tty, environment }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        parentPID = try container.decode(Int32.self, forKey: .parentPID)
        ancestors = try container.decodeIfPresent([Int32].self, forKey: .ancestors) ?? []
        cwd = try container.decode(String.self, forKey: .cwd)
        tty = try container.decodeIfPresent(String.self, forKey: .tty)
        environment = try container.decodeIfPresent([String: String].self, forKey: .environment) ?? [:]
    }

    public static func filter(_ environment: [String: String]) -> [String: String] {
        environment.filter { environmentKeys.contains($0.key) }
    }
}

/// One hook call, as sent by the helper.
public struct HookEnvelope: Codable, Equatable, Sendable {
    public var v: Int
    public var id: String
    /// "claude", "codex", "cursor", "gemini", "opencode"… (AgentKind raw values).
    public var agent: String
    /// The agent's own event name, e.g. "PermissionRequest", "Stop".
    public var event: String
    /// The helper waits for a reply only when true.
    public var blocking: Bool
    /// The agent's stdin JSON, untouched.
    public var payload: JSONValue
    public var context: HookContext

    public init(id: String = UUID().uuidString, agent: String, event: String, blocking: Bool, payload: JSONValue, context: HookContext) {
        self.v = HookProtocol.version
        self.id = id
        self.agent = agent
        self.event = event
        self.blocking = blocking
        self.payload = payload
        self.context = context
    }
}

/// The app's answer to a blocking hook. An empty `stdout` with exit 0 means "no opinion":
/// the agent carries on exactly as if Isla weren't there.
public struct HookReply: Codable, Equatable, Sendable {
    public var v: Int
    public var id: String
    public var stdout: String
    public var exitCode: Int32

    public init(id: String, stdout: String = "", exitCode: Int32 = 0) {
        self.v = HookProtocol.version
        self.id = id
        self.stdout = stdout
        self.exitCode = exitCode
    }

    public static func passThrough(id: String) -> HookReply { HookReply(id: id) }
}

/// Shared locations.
public enum IslaPaths {
    /// ~/Library/Application Support/Isla/run — mode 0700, so only this user can reach the socket.
    public static func runDirectory(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appending(path: "Library/Application Support/Isla/run", directoryHint: .isDirectory)
    }

    public static func socket(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        runDirectory(home: home).appending(path: "isla.sock")
    }
}
