import Foundation

// Twelve follow-up slices. Each type is pure and testable, so the app layer only supplies data and
// renders the result. No AppKit, no file-system access, no network.

// MARK: - 1. Unified palette

/// One searchable row in the command palette. The app builds these from settings, pages and the shelf;
/// the palette only ranks and filters them.
struct PaletteEntry: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable { case setting, page, shelf, action }

    var id: String
    var title: String
    var subtitle: String
    var kind: Kind
    var route: String
}

enum UnifiedPalette {
    /// Every token must appear in the title, subtitle or route. Folding ignores case and diacritics.
    /// Empty query returns the entries in their incoming order.
    static func search(_ entries: [PaletteEntry], query: String) -> [PaletteEntry] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = fold([entry.title, entry.subtitle, entry.route].joined(separator: " "))
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    static func fold(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
}

// MARK: - 2. Meeting countdown and active-session inbox

struct MeetingSlot: Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var start: Date
    var end: Date
    var isAllDay: Bool = false

    var isRunning: Bool { !isAllDay }
}

struct MeetingCountdown: Equatable, Sendable {
    var slot: MeetingSlot
    var remaining: TimeInterval
    var isStartingSoon: Bool
    var isActive: Bool
}

enum MeetingTimeline {
    /// The next timed meeting at or after `now`, plus its countdown. All-day events are ignored because
    /// they do not have a meaningful "starts in" value.
    static func next(in slots: [MeetingSlot], now: Date, soon: TimeInterval = 15 * 60) -> MeetingCountdown? {
        guard let slot = slots
            .filter({ !$0.isAllDay && $0.end > now })
            .sorted(by: { $0.start < $1.start })
            .first else { return nil }
        let remaining = max(0, slot.start.timeIntervalSince(now))
        return MeetingCountdown(slot: slot, remaining: remaining,
                                isStartingSoon: slot.start > now && remaining <= soon,
                                isActive: slot.start <= now && slot.end > now)
    }

    /// Active sessions first, then the next upcoming ones, without duplicates and without all-day rows.
    static func inbox(_ slots: [MeetingSlot], now: Date, limit: Int = 4) -> [MeetingSlot] {
        let active = slots.filter { !$0.isAllDay && $0.start <= now && $0.end > now }
            .sorted { $0.end < $1.end }
        let upcoming = slots.filter { !$0.isAllDay && $0.start > now }
            .sorted { $0.start < $1.start }
        var seen = Set<String>()
        return (active + upcoming).filter { seen.insert($0.id).inserted }.prefix(max(0, limit)).map { $0 }
    }

    /// "in 12m", "now", "in 2h" or nil when the slot is over. Pure, so the view does not calculate time.
    static func shortLabel(_ countdown: MeetingCountdown) -> String? {
        if countdown.isActive { return "now" }
        let seconds = Int(countdown.remaining.rounded(.down))
        guard seconds >= 0 else { return nil }
        if seconds < 60 { return "in <1m" }
        if seconds < 3600 { return "in \(seconds / 60)m" }
        return "in \(seconds / 3600)h"
    }
}

// MARK: - 3. OCR privacy

/// Opt-outs for shelf text recognition. A path is stored normalized, so the same file keeps its choice
/// after a re-stash. `disabled` is the master switch: when true no new OCR is read and cached text is
/// ignored by search.
struct ShelfOCRPrivacy: Codable, Equatable, Sendable {
    static let defaultsKey = "com.katikati.shelf.ocrPrivacy"

    var disabled = false
    private(set) var excluded: Set<String> = []

    init(disabled: Bool = false, excluded: Set<String> = []) {
        self.disabled = disabled
        self.excluded = Set(excluded.map(FilePathNormalization.normalized))
    }

    static func load(defaults: UserDefaults = .standard) -> ShelfOCRPrivacy {
        guard let data = defaults.data(forKey: defaultsKey),
              let value = try? JSONDecoder().decode(ShelfOCRPrivacy.self, from: data) else { return ShelfOCRPrivacy() }
        return value
    }

