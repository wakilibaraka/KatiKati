import CoreGraphics
import Foundation

// NR-1 — Dual-Wing Arbitration for the resting notch.
//
// The resting notch is two width-budgeted wings either side of the camera cut-out (or side by side on a
// notchless display). Every activity (Zoom/call, AI, Music, Smart Home, Downloads, Timer) may claim at most
// ONE wing; the opposite wing stays free for a default anchor (Storage left, Battery right) or a second
// activity. Pure and dual-compiled, like `LiveSurfaceRouting.swift`: no AppKit, no timers, no clock reads
// (the caller passes `now`).

enum NotchWing: String, CaseIterable, Sendable {
    case left, right
}

/// Where a resting wing or the camera cut-out sends the user on click, or on a completed hover dwell.
enum NotchRestDestination: Equatable, Sendable {
    case notchPage(NotchPage)
    case sideDeck(SideDeckTab)
    static let home = NotchRestDestination.notchPage(.home)
}

/// The hit zones of the resting notch. The cut-out (or the gap on a notchless display) is `center`.
enum NotchRestZone: Equatable, Sendable {
    case left, right, center
}

enum NotchRestSlot: String, CaseIterable, Identifiable, Sendable {
    case storage, battery, music, call, ai, smartHome, downloads, timer

    var id: String { rawValue }

    /// Click / deep-link target for this slot. Storage and Downloads live on the Side Deck now; the rest are
    /// Notch pages.
    var target: NotchRestDestination {
        switch self {
        case .storage: return .sideDeck(.storage)
        case .battery: return .notchPage(.peripherals)   // Peripherals & battery hub
        case .music: return .notchPage(.audioDeck)
        case .call: return .notchPage(.teleprompter)     // matches the "Video Calls" context profile
        case .ai: return .notchPage(.aiTracker)
        case .smartHome: return .notchPage(.smartHome)
        case .downloads: return .sideDeck(.downloads)
        case .timer: return .notchPage(.studioHub)
        }
    }

    /// The Notch page for this slot, when it is a Notch page (nil for Side Deck destinations).
    var targetPage: NotchPage? {
        if case let .notchPage(page) = target { return page }
        return nil
    }

    /// Storage and Battery are the only default anchors.
    var isDefaultAnchor: Bool { self == .storage || self == .battery }

    /// Higher wins when two activities compete for the same wing.
    var priority: Int {
        switch self {
        case .call: return 60
        case .ai: return 50
        case .music: return 40
        case .downloads: return 30
        case .timer: return 20
        case .smartHome: return 10
        case .storage, .battery: return 0
        }
    }

    var defaultWing: NotchWing { self == .battery ? .right : .left }
}

enum NotchWingHoverBehavior: String, CaseIterable, Sendable {
    /// Option A: any hover on the resting notch opens Home; click deep-links.
    case openHome
    /// Option B (default): hover on a wing waits `dwell` seconds before deep-linking; center opens Home at once.
    case dwellToWing
    static let defaultsKey = "com.katikati.notch.wingHover"

    static func current(_ d: UserDefaults = .standard) -> NotchWingHoverBehavior {
        NotchWingHoverBehavior(rawValue: d.string(forKey: defaultsKey) ?? "") ?? .dwellToWing
    }
}

struct NotchWingPreferences: Equatable, Sendable {
    var leftAnchor: NotchRestSlot
    var rightAnchor: NotchRestSlot
    var allowsCoexistence: Bool
    var hoverBehavior: NotchWingHoverBehavior

    static let `default` = NotchWingPreferences()

    /// Anchors must be `storage` or `battery`, and never the same slot on both wings.
    init(leftAnchor: NotchRestSlot = .storage,
         rightAnchor: NotchRestSlot = .battery,
         allowsCoexistence: Bool = true,
         hoverBehavior: NotchWingHoverBehavior = .dwellToWing) {
        let left = leftAnchor.isDefaultAnchor ? leftAnchor : .storage
        let right = rightAnchor.isDefaultAnchor ? rightAnchor : .battery
        self.leftAnchor = left
        self.rightAnchor = right == left ? (left == .storage ? .battery : .storage) : right
        self.allowsCoexistence = allowsCoexistence
        self.hoverBehavior = hoverBehavior
    }

