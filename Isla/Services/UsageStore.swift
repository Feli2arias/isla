import Foundation
import IslaCore

enum UsageState: Equatable {
    case loading
    case loaded(ProviderUsage)
    case failed(String)
}

/// Claude and Codex plan usage, refreshed every few minutes.
@MainActor
@Observable
final class UsageStore {
    private static let interval: TimeInterval = 300
    private static let staleAfter: TimeInterval = 90

    var claude: UsageState = .loading
    var codex: UsageState = .loading
    var isRefreshing = false

    /// Plan-limit heads-ups: provider name ("Claude"/"Codex") and what happened.
    @ObservationIgnored var onAlert: ((String, UsageAlert) -> Void)?
    @ObservationIgnored private var lastRefresh: Date?
    @ObservationIgnored private var timer: Timer?

    func start() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer?.tolerance = 30
    }

    func refreshIfStale() {
        guard let lastRefresh else { return refresh() }
        if Date().timeIntervalSince(lastRefresh) > Self.staleAfter { refresh() }
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        lastRefresh = Date()
        Task {
            async let claudeResult = ClaudeUsageClient.fetch()
            async let codexResult = CodexUsageClient.fetch()
            let (newClaude, newCodex) = await (claudeResult, codexResult)
            alert("Claude", old: claude, new: newClaude)
            alert("Codex", old: codex, new: newCodex)
            claude = Self.merge(old: claude, new: newClaude)
            codex = Self.merge(old: codex, new: newCodex)
            isRefreshing = false
        }
    }

    private func alert(_ provider: String, old: UsageState, new: UsageState) {
        guard case let .loaded(before) = old, case let .loaded(after) = new else { return }
        for change in UsageAlerts.changes(from: before, to: after) { onAlert?(provider, change) }
    }

    /// Keep showing the last good numbers when a refresh fails.
    private static func merge(old: UsageState, new: UsageState) -> UsageState {
        if case .failed = new, case .loaded = old { return old }
        return new
    }
}

/// Same request CodexBar makes: the OAuth token Claude Code already keeps in the Keychain.
enum ClaudeUsageClient {
    private static let endpoint = "https://api.anthropic.com/api/oauth/usage"

    static func fetch() async -> UsageState {
        guard let credentials = await readCredentials() else {
            return .failed(String(localized: "Iniciá sesión en Claude Code"))
        }
        if credentials.isExpired { return .failed(String(localized: "Abrí Claude Code para renovar la sesión")) }
        let version = await cliVersion()
        for (url, agent) in [
            (endpoint + "?cedar_ember=1", "claude-cli/\(version) (external, cli)"),
            (endpoint, "claude-code/\(version)"),
        ] {
            guard let url = URL(string: url) else { continue }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Bearer \(credentials.accessToken)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let status = (response as? HTTPURLResponse)?.statusCode else {
                return .failed(String(localized: "Sin conexión"))
            }
            switch status {
            case 200:
                guard let usage = try? ClaudeUsageParser.parse(data) else { return .failed(String(localized: "Respuesta inesperada")) }
                return .loaded(ProviderUsage(windows: usage.windows, plan: credentials.subscriptionType, fetchedAt: usage.fetchedAt))
            case 401: return .failed(String(localized: "Abrí Claude Code para renovar la sesión"))
            case 429: return .failed(String(localized: "Muchas consultas, reintento luego"))
            case 400, 403: continue
            default: return .failed(String(localized: "Error \(status)"))
            }
        }
        return .failed(String(localized: "Tu cuenta no informa el uso"))
    }

    private static func readCredentials() async -> ClaudeCredentials? {
        if let result = await CommandRunner.run("/usr/bin/security", ["find-generic-password", "-s", "Claude Code-credentials", "-w"], timeout: 30),
           result.status == 0,
           let credentials = ClaudeCredentials.parse(result.output) {
            return credentials
        }
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/.credentials.json")
        return (try? Data(contentsOf: file)).flatMap(ClaudeCredentials.parse)
    }

