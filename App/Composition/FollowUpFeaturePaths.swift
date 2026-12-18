import AppKit
import ApplicationServices
import SwiftUI

/// App-layer paths for the twelve follow-up features. The screens read these models instead of
/// re-deriving state, so the tests can drive the same code the running app uses.

// 1
@MainActor
enum FollowUpPaletteModel {
    static func entries(settings: [SettingsTab] = SettingsTab.allCases,
                        pages: [NotchPage] = NotchPage.allCases,
                        shelfPaths: [String]) -> [PaletteEntry] {
        let settingRows = settings.map {
            PaletteEntry(id: "setting.\($0.rawValue)", title: $0.title, subtitle: String(localized: "Settings"),
                         kind: .setting, route: $0.rawValue)
        }
        let pageRows = pages.map {
            PaletteEntry(id: "page.\($0.rawValue)", title: $0.title, subtitle: String(localized: "Notch"),
                         kind: .page, route: String($0.rawValue))
        }
        let shelfRows = shelfPaths.map {
            PaletteEntry(id: "shelf.\($0)", title: ($0 as NSString).lastPathComponent,
                         subtitle: String(localized: "Shelf"), kind: .shelf, route: $0)
        }
        let actionRows: [PaletteEntry] = [
            PaletteEntry(id: "action.notch.tools", title: String(localized: "Tools"), subtitle: String(localized: "Notch"), kind: .action, route: "notch.tools"),
            PaletteEntry(id: "action.notch.shelf", title: String(localized: "Shelf"), subtitle: String(localized: "Notch"), kind: .action, route: "notch.shelf"),
            PaletteEntry(id: "action.tearoff.lyrics", title: String(localized: "Floating Lyrics"), subtitle: String(localized: "Notch"), kind: .action, route: "tearoff.lyrics"),
            PaletteEntry(id: "action.tearoff.shelf", title: String(localized: "Shelf Basket"), subtitle: String(localized: "Shelf"), kind: .action, route: "tearoff.shelf"),
            PaletteEntry(id: "action.tearoff.teleprompter", title: String(localized: "Teleprompter"), subtitle: String(localized: "Notch"), kind: .action, route: "tearoff.teleprompter"),
            PaletteEntry(id: "action.sidedeck.ai", title: String(localized: "Open AI Usage"), subtitle: String(localized: "Notch"), kind: .action, route: "sidedeck.ai"),
            PaletteEntry(id: "action.sidedeck.storage", title: String(localized: "Storage"), subtitle: String(localized: "Review in Side Deck"), kind: .action, route: "sidedeck.storage"),
            PaletteEntry(id: "action.sidedeck.downloads", title: String(localized: "Downloads"), subtitle: String(localized: "Review in Side Deck"), kind: .action, route: "sidedeck.downloads"),
        ]
        return settingRows + pageRows + actionRows + shelfRows
    }

    static func results(_ entries: [PaletteEntry], query: String, limit: Int = 8) -> [PaletteEntry] {
        Array(UnifiedPalette.search(entries, query: query).prefix(max(0, limit)))
    }
}

// 2
/// The agenda fields the meeting model needs. `AgendaEvent` conforms in the calendar screen.
protocol FollowUpAgendaEvent {
    var id: String { get }
    var title: String { get }
    var start: Date { get }
    var end: Date { get }
    var isAllDay: Bool { get }
}

enum FollowUpMeetingModel {
    static func slots<T: FollowUpAgendaEvent>(from events: [T]) -> [MeetingSlot] {
        events.map {
            MeetingSlot(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay)
        }
    }

    static func countdown(_ slots: [MeetingSlot], now: Date) -> MeetingCountdown? {
        MeetingTimeline.next(in: slots, now: now)
    }

    static func inbox(_ slots: [MeetingSlot], now: Date, limit: Int = 4) -> [MeetingSlot] {
        Array(MeetingTimeline.inbox(slots, now: now, limit: limit).dropFirst().prefix(max(0, limit - 1)))
    }
}

// 3 is the real `ShelfOCRStore`, which owns `ShelfOCRPrivacy` and the cache.

// 4
@MainActor
enum FollowUpTapeModel {
    /// Reads the settled-desktop facts at scroll time. Fullscreen is the frontmost app's fullscreen
    /// window; Mission Control comes from the shipped session that already watches the Dock.
    static func context(fullscreen: Bool? = nil,
                        missionControl: Bool,
                        transitioning: Bool = false,
                        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) -> ShelfTapeContext {
        ShelfTapeContext(
            hasFullScreenApp: fullscreen ?? hasFullScreenApp(),
            isMissionControl: missionControl,
            isSpaceTransitioning: transitioning,
            reduceMotion: reduceMotion
        )
    }

