// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Window Management/Window Manipulation/WindowEngine.swift:
// the incremental resize/move, Snap Undo and restore-initial entry points.

import AppKit
import ApplicationServices
import Combine
import OSLog
import os.lock

enum AXMessagingPolicy {
    static let defaultTimeoutSeconds: Float = 0.15

    @discardableResult
    static func applyTimeout(_ element: AXUIElement, seconds: Float = defaultTimeoutSeconds) -> AXUIElement {
        _ = AXUIElementSetMessagingTimeout(element, seconds)
        return element
    }
}

/// Stage Manager and Dock facts from the system's own domains. The strip list is cached for 0.25 s
/// because edge-snap previews ask for the work area on every pointer sample.
@MainActor
private enum SystemWindowManagerFacts {
    private static let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")
    private static let dock = UserDefaults(suiteName: "com.apple.dock")
    private static var sampledAt: TimeInterval = -.infinity
    private static var sampledFrames: [CGRect] = []

    static func stageManagerEnabled() -> Bool {
        windowManager?.bool(forKey: "GloballyEnabled") == true
    }

    /// An unset key is not proof that the strip is pinned; `adjustedFrame` treats nil as hiding.
    static func autoHide() -> Bool? {
        windowManager?.object(forKey: "AutoHide") as? Bool
    }

    static func dockPosition() -> String? {
        dock?.string(forKey: "orientation")
    }

    static func stripFrames() -> [CGRect] {
        guard StageManagerReserve.isEnabled() else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        if now - sampledAt >= 0.25 {
            sampledAt = now
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] ?? []
            sampledFrames = StageManagerReserve.stripFrames(from: windows,
                                                            screenTop: NSScreen.screens.first?.frame.maxY ?? 0)
        }
        return sampledFrames
    }
}

/// Moves the frontmost other app's focused window into a zone through the Accessibility API. The deck panels are
/// non-activating, so the app the user was working in is still frontmost when a zone button is pressed.
@MainActor
enum WindowSnapService {
    enum Outcome { case moved, needsAccessibility, noWindow }

    /// The solid dock's frame on a screen (nil when hidden/auto-hiding); zones stay clear of it.
    static var dockFrame: (NSScreen) -> CGRect? = { _ in nil }

    static func workArea(of screen: NSScreen) -> CGRect {
        let reserved = StageManagerReserve.adjustedFrame(
            visibleFrame: screen.visibleFrame,
            screenFrame: screen.frame,
            enabled: StageManagerReserve.isEnabled(),
            stageManagerEnabled: SystemWindowManagerFacts.stageManagerEnabled(),
            autoHide: SystemWindowManagerFacts.autoHide(),
            dockPosition: SystemWindowManagerFacts.dockPosition(),
            rightToLeft: NSApp.userInterfaceLayoutDirection == .rightToLeft,
            stripFrames: SystemWindowManagerFacts.stripFrames()
        )
        return DockReserve.workArea(visible: reserved, screen: screen.frame, dock: dockFrame(screen))
    }

