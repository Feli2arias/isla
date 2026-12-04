import IslaCore
import SwiftUI

struct MusicCard: View {
    @Environment(AppState.self) private var state
    @State private var artworkHover = false

    var body: some View {
        let media = state.media
        Group {
            if let track = media.track {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 12) {
                        artwork
                        VStack(alignment: .leading, spacing: 2) {
                            Text(track.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(track.artist).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1)
                            controls(isPlaying: track.isPlaying).padding(.top, 4)
                        }
                        Spacer(minLength: 0)
                    }
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        progress(elapsed: media.elapsed(at: context.date), duration: track.duration, accent: media.accent)
                    }
                    // Redraws right when the line changes, so lines land on the beat.
                    TimelineView(LyricSchedule(track: track, lines: state.settings.lyricsEnabled ? state.lyrics.lines : [])) { context in
                        lyric(elapsed: media.elapsed(at: context.date), track: track)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(alignment: .topLeading) { glow }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.card))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                Card(title: String(localized: "Música")) { EmptyStateView(symbol: "music.note", text: String(localized: "Nada sonando.\nDale play en cualquier app.")) }
            }
        }
    }

    private var glow: some View {
        Circle()
            .fill(state.media.accent.opacity(0.28))
            .frame(width: 160, height: 160)
            .blur(radius: 50)
            .offset(x: -40, y: -60)
            .allowsHitTesting(false)  // decorative: it spills over the tabs and must not eat their clicks
    }

    @ViewBuilder private var artwork: some View {
        Group {
            if let image = state.media.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [state.media.accent.opacity(0.9), .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: 22, weight: .semibold)))
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: state.media.accent.opacity(0.35), radius: 10, y: 4)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 8, weight: .bold))
                .padding(4)
                .background(Circle().fill(.black.opacity(0.55)))
                .padding(3)
                .opacity(artworkHover ? 1 : 0)
        }
        .scaleEffect(artworkHover ? 1.06 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: artworkHover)
        .onHover { artworkHover = $0 }
        .onTapGesture { state.setMusicFocus(true) }
        .help("Agrandar con la letra")
    }

    private func controls(isPlaying: Bool) -> some View {
        HStack(spacing: 14) {
            control("backward.fill", size: 13) { state.media.previous() }
            control(isPlaying ? "pause.fill" : "play.fill", size: 17) { state.media.togglePlayPause() }
            control("forward.fill", size: 13) { state.media.next() }
        }
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func progress(elapsed: TimeInterval, duration: TimeInterval, accent: Color) -> some View {
        HStack(spacing: 8) {
            Text(Formatters.clock(elapsed)).frame(width: 34, alignment: .leading)
            GeometryReader { proxy in
                UsageBar(fraction: duration > 0 ? elapsed / duration : 0, color: accent, height: 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard duration > 0, proxy.size.width > 0 else { return }
                        state.media.seek(to: duration * Double(location.x / proxy.size.width))
                    }
            }
            .frame(height: 10)
            Text(Formatters.clock(duration)).frame(width: 34, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(Palette.secondary)
    }

    @ViewBuilder private func lyric(elapsed: TimeInterval, track: NowPlaying) -> some View {
        let line = state.settings.lyricsEnabled ? state.lyrics.line(at: elapsed) : nil
        Text(line ?? (track.album.isEmpty ? (track.appName ?? " ") : track.album))
            .font(.system(size: line == nil ? 11 : 15, weight: line == nil ? .regular : .bold))
            .foregroundStyle(line == nil ? Palette.tertiary : .white)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(line)
            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            .animation(.easeOut(duration: 0.3), value: line)
    }
}