    func anchor(for wing: NotchWing) -> NotchRestSlot { wing == .left ? leftAnchor : rightAnchor }

    // NR-5: stored wing preferences, read by the resting views and the Settings card.
    static let leftAnchorKey = "com.katikati.notch.rest.leftAnchor"
    static let rightAnchorKey = "com.katikati.notch.rest.rightAnchor"
    static let coexistenceKey = "com.katikati.notch.rest.coexistence"

    /// Persisted preferences. Unknown slots and duplicate anchors fall back to Storage left / Battery right.
    static func current(_ defaults: UserDefaults = .standard) -> NotchWingPreferences {
        let left = NotchRestSlot(rawValue: defaults.string(forKey: leftAnchorKey) ?? "") ?? .storage
        let right = NotchRestSlot(rawValue: defaults.string(forKey: rightAnchorKey) ?? "") ?? .battery
        let coexistence = defaults.object(forKey: coexistenceKey) as? Bool ?? true
        return NotchWingPreferences(
            leftAnchor: left,
            rightAnchor: right,
            allowsCoexistence: coexistence,
            hoverBehavior: NotchWingHoverBehavior.current(defaults)
        )
    }
}

/// Pure width numbers for a resting wing. `wingBudget` must be at least the icon width to show anything.
struct NotchWingGeometry: Equatable, Sendable {
    let totalWidth: CGFloat
    let centerGapWidth: CGFloat
    let hasHardwareNotch: Bool
    let horizontalPadding: CGFloat
    let minimumWingWidth: CGFloat

    init(totalWidth: CGFloat, centerGapWidth: CGFloat, hasHardwareNotch: Bool,
         horizontalPadding: CGFloat = NotchWingMetrics.horizontalPadding,
         minimumWingWidth: CGFloat = 8) {
        self.totalWidth = totalWidth.isFinite ? max(0, totalWidth) : 0
        self.centerGapWidth = centerGapWidth.isFinite ? max(0, centerGapWidth) : 0
        self.hasHardwareNotch = hasHardwareNotch
        self.horizontalPadding = horizontalPadding.isFinite ? max(0, horizontalPadding) : 0
        self.minimumWingWidth = minimumWingWidth.isFinite ? max(0, minimumWingWidth) : 0
    }

    /// Width each wing may use. Notched: the capsule minus the camera cut-out, split in two. Notchless: the
    /// floating capsule split in two (no fixed `sneakSide` assumption).
    var wingBudget: CGFloat {
        let side = max(0, (totalWidth - centerGapWidth) / 2)
        return max(minimumWingWidth, side - horizontalPadding)
    }

    /// Built-in notched display: the capsule is the cut-out plus one ear each side.
    static func notched(earWidth: CGFloat, cameraKeepoutWidth: CGFloat) -> NotchWingGeometry {
        let ear = earWidth.isFinite ? max(0, earWidth) : 0
        let cutout = cameraKeepoutWidth.isFinite ? max(0, cameraKeepoutWidth) : 0
        return NotchWingGeometry(totalWidth: cutout + ear * 2, centerGapWidth: cutout, hasHardwareNotch: true)
    }

    /// Notchless external display: no cut-out; left and right wings sit side by side inside the capsule.
    static func notchless(capsuleWidth: CGFloat, centerGap: CGFloat = 0) -> NotchWingGeometry {
        NotchWingGeometry(totalWidth: capsuleWidth, centerGapWidth: centerGap, hasHardwareNotch: false)
    }

    /// Liquid's resting capsule with both activity ears. Same formula as the drawn shell and hover hit box.
    static func liquidResting(metrics: NotchMetrics) -> NotchWingGeometry {
        .capsule(width: NotchGeometry.liquidRestingSize(metrics, showsActivity: true).width, metrics: metrics)
    }

