import SwiftUI

@main
struct IslaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Isla", systemImage: "capsule.fill") {
            MenuPanel()
                .environment(delegate.state)
        }
        .menuBarExtraStyle(.window)
    }
}

/// The menu bar panel: quick switches as glass tiles, theme dots, and the usual actions.
private struct MenuPanel: View {
    @Environment(AppState.self) private var state
    @Namespace private var glass

    var body: some View {
        @Bindable var settings = state.settings
        VStack(alignment: .leading, spacing: 14) {
            Text("Isla").font(.system(size: 15, weight: .bold, design: .rounded))

            GlassEffectContainer(spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    tile("Despierta", symbol: "cup.and.saucer.fill", isOn: state.keepAwake.isOn) { state.keepAwake.isOn.toggle() }
                    tile("Tapa cerrada", symbol: "laptopcomputer", isOn: state.lidMode.isOn) { state.lidMode.toggle() }
                    tile("Fondo animado", symbol: "sparkles.tv", isOn: settings.wallpaperEnabled) { settings.wallpaperEnabled.toggle() }
                    tile("Bordes", symbol: "square.dashed", isOn: settings.bordersEnabled) { settings.bordersEnabled.toggle() }
                    tile("Auto-bloqueo", symbol: "iphone.radiowaves.left.and.right", isOn: state.proximity.isEnabled) { state.proximity.isEnabled.toggle() }
                    tile("Bloquear", symbol: "lock.fill", isOn: false) { state.lockNow() }
                }
            }

            HStack(spacing: 8) {
                ForEach(ThemeID.allCases) { theme in
                    Button { settings.theme = theme } label: {
                        Circle()
                            .fill(theme == .music
                                  ? AnyShapeStyle(AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple, .pink], center: .center))
                                  : AnyShapeStyle(LinearGradient(colors: [theme.palette[2], theme.palette[3]], startPoint: .topLeading, endPoint: .bottomTrailing)))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(.white.opacity(settings.theme == theme ? 0.95 : 0.2), lineWidth: settings.theme == theme ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .help(theme.title)
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 2) {
                row("Ajustes…", symbol: "gearshape") { state.showSettings() }
                row("Actualizar uso de Claude y Codex", symbol: "arrow.clockwise") { state.usage.refresh() }
                row("Salir de Isla", symbol: "power") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 300)
        .fontDesign(.rounded)
    }

    private func tile(_ title: LocalizedStringKey, symbol: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn ? state.themeColors.accent : .secondary)
                Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .glassEffect(isOn ? .regular.tint(state.themeColors.accent.opacity(0.25)).interactive() : .regular.interactive(), in: .rect(cornerRadius: 16))
    }

    private func row(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 5)
                .padding(.horizontal, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