    @discardableResult
    static func releaseFocusedWindow() -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .noWindow }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return .noWindow }
        let window = windowRef as! AXUIElement
        guard let cgID = AXWindowReader.cgWindowID(for: window) else { return .noWindow }
        TilingEngine.shared.releaseWindow(cgWindowID: cgID)
        return .moved
    }

    @discardableResult
    static func apply(_ position: SnapPosition) -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .noWindow }
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(app.processIdentifier))
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return .noWindow }
        return apply(position, to: windowRef as! AXUIElement)
    }

    @discardableResult
    static func apply(_ position: SnapPosition, to target: AXUIElement) -> Outcome {
        guard let primary = NSScreen.screens.first?.frame else { return .noWindow }
        let window = AXMessagingPolicy.applyTimeout(target)
        guard let screen = screenContaining(window, primaryMaxY: primary.maxY) ?? NSScreen.main else { return .noWindow }

        guard isTileable(window) else { return .noWindow }
        let area = workArea(of: screen)
        let target = position.frame(in: area, gaps: SnapGaps.current())
        let point = SnapPosition.accessibilityOrigin(of: target, primaryMaxY: primary.maxY)
        let quartzTarget = CGRect(origin: point, size: target.size)
        let quartzArea = CGRect(origin: SnapPosition.accessibilityOrigin(of: area, primaryMaxY: primary.maxY), size: area.size)

        // Maximize is a toggle: pressing it on an already-maximized window puts the old frame back.
        let key = historyKey(for: window)
        let current = frame(of: window)
        if position == .maximize, let current, let saved = frameHistory.previousFrame(for: key),
           abs(current.width - quartzTarget.width) <= 2, abs(current.height - quartzTarget.height) <= 2 {
            frameHistory.forget(window: key)
            place(window, quartzFrame: saved, within: nil)
            return .moved
        }
        if let current { frameHistory.record(window: key, frame: current) }
        if let applied = place(window, quartzFrame: quartzTarget, within: quartzArea) {
            frameHistory.record(window: key, frame: applied)
        }
        if let cgID = AXWindowReader.cgWindowID(for: window) {
            TilingEngine.shared.releaseWindow(cgWindowID: cgID)
        }
        return .moved
    }

    /// Incremental resize or move, in work-area coordinates. One entry point for the fourteen
    /// larger/smaller, grow/shrink and move shortcuts; the arithmetic is `WindowGeometryIncrement`
    /// (adapted from Loop, GPL-3.0).
    @discardableResult
    static func apply(_ increment: WindowGeometryIncrement,
                      step: CGFloat = WindowGeometryIncrement.defaultStep) -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let context = focusedWindowContext() else { return .noWindow }
        let target = increment.frame(from: context.cocoaFrame, in: context.workArea, step: step)
        guard target != context.cocoaFrame else { return .moved }

        pruneHistory()
        let key = historyKey(for: context.window)
        if let current = frame(of: context.window) { frameHistory.record(window: key, frame: current) }
        if let applied = place(context.window,
                               quartzFrame: context.quartz(target),
                               within: context.quartz(context.workArea)) {
            frameHistory.record(window: key, frame: applied)
        }
        if let cgID = AXWindowReader.cgWindowID(for: context.window) {
            TilingEngine.shared.releaseWindow(cgWindowID: cgID)
        }
        return .moved
    }

    /// Step the focused window back one recorded frame (Snap Undo).
    @discardableResult
    static func undo() -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let context = focusedWindowContext() else { return .noWindow }
        pruneHistory()
        guard let previous = frameHistory.undo(window: historyKey(for: context.window)) else { return .noWindow }
        if let applied = place(context.window, quartzFrame: previous, within: nil) {
            frameHistory.synchronizeCurrentFrame(window: historyKey(for: context.window), frame: applied)
        }
        if let cgID = AXWindowReader.cgWindowID(for: context.window) {
            TilingEngine.shared.releaseWindow(cgWindowID: cgID)
        }
        return .moved
    }

    /// Put the focused window back where it was before its first KatiKati geometry change.
    @discardableResult
    static func restoreInitialFrame() -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        guard let context = focusedWindowContext() else { return .noWindow }
        pruneHistory()
        let key = historyKey(for: context.window)
        guard let initial = frameHistory.initialFrame(for: key) else { return .noWindow }
        frameHistory.clearUndoTrail(window: key)
        if let applied = place(context.window, quartzFrame: initial, within: nil) {
            frameHistory.synchronizeCurrentFrame(window: key, frame: applied)
        }
        if let cgID = AXWindowReader.cgWindowID(for: context.window) {
            TilingEngine.shared.releaseWindow(cgWindowID: cgID)
        }
        return .moved
    }

    /// The focused window plus the frames new geometry code needs, all in one read.
    static func focusedWindowContext()
    -> (window: AXUIElement, cocoaFrame: CGRect, workArea: CGRect, quartz: (CGRect) -> CGRect)? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let primary = NSScreen.screens.first?.frame else { return nil }
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(app.processIdentifier))
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return nil }
        let window = AXMessagingPolicy.applyTimeout(windowRef as! AXUIElement)
        guard isTileable(window), let quartzFrame = frame(of: window),
              let screen = screenContaining(window, primaryMaxY: primary.maxY) ?? NSScreen.main else { return nil }
        let cocoa = CGRect(x: quartzFrame.minX, y: primary.maxY - quartzFrame.maxY,
                           width: quartzFrame.width, height: quartzFrame.height)
        return (window, cocoa, workArea(of: screen),
                { CGRect(origin: SnapPosition.accessibilityOrigin(of: $0, primaryMaxY: primary.maxY), size: $0.size) })
    }

    /// Moves the focused window to the next display, keeping its relative position and size in the work area.
    @discardableResult
    static func moveToNextDisplay() -> Outcome { moveToDisplay(step: 1) }

    /// Same move, `step` displays along and wrapping around, so a gesture can send a window back too.
    @discardableResult
    static func moveToDisplay(step: Int) -> Outcome {
        guard AXIsProcessTrusted() else { return .needsAccessibility }
        let screens = NSScreen.screens
        guard screens.count > 1, let primary = screens.first?.frame,
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .noWindow }
        var ref: CFTypeRef?
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(app.processIdentifier))
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return .noWindow }
        let window = AXMessagingPolicy.applyTimeout(ref as! AXUIElement)
        guard isTileable(window), let f = frame(of: window), let from = screenContaining(window, primaryMaxY: primary.maxY),
              let index = screens.firstIndex(of: from) else { return .noWindow }
        let to = screens[DisplayMove.destination(from: index, count: screens.count, step: step)]
        func area(_ s: NSScreen) -> CGRect { workArea(of: s) }
        func quartz(_ r: CGRect) -> CGRect { CGRect(origin: SnapPosition.accessibilityOrigin(of: r, primaryMaxY: primary.maxY), size: r.size) }
        // MD-4: one pure mapping, shared with the throw hot keys and covered by `WindowThrowTests`.
        let target = WindowThrow.relativeFrame(from: f, source: quartz(area(from)), destination: quartz(area(to)))
        place(window, quartzFrame: target, within: quartz(area(to)))
        return .moved
    }

    /// Frames to step back through, keyed by the window's CGWindowID (in memory, lost on relaunch).
    /// Shared by the maximize toggle, Snap Undo, restore-initial and the incremental actions.
    private static var frameHistory = WindowFrameHistory()

    static func historyKey(for window: AXUIElement) -> Int {
        if let id = AXWindowReader.cgWindowID(for: window) { return Int(id) }
        return Int(bitPattern: CFHash(window))
    }

    /// Drop windows that have closed since the last geometry change.
    private static func pruneHistory() {
        let listed = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                kCGNullWindowID) as? [[String: Any]] ?? []
        let live = Set(listed.compactMap { $0[kCGWindowNumber as String] as? Int })
        frameHistory.prune(keeping: live)
    }

    /// A window layout may touch: not native-fullscreen, not minimized, a standard resizable window.
    nonisolated static func isTileable(_ window: AXUIElement) -> Bool {
        func flag(_ name: String) -> Bool {
            var ref: CFTypeRef?
            return AXUIElementCopyAttributeValue(window, name as CFString, &ref) == .success && (ref as? Bool) == true
        }
        if flag("AXFullScreen") || flag(kAXMinimizedAttribute as String) { return false }
        var sub: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &sub) == .success,
           let sub = sub as? String, sub != kAXStandardWindowSubrole as String { return false }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success, !settable.boolValue { return false }
        return true
    }

    /// Writes a Quartz frame, reads back what the app really took, and shifts it inside `area` if it clamped past the edge.
    /// Returns the frame the window ended up with.
    @discardableResult
    nonisolated static func place(_ window: AXUIElement, quartzFrame: CGRect, within area: CGRect?) -> CGRect? {
        var point = quartzFrame.origin
        var size = quartzFrame.size
        guard let pointValue = AXValueCreate(.cgPoint, &point), let sizeValue = AXValueCreate(.cgSize, &size) else { return nil }

        // "Enhanced user interface" (VoiceOver, some launchers) makes the first frame change land wrong; switch it
        // off while laying out and restore it (the snapper cited in NOTICE §9).
        var pid: pid_t = 0
        AXUIElementGetPid(window, &pid)
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(pid))
        _ = AXMessagingPolicy.applyTimeout(window)
        let enhancedKey = "AXEnhancedUserInterface" as CFString
        var enhancedRef: CFTypeRef?
        let hadEnhanced = AXUIElementCopyAttributeValue(appElement, enhancedKey, &enhancedRef) == .success
            && ((enhancedRef as? NSNumber)?.boolValue ?? false)
        if hadEnhanced { AXUIElementSetAttributeValue(appElement, enhancedKey, kCFBooleanFalse) }
        defer { if hadEnhanced { AXUIElementSetAttributeValue(appElement, enhancedKey, kCFBooleanTrue) } }

        // size → position → size converges for windows that clamp; re-check up to three times.
        for _ in 0..<3 {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, pointValue)
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            if frame(of: window).map({ abs($0.origin.x - point.x) <= 1 && abs($0.origin.y - point.y) <= 1
                                        && abs($0.width - size.width) <= 1 && abs($0.height - size.height) <= 1 }) ?? true { break }
        }
        guard var actual = frame(of: window) else { return quartzFrame }
        if let area {
            let fixed = WindowFit.shifted(actual, into: area)
            if fixed.origin != actual.origin {
                var p = fixed.origin
                if let v = AXValueCreate(.cgPoint, &p) { AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, v) }
                actual = frame(of: window) ?? fixed
            }
        }
        return actual
    }

    nonisolated static func origin(of window: AXUIElement) -> CGPoint? {
        var posRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posRef) == .success,
              let posRef, CFGetTypeID(posRef) == AXValueGetTypeID()
        else { return nil }
        var p = CGPoint.zero
        AXValueGetValue(posRef as! AXValue, .cgPoint, &p)
        return p
    }

    nonisolated static func frame(of window: AXUIElement) -> CGRect? {
        var sizeRef: CFTypeRef?
        guard let p = origin(of: window),
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let sizeRef, CFGetTypeID(sizeRef) == AXValueGetTypeID()
        else { return nil }
        var s = CGSize.zero
        AXValueGetValue(sizeRef as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    private static func screenContaining(_ window: AXUIElement, primaryMaxY: CGFloat) -> NSScreen? {
        guard let f = frame(of: window) else { return nil }
        let center = CGPoint(x: f.midX, y: primaryMaxY - f.midY)
        return NSScreen.screens.first { $0.frame.contains(center) }
    }

    /// The focused window's AppKit (bottom-left origin) frame, for drag tracking only.
    static func frontmostWindowFrameCocoa() -> CGRect? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        var ref: CFTypeRef?
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(app.processIdentifier))
        guard AXUIElementCopyAttributeValue(appElement,
                                            kAXFocusedWindowAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID(),
              let primary = NSScreen.screens.first?.frame.maxY,
              let quartz = frame(of: AXMessagingPolicy.applyTimeout(ref as! AXUIElement)) else { return nil }
        return CGRect(x: quartz.minX, y: primary - quartz.maxY, width: quartz.width, height: quartz.height)
    }

    /// Returns the CoreGraphics window ID of the frontmost other app's focused window, if accessible.
    static func frontmostWindowCGID() -> CGWindowID? {
        guard AXIsProcessTrusted(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        var ref: CFTypeRef?
        let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(app.processIdentifier))
        guard AXUIElementCopyAttributeValue(appElement,
                                            kAXFocusedWindowAttribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return AXWindowReader.cgWindowID(for: AXMessagingPolicy.applyTimeout(ref as! AXUIElement))
    }
}

/// Serial background Accessibility reader for `SnapDragMonitor` so drag events never block `@MainActor`.
private final class SnapAXProbe: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.katikati.snap.ax", qos: .userInteractive)
    private var lock = os_unfair_lock_s()
    private var pollInFlight = false
    private var cachedPressID: UInt64 = 0
    private var cachedWindow: AXUIElement?

    func seed(pressID: UInt64,
              pid: pid_t,
              primaryMaxY: CGFloat,
              completion: @escaping @MainActor @Sendable (UInt64, CGRect?, CGPoint?) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.cachedPressID = pressID
            self.cachedWindow = nil
            let appElement = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(pid))
            var ref: CFTypeRef?
            guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &ref) == .success,
                  let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else {
                DispatchQueue.main.async { completion(pressID, nil, nil) }
                return
            }
            let window = AXMessagingPolicy.applyTimeout(ref as! AXUIElement)
            guard let quartz = WindowSnapService.frame(of: window) else {
                DispatchQueue.main.async { completion(pressID, nil, nil) }
                return
            }
            self.cachedWindow = window
            let cocoa = CGRect(x: quartz.minX, y: primaryMaxY - quartz.maxY, width: quartz.width, height: quartz.height)
            DispatchQueue.main.async { completion(pressID, cocoa, quartz.origin) }
        }
    }

    func pollOrigin(pressID: UInt64, completion: @escaping @MainActor @Sendable (UInt64, CGPoint?) -> Void) {
        os_unfair_lock_lock(&lock)
        if pollInFlight {
            os_unfair_lock_unlock(&lock)
            return
        }
        pollInFlight = true
        os_unfair_lock_unlock(&lock)

        queue.async { [weak self] in
            guard let self else { return }
            defer {
                os_unfair_lock_lock(&self.lock)
                self.pollInFlight = false
                os_unfair_lock_unlock(&self.lock)
            }
            guard self.cachedPressID == pressID, let window = self.cachedWindow else { return }
            let origin = WindowSnapService.origin(of: window)
            DispatchQueue.main.async { completion(pressID, origin) }
        }
    }

    func clear() {
        queue.async { [weak self] in
            self?.cachedPressID = 0
            self?.cachedWindow = nil
        }
    }
}

