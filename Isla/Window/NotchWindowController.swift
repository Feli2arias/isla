import AppKit
import IslaCore
import SwiftUI

/// Places the notch panel and opens/closes it from the mouse position.
@MainActor
final class NotchWindowController {
    private static let canvasSize = CGSize(width: 860, height: 340)
    private static let openDelay = 0.06
    private static let closeDelay = 0.25

    private let state: AppState
    private let panel: NotchPanel
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var pendingOpen: DispatchWorkItem?
    private var pendingClose: DispatchWorkItem?
    private var pollTimer: Timer?
    private var screenFrame: NSRect = .zero
    private var relayoutTask: Task<Void, Never>?
    /// Drag pasteboard state when the last drag ended; a new file drag changes it.
    private var settledDragCount = NSPasteboard(name: .drag).changeCount

    init(state: AppState) {
        self.state = state
        panel = NotchPanel(size: Self.canvasSize)
        let host = FirstMouseHostingView(rootView: AnyView(NotchRootView().environment(state)))
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.canvasSize)
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        wireDrops(host)
    }

    private func wireDrops(_ host: FirstMouseHostingView) {
        host.acceptsDrop = { [weak self] point in
            MainActor.assumeIsolated {
                guard let self else { return false }
                let notch = self.state.notch
                let size = notch.isOpen ? notch.openSize : notch.closedSize(for: self.state.closedActivity)
                let screenPoint = self.panel.convertPoint(toScreen: point)
                return self.topRect(size).insetBy(dx: -12, dy: -8).contains(screenPoint)
            }
        }
        host.onDropTargeted = { [weak self] targeted in
            MainActor.assumeIsolated {
                guard let self, self.state.notch.isDropTargeted != targeted else { return }
                self.state.notch.isDropTargeted = targeted
                if targeted { self.open(tab: .shelf) }
            }
        }
        host.onDrop = { [weak self] pasteboard in
            MainActor.assumeIsolated {
                guard let self else { return false }
                self.open(tab: .shelf)
                self.settledDragCount = pasteboard.changeCount
                return DropReader.read(pasteboard) { [weak self] urls in self?.state.shelf.add(urls) }
            }
        }
        host.registerFileDrops()
    }

    func start() {
        layout()
        panel.orderFrontRegardless()
        installMonitors()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayoutWhenSettled() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.relayoutWhenSettled() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.orderFrontRegardless() }
        })
    }

    func open(tab: NotchTab? = nil) {
        cancelOpen()
        cancelClose()
        if let tab { state.notch.tab = tab }
        guard !state.notch.isOpen else { return }
        panel.ignoresMouseEvents = false
        withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) { state.notch.isOpen = true }
        if state.settings.haptics {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        state.usage.refreshIfStale()
        startPolling()
    }

    func close() {
        cancelClose()
        guard state.notch.isOpen else { return }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) {
            state.notch.isOpen = false
            state.notch.isDropTargeted = false
        }
        panel.ignoresMouseEvents = true
        stopPolling()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.state.notch.isOpen else { return }
            self.state.notch.tab = .home
        }
    }

    // MARK: Layout

    private func layout() {
        guard let screen = Self.targetScreen() else { return }
        let frame = screen.frame
        screenFrame = frame
        state.notch.notchSize = NotchGeometry.notchSize(
            screenWidth: frame.width,
            leftAuxWidth: screen.auxiliaryTopLeftArea?.width,
            rightAuxWidth: screen.auxiliaryTopRightArea?.width,
            safeTop: screen.safeAreaInsets.top,
            menuBarHeight: frame.maxY - screen.visibleFrame.maxY
        )
        let size = Self.canvasSize
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    /// macOS posts the screen change before it finishes rearranging (notch insets and frames
    /// can still be stale), so lay out now and again once things settle.
    private func relayoutWhenSettled() {
        layout()
        relayoutTask?.cancel()
        relayoutTask = Task { @MainActor [weak self] in
            for delay in [0.5, 1.5] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.layout()
            }
        }
    }

    /// The built-in display (the one with a notch) wins; otherwise the main screen.
    private static func targetScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func topRect(_ size: CGSize) -> NSRect {
        NSRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    // MARK: Mouse

    private func installMonitors() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseChanged(event.type) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.mouseChanged(event.type) }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func mouseChanged(_ type: NSEvent.EventType) {
        if type == .leftMouseUp {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.settledDragCount = NSPasteboard(name: .drag).changeCount
            }
        }
        let location = NSEvent.mouseLocation
        let notch = state.notch
        if notch.isOpen {
            let area = topRect(notch.openSize).insetBy(dx: -18, dy: -18)
            let buttonDown = NSEvent.pressedMouseButtons & 1 != 0
            if area.contains(location) || buttonDown { cancelClose() } else { scheduleClose() }
            return
        }
        let hit = topRect(notch.closedSize(for: state.closedActivity)).insetBy(dx: -10, dy: -6)
        guard hit.contains(location) else {
            cancelOpen()
            if !panel.ignoresMouseEvents { panel.ignoresMouseEvents = true }
            return
        }
        if type == .leftMouseDragged {
            if isDraggingFiles() { open(tab: .shelf) }
        } else {
            if panel.ignoresMouseEvents { panel.ignoresMouseEvents = false }
            if state.settings.openOnHover { scheduleOpen() }
        }
    }

    private func isDraggingFiles() -> Bool {
        let pasteboard = NSPasteboard(name: .drag)
        return pasteboard.changeCount != settledDragCount && DropReader.canRead(pasteboard)
    }

    private func scheduleOpen() {
        guard pendingOpen == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingOpen = nil
            self?.open()
        }
        pendingOpen = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.openDelay, execute: work)
    }

    private func cancelOpen() {
        pendingOpen?.cancel()
        pendingOpen = nil
    }

    private func scheduleClose() {
        guard pendingClose == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingClose = nil
            self?.close()
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.closeDelay, execute: work)
    }

    private func cancelClose() {
        pendingClose?.cancel()
        pendingClose = nil
    }

    /// Safety net: some mouse moves never reach the monitors (other apps' menus, Mission Control).
    private func startPolling() {
        stopPolling()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseChanged(.mouseMoved) }
        }
        pollTimer?.tolerance = 0.05
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }
}
