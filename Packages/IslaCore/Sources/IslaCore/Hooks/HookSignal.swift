import Foundation

/// Where an agent is in its loop, whatever the agent calls the event.
public enum HookPhase: String, Sendable, CaseIterable {
    case sessionStart, prompt, toolStart, toolEnd, permission, notification
    case turnEnd, turnFailed, interrupted, subagentStart, subagentEnd, compact, sessionEnd, unknown

    /// Event names from Claude Code, Codex, Gemini CLI, Cursor and Isla's OpenCode plugin,
    /// compared lowercased with punctuation removed.
    static let aliases: [String: HookPhase] = [
        "sessionstart": .sessionStart,
        "userpromptsubmit": .prompt, "beforeagent": .prompt, "beforesubmitprompt": .prompt, "chatmessage": .prompt,
        "pretooluse": .toolStart, "beforetool": .toolStart, "beforeshellexecution": .toolStart,
        "beforemcpexecution": .toolStart, "beforereadfile": .toolStart, "toolexecutebefore": .toolStart,
        "posttooluse": .toolEnd, "posttoolusefailure": .toolEnd, "aftertool": .toolEnd,
        "aftershellexecution": .toolEnd, "aftermcpexecution": .toolEnd, "afterfileedit": .toolEnd,
        "toolexecuteafter": .toolEnd,
        "permissionrequest": .permission, "permissionasked": .permission, "permissionupdated": .permission,
        "notification": .notification,
        "stop": .turnEnd, "afteragent": .turnEnd, "sessionidle": .turnEnd,
        "stopfailure": .turnFailed, "sessionerror": .turnFailed,
        "subagentstart": .subagentStart, "subagentstop": .subagentEnd,
        "precompact": .compact, "precompress": .compact, "postcompact": .toolEnd,
        "interrupt": .interrupted, "permissiondenied": .toolEnd,
        // OpenCode (Isla's plugin forwards its bus events).
        "permissionreplied": .toolEnd, "formcreated": .notification, "formreplied": .toolEnd,
        "formcancelled": .toolEnd, "sessionstatus": .unknown,
        "sessionend": .sessionEnd,
    ]

    public init(event: String) {
        let key = event.lowercased().filter { $0.isLetter || $0.isNumber }
        self = Self.aliases[key] ?? .unknown
    }
}

/// What one hook call tells Isla about a session. `activity == nil` means "no change".
public struct HookSignal: Equatable, Sendable {
    public var phase: HookPhase
    public var sessionID: String?
    public var activity: AgentActivity?
    public var action: AgentAction?
    /// The person's prompt (prompt phase) or the agent's own message (notification, stop).
    public var text: String?
    /// The turn ended with an error (rate limit, auth, server error…).
    public var failed = false

    public init(phase: HookPhase, sessionID: String? = nil, activity: AgentActivity? = nil, action: AgentAction? = nil, text: String? = nil, failed: Bool = false) {
        self.phase = phase
        self.sessionID = sessionID
        self.activity = activity
        self.action = action
        self.text = text
        self.failed = failed
    }
}

public enum HookInterpreter {
    static let sessionKeys = ["session_id", "sessionId", "sessionID", "conversation_id", "thread_id"]

