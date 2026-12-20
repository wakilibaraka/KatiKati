// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Stashing/StashManager.swift.
// Re-expressed on top of KatiKati's existing MusicEdgeStash geometry.

import CoreGraphics
import Foundation

/// Which screen edge a window tucks into. Deliberately smaller than Loop's set: KatiKati's edge
/// reveal strip lives on the two side edges, so stashing to the bottom would need a second hot zone.
enum WindowStashEdge: String, CaseIterable, Codable, Sendable {
    case left
    case right

    fileprivate var musicEdge: MusicStashEdge {
        switch self {
        case .left: return .left
        case .right: return .right
        }
    }
}

/// Where a stashed window sits, what it looks like when revealed, and the cursor strip that brings it
/// back. The offsets come from `MusicEdgeStash`, already tuned and unit-tested for the music card, so
/// there is one reveal geometry in the app rather than two that drift apart.
struct WindowStashPlan: Equatable, Sendable {
    /// How much of the window stays on screen while stashed.
    static let revealWidth: CGFloat = MusicEdgeStash.revealWidth

    let edge: WindowStashEdge
    /// The frame the window returns to when revealed (clamped inside the work area).
    let revealedFrame: CGRect
    /// The frame it sits in while stashed: flush with its edge, only a sliver visible.
    let stashedFrame: CGRect
    /// The cursor strip that reveals the window, in Cocoa screen coordinates.
    let revealZone: CGRect

    /// Plan a stash for a window frame inside `workArea`. `nil` when there is nothing sensible to
    /// hide: a window already as wide as the work area, or one too narrow to leave a grip.
    static func plan(for frame: CGRect, in workArea: CGRect,
                     edge: WindowStashEdge? = nil, reveal: CGFloat = revealWidth) -> WindowStashPlan? {
        guard frame.width > 0, frame.height > 0, workArea.width > 0, workArea.height > 0 else { return nil }
        guard frame.width < workArea.width, frame.width > reveal else { return nil }

        let chosen = edge ?? closestEdge(to: frame, in: workArea)
        let musicEdge = chosen.musicEdge
        let revealed = MusicEdgeStash.revealedFrame(frame, in: workArea, edge: musicEdge)
        let stashed = MusicEdgeStash.stashedFrame(revealed, in: workArea, edge: musicEdge, reveal: reveal)
        let zone = MusicEdgeStash.revealZone(in: stashed, edge: musicEdge, visible: workArea, reveal: reveal)
        guard !MusicEdgeStash.isFullyHidden(stashed, in: workArea) else { return nil }
        return WindowStashPlan(edge: chosen, revealedFrame: revealed, stashedFrame: stashed, revealZone: zone)
    }

    static func recoveryArea(for frame: CGRect, in workAreas: [CGRect]) -> CGRect? {
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        return workAreas.first { $0.contains(centre) } ?? workAreas.first
    }

    /// The side whose edge the window is nearer. This is the edge the user would drag it toward.
    static func closestEdge(to frame: CGRect, in workArea: CGRect) -> WindowStashEdge {
        let leftDistance = abs(frame.minX - workArea.minX)
        let rightDistance = abs(workArea.maxX - frame.maxX)
        return leftDistance <= rightDistance ? .left : .right
    }

    /// True when the pointer is on the sliver (or on any part of an already revealed window).
    func reveals(at point: CGPoint) -> Bool {
        revealZone.insetBy(dx: -2, dy: -2).contains(point)
    }
}
