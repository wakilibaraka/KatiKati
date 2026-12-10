import Combine
import CoreGraphics
import Foundation

enum NotchDefaultsReaction {
    static func shouldRebuildPanelForScreenChange(
        hasPanel: Bool,
        targetScreenFrame: CGRect,
        lastKnownScreenFrame: CGRect?
    ) -> Bool {
        guard hasPanel else { return false }
        return lastKnownScreenFrame != targetScreenFrame
    }

    static func shouldKeepScheduledTick(
        scheduled: Date?,
        wanted: Date?,
        tolerance: TimeInterval = 0.01
    ) -> Bool {
        guard let scheduled, let wanted else { return false }
        return abs(scheduled.timeIntervalSince(wanted)) <= tolerance
    }
}

// Dynamic Island behavior choices (ported in spirit from vorssaint-utils, GPL-3.0): how the island opens,
// how long it waits, and which design each screen gets. Pure and dual-compiled; the settings pane and
// `NotchPanelController` both read through here.

enum NotchSkipStep: Int, CaseIterable, Identifiable, Sendable {
    case five = 5
    case ten = 10
    case fifteen = 15

    static let defaultsKey = "com.katikati.notch.skipStep"
    static let defaultValue: Self = .ten

    var id: Int { rawValue }
    var seconds: Double { Double(rawValue) }

    static func resolved(_ raw: Int) -> Self {
        Self(rawValue: raw) ?? defaultValue
    }
}

enum NotchTransportControl: String, CaseIterable, Identifiable, Sendable {
    case previous, playPause, next, backward, forward

    static let defaultsKey = "com.katikati.notch.transport"
    static let initial: [Self] = [.backward, .previous, .playPause, .next, .forward]
    static let initialRaw = encode(initial)
    var id: String { rawValue }

    var title: String { title(step: .defaultValue) }
    var symbol: String { symbol(step: .defaultValue) }

    func title(step: NotchSkipStep) -> String {
        switch self {
        case .previous: return String(localized: "Previous Track")
        case .playPause: return String(localized: "Play / Pause")
        case .next: return String(localized: "Next Track")
        case .backward:
            switch step {
            case .five: return String(localized: "Back 5 Seconds")
            case .ten: return String(localized: "Back 10 Seconds")
            case .fifteen: return String(localized: "Back 15 Seconds")
            }
        case .forward:
            switch step {
            case .five: return String(localized: "Forward 5 Seconds")
            case .ten: return String(localized: "Forward 10 Seconds")
            case .fifteen: return String(localized: "Forward 15 Seconds")
            }
        }
    }

    func symbol(step: NotchSkipStep) -> String {
        switch self {
        case .previous: return "backward.end.fill"
        case .playPause: return "play.fill"
        case .next: return "forward.end.fill"
        case .backward: return "gobackward.\(step.rawValue)"
        case .forward: return "goforward.\(step.rawValue)"
        }
    }

