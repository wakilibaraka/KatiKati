import Foundation

// TH-2 follow-up — which of KatiKati's own metric status items may exist right now.
//
// `NotchExclusionGeometry` answers "may one item sit here at this moment?". This file answers the
// next question: given that answer, which items should be created and which removed. It is pure, so
// the three moments that used to be one `if` — a settings toggle, a display change and an open
// island — are unit tests instead of things to remember.
//
// Two rules are deliberate:
// - A display with no usable lane removes the items. An item under the cutout is unreadable, so a
//   missing reading is the smaller loss.
// - An open island only *defers* new items. Removing them on open and adding them on close would
//   make the bar flicker every time the island opens, and an item that exists already sits under
//   the panel for a moment rather than for the rest of the session.
//
// No AppKit and no timers: the caller reads the screen, the store and the island once per change.

/// What to do with the metric items, in stable order so two identical calls compare equal.
struct MenuBarMetricGatePlan: Equatable, Sendable {
    var add: [String]
    var remove: [String]
    /// The display leaves no lane wide enough for one of our items.
    var isBlockedByLane: Bool
    /// The island covers the bar, so new items wait until it closes.
    var isDeferredByIsland: Bool
}

enum MenuBarMetricGate {
    /// The plan for one moment. `enabled` is the metrics the user switched on, in display order.
    static func plan(
        isMasterOn: Bool,
        laneFits: Bool,
        islandIsOpen: Bool,
        enabled: [String],
        existing: [String]
    ) -> MenuBarMetricGatePlan {
        // Nothing is wanted while the master switch is off or the bar has no lane.
        let wanted = (isMasterOn && laneFits) ? enabled : []
        let wantedSet = Set(wanted)
        let existingSet = Set(existing)

        let removals = existing.filter { !wantedSet.contains($0) }.sorted()
        let wantedAndMissing = wanted.filter { !existingSet.contains($0) }
        // A new item waits while the island covers the bar; one that exists stays.
        let additions = islandIsOpen ? [] : wantedAndMissing

        return MenuBarMetricGatePlan(
            add: additions,
            remove: removals,
            isBlockedByLane: isMasterOn && !laneFits,
            isDeferredByIsland: islandIsOpen && !wantedAndMissing.isEmpty
        )
    }
}
