// Draws the Isla app icon: Chispa standing on a lit notch "island" in a warm graphite squircle.
// Usage: swift scripts/make-icon.swift <output .appiconset folder> [preview.png]
import AppKit

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a)
}

func mix(_ c: NSColor, _ other: NSColor, _ amount: CGFloat) -> NSColor {
    c.blended(withFraction: amount, of: other) ?? c
}

// Same colours and rows as ChispaSprite in Isla/Views/Mascots.swift (working pose, eyes open).
let claude = rgb(0.91, 0.52, 0.36)
let palette: [Character: NSColor] = [
    "H": mix(claude, .white, 0.32),
    "B": claude,
    "S": mix(claude, .black, 0.3),
    "F": mix(claude, .black, 0.48),
    "y": rgb(1, 0.93, 0.62),
    "o": rgb(1, 0.74, 0.33),
    "W": .white,
    "E": rgb(0.16, 0.09, 0.1),
    "p": rgb(1, 0.52, 0.5),
]
let chispa = [
    "....y.....",
    "...yoy.y..",
    "..HHoHBB..",
    ".HHBBBBBS.",
    ".HWEBBWES.",
    ".BEEBBEES.",
    "..BpBBpS..",
    "...F..F...",
]

/// One voxel: flat face with a lit top edge and a shaded bottom edge, so it reads as a cube.
func voxel(_ rect: NSRect, _ color: NSColor, detailed: Bool) {
    color.setFill()
    rect.fill()
    guard detailed else { return }
    let edge = rect.height * 0.16
    mix(color, .white, 0.28).setFill()
    NSRect(x: rect.minX, y: rect.maxY - edge, width: rect.width, height: edge).fill()
    mix(color, .black, 0.22).setFill()
    NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: edge).fill()
}

func render(_ pixels: Int) -> Data? {
    let size = CGFloat(pixels)
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .none
    let detailed = pixels >= 128

    // macOS icon grid: 824 of 1024 for the body.
    let inset = size * 100 / 1024
    let body = NSRect(x: inset, y: inset, width: size - 2 * inset, height: size - 2 * inset)
    let unit = body.width
    let squircle = NSBezierPath(roundedRect: body, xRadius: unit * 0.225, yRadius: unit * 0.225)

    // Drop shadow under the body, like system icons.
    if detailed {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = rgb(0, 0, 0, 0.35)
        shadow.shadowBlurRadius = unit * 0.03
        shadow.shadowOffset = NSSize(width: 0, height: -unit * 0.012)
        shadow.set()
        rgb(0.1, 0.09, 0.08).setFill()
        squircle.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    NSGraphicsContext.saveGraphicsState()
    squircle.addClip()
    // Warm graphite, lit from above.
    NSGradient(colors: [rgb(0.22, 0.2, 0.185), rgb(0.07, 0.062, 0.056)])?.draw(in: body, angle: -90)

    // The island.
    let islandWidth = unit * 0.66
    let islandHeight = unit * 0.2
    let island = NSRect(x: body.midX - islandWidth / 2, y: body.minY + unit * 0.2, width: islandWidth, height: islandHeight)

    // Warm light spilling from the island onto the floor of the icon.
    let glowCenter = NSPoint(x: island.midX, y: island.midY - unit * 0.02)
    NSGradient(colors: [rgb(0.91, 0.52, 0.36, 0.46), rgb(0.91, 0.52, 0.36, 0.14), rgb(0.91, 0.52, 0.36, 0)],
               atLocations: [0, 0.45, 1], colorSpace: .sRGB)?
        .draw(fromCenter: glowCenter, radius: 0, toCenter: glowCenter, radius: unit * 0.55, options: [])

    let pill = NSBezierPath(roundedRect: island, xRadius: islandHeight / 2, yRadius: islandHeight / 2)
    rgb(0.015, 0.015, 0.018).setFill()
    pill.fill()
    if detailed {
        // Thin glass rim on the top half of the pill.
        NSGraphicsContext.saveGraphicsState()
        pill.addClip()
        NSGradient(colors: [rgb(1, 1, 1, 0.16), rgb(1, 1, 1, 0)])?
            .draw(in: NSRect(x: island.minX, y: island.midY, width: island.width, height: island.height / 2), angle: -90)
        rgb(0.015, 0.015, 0.018).setFill()
        NSBezierPath(roundedRect: island.insetBy(dx: unit * 0.008, dy: unit * 0.008),
                     xRadius: islandHeight / 2, yRadius: islandHeight / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // Status dots inside the island: Claude, Codex, everyone else.
    let dot = islandHeight * 0.2
    let dotColors = [rgb(0.91, 0.52, 0.36), rgb(0.43, 0.66, 1.0), rgb(0.45, 0.88, 0.66)]
    for (index, color) in dotColors.enumerated() {
        let x = island.midX - dot * 2.2 + CGFloat(index) * dot * 1.7
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: island.midY - dot / 2, width: dot, height: dot)).fill()
    }

    // Chispa standing on the island.
    let cell = unit * 0.046
    let rows = CGFloat(chispa.count)
    let left = island.midX - cell * 5
    let feetBase = island.maxY - cell * 0.15
    for (row, line) in chispa.enumerated() {
        for (column, key) in line.enumerated() {
            guard let color = palette[key] else { continue }
            let rect = NSRect(x: left + CGFloat(column) * cell,
                              y: feetBase + (rows - 1 - CGFloat(row)) * cell,
                              width: cell, height: cell)
            voxel(detailed ? rect : rect.integral, color, detailed: detailed)
        }
    }

    // Top sheen, like light on glass.
    if detailed {
        NSGradient(colors: [rgb(1, 1, 1, 0.07), rgb(1, 1, 1, 0)])?
            .draw(in: NSRect(x: body.minX, y: body.midY, width: body.width, height: body.height / 2), angle: -90)
    }
    NSGraphicsContext.restoreGraphicsState()

    // Hairline edge.
    if detailed {
        rgb(1, 1, 1, 0.1).setStroke()
        let edge = NSBezierPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), xRadius: unit * 0.225, yRadius: unit * 0.225)
        edge.lineWidth = max(1, unit * 0.004)
        edge.stroke()
    }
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
let contents = #"{"images":[\#(images.joined(separator: ","))],"info":{"author":"xcode","version":1}}"#
try? contents.write(to: output.appending(path: "Contents.json"), atomically: true, encoding: .utf8)
if CommandLine.arguments.count > 2 {
    try? render(1024)?.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