/// Non-intercepting drag-to-edge monitor (G3). It observes mouse drags only while the setting is
/// on, draws a ghost of the planned zone, and applies it after release. `DragController` is untouched.
@MainActor
final class SnapDragMonitor {
    private var monitors: [Any] = []
    private var activeZone: SnapZonePlanner.Zone?
    private var session = SnapDragSession()
    private let axProbe = SnapAXProbe()
    private var style = SnapPreviewStyle.outline
    private var edgeMargin: CGFloat = 12
    private var preview: NSPanel?
    /// MD-2: when the pointer first touched each seam edge group. Its own edge resolves a snap only
    /// once the pointer has rested there for `SnapGaps.seamDwell`; a crossing never does.
    private var seamHold: (key: String, since: Date)?
    /// SN-3: a shake during a *window* drag opens the picker; samples are fed only from `dragged()`,
    /// which is gated on `session.isTracking`, so text selection and scrollbar drags never reach it.
    private var shakeGate = SnapShakeGate()
    private var shakeOpened = false
    private var dragPasteboardChangeCountAtPress = 0

    func setEnabled(_ enabled: Bool, style: SnapPreviewStyle, edgeMargin: CGFloat = 12) {
        self.style = style
        self.edgeMargin = edgeMargin
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard monitors.isEmpty else { return }
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dragged() }
        })
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] _ in
            MainActor.assumeIsolated { self?.released() }
        })
        if let localUp = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.released() }
            return event
        } {
            monitors.append(localUp)
        }
    }

    private func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        shakeGate.endPress()
        shakeOpened = false
        session.reset()
        axProbe.clear()
        seamHold = nil
        activeZone = nil
        preview?.orderOut(nil)
        preview = nil
    }

    private func dragged() {
        let mouse = NSEvent.mouseLocation
        if session.isIdle {
            let pressID = session.beginPress(at: mouse)
            guard AXIsProcessTrusted(),
                  let app = NSWorkspace.shared.frontmostApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                  let primaryMaxY = NSScreen.screens.first?.frame.maxY else {
                session.applySeed(pressID: pressID, windowFrameCocoa: nil, windowOriginQuartz: nil)
                return
            }
            axProbe.seed(pressID: pressID, pid: app.processIdentifier, primaryMaxY: primaryMaxY) { [weak self] id, cocoa, origin in
                self?.session.applySeed(pressID: id, windowFrameCocoa: cocoa, windowOriginQuartz: origin)
            }
            shakeGate.beginPress(pressID)
            shakeOpened = false
            dragPasteboardChangeCountAtPress = NSPasteboard(name: .drag).changeCount
            return
        }
        if let pressID = session.seededPressID {
            axProbe.pollOrigin(pressID: pressID) { [weak self] id, currentOrigin in
                guard let self, self.session.observeWindowOrigin(currentOrigin, pressID: id) else { return }
                self.evaluateZone(at: NSEvent.mouseLocation)
            }
            return
        }
        guard session.isTracking else { return }
        if feedShake(mouse) { return }
        evaluateZone(at: mouse)
    }

    /// SN-3: one picker per drag. A file drag is Shake to shelf's gesture, not ours, so it is skipped
    /// outright — the two watchers then can never both fire for one gesture.
    private func feedShake(_ mouse: CGPoint) -> Bool {
        if shakeOpened { return true }
        let dragBoard = NSPasteboard(name: .drag)
        if dragBoard.changeCount != dragPasteboardChangeCountAtPress,
           dragBoard.availableType(from: [.fileURL]) != nil { return false }
        guard shakeGate.add(x: Double(mouse.x), at: ProcessInfo.processInfo.systemUptime) else { return false }
        shakeOpened = true
        activeZone = nil
        preview?.orderOut(nil)
        SnapPickerController.shared.present()
        return true
    }

    private func evaluateZone(at mouse: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) else {
            activeZone = nil
            preview?.orderOut(nil)
            return
        }
        let area = WindowSnapService.workArea(of: screen)
        let gaps = SnapGaps.current()
        let suppressed = suppressedSeamEdges(for: screen, area: area, at: mouse)
        let layout: SnapZonePlanner.Layout = NSEvent.modifierFlags.contains(.option) ? .thirds : .edgesAndCorners
        let previous = layout == .edgesAndCorners ? activeZone.flatMap {
            (![SnapPosition.leftThird, .centerThird, .rightThird].contains($0.position)
             && $0.frame == SnapZonePlanner.previewFrame(for: $0.position, in: area, gaps: gaps)
             && $0.frame.insetBy(dx: -8, dy: -8).contains(mouse)) ? $0 : nil
        } : nil
        guard let zone = previous ?? SnapZonePlanner.resolve(
            at: mouse, in: area, layout: layout, edgeMargin: edgeMargin, gaps: gaps, suppressed: suppressed
        ) else {
            activeZone = nil
            preview?.orderOut(nil)
            return
        }
        activeZone = zone
        show(zone)
    }

    /// MD-2: edges of this display that are seams to a neighbour *and* that the pointer is touching.
    /// Empty while `⌥` is held (the user asked for thirds explicitly) and once the dwell has elapsed,
    /// so deliberately parking the pointer on a seam still snaps.
    private func suppressedSeamEdges(for screen: NSScreen, area: CGRect, at mouse: CGPoint) -> Set<ScreenEdge> {
        guard !NSEvent.modifierFlags.contains(.option),
              let uuid = DisplayIdentity.uuidString(for: screen) else {
            seamHold = nil
            return []
        }
        let displays = DisplayIdentity.topologyDisplays()
        guard displays.count > 1 else { seamHold = nil; return [] }
        let seams = ScreenEdgeTopology.resolve(displays: displays).seamEdges(for: uuid)
        guard !seams.isEmpty else { seamHold = nil; return [] }
        let margin = max(1, edgeMargin)
        var touching: Set<ScreenEdge> = []
        if mouse.x <= area.minX + margin { touching.insert(.left) }
        if mouse.x >= area.maxX - margin { touching.insert(.right) }
        if mouse.y >= area.maxY - margin { touching.insert(.top) }
        if mouse.y <= area.minY + margin { touching.insert(.bottom) }
        let relevant = seams.intersection(touching)
        guard !relevant.isEmpty else {
            seamHold = nil
            return []
        }
        let key = relevant.map(\.rawValue).sorted().joined(separator: ",")
        let since = seamHold?.key == key ? (seamHold?.since ?? Date()) : Date()
        seamHold = (key, since)
        return Date().timeIntervalSince(since) >= SnapGaps.seamDwell ? [] : relevant
    }

    private func released() {
        let zone = session.finishPress(activeZone: activeZone)
        shakeGate.endPress()
        axProbe.clear()
        activeZone = nil
        preview?.orderOut(nil)
        // The shake already answered this drag; a release must not also snap it to an edge.
        if shakeOpened {
            shakeOpened = false
            return
        }
        guard let zone else { return }
        WindowSnapService.apply(zone.position)
    }

    private func show(_ zone: SnapZonePlanner.Zone) {
        guard style.drawsPreview else {
            preview?.orderOut(nil)
            return
        }
        let panel: NSPanel
        if let preview {
            panel = preview
        } else {
            let created = NSPanel(contentRect: zone.frame, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
            created.level = .floating
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = false
            created.ignoresMouseEvents = true
            created.isReleasedWhenClosed = false
            created.contentView = SnapPreviewView(style: style)
            preview = created
            panel = created
        }
        (panel.contentView as? SnapPreviewView)?.apply(style)
        panel.setFrame(zone.frame, display: true)
        panel.orderFrontRegardless()
    }
}

