import Foundation

/// Reads the end of an agent's transcript to tell whether it is mid-turn.
/// This is far more reliable than CPU: a model thinking for a minute uses no CPU at all.
public enum TranscriptState {
    /// Claude Code (~/.claude/projects/<folder>/<session>.jsonl).
    /// Working while the last conversation entry is a prompt, a tool result or a tool call.
    public static func claude(tail: [Data]) -> AgentActivity? {
        for line in tail.reversed() {
            guard let entry = try? JSONDecoder().decode(ClaudeEntry.self, from: line) else { continue }
            switch entry.type {
            case "assistant":
                switch entry.message?.stop_reason {
                case "end_turn", "stop_sequence", "max_tokens", "refusal": return .idle
                default: return .working
                }
            case "user":
                let text = entry.message?.text ?? ""
                if text.contains("[Request interrupted") || text.contains("<local-command") || text.contains("<command-name>") {
                    return .idle
                }
                return .working
            default:
                continue
            }
        }
        return nil
    }

    /// Codex (~/.codex/sessions/**/rollout-*.jsonl): task_started … task_complete / turn_aborted.
    public static func codex(tail: [Data]) -> AgentActivity? {
        for line in tail.reversed() {
            guard let entry = try? JSONDecoder().decode(CodexEntry.self, from: line), entry.type == "event_msg" else { continue }
            switch entry.payload?.type {
            case "task_started": return .working
            case "task_complete", "turn_aborted": return .idle
            default: continue
            }
        }
        return nil
    }

    /// A human name for the session: its title if it has one, otherwise the last prompt.
    public static func claudeTitle(tail: [Data]) -> String? {
        struct Entry: Decodable {
            let type: String?
            let customTitle: String?
            let agentName: String?
            let lastPrompt: String?
        }
        var prompt: String?
        for line in tail.reversed() {
            guard let entry = try? JSONDecoder().decode(Entry.self, from: line) else { continue }
            switch entry.type {
            case "custom-title", "agent-name":
                if let title = clean(entry.customTitle ?? entry.agentName) { return title }
            case "last-prompt":
                if prompt == nil { prompt = clean(entry.lastPrompt) }
            default:
                continue
            }
        }
        return prompt
    }

    private static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        guard !line.isEmpty, !line.hasPrefix("<") else { return nil }
        return line.count > 60 ? String(line.prefix(59)) + "…" : line
    }

    /// `--resume=<id>`, `--resume <id>` or `--session-id <id>`.
    public static func sessionID(arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            for flag in ["--resume", "--session-id"] {
                if argument.hasPrefix(flag + "=") {
                    return valid(String(argument.dropFirst(flag.count + 1)))
                }
                if argument == flag, arguments.indices.contains(index + 1), let id = valid(arguments[index + 1]) {
                    return id
                }
            }
        }
        return nil
    }

    private static func valid(_ value: String) -> String? {
        UUID(uuidString: value) == nil ? nil : value.lowercased()
    }

    private struct ClaudeEntry: Decodable {
        struct Message: Decodable {
            let stop_reason: String?
            let content: Content?
            var text: String {
                switch content {
                case let .text(value): value
                case let .blocks(blocks): blocks.compactMap(\.text).joined(separator: " ")
                case nil: ""
                }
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

        struct Block: Decodable { let text: String? }

        let type: String?
        let message: Message?
    }

    private struct CodexEntry: Decodable {
        struct Payload: Decodable { let type: String? }
        let type: String?
        let payload: Payload?
    }
}
