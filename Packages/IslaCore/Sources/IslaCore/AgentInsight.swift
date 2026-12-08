import Foundation

/// What an agent is doing right now, read from its last tool call.
public struct AgentAction: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case editing, reading, running, searching, browsing, delegating, planning, asking, thinking, tool
    }

    public let kind: Kind
    /// A file name, command, query or tool name. Short, one line.
    public let detail: String?

    public init(kind: Kind, detail: String? = nil) {
        self.kind = kind
        self.detail = detail.flatMap(AgentAction.short)
    }

    static func short(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty else { return nil }
        return line.count > 48 ? String(line.prefix(47)) + "…" : line
    }
}

/// Extra facts from the end of a transcript, beyond working/idle.
public struct TranscriptInsight: Equatable, Sendable {
    public var action: AgentAction?
    /// Name of a tool call at the very end with no result yet.
    public var pendingTool: String?
    /// The pending call is a question or a plan the person has to answer.
    public var asksPerson = false
    /// Claude's permission mode ("default", "acceptEdits", "bypassPermissions", "plan"…) or
    /// Codex's approval policy ("never", "on-request"…), when known.
    public var permissionMode: String?

    public init(action: AgentAction? = nil, pendingTool: String? = nil, asksPerson: Bool = false, permissionMode: String? = nil) {
        self.action = action
        self.pendingTool = pendingTool
        self.asksPerson = asksPerson
        self.permissionMode = permissionMode
    }
}

public enum AgentInsight {
    /// Tools that only ever wait for the person.
    static let questionTools: Set<String> = ["AskUserQuestion", "ExitPlanMode", "request_user_input"]
    /// Tools that can legitimately run a long time without a shell child.
    static let slowTools: Set<String> = [
        "Agent", "Task", "TaskOutput", "WebFetch", "WebSearch", "Skill", "BashOutput", "KillShell", "Monitor",
        "web__run", "web_search", "wait", "write_stdin",
    ]
    static let editTools: Set<String> = ["Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch"]
    /// Built-in tools that return in a moment once allowed. Anything else (MCP, plugins) gets
    /// more time before it counts as waiting.
    static let quickTools: Set<String> = [
        "Edit", "MultiEdit", "Write", "NotebookEdit", "Read", "Bash", "Grep", "Glob", "TodoWrite",
        "apply_patch", "shell", "exec_command", "exec", "local_shell", "update_plan",
    ]

    // MARK: Claude Code

    public static func claude(tail: [Data]) -> TranscriptInsight {
        var insight = TranscriptInsight()
        var answered = Set<String>()
        var foundLast = false
        for line in tail.reversed() {
            guard let entry = try? JSONDecoder().decode(ClaudeLine.self, from: line) else { continue }
            if insight.permissionMode == nil, let mode = entry.permissionMode { insight.permissionMode = mode }
            guard !foundLast else {
                if insight.permissionMode != nil { break }
                continue
            }
            switch entry.type {
            case "user":
                for block in entry.message?.blocks ?? [] where block.type == "tool_result" {
                    if let id = block.tool_use_id { answered.insert(id) }
                }
                // A plain prompt (no tool results) means the model is thinking about it.
                if entry.message?.blocks.contains(where: { $0.type == "tool_result" }) == false {
                    insight.action = AgentAction(kind: .thinking)
                    foundLast = true
                }
            case "assistant":
                let blocks = entry.message?.blocks ?? []
                if let call = blocks.last(where: { $0.type == "tool_use" }) {
                    let name = call.name ?? ""
                    insight.action = claudeAction(name: name, input: call.input)
                    if let id = call.id, !answered.contains(id) {
                        insight.pendingTool = name
                        insight.asksPerson = questionTools.contains(name)
                    }
                } else {
                    insight.action = AgentAction(kind: .thinking)
                }
                foundLast = true
            default:
                continue
            }
        }
        return insight
    }

