import IslaCore
import SwiftUI

/// Isla's lock screen: the same animated theme gradient as the desktop (so unlocking flows
/// straight into it), a big clock and a small player. Tap the cover to open the big player with
/// lyrics, tap it again to shrink it. The bottom stays see-through so macOS's own picture and
/// password field show. Clicks work on the lock screen; typing doesn't.
struct LockScreenView: View {
    let screenSize: CGSize
    @Environment(AppState.self) private var state
    @State private var expanded: Bool
    @Namespace private var coverSpace

    init(screenSize: CGSize, startExpanded: Bool = false) {
        self.screenSize = screenSize
        _expanded = State(initialValue: startExpanded)
    }

    /// Bottom band left clear for macOS's own avatar and password field.
    private var clearBottom: CGFloat { screenSize.height * 0.2 }

    /// Fades our layer out above the password field.
    private var bottomFade: LinearGradient {
        LinearGradient(stops: [
            .init(color: .black, location: 0),
            .init(color: .black, location: 0.66),
            .init(color: .clear, location: 0.8),
        ], startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        let track = state.media.track
        let ownBackground = state.settings.wallpaperEnabled
        let showBig = expanded && track != nil
        ZStack {
            if ownBackground {
                MeshBackdrop().mask(bottomFade)
            }
            // A touch darker behind the big player so the lyrics read well on any colors.
            Color.black.opacity(showBig ? 0.22 : 0).mask(bottomFade)
            VStack(spacing: 0) {
                // Our gradient covers macOS's clock, so draw one; otherwise theirs shows.
                if ownBackground {
                    LockClock().padding(.top, screenSize.height * 0.06)
                }
                Spacer(minLength: 0)
                if showBig, let track {
                    bigPlayer(track).transition(.opacity)
                }
                Spacer(minLength: 0)
                if !showBig, let track {
                    LockMiniPlayer(track: track, coverSpace: coverSpace) { expanded = true }
                        .padding(.bottom, 12)
                        .transition(.opacity)
                }
                LockChips().padding(.bottom, 14)
                Color.clear.frame(height: clearBottom)
            }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .animation(.spring(response: 0.55, dampingFraction: 0.86), value: showBig)
        .animation(.easeInOut(duration: 0.6), value: track?.key)
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .foregroundStyle(.white)
    }

    private func bigPlayer(_ track: NowPlaying) -> some View {
        let cover = min(screenSize.height * 0.34, 380)
        return HStack(alignment: .center, spacing: cover * 0.22) {
            VStack(alignment: .leading, spacing: 14) {
                FocusArtwork(size: cover) { expanded = false }
                    .matchedGeometryEffect(id: "cover", in: coverSpace)
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                    Text(track.artist).font(.system(size: 14)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                }
                FocusTransport(track: track)
            }
            .frame(width: cover)
            LyricsScroller(fontSize: 30, visibleLines: 5)
                .frame(width: min(screenSize.width * 0.36, 560), height: cover)
        }
    }
}

/// Small glass player: cover (tap to open the big player), song and the three buttons.
private struct LockMiniPlayer: View {
    let track: NowPlaying
    let coverSpace: Namespace.ID
    let onExpand: () -> Void
    @Environment(AppState.self) private var state
    @State private var hovering = false

    var body: some View {
        let media = state.media
        HStack(spacing: 12) {
            cover
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 8, weight: .bold))
                        .padding(3)
                        .background(Circle().fill(.black.opacity(0.55)))
                        .padding(3)
                        .opacity(hovering ? 1 : 0)
                }
                .matchedGeometryEffect(id: "cover", in: coverSpace)
                .scaleEffect(hovering ? 1.06 : 1)
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
                .onHover { hovering = $0 }
                .onTapGesture(perform: onExpand)
                .help("Ver en grande con la letra")
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(track.artist).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 2) {
                button("backward.fill", size: 13) { media.previous() }
                button(track.isPlaying ? "pause.fill" : "play.fill", size: 18) { media.togglePlayPause() }
                button("forward.fill", size: 13) { media.next() }
            }
        }
        .padding(10)
        .frame(width: 380)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white.opacity(0.08)))
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    @ViewBuilder private var cover: some View {
        if let image = state.media.artwork {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            LinearGradient(colors: [state.media.accent, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay(Image(systemName: "music.note").font(.system(size: 16, weight: .semibold)))
        }
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Big clock, like the system's, since our background covers it while music plays.
struct LockClock: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            let date = SnapshotRenderer.fixedNow ?? context.date
            VStack(spacing: 0) {
                Text(date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(date, format: .dateTime.hour().minute())
                    .font(.system(size: 104, weight: .semibold, design: .serif))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.15), radius: 12)
            }
        }
    }
}

/// Little glass pills: agents working and lid mode.
private struct LockChips: View {
    @Environment(AppState.self) private var state

    var body: some View {
        HStack(spacing: 8) {
            let working = state.agents.workingCount
            if working > 0 {
                chip("sparkle", working == 1 ? String(localized: "1 agente trabajando") : String(localized: "\(working) agentes trabajando"), tint: Palette.claude)
            }
            if state.lidMode.isOn {
                chip("laptopcomputer", String(localized: "Tapa cerrada"), tint: .yellow)
            }
        }
    }

    private func chip(_ symbol: String, _ text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).foregroundStyle(.white.opacity(0.9))
        }
        .font(.system(size: 12, weight: .semibold))
        .monospacedDigit()
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(.white.opacity(0.08)))
        .glassEffect(.regular, in: .capsule)
    }
}
