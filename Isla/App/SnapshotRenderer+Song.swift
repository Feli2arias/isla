import AppKit
import IslaCore
import SwiftUI

/// `Isla --launch-song <folder>`: the music-dependent launch assets (lock screen, living
/// wallpaper, music states of the notch) drawn with a chosen song instead of the sample one.
/// Configure with environment variables (all optional):
///   ISLA_SONG_TITLE, ISLA_SONG_ARTIST, ISLA_SONG_ART (path to a square image),
///   ISLA_SONG_LYRICS (lines separated by "|"), ISLA_CLOCK ("1:58", shown on the lock screen),
///   ISLA_SONG_ELAPSED (seconds the player shows in every state; the lyric times move with it so
///   each exported line is still the current one). Also writes `lock-bare-N.png` (the lock screen
///   without the wallpaper) and `notch-open-working/` (30 frames, every agent working;
///   with ISLA_SONG_ELAPSED, ISLA_SONG_OPEN_LINE picks the lyric line the open island shows).
@MainActor
extension SnapshotRenderer {
    /// When set, clocks drawn by Isla show this time instead of now (snapshots only).
    static var fixedNow: Date?

    static func runLaunchSong(directory: URL) {
        isActive = true
        let env = ProcessInfo.processInfo.environment
        guard SnapshotRenderer.prepareOutput(directory) else { return }
        fixedNow = clock(env["ISLA_CLOCK"] ?? "1:58")

        let state = AppState(settings: AppSettings(defaults: UserDefaults(suiteName: "com.feli24a.isla.snapshot") ?? .standard))
        state.settings.style = .black
        state.settings.wallpaperEnabled = true
        fillSampleData(state)
        let artwork = env["ISLA_SONG_ART"].flatMap { NSImage(contentsOfFile: $0) }
        if let artwork {
            state.media.artwork = artwork
            state.media.accent = ArtworkColor.accent(for: artwork)
        }
        let lines = (env["ISLA_SONG_LYRICS"] ?? "").split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        if !lines.isEmpty {
            state.lyrics.lines = lines.enumerated().map { LyricLine(time: Double($0.offset) * 10, text: $0.element) }
        }
        let title = env["ISLA_SONG_TITLE"] ?? "Your favorite song"
        let artist = env["ISLA_SONG_ARTIST"] ?? "Artist"
        let fixedElapsed = env["ISLA_SONG_ELAPSED"].flatMap { Double($0) }
        let setLine = { (index: Int) in
            let elapsed = fixedElapsed ?? Double(index) * 10 + 1
            if fixedElapsed != nil, !lines.isEmpty {
                let start = elapsed - 1 - Double(index) * 10
                state.lyrics.lines = lines.enumerated().map { LyricLine(time: start + Double($0.offset) * 10, text: $0.element) }
            }
            state.media.track = NowPlaying(title: title, artist: artist, album: "", appName: "Spotify", duration: 214, elapsed: elapsed, anchor: Date(), isPlaying: true)
        }
        setLine(1)
        state.notch.tab = .home

        let write = { (name: String, frames: Int, height: CGFloat) in
            let folder = directory.appending(path: name, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for index in 0..<frames {
                if frames > 1 { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
                let view = NotchRootView().environment(state).frame(width: 760, height: height, alignment: .top)
                writeTransparent(view, to: folder.appending(path: String(format: "%03d.png", index)))
            }
        }
        // Closed notch with the song, the open notch (agents + music), and the lyrics view per line.
        state.notch.musicFocus = false
        state.agents.sessions = []
        write("notch-music", 20, 260)
        fillAgents(state)
        state.notch.isOpen = true
        if fixedElapsed != nil { setLine(env["ISLA_SONG_OPEN_LINE"].flatMap { Int($0) } ?? 1) }
        write("notch-open", 1, 260)
        let busy = state.agents.sessions
        state.agents.sessions = busy.map { session in
            var copy = session
            if copy.activity == .needsYou { copy.activity = .working }
            return copy
        }
        write("notch-open-working", 30, 260)
        state.agents.sessions = busy
        state.notch.musicFocus = true
        for index in lines.indices.dropFirst().dropLast() {
            setLine(index)
            write("notch-lyrics-\(index)", 1, 260)
        }
        state.notch.isOpen = false
        state.notch.musicFocus = false

        // The lock screen, once per lyric line (the wallpaper barely moves in a few seconds).
        for index in lines.indices.dropFirst().dropLast() {
            setLine(index)
            let lock = ZStack {
                MeshWallpaper(colors: state.themeColors, phase: 0.4)
                LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: true).environment(state)
            }
            .frame(width: 1512, height: 982)
            writeTransparent(lock, to: directory.appending(path: "lock-\(index).png"), scale: 2)
            let bare = LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: true)
                .environment(state)
                .frame(width: 1512, height: 982)
            writeTransparent(bare, to: directory.appending(path: "lock-bare-\(index).png"), scale: 2)
        }

        // Extra states at chosen player times, for films whose player clock must count with the picture.
        // ISLA_SONG_EXTRA="lock:1:38,lyrics:3:80,open:1:77" -> lock-1-038.png (transparent, no wallpaper),
        // notch-lyrics-3-080/000.png, notch-open-1-077/000.png; "lockbare" = the lock layer with no backdrop.
        // Format: kind:lineIndex:elapsedSeconds.
        let extras = (env["ISLA_SONG_EXTRA"] ?? "").split(separator: ",").map { $0.split(separator: ":") }
        for item in extras where item.count == 3 {
            guard let line = Int(item[1]), let seconds = Double(item[2]) else { continue }
            state.media.track = NowPlaying(title: title, artist: artist, album: "", appName: "Spotify", duration: 214, elapsed: seconds, anchor: Date(), isPlaying: true)
            let tag = String(format: "%d-%03d", line, Int(seconds))
            switch item[0] {
            case "lock":
                if !lines.isEmpty { state.lyrics.lines = lines.enumerated().map { LyricLine(time: Double($0.offset) * 10 + seconds - Double(line) * 10, text: $0.element) } }
                let lock = LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: true).environment(state)
                    .frame(width: 1512, height: 982)
                writeTransparent(lock, to: directory.appending(path: "lock-\(tag).png"), scale: 2)
            case "lockbare":
                // The lock layer alone (clock, player, lyrics, chips) with no backdrop, to lay over another wallpaper.
                if !lines.isEmpty { state.lyrics.lines = lines.enumerated().map { LyricLine(time: Double($0.offset) * 10 + seconds - Double(line) * 10, text: $0.element) } }
                state.settings.wallpaperEnabled = false
                let bare = ZStack(alignment: .top) {
                    // Without our backdrop the view drops its clock and centres the player higher; push it
                    // back down by the clock's share so the layout matches the real lock screen (103 pt).
                    LockScreenView(screenSize: CGSize(width: 1512, height: 982), startExpanded: true).environment(state)
                        .offset(y: 103)
                    LockClock().padding(.top, 982 * 0.06)
                }
                .frame(width: 1512, height: 982)
                .environment(\.colorScheme, .dark)
                .fontDesign(.rounded)
                writeTransparent(bare, to: directory.appending(path: "lockbare-\(tag).png"), scale: 2)
                state.settings.wallpaperEnabled = true
            case "lyrics", "open":
                if !lines.isEmpty { state.lyrics.lines = lines.enumerated().map { LyricLine(time: Double($0.offset) * 10 + seconds - Double(line) * 10, text: $0.element) } }
                state.notch.isOpen = true
                state.notch.musicFocus = item[0] == "lyrics"
                write(item[0] == "lyrics" ? "notch-lyrics-\(tag)" : "notch-open-\(tag)", 1, 260)
                state.notch.isOpen = false
                state.notch.musicFocus = false
            default:
                continue
            }
        }

        // The living wallpaper on its own, a few phases apart, for the desktop shots.
        for (index, phase) in [0.40, 0.43, 0.46, 0.49].enumerated() {
            let wallpaper = MeshWallpaper(colors: state.themeColors, phase: phase).frame(width: 1512, height: 982)
            writeTransparent(wallpaper, to: directory.appending(path: "wallpaper-\(index).png"), scale: 1)
        }
        fixedNow = nil
    }

    private static func clock(_ text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }
}
