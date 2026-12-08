import Foundation
import IslaCore

struct AgentSession: Identifiable, Equatable, Sendable {
    let id: pid_t
    let kind: AgentKind
    let project: String
    var title: String? = nil
    let startedAt: Date
    let isBackgroundServer: Bool
    var activity: AgentActivity
    /// What it's doing right now (last tool call), when known.
    var action: AgentAction? = nil
    /// Parent processes, nearest first: used to find the app window it runs in.
    var ancestors: [pid_t] = []
    /// The agent's working folder, when known.
    var cwd: String? = nil
}

/// Watches running coding agents (Claude Code, Codex, Gemini CLI, OpenCode…) and decides whether each is working.
@MainActor
@Observable
final class AgentMonitor {
    private static let busyInterval: TimeInterval = 2
    private static let quietInterval: TimeInterval = 5
    /// Consecutive idle scans before a working agent counts as finished.
    private static let idleScansToFinish = 2
    private static let minimumWorkToNotify: TimeInterval = 8
    /// Agents followed by CPU only: a quiet moment (waiting on the model) isn't the end of a turn.
    private static let cpuHold: TimeInterval = 15
    /// …and the start-up burst of a CLI isn't work.
    private static let cpuWarmUp: TimeInterval = 8
    /// CPU-only agents must have been busy this long for a "finished" alert.
    private static let cpuMinimumWork: TimeInterval = 15

    var sessions: [AgentSession] = []
    var workingCount: Int { sessions.filter { $0.activity == .working }.count }
    var needsYouCount: Int { sessions.filter { $0.activity == .needsYou }.count }
    /// Working or waiting on the person: the turn isn't over.
    var busyCount: Int { sessions.filter { $0.activity != .idle }.count }

    @ObservationIgnored var onFinished: ((AgentSession) -> Void)?
    /// A session just stopped to ask for permission or a reply.
    @ObservationIgnored var onNeedsYou: ((AgentSession) -> Void)?
    /// What the agent's own hooks last said about a process, when they are fresh enough to trust.
    @ObservationIgnored var hookState: ((pid_t, AgentKind, String?) -> HookSessionState?)?
    @ObservationIgnored private var previousCPU: [pid_t: UInt64] = [:]
    @ObservationIgnored private var previousDate = Date()
    @ObservationIgnored private var idleStreak: [pid_t: Int] = [:]
    @ObservationIgnored private var workingSince: [pid_t: Date] = [:]
    /// Consecutive scans that looked like "needs you"; one alone could be a tool starting up.
    @ObservationIgnored private var waitingStreak: [pid_t: Int] = [:]
    /// Last scan a CPU-only agent was busy.
    @ObservationIgnored private var lastBusy: [pid_t: Date] = [:]
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var isScanning = false

    func start() {
        tick()
    }

    /// A hook just reported something: rescan now rather than at the next timer.
    func refresh() {
        tick()
    }

    /// Scan often while something is working, slower when everything is quiet.
    private func scheduleNext() {
        timer?.invalidate()
        let interval = busyCount > 0 ? Self.busyInterval : Self.quietInterval
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer?.tolerance = interval * 0.1
    }

    private func tick() {
        guard !isScanning else { return }
        isScanning = true
        let previous = previousCPU
        let since = previousDate
        let ownPID = getpid()
        Task.detached(priority: .utility) { [weak self] in
            let result = AgentScanner.scan(previousCPU: previous, since: since, ownPID: ownPID)
            await self?.apply(result)
        }
    }

