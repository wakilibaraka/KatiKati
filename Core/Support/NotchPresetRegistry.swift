import CoreGraphics
import Foundation

// Phase 1.1 of Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md — one typed identity per notch preset.
//
// `LiveIslandSkin` still owns rendering, and its raw values are the stored preference values every install
// already has. The registry owns names and capabilities and lets unknown stored values fall back safely.
// Dual-compiled (App + Tests), no AppKit, no defaults writes.

/// Stable identity for every notch preset. Raw values are the persisted values; `full` and `compact`
/// keep the historical `boring`/`classic` spellings so existing installs do not need a migration write.
enum NotchPresetID: String, CaseIterable, Sendable {
    case full = "boring"
    case compact = "classic"
    case liquid
    case dynamicIsland
    case funNotch
    /// MacSpaces-inspired editorial surface (Phase 3.2).
    case workspace
    /// Quiet agenda/media/timer surface (Phase 3.4).
    case lintel
    /// Nano-inspired dashboard (Phase 3.3).
    case spacious

    /// Stored values that predate the registry. `superGlass` was folded into Dynamic Island and must keep
    /// resolving to it for the lifetime of the stored preference.
    static let legacyAliases: [String: NotchPresetID] = ["superGlass": .dynamicIsland]

    /// Resolves a persisted value, following the alias table; returns `nil` for values this build does
    /// not know, so callers can fall back deliberately instead of silently rendering the wrong surface.
    init?(storedValue raw: String) {
        if let match = NotchPresetID(rawValue: raw) {
            self = match
        } else if let alias = Self.legacyAliases[raw] {
            self = alias
        } else {
            return nil
        }
    }

    var storedValue: String { rawValue }

    /// The skin that renders this preset today, or `nil` while its renderer is still planned.
    var liveSkin: LiveIslandSkin? {
        switch self {
        case .full: return .boring
        case .compact: return .classic
        case .liquid: return .liquid
        case .dynamicIsland: return .dynamicIsland
        case .funNotch: return .funNotch
        case .workspace: return .workspace
        case .lintel: return .lintel
        case .spacious: return .spacious
        }
    }

    /// A preset is offered in Settings and the gallery only once it renders.
    var isAvailable: Bool { liveSkin != nil }

    init(_ skin: LiveIslandSkin) {
        switch skin {
        case .boring: self = .full
        case .classic: self = .compact
        case .liquid: self = .liquid
        case .dynamicIsland: self = .dynamicIsland
        case .funNotch: self = .funNotch
        case .workspace: self = .workspace
        case .lintel: self = .lintel
        case .spacious: self = .spacious
        }
    }
}

/// The visual family a preset belongs to. Gallery grouping, search and onboarding read this; none of it
/// changes rendering.
enum NotchPresetFamily: String, CaseIterable, Sendable {
    case legacy
    case editorial
    case dashboard
    case quiet
}

/// The pure capabilities routing needs. Every flag here mirrors a decision `LiveIslandSkin` already makes,
/// so Phase 1.2 can switch renderers onto descriptors without changing behavior.
struct NotchPresetCapabilities: Equatable, Sendable {
    /// Draws its own shell instead of the island surface or the legacy notch body.
    var drawsOwnShell = false
    /// Rendered by `IslandSurfaceView` + `NotchHomeView`.
    var usesIslandSurface = false
    /// Expansion opens directly to the Bento suite.
    var opensToBentoSuite = false
    /// Defaults to the Metal SDF liquid morph backdrop.
    var usesMetalLiquidMorph = false
    /// Liquid Glass backdrop.
    var usesLiquidGlassBackdrop = false
    /// Hosts user widgets in the ear strip beside the camera keepout.
    var supportsEarWidgets = false
    /// Uses the space a notchless display frees instead of reserving a camera lane.
    var adaptsToNotchlessDisplay = false
    /// Has a documented compact external (LG-class) arrangement.
    var supportsCompactExternal = false
}

/// The renderer a preset resolves to. Derived from capabilities, never from preset identity, so a new
/// preset joins a renderer by declaring a capability instead of editing a switch.
///
/// Precedence is explicit and behavior-preserving: a shell-drawing preset wins over a morph preset, which
/// wins over the island surface. No shipped preset sets two of these today, and the parity test pins the
/// order so a future preset cannot silently change which renderer an existing one gets.
enum NotchPresetRenderRoute: String, CaseIterable, Sendable {
    case funNotchShell
    case liquidShell
    case islandSurface
    case legacy
}

extension NotchPresetCapabilities {
    var renderRoute: NotchPresetRenderRoute {
        if drawsOwnShell { return .funNotchShell }
        if usesMetalLiquidMorph { return .liquidShell }
        if usesIslandSurface { return .islandSurface }
        return .legacy
    }
}

/// Everything a preset needs to be registered once: identity, family, capabilities and geometry.
struct NotchPresetDescriptor: Identifiable, Equatable, Sendable {
    let id: NotchPresetID
    let family: NotchPresetFamily
    let capabilities: NotchPresetCapabilities

