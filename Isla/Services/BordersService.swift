import AppKit
import SwiftUI

/// Soft colored border around the window you're using, via the free JankyBorders tool.
/// Isla writes its config with the theme colors, keeps it running at login (brew services)
/// and recolors the live borders whenever the theme or the music changes.
@MainActor
@Observable
final class BordersService {
    enum Status: Equatable {
        case off
        case installing
        case on
        case failed(String)
    }

    private(set) var status: Status = .off
    @ObservationIgnored private var lastColors: String?
    /// What the user wants right now; slow installs check it again before acting.
    @ObservationIgnored private var wanted = false

    private static let candidates = ["/opt/homebrew/bin/borders", "/usr/local/bin/borders"]
    private static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    private static var configURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/borders/bordersrc")
    }

    var isInstalled: Bool { CommandRunner.firstExecutable(Self.candidates) != nil }

    /// Turns the borders on or off to match the setting.
    func apply(enabled: Bool, colors: ThemeColors) {
        wanted = enabled
        Task { await (enabled ? turnOn(colors: colors) : turnOff()) }
    }

    /// Recolors the running borders (cheap: the running instance picks up the new arguments).
    func recolor(_ colors: ThemeColors) {
        guard status == .on, let borders = CommandRunner.firstExecutable(Self.candidates) else { return }
        let arguments = Self.colorArguments(colors)
        guard arguments.joined() != lastColors else { return }
        lastColors = arguments.joined()
        Task {
            _ = await CommandRunner.run(borders, arguments, timeout: 5)
            writeConfig(colors)
        }
    }

    private func turnOn(colors: ThemeColors) async {
        if !isInstalled {
            guard let brew = CommandRunner.firstExecutable(Self.brewCandidates) else {
                status = .failed(String(localized: "Falta Homebrew para instalar los bordes"))
                return
            }
            status = .installing
            let result = await CommandRunner.run(brew, ["install", "FelixKratz/formulae/borders"], timeout: 600)
            guard result?.status == 0, isInstalled else {
                status = .failed(String(localized: "No se pudo instalar JankyBorders"))
                return
            }
        }
        guard wanted else { status = .off; return }  // turned off while installing
        writeConfig(colors)
        if let brew = CommandRunner.firstExecutable(Self.brewCandidates) {
            _ = await CommandRunner.run(brew, ["services", "restart", "borders"], timeout: 60)
        }
        guard wanted else { await turnOff(); return }
        status = .on
        lastColors = Self.colorArguments(colors).joined()
    }

    private func turnOff() async {
        if let brew = CommandRunner.firstExecutable(Self.brewCandidates), isInstalled {
            _ = await CommandRunner.run(brew, ["services", "stop", "borders"], timeout: 60)
        }
        restoreUserConfig()
        status = .off
    }

    private static var backupURL: URL { configURL.appendingPathExtension("isla-bak") }
    private static let marker = "Escrito por Isla"

    /// If you already had your own bordersrc, keep a copy and put it back when Isla's borders go off.
    private func backUpUserConfig() {
        let url = Self.configURL
        guard let existing = try? String(contentsOf: url, encoding: .utf8), !existing.contains(Self.marker),
              !FileManager.default.fileExists(atPath: Self.backupURL.path) else { return }
        try? FileManager.default.copyItem(at: url, to: Self.backupURL)
    }

    private func restoreUserConfig() {
        guard FileManager.default.fileExists(atPath: Self.backupURL.path) else { return }
        try? FileManager.default.removeItem(at: Self.configURL)
        try? FileManager.default.moveItem(at: Self.backupURL, to: Self.configURL)
    }

    private func writeConfig(_ colors: ThemeColors) {
        backUpUserConfig()
        let options = (["style=round", "width=5.0", "hidpi=on"] + Self.colorArguments(colors))
            .map { "  \"\($0)\"" }
            .joined(separator: "\n")
        let script = """
        #!/bin/bash
        # \(Self.marker): se reescribe al cambiar el tema.
        options=(
        \(options)
        )
        borders "${options[@]}"

        """
        let url = Self.configURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            NSLog("Isla: no se pudo escribir bordersrc: \(error.localizedDescription)")
        }
    }

    private static func colorArguments(_ colors: ThemeColors) -> [String] {
        let start = colors.accent.argbHex
        let end = colors.palette[2].argbHex
        return ["active_color=gradient(top_left=\(start),bottom_right=\(end))", "inactive_color=0x00000000"]
    }
}
