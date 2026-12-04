import AppKit
import Combine
import SwiftUI

/// Animated wallpaper: a slow, living mesh gradient in the theme colors, drawn in a window at
/// desktop level (behind the icons) on every screen. It pauses when fully covered and can also
/// save a still frame as the real desktop picture, so the lock screen matches.
@MainActor
final class WallpaperController {
    private let state: AppState
    private var windows: [NSWindow] = []
    private var observers: [NSObjectProtocol] = []

    init(state: AppState) {
        self.state = state
    }

    func start() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.update()
                // Frames can still be moving when this fires; check again once they settle.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self?.update() }
            }
        })
        update()
    }

    /// Shows or hides the wallpaper to match the settings.
    func update() {
        let wanted = state.settings.wallpaperEnabled ? NSScreen.screens : []
        // Same screens, same sizes: keep the windows (screen notifications fire often).
        if windows.count == wanted.count, zip(windows, wanted).allSatisfy({ $0.frame == $1.frame }) { return }
        // Tear down fully: an ordered-out window that still holds its view keeps drawing.
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows = wanted.map(makeWindow)
        windows.forEach { $0.orderBack(nil) }
    }

    private func makeWindow(for screen: NSScreen) -> NSWindow {
        let window = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        let host = NSHostingView(rootView: LiveWallpaper(window: window).environment(state))
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(screen.frame, display: true)
        return window
    }

    private static let originalKey = "originalDesktopPictures"

    /// Stable per-display key (two identical monitors still get different ones).
    private static func key(for screen: NSScreen) -> String {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, uuid) as String
        }
        return "display-\(number)"
    }

    /// Puts back the desktop pictures the user had before Isla's wallpaper.
    /// Screens that aren't connected right now keep their saved picture for next time.
    func restoreDesktop() {
        var saved = UserDefaults.standard.dictionary(forKey: Self.originalKey) as? [String: String] ?? [:]
        for screen in NSScreen.screens {
            let key = Self.key(for: screen)
            // Older versions keyed by the screen's name.
            guard let path = saved[key] ?? saved[screen.localizedName] else { continue }
            do {
                try NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: screen, options: NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
                saved[key] = nil
                saved[screen.localizedName] = nil
            } catch {
                NSLog("Isla: no se pudo volver al fondo anterior: \(error.localizedDescription)")
            }
        }
        UserDefaults.standard.set(saved, forKey: Self.originalKey)
    }

    private func rememberOriginal(for screen: NSScreen) {
        var saved = UserDefaults.standard.dictionary(forKey: Self.originalKey) as? [String: String] ?? [:]
        let key = Self.key(for: screen)
        guard saved[key] == nil, saved[screen.localizedName] == nil,
              let current = NSWorkspace.shared.desktopImageURL(for: screen),
              !current.path.contains("/Isla/Fondos/") else { return }
        saved[key] = current.path
        UserDefaults.standard.set(saved, forKey: Self.originalKey)
    }

    /// Writes a still frame of the current theme and sets it as the desktop picture of every screen.
    /// The lock screen and Mission Control then show the same colors.
    func applyStillToDesktop() {
        let colors = state.themeColors
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Isla/Fondos", directoryHint: .isDirectory)
        for screen in NSScreen.screens {
            rememberOriginal(for: screen)
            let size = screen.frame.size
            // A smooth gradient needs few pixels: render small (fast), macOS scales it to fill.
            let renderer = ImageRenderer(content: stillContent(colors: colors).frame(width: size.width / 2, height: size.height / 2))
            renderer.scale = 1
            guard let image = renderer.nsImage,
                  let tiff = image.tiffRepresentation,
                  let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { continue }
            // macOS caches desktop pictures by path, so swap between two names. Both files always
            // exist: the lock screen and other Spaces keep pointing at older paths, and a missing
            // file makes macOS fall back to its own default picture.
            let url = nextStillURL(in: folder, for: screen)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:])
            } catch {
                NSLog("Isla: no se pudo poner el fondo: \(error.localizedDescription)")
            }
        }
    }

    /// The same gradient as the live wallpaper at this moment, so the lock screen, Mission Control
    /// and the live wallpaper all match.
    private func stillContent(colors: ThemeColors) -> some View {
        MeshWallpaper(colors: colors, phase: MeshBackdrop.phase(at: Date()), grain: false)
    }

    /// The one of the screen's two still files that isn't on screen right now.
    private func nextStillURL(in folder: URL, for screen: NSScreen) -> URL {
        let prefix = "isla-\(Self.key(for: screen))-"
        let a = folder.appending(path: "\(prefix)a.png")
        let b = folder.appending(path: "\(prefix)b.png")
        let current = NSWorkspace.shared.desktopImageURL(for: screen)?.standardizedFileURL
        return current == a.standardizedFileURL ? b : a
    }
}

