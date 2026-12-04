import AppKit
import SwiftUI

/// Borderless, transparent panel that sits above the menu bar on every Space.
final class NotchPanel: NSPanel {
    init(size: CGSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on a button work even though the panel is not key,
/// and takes file drops itself: Finder files, screenshot thumbnails and images.
final class FirstMouseHostingView: NSHostingView<AnyView> {
    /// Says whether a point (window coordinates) is on the notch; drops elsewhere are refused.
    var acceptsDrop: (NSPoint) -> Bool = { _ in false }
    var onDropTargeted: (Bool) -> Void = { _ in }
    var onDrop: (NSPasteboard) -> Bool = { _ in false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func registerFileDrops() {
        registerForDraggedTypes(DropReader.types)
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let inside = acceptsDrop(sender.draggingLocation) && DropReader.canRead(sender.draggingPasteboard)
        onDropTargeted(inside)
        return inside ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        onDropTargeted(false)
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        acceptsDrop(sender.draggingLocation)
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        onDropTargeted(false)
        return onDrop(sender.draggingPasteboard)
    }
}
