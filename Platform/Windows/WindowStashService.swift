// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Stashing/StashManager.swift.
// The plan and reveal strip are KatiKati types; this file only moves and restores windows.

import AppKit
import ApplicationServices
import Foundation
import OSLog

/// One window that is currently tucked past a screen edge. Persisted so a crash cannot strand a
/// window off-screen: the next launch moves it back to `revealedFrame` and forgets it.
struct StashedWindowRecord: Codable, Equatable, Sendable {
    var pid: pid_t
    var windowID: UInt32
    /// Cocoa (bottom-left origin) frames, the same space `WindowStashPlan` works in.
    var revealedFrame: CGRect
    var stashedFrame: CGRect
    var revealZone: CGRect
    var edge: WindowStashEdge
    var stashedAt: Date
}

/// Small JSON store for pending stashes. `UserDefaults` rather than a file: the payload is a handful
/// of rectangles and it must be readable before any window exists on launch.
final class StashStore {
    static let defaultsKey = "com.katikati.windowStash.entries"

    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var records: [StashedWindowRecord] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? decoder.decode([StashedWindowRecord].self, from: data) else { return [] }
        return decoded
    }

    func save(_ records: [StashedWindowRecord]) {
        guard !records.isEmpty else {
            defaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        guard let data = try? encoder.encode(records) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    func clear() {
        defaults.removeObject(forKey: Self.defaultsKey)
    }
}

/// Pending restash checks, one per revealed window. Extracted from `WindowStashService` so a test can
/// show that revealing a second window leaves the first window's timer running.
@MainActor
final class WindowRestashTimers {
    private var tasks: [Int: Task<Void, Never>] = [:]
    private let intervalNanoseconds: UInt64

    init(intervalNanoseconds: UInt64 = 700_000_000) {
        self.intervalNanoseconds = intervalNanoseconds
    }

    var scheduledKeys: Set<Int> { Set(tasks.keys) }

    /// Runs `check` once per interval until it returns true. Only `key`'s previous timer is replaced.
    func schedule(key: Int, check: @escaping @MainActor () -> Bool) {
        tasks[key]?.cancel()
        tasks[key] = Task { @MainActor [weak self] in
            defer { self?.tasks[key] = nil }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: intervalNanoseconds)
                guard !Task.isCancelled else { return }
                if check() { return }
            }
        }
    }

    func cancel(key: Int) {
        tasks[key]?.cancel()
        tasks[key] = nil
    }

    func cancelAll() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }
}

/// Phase 4: tuck the focused window mostly past the screen edge, restore it from its sliver or from
/// the Stash shortcut, and put everything back when the app quits.
///
/// Scope matches the plan: no full-screen windows, nothing for windows Accessibility refuses to move,
/// and no cross-Space stashing. The reveal strip reuses `MusicEdgeStash` through `WindowStashPlan`.
@MainActor
final class WindowStashService {
    static let shared = WindowStashService()

    /// Written by `AppSettingsStore.setWindowStashEnabled`; read here so the service needs no store
    /// reference at the call sites that only have an action.
    static let enabledDefaultsKey = "com.katikati.windowStash.enabled"

    private let log = Logger(subsystem: "com.katikati.app", category: "window-stash")
    private let store: StashStore
    private var records: [Int: StashedWindowRecord] = [:]
    private var revealedKeys: Set<Int> = []
    private var monitor: Any?
    private let restashTimers = WindowRestashTimers()

    init(store: StashStore = StashStore()) {
        self.store = store
        for record in store.records {
            records[Int(record.windowID)] = record
        }
    }