    private func apply(_ result: AgentScanner.Result) {
        isScanning = false
        previousCPU = result.cpu
        previousDate = result.date
        let now = result.date
        var next: [AgentSession] = []
        for raw in result.agents {
            let before = sessions.first { $0.id == raw.pid }?.activity
            let wasWorking = before == .working || before == .needsYou
            var activity = raw.kind.readsTranscript ? raw.activity : smoothedCPUActivity(raw, now: now)
            let hook = hookState?(raw.pid, raw.kind, raw.cwd)
            if let hook {
                // The agent said so itself: no smoothing, no streaks.
                activity = hook.activity
                waitingStreak[raw.pid] = 0
                idleStreak[raw.pid] = 0
                if activity != .idle {
                    if workingSince[raw.pid] == nil { workingSince[raw.pid] = now }
                } else if wasWorking, hook.interrupted {
                    workingSince[raw.pid] = nil
                } else if wasWorking {
                    finish(pid: raw.pid, kind: raw.kind, project: raw.project, startedAt: raw.startedAt, isServer: raw.isBackgroundServer, at: now, exact: true)
                }
            } else if activity == .needsYou {
                let streak = (waitingStreak[raw.pid] ?? 0) + 1
                waitingStreak[raw.pid] = streak
                if streak < 2, before != .needsYou { activity = .working }
            } else {
                waitingStreak[raw.pid] = 0
            }
            if hook != nil {
                // Handled above.
            } else if activity == .needsYou {
                idleStreak[raw.pid] = 0
                if workingSince[raw.pid] == nil { workingSince[raw.pid] = now }
            } else if activity == .working {
                idleStreak[raw.pid] = 0
                if workingSince[raw.pid] == nil { workingSince[raw.pid] = now }
            } else if wasWorking {
                let streak = (idleStreak[raw.pid] ?? 0) + 1
                idleStreak[raw.pid] = streak
                if streak < Self.idleScansToFinish {
                    activity = before ?? .working
                } else if before == .needsYou {
                    // Answered "no" or interrupted at the prompt: the turn didn't really finish.
                    workingSince[raw.pid] = nil
                } else {
                    finish(pid: raw.pid, kind: raw.kind, project: raw.project, startedAt: raw.startedAt, isServer: raw.isBackgroundServer, at: now)
                }
            }
            if raw.isBackgroundServer, activity == .idle { continue }
            let session = AgentSession(id: raw.pid, kind: raw.kind, project: raw.project, title: raw.title ?? hook?.prompt, startedAt: raw.startedAt, isBackgroundServer: raw.isBackgroundServer, activity: activity, action: activity == .idle ? nil : (hook?.action ?? raw.action), ancestors: raw.ancestors, cwd: raw.cwd)
            if activity == .needsYou, before != .needsYou { onNeedsYou?(session) }
            next.append(session)
        }
        // Agents that exited while working also count as finished.
        let alive = Set(result.agents.map(\.pid))
        for gone in sessions where !alive.contains(gone.id) && gone.activity == .working {
            finish(pid: gone.id, kind: gone.kind, project: gone.project, startedAt: gone.startedAt, isServer: gone.isBackgroundServer, at: now)
        }
        idleStreak = idleStreak.filter { alive.contains($0.key) }
        workingSince = workingSince.filter { alive.contains($0.key) }
        waitingStreak = waitingStreak.filter { alive.contains($0.key) }
        lastBusy = lastBusy.filter { alive.contains($0.key) }
        next.sort { lhs, rhs in
            if lhs.activity != rhs.activity { return Self.rank(lhs.activity) < Self.rank(rhs.activity) }
            return lhs.startedAt > rhs.startedAt
        }
        if next != sessions { sessions = next }
        scheduleNext()
    }

    private func smoothedCPUActivity(_ raw: AgentScanner.RawAgent, now: Date) -> AgentActivity {
        if raw.activity == .working, now.timeIntervalSince(raw.startedAt) > Self.cpuWarmUp { lastBusy[raw.pid] = now }
        guard let last = lastBusy[raw.pid], now.timeIntervalSince(last) < Self.cpuHold else { return .idle }
        return .working
    }

    private static func rank(_ activity: AgentActivity) -> Int {
        switch activity {
        case .needsYou: 0
        case .working: 1
        case .idle: 2
        }
    }

