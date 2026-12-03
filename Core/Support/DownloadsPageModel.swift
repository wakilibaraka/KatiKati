import Foundation

/// Phase 11.3 — the two views of the notch Downloads page. One page, one queue; the switch only filters.
enum DownloadsPaneView: String, CaseIterable, Identifiable, Sendable {
    case downloads
    case torrents

    var id: String { rawValue }

    /// Browser and direct transfers live together; torrent rows are their own view because their
    /// controls and swarm facts differ.
    func contains(_ type: DownloadType) -> Bool {
        switch self {
        case .downloads: return type == .browser || type == .directUrl
        case .torrents: return type == .torrent
        }
    }

    func items(from items: [DownloadItem]) -> [DownloadItem] {
        items.filter { contains($0.type) }
    }
}

/// Which row controls the transfer's own source can honour. The browser owns its transfers, so KatiKati
/// only reveals the file; direct and torrent rows expose pause/resume/retry because the shared manager
/// really drives them. Without a BitTorrent engine, torrent rows offer nothing they could not do.
struct TransferRowCapabilities: Equatable, Sendable {
    let canPause: Bool
    let canResume: Bool
    let canRetry: Bool
    let canReveal: Bool

    init(canPause: Bool = false, canResume: Bool = false, canRetry: Bool = false, canReveal: Bool = false) {
        self.canPause = canPause
        self.canResume = canResume
        self.canRetry = canRetry
        self.canReveal = canReveal
    }

    static func forItem(_ item: DownloadItem, torrentEngineAvailable: Bool) -> Self {
        switch item.type {
        case .browser:
            // No pause/resume/retry: those buttons would lie about who owns the transfer.
            return Self(canReveal: item.state != .initializing)
        case .torrent where !torrentEngineAvailable:
            return Self(canReveal: item.state == .completed)
        case .directUrl, .torrent:
            switch item.state {
            case .initializing:
                return Self()
            case .active:
                return Self(canPause: true, canReveal: true)
            case .paused:
                return Self(canResume: true, canReveal: true)
            case .failed:
                return Self(canRetry: true, canReveal: true)
            case .completed:
                return Self(canReveal: true)
            }
        }
    }
}

/// The active-transfer strip above the list.
struct DownloadsPageSummary: Equatable, Sendable {
    let activeCount: Int
    let downloadingBytesPerSecond: Int64
    let uploadingBytesPerSecond: Int64
    let unknownLengthCount: Int

    init(items: [DownloadItem]) {
        let active = items.filter { $0.state == .active }
        activeCount = active.count
        downloadingBytesPerSecond = active.reduce(0) { $0 + max(0, $1.downloadSpeedBps) }
        uploadingBytesPerSecond = active.reduce(0) { $0 + max(0, $1.uploadSpeedBps) }
        unknownLengthCount = active.filter { $0.totalBytes <= 0 }.count
    }

    var hasActiveTransfers: Bool { activeCount > 0 }
}

enum DownloadsPageRules {
    /// A transfer with no declared length is indeterminate: the row must not draw a 0 % or 100 % bar.
    static func isIndeterminate(_ item: DownloadItem) -> Bool {
        item.state == .active && item.totalBytes <= 0
    }

    /// What the row prints next to the name: speed while moving, remaining time when the total is known,
    /// otherwise just the state — never an invented estimate.
    static func detailText(for item: DownloadItem) -> String? {
        switch item.state {
        case .active:
            guard !isIndeterminate(item) else { return nil }
            return item.formattedSpeed
        case .paused, .initializing, .completed:
            return nil
        case .failed:
            return nil
        }
    }

    /// Torrent rows carry the swarm facts the hub already polls.
    static func swarmText(for item: DownloadItem) -> String? {
        guard item.type == .torrent, item.state == .active else { return nil }
        return "\(item.seeders)S · \(item.peers)P"
    }
}
