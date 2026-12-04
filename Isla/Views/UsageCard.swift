import IslaCore
import SwiftUI

struct UsageCard: View {
    @Environment(AppState.self) private var state

    var body: some View {
        let usage = state.usage
        Card(title: String(localized: "Uso"), accessory: AnyView(refresh)) {
            VStack(alignment: .leading, spacing: 10) {
                ProviderUsageView(name: "Claude", color: Palette.claude, state: usage.claude)
                ProviderUsageView(name: "Codex", color: Palette.codex, state: usage.codex)
            }
        }
    }

    private var refresh: some View {
        Button { state.usage.refresh() } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Palette.tertiary)
                .rotationEffect(.degrees(state.usage.isRefreshing ? 360 : 0))
                .animation(state.usage.isRefreshing ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default, value: state.usage.isRefreshing)
        }
        .buttonStyle(.plain)
        .help("Actualizar")
    }
}

private struct ProviderUsageView: View {
    let name: String
    let color: Color
    let state: UsageState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(name).font(.system(size: 11, weight: .semibold))
                if case let .loaded(usage) = state, let plan = usage.plan {
                    Text(plan.capitalized).font(.system(size: 9, weight: .medium)).foregroundStyle(Palette.tertiary)
                }
                Spacer(minLength: 0)
            }
            switch state {
            case .loading:
                ProgressView().controlSize(.mini)
            case let .failed(message):
                Text(message).font(.system(size: 10)).foregroundStyle(Palette.tertiary).lineLimit(2)
            case let .loaded(usage):
                ForEach(usage.windows) { window in
                    row(window)
                }
            }
        }
    }

    private func row(_ window: UsageWindow) -> some View {
        let reset = window.resetsAt.map { String(localized: "Se renueva en \(Formatters.countdown(to: $0))") } ?? ""
        return HStack(spacing: 6) {
            Text(window.label).font(.system(size: 10)).foregroundStyle(Palette.secondary).frame(width: 40, alignment: .leading)
            UsageBar(fraction: window.usedPercent / 100, color: color)
            Text("\(Int(window.usedPercent.rounded()))%").font(.system(size: 10, weight: .semibold)).monospacedDigit().frame(width: 30, alignment: .trailing)
        }
        .help(reset)
    }
}
