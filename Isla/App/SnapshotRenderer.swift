import AppKit
import IslaCore
import SwiftUI

/// `Isla --snapshot <folder>` renders every notch state to PNG with sample data.
/// Used to check the design without touching the real screen.
@MainActor
enum SnapshotRenderer {
    static var isActive = false

    /// Empties an output folder of earlier renders (PNG frames, in subfolders too). Refuses, and
    /// says so, when the folder holds anything else, so a mistyped path like `~` is never wiped.
    static func prepareOutput(_ directory: URL) -> Bool {
        let fileManager = FileManager.default
        let renderTypes: Set<String> = ["png", "json", "txt"]
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        let items = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        var foreign = false
        if let walker = fileManager.enumerator(at: directory, includingPropertiesForKeys: keys) {
            for case let item as URL in walker {
                let values = try? item.resourceValues(forKeys: Set(keys))
                if values?.isDirectory == true, values?.isSymbolicLink != true { continue }
                if item.lastPathComponent == ".DS_Store" { continue }
                if values?.isRegularFile != true || !renderTypes.contains(item.pathExtension.lowercased()) {
                    foreign = true
                    break
                }
            }
        }
        guard !foreign else {
            FileHandle.standardError.write(Data("Isla: \(directory.path) has other files in it; use an empty or new folder.\n".utf8))
            return false
        }
        items.forEach { try? fileManager.removeItem(at: $0) }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return true
    }

