import Foundation

/// Turns the person's choice into the exact stdout each agent's hook expects.
/// `nil` means Isla can't answer this one for the agent: pass through and let its own prompt show.
public enum HookReplies {
    public static func reply(to envelope: HookEnvelope, request: ApprovalRequest, decision: ApprovalDecision) -> HookReply? {
        let output: JSONValue?
        switch (envelope.agent, HookPhase(event: envelope.event)) {
        case ("claude", .permission) where HookPolicy.agent(of: envelope) == "claude":
            output = claudePermission(request: request, decision: decision, suggestions: envelope.payload["permission_suggestions"])
        case ("codex", .permission):
            output = codexPermission(decision: decision)
        case ("opencode", .permission):
            output = openCodePermission(decision: decision)
        default:
            output = nil
        }
        guard let output, let data = try? JSONEncoder.sorted.encode(output) else { return nil }
        return HookReply(id: envelope.id, stdout: String(decoding: data, as: UTF8.self))
    }

    // MARK: Claude Code — PermissionRequest

    static func claudePermission(request: ApprovalRequest, decision: ApprovalDecision, suggestions: JSONValue? = nil) -> JSONValue {
        var body: [String: JSONValue]
        switch decision {
        case .allow where request.isPlan:
            // ExitPlanMode needs its input echoed back to go ahead.
            body = ["behavior": .string("allow"), "updatedInput": .object(request.input)]
        case .allowAlways where request.isPlan:
            // Approve the plan and let it edit without asking, for this session.
            body = [
                "behavior": .string("allow"), "updatedInput": .object(request.input),
                "updatedPermissions": .array([.object([
                    "type": .string("setMode"), "mode": .string("acceptEdits"), "destination": .string("session"),
                ])]),
            ]
        case .allow:
            body = ["behavior": .string("allow")]
        case .allowAlways:
            body = ["behavior": .string("allow")]
            // Without a safe rule, Isla still remembers it for this session (HookCenter.sessionAllows).
            if let rules = claudeRules(request, suggestions: suggestions) { body["updatedPermissions"] = .array(rules) }
        case let .deny(reason):
            let fallback = request.isPlan ? "The user wants to keep planning. Ask what to change." :
                request.isQuestion ? "The user skipped the question." : "The user denied this from Isla."
            body = [
                "behavior": .string("deny"),
                "message": .string(reason ?? fallback),
                "interrupt": .bool(false),
            ]
        case let .answer(answers):
            var input = request.input
            input["answers"] = .object(answers.mapValues { .string($0) })
            body = ["behavior": .string("allow"), "updatedInput": .object(input)]
        }
        return .object(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"),
            "decision": .object(body),
        ])])
    }

    // MARK: Codex — PermissionRequest (same envelope, but no permission updates: Codex rejects them)

    static func codexPermission(decision: ApprovalDecision) -> JSONValue? {
        let body: [String: JSONValue]
        switch decision {
        case .allow, .allowAlways:
            body = ["behavior": .string("allow")]
        case let .deny(reason):
            body = ["behavior": .string("deny"), "message": .string(reason ?? "The user denied this from Isla.")]
        case .answer:
            return nil
        }
        return .object(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"),
            "decision": .object(body),
        ])])
    }

    // MARK: OpenCode — Isla's plugin calls ctx.permission.reply with this

    static func openCodePermission(decision: ApprovalDecision) -> JSONValue? {
        switch decision {
        case .allow: .object(["decision": .string("once")])
        case .allowAlways: .object(["decision": .string("always")])
        case .deny: .object(["decision": .string("reject")])
        case .answer: nil
        }
    }

    /// "Don't ask again" for this session. Claude's own suggestions come first (they know how to
    /// scope compound commands), moved to the session so nothing is written to the person's settings.
    /// A Bash command with `*` would turn into a wildcard rule, so none is sent for it.
    static func claudeRules(_ request: ApprovalRequest, suggestions: JSONValue?) -> [JSONValue]? {
        if request.tool == "Bash", request.input["command"]?.string?.contains("*") ?? true { return nil }
        let suggested = (suggestions?.array ?? []).compactMap { item -> JSONValue? in
            guard var object = item.object, object["type"]?.string == "addRules",
                  object["behavior"]?.string == "allow", let rules = object["rules"]?.array,
                  rules.allSatisfy({ !($0.object?["ruleContent"]?.string?.contains("*") ?? false) }) else { return nil }
            object["destination"] = .string("session")
            return .object(object)
        }
        return suggested.isEmpty ? [claudeRule(request)] : suggested
    }

    /// The fallback rule: the whole tool, or this exact command for Bash.
    static func claudeRule(_ request: ApprovalRequest) -> JSONValue {
        var rule: [String: JSONValue] = ["toolName": .string(request.tool)]
        // MCP rules never match with content.
        if request.tool == "Bash", let command = request.input["command"]?.string {
            rule["ruleContent"] = .string(command)
        }
        return .object([
            "type": .string("addRules"),
            "rules": .array([.object(rule)]),
            "behavior": .string("allow"),
            "destination": .string("session"),
        ])
    }
}

extension JSONEncoder {
    static var sorted: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
