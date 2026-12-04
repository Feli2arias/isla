import AppKit
import MediaRemoteAdapter
import SwiftUI

struct NowPlaying: Equatable {
    let title: String
    let artist: String
    let album: String
    let appName: String?
    let duration: TimeInterval
    let elapsed: TimeInterval
    let anchor: Date
    let isPlaying: Bool

    var key: String { "\(artist)|\(title)" }

    func with(isPlaying: Bool, elapsed: TimeInterval) -> NowPlaying {
        NowPlaying(title: title, artist: artist, album: album, appName: appName, duration: duration, elapsed: elapsed, anchor: Date(), isPlaying: isPlaying)
    }
}

/// Now Playing for any app (Spotify, Music, browsers…) through mediaremote-adapter.
@MainActor
@Observable
final class MediaService {
    var track: NowPlaying?
    var artwork: NSImage?
    var accent: Color = .white

    @ObservationIgnored var onTrackChanged: ((NowPlaying) -> Void)?
    @ObservationIgnored private let controller = MediaController()
    @ObservationIgnored private var restartDelay: TimeInterval = 2

    func start() {
        controller.onTrackInfoReceived = { [weak self] info in
            let payload = info?.payload
            DispatchQueue.main.async { self?.handle(payload) }
        }
        controller.onListenerTerminated = { [weak self] in
            DispatchQueue.main.async { self?.scheduleRestart() }
        }
        controller.startListening()
    }

    /// Restart the helper with growing pauses so a broken helper cannot spin.
    private func scheduleRestart() {
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 60)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.controller.startListening() }
    }

    func elapsed(at date: Date) -> TimeInterval {
        guard let track else { return 0 }
        guard track.isPlaying else { return track.elapsed }
        let value = track.elapsed + date.timeIntervalSince(track.anchor)
        return track.duration > 0 ? min(value, track.duration) : value
    }

    func togglePlayPause() {
        guard let track else { return }
        controller.togglePlayPause()
        self.track = track.with(isPlaying: !track.isPlaying, elapsed: elapsed(at: Date()))
    }

    func next() { controller.nextTrack() }
    func previous() { controller.previousTrack() }

    func seek(to seconds: TimeInterval) {
        guard let track else { return }
        controller.setTime(seconds: seconds)
        self.track = track.with(isPlaying: track.isPlaying, elapsed: seconds)
    }

    private func handle(_ payload: TrackInfo.Payload?) {
        restartDelay = 2
        guard let payload, let title = payload.title, !title.isEmpty else {
            track = nil
            artwork = nil
            accent = .white
            return
        }
        let next = NowPlaying(
            title: title,
            artist: payload.artist ?? "",
            album: payload.album ?? "",
            appName: payload.applicationName,
            duration: (payload.durationMicros ?? 0) / 1_000_000,
            // Anchor at the moment the player measured the position, not when the event arrived.
            elapsed: (payload.elapsedTimeMicros ?? 0) / 1_000_000,
            anchor: payload.timestampEpochMicros.map { Date(timeIntervalSince1970: $0 / 1_000_000) } ?? Date(),
            isPlaying: payload.isPlaying ?? false
        )
        let changed = track?.key != next.key
        track = next
        if let image = payload.artwork, changed || artwork == nil {
            artwork = image
            accent = ArtworkColor.accent(for: image)
        } else if changed {
            artwork = nil
            accent = .white
        }
        if changed { onTrackChanged?(next) }
    }
}