    private static func cliVersion() async -> String {
        let home = NSHomeDirectory()
        guard let claude = CommandRunner.firstExecutable(["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]),
              let result = await CommandRunner.run(claude, ["--version"], timeout: 10),
              let text = String(data: result.output, encoding: .utf8),
              let version = text.split(separator: " ").first, version.first?.isNumber == true else {
            return "2.1.0"
        }
        return String(version)
    }
}

/// Asks `codex app-server` for rate limits over its JSON-lines protocol.
enum CodexUsageClient {
    static func fetch() async -> UsageState {
        let home = NSHomeDirectory()
        guard let codex = CommandRunner.firstExecutable([
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
        ]) else {
            return .failed(String(localized: "Codex no está instalado"))
        }
        return await CodexRPCSession(executable: codex).run()
    }
}

private final class CodexRPCSession: @unchecked Sendable {
    private static let timeout: TimeInterval = 25
    private static let rateLimitsID = 2

    private let executable: String
    private let lock = NSLock()
    private var buffer = Data()
    private var finished = false
    private var process: Process?
    private var input: FileHandle?
    private var continuation: CheckedContinuation<UsageState, Never>?

    init(executable: String) {
        self.executable = executable
    }

    func run() async -> UsageState {
        await withCheckedContinuation { continuation in
            lock.withLock { self.continuation = continuation }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["-s", "read-only", "-a", "never", "app-server"]
            process.environment = CommandRunner.environment()
            let inputPipe = Pipe()
            let outputPipe = Pipe()
            process.standardInput = inputPipe
            process.standardOutput = outputPipe
            process.standardError = FileHandle.nullDevice
            outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    self?.finish(.failed(String(localized: "Codex se cerró sin responder")))
                } else {
                    self?.consume(chunk)
                }
            }
            lock.withLock {
                self.process = process
                self.input = inputPipe.fileHandleForWriting
            }
            do {
                try process.run()
            } catch {
                finish(.failed(String(localized: "No pude abrir Codex")))
                return
            }
            send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"isla","version":"0.1"}}}"#)
            DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout) { [weak self] in
                self?.finish(.failed(String(localized: "Codex tardó demasiado")))
            }
        }
    }

    private func consume(_ chunk: Data) {
        let lines: [Data] = lock.withLock {
            buffer.append(chunk)
            var complete: [Data] = []
            while let newline = buffer.firstIndex(of: 0x0A) {
                complete.append(buffer[buffer.startIndex..<newline])
                buffer.removeSubrange(buffer.startIndex...newline)
            }
            return complete
        }
        for line in lines where !line.isEmpty {
            if Self.isInitializeReply(line) {
                send(#"{"method":"initialized","params":{}}"#)
                send(#"{"id":2,"method":"account/rateLimits/read","params":{}}"#)
            } else if let usage = CodexRateLimitParser.parse(line: line, expectedID: Self.rateLimitsID) {
                finish(.loaded(usage))
            } else if let message = CodexRateLimitParser.errorMessage(line: line, expectedID: Self.rateLimitsID) {
                finish(.failed(message))
            }
        }
    }

    private static func isInitializeReply(_ line: Data) -> Bool {
        struct Reply: Decodable { let id: Int? }
        return (try? JSONDecoder().decode(Reply.self, from: line))?.id == 1
    }

    private func send(_ message: String) {
        let handle = lock.withLock { input }
        try? handle?.write(contentsOf: Data((message + "\n").utf8))
    }

    private func finish(_ state: UsageState) {
        let pending: (CheckedContinuation<UsageState, Never>?, Process?) = lock.withLock {
            guard !finished else { return (nil, nil) }
            finished = true
            defer { continuation = nil }
            return (continuation, process)
        }
        guard let continuation = pending.0 else { return }
        if let process = pending.1 {
            (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            CommandRunner.killLater(process)
        }
        continuation.resume(returning: state)
    }
}
