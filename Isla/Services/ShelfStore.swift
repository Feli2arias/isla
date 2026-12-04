import AppKit

struct ShelfItem: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    var name: String { url.lastPathComponent }
}

/// Files dropped on the notch, kept until removed (paths survive restarts).
@MainActor
@Observable
final class ShelfStore {
    private static let key = "shelfPaths"

    var items: [ShelfItem]
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let paths = defaults.stringArray(forKey: Self.key) ?? []
        items = paths
            .map { DropReader.keep(URL(fileURLWithPath: $0)) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { ShelfItem(url: $0) }
        save()
    }

    /// Drops items whose file was moved or deleted outside Isla.
    func pruneMissing() {
        let present = items.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        guard present.count != items.count else { return }
        items = present
        save()
    }

    func add(_ urls: [URL]) {
        let existing = Set(items.map(\.url))
        let fresh = urls.filter { $0.isFileURL && !existing.contains($0) }.map { ShelfItem(url: $0) }
        guard !fresh.isEmpty else { return }
        items += fresh
        save()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0 == item }
        save()
    }

    func clear() {
        items = []
        save()
    }

    func airDrop() {
        guard !items.isEmpty else { return }
        NSSharingService(named: .sendViaAirDrop)?.perform(withItems: items.map(\.url))
    }

    private func save() {
        defaults.set(items.map(\.url.path), forKey: Self.key)
    }
}