    func save(defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    /// True when OCR may run and the path is not excluded.
    func allows(_ path: String) -> Bool {
        !disabled && !excluded.contains(FilePathNormalization.normalized(path))
    }

    /// Adds or removes one path. Returns true when the value changed.
    @discardableResult
    mutating func setExcluded(_ isExcluded: Bool, path: String) -> Bool {
        let key = FilePathNormalization.normalized(path)
        guard !key.isEmpty else { return false }
        return isExcluded ? excluded.insert(key).inserted : excluded.remove(key) != nil
    }

    /// Drops exclusions for paths that are no longer on the shelf.
    @discardableResult
    mutating func prune(keeping paths: [String]) -> Bool {
        let kept = Set(paths.map(FilePathNormalization.normalized))
        let stale = excluded.filter { !kept.contains($0) }
        guard !stale.isEmpty else { return false }
        excluded.subtract(stale)
        return true
    }

    mutating func clear() { excluded.removeAll() }
}

// MARK: - 4. Spaces and fullscreen validation policy

/// Facts the shelf's scrolling action must respect before it moves focus or scrolls the tray.
struct ShelfTapeContext: Equatable, Sendable {
    var hasFullScreenApp: Bool
    var isMissionControl: Bool
    var isSpaceTransitioning: Bool
    var reduceMotion: Bool
}

enum ShelfTapePolicy {
    /// The settings switch and the shelf's wheel handler share this key.
    static let enabledKey = "com.katikati.shelf.tapeScrolling"


    /// Scrolling is allowed only when the desktop is settled. Fullscreen and Mission Control keep the
    /// shelf in its compact card and pass the gesture through instead of stealing it.
    static func allowsScrolling(_ context: ShelfTapeContext) -> Bool {
        !context.hasFullScreenApp && !context.isMissionControl && !context.isSpaceTransitioning
    }

    /// The tray should not animate its focus ring when the desktop is moving or Reduce Motion is on.
    static func animatesFocus(_ context: ShelfTapeContext) -> Bool {
        allowsScrolling(context) && !context.reduceMotion
    }

