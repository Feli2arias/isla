import IslaCore
import SwiftUI

/// Big album cover with the lyrics scrolling beside it, like Apple Music's full player.
/// Used in the open notch (tap the cover) and on the lock screen.
/// Tap a lyric line to jump there; tap the cover to go back (in the notch).
struct MusicFocusView: View {
    @Environment(AppState.self) private var state
    var artworkSize: CGFloat = 168
    var lyricSize: CGFloat = 19
    var visibleLines = 5
    var onArtworkTap: (() -> Void)?

    var body: some View {
        let media = state.media
        if let track = media.track {
            HStack(alignment: .center, spacing: 22) {
                FocusArtwork(size: artworkSize, onTap: onArtworkTap)
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.system(size: 17, weight: .bold)).lineLimit(1)
                        Text(track.artist).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    LyricsScroller(fontSize: lyricSize, visibleLines: visibleLines)
                        .frame(maxHeight: .infinity)
                    FocusTransport(track: track)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct FocusArtwork: View {
    @Environment(AppState.self) private var state
    let size: CGFloat
    let onTap: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        let media = state.media
        let playing = media.track?.isPlaying ?? false
        Group {
            if let image = media.artwork {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                LinearGradient(colors: [media.accent, .purple], startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(Image(systemName: "music.note").font(.system(size: size / 4, weight: .semibold)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.12, style: .continuous))
        // Breathes a little while playing, like the Music app.
        .scaleEffect(playing ? (hovering ? 1.03 : 1) : 0.9)
        .shadow(color: media.accent.opacity(playing ? 0.55 : 0.2), radius: playing ? 26 : 10, y: 10)
        .animation(.spring(response: 0.5, dampingFraction: 0.7), value: playing)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { onTap?() }
        .help(onTap == nil ? "" : String(localized: "Volver"))
    }
}

/// Five lines of lyrics: the current one big and bright, the rest fading out above and below.
struct LyricsScroller: View {
    @Environment(AppState.self) private var state
    let fontSize: CGFloat
    let visibleLines: Int

    var body: some View {
        let lyrics = state.lyrics
        if state.settings.lyricsEnabled, !lyrics.lines.isEmpty {
            TimelineView(LyricSchedule(track: state.media.track, lines: lyrics.lines)) { context in
                let elapsed = state.media.elapsed(at: context.date)
                let current = lyrics.index(at: elapsed) ?? -1
                lines(current: current)
            }
        } else {
            Text(lyrics.isLoading ? String(localized: "Buscando la letra…") : (state.media.track?.album ?? ""))
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.4))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func lines(current: Int) -> some View {
        let all = state.lyrics.lines
        let before = visibleLines / 2
        let start = max(0, current - before)
        let range = start..<min(all.count, start + visibleLines)
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(range), id: \.self) { index in
                let distance = abs(index - current)
                let text = all[index].text.isEmpty ? "♪" : all[index].text
                Text(text)
                    .font(.system(size: index == current ? fontSize : fontSize * 0.72, weight: index == current ? .bold : .semibold))
                    .foregroundStyle(.white.opacity(index == current ? 1 : max(0.18, 0.5 - Double(distance) * 0.12)))
                    .lineLimit(index == current ? 2 : 1)
                    .blur(radius: index == current ? 0 : CGFloat(distance) * 0.4)
                    .contentShape(Rectangle())
                    .onTapGesture { state.media.seek(to: max(0, all[index].time - LyricsService.lead + 0.05)) }
                    .help("Ir a esta parte")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: current)
    }
}

/// Scrubber with times and the three big buttons.
struct FocusTransport: View {
    @Environment(AppState.self) private var state
    let track: NowPlaying

    var body: some View {
        let media = state.media
        HStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let elapsed = media.elapsed(at: context.date)
                HStack(spacing: 8) {
                    Text(Formatters.clock(elapsed))
                    GeometryReader { proxy in
                        UsageBar(fraction: track.duration > 0 ? elapsed / track.duration : 0, color: media.accent, height: 5)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture { location in
                                guard track.duration > 0, proxy.size.width > 0 else { return }
                                media.seek(to: track.duration * Double(location.x / proxy.size.width))
                            }
                    }
                    .frame(height: 12)
                    Text(Formatters.clock(track.duration))
                }
                .font(.system(size: 10, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
            }
            HStack(spacing: 4) {
                button("backward.fill", size: 15) { media.previous() }
                button(track.isPlaying ? "pause.fill" : "play.fill", size: 22) { media.togglePlayPause() }
                button("forward.fill", size: 15) { media.next() }
            }
        }
    }

    private func button(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Redraws lyrics exactly when the sung line changes (instead of 10 times a second).
/// Pausing or seeking makes a new track value, so the schedule is rebuilt.
struct LyricSchedule: TimelineSchedule {
    private let dates: [Date]

    init(track: NowPlaying?, lines: [LyricLine]) {
        guard let track else {
            dates = []
            return
        }
        dates = LyricTiming.changeDates(
            lineTimes: lines.map(\.time), elapsed: track.elapsed, anchor: track.anchor,
            isPlaying: track.isPlaying, duration: track.duration, lead: LyricsService.lead,
            from: .distantPast, limit: .max
        )
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> [Date] {
        // SwiftUI never fires a schedule's last date, so end with a far-away one.
        [start] + dates.filter { $0 > start } + [start.addingTimeInterval(86_400)]
    }
}