    /// Geometry for the capsule actually drawn on screen (`width` = closed capsule width). Notchless capsules
    /// keep a small center target so the cut-out Home zone still exists.
    static func capsule(width: CGFloat, metrics: NotchMetrics) -> NotchWingGeometry {
        let safeWidth = width.isFinite ? max(0, width) : 0
        let cutoutWidth = metrics.hardwareCutoutWidth
        if metrics.hasHardwareNotch, cutoutWidth > 0 {
            let cutout = min(safeWidth, cutoutWidth)
            return .notched(earWidth: max(0, (safeWidth - cutout) / 2), cameraKeepoutWidth: cutout)
        }
        return .notchless(capsuleWidth: safeWidth, centerGap: 16)
    }
}

/// Pure hit zones for the resting capsule (same coordinate space as the point: AppKit).
enum NotchRestHitZones {
    /// Center width: the camera cut-out when present, else a small center target for Home.
    static func centerWidth(capsuleWidth: CGFloat, hasHardwareNotch: Bool, cameraKeepoutWidth: CGFloat) -> CGFloat {
        let width = capsuleWidth.isFinite ? max(0, capsuleWidth) : 0
        if hasHardwareNotch, cameraKeepoutWidth.isFinite, cameraKeepoutWidth > 0 {
            return min(width, cameraKeepoutWidth)
        }
        return min(width, min(64, width * 0.3))
    }

    static func zone(for point: CGPoint, in capsule: CGRect, hasHardwareNotch: Bool, cameraKeepoutWidth: CGFloat) -> NotchRestZone? {
        guard capsule.width > 0, capsule.height > 0, capsule.contains(point) else { return nil }
        let half = centerWidth(capsuleWidth: capsule.width, hasHardwareNotch: hasHardwareNotch,
                               cameraKeepoutWidth: cameraKeepoutWidth) / 2
        if point.x < capsule.midX - half { return .left }
        if point.x > capsule.midX + half { return .right }
        return .center
    }
}

enum NotchWingMetrics {
    static let horizontalPadding: CGFloat = 8
    static let iconWidth: CGFloat = 14
    static let iconSpacing: CGFloat = 3
    static let fontSize: CGFloat = 11
    static let characterWidthFactor: CGFloat = 0.58
    static let overflowBadgeWidth: CGFloat = 22
    static let overflowSpacing: CGFloat = 4

    /// Pure text-width estimate for fitting. The view does not need a font engine to decide a presentation.
    static func textWidth(_ text: String) -> CGFloat {
        CGFloat(text.count) * fontSize * characterWidthFactor
    }

    static func contentWidth(text: String) -> CGFloat {
        iconWidth + iconSpacing + textWidth(text)
    }
}

/// One thing an activity wants to show in a wing. Anchors (storage/battery) also arrive as claims so the
/// view supplies their symbol and text.
struct NotchWingClaim: Equatable, Sendable {
    var slot: NotchRestSlot
    var symbol: String
    var text: String
    var compactText: String?
    var updatedAt: TimeInterval

    init(slot: NotchRestSlot, symbol: String, text: String, compactText: String? = nil, updatedAt: TimeInterval = 0) {
        self.slot = slot
        self.symbol = symbol
        self.text = text
        self.compactText = compactText
        self.updatedAt = updatedAt
    }
}

/// Chosen rendering inside a wing's width budget.
enum NotchWingPresentation: Equatable, Sendable {
    case full(symbol: String, text: String)
    case compact(symbol: String, text: String)
    case glyph(symbol: String)

    var symbol: String {
        switch self {
        case let .full(symbol, _), let .compact(symbol, _), let .glyph(symbol): return symbol
        }
    }

    var text: String? {
        switch self {
        case let .full(_, text), let .compact(_, text): return text
        case .glyph: return nil
        }
    }

    var width: CGFloat {
        switch self {
        case let .full(_, text), let .compact(_, text): return NotchWingMetrics.contentWidth(text: text)
        case .glyph: return NotchWingMetrics.iconWidth
        }
    }
}

