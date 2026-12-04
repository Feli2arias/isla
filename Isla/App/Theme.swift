import SwiftUI

/// A color theme shared by the notch, the animated wallpaper, the lock screen card and the window borders.
enum ThemeID: String, CaseIterable, Identifiable {
    case music
    case aurora
    case sunset
    case ocean
    case mint
    case graphite

    var id: String { rawValue }

    var title: String {
        switch self {
        case .music: String(localized: "Música")
        case .aurora: String(localized: "Aurora")
        case .sunset: String(localized: "Atardecer")
        case .ocean: String(localized: "Océano")
        case .mint: String(localized: "Menta")
        case .graphite: String(localized: "Grafito")
        }
    }

    var detail: String {
        switch self {
        case .music: String(localized: "Toma los colores de la portada que suena")
        default: ""
        }
    }

    /// Four colors, dark to bright, used for the wallpaper mesh and the glass tint.
    var palette: [Color] {
        switch self {
        case .music, .aurora: [Color(hex: 0x0B0A1F), Color(hex: 0x3A1C71), Color(hex: 0x5B6CFF), Color(hex: 0xC86DD7)]
        case .sunset: [Color(hex: 0x1A0B14), Color(hex: 0x7A1F3D), Color(hex: 0xFF6A3D), Color(hex: 0xFFC46B)]
        case .ocean: [Color(hex: 0x03111F), Color(hex: 0x0B3D5C), Color(hex: 0x1E90C8), Color(hex: 0x7FE3F0)]
        case .mint: [Color(hex: 0x04140F), Color(hex: 0x0F4A3A), Color(hex: 0x2FBF8F), Color(hex: 0xB8F5D0)]
        case .graphite: [Color(hex: 0x050505), Color(hex: 0x1C1C1E), Color(hex: 0x48484A), Color(hex: 0x9A9AA0)]
        }
    }
}

/// The colors actually in use right now (the music theme follows the artwork).
struct ThemeColors: Equatable {
    let palette: [Color]
    /// Bright color for highlights, borders and the equalizer.
    let accent: Color

    static func resolve(_ theme: ThemeID, artworkAccent: Color?) -> ThemeColors {
        if theme == .music, let artworkAccent {
            let base = NSColor(artworkAccent).usingColorSpace(.deviceRGB) ?? .systemPurple
            var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
            base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
            let shifted = (hue + 0.08).truncatingRemainder(dividingBy: 1)
            return ThemeColors(palette: [
                Color(hue: hue, saturation: min(1, saturation + 0.2), brightness: 0.08),
                Color(hue: hue, saturation: saturation, brightness: 0.35),
                Color(hue: hue, saturation: saturation, brightness: 0.85),
                Color(hue: shifted, saturation: max(0.25, saturation * 0.6), brightness: 1),
            ], accent: artworkAccent)
        }
        let palette = theme.palette
        return ThemeColors(palette: palette, accent: palette[3])
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }

    /// `0xAARRGGBB` for tools like JankyBorders.
    var argbHex: String {
        let color = NSColor(self).usingColorSpace(.deviceRGB) ?? .white
        let parts = [color.alphaComponent, color.redComponent, color.greenComponent, color.blueComponent]
            .map { String(format: "%02x", Int(($0 * 255).rounded())) }
        return "0x" + parts.joined()
    }
}
