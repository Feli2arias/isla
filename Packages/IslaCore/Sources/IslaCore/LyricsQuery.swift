import Foundation

/// Builds lrclib.net requests and reads their responses.
public enum LyricsQuery {
    static let host = "lrclib.net"

    public static func getURL(title: String, artist: String, album: String, duration: TimeInterval) -> URL? {
        var items = [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ]
        if !album.isEmpty { items.append(URLQueryItem(name: "album_name", value: album)) }
        if duration.isFinite, duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
        }
        return url(path: "/api/get", items: items)
    }

    public static func searchURL(title: String, artist: String) -> URL? {
        url(path: "/api/search", items: [
            URLQueryItem(name: "track_name", value: title),
            URLQueryItem(name: "artist_name", value: artist),
        ])
    }

    public static func syncedLyrics(fromGet data: Data) -> String? {
        (try? JSONDecoder().decode(Entry.self, from: data))?.synced
    }

    public static func syncedLyrics(fromSearch data: Data) -> String? {
        (try? JSONDecoder().decode([Entry].self, from: data))?.lazy.compactMap(\.synced).first
    }

    private struct Entry: Decodable {
        let syncedLyrics: String?
        var synced: String? {
            guard let syncedLyrics, !syncedLyrics.isEmpty else { return nil }
            return syncedLyrics
        }
    }

    private static func url(path: String, items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        components.queryItems = items
        return components.url
    }
}
