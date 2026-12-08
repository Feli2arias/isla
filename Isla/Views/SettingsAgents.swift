import AppKit
import IslaCore
import SwiftUI

/// Everything about coding agents: what the notch tells you and keeping the Mac awake.
struct AgentsSection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        Section {
            Toggle("Avisar cuando un agente termina", isOn: $settings.notifyAgentFinished)
            Toggle("Avisar cuando un agente te necesita", isOn: $settings.notifyNeedsYou)
            Toggle("Con sonido", isOn: $settings.soundOnAgentFinished)
                .disabled(!settings.notifyAgentFinished && !settings.notifyNeedsYou)
            Toggle("Avisar cerca del límite de uso", isOn: $settings.notifyUsageLimits)
            Toggle("Mantener la Mac despierta mientras trabajan", isOn: $settings.keepAwakeForAgents)
            Toggle("Ir a la pestaña exacta en iTerm, Terminal y Ghostty", isOn: $settings.exactTabJump)
        } header: {
            Text("Agentes")
        } footer: {
            Text("\"Te necesita\" es cuando un agente frena para pedir permiso o hacerte una pregunta. Tocá el aviso o la sesión para ir a su pestaña. En tmux, WezTerm y kitty eso funciona siempre; en iTerm, Terminal y Ghostty macOS te pide permiso una vez para que Isla los controle.")
        }
    }
}

/// Phone notifications through ntfy: free, no account, works with the lid closed.
struct PhoneSection: View {
    @Environment(AppState.self) private var state
    @State private var sent = false

    var body: some View {
        @Bindable var settings = state.settings
        Section {
            Toggle("Avisarme al celular", isOn: $settings.phonePush)
            if settings.phonePush {
                HStack(alignment: .top, spacing: 14) {
                    if let qr = PhonePush.qrCode(for: settings.phoneTopic) {
                        Image(nsImage: qr)
                            .interpolation(.none)
                            .resizable()
                            .frame(width: 110, height: 110)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.white))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("1. Instalá la app gratis **ntfy** en tu celular.")
                        Text("2. Escaneá el código o suscribite a este tema:")
                        HStack(spacing: 6) {
                            Text(settings.phoneTopic).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                            Button {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(settings.phoneTopic, forType: .string)
                            } label: { Image(systemName: "doc.on.doc") }
                                .buttonStyle(.borderless)
                                .help(String(localized: "Copiar"))
                        }
                        Button(sent ? String(localized: "Enviado ✓") : String(localized: "Enviar una prueba")) {
                            PhonePush.send(topic: settings.phoneTopic, title: String(localized: "Isla funciona"), message: String(localized: "Así te van a llegar los avisos de tus agentes."), tags: ["sparkles"])
                            sent = true
                        }
                    }
                    .font(.callout)
                }
                .padding(.vertical, 4)
                Toggle("Solo cuando no estoy en la Mac", isOn: $settings.phoneOnlyWhenAway)
                Toggle("Incluir el nombre del proyecto", isOn: $settings.phoneIncludeProject)
                Button("Crear un tema nuevo") {
                    settings.phoneTopic = PhonePush.newTopic()
                    sent = false
                }
            }
        } header: {
            Text("Celular")
        } footer: {
            Text("Los avisos pasan por ntfy.sh. Cualquiera que sepa el nombre del tema podría leerlos, por eso es largo y al azar, y por defecto no incluye el nombre del proyecto.")
        }
    }
}

/// One click per agent: Isla's hooks make the notch exact and let you approve from it.
struct AgentHooksSection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        let hooks = state.agentHooks
        Section {
            ForEach(HookTarget.allCases, id: \.self) { target in
                row(target, status: hooks.status[target] ?? .agentMissing)
            }
            Toggle("Aprobar permisos y responder preguntas desde el notch", isOn: $settings.approveFromNotch)
            if let error = hooks.lastError {
                Text(error).font(.callout).foregroundStyle(.red)
            }
        } header: {
            Text("Conectar agentes")
        } footer: {
            Text("Isla agrega una línea a la configuración de cada agente para que te avise al instante y puedas aprobar sin ir a la terminal. Guarda una copia de seguridad antes y no toca tus otros hooks. Si Isla está cerrada, los agentes funcionan igual que siempre. En Codex, abrí /hooks una vez y aprobá los de Isla.")
        }
        .onAppear { hooks.refresh() }
    }

    private func row(_ target: HookTarget, status: HookTarget.Status) -> some View {
        HStack(spacing: 10) {
            AgentGlyph(kind: target.kind)
            VStack(alignment: .leading, spacing: 1) {
                Text(target.kind.displayName)
                Text(detail(target, status)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            switch status {
            case .agentMissing:
                Text("No instalado").font(.caption).foregroundStyle(.tertiary)
            case .notInstalled:
                Button("Conectar") { state.agentHooks.install(target) }
            case .outdated:
                Button("Actualizar") { state.agentHooks.install(target) }
            case .installed:
                Button("Desconectar") { state.agentHooks.uninstall(target) }
            }
        }
    }

    private func detail(_ target: HookTarget, _ status: HookTarget.Status) -> String {
        switch status {
        case .agentMissing: return String(localized: "No lo encontré en esta Mac")
        case .notInstalled: return target.answersApprovals ? String(localized: "Avisos exactos y aprobar desde el notch") : String(localized: "Avisos exactos")
        case .outdated: return String(localized: "Conectado, con una versión vieja")
        case .installed: return target.answersApprovals ? String(localized: "Conectado · aprobás desde el notch") : String(localized: "Conectado")
        }
    }
}