    static func decode(_ raw: String) -> [Self] {
        var seen = Set<Self>()
        let choices = raw.split(separator: ",").compactMap { Self(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        return choices.isEmpty ? initial : choices
    }

    static func encode(_ controls: [Self]) -> String {
        controls.map(\.rawValue).joined(separator: ",")
    }
}

enum NotchHUDPresentation {
    static let showWhenOpenKey = "com.katikati.notch.hud.open"
    static let showPercentageKey = "com.katikati.notch.hud.percentage"
}

enum NotchOpenMode: String, CaseIterable, Identifiable, Sendable {
    case hover, click
    var id: String { rawValue }
    static let defaultsKey = "com.katikati.notch.openMode"
    static func current(_ d: UserDefaults = .standard) -> NotchOpenMode {
        NotchOpenMode(rawValue: d.string(forKey: defaultsKey) ?? "") ?? .hover
    }
}

/// 51f: which island design a display gets. A Mac's notch screen defaults to the notch, every other
/// display to the wide bar (no cutout to hug); the owner overrides per display. Stored as a
/// `[displayID: rawValue]` dictionary under `defaultsKey`.
enum NotchDesign: String, CaseIterable, Identifiable, Sendable {
    case notch, wideBar, off
    case attached, autoHide, hudOnly

    func effective(for skin: LiveIslandSkin, hasHardwareNotch: Bool) -> Self {
        switch self {
        case .attached, .autoHide, .hudOnly:
            return skin.usesAdaptiveDashboard && !hasHardwareNotch ? self : .notch
        case .notch, .wideBar, .off:
            return self
        }
    }

    /// S3: whether the per-display picker may offer this design. Every case it offers survives
    /// `effective(...)` unchanged, so a display is never shown a choice it would silently collapse — and a
    /// stored override is still read through `effective`, so an older install keeps its intent.
    static func isAvailable(_ design: NotchDesign, hasHardwareNotch: Bool, skin: LiveIslandSkin) -> Bool {
        design.effective(for: skin, hasHardwareNotch: hasHardwareNotch) == design
    }

    func showsAdaptivePanel(expanded: Bool, hasActivity: Bool, hasHUD: Bool) -> Bool {
        switch self {
        case .hudOnly: return hasHUD
        case .autoHide: return expanded || hasActivity || hasHUD
        default: return true
        }
    }
    var id: String { rawValue }
    static let defaultsKey = "com.katikati.notch.displayDesigns"

    static func stored(_ d: UserDefaults = .standard) -> [String: NotchDesign] {
        (d.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]).compactMapValues(NotchDesign.init(rawValue:))
    }

    static func set(_ design: NotchDesign, for display: String, _ d: UserDefaults = .standard) {
        var raw = d.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        raw[display] = design.rawValue
        d.set(raw, forKey: defaultsKey)
    }

    static func resolve(
        display: String,
        displayUUID: String? = nil,
        hasHardwareNotch: Bool,
        stored: [String: NotchDesign]
    ) -> NotchDesign {
        if let displayUUID, !displayUUID.isEmpty, let match = stored[displayUUID] {
            return match
        }
        return stored[display] ?? (hasHardwareNotch ? .notch : .wideBar)
    }
}

/// Per-display Notch shell skin override (`Liquid`, `Full`, `Compact`, `Dynamic Island`).
/// When absent for a display, that display inherits the global `Notch Style`.
enum NotchDisplaySkin {
    static let defaultsKey = "com.katikati.notch.displaySkins"

    static func stored(_ d: UserDefaults = .standard) -> [String: LiveIslandSkin] {
        (d.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]).compactMapValues(LiveIslandSkin.init(rawValue:))
    }

    static func set(_ skin: LiveIslandSkin?, for display: String, _ d: UserDefaults = .standard) {
        var raw = d.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        if let skin { raw[display] = skin.rawValue } else { raw.removeValue(forKey: display) }
        d.set(raw, forKey: defaultsKey)
    }

    static func resolve(
        display: String,
        displayUUID: String? = nil,
        fallback: LiveIslandSkin,
        stored: [String: LiveIslandSkin]
    ) -> LiveIslandSkin {
        if let displayUUID, !displayUUID.isEmpty, let match = stored[displayUUID] {
            return match
        }
        return stored[display] ?? fallback
    }
}

/// 51h: which wide-bar items fit at a given width (the bar is as wide as the open panel: 544 compact, 640 standard, 768 spacious) (time is always kept).
enum NotchWideBarSpec {
    enum Item: Sendable { case time, battery, status, nowPlaying, timer, weather, system }
    /// Drop order as the bar narrows: system, weather, timer, now playing, Wi-Fi/volume, battery.
    /// SD-3b: storage left the resting notch for the Side Deck, so it is not a bar item any more.
    static func items(width: CGFloat) -> [Item] {
        let steps: [(CGFloat, Item)] = [(360, .battery), (400, .status), (440, .nowPlaying), (480, .timer),
                                        (520, .weather), (700, .system)]
        return [.time] + steps.filter { width >= $0.0 }.map(\.1)
    }
}

/// The legacy dashboard's compact content when no live activity is present.
enum NotchRestContent: String, CaseIterable, Identifiable, Sendable {
    case battery, storage, systemStats, timeBattery, time, nothing
    static let initial = Self.battery
    static let defaultsKey = "com.katikati.notch.restContent"
    var id: String { rawValue }

    enum Ear: Equatable, Sendable {
        case time, date, battery, batteryIcon, batteryPercent, drive, freeSpace, cpu, memory
    }

    var left: Ear? {
        switch self {
        case .timeBattery: return .time
        case .battery: return .batteryIcon
        case .time: return .date
        case .storage: return .drive
        case .systemStats: return .cpu
        case .nothing: return nil
        }
    }

    var right: Ear? {
        switch self {
        case .timeBattery: return .battery
        case .battery: return .batteryPercent
        case .time: return .time
        case .storage: return .freeSpace
        case .systemStats: return .memory
        case .nothing: return nil
        }
    }

