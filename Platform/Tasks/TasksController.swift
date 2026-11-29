import AppKit

/// Observable to-do list + tracker shared by the Tasks flyout. Persists on every change; no timers (the view
/// ticks only while a tracker runs).
@MainActor
final class TasksController: ObservableObject {
    @Published private(set) var list: TaskList
    private let store: TasksStore

    init(store: TasksStore = TasksStore(url: TasksStore.defaultURL)) {
        self.store = store
        var loaded = store.load()
        // A tracker left running by a quit or crash keeps counting from its start, which would credit the time the
        // app was closed; close it at launch instead.
        if let id = loaded.runningID, let start = loaded.items.first(where: { $0.id == id })?.runningSince {
            loaded.stopTracking(id, now: start)
        }
        list = loaded
    }

    func add(_ text: String) { mutate { $0.add(text: text) } }
    func toggle(_ id: UUID) { mutate { $0.toggle(id) } }
    func toggleImportant(_ id: UUID) { mutate { $0.toggleImportant(id) } }
    func setDue(_ id: UUID, _ day: Date?) { mutate { $0.setDue(id, day) } }
    func delete(_ id: UUID) { mutate { $0.delete(id) } }
    func clearCompleted() { mutate { $0.clearCompleted(before: Date()) } }

    @discardableResult
    func attachFolders(_ urls: [URL], to id: UUID) -> Bool {
        let paths = urls.compactMap { url -> String? in
            guard url.isFileURL,
                  (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map({
                      $0.isDirectory == true && $0.isPackage != true
                  }) == true else { return nil }
            return url.standardizedFileURL.path
        }
        guard !paths.isEmpty, list.items.contains(where: { $0.id == id }) else { return false }
        return mutate { $0.attachFolders(paths, to: id) }
    }

    func detachFolder(_ path: String, from id: UUID) {
        mutate { next in
            guard let index = next.items.firstIndex(where: { $0.id == id }) else { return }
            next.items[index].folderPaths.removeAll { $0 == path }
        }
    }

    func toggleTracking(_ id: UUID) {
        mutate { list in
            if list.runningID == id { list.stopTracking(id) } else { list.startTracking(id) }
        }
    }

    @discardableResult
    private func mutate(_ change: (inout TaskList) -> Void) -> Bool {
        var next = list
        change(&next)
        guard next != list else { return true }
        do {
            try store.save(next)
            list = next
            return true
        } catch {
            NSSound.beep()
            return false
        }
    }
}
