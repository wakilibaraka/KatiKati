import Foundation

/// The two-phase wallpaper hand-off, as a state machine that refuses illegal jumps.
///
/// The order is the contract: KatiKati restores the user's own pictures, records exactly which
/// URL went back on which display, and only then says "released". Wijeti adopts those URLs. If a
/// release were published before the restore, Wijeti would capture a KatiKati-painted frame and
/// save it as the user's original wallpaper.
struct WallpaperHandoffCoordinator: Equatable, Sendable {
    private(set) var handoff: WallpaperHandoff

    init(handoff: WallpaperHandoff = WallpaperHandoff()) {
        self.handoff = handoff
    }

    var phase: WallpaperHandoffPhase { handoff.phase }
    var isReleased: Bool { handoff.phase == .released || handoff.phase == .ownedByWijeti }

    /// `idle`/`released`/`reclaiming` may start a release; a release already in flight may not.
    @discardableResult
    mutating func beginRelease(at now: TimeInterval) -> Bool {
        switch handoff.phase {
        case .idle, .released, .ownedByWijeti, .reclaiming:
            handoff = WallpaperHandoff(phase: .releasing,
                                       originalURLsByDisplayUUID: handoff.originalURLsByDisplayUUID,
                                       changedAt: now)
            return true
        case .releasing:
            return false
        }
    }

    /// Only a `releasing` hand-off can be released, and only with the URLs that were restored.
    @discardableResult
    mutating func released(urls: [String: String], at now: TimeInterval) -> Bool {
        guard handoff.phase == .releasing else { return false }
        handoff = WallpaperHandoff(phase: .released, originalURLsByDisplayUUID: urls, changedAt: now)
        return true
    }

    /// Wijeti has claimed the wallpaper; KatiKati stops painting it.
    @discardableResult
    mutating func markOwned(at now: TimeInterval) -> Bool {
        guard handoff.phase == .released else { return false }
        handoff = WallpaperHandoff(phase: .ownedByWijeti,
                                   originalURLsByDisplayUUID: handoff.originalURLsByDisplayUUID,
                                   changedAt: now)
        return true
    }

    /// Taking the surface back: the originals are handed to KatiKati's engine to capture.
    @discardableResult
    mutating func beginReclaim(at now: TimeInterval) -> Bool {
        guard handoff.phase == .released || handoff.phase == .ownedByWijeti else { return false }
        handoff = WallpaperHandoff(phase: .reclaiming,
                                   originalURLsByDisplayUUID: handoff.originalURLsByDisplayUUID,
                                   changedAt: now)
        return true
    }

    /// The reclaim finished: nothing is delegated, and nothing is left to adopt.
    @discardableResult
    mutating func finishReclaim(at now: TimeInterval) -> Bool {
        guard handoff.phase == .reclaiming else { return false }
        handoff = WallpaperHandoff(phase: .idle, originalURLsByDisplayUUID: [:], changedAt: now)
        return true
    }

    /// The displays KatiKati must restore before it may publish a release.
    var displaysAwaitingRestore: [String] { handoff.originalURLsByDisplayUUID.keys.sorted() }
}
