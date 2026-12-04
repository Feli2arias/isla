import Foundation

/// A plan-limit moment worth a heads-up.
public enum UsageAlert: Equatable, Sendable {
    /// A window crossed a threshold (80 or 95 %).
    case nearLimit(window: String, percent: Int)
    /// A window that was nearly used up started over.
    case renewed(window: String)
}

public enum UsageAlerts {
    public static let thresholds = [80, 95]
    /// Below this after being near the limit counts as renewed.
    static let renewedBelow = 20.0

    /// Compares two readings of the same provider. Only crossings upward alert, once each.
    public static func changes(from old: ProviderUsage?, to new: ProviderUsage) -> [UsageAlert] {
        guard let old else { return [] }
        var alerts: [UsageAlert] = []
        for window in new.windows {
            guard let before = old.windows.first(where: { $0.label == window.label }) else { continue }
            let crossed = thresholds.filter { Double($0) > before.usedPercent && Double($0) <= window.usedPercent }
            if let highest = crossed.max() {
                alerts.append(.nearLimit(window: window.label, percent: highest))
            } else if before.usedPercent >= Double(thresholds[0]), window.usedPercent < renewedBelow,
                      before.resetsAt.map({ $0 <= new.fetchedAt.addingTimeInterval(120) }) ?? true {
                // Only when the window was due to reset: a glitchy zero mid-window isn't a renewal.
                alerts.append(.renewed(window: window.label))
            }
        }
        return alerts
    }
}
