import Foundation

/// Phase 9.2 — keeps the shelf's watched folders armed.
///
/// Event-driven, not polled: each folder reuses `DirectoryWatcher` (`open(O_EVTONLY)` +
/// `DispatchSourceFileSystemObject`, debounced), so an idle watcher costs no CPU and no timer. Adoption
/// is `ShelfWatchAdoption` from Core, and files go through the shelf's own `stash`, so storage mode
/// (reference vs copy), ordering, pins and expiry behave exactly as a manual drop.
@MainActor
final class ShelfWatchService {
    static let shared = ShelfWatchService()
    /// Posted when the list changes, so the service re-arms without the settings view knowing it exists.
    static let changed = Notification.Name("ShelfWatchFoldersChanged")

    private var watchers: [UUID: DirectoryWatcher] = [:]
    private weak var store: ShelfStore?
    private var observer: NSObjectProtocol?

    private init() {}

    func start(store: ShelfStore, defaults: UserDefaults = .standard) {
        self.store = store
        store.onRuleCompress = { [weak store] url in
            guard let store, ShelfActions.canCompress(url) else { return }
            ShelfActions.compress([url], into: store)
        }
        store.onRuleConvertToPNG = { [weak store] url in
            guard let store, ShelfActions.isImage(url), url.pathExtension.lowercased() != "png" else { return }
            ShelfActions.convertImage([url], format: .png, into: store)
        }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: Self.changed, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.rearm() }
            }
        }
        rearm(defaults: defaults)
    }

    /// Stop every watcher and start again from the stored list. Cheap: at most `maxFolders` opens.
    func rearm(defaults: UserDefaults = .standard) {
        for watcher in watchers.values { watcher.stop() }
        watchers.removeAll()
        let folders = ShelfWatchFolders.load(defaults: defaults)
        for folder in folders {
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            DirectoryWatcher.start(path: folder.path, debounce: 0.4) { [weak self] in
                MainActor.assumeIsolated { self?.adopt(folder) }
            } completion: { [weak self] watcher in
                guard let self, let watcher else { return }
                self.watchers[folder.id] = watcher
            }
        }
    }

    private func adopt(_ folder: ShelfWatchFolder) {
        guard let store else { return }
        let fresh = ShelfWatchAdoption.newFiles(
            in: URL(fileURLWithPath: folder.path),
            existingPaths: Set(store.items.map(\.path))
        )
        guard !fresh.isEmpty else { return }
        store.stash(paths: fresh.map(\.path), sourceFolder: folder.path)
    }
}
