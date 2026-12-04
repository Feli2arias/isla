// Draws the Isla app icon: a dark squircle with a glowing notch "island".
// Usage: swift scripts/make-icon.swift <output .appiconset folder>
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(_ pixels: Int) -> Data? {
    let size = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = size * 0.1
    let body = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let squircle = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    NSGradient(colors: [NSColor(red: 0.20, green: 0.16, blue: 0.38, alpha: 1), NSColor(red: 0.04, green: 0.04, blue: 0.08, alpha: 1)])?.draw(in: squircle, angle: -90)
    // Glow under the island.
    let glowRect = NSRect(x: body.midX - body.width * 0.32, y: body.maxY - body.height * 0.52, width: body.width * 0.64, height: body.height * 0.3)
    NSGradient(colors: [NSColor(red: 1, green: 0.4, blue: 0.7, alpha: 0.55), NSColor(red: 0.5, green: 0.4, blue: 1, alpha: 0)])?.draw(in: NSBezierPath(ovalIn: glowRect), relativeCenterPosition: .zero)
    // The island.
    let islandWidth = body.width * 0.56
    let islandHeight = body.height * 0.17
    let island = NSRect(x: body.midX - islandWidth / 2, y: body.maxY - body.height * 0.3, width: islandWidth, height: islandHeight)
    NSColor.black.setFill()
    NSBezierPath(roundedRect: island, xRadius: islandHeight / 2, yRadius: islandHeight / 2).fill()
    // Equalizer bars and a dot, like the closed notch.
    let barWidth = islandHeight * 0.13
    let heights: [CGFloat] = [0.35, 0.7, 0.5, 0.85]
    for (index, height) in heights.enumerated() {
        let barHeight = islandHeight * height * 0.7
        let x = island.maxX - islandHeight * 0.45 - CGFloat(heights.count - index) * barWidth * 1.8
        let bar = NSRect(x: x, y: island.midY - barHeight / 2, width: barWidth, height: barHeight)
        NSColor(red: 1, green: 0.42, blue: 0.68, alpha: 1).setFill()
        NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
    }
    let dot = islandHeight * 0.32
    NSColor(red: 0.2, green: 0.85, blue: 0.45, alpha: 1).setFill()
    NSBezierPath(ovalIn: NSRect(x: island.minX + islandHeight * 0.42, y: island.midY - dot / 2, width: dot, height: dot)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

var images: [String] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try? render(points * scale)?.write(to: output.appending(path: name))
        images.append(#"{"idiom":"mac","size":"\#(points)x\#(points)","scale":"\#(scale)x","filename":"\#(name)"}"#)
    }
}
let contents = #"{"images":[\#(images.joined(separator: ","))],"info":{"version":1,"author":"xcode"}}"#
try? contents.write(to: output.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