    /// Localized title. Literal keys keep the catalog gate in sync.
    var title: String? {
        switch id {
        case .full: return String(localized: "Full Notch")
        case .compact: return String(localized: "Compact Notch")
        case .liquid: return String(localized: "Liquid Notch")
        case .dynamicIsland: return String(localized: "Dynamic Island")
        case .funNotch: return String(localized: "FunNotch")
        case .workspace: return String(localized: "Workspace Notch")
        case .lintel: return String(localized: "Lintel")
        case .spacious: return String(localized: "Spacious Notch")
        }
    }

    /// The expanded size this preset paints, in points.
    var openSize: CGSize {
        if let skin = id.liveSkin { return NotchGeometry.openSize(for: skin) }
        return NotchGeometry.funNotchOpenSize
    }

    /// The silhouette Settings and the gallery draw for an expanded preview.
    var previewSize: CGSize {
        if let skin = id.liveSkin { return NotchGeometry.previewSize(for: skin, expanded: true) }
        return NotchGeometry.funNotchOpenSize
    }
}

/// The single registration point. A descriptor added here is discoverable by the runtime, preview, gallery,
/// search and onboarding (Phase 1.1); no view or switch keeps its own preset list.
enum NotchPresetRegistry {
    static let all: [NotchPresetDescriptor] = [
        NotchPresetDescriptor(id: .full, family: .legacy, capabilities: NotchPresetCapabilities(
            opensToBentoSuite: true)),
        NotchPresetDescriptor(id: .compact, family: .legacy, capabilities: NotchPresetCapabilities(
            opensToBentoSuite: true)),
        NotchPresetDescriptor(id: .liquid, family: .legacy, capabilities: NotchPresetCapabilities(
            usesMetalLiquidMorph: true, adaptsToNotchlessDisplay: true)),
        NotchPresetDescriptor(id: .dynamicIsland, family: .legacy, capabilities: NotchPresetCapabilities(
            usesIslandSurface: true, opensToBentoSuite: true, usesLiquidGlassBackdrop: true)),
        NotchPresetDescriptor(id: .funNotch, family: .legacy, capabilities: NotchPresetCapabilities(
            drawsOwnShell: true, supportsEarWidgets: true, adaptsToNotchlessDisplay: true)),
        NotchPresetDescriptor(id: .workspace, family: .editorial, capabilities: NotchPresetCapabilities(
            opensToBentoSuite: true, adaptsToNotchlessDisplay: true, supportsCompactExternal: true)),
        NotchPresetDescriptor(id: .lintel, family: .quiet, capabilities: NotchPresetCapabilities(
            opensToBentoSuite: true, adaptsToNotchlessDisplay: true, supportsCompactExternal: true)),
        NotchPresetDescriptor(id: .spacious, family: .dashboard, capabilities: NotchPresetCapabilities(
            opensToBentoSuite: true, adaptsToNotchlessDisplay: true, supportsCompactExternal: true)),
    ]

    /// Presets a person can pick today. Planned presets stay registered but are not offered.
    static var available: [NotchPresetDescriptor] { all.filter { $0.id.isAvailable } }

    /// Duplicate registrations, which are a programming error. A test keeps this empty.
    static var duplicateIDs: [NotchPresetID] {
        var seen = Set<NotchPresetID>()
        var duplicates: [NotchPresetID] = []
        for descriptor in all where !seen.insert(descriptor.id).inserted {
            duplicates.append(descriptor.id)
        }
        return duplicates
    }

    static func descriptor(for id: NotchPresetID) -> NotchPresetDescriptor? {
        all.first { $0.id == id }
    }

    static func descriptor(forSkin skin: LiveIslandSkin) -> NotchPresetDescriptor? {
        descriptor(for: NotchPresetID(skin))
    }

    /// The renderer a preset draws with. An unregistered skin falls back to the legacy body, which is the
    /// renderer every skin starts from.
    static func renderRoute(for id: NotchPresetID) -> NotchPresetRenderRoute {
        descriptor(for: id)?.capabilities.renderRoute ?? .legacy
    }

    static func renderRoute(forSkin skin: LiveIslandSkin) -> NotchPresetRenderRoute {
        renderRoute(for: NotchPresetID(skin))
    }

    /// Searches the registered presets by localized title or stored value.
    static func search(_ query: String) -> [NotchPresetDescriptor] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return available }
        return available.filter {
            ($0.title?.lowercased().contains(needle) ?? false) || $0.id.rawValue.contains(needle)
        }
    }

    /// Per-display resolution (plan 1.1): a display UUID override wins, then a display-name override, then
    /// the global fallback. Unknown or planned-but-unrendered override values are ignored rather than
    /// applied, so a future preset saved by a newer build cannot leave an older panel blank.
    static func resolve(
        display: String,
        displayUUID: String? = nil,
        fallback: NotchPresetID,
        overrides: [String: String]
    ) -> NotchPresetID {
        if let displayUUID, !displayUUID.isEmpty,
           let raw = overrides[displayUUID], let id = NotchPresetID(storedValue: raw), id.isAvailable {
            return id
        }
        if let raw = overrides[display], let id = NotchPresetID(storedValue: raw), id.isAvailable {
            return id
        }
        return fallback
    }
}
