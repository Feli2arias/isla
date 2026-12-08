import IslaCore
import SwiftUI

/// Takes over the open notch while an agent waits for a yes or no.
struct ApprovalCard: View {
    @Environment(AppState.self) private var state
    let approval: PendingApproval
    let position: Int
    let total: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            ApprovalPreview(approval: approval)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if !approval.request.isQuestion { actions }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
    }

    private var header: some View {
        HStack(spacing: 10) {
            AgentCritter(kind: approval.kind, mood: .needsYou, travel: 0, pixel: 1.4)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Palette.color(for: approval.kind).opacity(0.16)))
            VStack(alignment: .leading, spacing: 1) {
                Text(ApprovalText.title(approval)).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text("\(approval.project) · \(Formatters.elapsed(context.date.timeIntervalSince(approval.receivedAt)))")
                        .font(.system(size: 10)).foregroundStyle(Palette.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            if total > 1 {
                Text("\(position) / \(total)")
                    .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 7).frame(height: 18)
                    .background(Capsule().fill(.white.opacity(0.08)))
            }
            IconButton(symbol: "terminal.fill", help: String(localized: "Responder en la terminal")) {
                state.jumpToTerminal(of: approval)
            }
        }
    }

    /// What "always" covers: Bash remembers this exact command, edits this folder, other tools the whole tool.
    private var alwaysHelp: String {
        switch approval.request.preview {
        case .command: String(localized: "No vuelve a preguntar por este mismo comando hasta que cierres la sesión")
        case .edit: String(localized: "No vuelve a preguntar por cambios en esta carpeta hasta que cierres la sesión")
        default: String(localized: "No vuelve a preguntar por \(approval.request.tool) hasta que cierres la sesión")
        }
    }

    private var actions: some View {
        let plan = approval.request.isPlan
        let accent = Palette.color(for: approval.kind)
        return HStack(spacing: 8) {
            ApprovalButton(title: plan ? String(localized: "Seguir planeando") : String(localized: "Denegar"), shortcut: "esc", style: .secondary) {
                state.hooks.decide(approval, .deny(reason: nil))
            }
            .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            if approval.request.isClipped {
                // Never approve what the card couldn't show: review it where it's whole.
                Label(String(localized: "Es muy largo para mostrarlo entero"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .lineLimit(1)
                ApprovalButton(title: String(localized: "Revisar en la terminal"), shortcut: "↩", style: .primary(accent)) {
                    state.jumpToTerminal(of: approval)
                }
                .keyboardShortcut(.defaultAction)
            } else {
                if approval.kind == .claude || !plan {
                    ApprovalButton(title: plan ? String(localized: "Aprobar y aceptar ediciones") : String(localized: "Siempre en esta sesión"), shortcut: nil, style: .secondary) {
                        state.hooks.decide(approval, .allowAlways)
                    }
                    .help(plan ? String(localized: "Aprueba el plan y deja que edite archivos sin preguntar en esta sesión") : alwaysHelp)
                }
                ApprovalButton(title: plan ? String(localized: "Aprobar plan") : String(localized: "Permitir"), shortcut: "↩", style: .primary(accent)) {
                    state.hooks.decide(approval, .allow)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// What the agent wants to do, shown the way a person reads it.
private struct ApprovalPreview: View {
    let approval: PendingApproval
    private var request: ApprovalRequest { approval.request }

    var body: some View {
        switch request.preview {
        case let .command(command):
            VStack(alignment: .leading, spacing: 5) {
                if let description = request.input["description"]?.string {
                    Label(description, systemImage: "terminal")
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                CodeBox { Text(command).foregroundStyle(.white) }
            }
        case let .edit(file, old, new):
            VStack(alignment: .leading, spacing: 5) {
                // The whole path: a write to ~/.ssh must never look like one inside the repo.
                Label((file as NSString).abbreviatingWithTildeInPath, systemImage: old.isEmpty ? "doc.badge.plus" : "pencil")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .lineLimit(1).truncationMode(.head)
                CodeBox {
                    VStack(alignment: .leading, spacing: 0) {
                        if !old.isEmpty { diffLines(old, sign: "−", color: .red) }
                        diffLines(new, sign: "+", color: .green)
                    }
                }
            }
        case let .plan(plan):
            CodeBox { Text(plan).font(.system(size: 11)).foregroundStyle(.white.opacity(0.9)) }
        case let .questions(questions):
            QuestionPicker(approval: approval, questions: questions)
        case let .text(text):
            CodeBox { Text(text).foregroundStyle(.white) }
        case .none:
            Text(request.tool).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.secondary)
        }
    }

    private static let diffLineLimit = ApprovalRequest.previewLineLimit

    @ViewBuilder
    private func diffLines(_ text: String, sign: String, color: Color) -> some View {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        ForEach(Array(all.prefix(Self.diffLineLimit).enumerated()), id: \.offset) { _, line in
            let isSeparator = line == ApprovalRequest.editSeparator
            HStack(alignment: .top, spacing: 6) {
                Text(isSeparator ? " " : sign).foregroundStyle(color.opacity(0.9))
                Text(String(line)).foregroundStyle(.white.opacity(isSeparator ? 0.4 : 0.88))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(isSeparator ? 0 : 0.1))
        }
        if all.count > Self.diffLineLimit {
            Text("… \(all.count - Self.diffLineLimit) líneas más")
                .foregroundStyle(Palette.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// AskUserQuestion: one tap per question answers it.
private struct QuestionPicker: View {
    @Environment(AppState.self) private var state
    let approval: PendingApproval
    let questions: [ApprovalRequest.Question]
    @State private var chosen: [String: Set<String>] = [:]

    private var isComplete: Bool { questions.allSatisfy { !(chosen[$0.text] ?? []).isEmpty } }

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            list
            if questions.contains(where: \.multiSelect) {
                ApprovalButton(title: String(localized: "Responder"), shortcut: "↩", style: .primary(Palette.color(for: approval.kind))) { send() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isComplete)
                    .opacity(isComplete ? 1 : 0.4)
            }
        }
    }

    private var list: some View {
        FitOrScroll {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(questions, id: \.text) { question in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(question.text).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                        FlowRow(spacing: 6) {
                            ForEach(question.options, id: \.self) { option in
                                optionButton(option, in: question)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: chosen) { answerWhenComplete() }
    }

    private func optionButton(_ option: ApprovalRequest.Option, in question: ApprovalRequest.Question) -> some View {
        let isOn = chosen[question.text]?.contains(option.label) == true
        return Button {
            var picked = chosen[question.text] ?? []
            if question.multiSelect {
                if isOn { picked.remove(option.label) } else { picked.insert(option.label) }
            } else {
                picked = [option.label]
            }
            chosen[question.text] = picked
        } label: {
            HStack(spacing: 5) {
                Text(option.label).font(.system(size: 11, weight: .semibold))
                if let detail = option.detail {
                    Text(detail).font(.system(size: 10)).opacity(0.6).lineLimit(1)
                }
            }
            .foregroundStyle(isOn ? Color.black : Color.white)
            .padding(.horizontal, 11).frame(height: 26)
            .background(Capsule().fill(isOn ? Color.white : Color.white.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(option.detail ?? option.label)
    }

    /// Single-choice questions answer on the last tap; multi-select ones wait for "Responder".
    private func answerWhenComplete() {
        guard isComplete, !questions.contains(where: \.multiSelect) else { return }
        send()
    }

    private func send() {
        guard isComplete else { return }
        state.hooks.decide(approval, .answer(chosen.mapValues { $0.sorted().joined(separator: ", ") }))
    }
}

/// Hugs short content; scrolls only when it doesn't fit.
private struct FitOrScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }.scrollIndicators(.never)
        }
    }
}

private struct CodeBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        FitOrScroll {
            content
                .font(.system(size: 11))
                .fontDesign(.monospaced)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(9)
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.06)))
    }
}

private struct ApprovalButton: View {
    enum Style { case primary(Color), secondary }
    let title: String
    let shortcut: String?
    let style: Style
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12, weight: .semibold))
                if let shortcut {
                    Text(shortcut).font(.system(size: 9, weight: .bold)).opacity(0.55)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 12).frame(height: 28)
            .background(Capsule().fill(background))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private var foreground: Color {
        if case .primary = style { return .black }
        return .white
    }

    private var background: Color {
        switch style {
        case let .primary(color): color.opacity(hovering ? 1 : 0.9)
        case .secondary: .white.opacity(hovering ? 0.16 : 0.09)
        }
    }
}

/// Lays chips out left to right, wrapping.
private struct FlowRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

enum ApprovalText {
    /// "Claude Code quiere correr un comando"
    static func title(_ approval: PendingApproval) -> String {
        let name = approval.kind.displayName
        switch approval.request.preview {
        case .command: return String(localized: "\(name) quiere correr un comando")
        case let .edit(_, old, _): return old.isEmpty ? String(localized: "\(name) quiere crear un archivo") : String(localized: "\(name) quiere editar un archivo")
        case .questions: return String(localized: "\(name) te hace una pregunta")
        case .plan: return String(localized: "\(name) tiene un plan listo")
        case .text, .none: return String(localized: "\(name) quiere usar \(approval.request.tool)")
        }
    }

    /// One line for the closed notch: the command, file or question.
    static func summary(_ approval: PendingApproval) -> String {
        switch approval.request.preview {
        case let .command(command): return command.split(separator: "\n").first.map(String.init) ?? command
        case let .edit(file, _, _): return (file as NSString).lastPathComponent
        case let .questions(questions): return questions.first?.text ?? ""
        case .plan: return String(localized: "Revisá el plan")
        case let .text(text): return text
        case .none: return approval.request.tool
        }
    }
}
