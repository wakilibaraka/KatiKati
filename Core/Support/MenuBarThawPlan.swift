import CoreGraphics
import Foundation

// TH-3a — the menu bar customisation model, in pure Core.
//
// Behaviour follows thaw-app/Thaw (GPL-3.0, see NOTICE): items belong to one of three sections
// (Visible / Hidden / Always Hidden), groups move and hide as one across sections, a profile binds to
// a display, a Space or a Focus, and Zen mode has automatic sources (presenting, recording) that a
// manual toggle can overrule. Re-implemented for KatiKati as value types: no timers, no notifications,
// no UserDefaults access inside the model. No item is ever moved by this file.

// MARK: - Sections, groups, profiles

enum MenuBarThawSection: String, CaseIterable, Codable, Sendable {
    case visible
    case hidden
    case alwaysHidden

    /// Stable order for the Settings list and for width accounting.
    var order: Int {
        switch self {
        case .visible: 0
        case .hidden: 1
        case .alwaysHidden: 2
        }
    }
}

struct MenuBarThawItem: Codable, Equatable, Sendable, Identifiable {
    /// `<bundle id>:<autosave name>` — Thaw's identity rule, so an item keeps its section across
    /// launches and an unnamed item is never guessed at by position.
    var id: String
    var section: MenuBarThawSection
    var groupID: String?

    init(id: String, section: MenuBarThawSection = .visible, groupID: String? = nil) {
        self.id = id
        self.section = section
        self.groupID = groupID
    }
}

struct MenuBarThawGroup: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    /// A group shown as a folder with its own icon and colour instead of loose icons.
    var showsAsFolder: Bool

    init(id: String, name: String, showsAsFolder: Bool = false) {
        self.id = id
        self.name = name
        self.showsAsFolder = showsAsFolder
    }
}

/// What a profile can be tied to. A display beats a Space, a Space beats a Focus.
enum MenuBarThawBinding: Equatable, Sendable {
    case display(uuid: String)
    case space(index: Int)
    case focus(name: String)

    var weight: Int {
        switch self {
        case .display: 3
        case .space: 2
        case .focus: 1
        }
    }
}

struct MenuBarThawProfile: Codable, Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var displayUUID: String?
    var spaceIndex: Int?
    var focusName: String?
    /// Item id → section, so switching profiles re-sections without touching group membership.
    var sections: [String: MenuBarThawSection]

    init(
        id: String,
        name: String,
        displayUUID: String? = nil,
        spaceIndex: Int? = nil,
        focusName: String? = nil,
        sections: [String: MenuBarThawSection] = [:]
    ) {
        self.id = id
        self.name = name
        self.displayUUID = displayUUID
        self.spaceIndex = spaceIndex
        self.focusName = focusName
        self.sections = sections
    }

    var bindings: [MenuBarThawBinding] {
        var out: [MenuBarThawBinding] = []
        if let displayUUID { out.append(.display(uuid: displayUUID)) }
        if let spaceIndex { out.append(.space(index: spaceIndex)) }
        if let focusName { out.append(.focus(name: focusName)) }
        return out
    }

    /// How well this profile matches the current context; 0 means it does not apply.
    func score(displayUUID: String?, spaceIndex: Int?, focusName: String?) -> Int {
        var best = 0
        if let want = self.displayUUID, want == displayUUID { best = max(best, 3) }
        if let want = self.spaceIndex, want == spaceIndex { best = max(best, 2) }
        if let want = self.focusName, want == focusName { best = max(best, 1) }
        return best
    }
}

// MARK: - Reveal and rehide

enum MenuBarThawRevealTrigger: String, CaseIterable, Codable, Sendable {
    case hover
    case click
    case hotkey
    case scroll
}

enum MenuBarThawRehide: String, CaseIterable, Codable, Sendable {
    case smart
    case timed
    case focusedApp
}

// MARK: - Zen

enum MenuBarThawZenReason: String, CaseIterable, Codable, Sendable {
    case screenSharing
    case recording
}

/// Zen stays on while any source still asks for it; a manual toggle outlives both automatic sources.
struct MenuBarThawZenPlan: Equatable, Sendable {
    private(set) var reasons: Set<MenuBarThawZenReason> = []
    private var declined: Set<MenuBarThawZenReason> = []
    private var engagedAutomatically = false
    private(set) var isManual = false

    var isZen: Bool { isManual || engagedAutomatically || !reasons.isEmpty }

    /// Record one source's current answer. Returns whether Zen should change state.
    @discardableResult
    mutating func set(_ isActive: Bool, reason: MenuBarThawZenReason) -> Bool {
        if isActive {
            guard !declined.contains(reason) else { return false }
            reasons.insert(reason)
            guard !isManual, !engagedAutomatically else { return false }
            engagedAutomatically = true
            return true
        }
        declined.remove(reason)
        reasons.remove(reason)
        guard engagedAutomatically, reasons.isEmpty else { return false }
        engagedAutomatically = false
        return true
    }