    /// `exact`: the agent's own hook said the turn ended, so CPU heuristics don't apply.
    private func finish(pid: pid_t, kind: AgentKind, project: String, startedAt: Date, isServer: Bool, at now: Date, exact: Bool = false) {
        defer { workingSince[pid] = nil; idleStreak[pid] = 0 }
        guard let since = workingSince[pid] else { return }
        if kind.readsTranscript || exact {
            guard now.timeIntervalSince(since) >= Self.minimumWorkToNotify else { return }
        } else {
            guard let last = lastBusy[pid], last.timeIntervalSince(since) >= Self.cpuMinimumWork else { return }
        }
        onFinished?(AgentSession(id: pid, kind: kind, project: project, startedAt: startedAt, isBackgroundServer: isServer, activity: .idle))
    }
}

/// The slow part (walking every process) runs off the main thread.
enum AgentScanner {
    struct RawAgent: Sendable {
        let pid: pid_t
        let kind: AgentKind
        let project: String
        let title: String?
        let startedAt: Date
        let isBackgroundServer: Bool
        let activity: AgentActivity
        let action: AgentAction?
        let ancestors: [pid_t]
        let cwd: String?
    }

    struct Result: Sendable {
        let agents: [RawAgent]
        let cpu: [pid_t: UInt64]
        let date: Date
    }