    var usesBattery: Bool { self == .battery || self == .timeBattery }
    var usesTelemetry: Bool { self == .storage || self == .systemStats }

    static func resolved(raw: String) -> Self {
        raw == "dockChips" ? .storage : Self(rawValue: raw) ?? initial
    }

    static func current(_ d: UserDefaults = .standard) -> Self {
        resolved(raw: d.string(forKey: defaultsKey) ?? "")
    }
}

enum NotchBehavior {
    static let lowBatteryTintKey = "com.katikati.notch.lowBatteryTint"
    static let lowBatteryThresholdKey = "com.katikati.notch.lowBatteryThreshold"
    static let defaultLowBatteryThreshold = 20
    static let lowBatteryRange = 5...50
    /// 59b: one low level for the Mac. The Notifications page owns it; a value stored here before that
    /// page existed is still read, so upgrading does not silently change a user's tint level.
    static func lowBatteryThreshold(_ d: UserDefaults = .standard) -> Int {
        let shared = (d.object(forKey: PowerNotificationRules.Storage.lowThreshold) as? Int).flatMap { $0 == 0 ? nil : $0 }
        let v = shared ?? (d.object(forKey: lowBatteryThresholdKey) as? Int) ?? defaultLowBatteryThreshold
        return min(lowBatteryRange.upperBound, max(lowBatteryRange.lowerBound, v))
    }

    static let hoverDelayKey = "com.katikati.notch.hoverDelay"
    static let closeDelayKey = "com.katikati.notch.closeDelay"
    static let hapticKey = "com.katikati.notch.haptic"
    static let musicBatteryKey = "com.katikati.notch.musicBattery"
    static let defaultHoverDelay = 0.05
    static let defaultCloseDelay = 0.25
    static let hoverDelayRange = 0.0...1.0
    static let closeDelayRange = 0.10...2.0

    static func clamp(_ v: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        v.isFinite ? min(range.upperBound, max(range.lowerBound, v)) : fallback
    }

    static func hoverDelay(_ d: UserDefaults = .standard) -> Double {
        clamp(d.object(forKey: hoverDelayKey) as? Double ?? defaultHoverDelay, hoverDelayRange, fallback: defaultHoverDelay)
    }

    static func closeDelay(_ d: UserDefaults = .standard) -> Double {
        clamp(d.object(forKey: closeDelayKey) as? Double ?? defaultCloseDelay, closeDelayRange, fallback: defaultCloseDelay)
    }

    static func haptic(_ d: UserDefaults = .standard) -> Bool {
        d.object(forKey: hapticKey) as? Bool ?? true
    }

    static func showBatteryDuringMusic(_ d: UserDefaults = .standard) -> Bool {
        d.object(forKey: musicBatteryKey) as? Bool ?? true
    }
}

/// Open-panel size presets, after vorssaint-utils' Layout tab. KatiKati's pages are laid out at one size
/// and scaled, so a preset is a width multiplier (height follows the aspect ratio).
enum NotchSizePreset: String, CaseIterable {
    case compact, standard, spacious, custom

    static let defaultsKey = "com.katikati.notch.sizePreset"
    static let customScaleKey = "com.katikati.notch.customScale"
    static let customScaleRange = 0.70...1.30
    static let outlineKey = "com.katikati.notch.outline"
    static let translucentKey = "com.katikati.notch.translucent"

    static func scale(preset raw: String, custom: Double) -> CGFloat {
        switch NotchSizePreset(rawValue: raw) ?? .standard {
        case .compact: return 0.85
        case .standard: return 1
        case .spacious: return 1.2
        case .custom: return CGFloat(NotchBehavior.clamp(custom, customScaleRange, fallback: 1))
        }
    }

    static func current(_ d: UserDefaults = .standard) -> CGFloat {
        scale(preset: d.string(forKey: defaultsKey) ?? "", custom: d.object(forKey: customScaleKey) as? Double ?? 1)
    }
}

// MARK: - AT-4: media island visibility

