import AppKit
import CoreGraphics
import ScreenCaptureKit

// Phase 9c — window-content thumbnails for the hover preview. Captured ONLY while the chip panel is
// open (never at rest): one capture on open, refreshed at ≤ 2 Hz while visible. Needs the Screen
// Recording permission; without it `isAuthorized` is false and the panel falls back to icon + title.
//
// ScreenCaptureKit since 2026-10-15: `CGWindowListCreateImage` is obsoleted in macOS 15 (the SDK
// rejects it outright at this floor). A `desktopIndependentWindow` filter captures the window alone,
// whatever covers it, which is what `.optionIncludingWindow` used to give us.

@MainActor
enum WindowThumbnailCapture {
    private static var authorizationTask: (generation: UInt64, task: Task<Bool, Never>)?
    private static var lastCheck: (generation: UInt64, time: TimeInterval, allowed: Bool)?
    private static var capturing = false
    private static let log = PermissionBootstrap.log

    static func isAuthorized() async -> Bool {
        guard !InputSuspension.shared.isSuspended else { return false }
        let generation = InputSuspension.shared.generation
        let now = ProcessInfo.processInfo.systemUptime
        if let lastCheck, lastCheck.generation == generation, now - lastCheck.time < 1 {
            return lastCheck.allowed
        }
        if let authorizationTask {
            let allowed = await authorizationTask.task.value
            return authorizationTask.generation == generation &&
                InputSuspension.shared.permits(generation) && allowed
        }
        let probe = Task.detached(priority: .utility) { CGPreflightScreenCaptureAccess() }
        authorizationTask = (generation, probe)
        let allowed = await probe.value
        authorizationTask = nil
        guard InputSuspension.shared.permits(generation) else { return false }
        if lastCheck?.allowed != allowed {
            log.notice("screen-recording authorized=\(allowed)")
        }
        lastCheck = (generation, ProcessInfo.processInfo.systemUptime, allowed)
        return allowed
    }

    /// Shares enumeration across a panel refresh. A slow capture occupies one slot and leaves other
    /// panels usable with their icon and title.
    static func capture(windowIDs: [CGWindowID], maxPixelSize: CGSize,
                        receive: (CGWindowID, NSImage) -> Void) async {
        let generation = InputSuspension.shared.generation
        guard !windowIDs.isEmpty else { return }
        for _ in 0..<4 where capturing {
            if Task.isCancelled || !InputSuspension.shared.permits(generation) { return }
            try? await Task.sleep(for: .milliseconds(75))
        }
        if capturing {
            log.debug("thumbnail batch skipped while capture is in flight")
            return
        }
        guard await isAuthorized(),
              !capturing, !Task.isCancelled, InputSuspension.shared.permits(generation) else { return }
        capturing = true
        defer { capturing = false }
        let started = ProcessInfo.processInfo.systemUptime
        log.debug("thumbnail batch size=\(windowIDs.count)")
        guard let windows = try? await SCShareableContent
            .excludingDesktopWindows(false, onScreenWindowsOnly: false).windows else { return }
        for id in windowIDs {
            guard !Task.isCancelled, InputSuspension.shared.permits(generation), await isAuthorized() else { return }
            guard let window = windows.first(where: { $0.windowID == id }),
                  let image = await capture(window, maxPixelSize: maxPixelSize) else { continue }
            guard !Task.isCancelled, InputSuspension.shared.permits(generation), await isAuthorized() else { return }
            receive(id, image)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        if elapsed > 1 { log.notice("thumbnail batch duration=\(elapsed)") }
    }

    private static func capture(_ window: SCWindow, maxPixelSize: CGSize) async -> NSImage? {
        // The output size is the configuration's, in pixels; the window is scaled to it. A window
        // frame is in points, and a thumbnail never upscales, so the scale is capped at 1.
        let source = window.frame.size
        guard source.width > 0, source.height > 0 else { return nil }
        let scale = min(maxPixelSize.width / source.width, maxPixelSize.height / source.height, 1)
        let pixels = CGSize(width: (source.width * scale).rounded(), height: (source.height * scale).rounded())
        guard pixels.width > 8, pixels.height > 8 else { return nil }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(pixels.width)
        configuration.height = Int(pixels.height)
        configuration.showsCursor = false
        guard let cg = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window),
            configuration: configuration
        ) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
