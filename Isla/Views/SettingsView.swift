import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var state
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchError: String?

    var body: some View {
        @Bindable var settings = state.settings
        Form {
            AgentsSection()
            AgentHooksSection()
            PhoneSection()
            StyleSection()
            MacLookSection()
            SecuritySection()
            Section("Notch cerrado") {
                Toggle("Abrir al pasar el mouse", isOn: $settings.openOnHover)
                Toggle("Mostrar la música que suena", isOn: $settings.showMusicWhenClosed)
                Toggle("Mostrar agentes trabajando", isOn: $settings.showAgentsWhenClosed)
                Toggle("Vibración del trackpad al abrir", isOn: $settings.haptics)
            }
            Section("Avisos") {
                Toggle("Al enchufar el cargador", isOn: $settings.notifyCharging)
                Toggle("Al conectar auriculares", isOn: $settings.notifyHeadphones)
            }
            Section {
                Toggle("Letras sincronizadas", isOn: $settings.lyricsEnabled)
            } header: {
                Text("Música")
            } footer: {
                Text("Las letras vienen de lrclib.net: se envía solo el nombre del tema, el artista y el álbum.")
            }
            Section {
                Toggle("Abrir Isla al iniciar la Mac", isOn: Binding(get: { launchAtLogin }, set: setLaunch))
                if let launchError { Text(launchError).font(.caption).foregroundStyle(.red) }
                LanguagePicker(language: $settings.language)
                if settings.needsRestart {
                    Button("Reiniciar Isla") { Relaunch.now() }
                }
            } header: {
                Text("General")
            } footer: {
                Text("El uso de Claude se lee con la sesión de Claude Code de esta Mac; el de Codex, preguntándole a Codex. Nada sale de tu Mac salvo esas consultas.")
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(width: 520, height: 720)
    }

    private func setLaunch(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            launchAtLogin = enabled
            launchError = nil
        } catch {
            launchError = String(localized: "No se pudo cambiar: \(error.localizedDescription)")
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }
}

/// Language choice, shared with the welcome window. Takes effect on next launch.
struct LanguagePicker: View {
    @Binding var language: AppLanguage

    var body: some View {
        Picker("Idioma", selection: $language) {
            ForEach(AppLanguage.allCases) { Text($0.title).tag($0) }
        }
    }
}

/// Theme and glass: everything here changes live, so you can watch the notch while choosing.
private struct StyleSection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        Section {
            ThemePicker(selection: $settings.theme)
            Picker("Notch abierto", selection: $settings.style) {
                ForEach(NotchStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if settings.style == .glass {
                Toggle("Vidrio transparente", isOn: $settings.glassClear)
                Toggle("Teñir el vidrio con el tema", isOn: $settings.glassTinted)
                Stepper(value: $settings.glassVariant, in: 0...19) {
                    LabeledContent("Textura del vidrio", value: String(localized: "\(settings.glassVariant + 1) de 20"))
                }
            }
            Button("Ver el notch abierto") { state.open() }
        } header: {
            Text("Estilo")
        } footer: {
            Text("El tema pinta el notch, el fondo animado, la pantalla bloqueada y los bordes. «Música» cambia de color con cada canción.")
        }
    }
}

private struct ThemePicker: View {
    @Binding var selection: ThemeID

    var body: some View {
        HStack(spacing: 10) {
            ForEach(ThemeID.allCases) { theme in
                Button { selection = theme } label: {
                    VStack(spacing: 5) {
                        swatch(theme)
                            .frame(width: 46, height: 46)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(.white.opacity(selection == theme ? 0.95 : 0.15), lineWidth: selection == theme ? 2.5 : 1))
                            .shadow(color: theme.palette[3].opacity(selection == theme ? 0.6 : 0), radius: 8)
                        Text(theme.title).font(.system(size: 11, weight: selection == theme ? .semibold : .regular))
                    }
                }
                .buttonStyle(.plain)
                .help(theme.detail)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func swatch(_ theme: ThemeID) -> some View {
        if theme == .music {
            AngularGradient(colors: [.pink, .orange, .yellow, .green, .cyan, .purple, .pink], center: .center)
                .overlay(Image(systemName: "music.note").font(.system(size: 16, weight: .bold)).foregroundStyle(.white))
        } else {
            MeshWallpaper(colors: ThemeColors.resolve(theme, artworkAccent: nil), phase: 0.3)
        }
    }
}

/// Wallpaper and window borders.
private struct MacLookSection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        Section {
            Toggle("Fondo de pantalla animado", isOn: $settings.wallpaperEnabled)
            Toggle("Que se mueva", isOn: $settings.wallpaperMotion).disabled(!settings.wallpaperEnabled)
            Toggle("Borde de color en la ventana activa", isOn: $settings.bordersEnabled)
            bordersStatus
        } header: {
            Text("Tu Mac")
        } footer: {
            Text("El fondo se pausa solo cuando no se ve. La pantalla bloqueada usa una foto del fondo con los mismos colores. Al apagarlo vuelve tu fondo de antes.")
        }
    }

    @ViewBuilder
    private var bordersStatus: some View {
        switch state.borders.status {
        case .installing:
            HStack { ProgressView().controlSize(.small); Text("Instalando los bordes…").foregroundStyle(.secondary) }
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red)
        case .off, .on:
            EmptyView()
        }
    }
}

