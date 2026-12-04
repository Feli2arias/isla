import AppKit
import SwiftUI

/// First launch: what Isla does, what it touches, and the main switches. Shown once.
@MainActor
final class WelcomeWindowController {
    static let doneKey = "welcomeShown"
    private let state: AppState
    private var window: NSWindow?
    private var closeObserver: NSObjectProtocol?

    init(state: AppState) {
        self.state = state
    }

    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: doneKey) }

    func show() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 680),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = String(localized: "Bienvenida a Isla")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        let glass = NSGlassEffectView()
        glass.cornerRadius = 0
        let host = NSHostingView(rootView: WelcomeView { [weak self] in self?.finish() }.environment(state))
        host.sizingOptions = []
        glass.contentView = host
        window.contentView = glass
        window.center()
        // Closing with the red button counts as seen too.
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
            UserDefaults.standard.set(true, forKey: WelcomeWindowController.doneKey)
        }
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        UserDefaults.standard.set(true, forKey: Self.doneKey)
        // A different language only shows after a fresh launch.
        if state.settings.needsRestart {
            Relaunch.now()
            return
        }
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        window?.orderOut(nil)
        window?.contentView = nil
        window?.close()
        window = nil
        state.open()
    }
}

struct WelcomeView: View {
    let onDone: () -> Void
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 18) {
                    AgentCritter(family: .chispa, mood: .celebrating, travel: 0, pixel: 4)
                    AgentCritter(family: .bit, mood: .working, travel: 0, pixel: 4)
                    AgentCritter(family: .mochi, mood: .working, travel: 0, pixel: 4)
                }
                .frame(height: 48)
                Text("Isla").font(.system(size: 34, weight: .bold))
                Text("Tu notch, para quien trabaja con agentes.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 44)
            .padding(.bottom, 22)

            VStack(alignment: .leading, spacing: 14) {
                feature("sparkles", .orange, "Tus agentes, a la vista",
                        "Claude Code, Codex, Gemini, OpenCode y más: si trabajan, qué hacen y cuándo te necesitan. Tocá uno para ir a su ventana.")
                feature("music.note", .pink, "Música con letra",
                        "La canción que suena, con controles y letra sincronizada.")
                feature("paintpalette.fill", .purple, "Tu Mac más linda",
                        "Fondo animado con los colores del tema, también en la pantalla bloqueada.")
                feature("lock.shield.fill", .green, "Todo queda en tu Mac",
                        "Isla lee los archivos locales de tus agentes. Solo sale a internet para las letras, tu uso del plan y los avisos al celular si los activás.")
            }
            .padding(.horizontal, 40)

            Form {
                LanguagePicker(language: $settings.language)
                Toggle("Mostrar agentes en el notch cerrado", isOn: $settings.showAgentsWhenClosed)
                Toggle("Fondo de pantalla animado", isOn: $settings.wallpaperEnabled)
                Toggle("Música en la pantalla bloqueada", isOn: $settings.lockScreenEnabled)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(height: 190)
            .padding(.horizontal, 24)

            Spacer(minLength: 0)
            Button(action: onDone) {
                Text("Empezar").font(.system(size: 15, weight: .semibold)).frame(maxWidth: 220).padding(.vertical, 4)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            Text("Pasá el mouse por el notch para abrirla. Los ajustes están en el engranaje.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 10)
                .padding(.bottom, 24)
        }
        .frame(width: 560, height: 680)
    }

    private func feature(_ symbol: String, _ tint: Color, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
