import Foundation
import IslaCore

/// `Isla --diagnose` prints what Isla can see on this Mac (never tokens) and exits.
/// Names (projects, session titles, headphones) only show with `--verbose`.
@MainActor
enum Diagnostics {
    static func run(verbose: Bool = false) async {
        var lines: [String] = ["Isla diagnóstico"]

        async let claude = ClaudeUsageClient.fetch()
        async let codex = CodexUsageClient.fetch()
        lines.append("Claude: \(describe(await claude))")
        lines.append("Codex: \(describe(await codex))")

        let first = AgentScanner.scan(previousCPU: [:], since: Date(), ownPID: getpid())
        try? await Task.sleep(for: .seconds(2))
        let second = AgentScanner.scan(previousCPU: first.cpu, since: first.date, ownPID: getpid())
        lines.append("Agentes: \(second.agents.count)")
        for agent in second.agents {
            let place = verbose ? " en \(agent.project)\(agent.title.map { " «\($0)»" } ?? "")" : ""
            let activity = switch agent.activity {
            case .working: "trabajando"
            case .needsYou: "te necesita"
            case .idle: "en espera"
            }
            let doing = verbose ? (agent.action.map { " · " + AgentActionText.describe($0) } ?? "") : (agent.action.map { " · \($0.kind.rawValue)" } ?? "")
            lines.append("  · \(agent.kind.displayName)\(place) — \(activity)\(doing)\(agent.isBackgroundServer ? " (app)" : "")")
        }

        let connected = await AccessoryReader.connectedBluetoothNames()
        let accessories = AccessoryReader.read().filter { connected?.contains($0.name) ?? true }
        lines.append("Auriculares: " + (accessories.isEmpty ? "ninguno" : accessories.map { "\(verbose ? "\($0.name) " : "")\($0.percent)%" }.joined(separator: ", ")))
        if !verbose { lines.append("(nombres ocultos; usá --diagnose --verbose para verlos)") }
        print(lines.joined(separator: "\n"))
    }

    private static func describe(_ state: UsageState) -> String {
        switch state {
        case .loading: return "cargando"
        case let .failed(message): return "sin datos (\(message))"
        case let .loaded(usage):
            let windows = usage.windows.map { window in
                let reset = window.resetsAt.map { " · renueva en \(Formatters.countdown(to: $0))" } ?? ""
                return "\(window.label) \(Int(window.usedPercent.rounded()))%\(reset)"
            }
            return ([usage.plan ?? "?"] + windows).joined(separator: " | ")
        }
    }
}
