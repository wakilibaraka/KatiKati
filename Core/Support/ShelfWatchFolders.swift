import Foundation

/// Phase 9.2 — folders whose new files land on the shelf by themselves.
///
/// The watched-folder list is a small preference, and adoption is a pure decision over a directory
/// listing: regular files only, no hidden files, no nested folders, nothing already on the shelf, and a
/// per-event cap so dropping a hundred files in does not flood the tray. Nothing here starts a watcher;
/// the app layer reuses the existing `DirectoryWatcher`, which is event-driven and costs nothing idle.
struct ShelfWatchFolder: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var path: String
    var addedAt: Date

    init(id: UUID = UUID(), path: String, addedAt: Date = Date()) {
        self.id = id
        self.path = path
        self.addedAt = addedAt
    }

    var name: String { (path as NSString).lastPathComponent }
}

enum ShelfWatchFolders {
    static let defaultsKey = "com.katikati.shelf.watchFolders"
    /// Enough for the usual "Screenshots / Downloads / Scan" set without becoming a second Dock.
    static let maxFolders = 6
    static let maxAdoptionsPerEvent = 5

    static func load(defaults: UserDefaults = .standard) -> [ShelfWatchFolder] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ShelfWatchFolder].self, from: data) else { return [] }
        return decoded
    }

    static func save(_ folders: [ShelfWatchFolder], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        defaults.set(data, forKey: defaultsKey)
    }

    /// Add a folder, expanding `~` and normalizing the path. A folder already watched is not added
    /// twice; a full list drops the oldest entry so the new choice always wins.
    static func adding(_ path: String, to folders: [ShelfWatchFolder]) -> [ShelfWatchFolder] {
        let normalized = FilePathNormalization.normalized(path)
        guard !normalized.isEmpty else { return folders }
        guard !folders.contains(where: { FilePathNormalization.normalized($0.path) == normalized }) else { return folders }
        var next = folders
        if next.count >= maxFolders { next.removeFirst(next.count - maxFolders + 1) }
        next.append(ShelfWatchFolder(path: normalized))
        return next
    }

    static func removing(_ id: UUID, from folders: [ShelfWatchFolder]) -> [ShelfWatchFolder] {
        folders.filter { $0.id != id }
    }
}

enum ShelfWatchAdoption {
    /// Files that appeared in `folder` and are not on the shelf yet, newest name order, capped at
    /// `limit`. Directories, packages, hidden files, symlinks and the shelf's own examples are skipped;
    /// an unreadable folder yields nothing (no permission prompt is triggered by a failed listing).
    static func newFiles(
        in folder: URL,
        existingPaths: Set<String>,
        limit: Int = ShelfWatchFolders.maxAdoptionsPerEvent,
        fileManager: FileManager = .default
    ) -> [URL] {
        guard limit > 0 else { return [] }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let listing = try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return [] }

        let known = Set(existingPaths.map(FilePathNormalization.normalized))
        let fresh = listing.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            guard values.isRegularFile == true, values.isDirectory != true,
                  values.isPackage != true, values.isSymbolicLink != true else { return false }
            guard !ShelfPolicy.isExampleURL(url) else { return false }
            return !known.contains(FilePathNormalization.normalized(url.path))
        }
        return fresh
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(limit)
            .map { $0 }
    }
}
