import AppKit
import UniformTypeIdentifiers

/// Turns whatever was dropped on the notch into files on disk.
/// Finder gives file URLs; the screenshot thumbnail gives a file promise; apps may give raw images.
enum DropReader {
    static let types: [NSPasteboard.PasteboardType] =
        [.fileURL, .png, .tiff] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    /// Where promised files and raw images are saved.
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Isla/Estante", directoryHint: .isDirectory)
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func canRead(_ pasteboard: NSPasteboard) -> Bool {
        pasteboard.availableType(from: types) != nil
    }

    /// Reads the drop and reports each saved file on the main thread. Returns false if nothing usable.
    static func read(_ pasteboard: NSPasteboard, found: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            // Copy temporary files now: the screenshot thumbnail deletes its file right after the drop.
            let kept = urls.map(keep)
            Task { @MainActor in found(kept) }
            return true
        }
        if let promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver], !promises.isEmpty,
           let destination = makeFolder() {
            for promise in promises {
                promise.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: promiseQueue) { url, error in
                    if let error { NSLog("Isla: no se pudo recibir el archivo: \(error.localizedDescription)"); return }
                    Task { @MainActor in found([url]) }
                }
            }
            return true
        }
        if let image = NSImage(pasteboard: pasteboard), let url = save(image) {
            Task { @MainActor in found([url]) }
            return true
        }
        return false
    }

    /// Files in temporary folders vanish soon; keep a copy in the shelf folder instead.
    static func keep(_ url: URL) -> URL {
        let path = url.resolvingSymlinksInPath().path
        let temporary = path.contains("/TemporaryItems/") || path.hasPrefix("/private/var/folders/") || path.hasPrefix("/var/folders/")
        guard temporary, FileManager.default.fileExists(atPath: path), let folder = makeFolder() else { return url }
        let copy = uniqueURL(for: url.lastPathComponent, in: folder)
        do {
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            NSLog("Isla: no se pudo copiar \(url.lastPathComponent): \(error.localizedDescription)")
            return url
        }
    }

    private static func uniqueURL(for name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)")
            index += 1
        }
        return candidate
    }

    private static func makeFolder() -> URL? {
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            NSLog("Isla: no se pudo crear la carpeta del estante: \(error.localizedDescription)")
            return nil
        }
    }

    private static func save(_ image: NSImage) -> URL? {
        guard let folder = makeFolder(),
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = String(localized: "yyyy-MM-dd 'a las' HH.mm.ss", comment: "Date format for pasted image file names")
        let url = folder.appending(path: String(localized: "Imagen \(formatter.string(from: Date()))") + ".png")
        do {
            try png.write(to: url)
            return url
        } catch {
            NSLog("Isla: no se pudo guardar la imagen: \(error.localizedDescription)")
            return nil
        }
    }
}