    var stashedCount: Int { records.count }
    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledDefaultsKey) }

    /// Stash the focused window, or restore it when it is already stashed.
    @discardableResult
    func toggleFocusedWindow() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let context = WindowSnapService.focusedWindowContext() else { return false }
        let key = WindowSnapService.historyKey(for: context.window)

        if records[key] != nil {
            restore(key: key)
            return true
        }
        guard isEnabled else { return false }
        guard let plan = WindowStashPlan.plan(for: context.cocoaFrame, in: context.workArea),
              let windowID = AXWindowReader.cgWindowID(for: context.window) else { return false }

        WindowSnapService.place(context.window,
                                quartzFrame: context.quartz(plan.stashedFrame),
                                within: nil)
        var pid: pid_t = 0
        AXUIElementGetPid(context.window, &pid)
        records[key] = StashedWindowRecord(pid: pid,
                                           windowID: windowID,
                                           revealedFrame: plan.revealedFrame,
                                           stashedFrame: plan.stashedFrame,
                                           revealZone: plan.revealZone,
                                           edge: plan.edge,
                                           stashedAt: Date())
        revealedKeys.remove(key)
        persist()
        installMonitor()
        log.debug("stashed window \(windowID) on the \(plan.edge.rawValue, privacy: .public) edge")
        return true
    }

    /// Restore every stashed window. Called when the feature is switched off and on quit.
    func restoreAll() {
        // Keep the persisted records if Accessibility was revoked; the next authorized launch can recover them.
        guard AXIsProcessTrusted() else { return }
        for key in Array(records.keys) { restore(key: key) }
    }

    /// Launch recovery: a stashed window from a previous run comes back fully on screen. The stash
    /// is not resumed, because the geometry may be from a display that is no longer attached.
    func restorePersistedStashes() {
        // Without Accessibility nothing can be moved; keep the records for the next launch instead
        // of clearing them and leaving the window parked off-screen.
        guard AXIsProcessTrusted() else { return }
        for record in store.records {
            if let window = element(pid: record.pid, windowID: record.windowID) {
                WindowSnapService.place(window,
                                        quartzFrame: quartz(record.revealedFrame),
                                        within: nil)
            }
        }
        records.removeAll()
        revealedKeys.removeAll()
        store.clear()
        removeMonitor()
    }

    // MARK: - Reveal and restash

    private func installMonitor() {
        guard monitor == nil else { return }
        // INPUT-HYGIENE: ALLOW_RESIDENT_MONITOR
        // Installed only while at least one window is stashed; removed as soon as the last is restored.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in self?.handleMouseMove() }
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        cancelRestashTimers()
    }

    private func cancelRestashTimers() {
        restashTimers.cancelAll()
    }

    private func handleMouseMove() {
        guard !records.isEmpty else {
            removeMonitor()
            return
        }
        let mouse = NSEvent.mouseLocation
        for (key, record) in records where !revealedKeys.contains(key) {
            let plan = WindowStashPlan(edge: record.edge,
                                       revealedFrame: record.revealedFrame,
                                       stashedFrame: record.stashedFrame,
                                       revealZone: record.revealZone)
            guard plan.reveals(at: mouse) else { continue }
            reveal(key: key, record: record)
        }
    }

    private func reveal(key: Int, record: StashedWindowRecord) {
        guard let window = element(pid: record.pid, windowID: record.windowID) else {
            forget(key: key)
            return
        }
        WindowSnapService.place(window, quartzFrame: quartz(record.revealedFrame), within: nil)
        revealedKeys.insert(key)
        scheduleRestash(key: key, record: record)
    }

    /// One timer per revealed window, not a permanent polling loop: it stops as soon as the pointer
    /// leaves. `WindowRestashTimers` keys each timer by window, so a second reveal cannot strand the
    /// first one on screen.
    private func scheduleRestash(key: Int, record: StashedWindowRecord) {
        restashTimers.schedule(key: key) { [weak self] in
            guard let self, self.revealedKeys.contains(key) else { return true }
            let mouse = NSEvent.mouseLocation
            guard !record.revealedFrame.insetBy(dx: -8, dy: -8).contains(mouse) else { return false }
            self.hide(key: key, record: record)
            return true
        }
    }

    private func hide(key: Int, record: StashedWindowRecord) {
        revealedKeys.remove(key)
        guard let window = element(pid: record.pid, windowID: record.windowID) else {
            forget(key: key)
            return
        }
        WindowSnapService.place(window, quartzFrame: quartz(record.stashedFrame), within: nil)
    }

    // MARK: - Restore and lookup

    private func restore(key: Int) {
        guard AXIsProcessTrusted() else { return }
        guard let record = records[key] else { return }
        if let window = element(pid: record.pid, windowID: record.windowID) {
            WindowSnapService.place(window, quartzFrame: quartz(record.revealedFrame), within: nil)
        }
        forget(key: key)
    }

    private func forget(key: Int) {
        restashTimers.cancel(key: key)
        records[key] = nil
        revealedKeys.remove(key)
        persist()
        if records.isEmpty { removeMonitor() }
    }

    private func persist() {
        store.save(Array(records.values))
    }

    private func element(pid: pid_t, windowID: UInt32) -> AXUIElement? {
        let app = AXMessagingPolicy.applyTimeout(AXUIElementCreateApplication(pid))
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref) == .success,
              let windows = ref as? [AXUIElement] else { return nil }
        return windows.first { AXWindowReader.cgWindowID(for: $0) == windowID }
    }

    private func quartz(_ cocoa: CGRect) -> CGRect {
        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? 0
        return CGRect(origin: SnapPosition.accessibilityOrigin(of: cocoa, primaryMaxY: primaryMaxY),
                      size: cocoa.size)
    }
}