/// The island steps aside for a fullscreen video, but only where it is a floating overlay rather
/// than the hardware notch: hiding inside the notch would leave a hole in the screen.
enum IslandMediaVisibility {
    /// One display's say in the decision.
    ///
    /// `ruleAllows` is the app's `@media=hideIsland` workspace rule. It is an opt-in on its own, so
    /// it hides the island even with the multi-display profiles switched off, or on a display whose
    /// profile never asked for it. A hardware notch still outranks both: hiding the island inside a
    /// notch leaves a hole in the screen, so the built-in display never takes part.
    struct Display: Equatable, Sendable {
        var hasNotch: Bool
        var profileAllows: Bool
        var ruleAllows: Bool
        var mediaFullscreen: Bool

        /// The media window only counts on the display it actually covers, fullscreen.
        var allowsHiding: Bool {
            mediaFullscreen && !hasNotch && (profileAllows || ruleAllows)
        }
    }

    static func hidesAtRest(hasNotch: Bool, profileAllows: Bool, mediaFullscreen: Bool) -> Bool {
        Display(hasNotch: hasNotch, profileAllows: profileAllows, ruleAllows: false,
                mediaFullscreen: mediaFullscreen).allowsHiding
    }

    /// The island is one panel: a fullscreen video on any display it would overlay takes it away.
    /// Whether that display is the notched built-in or the notchless 4K beside it is decided by each
    /// display's own entry, not by the first one in the list.
    static func hidesIsland(over displays: [Display]) -> Bool {
        displays.contains { $0.allowsHiding }
    }
}

// MARK: - Time Travel, Focus Deferral & Sixth-Sense Backoff

struct NotchTimeTravelEntry: Equatable, Sendable, Identifiable {
    let id: UUID
    let icon: String
    let title: String
    let subtitle: String?
    let timestamp: Date

    init(
        id: UUID = UUID(),
        icon: String,
        title: String,
        subtitle: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.timestamp = timestamp
    }
}

/// Fixed-capacity ring buffer of recent notch events supporting `Option+Scroll` time travel.
struct NotchTimeTravelBuffer: Equatable, Sendable {
    static let maxCapacity = 25
    private(set) var entries: [NotchTimeTravelEntry] = []
    private(set) var cursor: Int?

    var currentPosition: (index: Int, total: Int)? {
        guard let cursor, entries.indices.contains(cursor) else { return nil }
        return (cursor + 1, entries.count)
    }

    mutating func record(_ entry: NotchTimeTravelEntry) {
        entries.append(entry)
        if entries.count > Self.maxCapacity {
            entries.removeFirst(entries.count - Self.maxCapacity)
        }
        cursor = nil
    }

    mutating func step(delta: Int) -> NotchTimeTravelEntry? {
        guard !entries.isEmpty else {
            cursor = nil
            return nil
        }
        let next: Int
        if let current = cursor {
            next = min(max(current + delta, 0), entries.count - 1)
        } else {
            next = entries.count - 1
        }
        cursor = next
        return entries[next]
    }

    mutating func resetCursor() {
        cursor = nil
    }
}

/// Holds non-critical notch alerts while macOS Focus is active and flushes a summary afterwards.
struct DeferredFocusQueue: Equatable, Sendable {
    private(set) var held: [NotchTimeTravelEntry] = []

    /// Returns `true` when the alert should display immediately, or `false` if held for Focus.
    mutating func shouldPresentImmediately(
        _ entry: NotchTimeTravelEntry,
        isCritical: Bool,
        isFocusActive: Bool
    ) -> Bool {
        if isCritical || !isFocusActive {
            return true
        }
        held.append(entry)
        return false
    }

    mutating func flush() -> (items: [NotchTimeTravelEntry], summary: String?) {
        guard !held.isEmpty else { return ([], nil) }
        let items = held
        held.removeAll()
        let summary: String
        if items.count == 1, let first = items.first {
            summary = "1 update held while in Focus: \(first.title)"
        } else {
            summary = "\(items.count) updates held while in Focus"
        }
        return (items, summary)
    }
}

/// Mutes recurring Sixth-Sense suggestions for a rule key after 5 dismissals until accepted or reset.
struct SuggestionBackoffTracker: Equatable, Sendable {
    static let dismissalThreshold = 5
    static let defaultsKey = "com.katikati.notch.suggestionDismissals"
    private(set) var dismissals: [String: Int]

    init(dismissals: [String: Int] = [:]) {
        self.dismissals = dismissals
    }

    func shouldSuggest(ruleKey: String) -> Bool {
        (dismissals[ruleKey] ?? 0) < Self.dismissalThreshold
    }

    mutating func recordDismissal(ruleKey: String) {
        dismissals[ruleKey, default: 0] += 1
    }

