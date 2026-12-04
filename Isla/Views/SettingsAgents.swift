import AppKit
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
        } header: {
            Text("Agentes")
        } footer: {
            Text("\"Te necesita\" es cuando Claude Code o Codex frenan para pedir permiso o hacerte una pregunta. Tocá el aviso o la sesión para ir a su ventana.")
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
