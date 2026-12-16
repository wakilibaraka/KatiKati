//
//  MenuBarItemEngine.swift
//  KatiKati
//
//  TH-6 — native hide and reveal for other apps' menu bar items.
//  The item walk and the rule that an item is known by its bundle identifier plus its name follow
//  Thaw's model (Copyright (Thaw) © 2026 Toni Förster, GPLv3, see NOTICE).
//  Modified for KatiKati, 2026-12-16: no Thaw app, no helper process, no Thaw Bar. Hiding moves the
//  item off the bar with Accessibility; the saved origin is stored so reveal or a restart puts the
//  item back.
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

    private let store = MenuBarHiddenStore()
    private var settings = MenuBarHiddenSettings()
    private var elements: [MenuBarHiddenItem: AXUIElement] = [:]
    private var liveItems: [MenuBarHiddenLiveItem] = []
    private var liveIdentities: [MenuBarHiddenItem] = []
    private var lastHiddenCount = 0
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
            hiddenCount: lastHiddenCount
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
            // Fail closed: without Accessibility nothing is moved or put back, and the saved
            // origins stay in the store for the moment the grant lands.
            elements = [:]
            liveItems = []
            liveIdentities = []
            lastHiddenCount = 0
            return
        }
        let live = scanLive()
        liveItems = live
        liveIdentities = live.map(\.identity)
        let offScreenX = (NSScreen.screens.map(\.frame.minX).min() ?? 0) - 2000
        let origins = Dictionary(
            settings.savedOrigins.map { ($0.item, CGPoint(x: $0.x, y: $0.y)) },
            uniquingKeysWith: { first, _ in first })
        // An item is hidden by us when it sits off the bar and has a saved origin. That holds for
        // items this session moved and for items an earlier session left off the bar.
        let currentlyHidden = liveIdentities.filter { identity in
            guard origins[identity] != nil,
                  let element = elements[identity],
                  let now = position(of: element) else { return false }
            return now.x <= offScreenX + 1
        }
        let plan = MenuBarHiddenPlanner.plan(
            hiddenItems: settings.hiddenItems,
            live: liveIdentities,
            currentlyHidden: currentlyHidden,
            isRevealed: isRevealed,
            isAccessibilityTrusted: trusted
        )
        // Reveal first: put the saved origin back, then forget it.
        for item in plan.toReveal {
            guard let element = elements[item], let origin = origins[item] else {
                _ = store.clearOrigin(for: item)
                continue
            }
            if setPosition(origin, of: element) {
                _ = store.clearOrigin(for: item)
            }
        }
        // A visible item with an origin that is no longer wanted (the user removed it or revealed
        // it while its app was not running) needs no saved origin any more.
        let wanted = Set(isRevealed ? [] : MenuBarHiddenRules.effectiveHidden(settings.hiddenItems))
        let hiddenSet = Set(currentlyHidden)
        for item in origins.keys where !wanted.contains(item) && !hiddenSet.contains(item) {
            _ = store.clearOrigin(for: item)
        }
        for item in plan.toHide {
            guard let element = elements[item], let current = position(of: element) else { continue }
            // An item already off the bar (for example hidden by its own app) is left where it is.
            // Never record an off-bar reading as the item's home.
            if current.x <= offScreenX + 1 { continue }
            let home = origins[item] ?? current
            if origins[item] == nil {
                // Saved before the move: if KatiKati dies between these two lines, the next
                // session still knows where the item belongs.
                _ = store.setOrigin(MenuBarHiddenOrigin(item: item, x: home.x, y: home.y))
            }
            _ = setPosition(CGPoint(x: offScreenX, y: home.y), of: element)
        }
        lastHiddenCount = plan.hiddenCount
        settings = store.load()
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
