import CoreGraphics
import Foundation

// Phase 1.4 of Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md — the backing-window policy, as a value.
//
// The panel used to keep a `pendingShrink` tuple inline: a frame, a work item and a delay. That made the
// rules (grow before expanding, shrink only after the closing transition, a newer intent invalidates older
// deadline work) only observable by reading the controller. This type owns the same rules so they are
// deterministic and testable, and the controller keeps doing the one impure thing: applying frames.
//
// No timers live here. The caller schedules the deadline it is handed and reports it back with the token.

/// What the host should do with a requested stage frame.
enum NotchStageDecision: Equatable, Sendable {
    /// Nothing to do: the request repeats the intent already in flight, or the frame is unchanged.
    case unchanged
    /// Apply the frame now. Used for growth and for immediate (non-animated) syncs, so the window is
    /// always larger than the content that is about to animate inside it.
    case applyNow(CGRect)
    /// Let the current closing transition finish, then apply the frame. `token` names this deadline so a
    /// later intent can invalidate it.
    case scheduleShrink(frame: CGRect, delay: TimeInterval, token: Int)
}

/// Pure policy for the notch's backing window.
struct NotchStageTransition: Equatable, Sendable {
    /// The shrink currently in flight, if any.
    private(set) var pendingFrame: CGRect?
    private(set) var pendingToken: Int?
    private var tokenSeed = 0

    init() {}

    /// Feed a requested frame. `currentFrame` is the window's frame right now; `delay` is how long the
    /// closing transition still needs.
    mutating func request(
        target: CGRect,
        currentFrame: CGRect,
        delay: TimeInterval,
        immediate: Bool = false
    ) -> NotchStageDecision {
        // A repeated close keeps the deadline already running instead of restarting it every tick.
        if pendingFrame == target, !immediate {
            return .unchanged
        }
        pendingFrame = nil
        pendingToken = nil
        guard target != currentFrame else { return .unchanged }
        let grows = target.width >= currentFrame.width && target.height >= currentFrame.height
        if grows || immediate {
            return .applyNow(target)
        }
        tokenSeed += 1
        pendingFrame = target
        pendingToken = tokenSeed
        return .scheduleShrink(frame: target, delay: delay, token: tokenSeed)
    }

    /// A deadline fired. Returns the frame to apply, or `nil` when a newer intent replaced it.
    mutating func deadlineFired(token: Int) -> CGRect? {
        guard token == pendingToken, let frame = pendingFrame else { return nil }
        pendingFrame = nil
        pendingToken = nil
        return frame
    }

    /// A newer intent arrives: the caller cancels the work item it scheduled for this token.
    mutating func cancelPending() -> Int? {
        defer {
            pendingFrame = nil
            pendingToken = nil
        }
        return pendingToken
    }

    var hasPendingShrink: Bool { pendingToken != nil }
}

/// Motion rules for the stage, shared so preview and live agree and so Reduce Motion is a policy, not a
/// per-view afterthought. A reduced-motion close is an ease, not a spring, so the window may settle as
/// soon as that ease is done instead of waiting out the spring.
enum NotchStageMotion {
    /// How long to wait before the backing window may shrink.
    static func shrinkDelay(route: NotchPresetRenderRoute, closeResponse: TimeInterval, reduceMotion: Bool) -> TimeInterval {
        let springSettled = route == .liquidShell || route == .islandSurface ? 0.55 : closeResponse + 0.10
        guard reduceMotion else { return springSettled }
        return min(springSettled, NotchMotionSpec.reducedMotionDuration + 0.05)
    }
}