    static func scan(previousCPU: [pid_t: UInt64], since: Date, ownPID: pid_t) -> Result {
        let now = Date()
        let all = ProcessInspector.allBasics()
        let byPID = Dictionary(all.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        var children: [pid_t: [pid_t]] = [:]
        for process in all { children[process.parent, default: []].append(process.pid) }

        // Only processes whose short name could be an agent get the (slower) path lookup.
        var kinds: [pid_t: AgentKind] = [:]
        for process in all where AgentClassifier.mightBeAgent(process.name) {
            let path = ProcessInspector.path(process.pid)
            let runtime = AgentClassifier.isRuntime(process.name) || AgentClassifier.isRuntime((path as NSString).lastPathComponent)
            let arguments = runtime ? ProcessInspector.arguments(process.pid) : []
            if let kind = AgentClassifier.kind(name: process.name, path: path, arguments: arguments) {
                kinds[process.pid] = kind
            }
        }

        func lineage(of pid: pid_t) -> [pid_t] {
            var result: [pid_t] = []
            var current = byPID[pid]?.parent ?? 0
            while current > 1, let process = byPID[current], result.count < 32 {
                result.append(current)
                current = process.parent
            }
            return result
        }

        func subtree(_ pid: pid_t, depth: Int = 0) -> [pid_t] {
            guard depth < 6 else { return [pid] }
            return [pid] + (children[pid] ?? []).flatMap { subtree($0, depth: depth + 1) }
        }

        let seconds = max(now.timeIntervalSince(since), 0.5)
        var cpu: [pid_t: UInt64] = [:]
        let codexRunning = kinds.values.contains(.codex)
        let codexRollouts = codexRunning ? Self.codexRollouts(now: now) : []
        let codexTranscript = codexRollouts.max { $0.file.modified < $1.file.modified }?.file
        func codexSummary(_ file: TranscriptFile) -> TranscriptSummary {
            TranscriptCache.shared.summary(of: file) { lines in
                TranscriptSummary(state: TranscriptState.codex(tail: lines), title: nil, insight: AgentInsight.codex(tail: lines))
            }
        }
        let newestCodexState = codexTranscript.flatMap { Self.state(codexSummary($0).state, modified: $0.modified, now: now) }
        let codexCLIs = kinds.filter { $0.value == .codex && !ProcessInspector.arguments($0.key).contains("app-server") }.count
        var agents: [RawAgent] = []
        // Sessions named in their arguments (--resume/--session-id) claim their file first, so a
        // sibling session in the same folder never borrows it.
        var claimed = Set<URL>()
        var registry: [pid_t: ClaudeSessionInfo] = [:]
        for (pid, kind) in kinds where kind == .claude {
            registry[pid] = ClaudeSessionInfo.read(pid: pid)
        }
        func claudeArguments(_ pid: pid_t) -> [String] {
            let arguments = ProcessInspector.arguments(pid)
            // Claude Code's own registry names the session even when the arguments don't.
            // It also follows /clear and /resume, which the launch arguments don't.
            if let id = registry[pid]?.sessionId {
                return arguments.filter { !$0.hasPrefix("--resume") && !$0.hasPrefix("--session-id") } + ["--session-id", id]
            }
            return arguments
        }
        for (pid, kind) in kinds where kind == .claude {
            let arguments = claudeArguments(pid)
            if TranscriptState.sessionID(arguments: arguments) != nil,
               let file = claudeTranscript(cwd: ProcessInspector.workingDirectory(pid), arguments: arguments, startedAt: byPID[pid]?.startedAt ?? now, claimed: []) {
                claimed.insert(file.url)
            }
        }
        // Oldest first, so sessions without an ID map to transcripts the same way every scan.
        let ordered = kinds.sorted { (byPID[$0.key]?.startedAt ?? now) < (byPID[$1.key]?.startedAt ?? now) }
        for (pid, kind) in ordered {
            let ancestors = lineage(of: pid)
            // Skip our own helpers (the usage reader) and nested copies of the same agent.
            if ancestors.contains(ownPID) || ancestors.contains(where: { kinds[$0] == kind }) { continue }
            guard let process = byPID[pid] else { continue }

            var percent = 0.0
            for member in subtree(pid) {
                guard let nanos = ProcessInspector.cpuNanos(member) else { continue }
                cpu[member] = nanos
                if let before = previousCPU[member], nanos >= before {
                    percent += Double(nanos - before) / (seconds * 1_000_000_000) * 100
                }
            }

            let arguments = kind == .claude ? claudeArguments(pid) : ProcessInspector.arguments(pid)
            let isServer = arguments.contains("app-server") || arguments.contains("mcp-server")
            let cwd = ProcessInspector.workingDirectory(pid)
            // The transcript says exactly whether a turn is running; CPU is only a fallback.
            var transcriptState: AgentActivity?
            var title: String?
            var insight: TranscriptInsight?
            var lastWrite: Date?
            switch kind {
            case .claude:
                if let file = claudeTranscript(cwd: cwd, arguments: arguments, startedAt: process.startedAt, claimed: claimed) {
                    if TranscriptState.sessionID(arguments: arguments) == nil { claimed.insert(file.url) }
                    let summary = TranscriptCache.shared.summary(of: file) { lines in
                        TranscriptSummary(state: TranscriptState.claude(tail: lines), title: TranscriptState.claudeTitle(tail: lines), insight: AgentInsight.claude(tail: lines))
                    }
                    transcriptState = summary.state
                    title = summary.title
                    insight = summary.insight
                    lastWrite = file.modified
                }
            case .gemini, .opencode, .cursor, .aider, .amp, .copilot, .goose, .crush, .qwen, .droid:
                // No transcript Isla can read: CPU decides (smoothed in AgentMonitor).
                break
            case .codex:
                // The rollout started in this folder; with a single Codex running, the newest one.
                let own = codexRollouts.filter { $0.cwd == cwd }.max { $0.file.modified < $1.file.modified }?.file
                    ?? (codexCLIs <= 1 ? codexTranscript : nil)
                if let own {
                    let summary = codexSummary(own)
                    transcriptState = summary.state
                    insight = summary.insight
                    lastWrite = own.modified
                }
                if isServer {
                    // Apps (T3 Code, Codex.app) start short-lived app-servers just to check things.
                    // Count one as working only if it has lived a while and a Codex conversation
                    // is being written right now; otherwise it's idle (and hidden).
                    let settled = now.timeIntervalSince(process.startedAt) > 20
                    let fresh = codexTranscript.map { now.timeIntervalSince($0.modified) < 60 } ?? false
                    transcriptState = settled && fresh && newestCodexState == .working ? .working : .idle
                    insight = nil
                }
            }
            if kind == .claude, registry[pid]?.isWaitingForPerson == true, transcriptState != .idle {
                transcriptState = .needsYou
            } else if transcriptState == .working, let insight, let lastWrite {
                let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash"]
                let hasShellChild = (children[pid] ?? []).contains { shells.contains(byPID[$0]?.name ?? "") }
                if AgentInsight.needsPerson(insight, secondsSinceWrite: now.timeIntervalSince(lastWrite), cpuPercent: percent, hasShellChild: hasShellChild) {
                    transcriptState = .needsYou
                }
            }
            // A turn with no writes for a long time is over (crash, closed terminal), unless it's
            // sitting on a prompt: that one is still waiting for you.
            if transcriptState == .working, let lastWrite {
                transcriptState = Self.state(.working, modified: lastWrite, now: now)
            }
            let host = isServer ? hostAppName(ancestors: ancestors) : nil
            let fallback = isServer ? (host ?? "\(kind.displayName) app") : "Terminal"
            agents.append(RawAgent(
                pid: pid,
                kind: kind,
                project: AgentClassifier.projectName(cwd: cwd) ?? fallback,
                title: title,
                startedAt: process.startedAt,
                isBackgroundServer: isServer,
                activity: transcriptState ?? AgentClassifier.activity(cpuPercent: percent, secondsSinceWrite: nil),
                action: insight?.action,
                ancestors: ancestors,
                cwd: cwd
            ))
        }
        return Result(agents: agents, cpu: cpu, date: now)
    }

    /// The app that launched a background server, e.g. "T3 Code (Beta)" or "Codex".
    private static func hostAppName(ancestors: [pid_t]) -> String? {
        for pid in ancestors {
            let path = ProcessInspector.path(pid)
            guard let range = path.range(of: ".app/") else { continue }
            return URL(fileURLWithPath: String(path[..<range.lowerBound])).lastPathComponent
        }
        return nil
    }

    private static func claudeProjectFolder(for cwd: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".claude/projects", directoryHint: .isDirectory)
            .appending(path: AgentClassifier.claudeProjectFolder(for: cwd), directoryHint: .isDirectory)
    }

