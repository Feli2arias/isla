import AppKit
import IOKit.pwr_mgt
import ServiceManagement
import SwiftUI

/// Keeps the display awake (like Amphetamine / KeepingYouAwake).
@MainActor
@Observable
final class KeepAwake {
    var isOn = false { didSet { if isOn != oldValue { apply() } } }
    @ObservationIgnored private var assertion: IOPMAssertionID = 0

    /// Agents working: the Mac itself must not idle-sleep (the screen still may).
    var agentsWorking = false { didSet { if agentsWorking != oldValue { applyAgents() } } }
    @ObservationIgnored private var agentAssertion: IOPMAssertionID = 0

    private func apply() {
        if isOn {
            IOPMAssertionCreateWithName("PreventUserIdleDisplaySleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Isla mantiene la Mac despierta" as CFString, &assertion)
        } else if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
    }

    private func applyAgents() {
        if agentsWorking {
            IOPMAssertionCreateWithName("PreventUserIdleSystemSleep" as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Isla: hay agentes trabajando" as CFString, &agentAssertion)
        } else if agentAssertion != 0 {
            IOPMAssertionRelease(agentAssertion)
            agentAssertion = 0
        }
    }
}

/// Quits and opens Isla again (used to switch language).
@MainActor
enum Relaunch {
    static func now() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The shell waits for this instance to quit, then opens a fresh one.
        process.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", Bundle.main.bundlePath]
        do {
            try process.run()
        } catch {
            NSLog("Isla: no se pudo reiniciar: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }
}

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// A bright version of the artwork's average color, for the equalizer and progress bar.
enum ArtworkColor {
    static func accent(for image: NSImage) -> Color {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return .white }
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return .white }
        var red = 0.0, green = 0.0, blue = 0.0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            red += Double(pixels[index])
            green += Double(pixels[index + 1])
            blue += Double(pixels[index + 2])
        }
        let count = Double(side * side) * 255
        let color = NSColor(red: red / count, green: green / count, blue: blue / count, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let vivid = saturation < 0.1 ? saturation : max(saturation, 0.55)
        return Color(hue: hue, saturation: vivid, brightness: max(brightness, 0.9))
    }
}
