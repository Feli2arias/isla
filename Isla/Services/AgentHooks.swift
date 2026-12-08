import Foundation
import IslaCore
import os

/// The one-click "connect your agents" switch: installs or removes Isla's hooks in each agent's
/// settings. Only ever runs when the person asks (or to fix the helper path of hooks they installed).
@MainActor
@Observable
final class AgentHooks {
    private(set) var status: [HookTarget: HookTarget.Status] = [:]
    private(set) var lastError: String?
    private static let log = Logger(subsystem: "com.feli24a.isla", category: "hooks")
    private let home = FileManager.default.homeDirectoryForCurrentUser

    private var helper: String { HelperInstall.installedURL.path }

    func refresh() {
        let version = Self.claudeVersion()
        status = Dictionary(uniqueKeysWithValues: HookTarget.allCases.map {
            ($0, $0.status(base: home, helper: helper, claudeVersion: version))
        })
    }

    /// At launch: hooks the person installed earlier get the current helper path and events.
    func repairInstalled() {
        refresh()
        for (target, state) in status where state == .outdated { install(target) }
    }

    func install(_ target: HookTarget) {
        run(target) { try $0.install(base: home, helper: helper, claudeVersion: Self.claudeVersion()) }
    }

    func uninstall(_ target: HookTarget) {
        run(target) { try $0.uninstall(base: home) }
    }

    var anyInstalled: Bool { status.values.contains { $0 == .installed || $0 == .outdated } }

    private func run(_ target: HookTarget, _ change: (HookTarget) throws -> Void) {
        do {
            try change(target)
            lastError = nil
        } catch {
            Self.log.error("hooks \(target.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            lastError = String(localized: "No pude modificar la configuración de \(target.kind.displayName). No toqué nada.")
        }
        refresh()
    }

    /// Claude Code's version from its install folder (no need to launch it).
    static func claudeVersion() -> [Int]? {
        let fileManager = FileManager.default
        let home = fileManager.homeDirectoryForCurrentUser
        let candidates = [home.appending(path: ".local/bin/claude").path, "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        for path in candidates {
            guard let resolved = try? fileManager.destinationOfSymbolicLink(atPath: path) else { continue }
            if let version = parse((resolved as NSString).lastPathComponent) { return version }
        }
        let versions = home.appending(path: ".local/share/claude/versions").path
        let names = (try? fileManager.contentsOfDirectory(atPath: versions)) ?? []
        return names.compactMap(parse).max { $0.lexicographicallyPrecedes($1) }
    }

    private static func parse(_ text: String) -> [Int]? {
        let parts = text.split(separator: ".").map { Int($0) }
        guard parts.count >= 2, parts.allSatisfy({ $0 != nil }) else { return nil }
        return parts.compactMap { $0 }
    }
}
