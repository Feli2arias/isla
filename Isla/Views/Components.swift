import IslaCore
import SwiftUI

enum Palette {
    static let claude = Color(red: 0.91, green: 0.52, blue: 0.36)
    static let codex = Color(red: 0.43, green: 0.66, blue: 1.0)
    /// Any other coding agent (Mochi's mint).
    static let other = Color(red: 0.36, green: 0.85, blue: 0.66)
    static let card = Color.white.opacity(0.07)
    static let secondary = Color.white.opacity(0.55)
    static let tertiary = Color.white.opacity(0.35)

    static func color(for kind: AgentKind) -> Color {
        switch kind {
        case .claude: claude
        case .codex: codex
        default: other
        }
    }
}

struct Card<Content: View>: View {
    let title: String
    var accessory: AnyView?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.7)
                    .foregroundStyle(Palette.tertiary)
                Spacer(minLength: 0)
                accessory
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
    }
}

struct EmptyStateView: View {
    let symbol: String
    let text: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Palette.tertiary)
            Text(text).font(.system(size: 11)).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Four bars that dance while music plays.
struct EqualizerBars: View {
    let color: Color
    let isPlaying: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !isPlaying)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2) {
                ForEach(0..<4, id: \.self) { index in
                    let phase = Double(index) * 1.3
                    let speed = 3.2 + Double(index) * 0.85
                    Capsule()
                        .fill(color)
                        .frame(width: 3, height: isPlaying ? 4 + 10 * abs(sin(time * speed + phase)) : 4)
                        .animation(.easeInOut(duration: 1.0 / 12), value: time)
                }
            }
            .frame(height: 16)
        }
    }
}

struct UsageBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(fraction > 0.9 ? Color.red : color)
                    .frame(width: max(height, proxy.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 13
    var isOn = false
    var help: String = ""
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(isOn ? Color.yellow : (isHovering ? .white : Palette.secondary))
                .frame(width: 26, height: 22)
                .background(Circle().fill(Color.white.opacity(isHovering ? 0.12 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(help)
    }
}

struct AgentGlyph: View {
    let kind: AgentKind
    var size: CGFloat = 13
    var pulsing = false

    var body: some View {
        Image(systemName: kind == .claude ? "sparkle" : kind == .codex ? "terminal.fill" : "leaf.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(Palette.color(for: kind))
            .symbolEffect(.pulse, isActive: pulsing)
    }
}
