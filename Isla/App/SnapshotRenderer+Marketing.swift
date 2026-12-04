import AppKit
import IslaCore
import SwiftUI

/// Images for the README and the repo's social preview: the demo animation (as numbered frames,
/// turned into a GIF by scripts/docs-images.sh) and a 1280 × 640 card.
@MainActor
extension SnapshotRenderer {
    /// Frames per second of the demo; the clock runs in real time between frames so mascots move.
    static let demoFPS = 12.0

    static func writeDemo(state: AppState, to directory: URL) {
        let folder = directory.appending(path: "demo-frames", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        state.notch.musicFocus = false
        state.notch.tab = .home
        // Closed scenes zoom in on the notch; the open one shows the whole panel.
        let close = 1.8
        let scenes: [(seconds: Double, zoom: Double, configure: () -> Void)] = [
            // Quiet: just the song.
            (2.0, close, {
                fillSampleData(state)
                state.agents.sessions = []
                state.notch.toast = nil
                state.notch.isOpen = false
            }),
            // Agents start working: the mascot walks.
            (3.0, close, {
                fillAgents(state)
                state.agents.sessions = state.agents.sessions.map { session in
                    var copy = session
                    if copy.activity == .needsYou { copy.activity = .working }
                    return copy
                }
            }),
            // One stops on a permission prompt.
            (3.0, close, {
                state.notch.toast = Toast(symbol: "hand.raised.fill", tint: .yellow, title: String(localized: "\(AgentKind.claude.displayName) necesita permiso"), detail: "landing", trailing: nil, critter: .claude, mood: .needsYou)
            }),
            // Open: every session and what it's doing.
            (3.5, 1, {
                state.notch.toast = nil
                fillAgents(state)
                state.notch.tab = .home
                state.notch.isOpen = true
            }),
            // Done.
            (2.0, close, {
                state.notch.isOpen = false
                state.agents.sessions = state.agents.sessions.filter { $0.kind != .claude || $0.project != "landing" }
                state.notch.toast = Toast(symbol: "checkmark.circle.fill", tint: .green, title: String(localized: "\(AgentKind.claude.displayName) terminó"), detail: "landing", trailing: nil, critter: .claude, mood: .celebrating)
            }),
            // Every other agent gets Mochi.
            (2.0, close, {
                state.agents.sessions = state.agents.sessions.filter { $0.kind != .gemini }
                state.notch.toast = Toast(symbol: "checkmark.circle.fill", tint: .green, title: String(localized: "\(AgentKind.gemini.displayName) terminó"), detail: "portfolio", trailing: nil, critter: .gemini, mood: .celebrating)
            }),
        ]
        var index = 0
        for scene in scenes {
            scene.configure()
            let frames = Int(scene.seconds * demoFPS)
            for _ in 0..<frames {
                RunLoop.current.run(until: Date().addingTimeInterval(1 / demoFPS))
                let frame = SnapshotCanvas()
                    .scaleEffect(scene.zoom, anchor: .top)
                    .frame(width: 860, height: 300, alignment: .top)
                    .clipped()
                    .environment(state)
                write(frame, to: folder.appending(path: String(format: "%04d.png", index)))
                index += 1
            }
        }
        state.notch.toast = nil
        state.notch.isOpen = false
    }

    /// GitHub's social preview: 1280 × 640.
    static func writeSocialCard(state: AppState, to url: URL) {
        fillSampleData(state)
        state.notch.toast = nil
        state.notch.isOpen = false
        let card = SocialCard().environment(state)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }

    /// The README's "Meet the crew": each mascot in its four moods, with names.
    static func writeCrew(to url: URL) {
        let en = isEnglish
        let families: [(MascotFamily, String, String)] = [
            (.chispa, "Chispa", "Claude Code"),
            (.bit, "Bit", "Codex"),
            (.mochi, "Mochi", en ? "Every other agent" : "Todos los demás"),
        ]
        let moods: [(CritterMood, String, Int)] = [
            (.working, en ? "working" : "trabajando", 2),
            (.needsYou, en ? "needs you" : "te necesita", 1),
            (.celebrating, en ? "done!" : "¡terminó!", 2),
            (.sleeping, en ? "sleeping" : "durmiendo", 1),
        ]
        let sheet = VStack(alignment: .leading, spacing: 18) {
            ForEach(families, id: \.1) { family, name, agent in
                HStack(spacing: 28) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: name).font(.system(size: 26, weight: .bold, design: .rounded)).foregroundStyle(.white)
                        Text(verbatim: agent).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                    }
                    .frame(width: 170, alignment: .leading)
                    ForEach(moods, id: \.1) { mood, label, tick in
                        VStack(spacing: 8) {
                            AgentCritter(family: family, mood: mood, travel: 0, pixel: 7, fixedTick: tick)
                                .frame(height: 76)
                            Text(verbatim: label).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(width: 118)
                    }
                }
            }
        }
        .padding(36)
        .background(RoundedRectangle(cornerRadius: 28).fill(Color(white: 0.06)))
        .padding(4)
        write(sheet, to: url)
    }

    static var isEnglish: Bool {
        (Bundle.main.preferredLocalizations.first ?? "es").hasPrefix("en")
    }
}

private struct SocialCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        ZStack {
            MeshWallpaper(colors: ThemeColors.resolve(.aurora, artworkAccent: nil), phase: 0.35)
            Color.black.opacity(0.35)
            // A closed notch with a mascot at work, like the real thing.
            UnevenRoundedRectangle(bottomLeadingRadius: 26, bottomTrailingRadius: 26)
                .fill(.black)
                .frame(width: 560, height: 64)
                .overlay {
                    HStack {
                        AgentCritter(family: .chispa, mood: .working, travel: 0, pixel: 4, fixedTick: 2)
                        Spacer()
                        Image(systemName: "hand.raised.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.yellow)
                    }
                    .padding(.horizontal, 26)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            VStack(spacing: 22) {
                HStack(spacing: 34) {
                    ForEach(MascotFamily.allCases, id: \.self) { family in
                        AgentCritter(family: family, mood: family == .bit ? .needsYou : .working, travel: 0, pixel: 9, fixedTick: 3)
                    }
                }
                .frame(height: 110)
                Text(verbatim: "Isla")
                    .font(.system(size: 92, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                Text(verbatim: "Your AI coding agents, living in your MacBook's notch.")
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text(verbatim: "Claude Code · Codex · Gemini CLI · OpenCode · Cursor · Aider · and more")
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Text(verbatim: "Free · Open source · macOS 26")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.white.opacity(0.16)))
            }
            .padding(.top, 50)
        }
        .frame(width: 1280, height: 640)
    }
}
