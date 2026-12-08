import Foundation

/// A blocking hook call, read into what the notch needs to show.
public struct ApprovalRequest: Equatable, Sendable {
    public struct Option: Equatable, Sendable, Hashable {
        public var label: String
        public var detail: String?
    }

    public struct Question: Equatable, Sendable {
        public var header: String?
        public var text: String
        public var options: [Option]
        public var multiSelect: Bool
    }

    public enum Preview: Equatable, Sendable {
        case command(String)
        /// `old` empty for a new file.
        case edit(file: String, old: String, new: String)
        case questions([Question])
        case plan(String)
        case text(String)
        case none
    }

    public var tool: String
    public var preview: Preview
    /// The tool input, untouched (echoed back as `updatedInput` when answering questions).
    public var input: [String: JSONValue]
    /// Part of what the agent wants to run or write didn't fit in the preview. The notch then
    /// never offers a one-click Allow: the person reviews it in the terminal instead.
    public var isClipped: Bool

    public var questions: [Question] { if case let .questions(list) = preview { list } else { [] } }
    public var isQuestion: Bool { if case .questions = preview { true } else { false } }
    public var isPlan: Bool { if case .plan = preview { true } else { false } }

    public init(tool: String, preview: Preview, input: [String: JSONValue], isClipped: Bool = false) {
        self.tool = tool
        self.preview = preview
        self.input = input
        self.isClipped = isClipped
    }

    public init(payload: JSONValue) {
        let tool = HookInterpreter.toolName(payload) ?? payload["permission"]?.string ?? payload["action"]?.string ?? "tool"
        var input = (payload["tool_input"] ?? payload["toolInput"] ?? payload["input"] ?? payload["args"])?.object ?? [:]
        if input.isEmpty, let command = payload["command"] ?? payload["metadata"]?["command"] { input["command"] = command }
        if input.isEmpty, let resources = payload["patterns"]?.strings ?? payload["resources"]?.strings, !resources.isEmpty {
            input["description"] = .string(resources.joined(separator: "\n"))
        }
        let name = HookInterpreter.claudeName(for: tool)
        self.init(tool: tool, preview: Self.preview(tool: name, input: input), input: input,
                  isClipped: Self.exceedsPreview(tool: name, input: input))
    }

    static let previewLimit = 4_000
    /// Lines of each side of a diff the card shows.
    public static let previewLineLimit = 60
    /// Line between the changes of a multi-edit preview.
    public static let editSeparator = "⋯"

    /// True when the preview can't show everything the tool call carries: text over
    /// `previewLimit` characters, or a diff side over `previewLineLimit` lines.
    static func exceedsPreview(tool: String, input: [String: JSONValue]) -> Bool {
        let isDiff = ["Edit", "MultiEdit", "Write"].contains(tool)
        let tooBig = { (text: String) in
            text.count > previewLimit
                || (isDiff && text.split(separator: "\n", omittingEmptySubsequences: false).count > previewLineLimit)
        }
        // A multi-edit is previewed as each side joined with a separator line.
        if let edits = input["edits"]?.array, !edits.isEmpty {
            let side = { (key: String) in edits.map { $0[key]?.string ?? "" }.joined(separator: "\n" + editSeparator + "\n") }
            return tooBig(side("old_string")) || tooBig(side("new_string"))
        }
        let keys: [String] = switch tool {
        case "Bash": ["command"]
        case "Edit", "MultiEdit": ["old_string", "new_string"]
        case "Write": ["content"]
        case "ExitPlanMode": ["plan"]
        default: ["description", "command", "url", "query", "prompt"]
        }
        return keys.compactMap { input[$0]?.string }.contains(where: tooBig)
    }

    static func preview(tool: String, input: [String: JSONValue]) -> Preview {
        let string = { (key: String) in input[key]?.string }
        switch tool {
        case "Bash":
            return string("command").map { .command(clip($0)) } ?? .none
        case "Edit", "MultiEdit":
            // Every change, not just the first: hidden edits are still approved.
            if let edits = input["edits"]?.array, !edits.isEmpty {
                let side = { (key: String) in edits.map { $0[key]?.string ?? "" }.joined(separator: "\n" + editSeparator + "\n") }
                return .edit(file: string("file_path") ?? "", old: clip(side("old_string")), new: clip(side("new_string")))
            }
            return .edit(file: string("file_path") ?? "", old: clip(string("old_string") ?? ""), new: clip(string("new_string") ?? ""))
        case "Write":
            return .edit(file: string("file_path") ?? "", old: "", new: clip(string("content") ?? ""))
        case "AskUserQuestion":
            let questions = (input["questions"]?.array ?? []).compactMap(question)
            return questions.isEmpty ? .none : .questions(questions)
        case "ExitPlanMode":
            return .plan(clip(string("plan") ?? ""))
        case "WebFetch":
            return string("url").map { .text($0) } ?? .none
        default:
            if let description = string("description") ?? string("command") ?? string("url") ?? string("query") ?? string("prompt") {
                return .text(clip(description))
            }
            return .none
        }
    }

    static func question(_ value: JSONValue) -> Question? {
        guard let text = value["question"]?.string else { return nil }
        let options = (value["options"]?.array ?? []).compactMap { option -> Option? in
            if let label = option.string { return Option(label: label) }
            guard let label = option["label"]?.string else { return nil }
            return Option(label: label, detail: option["description"]?.string)
        }
        return Question(header: value["header"]?.string, text: text, options: options, multiSelect: value["multiSelect"]?.bool ?? false)
    }

    static func clip(_ text: String) -> String {
        text.count > previewLimit ? String(text.prefix(previewLimit)) + "\n…" : text
    }
}

/// What the person chose in the notch.
public enum ApprovalDecision: Equatable, Sendable {
    case allow
    /// Allow, and don't ask again for this kind of call.
    case allowAlways
    case deny(reason: String?)
    /// Question text → chosen label(s), comma-separated for multi-select.
    case answer([String: String])
}
