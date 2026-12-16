import CoreGraphics
import Foundation

// TH-6 — native hidden menu bar items, without the Thaw app.
//
// The user chooses which other apps' menu bar items KatiKati hides. This file is the pure model:
// item identity, the hidden set, the saved positions that survive a restart, the hide/reveal plan
// and the rule that Apple's own items and KatiKati's own status item are never touched. The live
// AX work lives in `Platform/MenuBar/MenuBarItemEngine.swift`.

/// One item on another app's menu bar. Identity is the app's bundle identifier plus the item's
/// name, the same pair Thaw uses for its sections (see NOTICE and `Docs/Plans/THAW_NATIVE_PLAN.md`).
struct MenuBarHiddenItem: Codable, Hashable, Sendable {
    var bundleIdentifier: String
    var name: String
}

/// Where an item sat before KatiKati moved it off the bar. Saved in the store so a reveal or a
/// restart can put the item back.
struct MenuBarHiddenOrigin: Codable, Equatable, Sendable {
    var item: MenuBarHiddenItem
    var x: Double
    var y: Double
}

/// The saved choice: which items the user wants hidden, and where each hidden item came from.
struct MenuBarHiddenSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = MenuBarHiddenSettings.currentSchemaVersion
    var hiddenItems: [MenuBarHiddenItem] = []
    var savedOrigins: [MenuBarHiddenOrigin] = []

    enum CodingKeys: String, CodingKey {
        case schemaVersion, hiddenItems, savedOrigins
    }

    /// A blob written before `savedOrigins` existed still loads with an empty list.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? MenuBarHiddenSettings.currentSchemaVersion
        hiddenItems = try container.decodeIfPresent([MenuBarHiddenItem].self, forKey: .hiddenItems) ?? []
        savedOrigins = try container.decodeIfPresent([MenuBarHiddenOrigin].self, forKey: .savedOrigins) ?? []
    }

    init() {}

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(hiddenItems, forKey: .hiddenItems)
        try container.encode(savedOrigins, forKey: .savedOrigins)
    }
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

    /// Saved origins without protected entries and without duplicates; the first origin for an item
    /// wins so a later off-bar reading cannot overwrite the real one.
    static func effectiveOrigins(_ origins: [MenuBarHiddenOrigin]) -> [MenuBarHiddenOrigin] {
        var seen = Set<MenuBarHiddenItem>()
        var out: [MenuBarHiddenOrigin] = []
        for origin in origins where canHide(origin.item) && seen.insert(origin.item).inserted {
            out.append(origin)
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
        isRevealed: Bool,
        isAccessibilityTrusted: Bool = true
    ) -> MenuBarHiddenPlan {
        // Fail closed: without Accessibility nothing can be moved or put back, so no action is planned.
        guard isAccessibilityTrusted else {
            return MenuBarHiddenPlan(toHide: [], toReveal: [], hiddenCount: currentlyHidden.count)
        }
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

    private static func normalized(_ settings: MenuBarHiddenSettings) -> MenuBarHiddenSettings {
        var clean = settings
        clean.schemaVersion = MenuBarHiddenSettings.currentSchemaVersion
        clean.hiddenItems = MenuBarHiddenRules.effectiveHidden(settings.hiddenItems)
        clean.savedOrigins = MenuBarHiddenRules.effectiveOrigins(settings.savedOrigins)
        return clean
    }

    @discardableResult
    func save(_ settings: MenuBarHiddenSettings) -> Bool {
        let clean = Self.normalized(settings)
        if let existing = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(MenuBarHiddenSettings.self, from: existing),
           Self.normalized(decoded) == clean {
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

    /// Remember where a hidden item sat, so a reveal or a restart puts it back. Returns whether the
    /// stored value changed.
    @discardableResult
    func setOrigin(_ origin: MenuBarHiddenOrigin) -> Bool {
        guard MenuBarHiddenRules.canHide(origin.item) else { return false }
        var settings = load()
        // The first origin wins: an off-bar reading can never replace the item's real home.
        if settings.savedOrigins.contains(where: { $0.item == origin.item }) { return false }
        settings.savedOrigins.append(origin)
        return save(settings)
    }

    @discardableResult
    func clearOrigin(for item: MenuBarHiddenItem) -> Bool {
        var settings = load()
        let before = settings.savedOrigins
        settings.savedOrigins.removeAll { $0.item == item }
        guard settings.savedOrigins != before else { return false }
        return save(settings)
    }

    /// The saved origin for one item, if any.
    func origin(for item: MenuBarHiddenItem) -> CGPoint? {
        guard let entry = load().savedOrigins.first(where: { $0.item == item }) else { return nil }
        return CGPoint(x: entry.x, y: entry.y)
    }
}

