import Foundation

/// Phase 9.2 — the shelf split into trays by what the file is.
///
/// The shelf already orders its items (pinned first, then newest). This groups that same ordered list
/// into trays, so the tray view can show what is actually parked instead of one undifferentiated row.
/// Classification is the file extension alone — no content sniffing, no second store, no network.
enum ShelfTrayKind: String, CaseIterable, Codable, Sendable {
    case images
    case documents
    case archives
    case media
    case other

    private static let extensions: [ShelfTrayKind: Set<String>] = [
        .images: ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "webp", "bmp", "svg", "icns"],
        .documents: ["pdf", "doc", "docx", "txt", "rtf", "md", "pages", "key", "numbers", "csv",
                     "xls", "xlsx", "ppt", "pptx", "epub", "json", "xml", "html", "htm", "yaml", "yml"],
        .archives: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "dmg", "iso", "pkg"],
        .media: ["mp3", "m4a", "wav", "aiff", "aif", "flac", "mp4", "mov", "m4v", "avi", "mkv", "webm"],
    ]

    /// The tray a path belongs to. Case-insensitive, and a path with no extension is `other`.
    static func kind(forPath path: String) -> ShelfTrayKind {
        let ext = (path as NSString).pathExtension.lowercased()
        guard !ext.isEmpty else { return .other }
        for kind in ShelfTrayKind.allCases where extensions[kind]?.contains(ext) == true {
            return kind
        }
        return .other
    }

    /// Symbol used by the tray header; the view pairs it with a localized title.
    var symbol: String {
        switch self {
        case .images: return "photo.on.rectangle"
        case .documents: return "doc.text"
        case .archives: return "archivebox"
        case .media: return "play.rectangle"
        case .other: return "doc"
        }
    }
}

/// One tray: a kind and the items in it, in the order the shelf already produced.
struct ShelfTray: Equatable, Sendable {
    let kind: ShelfTrayKind
    let items: [ShelfItem]
}

enum ShelfTrays {
    /// Group in tray order (images, documents, archives, media, other), skipping empty trays. The order
    /// *inside* a tray is the incoming order, so pinning and recency still decide what comes first.
    static func group(_ items: [ShelfItem]) -> [ShelfTray] {
        group(items, path: { $0.path }).map { ShelfTray(kind: $0.kind, items: $0.items) }
    }

    /// The same grouping for any row type the view already holds (the notch tray keeps its own entry).
    static func group<Element>(_ items: [Element], path: (Element) -> String)
        -> [(kind: ShelfTrayKind, items: [Element])] {
        let buckets = Dictionary(grouping: items) { ShelfTrayKind.kind(forPath: path($0)) }
        return ShelfTrayKind.allCases.compactMap { kind in
            guard let trayItems = buckets[kind], !trayItems.isEmpty else { return nil }
            return (kind: kind, items: trayItems)
        }
    }
}