    static func step(enabled: Bool, context: ShelfTapeContext,
                     input: StripWheelScroll.Input, overflow: CGFloat) -> CGFloat? {
        ShelfTapePolicy.wheelStep(enabled: enabled, context: context, input: input, overflow: overflow)
    }

    static func hasFullScreenApp(frontmost: NSRunningApplication? = NSWorkspace.shared.frontmostApplication) -> Bool {
        guard let frontmost,
              frontmost.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }
        let app = AXUIElementCreateApplication(frontmost.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window else { return false }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, "AXFullScreen" as CFString, &value) == .success else {
            return false
        }
        return (value as? NSNumber)?.boolValue ?? (value as? Bool) ?? false
    }
}

// 5
@MainActor
enum FollowUpPresetModel {
    static func snapshot(for id: NotchPresetID) -> PresetSnapshot {
        let descriptor = NotchPresetRegistry.descriptor(for: id)
        return PresetSnapshot(
            preset: descriptor?.title ?? id.storedValue,
            expandedWidth: Double(descriptor?.openSize.width ?? 0),
            expandedHeight: Double(descriptor?.openSize.height ?? 0),
            collapsedWidth: Double(NotchGeometry.fallbackNotchWidth),
            collapsedHeight: Double(NotchGeometry.fallbackHeight),
            pages: NotchPage.visible().map(\.title),
            hudOnlyExternal: descriptor?.capabilities.supportsCompactExternal ?? false
        )
    }

    static func compare(before: NotchPresetID, after: NotchPresetID) -> [PresetDifference] {
        PresetComparison.differences(before: snapshot(for: before), after: snapshot(for: after))
    }
}

// 6
enum FollowUpAccessibilityModel {
    /// The controls the follow-up surfaces expose. Titles are the same strings the screens draw.
    static var controls: [AccessibleControl] {
        SettingsTab.allCases.map { AccessibleControl(id: "setting.\($0.rawValue)", label: $0.title) }
            + NotchPage.visible().map { AccessibleControl(id: "page.\($0.rawValue)", label: $0.title) }
    }

    static var unlabeled: [AccessibleControl] { AccessibilityPlan.unlabeled(controls) }
}

// 7
struct FollowUpShelfRow: Identifiable, Equatable, Sendable {
    var id: String
    var path: String
    var isPinned: Bool
    var size: Int64
    var tagNames: [String]
    var text: String?

    var fileName: String { (path as NSString).lastPathComponent }
}

enum FollowUpShelfModel {
    static func visible(_ rows: [FollowUpShelfRow], collection: ShelfSmartCollection,
                        tagPaths: Set<String>? = nil, query: String = "") -> [FollowUpShelfRow] {
        var list = rows
        if let tagPaths {
            list = list.filter { tagPaths.contains($0.path) }
        }
        if collection != .all {
            let allowed = Set(ShelfIntelligence.filter(collection, files: list.map { ($0.path, $0.size) }))
            list = list.filter { allowed.contains($0.path) }
        }
        let tokens = ShelfSearch.tokens(query)
        guard !tokens.isEmpty else { return list }
        let documents = list.map {
            ShelfSearchDocument(path: $0.path, name: $0.fileName, tagNames: $0.tagNames, text: $0.text)
        }
        let matched = Set(ShelfSearch.filter(documents, query: query).map(\.path))
        return list.filter { matched.contains($0.path) }
    }
}

// 8 is the real `DesktopQuickCaptureStore` / `DesktopCaptureLog`.

// 9 is the real `NotchPagingPolicy`, already used by the notch controller.

// 10
enum FollowUpEnergyModel {
    static let key = "com.katikati.followups.energy"

    static func load(defaults: UserDefaults = .standard) -> EnergyMode {
        EnergyMode(rawValue: defaults.string(forKey: key) ?? "") ?? .balanced
    }

    static func save(_ mode: EnergyMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
    }

    static func pollingLabel(_ mode: EnergyMode) -> String {
        String(format: "%.0fs", mode.suggestedInterval)
    }
}

// 11 is the real `ShelfStore` undo path.

// 12
enum FollowUpPluginModel {
    static let key = "com.katikati.followups.plugins"

    static func load(defaults: UserDefaults = .standard) -> [NotchPluginManifest] {
        guard let data = defaults.data(forKey: key),
              let value = try? JSONDecoder().decode([NotchPluginManifest].self, from: data) else { return [] }
        return value
    }

    static func save(_ plugins: [NotchPluginManifest], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(plugins) else { return }
        defaults.set(data, forKey: key)
    }

    /// Accepts only valid manifests, keeps the first of each id, and reports how many inputs were rejected.
    static func importData(_ data: [Data], defaults: UserDefaults = .standard) -> (accepted: [NotchPluginManifest], rejected: Int) {
        let accepted = NotchPluginManifest.accepted(from: data)
        save(accepted, defaults: defaults)
        return (accepted, data.count - accepted.count)
    }
}
