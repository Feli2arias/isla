import Foundation
import IslaCore

/// What hooks have said about one agent session, newest first wins.
struct HookSessionState: Equatable {
    let agent: String
    let sessionID: String
    var ancestors: [pid_t]
    var cwd: String
    var environment: [String: String]
    var activity: AgentActivity
    var action: AgentAction?
    /// The last prompt the person sent.
    var prompt: String?
    /// The agent's last message (on stop or notification).
    var lastMessage: String?
    var failed = false
    /// The person stopped the turn (Esc): it went idle but didn't "finish".
    var interrupted = false
    var subagents = 0
    var updatedAt: Date
}

/// A blocking hook waiting for the person: a permission request or a question.
struct PendingApproval: Identifiable {
    let id: String
    let envelope: HookEnvelope
    let signal: HookSignal
    let request: ApprovalRequest
    var kind: AgentKind { AgentKind(rawValue: envelope.agent) ?? .claude }
    var project: String { AgentClassifier.projectName(cwd: envelope.context.cwd) ?? (envelope.context.cwd as NSString).lastPathComponent }
    let responder: HookResponder
    let receivedAt: Date
}

/// Receives every hook call, keeps per-session state and holds blocking calls until answered.
@MainActor
@Observable
final class HookCenter {
    /// How long a hook's word beats the scanner's guess; after that both must agree.
    static let authority: TimeInterval = 90
    /// A waiting session stays "needs you" this long without news.
    static let waitingAuthority: TimeInterval = 600

    private(set) var states: [String: HookSessionState] = [:]
    private(set) var approvals: [PendingApproval] = []
    /// When false (no notch UI for approvals yet, or turned off), blocking calls pass straight through.
    var handlesApprovals = false

    /// Something changed: the monitor should rescan now instead of waiting for its timer.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let server = HookServer()
    @ObservationIgnored private var recentDigests: [String: Date] = [:]
    /// "Siempre en esta sesión" for agents that can't store the rule themselves (Codex).
    @ObservationIgnored private var sessionAllows: Set<String> = []