    private static func codexSessionsFolder(for date: Date) -> URL {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d/%02d/%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/sessions/\(day)", directoryHint: .isDirectory)
    }

    /// Today's and yesterday's Codex rollouts with the folder each one started in.
    private static func codexRollouts(now: Date) -> [(file: TranscriptFile, cwd: String?)] {
        [now, now.addingTimeInterval(-86_400)].flatMap { day in
            files(in: codexSessionsFolder(for: day))
                .filter { now.timeIntervalSince($0.file.modified) < 86_400 }
                .map { ($0.file, CodexRolloutCWD.shared.cwd(of: $0.file.url)) }
        }
    }

    struct TranscriptFile {
        let url: URL
        let modified: Date
    }

    /// A turn with no writes for this long is treated as over (crash, closed terminal).
    private static let staleAfter: TimeInterval = 15 * 60
    private static let tailBytes = 512 * 1024

    static func state(_ state: AgentActivity?, modified: Date, now: Date) -> AgentActivity? {
        if state == .working, now.timeIntervalSince(modified) > staleAfter { return .idle }
        return state
    }

    /// The session file named in the arguments; otherwise the file this process started (created
    /// closest after it launched), or the newest one it has written to. Files claimed by other
    /// sessions are skipped.
    private static func claudeTranscript(cwd: String?, arguments: [String], startedAt: Date, claimed: Set<URL>) -> TranscriptFile? {
        let projects = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/projects", directoryHint: .isDirectory)
        if let id = TranscriptState.sessionID(arguments: arguments) {
            let folders = (cwd.map { [claudeProjectFolder(for: $0)] } ?? [])
                + ((try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil)) ?? [])
            if let url = folders.lazy.map({ $0.appending(path: "\(id).jsonl") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
                // The session is named explicitly: never mix it up with a sibling session in the same folder.
                return TranscriptFile(url: url, modified: modified(url) ?? .distantPast)
            }
        }
        guard let cwd else { return nil }
        let candidates = files(in: claudeProjectFolder(for: cwd)).filter { !claimed.contains($0.file.url) && $0.file.modified >= startedAt.addingTimeInterval(-5) }
        // A new session's file is created by its first prompt, after the process started.
        if let created = candidates.filter({ $0.created >= startedAt.addingTimeInterval(-5) }).min(by: { $0.created < $1.created }) {
            return created.file
        }
        // `claude --continue` appends to an older file.
        return candidates.max { $0.file.modified < $1.file.modified }?.file
    }