/// The moving wallpaper. Pauses whenever its window is not visible (full-screen apps, other Spaces).
private struct LiveWallpaper: View {
    /// Weak: the window owns this view, a strong reference would keep both alive forever.
    weak var window: NSWindow?
    @Environment(AppState.self) private var state
    @State private var visible = true

    var body: some View {
        // Rests while locked: the lock screen draws the same gradient on top of it.
        MeshBackdrop(paused: !visible || state.isLocked)
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)) { _ in
                visible = window?.occlusionState.contains(.visible) ?? false
            }
    }
}

/// The animated theme gradient, shared by the desktop and the lock screen. Its motion follows
/// the wall clock, so both always show the very same frame (no jump when you unlock).
struct MeshBackdrop: View {
    var paused = false
    @Environment(AppState.self) private var state
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    static func phase(at date: Date) -> Double {
        date.timeIntervalSinceReferenceDate / 40
    }

    var body: some View {
        let colors = state.themeColors
        // Also rests in Low Power Mode, so it never costs battery when you need it most.
        let still = paused || !state.settings.wallpaperMotion || lowPower
        ZStack {
            // The drift is very slow, so 10 frames a second looks smooth and costs little.
            // A smooth gradient loses nothing at low resolution: draw it small and scale it up.
            GeometryReader { proxy in
                TimelineView(.animation(minimumInterval: 1.0 / 10, paused: still)) { context in
                    MeshWallpaper(colors: colors, phase: Self.phase(at: context.date), grain: false)
                        .frame(width: proxy.size.width / 6, height: proxy.size.height / 6)
                        .drawingGroup()
                        .scaleEffect(6, anchor: .topLeading)
                }
            }
            .animation(.easeInOut(duration: 2.5), value: colors)
            NoiseOverlay()  // drawn once, outside the timeline
        }
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: DispatchQueue.main)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

/// A 3×3 mesh whose inner points drift slowly; `phase` is a free-running time value.
struct MeshWallpaper: View {
    let colors: ThemeColors
    let phase: Double
    var grain = true

    private static func drift(_ x: Double, _ y: Double, _ k: Double, _ t: Double) -> SIMD2<Float> {
        SIMD2(Float(x + 0.12 * sin(t * k + x * 3)), Float(y + 0.12 * cos(t * k * 0.8 + y * 4)))
    }

    var body: some View {
        let p = colors.palette
        let t = phase * 2 * .pi
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0, 0], SIMD2(Float(0.5 + 0.15 * sin(t)), 0), [1, 0],
                SIMD2(0, Float(0.5 + 0.12 * cos(t * 1.3))), Self.drift(0.5, 0.5, 1, t), SIMD2(1, Float(0.5 + 0.12 * sin(t * 0.7))),
                [0, 1], SIMD2(Float(0.5 + 0.15 * cos(t * 0.9)), 1), [1, 1],
            ],
            colors: [
                p[0], p[1], p[0],
                p[2], p[3], p[1],
                p[1], p[2], p[0],
            ],
            smoothsColors: true
        )
        .overlay { if grain { NoiseOverlay() } }
    }
}

/// A whisper of film grain so the gradient doesn't band on big screens.
private struct NoiseOverlay: View {
    var body: some View {
        Canvas { context, size in
            var generator = SplitMix(seed: 7)
            for _ in 0..<Int(size.width * size.height / 900) {
                let x = Double(generator.next() % 10_000) / 10_000 * size.width
                let y = Double(generator.next() % 10_000) / 10_000 * size.height
                let white = Double(generator.next() % 2)
                context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(Color(white: white, opacity: 0.05)))
            }
        }
        .allowsHitTesting(false)
        .drawingGroup()
    }
}

private struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