    static func run(directory: URL) {
        isActive = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // A throwaway defaults suite: snapshots must never change the user's real settings.
        let state = AppState(settings: AppSettings(defaults: UserDefaults(suiteName: "com.feli24a.isla.snapshot") ?? .standard))
        fillSampleData(state)

        let scenarios: [(String, () -> Void)] = [
            ("1-cerrado", { state.media.track = nil; state.agents.sessions = [] }),
            ("2-cerrado-musica", { fillSampleData(state) }),
            ("3-cerrado-agentes", { state.media.track = nil; fillAgents(state); state.agents.sessions.removeAll { $0.activity == .needsYou } }),
            ("3c-cerrado-te-necesita", { state.media.track = nil; fillAgents(state) }),
            ("3b-cerrado-codex", { state.media.track = nil; fillAgents(state); state.agents.sessions = state.agents.sessions.filter { $0.kind == .codex } }),
            ("4-aviso", {
                state.notch.toast = Toast(symbol: "checkmark.circle.fill", tint: .green, title: String(localized: "\(AgentKind.claude.displayName) terminó"), detail: "isla", trailing: nil, critter: .claude, mood: .celebrating)
            }),
            ("4b-aviso-permiso", {
                state.notch.toast = Toast(symbol: "hand.raised.fill", tint: .yellow, title: String(localized: "\(AgentKind.claude.displayName) necesita permiso"), detail: "landing", trailing: nil, critter: .claude, mood: .needsYou)
            }),
            ("5-abierto", { state.notch.toast = nil; fillSampleData(state); state.notch.isOpen = true }),
            ("6-estante", { state.notch.tab = .shelf }),
            ("7-vidrio", { state.notch.tab = .home; state.settings.style = .glass }),
        ]
        for (name, configure) in scenarios {
            configure()
            write(SnapshotCanvas().environment(state), to: directory.appending(path: "\(name).png"))
        }
        state.settings.style = .black
        writeHosted(SettingsView().environment(state), size: CGSize(width: 520, height: 720), to: directory.appending(path: "8-ajustes.png"))
        let themes = VStack(spacing: 0) {
            ForEach(ThemeID.allCases) { theme in
                MeshWallpaper(colors: ThemeColors.resolve(theme, artworkAccent: theme == .music ? state.media.accent : nil), phase: 0.3)
                    .frame(width: 720, height: 160)
                    .overlay(Text(theme.title).font(.title.bold()).foregroundStyle(.white))
            }
        }
        write(themes, to: directory.appending(path: "9-temas.png"))
        state.settings.wallpaperEnabled = true
        for (name, big) in [("10-bloqueo.png", false), ("10b-bloqueo-grande.png", true)] {
            // Bottom band: what macOS shows under our layer (the desktop still).
            let lock = ZStack {
                MeshWallpaper(colors: state.themeColors, phase: MeshBackdrop.phase(at: Date()))
                LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: big).environment(state)
            }
            .frame(width: 1512, height: 982)
            write(lock, to: directory.appending(path: name))
        }
        state.settings.style = .black
        state.notch.isOpen = true
        state.notch.tab = .home
        state.notch.musicFocus = true
        write(SnapshotCanvas().environment(state), to: directory.appending(path: "11-musica-grande.png"))
        writeHosted(WelcomeView(onDone: {}).environment(state), size: CGSize(width: 560, height: 680), to: directory.appending(path: "12-bienvenida.png"))
        writeApprovals(state: state, to: directory)
        writeMascots(to: directory)
        writeCrew(to: directory.appending(path: "crew.png"))
        writeSocialCard(state: state, to: directory.appending(path: "social.png"))
        writeDemo(state: state, to: directory)
    }

    private static let moods: [(CritterMood, String)] = [
        (.working, "working"), (.needsYou, "needsYou"), (.celebrating, "celebrating"), (.sleeping, "sleeping"),
    ]

    /// Every mascot in every mood, big and frame by frame, plus one sheet with them all.
    /// Each mascot with the file-name slug and the label it gets on the sheet.
    private static let families: [(family: MascotFamily, slug: String, label: String)] = [
        (.chispa, "claude", "Claude"), (.bit, "codex", "Codex"), (.mochi, "other", "Other agents"),
    ]

    private static func writeMascots(to directory: URL) {
        for (family, slug, _) in families {
            for (mood, name) in moods {
                write(mascotStrip(family: family, mood: mood), to: directory.appending(path: "20-mascota-\(slug)-\(name).png"))
            }
        }
        let sheet = VStack(alignment: .leading, spacing: 12) {
            ForEach(families, id: \.slug) { family, _, label in
                ForEach(moods, id: \.1) { mood, name in
                    HStack(spacing: 16) {
                        Text(verbatim: "\(label)\n\(name)").font(.system(size: 13, weight: .medium)).foregroundStyle(.white).frame(width: 90, alignment: .leading)
                        mascotStrip(family: family, mood: mood, pixel: 6)
                        // Actual size, as in the notch.
                        AgentCritter(family: family, mood: mood, travel: 0, pixel: 1.8, fixedTick: 1)
                    }
                }
            }
        }
        .padding(16)
        .background(.black)
        write(sheet, to: directory.appending(path: "20-mascotas.png"))
    }

    private static func mascotStrip(family: MascotFamily, mood: CritterMood, pixel: CGFloat = 10) -> some View {
        HStack(spacing: pixel * 2) {
            ForEach(0..<8, id: \.self) { tick in
                AgentCritter(family: family, mood: mood, travel: 0, pixel: pixel, fixedTick: tick)
                    .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 1))
            }
        }
        .padding(pixel)
        .background(.black)
    }

    static func write(_ view: some View, to url: URL) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.cgImage else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try? data?.write(to: url)
    }

    /// Forms are AppKit-backed and come out blank through ImageRenderer, so these are drawn in a real (off-screen) window.
    private static func writeHosted(_ view: some View, size: CGSize, to url: URL) {
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.12, alpha: 1)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(white: 0.12)))
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
        }
        window.orderOut(nil)
    }

    static func fillSampleData(_ state: AppState) {
        state.notch.notchSize = CGSize(width: 186, height: 32)
        let en = isEnglish
        state.media.track = NowPlaying(title: en ? "Your favorite song" : "Tu canción favorita", artist: en ? "Artist" : "Artista", album: en ? "Album" : "Álbum", appName: "Spotify", duration: 214, elapsed: 83, anchor: Date(), isPlaying: true)
        state.media.artwork = sampleArtwork()
        state.media.accent = Color(red: 0.95, green: 0.55, blue: 0.36)
        state.lyrics.lines = [
            LyricLine(time: 0, text: en ? "The line that already played" : "La línea que ya pasó"),
            LyricLine(time: 40, text: en ? "Another one left behind" : "Otra que quedó atrás"),
            LyricLine(time: 80, text: en ? "This is the line playing now" : "Esta es la línea que suena ahora"),
            LyricLine(time: 100, text: en ? "And this one comes next" : "Y esta es la que viene"),
            LyricLine(time: 120, text: en ? "Then this other one" : "Después esta otra"),
        ]
        state.battery.hasBattery = true
        state.battery.percent = 82
        state.battery.accessories = [Accessory(name: "AirPods Max", percent: 56, isCharging: false)]
        state.usage.claude = .loaded(ProviderUsage(windows: [
            UsageWindow(label: UsageWindow.label(forMinutes: 300), usedPercent: 62, resetsAt: Date().addingTimeInterval(7_800)),
            UsageWindow(label: UsageWindow.label(forMinutes: 10_080), usedPercent: 34, resetsAt: Date().addingTimeInterval(300_000)),
        ], plan: "max"))
        state.usage.codex = .loaded(ProviderUsage(windows: [
            UsageWindow(label: UsageWindow.label(forMinutes: 300), usedPercent: 18, resetsAt: Date().addingTimeInterval(3_600)),
            UsageWindow(label: UsageWindow.label(forMinutes: 10_080), usedPercent: 47, resetsAt: Date().addingTimeInterval(400_000)),
        ], plan: "plus"))
        state.shelf.items = ["/Applications/Safari.app", "/System/Library/CoreServices/Finder.app", "/etc/hosts"].map { ShelfItem(url: URL(fileURLWithPath: $0)) }
        fillAgents(state)
    }

    static func fillAgents(_ state: AppState) {
        state.agents.sessions = [
            AgentSession(id: 4, kind: .claude, project: "landing", title: isEnglish ? "Contact form" : "Formulario de contacto", startedAt: Date().addingTimeInterval(-300), isBackgroundServer: false, activity: .needsYou, action: AgentAction(kind: .running, detail: "npm run deploy")),
            AgentSession(id: 1, kind: .claude, project: "isla", startedAt: Date().addingTimeInterval(-720), isBackgroundServer: false, activity: .working, action: AgentAction(kind: .editing, detail: "AppState.swift")),
            AgentSession(id: 2, kind: .codex, project: "api", startedAt: Date().addingTimeInterval(-3_900), isBackgroundServer: false, activity: .working, action: AgentAction(kind: .running, detail: "swift test")),
            AgentSession(id: 3, kind: .gemini, project: "portfolio", startedAt: Date().addingTimeInterval(-60), isBackgroundServer: false, activity: .working),
        ]
    }

    private static func sampleArtwork() -> NSImage {
        NSImage(size: NSSize(width: 200, height: 200), flipped: false) { rect in
            // A warm dusk, like the launch film's sample cover.
            NSGradient(colors: [
                NSColor(srgbRed: 0.98, green: 0.78, blue: 0.45, alpha: 1),
                NSColor(srgbRed: 0.91, green: 0.45, blue: 0.3, alpha: 1),
                NSColor(srgbRed: 0.25, green: 0.12, blue: 0.1, alpha: 1),
            ])?.draw(in: rect, angle: -90)
            return true
        }
    }
}

/// A slice of desktop with the notch on top, so the snapshot shows context.
struct SnapshotCanvas: View {
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.17, green: 0.15, blue: 0.14), Color(red: 0.36, green: 0.22, blue: 0.17)], startPoint: .top, endPoint: .bottom)
            Rectangle().fill(.black.opacity(0.25)).frame(height: 32)
            NotchRootView()
        }
        .frame(width: 860, height: 300)
    }
}
