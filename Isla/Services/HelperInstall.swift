import Foundation
import os

/// Keeps a copy of `isla-cli` at a fixed place, so agent hooks keep working if Isla.app moves
/// (Downloads → Applications) and fail quietly — not with "command not found" — if it's deleted.
enum HelperInstall {
    private static let log = Logger(subsystem: "com.feli24a.isla", category: "hooks")

    static var installedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/Isla/bin/isla-cli")
    }

    static var bundledURL: URL? {
        Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "isla-cli")
    }

    /// Copies the bundled helper when the installed one is missing or different. Cheap: compares sizes and dates first.
    @discardableResult
    static func refresh() -> Bool {
        let fileManager = FileManager.default
        guard let source = bundledURL, fileManager.isExecutableFile(atPath: source.path) else { return false }
        let target = installedURL
        if fileManager.contentsEqual(atPath: source.path, andPath: target.path) { return true }
        do {
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            let temporary = target.deletingLastPathComponent().appending(path: ".isla-cli-\(UUID().uuidString)")
            try fileManager.copyItem(at: source, to: temporary)
            try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
            // The person already opened Isla; its helper shouldn't trip Gatekeeper on its own.
            removexattr(temporary.path, "com.apple.quarantine", 0)
            if fileManager.fileExists(atPath: target.path) {
                _ = try fileManager.replaceItemAt(target, withItemAt: temporary)
            } else {
                try fileManager.moveItem(at: temporary, to: target)
            }
            return true
        } catch {
            log.error("couldn't install isla-cli: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