struct NotchWingPlan: Equatable, Sendable {
    let slot: NotchRestSlot
    let destination: NotchRestDestination
    let presentation: NotchWingPresentation?
    let isDefaultAnchor: Bool
    /// Number of overflow activities whose `+N` badge is shown next to this wing (right wing only).
    let shownOverflowBadge: Int
    let usedWidth: CGFloat
}

struct NotchRestPlan: Equatable, Sendable {
    let left: NotchWingPlan
    let right: NotchWingPlan
    /// Total unplaced activities (includes activities whose badge did not fit).
    let overflowCount: Int
    let wingBudget: CGFloat

    func wing(_ wing: NotchWing) -> NotchWingPlan { wing == .left ? left : right }

    /// Click / dwell routing: a wing goes to its slot's target; the center goes Home.
    func destination(for zone: NotchRestZone) -> NotchRestDestination {
        switch zone {
        case .left: return left.destination
        case .right: return right.destination
        case .center: return .home
        }
    }

    /// True when no single activity owns both wings.
    var satisfiesOneWingCap: Bool { left.slot != right.slot }
}

enum NotchRestArbitrator {
    /// Resolve the resting wings. Deterministic: priority desc, then newest `updatedAt`, then slot order.
    static func resolve(
        claims: [NotchWingClaim],
        geometry: NotchWingGeometry,
        preferences: NotchWingPreferences = .default
    ) -> NotchRestPlan {
        let budget = geometry.wingBudget

        // 1. One claim per slot; the newest wins.
        var bySlot: [NotchRestSlot: NotchWingClaim] = [:]
        for claim in claims {
            if let existing = bySlot[claim.slot], existing.updatedAt > claim.updatedAt { continue }
            bySlot[claim.slot] = claim
        }

        // 2. Activities only; anchors fill the wings no activity took.
        let activities = bySlot.values
            .filter { !$0.slot.isDefaultAnchor }
            .sorted { a, b in
                if a.slot.priority != b.slot.priority { return a.slot.priority > b.slot.priority }
                if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
                return a.slot.rawValue < b.slot.rawValue
            }

        // 3. Assign each activity to at most one wing. Coexistence off allows one activity only.
        var queued = activities
        var overflow = 0
        if !preferences.allowsCoexistence, queued.count > 1 {
            overflow += queued.count - 1
            queued = Array(queued.prefix(1))
        }
        var placed: [NotchWing: NotchWingClaim] = [:]
        var freeWings: [NotchWing] = [.left, .right]
        for claim in queued {
            guard let wing = freeWings.first else {
                overflow += 1
                continue
            }
            if NotchRestArbitrator.presentation(for: claim, budget: budget) != nil {
                placed[wing] = claim
                freeWings.removeFirst()
            } else {
                overflow += 1
            }
        }

        // 4. Build each wing: activity if placed, else its default anchor (with the anchor's claim, if any).
        func makePlan(_ wing: NotchWing) -> NotchWingPlan {
            let claim = placed[wing] ?? bySlot[preferences.anchor(for: wing)]
            let slot = placed[wing]?.slot ?? preferences.anchor(for: wing)
            let isAnchor = placed[wing] == nil
            let badge = NotchWingMetrics.overflowBadgeWidth
            let spacing = NotchWingMetrics.overflowSpacing

            if wing == .right, overflow > 0 {
                let reduced = budget - badge - spacing
                if let claim, let p = NotchRestArbitrator.presentation(for: claim, budget: reduced) {
                    return NotchWingPlan(slot: slot, destination: slot.target, presentation: p, isDefaultAnchor: isAnchor,
                                         shownOverflowBadge: overflow, usedWidth: p.width + spacing + badge)
                }
                if let claim, let p = NotchRestArbitrator.presentation(for: claim, budget: budget) {
                    return NotchWingPlan(slot: slot, destination: slot.target, presentation: p, isDefaultAnchor: isAnchor,
                                         shownOverflowBadge: 0, usedWidth: p.width)
                }
                if badge <= budget {
                    return NotchWingPlan(slot: slot, destination: slot.target, presentation: nil, isDefaultAnchor: isAnchor,
                                         shownOverflowBadge: overflow, usedWidth: badge)
                }
                return NotchWingPlan(slot: slot, destination: slot.target, presentation: nil, isDefaultAnchor: isAnchor,
                                     shownOverflowBadge: 0, usedWidth: 0)
            }

            let p = claim.flatMap { NotchRestArbitrator.presentation(for: $0, budget: budget) }
            return NotchWingPlan(slot: slot, destination: slot.target, presentation: p, isDefaultAnchor: isAnchor,
                                 shownOverflowBadge: 0, usedWidth: p?.width ?? 0)
        }

        return NotchRestPlan(left: makePlan(.left), right: makePlan(.right), overflowCount: overflow, wingBudget: budget)
    }

