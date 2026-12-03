import Foundation
import os

/// Shared, explicitly started storage scan that publishes incremental results.
///
/// One surface at a time owns a run (`StorageScanRunGate`): closing the notch page cannot cancel a scan
/// the Side Deck started, and a cancelled or restarted run's late callbacks are dropped. Whole-disk reach
/// needs Full Disk Access; `hasFullDiskAccess` probes a TCC-protected folder and the page shows a door to
/// System Settings rather than ever prompting from code.
@MainActor
final class StorageScanService: ObservableObject {
    static let shared = StorageScanService()
    private static let log = Logger(subsystem: "com.katikati.app", category: "storage")

    enum State: Equatable { case idle, scanning, done }

    /// Largest personal files (photos, video, music, documents, archives) and the biggest cache and
    /// developer folders — the two halves of the page.
    @Published private(set) var files: [StorageItem] = []
    @Published private(set) var dev: [StorageItem] = []
    @Published private(set) var state: State = .idle
    @Published private(set) var hasFullDiskAccess = true
    /// True when the owner stopped the last run, so the page can label the partial list it still shows.
    @Published private(set) var lastRunCancelled = false

    private var task: Task<Void, Never>?
    private var gate = StorageScanRunGate()

    static let listLimit = 4
    /// Files under this size are not worth a row.
    static let minFileBytes: Int64 = 5_000_000

    /// Starts a run for `owner`. A request while another run is live is refused — the caller reads the
    /// shared `state` instead of starting a second walk.
    func scan(owner: UUID) {
        guard let token = gate.begin(owner: owner) else { return }
        lastRunCancelled = false
        hasFullDiskAccess = Self.probeFullDiskAccess()
        state = .scanning
        files = []
        dev = []
        Self.log.notice("storage.scan.started")
        task = Task.detached(priority: .utility) { [weak self] in
            let home = NSHomeDirectory()
            var devFound: [StorageItem] = []
            for path in StorageScanMath.developerTargets(home: home) where !Task.isCancelled {
                guard FileManager.default.fileExists(atPath: path) else { continue }
                devFound.append(StorageItem(path: path, bytes: Self.size(of: path)))
                let top = StorageScanMath.top(devFound, limit: Self.listLimit)
                await self?.apply(dev: top, token: token)
            }
            var fileFound: [StorageItem] = []
            for root in StorageScanMath.personalRoots(home: home) where !Task.isCancelled {
                let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
                guard let walker = FileManager.default.enumerator(
                    at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                    options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }
                ) else { continue }
                var changed = false
                for case let url as URL in walker {
                    if Task.isCancelled { break }
                    guard StorageCategory.of(path: url.path) != nil,
                          let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true,
                          let size = v.totalFileAllocatedSize, Int64(size) >= Self.minFileBytes else { continue }
                    fileFound = StorageScanMath.top(fileFound + [StorageItem(path: url.path, bytes: Int64(size))],
                                                    limit: Self.listLimit)
                    changed = true
                }
                if changed {
                    let top = fileFound
                    await self?.apply(files: top, token: token)
                }
            }
            await self?.finish(token: token, completed: !Task.isCancelled)
        }
    }

    /// Cancels only when `owner` started the run. Closing a surface that merely borrowed the shared
    /// service while another surface scanned does nothing.
    func cancel(owner: UUID) {
        guard gate.cancel(owner: owner) else { return }
        task?.cancel()
        task = nil
        if state == .scanning { state = .idle }
        lastRunCancelled = true
        Self.log.notice("storage.scan.cancelled")
    }

    /// Whether this surface owns the live run (its Cancel is the only one that may act).
    func isOwner(_ owner: UUID) -> Bool { gate.isOwner(owner) }

    private func apply(dev top: [StorageItem], token: UUID) {
        guard gate.isCurrent(token: token) else { return }
        dev = top
    }

    private func apply(files top: [StorageItem], token: UUID) {
        guard gate.isCurrent(token: token) else { return }
        files = top
    }

    private func finish(token: UUID, completed: Bool) {
        guard gate.finish(token: token) else { return }
        state = completed ? .done : .idle
        task = nil
        Self.log.notice("storage.scan.finished")
    }

    /// Free bytes on the startup volume, counting what macOS can purge ("available" in Finder's sense).
    nonisolated static func freeBytes() -> Int64 {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// `~/Library/Safari` is TCC-protected: it lists only when Full Disk Access is on.
    nonisolated static func probeFullDiskAccess() -> Bool {
        let probe = NSHomeDirectory() + "/Library/Safari"
        return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil
    }

    /// Children of the owner's home, the other user folders, /Applications, /Library and /opt, with
    /// ~/Library opened one level further because that is where most of the weight hides.
    nonisolated static func candidates() -> [String] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        func children(_ dir: String) -> [String] {
            ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).map { (dir as NSString).appendingPathComponent($0) }
        }
        var paths = children(home).filter { $0 != home + "/Library" }
        paths += children(home + "/Library")
        paths += children("/Users").filter { $0 != home && !$0.hasSuffix("/Shared") }
        paths += children("/Applications") + children("/Library") + children("/opt")
        return paths.filter(StorageScanMath.isScannable)
    }

    /// Allocated bytes under `path` (a file counts as itself). Symlinks are not followed.
    nonisolated static func size(of path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            if Task.isCancelled { return total }
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        if total == 0, let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           (attrs[.type] as? FileAttributeType) == .typeRegular {
            total = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        }
        return total
    }
}