    public static func signal(event: String, payload: JSONValue) -> HookSignal {
        let phase = HookPhase(event: event)
        let sessionID = sessionKeys.lazy.compactMap { payload[$0]?.string }.first
        var signal = HookSignal(phase: phase, sessionID: sessionID)
        if event == "session.status" {
            // OpenCode: {status: "busy" | "idle" | "retry"} (or {status: {type: …}}).
            let status = payload["status"]?.string ?? payload["status"]?["type"]?.string
            signal.activity = status == "idle" ? .idle : (status == nil ? nil : .working)
            if status == "idle" { signal.phase = .turnEnd }
            return signal
        }
        if event == "form.created" {
            signal.activity = .needsYou
            signal.action = AgentAction(kind: .asking)
            return signal
        }
        switch phase {
        case .sessionStart, .sessionEnd, .unknown, .subagentEnd:
            break
        case .prompt:
            signal.activity = .working
            signal.action = AgentAction(kind: .thinking)
            signal.text = (payload["prompt"] ?? payload["user_prompt"])?.string.map(oneLine)
        case .toolStart:
            let tool = toolName(payload)
            signal.action = action(tool: tool, payload: payload)
            signal.activity = AgentInsight.questionTools.contains(tool ?? "") ? .needsYou : .working
        case .toolEnd:
            signal.activity = .working
            signal.action = AgentAction(kind: .thinking)
        case .permission:
            signal.activity = .needsYou
            signal.action = action(tool: toolName(payload), payload: payload)
        case .notification:
            signal.text = payload["message"]?.string.map(oneLine)
            signal.activity = notificationActivity(payload)
        case .turnEnd:
            signal.activity = .idle
            let status = payload["status"]?.string
            if status == "error" { signal.failed = true }
            if status == "aborted" { signal.phase = .interrupted }
            signal.text = (payload["last_assistant_message"] ?? payload["prompt_response"])?.string.map(oneLine)
        case .interrupted:
            signal.activity = .idle
        case .turnFailed:
            signal.activity = .idle
            signal.failed = true
            signal.text = (payload["error"]?.string ?? payload["error"]?["message"]?.string).map(oneLine)
        case .subagentStart, .compact:
            signal.activity = .working
            signal.action = AgentAction(kind: phase == .compact ? .thinking : .delegating, detail: payload["agent_type"]?.string)
        }
        return signal
    }

    static func toolName(_ payload: JSONValue) -> String? {
        if let name = (payload["tool_name"] ?? payload["toolName"] ?? payload["tool"])?.string { return name }
        if payload["command"]?.string != nil { return "Bash" }        // Cursor beforeShellExecution
        if payload["file_path"]?.string != nil { return "Edit" }      // Cursor afterFileEdit
        return nil
    }

    static func action(tool: String?, payload: JSONValue) -> AgentAction? {
        guard let tool else { return nil }
        var input = (payload["tool_input"] ?? payload["toolInput"] ?? payload["input"] ?? payload["args"])?.object ?? [:]
        if input.isEmpty, let command = payload["command"] { input["command"] = command }
        if input.isEmpty, let file = payload["file_path"] { input["file_path"] = file }
        return AgentInsight.claudeAction(name: claudeName(for: tool), input: input)
    }

    /// Gemini CLI and Codex tool names, in Claude Code's terms.
    static func claudeName(for tool: String) -> String {
        switch tool {
        case "run_shell_command", "shell", "Shell", "exec_command", "local_shell", "bash": "Bash"
        case "write_file", "replace", "apply_patch", "edit", "write": "Edit"
        case "read_file", "read_many_files", "read": "Read"
        case "glob", "search_file_content", "grep", "list_directory": "Grep"
        case "web_fetch": "WebFetch"
        case "google_web_search", "web_search": "WebSearch"
        case "request_user_input", "ask_user": "AskUserQuestion"
        case "Delete": "Edit"
        default: tool
        }
    }

    static func notificationActivity(_ payload: JSONValue) -> AgentActivity? {
        let type = (payload["notification_type"] ?? payload["type"])?.string?.lowercased() ?? ""
        switch type {
        case "permission_prompt", "elicitation_dialog", "toolpermission", "tool_permission": return .needsYou
        case "idle_prompt": return .idle
        case "": break
        default: return nil
        }
        let message = payload["message"]?.string?.lowercased() ?? ""
        if message.contains("permission") || message.contains("approval") { return .needsYou }
        if message.contains("waiting for your input") { return .idle }
        return nil
    }

    static func oneLine(_ text: String) -> String {
        let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return flat.count > 200 ? String(flat.prefix(199)) + "…" : flat
    }
}