private final class SnapPreviewView: NSView {
    init(style: SnapPreviewStyle) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.borderWidth = 2
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        apply(style)
    }
    required init?(coder: NSCoder) { nil }

    func apply(_ style: SnapPreviewStyle) {
        layer?.backgroundColor = style == .filled
            ? NSColor.controlAccentColor.withAlphaComponent(0.16).cgColor : NSColor.clear.cgColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - Green button

/// A press that resolved to a green button: the window, the button, where they were when the press
/// landed, and the input generation it belongs to. The AX element is not `Sendable`, but it crosses
/// from the tap thread to the main thread once and Accessibility calls are themselves thread-safe.
struct GreenButtonPress: @unchecked Sendable {
    let target: GreenButtonZoomTarget
    let generation: UInt64
    let flags: CGEventFlags
}

struct GreenButtonZoomTarget: @unchecked Sendable {
    let window: AXUIElement
    let frame: CGRect
    let buttonFrame: CGRect
    let pid: pid_t
    let button: AXUIElement?
    let windowID: CGWindowID?
    /// A zoom button may still do the app's own zoom when a frame write is refused; a fullscreen
    /// button must not be pressed, because that creates the Space this feature exists to avoid.
    let allowsNativeFallback: Bool
    /// The window's own full-screen control, when it has one. ⌥-click is the native escape hatch and
    /// presses this instead of the frame write, which is the only press that should create a Space.
    let fullScreenButton: AXUIElement?

    /// The press resolver fills every field. The defaults keep the frozen fullscreen-intent monitor's
    /// cached-snapshot constructor compiling; the tap no longer consults that cache.
    init(window: AXUIElement, frame: CGRect, buttonFrame: CGRect, pid: pid_t,
         button: AXUIElement? = nil, windowID: CGWindowID? = nil, allowsNativeFallback: Bool = true,
         fullScreenButton: AXUIElement? = nil) {
        self.window = window
        self.frame = frame
        self.buttonFrame = buttonFrame
        self.pid = pid
        self.button = button
        self.windowID = windowID
        self.allowsNativeFallback = allowsNativeFallback
        self.fullScreenButton = fullScreenButton
    }
}

/// Maximizes a pressed green button, resolved from the window under the pointer at press time —
/// never from a cached snapshot, which is what used to let a click fall through or vanish.
@MainActor
final class GreenButtonZoomTap: ObservableObject {
    static let shared = GreenButtonZoomTap()

    @Published private(set) var isRunning = false
    /// The system disabled the tap, or Accessibility was revoked. A relaunch (or granting the
    /// permission again) clears it.
    @Published private(set) var isPaused = false

    private struct RememberedFrame {
        let original: CGRect
        var maximized: CGRect
    }

    private var thread: GreenButtonZoomTapThread?
    /// Frames to return to after a maximize, keyed by the window server's id (in memory, lost on relaunch).
    private var remembered: [CGWindowID: RememberedFrame] = [:]
    private var applying = false
    private let writer = DispatchQueue(label: "com.katikati.app.green-button-write", qos: .userInitiated)
    private let logger = Logger(subsystem: "com.katikati.app", category: "green-button")

    private init() {}

    func start() {
        guard thread == nil, !isPaused else { return }
        guard AXIsProcessTrusted() else {
            isRunning = false
            return
        }
        let thread = GreenButtonZoomTapThread(
            onDisable: { [weak self] in
                DispatchQueue.main.async {
                    self?.isPaused = true
                    self?.stop()
                }
            },
            onPress: { [weak self] press in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.apply(press) }
                }
            }
        )
        self.thread = thread
        thread.start()
        isRunning = true
    }

    func stop() {
        thread?.stop()
        thread = nil
        remembered.removeAll()
        isRunning = false
    }

    /// Kept for `FullscreenIntentMonitor`, which still feeds a cached target. The tap resolves the
    /// button itself at press time, so this is only a hint and a stale one can no longer eat a click.
    func cache(_ target: GreenButtonZoomTarget?) {}

    /// The maximize/restore half, on the main thread: screen geometry, the write and tiling.
    fileprivate func apply(_ press: GreenButtonPress) {
        guard !applying, let primary = NSScreen.screens.first?.frame else { return }
        guard InputSuspension.shared.permits(press.generation) else { return }
        let target = press.target
        guard let key = target.windowID else { return }
        let cocoaCenter = CGPoint(x: target.frame.midX, y: primary.maxY - target.frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(cocoaCenter) }) ?? NSScreen.main else { return }
        let area = WindowSnapService.workArea(of: screen)
        let quartzArea = CGRect(origin: SnapPosition.accessibilityOrigin(of: area, primaryMaxY: primary.maxY),
                                size: area.size)
        let previous = remembered[key]
        let action = GreenButtonZoom.toggle(current: target.frame, area: quartzArea,
                                           original: previous?.original, maximized: previous?.maximized)
        let destination: CGRect
        switch action {
        case .fill:
            remembered[key] = RememberedFrame(original: target.frame, maximized: quartzArea)
            destination = quartzArea
        case .restore(let frame):
            remembered[key] = nil
            destination = WindowFit.fitted(frame, into: quartzArea)
        case .shrink:
            destination = GreenButtonZoom.fallbackRestore(in: quartzArea)
        }
        if remembered.count > 64, let oldest = remembered.keys.first { remembered.removeValue(forKey: oldest) }
        applying = true
        logger.info("green-button act window=\(key) action=\(Self.name(of: action), privacy: .public) from=\(Self.rect(target.frame), privacy: .public) to=\(Self.rect(destination), privacy: .public) area=\(Self.rect(quartzArea), privacy: .public)")
        write(target: target, destination: destination, area: quartzArea,
              generation: press.generation, action: action)
    }

    /// Off the main thread: an app that commits its size late must not stall input. Reads back, tries
    /// once more, then hands the click to the app's own zoom button when the frame was refused.
    private func write(target: GreenButtonZoomTarget, destination: CGRect, area: CGRect,
                       generation: UInt64, action: GreenButtonZoom.Action) {
        writer.async { [weak self] in
            WindowSnapService.place(target.window, quartzFrame: destination, within: area)
            var actual = WindowSnapService.frame(of: target.window)
            if let read = actual, !WindowFit.isNearlyEqual(read, destination, tolerance: GreenButtonZoom.toggleTolerance) {
                Thread.sleep(forTimeInterval: 0.12)
                WindowSnapService.place(target.window, quartzFrame: destination, within: area)
                actual = WindowSnapService.frame(of: target.window)
            }
            let readback = actual
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.applying = false
                guard InputSuspension.shared.permits(generation) else { return }
                let took = readback.map { WindowFit.isNearlyEqual($0, destination, tolerance: 12) } ?? false
                guard let windowID = target.windowID else { return }
                self.logger.info("green-button settled window=\(windowID) took=\(took) readback=\(readback.map(Self.rect) ?? "none", privacy: .public)")
                if took {
                    guard case .fill = action else { return }
                    if let readback { self.remembered[windowID]?.maximized = readback }
                    TilingEngine.shared.releaseWindow(cgWindowID: windowID)
                    return
                }
                // Refused. A zoom button can still zoom itself; a fullscreen button would create the
                // Space this feature exists to avoid, so it is left alone.
                if case .fill = action {
                    self.remembered[windowID] = nil
                    if target.allowsNativeFallback, let button = target.button {
                        self.logger.info("green-button fallback-press window=\(windowID)")
                        AXUIElementPerformAction(button, kAXPressAction as CFString)
                    } else {
                        self.logger.info("green-button refused window=\(windowID) no-fallback")
                    }
                } else {
                    self.remembered[windowID] = nil
                }
            }
        }
    }

    private static func name(of action: GreenButtonZoom.Action) -> String {
        switch action {
        case .fill: return "fill"
        case .restore: return "restore"
        case .shrink: return "shrink"
        }
    }

    /// `x,y wxh` with whole points, so a log line can be compared with an AX frame read by hand.
    private static func rect(_ frame: CGRect) -> String {
        "\(Int(frame.origin.x.rounded())),\(Int(frame.origin.y.rounded())) \(Int(frame.width.rounded()))x\(Int(frame.height.rounded()))"
    }
}

