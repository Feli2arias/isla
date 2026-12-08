import CoreGraphics
import IslaCore
import SwiftUI

enum NotchTab: String, CaseIterable {
    case home
    case shelf
}

struct Toast: Equatable, Identifiable {
    let id = UUID()
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let trailing: String?
    /// Show this agent's mascot instead of the symbol.
    var critter: AgentKind? = nil
    var mood: CritterMood = .celebrating
    /// Runs when the toast is clicked.
    var action: (@MainActor () -> Void)? = nil

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// Open/closed state and the sizes the notch takes in each state.
@MainActor
@Observable
final class NotchModel {
    static let ear: CGFloat = 6
    static let openWidth: CGFloat = 740
    static let openContentHeight: CGFloat = 178
    static let focusContentHeight: CGFloat = 236

    var isOpen = false
    var tab: NotchTab = .home
    var toast: Toast?
    var notchSize = CGSize(width: 186, height: 32)
    var isDropTargeted = false
    /// Big artwork + lyrics view, opened by tapping the album cover.
    var musicFocus = false
    /// An agent waits on a permission or question: the open notch shows it, taller.
    var showsApproval = false
    static let approvalContentHeight: CGFloat = 252

    @ObservationIgnored private var toastTask: Task<Void, Never>?

    var sideWidth: CGFloat { notchSize.height + 18 }
    var openSize: CGSize {
        let content = showsApproval ? Self.approvalContentHeight : (musicFocus && tab == .home ? Self.focusContentHeight : Self.openContentHeight)
        return CGSize(width: Self.openWidth, height: notchSize.height + content)
    }

    func closedSize(for activity: ClosedActivity) -> CGSize {
        let base = notchSize.width + 2 * Self.ear
        switch activity {
        case .none:
            return CGSize(width: base, height: notchSize.height)
        case .music, .agents, .needsYou:
            return CGSize(width: base + 2 * sideWidth, height: notchSize.height)
        case .toast:
            return CGSize(width: max(base + 2 * sideWidth, 400), height: notchSize.height + 40)
        case .approval:
            return CGSize(width: max(base + 2 * sideWidth, 460), height: notchSize.height + 40)
        }
    }

    func bottomRadius(for activity: ClosedActivity) -> CGFloat {
        if isOpen { return 28 }
        switch activity {
        case .none: return 10
        case .music, .agents, .needsYou: return 12
        case .toast, .approval: return 20
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.85)) { toast = nil }
    }

    func show(_ toast: Toast, for seconds: Double = 3.5) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { self.toast = toast }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.85)) { self?.toast = nil }
        }
    }
}