    /// The sideways step the shelf takes for one wheel event. `nil` means the event is left alone.
    /// The settings switch, the settled-desktop rule and the available overflow all gate it.
    static func wheelStep(enabled: Bool, context: ShelfTapeContext,
                          input: StripWheelScroll.Input, overflow: CGFloat) -> CGFloat? {
        guard enabled, overflow > 0, allowsScrolling(context),
              let step = StripWheelScroll.horizontalStep(for: input) else { return nil }
        return step
    }
}

// MARK: - 5. Cross-preset comparison harness

/// A stable description of one preset at one size. The harness compares these values instead of pixels,
/// so it can run in tests and report a named difference.
struct PresetSnapshot: Codable, Equatable, Sendable {
    var preset: String
    var expandedWidth: Double
    var expandedHeight: Double
    var collapsedWidth: Double
    var collapsedHeight: Double
    var pages: [String]
    var hudOnlyExternal: Bool
}

struct PresetDifference: Equatable, Sendable {
    var field: String
    var before: String
    var after: String
}

enum PresetComparison {
    /// Field-by-field comparison; pages compare as ordered values because page order is part of the preset.
    static func differences(before: PresetSnapshot, after: PresetSnapshot) -> [PresetDifference] {
        var out: [PresetDifference] = []
        func add(_ field: String, _ a: String, _ b: String) {
            if a != b { out.append(PresetDifference(field: field, before: a, after: b)) }
        }
        add("preset", before.preset, after.preset)
        add("expandedWidth", String(before.expandedWidth), String(after.expandedWidth))
        add("expandedHeight", String(before.expandedHeight), String(after.expandedHeight))
        add("collapsedWidth", String(before.collapsedWidth), String(after.collapsedWidth))
        add("collapsedHeight", String(before.collapsedHeight), String(after.collapsedHeight))
        add("pages", before.pages.joined(separator: ","), after.pages.joined(separator: ","))
        add("hudOnlyExternal", String(before.hudOnlyExternal), String(after.hudOnlyExternal))
        return out
    }
}

// MARK: - 6. Accessibility plan

/// One control that must expose a name to VoiceOver. `label` empty means the control is unlabeled.
struct AccessibleControl: Equatable, Sendable {
    var id: String
    var label: String
    var value: String?
    var hint: String?
    var isEnabled: Bool = true
}

enum AccessibilityPlan {
    /// Controls that would be announced as an unnamed button or field.
    static func unlabeled(_ controls: [AccessibleControl]) -> [AccessibleControl] {
        controls.filter { $0.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// A stable order for keyboard focus: enabled controls first, then by id. Disabled controls stay in
    /// the list so a view can keep its layout, but they are not focusable.
    static func focusOrder(_ controls: [AccessibleControl]) -> [AccessibleControl] {
        controls.filter(\.isEnabled).sorted { $0.id < $1.id }
    }
}

// MARK: - 7. Shelf intelligence

enum ShelfSmartCollection: String, CaseIterable, Sendable {
    case all, duplicates, recent, large
}

struct ShelfDuplicateGroup: Equatable, Sendable {
    var key: String
    var paths: [String]
}

enum ShelfIntelligence {
    /// Groups files with the same byte size *and* the same lowercased file name. Size alone is cheap but
    /// noisy; name alone hides copies in different folders. Both together are a useful first pass.
    static func duplicates(_ files: [(path: String, size: Int64)]) -> [ShelfDuplicateGroup] {
        let grouped = Dictionary(grouping: files) { file in
            "\((file.path as NSString).lastPathComponent.lowercased())|\(file.size)"
        }
        return grouped
            .filter { $0.value.count > 1 }
            .map { ShelfDuplicateGroup(key: $0.key, paths: $0.value.map(\.path).sorted()) }
            .sorted { $0.paths[0] < $1.paths[0] }
    }

    /// A collection is a filter over the shelf's ordered paths. `recent` keeps the first `limit` paths,
    /// `large` keeps files at or above `largeBytes`, and `duplicates` keeps only members of a duplicate group.
    static func filter(_ collection: ShelfSmartCollection,
                       files: [(path: String, size: Int64)],
                       limit: Int = 10,
                       largeBytes: Int64 = 25 * 1024 * 1024) -> [String] {
        switch collection {
        case .all:
            return files.map(\.path)
        case .recent:
            return files.prefix(max(0, limit)).map(\.path)
        case .large:
            return files.filter { $0.size >= largeBytes }.map(\.path)
        case .duplicates:
            let paths = Set(duplicates(files).flatMap(\.paths))
            return files.map(\.path).filter { paths.contains($0) }
        }
    }
}

// MARK: - 8. Quick capture inbox

struct QuickCaptureItem: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable { case text, image }

    var id: UUID
    var kind: Kind
    var text: String
    var imagePath: String?
    var created: Date

    init(id: UUID = UUID(), kind: Kind, text: String, imagePath: String? = nil, created: Date = Date()) {
        self.id = id
        self.kind = kind
        self.text = text
        self.imagePath = imagePath
        self.created = created
    }
}

struct QuickCaptureInbox: Codable, Equatable, Sendable {
    static let capacity = 200
    static let maxText = 4000

    private(set) var items: [QuickCaptureItem] = []

    init(items: [QuickCaptureItem] = []) { self.items = items }

    @discardableResult
    mutating func addText(_ text: String, now: Date = Date()) -> UUID? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let item = QuickCaptureItem(kind: .text, text: String(trimmed.prefix(Self.maxText)), created: now)
        insert(item)
        return item.id
    }

    /// An image capture stores its path and any OCR text already read from it.
    @discardableResult
    mutating func addImage(path: String, text: String = "", now: Date = Date()) -> UUID? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let item = QuickCaptureItem(kind: .image, text: String(text.prefix(Self.maxText)),
                                    imagePath: trimmed, created: now)
        insert(item)
        return item.id
    }

    mutating func delete(_ id: UUID) { items.removeAll { $0.id == id } }

