import Foundation

/// Phase 9.2 — user-created shelf tags and which shelf item carries them.
///
/// A tag is a name the person types; assignments are keyed by the shelf's normalized path, so the same
/// file re-stashed is still tagged. The whole library is one small JSON value in `UserDefaults`
/// (`com.katikati.shelf.tags`), so a tag survives relaunch without new files on disk. Names are trimmed,
/// case-insensitively unique and length-capped; the list is capped too, because this labels a tray, it is
/// not a document manager. Nothing here touches `ShelfStore` or the file system — the store applies it.
struct ShelfTag: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    var name: String

    init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

struct ShelfTagLibrary: Codable, Equatable, Sendable {
    static let defaultsKey = "com.katikati.shelf.tags"
    static let maxTags = 12
    static let maxNameLength = 24
    static let maxTagsPerItem = 6

    private(set) var tags: [ShelfTag] = []
    /// Normalized path → tag ids, in the order they were applied.
    private(set) var assignments: [String: [UUID]] = [:]

    init() {}

    private enum CodingKeys: String, CodingKey { case tags, assignments }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tags = (try? c.decode([ShelfTag].self, forKey: .tags)) ?? []
        assignments = (try? c.decode([String: [UUID]].self, forKey: .assignments)) ?? [:]
    }

    static func load(defaults: UserDefaults = .standard) -> ShelfTagLibrary {
        guard let data = defaults.data(forKey: defaultsKey),
              let library = try? JSONDecoder().decode(ShelfTagLibrary.self, from: data) else { return ShelfTagLibrary() }
        return library
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    var isEmpty: Bool { tags.isEmpty }

    /// The tag for a name the person typed, ignoring case and surrounding spaces; nil for a blank name.
    func tag(named name: String) -> ShelfTag? {
        let trimmed = Self.cleanName(name)
        guard !trimmed.isEmpty else { return nil }
        return tags.first { Self.cleanName($0.name).lowercased() == trimmed.lowercased() }
    }

    /// Adds a tag unless the name is blank, already used (any case) or the list is full.
    /// Tagging the same words twice is a no-op rather than a second identical tag.
    @discardableResult
    mutating func addTag(named name: String) -> ShelfTag? {
        let trimmed = Self.cleanName(name)
        guard !trimmed.isEmpty, tags.count < Self.maxTags, tag(named: trimmed) == nil else { return nil }
        let tag = ShelfTag(name: trimmed)
        tags.append(tag)
        return tag
    }

    /// Removes the tag and every assignment of it. Returns false for an unknown id.
    @discardableResult
    mutating func removeTag(_ id: UUID) -> Bool {
        guard tags.contains(where: { $0.id == id }) else { return false }
        tags.removeAll { $0.id == id }
        for (path, ids) in assignments {
            let kept = ids.filter { $0 != id }
            if kept.isEmpty { assignments[path] = nil } else { assignments[path] = kept }
        }
        return true
    }

    func tags(forPath path: String) -> [ShelfTag] {
        let ids = assignments[FilePathNormalization.normalized(path)] ?? []
        let byID = Dictionary(uniqueKeysWithValues: tags.map { ($0.id, $0) })
        return ids.compactMap { byID[$0] }
    }

    func isAssigned(_ tagID: UUID, toPath path: String) -> Bool {
        assignments[FilePathNormalization.normalized(path)]?.contains(tagID) ?? false
    }

    /// Applies or clears one tag on one item, keeping the per-item order and cap.
    mutating func setAssigned(_ assigned: Bool, tagID: UUID, toPath path: String) {
        guard tags.contains(where: { $0.id == tagID }) else { return }
        let key = FilePathNormalization.normalized(path)
        guard !key.isEmpty else { return }
        var ids = assignments[key] ?? []
        if assigned {
            guard !ids.contains(tagID), ids.count < Self.maxTagsPerItem else { return }
            ids.append(tagID)
        } else {
            ids.removeAll { $0 == tagID }
        }
        if ids.isEmpty { assignments[key] = nil } else { assignments[key] = ids }
    }

    /// Drops assignments for items that left the shelf, so the preference cannot grow forever.
    @discardableResult
    mutating func prune(keepingPaths paths: Set<String>) -> Bool {
        let kept = Set(paths.map(FilePathNormalization.normalized))
        let stale = assignments.keys.filter { !kept.contains($0) }
        guard !stale.isEmpty else { return false }
        for key in stale { assignments[key] = nil }
        return true
    }

    /// Shelf order preserved: the filter only removes items, it never reorders them.
    func filter(paths: [String], by tagID: UUID?) -> [String] {
        guard let tagID else { return paths }
        let tagged = Set(assignments.filter { $0.value.contains(tagID) }.keys)
        return paths.filter { tagged.contains(FilePathNormalization.normalized($0)) }
    }

    /// Tag counts for the tray's filter menu.
    func counts(overPaths paths: [String]) -> [UUID: Int] {
        var result: [UUID: Int] = [:]
        for path in paths {
            for tag in tags(forPath: path) { result[tag.id, default: 0] += 1 }
        }
        return result
    }

    static func cleanName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(maxNameLength))
    }
}
