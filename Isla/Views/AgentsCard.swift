import IslaCore
import SwiftUI

struct AgentsCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let sessions = state.agents.sessions
        Card(title: String(localized: "Agentes"), accessory: badge) {
            if sessions.isEmpty {
                EmptyStateView(symbol: "moon.zzz.fill", text: String(localized: "Ningún agente corriendo"))
            } else {
                VStack(spacing: 1) {
                    ForEach(sessions.prefix(4)) { session in
                        AgentRow(session: session) { state.jump(to: session) }
                    }
                    if sessions.count > 4 {
                        Text("y \(sessions.count - 4) más").font(.system(size: 10)).foregroundStyle(Palette.tertiary)
                    }
                }
            }
        }
    }

    private var badge: AnyView? {
        let waiting = state.agents.needsYouCount
        let working = state.agents.workingCount
        if waiting > 0 {
            return AnyView(Text(waiting == 1 ? String(localized: "1 te necesita") : String(localized: "\(waiting) te necesitan"))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.yellow))
        }
        guard working > 0 else { return nil }
        return AnyView(Text(working == 1 ? String(localized: "1 trabajando") : String(localized: "\(working) trabajando"))
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Color.green))
    }
}

private struct AgentRow: View {
    let session: AgentSession
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 9) {
                AgentCritter(kind: session.kind, mood: mood, travel: 0, pixel: 1.4)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Palette.color(for: session.kind).opacity(0.16)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title ?? session.project).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(subtitle(now: context.date))
                            .font(.system(size: 10, weight: session.activity == .idle ? .regular : .medium))
                            .foregroundStyle(color)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.white.opacity(hovering ? 0.07 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(String(localized: "Ir a la ventana de este agente"))
    }

    private var mood: CritterMood {
        switch session.activity {
        case .working: .working
        case .needsYou: .needsYou
        case .idle: .sleeping
        }
    }

    private var color: Color {
        switch session.activity {
        case .working: .green
        case .needsYou: .yellow
        case .idle: Palette.tertiary
        }
    }

    private func subtitle(now: Date) -> String {
        let age = Formatters.elapsed(now.timeIntervalSince(session.startedAt))
        let place = session.title == nil ? "" : "\(session.project) · "
        switch session.activity {
        case .needsYou:
            let what = session.action?.kind == .asking ? String(localized: "tiene una pregunta") : String(localized: "necesita tu permiso")
            return place + what
        case .working:
            if let action = session.action { return place + AgentActionText.describe(action) }
            return place + String(localized: "trabajando · \(age)")
        case .idle:
            return place + String(localized: "en espera · \(age)")
        }
    }
}

/// "Editando AppState.swift", "Corriendo npm test"…
enum AgentActionText {
    static func describe(_ action: AgentAction) -> String {
        let detail = action.detail ?? ""
        let hasDetail = !detail.isEmpty
        switch action.kind {
        case .editing: return hasDetail ? String(localized: "Editando \(detail)") : String(localized: "Editando archivos")
        case .reading: return hasDetail ? String(localized: "Leyendo \(detail)") : String(localized: "Leyendo archivos")
        case .running: return hasDetail ? String(localized: "Corriendo \(detail)") : String(localized: "Corriendo un comando")
        case .searching: return hasDetail ? String(localized: "Buscando \(detail)") : String(localized: "Buscando en el código")
        case .browsing: return hasDetail ? String(localized: "En la web: \(detail)") : String(localized: "Buscando en la web")
        case .delegating: return hasDetail ? String(localized: "Subagente: \(detail)") : String(localized: "Lanzó un subagente")
        case .planning: return String(localized: "Planificando")
        case .asking: return String(localized: "Te hace una pregunta")
        case .thinking: return String(localized: "Pensando…")
        case .tool: return hasDetail ? String(localized: "Usando \(detail)") : String(localized: "Usando una herramienta")
        }
    }
}
