import Foundation
import IslaCore

/// Synced lyrics from lrclib.net (free and open). Only the song title, artist and album are sent.
@MainActor
@Observable
final class LyricsService {
    var lines: [LyricLine] = []
    var isLoading = false

    static let cacheLimit = 100
    static let retryCooldown: TimeInterval = 60

    @ObservationIgnored private var currentKey: String?
    @ObservationIgnored private var cache: [String: [LyricLine]] = [:]
    /// Cached keys, least recently used first.
    @ObservationIgnored private var cacheOrder: [String] = []
    /// When lrclib last failed (network, 429, 5xx) for a track; not cached, retried after the cooldown.
    @ObservationIgnored private var failures: [String: Date] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?

    func load(for track: NowPlaying) {
        guard track.key != currentKey else { return }
        task?.cancel()
        if let cached = cache[track.key] {
            currentKey = track.key
            touch(track.key)
            lines = cached
            isLoading = false
            return
        }
        lines = []
        if let failed = failures[track.key], Date().timeIntervalSince(failed) < Self.retryCooldown {
            currentKey = nil  // a later load for this track can retry
            isLoading = false
            return
        }
        currentKey = track.key
        isLoading = true
        task = Task { [weak self] in
            let found = await LyricsClient.fetch(title: track.title, artist: track.artist, album: track.album, duration: track.duration)
            guard !Task.isCancelled, let self, self.currentKey == track.key else { return }
            // Only remember definitive answers; a transient failure is retried after the cooldown.
            if let found {
                self.remember(found, for: track.key)
            } else {
                self.noteFailure(for: track.key)
                self.currentKey = nil
            }
            self.lines = found ?? []
            self.isLoading = false
        }
    }

    private func remember(_ found: [LyricLine], for key: String) {
        failures[key] = nil
        cache[key] = found
        touch(key)
        while cacheOrder.count > Self.cacheLimit {
            cache[cacheOrder.removeFirst()] = nil
        }
    }

    private func touch(_ key: String) {
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
    }

    private func noteFailure(for key: String) {
        let now = Date()
        failures = failures.filter { now.timeIntervalSince($0.value) < Self.retryCooldown }
        failures[key] = now
    }

    func clear() {
        task?.cancel()
        currentKey = nil
        lines = []
        isLoading = false
    }

    static let lead: TimeInterval = 0.35

    /// Index of the line being sung at `time`, slightly early so it does not feel late.
    func index(at time: TimeInterval) -> Int? {
        LRCParser.currentIndex(at: time + Self.lead, in: lines)
    }

    /// The line being sung at `time`, slightly early so it does not feel late.
    func line(at time: TimeInterval) -> String? {
        guard let index = index(at: time) else { return nil }
        let text = lines[index].text
        return text.isEmpty ? "♪" : text
    }
}

enum LyricsClient {
    /// Synced lines, an empty list when the song has none, or nil when lrclib failed (worth retrying).
    /// Only "no lyrics" when every request got a definitive answer (200 or 404).
    static func fetch(title: String, artist: String, album: String, duration: TimeInterval) async -> [LyricLine]? {
        var failed = false
        if let url = LyricsQuery.getURL(title: title, artist: artist, album: album, duration: duration) {
            switch await get(url) {
            case let .found(data):
                if let synced = LyricsQuery.syncedLyrics(fromGet: data) { return LRCParser.parse(synced) }
            case .notFound: break
            case .failed: failed = true
            }
        }
        if let url = LyricsQuery.searchURL(title: title, artist: artist) {
            switch await get(url) {
            case let .found(data):
                if let synced = LyricsQuery.syncedLyrics(fromSearch: data) { return LRCParser.parse(synced) }
            case .notFound: break
            case .failed: failed = true
            }
        }
        return failed ? nil : []
    }

    private enum Reply {
        case found(Data)
        case notFound
        /// Network error, 429, 5xx or anything else that may work later.
        case failed
    }

    private static func get(_ url: URL) async -> Reply {
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Isla/0.1 (personal notch app)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return .failed }
        switch status {
        case 200: return .found(data)
        case 404: return .notFound
        default: return .failed
        }
    }
}
