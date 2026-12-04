import Foundation

public enum Formatters {
    /// "2 h 10 min" until `date`.
    public static func countdown(to date: Date, from now: Date = Date()) -> String {
        let seconds = Int(date.timeIntervalSince(now))
        guard seconds > 0 else { return String(localized: "ahora", bundle: .main) }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 { return String(localized: "\(days) d \(hours) h", bundle: .main) }
        if hours > 0 { return String(localized: "\(hours) h \(minutes) min", bundle: .main) }
        return String(localized: "\(max(minutes, 1)) min", bundle: .main)
    }

    /// "3:05" or "1:02:05".
    public static func clock(_ time: TimeInterval) -> String {
        let total = time.isFinite ? max(0, Int(time)) : 0
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }

    /// How long something has been running: "recién", "5 min", "1 h 5 min".
    public static func elapsed(_ time: TimeInterval) -> String {
        let minutes = Int(time) / 60
        if minutes < 1 { return String(localized: "recién", bundle: .main) }
        if minutes < 60 { return String(localized: "\(minutes) min", bundle: .main) }
        return String(localized: "\(minutes / 60) h \(minutes % 60) min", bundle: .main)
    }
}
