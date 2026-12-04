import Foundation

/// One rate-limit window (for example the 5-hour or weekly window).
public struct UsageWindow: Equatable, Sendable, Identifiable {
    public var id: String { label }
    public let label: String
    /// 0...100
    public let usedPercent: Double
    public let resetsAt: Date?

    public init(label: String, usedPercent: Double, resetsAt: Date?) {
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
    }

    public static func label(forMinutes minutes: Int?) -> String {
        switch minutes {
        case 300: String(localized: "5 h", bundle: .main)
        case 10_080: String(localized: "Semana", bundle: .main)
        case let value? where value > 0 && value % 60 == 0: String(localized: "\(value / 60) h", bundle: .main)
        case let value? where value > 0: String(localized: "\(value) min", bundle: .main)
        default: String(localized: "Uso", bundle: .main)
        }
    }
}

public struct ProviderUsage: Equatable, Sendable {
    public let windows: [UsageWindow]
    public let plan: String?
    public let fetchedAt: Date

    public init(windows: [UsageWindow], plan: String?, fetchedAt: Date = Date()) {
        self.windows = windows
        self.plan = plan
        self.fetchedAt = fetchedAt
    }
}

/// Parses `GET https://api.anthropic.com/api/oauth/usage` (same endpoint CodexBar uses).
public enum ClaudeUsageParser {
    private struct Window: Decodable {
        let utilization: Double?
        let resets_at: String?
    }

    private struct Response: Decodable {
        let five_hour: Window?
        let seven_day: Window?
        let seven_day_oauth_apps: Window?
    }

    public static func parse(_ data: Data, now: Date = Date()) throws -> ProviderUsage {
        let response = try JSONDecoder().decode(Response.self, from: data)
        let candidates: [(String, Window?)] = [
            (UsageWindow.label(forMinutes: 300), response.five_hour),
            (UsageWindow.label(forMinutes: 10_080), response.seven_day ?? response.seven_day_oauth_apps),
        ]
        let windows = candidates.compactMap { label, window -> UsageWindow? in
            guard let window, let used = window.utilization else { return nil }
            return UsageWindow(label: label, usedPercent: used, resetsAt: window.resets_at.flatMap(ISODate.parse))
        }
        return ProviderUsage(windows: windows, plan: nil, fetchedAt: now)
    }
}

/// The OAuth credentials Claude Code keeps in the Keychain item "Claude Code-credentials".
public struct ClaudeCredentials: Equatable, Sendable {
    public let accessToken: String
    public let expiresAt: Date?
    public let subscriptionType: String?

    public var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt < Date()
    }

    public static func parse(_ data: Data) -> ClaudeCredentials? {
        struct OAuth: Decodable {
            let accessToken: String?
            let expiresAt: Double?
            let subscriptionType: String?
        }
        struct Root: Decodable { let claudeAiOauth: OAuth? }
        guard let oauth = (try? JSONDecoder().decode(Root.self, from: data))?.claudeAiOauth,
              let token = oauth.accessToken, !token.isEmpty else { return nil }
        return ClaudeCredentials(
            accessToken: token,
            expiresAt: oauth.expiresAt.map { Date(timeIntervalSince1970: $0 / 1000) },
            subscriptionType: oauth.subscriptionType
        )
    }
}

/// Parses `account/rateLimits/read` replies from `codex app-server` (newline-delimited JSON).
public enum CodexRateLimitParser {
    private struct Window: Decodable {
        let usedPercent: Double
        let windowDurationMins: Int?
        let resetsAt: Double?
    }

    private struct RateLimits: Decodable {
        let primary: Window?
        let secondary: Window?
        let planType: String?
    }

    private struct Result: Decodable { let rateLimits: RateLimits }
    private struct Envelope: Decodable { let id: Int?; let result: Result? }
    private struct ErrorEnvelope: Decodable {
        struct Body: Decodable { let message: String? }
        let id: Int?
        let error: Body?
    }

    public static func parse(line: Data, expectedID: Int, now: Date = Date()) -> ProviderUsage? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: line),
              envelope.id == expectedID, let limits = envelope.result?.rateLimits else { return nil }
        let windows = [limits.primary, limits.secondary].compactMap { window -> UsageWindow? in
            guard let window else { return nil }
            return UsageWindow(
                label: UsageWindow.label(forMinutes: window.windowDurationMins),
                usedPercent: window.usedPercent,
                resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: $0) }
            )
        }
        return ProviderUsage(windows: windows, plan: limits.planType, fetchedAt: now)
    }

    public static func errorMessage(line: Data, expectedID: Int) -> String? {
        guard let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: line),
              envelope.id == expectedID, let error = envelope.error else { return nil }
        return error.message ?? String(localized: "Error desconocido", bundle: .main)
    }
}

enum ISODate {
    static func parse(_ string: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: string) { return date }
        // Drop fractional seconds of any length, e.g. ".123456".
        let trimmed = string.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return plain.date(from: trimmed)
    }
}