    mutating func recordAccepted(ruleKey: String) {
        dismissals.removeValue(forKey: ruleKey)
    }

    mutating func reset(ruleKey: String? = nil) {
        if let ruleKey {
            dismissals.removeValue(forKey: ruleKey)
        } else {
            dismissals.removeAll()
        }
    }

    static func load(_ defaults: UserDefaults = .standard) -> SuggestionBackoffTracker {
        let dict = defaults.dictionary(forKey: defaultsKey) as? [String: Int] ?? [:]
        return SuggestionBackoffTracker(dismissals: dict)
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(dismissals, forKey: Self.defaultsKey)
    }
}

struct TimeTravelPreview: Equatable, Sendable {
    let entry: NotchTimeTravelEntry
    let index: Int
    let total: Int
}

/// Shared Time Travel, Focus Deferral & Sixth-Sense Backoff bus across Notch and Dock surfaces.
@MainActor
final class SurfaceTimeTravelCoordinator: ObservableObject {
    static let shared = SurfaceTimeTravelCoordinator()

    @Published private(set) var buffer = NotchTimeTravelBuffer()
    @Published private(set) var activePreview: TimeTravelPreview?
    @Published var suggestionBackoff = SuggestionBackoffTracker.load()
    @Published var focusDeferralEnabled = UserDefaults.standard.object(forKey: "com.katikati.notch.focusDeferral") == nil
        ? true : UserDefaults.standard.bool(forKey: "com.katikati.notch.focusDeferral") {
        didSet { UserDefaults.standard.set(focusDeferralEnabled, forKey: "com.katikati.notch.focusDeferral") }
    }

    private var focusQueue = DeferredFocusQueue()
    private var previewExpireWork: DispatchWorkItem?
    private var scrollDelta: CGFloat = 0

    var heldFocusCount: Int { focusQueue.held.count }

    func record(_ entry: NotchTimeTravelEntry) {
        buffer.record(entry)
    }

    @discardableResult
    func step(delta: Int) -> TimeTravelPreview? {
        guard let entry = buffer.step(delta: delta), let pos = buffer.currentPosition else { return nil }
        let preview = TimeTravelPreview(entry: entry, index: pos.index, total: pos.total)
        activePreview = preview
        schedulePreviewClear()
        return preview
    }

    @discardableResult
    func scrub(deltaY: CGFloat, hasPreciseDeltas: Bool) -> TimeTravelPreview? {
        guard !buffer.entries.isEmpty else { return nil }
        let stepDir: Int?
        if !hasPreciseDeltas {
            scrollDelta = 0
            stepDir = abs(deltaY) > 0.01 ? (deltaY > 0 ? -1 : 1) : nil
        } else {
            scrollDelta += deltaY
            if abs(scrollDelta) >= 28 {
                stepDir = scrollDelta > 0 ? -1 : 1
                scrollDelta = 0
            } else {
                stepDir = nil
            }
        }
        guard let stepDir else { return nil }
        return step(delta: stepDir)
    }

    func resetScrollAccumulator() {
        scrollDelta = 0
    }

    func shouldDeliverImmediately(
        _ entry: NotchTimeTravelEntry,
        isCritical: Bool,
        isFocusActive: Bool
    ) -> Bool {
        guard focusDeferralEnabled else { return true }
        return focusQueue.shouldPresentImmediately(entry, isCritical: isCritical, isFocusActive: isFocusActive)
    }

    func flushFocusQueue() -> (items: [NotchTimeTravelEntry], summary: String?) {
        let flushed = focusQueue.flush()
        for item in flushed.items {
            buffer.record(item)
        }
        return flushed
    }

    func dismissSuggestion(ruleKey: String) {
        suggestionBackoff.recordDismissal(ruleKey: ruleKey)
        suggestionBackoff.save()
    }

    func acceptSuggestion(ruleKey: String) {
        suggestionBackoff.recordAccepted(ruleKey: ruleKey)
        suggestionBackoff.save()
    }

    func resetSuggestionBackoff() {
        suggestionBackoff.reset()
        suggestionBackoff.save()
    }

    func resetSuggestion(ruleKey: String? = nil) {
        suggestionBackoff.reset(ruleKey: ruleKey)
        suggestionBackoff.save()
    }

    private func schedulePreviewClear() {
        previewExpireWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.activePreview = nil
            self?.buffer.resetCursor()
        }
        previewExpireWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }
}
