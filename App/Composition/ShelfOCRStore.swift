import Combine
import Foundation

/// Phase 9.2 — keeps the shelf search's OCR text ready without blocking the shelf.
///
/// The pure rules (freshness by modification date and size, the cap, eviction) live in `ShelfTextIndex`;
/// this type owns the cache, the background reads and the notification that a read landed. A read is
/// started only for paths the person is actually looking at (the shelf's current items), never at launch,
/// so an idle app does no OCR. Failures are treated as "no text" and are not retried until the file changes.
@MainActor
final class ShelfOCRStore: ObservableObject {
    static let shared = ShelfOCRStore()

    /// Bumped when a read finishes, so a search in progress can re-evaluate.
    @Published private(set) var revision = 0

    private let defaults: UserDefaults
    private var index: [String: ShelfTextIndex.Entry]
    private var running: Set<String> = []
    private var failed: Set<String> = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.index = ShelfTextIndex.load(defaults: defaults)
    }

    /// Cached text for a path, only when the file still matches the date and size it was read at.
    func text(forPath path: String) -> String? {
        guard let stamp = Self.stamp(forPath: path) else { return nil }
        return ShelfTextIndex.text(forPath: path, modified: stamp.modified, size: stamp.size, in: index)
    }

    /// Starts reads for any of `paths` that do not have fresh text yet. Cheap to call on every appearance.
    func prepare(paths: [String]) {
        for path in Set(paths) {
            guard !running.contains(path), !failed.contains(path) else { continue }
            guard let stamp = Self.stamp(forPath: path) else { continue }
            if ShelfTextIndex.entry(forPath: path, modified: stamp.modified, size: stamp.size, in: index) != nil {
                continue
            }
            guard Self.canRead(path) else { continue }
            running.insert(path)
            Task.detached(priority: .utility) {
                let text = ShelfTextRecognizer.recognisedText(at: URL(fileURLWithPath: path))
                await MainActor.run {
                    self.finish(path: path, stamp: stamp, text: text)
                }
            }
        }
    }

    /// Drops cached text for files that left the shelf, so the preference cannot grow forever.
    func prune(keeping paths: [String]) {
        let kept = Set(paths)
        let next = ShelfTextIndex.pruning(index, keeping: kept)
        guard next != index else { return }
        index = next
        ShelfTextIndex.save(index, defaults: defaults)
    }

    private func finish(path: String, stamp: (modified: TimeInterval, size: Int64), text: String?) {
        running.remove(path)
        guard let text = ShelfSearch.indexedText(text) else {
            failed.insert(path)
            return
        }
        let entry = ShelfTextIndex.Entry(text: text, modified: stamp.modified, size: stamp.size)
        index = ShelfTextIndex.inserting(entry, forPath: path, into: index)
        ShelfTextIndex.save(index, defaults: defaults)
        revision += 1
    }

    private static func stamp(forPath path: String) -> (modified: TimeInterval, size: Int64)? {
        guard let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate,
              let size = values.fileSize else { return nil }
        return (modified.timeIntervalSinceReferenceDate, Int64(size))
    }

    /// Only formats the recogniser opens: images and PDFs. Everything else is found by name or tag only.
    private static func canRead(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return Self.readableExtensions.contains(ext)
    }

    private static let readableExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp", "pdf",
    ]
}