    static func claudeAction(name: String, input: [String: JSONValue]?) -> AgentAction {
        let string = { (key: String) in input?[key]?.string }
        let file = { (key: String) in string(key).map { ($0 as NSString).lastPathComponent } }
        switch name {
        case "Edit", "MultiEdit", "Write": return AgentAction(kind: .editing, detail: file("file_path"))
        case "NotebookEdit": return AgentAction(kind: .editing, detail: file("notebook_path"))
        case "Read": return AgentAction(kind: .reading, detail: file("file_path"))
        case "Bash": return AgentAction(kind: .running, detail: string("description") ?? string("command"))
        case "Grep", "Glob": return AgentAction(kind: .searching, detail: string("pattern"))
        case "WebFetch": return AgentAction(kind: .browsing, detail: string("url").flatMap { URL(string: $0)?.host() })
        case "WebSearch": return AgentAction(kind: .browsing, detail: string("query"))
        case "Agent", "Task": return AgentAction(kind: .delegating, detail: string("description"))
        case "TodoWrite", "TaskCreate", "TaskUpdate", "EnterPlanMode": return AgentAction(kind: .planning)
        case "AskUserQuestion", "ExitPlanMode": return AgentAction(kind: .asking)
        default:
            // mcp__server__tool → "tool"
            let short = name.split(separator: "_", omittingEmptySubsequences: true).last.map(String.init) ?? name
            return AgentAction(kind: .tool, detail: short)
        }
    }

    // MARK: Codex

    public static func codex(tail: [Data]) -> TranscriptInsight {
        var insight = TranscriptInsight()
        var answered = Set<String>()
        var foundLast = false
        for line in tail.reversed() {
            guard let entry = try? JSONDecoder().decode(CodexLine.self, from: line) else { continue }
            if entry.type == "turn_context", insight.permissionMode == nil {
                insight.permissionMode = entry.payload?.approval_policy
            }
            guard !foundLast else {
                if insight.permissionMode != nil { break }
                continue
            }
            guard let payload = entry.payload else { continue }
            switch (entry.type, payload.type) {
            case ("event_msg", "task_complete"), ("event_msg", "turn_aborted"):
                foundLast = true
            case ("event_msg", "task_started"):
                insight.action = AgentAction(kind: .thinking)
                foundLast = true
            case ("response_item", "function_call_output"), ("response_item", "custom_tool_call_output"):
                if let id = payload.call_id { answered.insert(id) }
            case ("response_item", "function_call"), ("response_item", "custom_tool_call"), ("response_item", "local_shell_call"):
                let name = payload.name ?? "shell"
                insight.action = codexAction(name: name, arguments: payload.arguments, input: payload.input, command: payload.action?.command)
                if let id = payload.call_id, !answered.contains(id) {
                    insight.pendingTool = name
                    insight.asksPerson = questionTools.contains(name)
                }
                foundLast = true
            case ("response_item", "reasoning"), ("response_item", "message"):
                insight.action = AgentAction(kind: .thinking)
                foundLast = true
            default:
                continue
            }
        }
        return insight
    }

    static func codexAction(name: String, arguments: String?, input: String?, command: [String]?) -> AgentAction {
        let args = arguments.flatMap { try? JSONDecoder().decode([String: JSONValue].self, from: Data($0.utf8)) }
        switch name {
        case "apply_patch":
            let patch = input ?? args?["input"]?.string ?? ""
            return AgentAction(kind: .editing, detail: patchedFile(patch))
        case "shell", "container.exec", "local_shell":
            let parts = args?["command"]?.strings ?? command ?? []
            return AgentAction(kind: .running, detail: shellCommand(parts))
        case "exec_command":
            return AgentAction(kind: .running, detail: args?["cmd"]?.string)
        case "exec":
            // Code mode: a script that calls tools.exec_command({cmd: "…"}), apply_patch or web search.
            let script = input ?? ""
            if script.contains("apply_patch") { return AgentAction(kind: .editing, detail: patchedFile(script)) }
            if script.contains("web__run") || script.contains("web_search") { return AgentAction(kind: .browsing) }
            return AgentAction(kind: .running, detail: scriptCommand(script))
        case "update_plan": return AgentAction(kind: .planning)
        case "web__run", "web_search": return AgentAction(kind: .browsing)
        case "request_user_input": return AgentAction(kind: .asking)
        default: return AgentAction(kind: .tool, detail: name)
        }
    }

