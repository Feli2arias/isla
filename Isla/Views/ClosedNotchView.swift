import IslaCore
import SwiftUI

/// What sits around the physical notch while it is closed.
struct ClosedNotchView: View {
    @Environment(AppState.self) private var state
    let activity: ClosedActivity

    var body: some View {
        let notch = state.notch
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                leading.frame(width: notch.sideWidth - 10, alignment: .leading)
                Spacer(minLength: notch.notchSize.width)
                trailing.frame(width: notch.sideWidth - 10, alignment: .trailing)
            }
            .padding(.horizontal, NotchModel.ear + 10)
            .frame(height: notch.notchSize.height)

            if case let .toast(toast) = activity {
                HStack(spacing: 6) {
                    Text(toast.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(toast.mood == .needsYou && toast.critter != nil ? Color.yellow : Color.white)
                    Text(toast.detail).font(.system(size: 13)).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if case .approval = activity, let approval = state.hooks.approvals.first {
                HStack(spacing: 6) {
                    Text(ApprovalText.title(approval)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.yellow).lineLimit(1)
                    Text(ApprovalText.summary(approval)).font(.system(size: 12)).fontDesign(.monospaced).foregroundStyle(Palette.secondary).lineLimit(1)
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder private var leading: some View {
        let notch = state.notch
        switch activity {
        case .none:
            EmptyView()
        case .music:
            artwork
        case .agents:
            // Claude first, then Codex, then the rest.
            let working = state.agents.sessions.filter { $0.activity == .working }
            let kind: AgentKind = working.map(\.kind).min { $0.priority < $1.priority } ?? .claude
            let critter = AgentCritter(kind: kind)
            AgentCritter(kind: kind, travel: max(notch.sideWidth - 10 - critter.width, 0))
        case let .needsYou(kind, _), let .approval(kind, _):
            AgentCritter(kind: kind, mood: .needsYou, travel: 0)
        case let .toast(toast):
            if let kind = toast.critter {
                AgentCritter(kind: kind, mood: toast.mood, travel: 0)
            } else {
                Image(systemName: toast.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(toast.tint)
                    .symbolEffect(.bounce, value: toast.id)
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        switch activity {
        case .none:
            EmptyView()
        case .music:
            EqualizerBars(color: state.media.accent, isPlaying: state.media.track?.isPlaying ?? false)
        case let .agents(count):
            HStack(spacing: 4) {
                Circle().fill(Color.green).frame(width: 6, height: 6)
                Text("\(count)").font(.system(size: 13, weight: .bold)).monospacedDigit()
            }
        case let .needsYou(_, count), let .approval(_, count):
            HStack(spacing: 3) {
                Image(systemName: "hand.raised.fill").font(.system(size: 11, weight: .bold))
                    .symbolEffect(.wiggle, options: .repeat(.periodic(delay: 2)))
                if count > 1 { Text("\(count)").font(.system(size: 13, weight: .bold)).monospacedDigit() }
            }
            .foregroundStyle(Color.yellow)
        case let .toast(toast):
            if let trailing = toast.trailing {
                Text(trailing).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(toast.tint)
            }
        }
    }

    @ViewBuilder private var artwork: some View {
        if let image = state.media.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            Image(systemName: "music.note").font(.system(size: 12, weight: .bold)).foregroundStyle(state.media.accent)
        }
    }
}