    private static func files(in folder: URL) -> [(file: TranscriptFile, created: Date)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
        return urls.filter { $0.pathExtension == "jsonl" }.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), let modified = values.contentModificationDate else { return nil }
            return (TranscriptFile(url: url, modified: modified), values.creationDate ?? modified)
        }
    }

    private static func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// Last lines of a (possibly huge) JSONL file, without the first partial line.
    static func tail(of url: URL) -> [Data] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return [] }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true).map { Data($0) }
        if start > 0, !lines.isEmpty { lines.removeFirst() }
        return lines
    }
}

/// `~/.claude/sessions/<pid>.json`: Claude Code's registry of running sessions.
struct ClaudeSessionInfo: Decodable {
    let sessionId: String?
    let status: String?

    static func read(pid: pid_t) -> ClaudeSessionInfo? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/sessions/\(pid).json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ClaudeSessionInfo.self, from: data)
    }

    /// "busy" and "idle" are the usual values; anything about waiting, permission or input
    /// means it's stopped on the person.
    var isWaitingForPerson: Bool {
        guard let status = status?.lowercased() else { return false }
        return ["wait", "permission", "input", "approval", "question"].contains { status.contains($0) }
    }
}

/// The working folder a Codex rollout was started in (its first line), read once per file.
final class CodexRolloutCWD: @unchecked Sendable {
    static let shared = CodexRolloutCWD()
    private let lock = NSLock()
    private var cache: [URL: String?] = [:]

    func cwd(of url: URL) -> String? {
        if let hit = lock.withLock({ cache[url] }) { return hit }
        struct Line: Decodable { struct Payload: Decodable { let cwd: String? }; let payload: Payload? }
        var cwd: String?
        if let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            let head = (try? handle.read(upToCount: 64 * 1024)) ?? Data()
            if let first = head.split(separator: 0x0A).first {
                cwd = (try? JSONDecoder().decode(Line.self, from: Data(first)))?.payload?.cwd
            }
        }
        lock.withLock {
            if cache.count > 256 { cache.removeAll() }
            cache[url] = cwd
        }
        return cwd
    }
}

struct TranscriptSummary {
    let state: AgentActivity?
    let title: String?
    let insight: TranscriptInsight?
}

/// Re-reads a transcript only when it changed, so idle sessions cost nothing.
final class TranscriptCache: @unchecked Sendable {
    static let shared = TranscriptCache()
    private struct Entry { let modified: Date; let size: Int; let summary: TranscriptSummary }
    private let lock = NSLock()
    private var entries: [URL: Entry] = [:]

    func summary(of file: AgentScanner.TranscriptFile, compute: ([Data]) -> TranscriptSummary) -> TranscriptSummary {
        let size = (try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        if let hit = lock.withLock({ entries[file.url] }), hit.modified == file.modified, hit.size == size {
            return hit.summary
        }
        let summary = compute(AgentScanner.tail(of: file.url))
        lock.withLock {
            if entries.count > 64 { entries.removeAll() }
            entries[file.url] = Entry(modified: file.modified, size: size, summary: summary)
        }
        return summary
    }
}