    /// `["bash", "-lc", "npm test"]` → "npm test".
    static func shellCommand(_ parts: [String]) -> String? {
        if parts.count >= 3, ["bash", "zsh", "sh"].contains((parts[0] as NSString).lastPathComponent), parts[1].hasPrefix("-") {
            return parts[2]
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// First `cmd: "…"` (or backtick string) in a code-mode script.
    static func scriptCommand(_ script: String) -> String? {
        guard let range = script.range(of: #"cmd\s*:\s*(["'`])((?:\\.|(?!\1).)*)\1"#, options: .regularExpression) else { return nil }
        let match = String(script[range])
        guard let open = match.firstIndex(where: { $0 == "\"" || $0 == "'" || $0 == "`" }) else { return nil }
        let body = match[match.index(after: open)..<match.index(before: match.endIndex)]
        return String(body).replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\n", with: " ")
    }

    static func patchedFile(_ patch: String) -> String? {
        for prefix in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
            if let range = patch.range(of: prefix) {
                let rest = patch[range.upperBound...]
                let path = rest.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                return (path as NSString).lastPathComponent
            }
        }
        return nil
    }

    // MARK: Needs you

    /// Whether an agent stuck on a tool call is most likely waiting for the person (a permission
    /// prompt or a question) rather than running the tool. Transcripts don't record permission
    /// prompts, so this combines the pending call with how quiet the process is.
    public static func needsPerson(
        _ insight: TranscriptInsight,
        secondsSinceWrite: TimeInterval,
        cpuPercent: Double,
        hasShellChild: Bool
    ) -> Bool {
        guard let tool = insight.pendingTool else { return false }
        if insight.asksPerson { return secondsSinceWrite >= 1 }
        let mode = insight.permissionMode ?? "default"
        if ["bypassPermissions", "never", "dontAsk"].contains(mode) { return false }
        if mode == "acceptEdits", editTools.contains(tool) { return false }
        if slowTools.contains(tool) || hasShellChild { return false }
        let wait: TimeInterval = quickTools.contains(tool) ? 10 : 30
        return secondsSinceWrite >= wait && cpuPercent < 1.5
    }

    // MARK: Decoding

    private struct ClaudeLine: Decodable {
        struct Message: Decodable {
            let content: Content?
            var blocks: [Block] {
                if case let .blocks(blocks) = content { return blocks }
                return []
            }
        }

        enum Content: Decodable {
            case text(String)
            case blocks([Block])

            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let text = try? container.decode(String.self) {
                    self = .text(text)
                } else {
                    self = .blocks((try? container.decode([Block].self)) ?? [])
                }
            }
        }

        struct Block: Decodable {
            let type: String?
            let id: String?
            let name: String?
            let input: [String: JSONValue]?
            let tool_use_id: String?
        }

        let type: String?
        let message: Message?
        let permissionMode: String?
    }

    private struct CodexLine: Decodable {
        struct Action: Decodable { let command: [String]? }
        struct Payload: Decodable {
            let type: String?
            let name: String?
            let call_id: String?
            let arguments: String?
            let input: String?
            let action: Action?
            let approval_policy: String?
        }

        let type: String?
        let payload: Payload?
    }
}

/// Just enough JSON to read tool inputs.
public enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case array([JSONValue])
    case object([String: JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode([JSONValue].self) { self = .array(value) }
        else if let value = try? container.decode([String: JSONValue].self) { self = .object(value) }
        else { self = .null }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public var string: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var strings: [String]? {
        guard case let .array(values) = self else { return nil }
        return values.compactMap(\.string)
    }

    public var number: Double? {
        if case let .number(value) = self { return value }
        return nil
    }

    public var bool: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    public var array: [JSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    public var object: [String: JSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    public subscript(key: String) -> JSONValue? {
        object?[key]
    }

    /// Parses arbitrary JSON bytes; nil if they aren't JSON.
    public static func parse(_ data: Data) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: data)
    }
}
