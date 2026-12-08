import Foundation
import IslaCore
import SwiftUI

extension SnapshotRenderer {
    /// The approval card in its main shapes: closed strip, command, edit, question.
    static func writeApprovals(state: AppState, to directory: URL) {
        let en = isEnglish
        let samples: [(String, String, String)] = [
            ("13-aprobacion-cerrada", "Bash", #"{"command":"npm run deploy -- --prod","description":"Deploy to production"}"#),
            ("13b-aprobacion-comando", "Bash", #"{"command":"npm run deploy -- --prod","description":"Deploy to production"}"#),
            ("13c-aprobacion-edicion", "Edit", #"{"file_path":"/Users/me/landing/src/Contact.tsx","old_string":"  const [sent, setSent] = useState(false)\n  return <Form onSubmit={send} />","new_string":"  const [sent, setSent] = useState(false)\n  const [error, setError] = useState<string | null>(null)\n  return <Form onSubmit={send} onError={setError} />"}"#),
            ("13d-aprobacion-pregunta", "AskUserQuestion", en
                ? #"{"questions":[{"question":"Which database should the contact form use?","header":"Database","multiSelect":false,"options":[{"label":"Supabase","description":"Hosted Postgres"},{"label":"SQLite","description":"Local file"},{"label":"Just email it"}]}]}"#
                : #"{"questions":[{"question":"¿Qué base de datos usa el formulario de contacto?","header":"Base","multiSelect":false,"options":[{"label":"Supabase","description":"Postgres en la nube"},{"label":"SQLite","description":"Archivo local"},{"label":"Solo mandar un mail"}]}]}"#),
        ]
        state.settings.style = .black
        state.notch.musicFocus = false
        state.notch.tab = .home
        for (index, (name, tool, input)) in samples.enumerated() {
            let approval = sampleApproval(tool: tool, input: input)
            state.hooks.replaceApprovalsForSnapshot(index == 1 ? [approval, approval] : [approval])
            state.notch.showsApproval = true
            state.notch.toast = nil
            state.notch.isOpen = index > 0
            write(SnapshotCanvas().environment(state), to: directory.appending(path: "\(name).png"))
        }
        state.hooks.replaceApprovalsForSnapshot([])
        state.notch.showsApproval = false
    }

    /// The sample approvals, by name, for the launch video.
    static var launchApprovals: [(name: String, approval: PendingApproval)] {
        [
            ("approve-command", sampleApproval(tool: "Bash", input: #"{"command":"npm run deploy -- --prod","description":"Deploy to production"}"#)),
            ("approve-edit", sampleApproval(tool: "Edit", input: #"{"file_path":"/Users/me/landing/src/Contact.tsx","old_string":"  const [sent, setSent] = useState(false)\n  return <Form onSubmit={send} />","new_string":"  const [sent, setSent] = useState(false)\n  const [error, setError] = useState<string | null>(null)\n  return <Form onSubmit={send} onError={setError} />"}"#)),
            ("approve-question", sampleApproval(tool: "AskUserQuestion", input: #"{"questions":[{"question":"Which database should the contact form use?","header":"Database","multiSelect":false,"options":[{"label":"Supabase","description":"Hosted Postgres"},{"label":"SQLite","description":"Local file"},{"label":"Just email it"}]}]}"#)),
        ]
    }

    /// A Claude permission request that looks live, with a responder nobody will answer.
    static func sampleApproval(tool: String, input: String) -> PendingApproval {
        let payload = JSONValue.parse(Data(#"{"session_id":"s","tool_name":"\#(tool)","tool_input":\#(input)}"#.utf8)) ?? .null
        let envelope = HookEnvelope(agent: "claude", event: "PermissionRequest", blocking: true, payload: payload,
                                    context: HookContext(parentPID: 4, ancestors: [4], cwd: "/Users/me/landing", environment: [:]))
        var fds: [Int32] = [0, 0]
        socketpair(AF_UNIX, SOCK_STREAM, 0, &fds)
        close(fds[1])
        let responder = HookResponder(socket: UnixSocket(fd: fds[0]), id: envelope.id, queue: .main) { _ in }
        return PendingApproval(
            id: envelope.id, envelope: envelope,
            signal: HookInterpreter.signal(event: envelope.event, payload: payload),
            request: ApprovalRequest(payload: payload), responder: responder,
            receivedAt: Date().addingTimeInterval(-12)
        )
    }
}
