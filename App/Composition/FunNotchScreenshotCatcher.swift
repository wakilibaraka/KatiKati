import AppKit
import Foundation

// FunNotch preset — the opt-in screenshot catch.
//
// `ScreenshotWatcher.swift` in `JoshuaT1105/FunNotch` (GPL-3.0; see NOTICE) watches
// the screenshot folder so a fresh capture lands on the shelf on its own. KatiKati
// had no such watcher, so this is the one genuinely new observer the port adds —
// and it is off by default, watches a single directory, starts only while the
// FunNotch notch is open, and stops the moment the notch closes or the switch is
// turned off. Downloads are deliberately not watched: `DownloadManager` owns them.

@MainActor
final class FunNotchScreenshotCatcher {
    static let shared = FunNotchScreenshotCatcher()
    static let enabledKey = "com.katikati.funnotch.shelf.catchScreenshots"

    /// Called on the main actor with each newly captured screenshot.
    var onCapture: ((URL) -> Void)?

    private var source: DispatchSourceFileSystemObject?
    private var descriptor: Int32 = -1
    private var seen = Set<String>()

    private init() {}

    /// Idempotent: turning it on twice leaves one watcher, off twice leaves none.
    func setEnabled(_ enabled: Bool) {
        enabled ? start() : stop()
    }

    private var watchedDirectory: URL? {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
    }

    func start() {
        guard source == nil, let directory = watchedDirectory else { return }
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return }
        descriptor = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: .write,
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scan(directory) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        // Seed what is already there so turning the switch on does not sweep in old shots.
        seen.formUnion(existingFiles(in: directory))
    }

    func stop() {
        source?.cancel()
        source = nil
        descriptor = -1
    }

    private func existingFiles(in directory: URL) -> Set<String> {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return Set(contents)
    }

    /// A screenshot is a new image file whose name still carries the system's
    /// capture wording, written in the last ten seconds.
    private func scan(_ directory: URL) {
        let contents = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let now = Date()
        for name in contents where !seen.contains(name) {
            seen.insert(name)
            guard Self.isScreenshotName(name) else { continue }
            let url = directory.appendingPathComponent(name)
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
                  let modified = values.contentModificationDate,
                  now.timeIntervalSince(modified) < 10 else { continue }
            onCapture?(url)
        }
    }

    static func isScreenshotName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        let markers = ["screenshot", "screen shot", "skärmbild", "bildschirmfoto", "capture d’écran", "capture d'ecran", "captura de pantalla"]
        guard markers.contains(where: { lowered.contains($0) }) else { return false }
        let extensions = ["png", "jpg", "jpeg", "heic", "tiff"]
        return extensions.contains((name as NSString).pathExtension.lowercased())
    }
}
