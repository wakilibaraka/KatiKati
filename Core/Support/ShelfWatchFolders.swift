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

/// Local Smart-Shelf automation rule connecting watched folders, trays, tags, OCR, and converters
/// without any new OS permission or background poller.
enum ShelfRuleAction: Codable, Equatable, Hashable, Sendable {
    case autoTag(String)
    case pin
    case runOCR
    case compress
    case convertToPNG
}

struct ShelfAutomationRule: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    /// When non-nil, only matches items adopted from this watched folder path.
    var sourceFolder: String?
    /// When non-nil, only matches items whose `ShelfTrayKind.kind(forPath:)` matches.
    var trayKind: ShelfTrayKind?
    /// Case-insensitive filename substring (e.g. "screenshot", "receipt").
    var nameContains: String?
    /// Optional minimum file size in bytes.
    var minBytes: Int64?
    var actions: [ShelfRuleAction]

    init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        sourceFolder: String? = nil,
        trayKind: ShelfTrayKind? = nil,
        nameContains: String? = nil,
        minBytes: Int64? = nil,
        actions: [ShelfRuleAction]
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.sourceFolder = sourceFolder
        self.trayKind = trayKind
        self.nameContains = nameContains
        self.minBytes = minBytes
        self.actions = actions
    }
}

enum ShelfAutomationRules {
    static let defaultsKey = "com.katikati.shelf.automationRules"
    static let maxRules = 16

    static func load(defaults: UserDefaults = .standard) -> [ShelfAutomationRule] {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([ShelfAutomationRule].self, from: data) else { return [] }
        return Array(decoded.prefix(maxRules))
    }

    static func save(_ rules: [ShelfAutomationRule], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(Array(rules.prefix(maxRules))) else { return }
        defaults.set(data, forKey: defaultsKey)
    }
}

enum ShelfRuleEngine {
    /// Returns deduplicated actions (in rule order) for one newly stashed file path.
    static func matchingActions(
        forPath path: String,
        sourceFolder: String? = nil,
        fileSize: Int64 = 0,
        rules: [ShelfAutomationRule]
    ) -> [ShelfRuleAction] {
        let url = URL(fileURLWithPath: path)
        guard !ShelfPolicy.isExampleURL(url) else { return [] }
        let name = url.lastPathComponent
        guard !name.isEmpty, !name.hasPrefix(".") else { return [] }
        let kind = ShelfTrayKind.kind(forPath: path)
        let normSource = sourceFolder.map(FilePathNormalization.normalized)
        var seen: Set<ShelfRuleAction> = []
        var result: [ShelfRuleAction] = []

        for rule in rules where rule.isEnabled && !rule.actions.isEmpty {
            if let expectedFolder = rule.sourceFolder {
                guard let normSource,
                      FilePathNormalization.normalized(expectedFolder) == normSource else { continue }
            }
            if let expectedKind = rule.trayKind, expectedKind != kind { continue }
            if let needle = rule.nameContains?.trimmingCharacters(in: .whitespacesAndNewlines), !needle.isEmpty {
                guard name.localizedCaseInsensitiveContains(needle) else { continue }
            }
            if let minBytes = rule.minBytes, fileSize < minBytes { continue }
            for action in rule.actions where seen.insert(action).inserted {
                result.append(action)
            }
        }
        return result
    }
}
