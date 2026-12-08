import AppKit
import IslaCore
import SwiftUI

/// `Isla --launch-assets <folder>`: transparent, high-resolution renders of every notch state and
/// every mascot mood, used by the launch video in launch/ (a Remotion project).
/// Animated states are numbered frame sequences at 10 fps (the rate mascots redraw at).
@MainActor
extension SnapshotRenderer {
    private static let launchScale: CGFloat = 3
    /// Every notch state is drawn top-centred on this transparent stage.
    private static let stage = CGSize(width: 760, height: 260)

    static func runLaunchAssets(directory: URL) {
        isActive = true
        guard SnapshotRenderer.prepareOutput(directory) else { return }
        let state = AppState(settings: AppSettings(defaults: UserDefaults(suiteName: "com.feli24a.isla.snapshot") ?? .standard))
        state.settings.style = .black
        fillSampleData(state)
        state.notch.musicFocus = false
        state.notch.tab = .home

        let toast = { (kind: AgentKind, needsYou: Bool, project: String) in
            Toast(
                symbol: needsYou ? "hand.raised.fill" : "checkmark.circle.fill",
                tint: needsYou ? .yellow : .green,
                title: needsYou ? String(localized: "\(kind.displayName) necesita permiso") : String(localized: "\(kind.displayName) terminó"),
                detail: project, trailing: nil, critter: kind, mood: needsYou ? .needsYou : .celebrating
            )
        }
        let workingOnly = {
            fillAgents(state)
            state.agents.sessions = state.agents.sessions.map { session in
                var copy = session
                if copy.activity == .needsYou { copy.activity = .working }
                return copy
            }
        }
        let states: [(name: String, frames: Int, configure: () -> Void)] = [
            ("notch-empty", 1, { state.media.track = nil; state.agents.sessions = [] }),
            ("notch-music", 20, { fillSampleData(state); state.agents.sessions = [] }),
            ("notch-agents", 20, { state.media.track = nil; workingOnly() }),
            ("notch-needs-you", 20, { fillAgents(state); state.notch.toast = toast(.claude, true, "landing") }),
            ("notch-waiting", 20, { state.notch.toast = nil; fillAgents(state) }),
            ("notch-open", 1, { fillSampleData(state); state.notch.isOpen = true }),
            ("notch-open-working", 1, { fillSampleData(state); workingOnly(); state.notch.isOpen = true }),
            ("notch-lyrics", 1, { state.notch.musicFocus = true }),
            ("notch-done-claude", 20, { state.notch.isOpen = false; state.notch.musicFocus = false; state.notch.toast = toast(.claude, false, "landing") }),
            ("notch-done-codex", 20, { state.notch.toast = toast(.codex, false, "api") }),
            ("notch-done-gemini", 20, { state.notch.toast = toast(.gemini, false, "portfolio") }),
        ]
        for item in states {
            item.configure()
            let folder = directory.appending(path: item.name, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<item.frames {
                if item.frames > 1 { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
                let view = NotchRootView()
                    .environment(state)
                    .frame(width: stage.width, height: stage.height, alignment: .top)
                writeTransparent(view, to: folder.appending(path: String(format: "%03d.png", index)))
            }
            state.notch.toast = nil
        }

        // v3: approvals, closed (yellow strip) and open (one card per kind of request).
        state.notch.isOpen = false
        state.notch.musicFocus = false
        fillAgents(state)
        let approvals = launchApprovals
        let approvalStates: [(name: String, approvals: [PendingApproval], open: Bool)] =
            [("notch-approval", [approvals[0].approval], false)]
            + approvals.filter { $0.name == "approve-question" }.map { ("notch-approval-question", [$0.approval], false) }
            + approvals.map { ($0.name, [$0.approval], true) }
        for item in approvalStates {
            state.hooks.replaceApprovalsForSnapshot(item.approvals)
            state.notch.showsApproval = true
            state.notch.isOpen = item.open
            let folder = directory.appending(path: item.name, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<20 {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
                let view = NotchRootView()
                    .environment(state)
                    .frame(width: stage.width, height: stage.height + 120, alignment: .top)
                writeTransparent(view, to: folder.appending(path: String(format: "%03d.png", index)))
            }
        }
        state.hooks.replaceApprovalsForSnapshot([])
        state.notch.showsApproval = false
        state.notch.isOpen = false

        // Mascots, big, every mood, 20 frames each (deterministic ticks).
        let moods: [(CritterMood, String)] = [(.working, "working"), (.needsYou, "needs-you"), (.celebrating, "celebrating"), (.sleeping, "sleeping")]
        for family in MascotFamily.allCases {
            for (mood, name) in moods {
                let folder = directory.appending(path: "critter-\(family)-\(name)", directoryHint: .isDirectory)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for tick in 0..<20 {
                    let critter = AgentCritter(family: family, mood: mood, travel: 0, pixel: 10, fixedTick: tick)
                        .padding(.top, 30)
                        .padding(.horizontal, 20)
                    writeTransparent(critter, to: folder.appending(path: String(format: "%03d.png", tick)))
                }
            }
        }

        state.settings.wallpaperEnabled = true
        state.notch.musicFocus = false
        let lock = ZStack {
            MeshWallpaper(colors: state.themeColors, phase: 0.4)
            LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: true).environment(state)
        }
        .frame(width: 1512, height: 982)
        writeTransparent(lock, to: directory.appending(path: "lock.png"), scale: 2)
    }

    static func writeTransparent(_ view: some View, to url: URL, scale: CGFloat = launchScale) {
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return }
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