/// Owns the tap and its thread. The repo's input-hygiene rule keeps an active tap off the main run
/// loop, so the click is detected here and only the resize hops to the main thread.
final class GreenButtonZoomTapThread: @unchecked Sendable {
    private let onPress: @Sendable (GreenButtonPress) -> Void
    private let onDisable: @Sendable () -> Void
    private var disabled = false
    private let logger = Logger(subsystem: "com.katikati.app", category: "green-button")
    private static let log = Logger(subsystem: "com.katikati.app", category: "green-button")
    private var lifecycleLock = os_unfair_lock_s()
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var tap: CFMachPort?
    private var stopping = false
    /// Resolved on the tap thread and consumed by the release.
    private var pendingPress: GreenButtonPress?

    init(onDisable: @escaping @Sendable () -> Void,
         onPress: @escaping @Sendable (GreenButtonPress) -> Void) {
        self.onDisable = onDisable
        self.onPress = onPress
    }

    /// No longer consulted: the press resolves the button from the window under the pointer. Kept so
    /// the frozen fullscreen-intent monitor's call sites keep compiling.
    func cache(_ target: GreenButtonZoomTarget?) {}

    func start() {
        withLock {
            guard thread == nil else { return }
            stopping = false
            let thread = Thread { [weak self] in self?.run() }
            thread.name = "com.katikati.app.green-button-tap"
            thread.qualityOfService = .userInteractive
            self.thread = thread
            thread.start()
        }
    }