    func start() {
        #if DEBUG
        // Test hook: `notifyutil`-style distributed notification answers the first card.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.feli24a.isla.debug.decide"), object: nil, queue: .main) { [weak self] note in
            let choice = note.object as? String ?? ""
            MainActor.assumeIsolated {
                guard let self, let first = self.approvals.first else { return }
                switch choice {
                case "allow": self.decide(first, .allow)
                case "always": self.decide(first, .allowAlways)
                case "deny": self.decide(first, .deny(reason: nil))
                default:
                    if let option = first.request.questions.first?.options.first, let question = first.request.questions.first {
                        self.decide(first, .answer([question.text: option.label]))
                    }
                }
            }
        }
        #endif
        server.onEvent = { [weak self] envelope, responder in self?.receive(envelope, responder: responder) }
        server.onAbandoned = { [weak self] id in self?.drop(approval: id) }
        server.start()
    }

    func stop() {
        approvals.forEach { $0.responder.passThrough() }
        approvals.removeAll()
        server.stop()
    }

    /// Latest hook state for an agent process: matched through the hook's process lineage, or —
    /// when hooks run in a shared daemon (Codex, OpenCode 2) — by agent and folder, if unambiguous.
    func state(forAgentPID pid: pid_t, kind: AgentKind, cwd: String?, now: Date = Date()) -> HookSessionState? {
        var match = states.values
            .filter { $0.ancestors.contains(pid) }
            .max { $0.updatedAt < $1.updatedAt }
        if match == nil, let cwd {
            let sameFolder = states.values.filter { $0.agent == kind.rawValue && $0.cwd == cwd }
            let byLineage = Set(states.values.flatMap(\.ancestors))
            if sameFolder.count == 1, !byLineage.contains(pid) { match = sameFolder.first }
        }
        guard let match else { return nil }
        let waiting = match.activity == .needsYou
        let limit = waiting ? Self.waitingAuthority : Self.authority
        let pending = approvals.contains { $0.envelope.agent == match.agent && $0.signal.sessionID == match.sessionID }
        return pending || now.timeIntervalSince(match.updatedAt) < limit ? match : nil
    }

    func approvals(forAgentPID pid: pid_t) -> [PendingApproval] {
        approvals.filter { $0.envelope.context.ancestors.contains(pid) }
    }

    /// Answers with the person's choice; agents Isla can't answer for fall back to their own prompt.
    func decide(_ approval: PendingApproval, _ decision: ApprovalDecision) {
        if decision == .allowAlways {
            sessionAllows.insert(HookPolicy.alwaysKey(agent: approval.envelope.agent, session: Self.sessionKey(approval.signal, approval.envelope), request: approval.request))
        }
        let reply = HookReplies.reply(to: approval.envelope, request: approval.request, decision: decision) ?? .passThrough(id: approval.id)
        answer(approval, with: reply)
    }

    func answer(_ approval: PendingApproval, with reply: HookReply) {
        approval.responder.reply(reply)
        drop(approval: approval.id)
    }

    /// Let the agent show its own prompt instead (the person wants to answer in the terminal).
    func handBack(_ approval: PendingApproval) {
        answer(approval, with: .passThrough(id: approval.id))
    }

    /// Snapshots only: show sample requests without a live agent.
    func replaceApprovalsForSnapshot(_ samples: [PendingApproval]) {
        approvals = samples
    }

    // MARK: Receiving

    private func receive(_ incoming: HookEnvelope, responder: HookResponder?) {
        var envelope = incoming
        envelope.agent = HookPolicy.agent(of: incoming)
        // Cursor also runs Claude's hooks: the same call can arrive twice.
        let digest = HookPolicy.digest(envelope)
        let now = Date()
        recentDigests = recentDigests.filter { now.timeIntervalSince($0.value) < 5 }
        if recentDigests[digest] != nil, envelope.agent == "cursor" {
            responder?.passThrough()
            return
        }
        recentDigests[digest] = now

        let signal = HookInterpreter.signal(event: envelope.event, payload: envelope.payload)
        settleAnsweredElsewhere(by: envelope)
        update(with: signal, from: envelope)
        if let responder { hold(envelope, signal: signal, responder: responder) }
        onChange?()
    }

    /// Keeps a blocking call open for the notch, or lets it through right away.
    private func hold(_ envelope: HookEnvelope, signal: HookSignal, responder: HookResponder) {
        guard handlesApprovals, HookPolicy.canAnswer(agent: envelope.agent, event: envelope.event) else {
            responder.passThrough()
            return
        }
        // The helper may already be gone (answered in the terminal in the meantime).
        guard !responder.isFinished else { return }
        let approval = PendingApproval(id: envelope.id, envelope: envelope, signal: signal, request: ApprovalRequest(payload: envelope.payload), responder: responder, receivedAt: Date())
        if !approval.request.isQuestion, !approval.request.isPlan, !approval.request.isClipped,
           sessionAllows.contains(HookPolicy.alwaysKey(agent: envelope.agent, session: Self.sessionKey(signal, envelope), request: approval.request)) {
            responder.reply(HookReplies.reply(to: envelope, request: approval.request, decision: .allow) ?? .passThrough(id: envelope.id))
            return
        }
        approvals.append(approval)
    }

    /// The person answered in the terminal: drop the card (never answer it on a guess).
    private func settleAnsweredElsewhere(by envelope: HookEnvelope) {
        approvals.filter { HookPolicy.settledElsewhere(pending: $0.envelope, by: envelope) }
            .forEach { answer($0, with: .passThrough(id: $0.id)) }
    }

    private func update(with signal: HookSignal, from envelope: HookEnvelope) {
        let sessionID = Self.sessionKey(signal, envelope)
        let key = "\(envelope.agent)|\(sessionID)"
        if signal.phase == .sessionEnd {
            states[key] = nil
            sessionAllows = sessionAllows.filter { !$0.hasPrefix(key + "|") }
            return
        }
        var state = states[key] ?? HookSessionState(
            agent: envelope.agent, sessionID: sessionID, ancestors: envelope.context.ancestors,
            cwd: envelope.context.cwd, environment: envelope.context.environment,
            activity: .idle, updatedAt: Date()
        )
        if !envelope.context.ancestors.isEmpty { state.ancestors = envelope.context.ancestors }
        state.environment.merge(envelope.context.environment) { _, new in new }
        state.updatedAt = Date()
        // A subagent finishing isn't the session finishing.
        let fromSubagent = HookPolicy.subagent(of: envelope.payload) != nil
        if let activity = signal.activity, !(fromSubagent && activity == .idle) {
            state.activity = activity
            state.failed = signal.failed
            state.interrupted = signal.phase == .interrupted
        }
        if let action = signal.action { state.action = action }
        if state.activity == .idle { state.action = nil }
        switch signal.phase {
        case .prompt: state.prompt = signal.text ?? state.prompt
        case .turnEnd, .turnFailed, .notification: state.lastMessage = signal.text ?? state.lastMessage
        case .subagentStart: state.subagents += 1
        case .subagentEnd: state.subagents = max(0, state.subagents - 1)
        default: break
        }
        states[key] = state
        prune()
    }

    /// The session a hook belongs to; without an id, its parent process stands in.
    static func sessionKey(_ signal: HookSignal, _ envelope: HookEnvelope) -> String {
        signal.sessionID ?? "pid-\(envelope.context.parentPID)"
    }

    private func drop(approval id: String) {
        approvals.removeAll { $0.id == id }
        onChange?()
    }

    /// Forget sessions nobody has heard from in a day.
    private func prune() {
        let cutoff = Date().addingTimeInterval(-86_400)
        states = states.filter { $0.value.updatedAt > cutoff }
    }
}
