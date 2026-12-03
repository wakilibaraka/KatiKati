import Foundation

/// Phase 9.2 — the persisted OCR text for shelf items.
///
/// OCR is the slow half of search, so its result is cached per path together with the file's modification
/// date and size: a file that changed is re-read, an untouched one is not. Entries are capped so the
/// preference cannot grow without bound; the oldest read is evicted first. Pure, so tests run without
/// Vision or files.
enum ShelfTextIndex {
    static let defaultsKey = "com.katikati.shelf.ocrText"
    static let maxEntries = 200
    static let maxCharactersPerEntry = ShelfSearch.maxTextCharacters

    struct Entry: Codable, Equatable, Sendable {
        var text: String
        /// File modification date in seconds since 2001, used only to notice that the file changed.
        var modified: TimeInterval
        var size: Int64
        var savedAt: Date

        init(text: String, modified: TimeInterval, size: Int64, savedAt: Date = Date()) {
            self.text = text
            self.modified = modified
            self.size = size
            self.savedAt = savedAt
        }
    }

    static func load(defaults: UserDefaults = .standard) -> [String: Entry] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: Entry].self, from: data) else { return [:] }
        return decoded
    }

    static func save(_ index: [String: Entry], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// An entry may answer for a path only when the file still has the modification date and size it was
    /// read at; anything else is stale and must be recognised again.
    static func entry(forPath path: String, modified: TimeInterval, size: Int64, in index: [String: Entry]) -> Entry? {
        guard let entry = index[path], entry.modified == modified, entry.size == size else { return nil }
        return entry
    }

    static func text(forPath path: String, modified: TimeInterval, size: Int64, in index: [String: Entry]) -> String? {
        entry(forPath: path, modified: modified, size: size, in: index)?.text
    }

    /// Inserts (or replaces) one entry and drops the oldest reads beyond `limit`.
    static func inserting(_ entry: Entry, forPath path: String, into index: [String: Entry],
                          limit: Int = maxEntries) -> [String: Entry] {
        var next = index
        next[path] = entry
        guard limit > 0 else { return [:] }
        if next.count > limit {
            let doomed = next.sorted { $0.value.savedAt < $1.value.savedAt }
                .prefix(next.count - limit)
                .map(\.key)
            for key in doomed { next[key] = nil }
        }
        return next
    }

    /// Drops entries for paths the shelf no longer holds.
    static func pruning(_ index: [String: Entry], keeping paths: Set<String>) -> [String: Entry] {
        index.filter { paths.contains($0.key) }
    }
}