    /// Fit ladder: full icon+text, then compact icon+short text, then icon only, then nil (does not fit).
    static func presentation(for claim: NotchWingClaim, budget: CGFloat) -> NotchWingPresentation? {
        guard budget.isFinite, budget > 0 else { return nil }
        let full = NotchWingPresentation.full(symbol: claim.symbol, text: claim.text)
        if full.width <= budget { return full }
        if let short = claim.compactText, !short.isEmpty, short != claim.text {
            let compact = NotchWingPresentation.compact(symbol: claim.symbol, text: short)
            if compact.width <= budget { return compact }
        }
        let glyph = NotchWingPresentation.glyph(symbol: claim.symbol)
        return glyph.width <= budget ? glyph : nil
    }
}

/// Pure hover/click routing for the resting wings. Zero global monitors: the view feeds the current focus
/// (from the existing tracking area / hover poll) and the resolver says which zone to open, or nil to wait.
struct NotchWingHoverResolver: Equatable, Sendable {
    enum Focus: Equatable, Sendable {
        case none, center, wing(NotchWing)
    }

    static let defaultDwell: TimeInterval = 0.3

    var behavior: NotchWingHoverBehavior
    var dwell: TimeInterval
    private(set) var pendingWing: NotchWing?
    private(set) var pendingSince: TimeInterval?
    private var firedWing: NotchWing?

    init(behavior: NotchWingHoverBehavior = .dwellToWing, dwell: TimeInterval = NotchWingHoverResolver.defaultDwell) {
        self.behavior = behavior
        self.dwell = dwell.isFinite ? max(0, dwell) : Self.defaultDwell
    }

    /// The wing to highlight while the dwell is pending (nil outside dwell mode).
    var highlightedWing: NotchWing? { behavior == .dwellToWing ? pendingWing : nil }

    mutating func reset() {
        pendingWing = nil
        pendingSince = nil
        firedWing = nil
    }

    /// Instant click: the clicked zone opens at once.
    func clickZone(focus: Focus) -> NotchRestZone? {
        switch focus {
        case .none: return nil
        case .center: return .center
        case .wing(.left): return .left
        case .wing(.right): return .right
        }
    }

    /// Hover update. Returns the zone to open now, or nil while waiting for the dwell.
    mutating func hoverZone(focus: Focus, now: TimeInterval) -> NotchRestZone? {
        switch behavior {
        case .openHome:
            reset()
            return focus == .none ? nil : .center

        case .dwellToWing:
            switch focus {
            case .none:
                reset()
                return nil
            case .center:
                reset()
                return .center
            case let .wing(wing):
                if firedWing == wing { return nil }
                if pendingWing != wing {
                    pendingWing = wing
                    pendingSince = now
                    firedWing = nil
                    return nil
                }
                let since = pendingSince ?? now
                // Small tolerance: 2.3 - 2.0 is 0.2999999999999998 in binary floating point.
                guard now - since + 0.000_001 >= dwell else { return nil }
                firedWing = wing
                pendingWing = nil
                pendingSince = nil
                return wing == .left ? .left : .right
            }
        }
    }
}