    func search(_ query: String) -> [QuickCaptureItem] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { UnifiedPalette.fold(String($0)) }.filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return items }
        return items.filter { item in
            let haystack = UnifiedPalette.fold(item.text + " " + (item.imagePath ?? ""))
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    private mutating func insert(_ item: QuickCaptureItem) {
        items.insert(item, at: 0)
        if items.count > Self.capacity { items.removeLast(items.count - Self.capacity) }
    }
}

// MARK: - 9. Contextual notch pages

struct ContextualPageRule: Equatable, Sendable {
    var bundleID: String
    var pageID: Int
}

enum ContextualPagePolicy {
    /// Explicit rules only. Unknown apps keep the user's pinned page, so the notch does not jump around.
    static func page(for bundleID: String, rules: [ContextualPageRule]) -> Int? {
        let key = bundleID.lowercased()
        guard !key.isEmpty else { return nil }
        return rules.first { $0.bundleID.lowercased() == key }?.pageID
    }

    /// Sensible defaults for apps with a dedicated page, kept to pages this build actually draws.
    static let defaults: [ContextualPageRule] = [
        ContextualPageRule(bundleID: "com.apple.Music", pageID: 3),
        ContextualPageRule(bundleID: "com.apple.iCal", pageID: 8),
        ContextualPageRule(bundleID: "com.spotify.client", pageID: 3)
    ]
}

// MARK: - 10. Energy mode

enum EnergyMode: String, CaseIterable, Sendable {
    case full, balanced, low

    /// Low mode stops decorative motion; balanced still animates short transitions. Reduce Motion always wins.
    func allowsMotion(reduceMotion: Bool) -> Bool {
        !reduceMotion && self != .low
    }

    /// The polling interval a surface should use for low-frequency data.
    var suggestedInterval: TimeInterval {
        switch self {
        case .full: return 1
        case .balanced: return 2
        case .low: return 5
        }
    }
}

// MARK: - 11. Shelf undo history

struct ShelfUndoEntry: Equatable, Sendable {
    enum Action: String, Sendable { case remove, clear }

    var action: Action
    var items: [ShelfItem]
    var tagLibrary: ShelfTagLibrary?
    var date: Date
}

struct ShelfUndoHistory: Equatable, Sendable {
    static let limit = 20

    private(set) var entries: [ShelfUndoEntry] = []

    mutating func record(_ entry: ShelfUndoEntry) {
        entries.append(entry)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    mutating func pop() -> ShelfUndoEntry? { entries.popLast() }

    var canUndo: Bool { !entries.isEmpty }
}

// MARK: - 12. Plugin manifest contract

/// A third-party notch page. The manifest is deliberately data-only: it names a page and its widgets,
/// but it cannot run code. The app decides which widget ids it supports.
struct NotchPluginManifest: Codable, Equatable, Sendable {
    static let maxWidgets = 12
    static let maxIDLength = 120

    var id: String
    var name: String
    var version: String
    var pageTitle: String
    var widgetIDs: [String]

    enum ValidationError: String, Equatable, Sendable {
        case blankID, idTooLong, blankName, blankVersion, blankTitle, tooManyWidgets, invalidWidget
    }

    func validate() -> [ValidationError] {
        var out: [ValidationError] = []
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.blankID) }
        if id.utf8.count > Self.maxIDLength { out.append(.idTooLong) }
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.blankName) }
        if version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.blankVersion) }
        if pageTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append(.blankTitle) }
        if widgetIDs.count > Self.maxWidgets { out.append(.tooManyWidgets) }
        if widgetIDs.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || $0.utf8.count > 160 }) {
            out.append(.invalidWidget)
        }
        return out
    }

    /// Accepted manifests, deduplicated by id (first wins) and sorted by name.
    static func accepted(from data: [Data]) -> [NotchPluginManifest] {
        var seen = Set<String>()
        return data.compactMap { try? JSONDecoder().decode(NotchPluginManifest.self, from: $0) }
            .filter { $0.validate().isEmpty }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
