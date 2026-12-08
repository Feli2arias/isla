import CryptoKit
import Foundation

/// Rules about which hook calls Isla may hold and answer, learned from how agents actually behave.
public enum HookPolicy {
    /// Cursor runs Claude Code's hooks too; its payloads carry `cursor_version`.
    /// Grok Build's terminal UI reads both files and sets `GROK_HOOK_EVENT`.
    public static func agent(of envelope: HookEnvelope) -> String {
        if envelope.context.environment["GROK_HOOK_EVENT"] != nil { return "grok" }
        return envelope.payload["cursor_version"] != nil ? "cursor" : envelope.agent
    }

    /// Only these answers are understood by the agent. Anything else must pass through untouched:
    /// an answer an agent can't read (Cursor, Gemini) can block its tool.
    public static func canAnswer(agent: String, event: String) -> Bool {
        guard HookPhase(event: event) == .permission else { return false }
        return agent == "claude" || agent == "codex" || agent == "opencode"
    }

    /// Subagents share their parent's session id; `agent_id` tells them apart.
    public static func subagent(of payload: JSONValue) -> String? {
        payload["agent_id"]?.string
    }

    /// True when `later` shows a pending request was settled elsewhere (in the terminal).
    /// Conservative on purpose: never a reason to *allow*, only to stop showing the card.
    public static func settledElsewhere(pending: HookEnvelope, by later: HookEnvelope) -> Bool {
        guard agent(of: later) == agent(of: pending),
              sessionID(pending.payload) == sessionID(later.payload),
              subagent(of: later.payload) == subagent(of: pending.payload) else { return false }
        if later.event == "PermissionDenied" { return true }
        // OpenCode: the TUI answered this exact request.
        if later.event == "permission.replied" {
            return later.payload["requestID"] != nil && later.payload["requestID"] == pending.payload["id"]
        }
        switch HookPhase(event: later.event) {
        case .prompt, .turnEnd, .turnFailed, .sessionEnd:
            return true
        case .toolEnd:
            return sameCall(pending.payload, later.payload)
        default:
            return false
        }
    }

    static func sessionID(_ payload: JSONValue) -> String? {
        HookInterpreter.sessionKeys.lazy.compactMap { payload[$0]?.string }.first
    }

    static func sameCall(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        lhs["tool_name"] == rhs["tool_name"] && lhs["tool_input"] == rhs["tool_input"]
    }

    /// Key for "allow always in this session" when the agent can't store the rule itself:
    /// the tool, plus the exact command for shells and the folder for file edits (so one
    /// "always" on a repo file never covers `~/.ssh` or `/etc`).
    public static func alwaysKey(agent: String, session: String?, request: ApprovalRequest) -> String {
        var key = "\(agent)|\(session ?? "-")|\(request.tool)"
        switch request.preview {
        case let .command(command): key += "|\(command)"
        case let .edit(file, _, _): key += "|\((file as NSString).deletingLastPathComponent)"
        default: break
        }
        return key
    }

    /// Same stdin twice within a few seconds (Cursor importing Claude's hooks) is one event.
    public static func digest(_ envelope: HookEnvelope) -> String {
        let data = (try? JSONEncoder.sorted.encode(envelope.payload)) ?? Data()
        let hash = SHA256.hash(data: Data((envelope.event + "|").utf8) + data)
        return hash.map { String(format: "%02x", $0) }.joined()
    }
}