    func stop() {
        let (loop, port) = withLock {
            stopping = true
            return (runLoop, tap)
        }
        if let port { CGEvent.tapEnable(tap: port, enable: false) }
        if let loop {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) {
                if let port { CFMachPortInvalidate(port) }
                CFRunLoopStop(loop)
            }
            CFRunLoopWakeUp(loop)
        }
        withLock {
            thread = nil
            runLoop = nil
            tap = nil
        }
        logger.info("green-button tap stopped")
    }

    private func run() {
        autoreleasepool {
            let mask = (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
                | (CGEventMask(1) << CGEventType.leftMouseUp.rawValue)
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: mask,
                callback: Self.callback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                logger.error("green-button event-tap-create-failed")
                return
            }
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            let currentLoop = CFRunLoopGetCurrent()
            let shouldStop = withLock {
                self.tap = tap
                runLoop = currentLoop
                return stopping
            }
            guard !shouldStop else {
                CFMachPortInvalidate(tap)
                return
            }
            CFRunLoopAddSource(currentLoop, source, .commonModes)
            logger.info("green-button tap active")
            if !withLock({ stopping }) { CFRunLoopRun() }
            CFMachPortInvalidate(tap)
        }
    }

    private static let callback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let owner = Unmanaged<GreenButtonZoomTapThread>.fromOpaque(userInfo).takeUnretainedValue()
        return owner.handle(type: type, event: event) ? nil : Unmanaged.passUnretained(event)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        // Measured here, so the log answers "did our callback stall input?" itself: CGGetEventTapList
        // reports event age, which a sleep/wake or a queued synthetic event inflates.
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let micros = (DispatchTime.now().uptimeNanoseconds - started) / 1_000
            if micros > 20_000 {
                logger.info("green-button callback type=\(type.rawValue) took \(micros) µs")
            }
        }
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            let wasActive = withLock {
                guard !stopping, !disabled else { return false }
                disabled = true
                return true
            }
            guard wasActive else { return false }
            pendingPress = nil
            logger.fault("green-button tap disabled type=\(type.rawValue)")
            onDisable()
        case .leftMouseDown:
            pendingPress = nil
            guard !disabled, !stopping else { return false }
            guard let target = Self.resolveTarget(at: event.location) else { return false }
            // ⌥ is the native-full-screen escape hatch; the other three modifiers belong to the app.
            // Either way a modifier press is handed to macOS rather than maximized — except ⌥ on a
            // window that really has a full-screen control, which the release presses (see below).
            if GreenButtonZoom.isModifierPress(event.flags) {
                guard event.flags.contains(.maskAlternate), target.fullScreenButton != nil else { return false }
            }
            let generation = InputSuspension.shared.generation
            guard InputSuspension.shared.permits(generation) else { return false }
            pendingPress = GreenButtonPress(target: target, generation: generation, flags: event.flags)
            return true
        case .leftMouseUp:
            defer { pendingPress = nil }
            guard let press = pendingPress else { return false }
            // The release decides whether this was a click: a drag off the button must not maximize.
            // The press was already swallowed, so the release is swallowed with it.
            guard GreenButtonZoom.isWithinPressTolerance(event.location, buttonFrame: press.target.buttonFrame),
                  InputSuspension.shared.permits(press.generation) else { return true }
            if press.flags.contains(.maskAlternate), let fullScreen = press.target.fullScreenButton {
                logger.info("green-button native-fullscreen window=\(press.target.windowID ?? 0)")
                // Off the tap thread: entering full screen animates for about a second, and the tap
                // must return its event immediately or every click on the system waits with it.
                Self.log.info("green-button native-fullscreen dispatched window=\(press.target.windowID ?? 0)")
                DispatchQueue.global(qos: .userInitiated).async {
                    AXUIElementPerformAction(fullScreen, kAXPressAction as CFString)
                }
                return true
            }
            guard !GreenButtonZoom.isModifierPress(press.flags) else { return true }
            onPress(press)
            return true
        default:
            break
        }
        return false
    }

    /// Resolve the green button under a press. The window list is scanned first and costs no
    /// cross-process wait; only a press in the traffic-light band asks the owning app anything, with
    /// a short timeout, so an unresponsive app delays this one click and nothing else.
    private static func resolveTarget(at point: CGPoint) -> GreenButtonZoomTarget? {
        guard AXIsProcessTrusted() else { return nil }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                 kCGNullWindowID) as? [[String: Any]] ?? []
        guard let front = GreenButtonHitTest.frontWindow(at: point, in: windows,
                                                        ownPID: ProcessInfo.processInfo.processIdentifier) else {
            log.debug("green-button miss at \(Int(point.x)),\(Int(point.y)): no window there")
            return nil
        }
        guard GreenButtonHitTest.isInZoomArea(point, windowBounds: front.frame) else { return nil }
        guard let app = NSRunningApplication(processIdentifier: front.pid) else {
            log.debug("green-button miss window=\(front.windowID): no running application")
            return nil
        }
        let bundle = app.bundleIdentifier
        if GreenButtonExceptions.excludes(bundleIdentifier: bundle, in: GreenButtonExceptions.stored()) {
            log.info("green-button excluded window=\(front.windowID) bundle=\(bundle ?? "unknown", privacy: .public)")
            return nil
        }

        // Every call here runs inside the event tap, so an unresponsive app must cost one short
        // timeout, not the default multi-second messaging wait: the system-wide element carries the
        // timeout into the hit test itself, and each element the walk touches gets its own.
        let system = AXMessagingPolicy.applyTimeout(AXUIElementCreateSystemWide(), seconds: 0.25)
        var element: AXUIElement?
        let hitError = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element)
        guard hitError == .success, let element else {
            log.debug("green-button miss window=\(front.windowID): hit test error \(hitError.rawValue)")
            return nil
        }
        AXMessagingPolicy.applyTimeout(element, seconds: 0.25)
        guard let window = topLevelWindow(from: element) else {
            log.debug("green-button miss window=\(front.windowID): no window above the element")
            return nil
        }
        guard pid(of: window) == front.pid else {
            log.debug("green-button miss window=\(front.windowID): element belongs to another process")
            return nil
        }
        AXMessagingPolicy.applyTimeout(window, seconds: 0.25)
        guard WindowSnapService.isTileable(window) else {
            log.debug("green-button miss window=\(front.windowID): window is not tileable")
            return nil
        }
        guard let button = greenButton(in: window, containing: point) else {
            log.debug("green-button miss window=\(front.windowID): no green button at the press")
            return nil
        }
        guard let windowID = AXWindowReader.cgWindowID(for: window),
              let frame = WindowSnapService.frame(of: window) else {
            log.debug("green-button miss window=\(front.windowID): no window id or frame")
            return nil
        }
        log.info("green-button hit window=\(windowID) bundle=\(bundle ?? "unknown", privacy: .public) button=\(button.allowsNativeFallback ? "zoom" : "fullscreen", privacy: .public) frame=\(Int(frame.origin.x)),\(Int(frame.origin.y)) \(Int(frame.width))x\(Int(frame.height))")
        return GreenButtonZoomTarget(window: window, frame: frame, buttonFrame: button.frame,
                                     pid: front.pid, button: button.element,
                                     windowID: windowID, allowsNativeFallback: button.allowsNativeFallback,
                                     fullScreenButton: nativeFullScreenButton(in: window))
    }

    /// The zoom button leads: it exists on every standard window and can fall back to the app's own
    /// zoom. Some games and players only expose the fullscreen button, which the frame write avoids
    /// pressing because that would create a new Space.
    private static func greenButton(in window: AXUIElement, containing point: CGPoint)
        -> (element: AXUIElement, frame: CGRect, allowsNativeFallback: Bool)? {
        let candidates: [(attribute: String, allowsNativeFallback: Bool)] = [
            (kAXZoomButtonAttribute as String, true),
            (kAXFullScreenButtonAttribute as String, false),
        ]
        for candidate in candidates {
            guard let button = elementAttribute(window, candidate.attribute) else { continue }
            AXMessagingPolicy.applyTimeout(button, seconds: 0.25)
            guard boolAttribute(button, kAXEnabledAttribute as String, default: true),
                  let frame = WindowSnapService.frame(of: button),
                  frame.insetBy(dx: -3, dy: -3).contains(point) else { continue }
            return (button, frame, candidate.allowsNativeFallback)
        }
        return nil
    }

    /// The window's full-screen control, which ⌥-click presses so the native path still enters full
    /// screen (macOS alone would only zoom the window).
    private static func nativeFullScreenButton(in window: AXUIElement) -> AXUIElement? {
        guard let button = elementAttribute(window, kAXFullScreenButtonAttribute as String) else { return nil }
        AXMessagingPolicy.applyTimeout(button, seconds: 0.25)
        guard boolAttribute(button, kAXEnabledAttribute as String, default: true) else { return nil }
        return button
    }

    /// An application element answers a role query by switching a Chromium app's renderers into full
    /// accessibility mode for the rest of the process's life, so the walk stops before it.
    private static func topLevelWindow(from element: AXUIElement) -> AXUIElement? {
        guard !isApplicationElement(element) else { return nil }
        if role(of: element) == kAXWindowRole { return element }
        for attribute in [kAXWindowAttribute as String, kAXTopLevelUIElementAttribute as String] {
            if let window = elementAttribute(element, attribute) {
                AXMessagingPolicy.applyTimeout(window, seconds: 0.25)
                if role(of: window) == kAXWindowRole { return window }
            }
        }
        var current = element
        for _ in 0..<8 {
            guard let parent = elementAttribute(current, kAXParentAttribute as String) else { return nil }
            AXMessagingPolicy.applyTimeout(parent, seconds: 0.25)
            if isApplicationElement(parent) { return nil }
            if role(of: parent) == kAXWindowRole { return parent }
            current = parent
        }
        return nil
    }

    private static func isApplicationElement(_ element: AXUIElement) -> Bool {
        var elementPID: pid_t = 0
        AXUIElementGetPid(element, &elementPID)
        guard elementPID != 0 else { return false }
        return CFEqual(element, AXUIElementCreateApplication(elementPID))
    }

    private static func role(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func pid(of element: AXUIElement) -> pid_t? {
        var elementPID: pid_t = 0
        AXUIElementGetPid(element, &elementPID)
        return elementPID == 0 ? nil : elementPID
    }

    private static func elementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String, default defaultValue: Bool) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value else { return defaultValue }
        return (value as? Bool) ?? defaultValue
    }

    private func withLock<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(&lifecycleLock)
        defer { os_unfair_lock_unlock(&lifecycleLock) }
        return body()
    }

}