    /// A hand toggle takes ownership: sources asking right now are ignored until they clear.
    mutating func takeManualOwnership(isZen: Bool) {
        isManual = isZen
        engagedAutomatically = false
        if isZen {
            declined.formUnion(reasons)
            reasons.removeAll()
        } else {
            declined.removeAll()
        }
    }
}

// MARK: - Settings blob

struct MenuBarThawSettings: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion = MenuBarThawSettings.currentSchemaVersion
    var items: [MenuBarThawItem] = []
    var groups: [MenuBarThawGroup] = []
    var profiles: [MenuBarThawProfile] = []
    var activeProfileID: String?
    var revealTrigger: MenuBarThawRevealTrigger = .click
    var rehide: MenuBarThawRehide = .smart
    var rehideInterval: Double = 10
    var keepItemsClearOfNotch = true
    var notchClearance: Double = Double(NotchExclusionGeometry.defaultClearance)
    var zenWhilePresenting = false
    var zenWhileRecording = false

    /// Rehide interval, clamped to the range the Settings slider offers (1…60 s).
    static func clampedInterval(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 10 }
        return min(max(seconds, 1), 60)
    }

    var resolvedRehideInterval: Double { Self.clampedInterval(rehideInterval) }

    /// The clearance slider's range, in points. It starts at Thaw's own notch gap and not below it:
    /// both apps must agree on how much of the bar is off limits (§7 of the hybrid plan).
    static let clearanceRange = Double(NotchExclusionGeometry.minimumClearance)...Double(NotchExclusionGeometry.maximumClearance)

    static func clampedClearance(_ points: Double) -> Double {
        guard points.isFinite else { return Double(NotchExclusionGeometry.defaultClearance) }
        return min(max(points, clearanceRange.lowerBound), clearanceRange.upperBound)
    }

    var resolvedClearance: Double { Self.clampedClearance(notchClearance) }

    /// Idempotent write: a value inside the range that matches the stored one writes nothing.
    @discardableResult
    mutating func setNotchClearance(_ points: Double) -> Bool {
        let next = Self.clampedClearance(points)
        guard next != notchClearance else { return false }
        notchClearance = next
        return true
    }

    /// Idempotent write: the stored value only changes when something actually differs.
    @discardableResult
    mutating func setRehideInterval(_ seconds: Double) -> Bool {
        let next = Self.clampedInterval(seconds)
        guard next != rehideInterval else { return false }
        rehideInterval = next
        return true
    }

    func item(_ id: String) -> MenuBarThawItem? { items.first { $0.id == id } }

    /// Section an item belongs to under the current context: active profile first, then its own.
    func section(
        forItemID id: String,
        displayUUID: String? = nil,
        spaceIndex: Int? = nil,
        focusName: String? = nil
    ) -> MenuBarThawSection {
        if let profile = matchingProfile(displayUUID: displayUUID, spaceIndex: spaceIndex, focusName: focusName),
           let section = profile.sections[id] {
            return section
        }
        return item(id)?.section ?? .visible
    }

    /// Highest-scoring profile for the context; ties break on id so the choice is stable.
    func matchingProfile(displayUUID: String?, spaceIndex: Int?, focusName: String?) -> MenuBarThawProfile? {
        if let activeID = activeProfileID, let active = profiles.first(where: { $0.id == activeID }),
           active.score(displayUUID: displayUUID, spaceIndex: spaceIndex, focusName: focusName) > 0 {
            return active
        }
        var bestScore = 0
        var best: MenuBarThawProfile?
        for profile in profiles {
            let score = profile.score(displayUUID: displayUUID, spaceIndex: spaceIndex, focusName: focusName)
            guard score > 0 else { continue }
            if score > bestScore {
                bestScore = score
                best = profile
            } else if score == bestScore, let current = best, profile.id < current.id {
                best = profile
            }
        }
        return best
    }

    /// Item ids in a section, group members kept together in their group's order.
    func itemIDs(in section: MenuBarThawSection) -> [String] {
        items
            .filter { $0.section == section }
            .sorted { lhs, rhs in
                if lhs.groupID != rhs.groupID {
                    return (lhs.groupID ?? "") < (rhs.groupID ?? "")
                }
                return lhs.id < rhs.id
            }
            .map(\.id)
    }
}

// MARK: - Storage

/// UserDefaults-backed store. Reads once, writes one JSON blob, and skips identical writes so a
/// Settings page that re-saves the same value does not touch disk.
struct MenuBarThawStore {
    static let defaultsKey = "com.katikati.menuBarThaw.settings"

    var defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> MenuBarThawSettings {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode(MenuBarThawSettings.self, from: data)
        else { return MenuBarThawSettings() }
        return decoded
    }

    @discardableResult
    func save(_ settings: MenuBarThawSettings) -> Bool {
        if let existing = defaults.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(MenuBarThawSettings.self, from: existing),
           decoded == settings {
            return false
        }
        guard let data = try? JSONEncoder().encode(settings) else { return false }
        defaults.set(data, forKey: Self.defaultsKey)
        return true
    }
}
