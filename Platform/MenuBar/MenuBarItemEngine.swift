//
//  MenuBarItemEngine.swift
//  KatiKati
//
//  TH-6 — native hide and reveal for other apps' menu bar items.
//  The item walk and the rule that an item is known by its bundle identifier plus its name follow
//  Thaw's model (Copyright (Thaw) © 2026 Toni Förster, GPLv3, see NOTICE).
//  Modified for KatiKati, 2026-12-16: no Thaw app, no helper process, no Thaw Bar. Hiding moves the
//  item off the bar with Accessibility and reveal puts back the saved position.
//

import AppKit
import ApplicationServices

/// One live item as the Settings page sees it. The AX element stays private to the engine.
struct MenuBarHiddenLiveItem: Equatable, Sendable {
    let identity: MenuBarHiddenItem
    let displayName: String
}

@MainActor
final class MenuBarItemEngine {
    static let shared = MenuBarItemEngine()

    struct Snapshot: Equatable, Sendable {
        var items: [MenuBarHiddenLiveItem] = []
        var hidden: Set<MenuBarHiddenItem> = []
        var isRevealed = false
        var isTrusted = true
        var hiddenCount = 0
    }

    private struct Saved {
        let element: AXUIElement
        let position: CGPoint
    }

    private let store = MenuBarHiddenStore()
    private var settings = MenuBarHiddenSettings()
    private var elements: [MenuBarHiddenItem: AXUIElement] = [:]
    private var saved: [MenuBarHiddenItem: Saved] = [:]
    private var liveItems: [MenuBarHiddenLiveItem] = []
    private var liveIdentities: [MenuBarHiddenItem] = []
    private var observers: [NSObjectProtocol] = []
    private var started = false
    private(set) var isRevealed = false
    private(set) var isTrusted = true

    /// Starts once. App launch, app quit, a display change and wake are the only moments the bar can
    /// change by itself, so they are the only triggers. Nothing polls.
    func start() {
        guard !started else { return }
        started = true
        settings = store.load()
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.didLaunchApplicationNotification),
            (workspace, NSWorkspace.didTerminateApplicationNotification),
            (workspace, NSWorkspace.didWakeNotification),
            (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        ]
        for (center, name) in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            observers.append(token)
        }
        refresh()
    }

    func snapshot() -> Snapshot {
        refresh()
        return Snapshot(
            items: liveItems,
            hidden: Set(settings.hiddenItems),
            isRevealed: isRevealed,
            isTrusted: isTrusted,
            hiddenCount: saved.count
        )
    }

    /// Flip between hidden and revealed. Returns `false` without Accessibility, so the caller can
    /// say why nothing changed.
    @discardableResult
    func toggle() -> Bool {
        guard AXIsProcessTrusted() else {
            isTrusted = false
            return false
        }
        isRevealed.toggle()
        refresh()
        return true
    }

    /// Add or remove one item from the hidden set and apply it at once.
    func setHidden(_ item: MenuBarHiddenItem, _ hidden: Bool) {
        guard MenuBarHiddenRules.canHide(item) else { return }
        _ = store.setHidden(item, hidden)
        settings = store.load()
        refresh()
    }

    /// Applies the saved choice to the bar as it is now.
    func refresh() {
        settings = store.load()
        let trusted = AXIsProcessTrusted()
        isTrusted = trusted
        guard trusted else {
            // Without Accessibility nothing can be moved or put back. Keep the saved positions so a
            // grant later in the session still restores every item.
            elements = [:]
            liveItems = []
            liveIdentities = []
            return
        }
        let live = scanLive()
        liveItems = live
        liveIdentities = live.map(\.identity)
        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: settings.hiddenItems,
            live: liveIdentities,
            currentlyHidden: Array(saved.keys),
            isRevealed: isRevealed
        )
        // Reveal first: a saved position is always put back before any new hide starts.
        for item in plan.toReveal {
            if let entry = saved.removeValue(forKey: item) {
                _ = setPosition(entry.position, of: entry.element)
            }
        }
        // An item that left the bar with its app has nothing left to restore.
        let liveSet = Set(liveIdentities)
        for item in Array(saved.keys) where !liveSet.contains(item) {
            saved.removeValue(forKey: item)
        }
        let offScreenX = (NSScreen.screens.map(\.frame.minX).min() ?? 0) - 2000
        for item in plan.toHide {
            guard let element = elements[item], let origin = position(of: element) else { continue }
            // An item already off the bar (for example hidden by its own app) is left where it is.
            if origin.x <= offScreenX + 1 { continue }
            if setPosition(CGPoint(x: offScreenX, y: origin.y), of: element) {
                saved[item] = Saved(element: element, position: origin)
            }
        }
    }

    /// Opens the System Settings page where the grant lives, and asks macOS to list KatiKati there.
    func openAccessibilitySettings() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Accessibility walk

    private func scanLive() -> [MenuBarHiddenLiveItem] {
        elements = [:]
        var out: [MenuBarHiddenLiveItem] = []
        var usedNames: [String: Int] = [:]
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for app in NSWorkspace.shared.runningApplications {
            guard let bundle = app.bundleIdentifier,
                  app.processIdentifier != ownPID,
                  !MenuBarHiddenRules.isProtected(MenuBarHiddenItem(bundleIdentifier: bundle, name: ""))
            else { continue }
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.4)
            guard let rawBar = attribute(root, "AXExtrasMenuBar") else { continue }
            let bar = rawBar as! AXUIElement
            guard let children = attribute(bar, kAXChildrenAttribute) as? [AXUIElement] else { continue }
            let appName = app.localizedName ?? bundle
            for child in children {
                guard position(of: child) != nil else { continue }
                let identifier = text(child, kAXIdentifierAttribute)
                let title = text(child, kAXTitleAttribute)
                let description = text(child, kAXDescriptionAttribute)
                let base = [identifier, title, description, appName].first { !$0.isEmpty } ?? appName
                let count = (usedNames[bundle] ?? 0) + 1
                usedNames[bundle] = count
                let name = count > 1 ? "\(base) #\(count)" : base
                let identity = MenuBarHiddenItem(bundleIdentifier: bundle, name: name)
                guard elements[identity] == nil else { continue }
                elements[identity] = child
                let label = [title, description, appName].first { !$0.isEmpty } ?? base
                out.append(MenuBarHiddenLiveItem(identity: identity, displayName: label))
            }
        }
        return out
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func text(_ element: AXUIElement, _ name: String) -> String {
        ((attribute(element, name) as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func position(of element: AXUIElement) -> CGPoint? {
        guard let value = attribute(element, kAXPositionAttribute) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    /// Sets the item's position. macOS 27 can answer `failure` (-25200) after it has already moved
    /// the item, so the read-back position is the answer that counts.
    @discardableResult
    private func setPosition(_ point: CGPoint, of element: AXUIElement) -> Bool {
        var target = point
        guard let value = AXValueCreate(.cgPoint, &target) else { return false }
        let result = AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
        if result == .success { return true }
        guard let now = position(of: element) else { return false }
        return abs(now.x - point.x) < 1 && abs(now.y - point.y) < 1
    }
}
