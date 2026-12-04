import AppKit
import SwiftUI

/// Shows Isla's glass card (music, battery, agents) on top of the lock screen.
///
/// Uses the same trick as Alcove / boring.notch (SkyLightWindow): a private SkyLight space at
/// absolute level 400, above the lock screen (300). Windows moved into it stay visible while
/// locked; clicks work, typing doesn't (the lock screen keeps secure input).
@MainActor
final class LockScreenController {
    private let state: AppState
    private var panels: [LockScreenPanel] = []
    private var observers: [NSObjectProtocol] = []
    /// The delayed hide after unlock; cancelled if the screen locks again before it runs.
    private var pendingHide: DispatchWorkItem?

    init(state: AppState) {
        self.state = state
    }

    func start() {
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.show() }
        })
        observers.append(center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleHide() }
        })
        if ScreenLock.isLocked { show() }
    }

    /// A short pause avoids a flash of the card over the desktop while the lock screen fades out.
    private func scheduleHide() {
        pendingHide?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.pendingHide = nil
                self?.hide()
            }
        }
        pendingHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func show() {
        // Locked again right after unlocking: the old hide must not remove the new card.
        pendingHide?.cancel()
        pendingHide = nil
        hide()
        state.isLocked = true
        // The lock screen shows the desktop picture: paint it with the current song right now.
        if state.settings.wallpaperEnabled { state.scheduleDesktopStill(now: true) }
        guard state.settings.lockScreenEnabled, let space = LockScreenSpace.shared else { return }
        panels = NSScreen.screens.compactMap { screen in
            let panel = LockScreenPanel(frame: screen.frame, content: LockScreenView(screenSize: screen.frame.size).environment(state))
            // Outside the SkyLight space the card would not be above the lock screen: skip it.
            guard space.attach(panel) else {
                panel.contentView = nil
                return nil
            }
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.8
                panel.animator().alphaValue = 1
            }
            return panel
        }
    }

    func hide() {
        state.isLocked = false
        let old = panels
        panels = []
        for panel in old {
            LockScreenSpace.shared?.detach(panel)
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }
}

/// Private SkyLight space that sits above the lock screen (level 400 > ScreenLock 300).
private final class LockScreenSpace {
    static let shared = LockScreenSpace()

    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias AddWindowsAndRemoveFromSpaces = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private typealias RemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private static let aboveScreenLockLevel: Int32 = 400

    private let connection: Int32
    private let space: Int32
    private let add: AddWindowsAndRemoveFromSpaces
    private let remove: RemoveWindowsFromSpaces

    private init?() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight", RTLD_NOW),
              let mainConnection = dlsym(handle, "SLSMainConnectionID"),
              let create = dlsym(handle, "SLSSpaceCreate"),
              let setLevel = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
              let showSpaces = dlsym(handle, "SLSShowSpaces"),
              let addWindows = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces"),
              let removeWindows = dlsym(handle, "SLSRemoveWindowsFromSpaces")
        else {
            NSLog("Isla: no se encontró SkyLight; sin pantalla bloqueada")
            return nil
        }
        add = unsafeBitCast(addWindows, to: AddWindowsAndRemoveFromSpaces.self)
        remove = unsafeBitCast(removeWindows, to: RemoveWindowsFromSpaces.self)
        connection = unsafeBitCast(mainConnection, to: MainConnectionID.self)()
        space = connection == 0 ? 0 : unsafeBitCast(create, to: SpaceCreate.self)(connection, 1, 0)
        // Only use the space if every step worked; otherwise no overlay at all (`shared` is lazy, so this logs once).
        guard space != 0,
              unsafeBitCast(setLevel, to: SpaceSetAbsoluteLevel.self)(connection, space, Self.aboveScreenLockLevel) == 0,
              unsafeBitCast(showSpaces, to: ShowSpaces.self)(connection, [space] as CFArray) == 0
        else {
            NSLog("Isla: SkyLight falló (conexión \(connection), espacio \(space)); sin pantalla bloqueada")
            return nil
        }
    }

    /// False when SkyLight refused the window.
    func attach(_ window: NSWindow) -> Bool {
        window.windowNumber > 0 && add(connection, space, [window.windowNumber] as CFArray, 7) == 0
    }

    func detach(_ window: NSWindow) {
        _ = remove(connection, [window.windowNumber] as CFArray, [space] as CFArray)
    }
}

private final class LockScreenPanel: NSPanel {
    init(frame: NSRect, content: some View) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        canBecomeVisibleWithoutLogin = true
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        level = NSWindow.Level(rawValue: Int(Int32.max - 2))
        let host = FirstMouseHostingView(rootView: AnyView(content))
        host.sizingOptions = []
        contentView = host
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