/// Lock screen card, auto-lock with the phone or watch, and lid-closed mode.
private struct SecuritySection: View {
    @Environment(AppState.self) private var state

    var body: some View {
        @Bindable var settings = state.settings
        @Bindable var proximity = state.proximity
        Section {
            Toggle("Música y batería en la pantalla bloqueada", isOn: $settings.lockScreenEnabled)
            Toggle("Bloquear cuando me alejo con el iPhone o el Watch", isOn: $proximity.isEnabled)
            if proximity.isEnabled {
                DevicePicker()
                Picker("Se bloquea", selection: $proximity.sensitivity) {
                    ForEach(ProximityLock.Sensitivity.allCases) { Text($0.title).tag($0) }
                }
                proximityStatus
            }
            Button("Bloquear ahora") { state.lockNow() }
        } header: {
            Text("Bloqueo")
        } footer: {
            Text("Para desbloquear sin escribir la clave, activá «Usar Apple Watch para desbloquear» en Ajustes del Sistema › Touch ID y contraseña. Face ID no existe en la Mac.")
        }
        Section {
            Toggle("Seguir trabajando con la tapa cerrada", isOn: Binding(get: { state.lidMode.isOn }, set: { _ in state.lidMode.toggle() }))
                .disabled(state.lidMode.isBusy)
        } header: {
            Text("Tapa cerrada")
        } footer: {
            Text("Te pide la clave cada vez que lo prendés. Se apaga solo si cerrás Isla o si la batería baja del \(LidMode.minimumBattery)% sin cargador.")
        }
    }

    @ViewBuilder
    private var proximityStatus: some View {
        let proximity = state.proximity
        if !proximity.bluetoothReady {
            Text("Bluetooth apagado o sin permiso").font(.caption).foregroundStyle(.orange)
        } else if proximity.deviceID != nil {
            LabeledContent("Ahora") {
                switch proximity.zone {
                case .near: Label("Cerca", systemImage: "dot.radiowaves.left.and.right").foregroundStyle(.green)
                case .far: Label("Lejos", systemImage: "figure.walk").foregroundStyle(.orange)
                case .unknown: Text("Buscando…").foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct DevicePicker: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let proximity = state.proximity
        if proximity.isPicking {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Acercá tu iPhone a la Mac…").foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancelar") { proximity.stopPicker() }
                }
                ForEach(proximity.candidates.sorted { $0.rssi > $1.rssi }) { candidate in
                    Button { proximity.select(candidate) } label: {
                        HStack {
                            Image(systemName: candidate.name.contains("Watch") ? "applewatch" : "iphone")
                            Text(candidate.name)
                            Spacer()
                            Text("\(candidate.rssi) dBm").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .onDisappear { proximity.stopPicker() }
        } else {
            pickerButton
        }
    }

    private var pickerButton: some View {
        let proximity = state.proximity
        return Group {
            LabeledContent("Dispositivo") {
                HStack {
                    Text(proximity.deviceName ?? "Ninguno").foregroundStyle(.secondary)
                    Button(proximity.deviceID == nil ? "Elegir…" : "Cambiar…") { proximity.startPicker() }
                }
            }
        }
    }
}
