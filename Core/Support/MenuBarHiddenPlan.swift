import Foundation

// TH-6 — native hidden menu bar items, without the Thaw app.
//
// The user chooses which other apps' menu bar items KatiKati hides. This file is the pure model:
// item identity, the hidden set, the hide/reveal plan and the rule that Apple's own items and
// KatiKati's own status item are never touched. The live AX work lives in
// `Platform/MenuBar/MenuBarItemEngine.swift`.

/// One item on another app's menu bar. Identity is the app's bundle identifier plus the item's
/// name, the same pair Thaw uses for its sections (see NOTICE and `Docs/Plans/THAW_NATIVE_PLAN.md`).
struct MenuBarHiddenItem: Codable, Hashable, Sendable {
    var bundleIdentifier: String
    var name: String
}

/// The saved choice: which items the user wants hidden.
struct MenuBarHiddenSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = MenuBarHiddenSettings.currentSchemaVersion
    var hiddenItems: [MenuBarHiddenItem] = []
}

enum MenuBarHiddenRules {
    static let ownBundleIdentifier = "com.katikati.app"

    /// Apple's items (Control Center, clock, Wi-Fi and the rest) and KatiKati's own status item can
    /// never be hidden: a setting that could hide them would take away the way back.
    static func isProtected(_ item: MenuBarHiddenItem) -> Bool {
        item.bundleIdentifier.isEmpty
            || item.bundleIdentifier == ownBundleIdentifier
            || item.bundleIdentifier.hasPrefix("com.apple.")
    }

    static func canHide(_ item: MenuBarHiddenItem) -> Bool { !isProtected(item) }

    /// The hidden items KatiKati may act on: protected entries dropped, duplicates removed, in a
    /// stable order so two identical calls compare equal.
    static func effectiveHidden(_ items: [MenuBarHiddenItem]) -> [MenuBarHiddenItem] {
        var seen = Set<MenuBarHiddenItem>()
        var out: [MenuBarHiddenItem] = []
        for item in items where canHide(item) && seen.insert(item).inserted {
            out.append(item)
        }
        return out
    }
}

/// What to do right now: which live items to move off the bar and which saved ones to put back.
struct MenuBarHiddenPlan: Equatable, Sendable {
    var toHide: [MenuBarHiddenItem]
    var toReveal: [MenuBarHiddenItem]
    /// Live items that are hidden by this plan.
    var hiddenCount: Int
}

enum MenuBarHiddenPlanner {
    static func plan(
        hiddenItems: [MenuBarHiddenItem],
        live: [MenuBarHiddenItem],
        currentlyHidden: [MenuBarHiddenItem],
        isRevealed: Bool
    ) -> MenuBarHiddenPlan {
        let hidden = MenuBarHiddenRules.effectiveHidden(hiddenItems)
        let liveSet = Set(live)
        let currentSet = Set(currentlyHidden)
        // While the user asked to see them, nothing new is hidden.
        let wanted = isRevealed ? [] : hidden.filter { liveSet.contains($0) }
        let wantedSet = Set(wanted)
        let toHide = wanted.filter { !currentSet.contains($0) }
        // Every saved item that is no longer wanted goes back, including one whose app quit.
        let toReveal = currentlyHidden.filter { !wantedSet.contains($0) }
        return MenuBarHiddenPlan(toHide: toHide, toReveal: toReveal, hiddenCount: wanted.count)
    }
}

// MARK: - Storage

/// UserDefaults-backed store. Reads once, writes one JSON blob, and skips identical writes so a
/// Settings page that re-saves the same value does not touch disk.
struct MenuBarHiddenStore {
    static let defaultsKey = "com.katikati.menuBarHidden.settings"

    var defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> MenuBarHiddenSettings {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(MenuBarHiddenSettings.self, from: data)
        else { return MenuBarHiddenSettings() }
        return decoded
    }

    @discardableResult
    func save(_ settings: MenuBarHiddenSettings) -> Bool {
        var clean = settings
        clean.hiddenItems = MenuBarHiddenRules.effectiveHidden(settings.hiddenItems)
        if let existing = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(MenuBarHiddenSettings.self, from: existing),
           MenuBarHiddenRules.effectiveHidden(decoded.hiddenItems) == clean.hiddenItems {
            return false
        }
        guard let data = try? JSONEncoder().encode(clean) else { return false }
        defaults.set(data, forKey: Self.defaultsKey)
        return true
    }

    /// Add or remove one item. Returns whether the stored set changed.
    @discardableResult
    func setHidden(_ item: MenuBarHiddenItem, _ hidden: Bool) -> Bool {
        guard MenuBarHiddenRules.canHide(item) else { return false }
        var settings = load()
        let before = settings.hiddenItems
        if hidden {
            if !settings.hiddenItems.contains(item) { settings.hiddenItems.append(item) }
        } else {
            settings.hiddenItems.removeAll { $0 == item }
        }
        guard settings.hiddenItems != before else { return false }
        return save(settings)
    }
}
