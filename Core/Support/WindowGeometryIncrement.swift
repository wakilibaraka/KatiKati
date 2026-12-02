// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Window Management/Window Manipulation/WindowFrameResolver.swift.
// Re-expressed for KatiKati's Cocoa-coordinate frames: Loop edits a top-left-origin rect, this file
// works bottom-up, so "grow top" raises `maxY` instead of lowering `minY`.

import CoreGraphics
import Foundation

/// The nearest screen edges a resize may move. `larger` grows only the edges that are not already on
/// the work area, which is what makes repeated presses fill the screen instead of growing off it.
struct WindowGeometryEdges: OptionSet, Sendable {
    let rawValue: Int

    static let left = WindowGeometryEdges(rawValue: 1 << 0)
    static let right = WindowGeometryEdges(rawValue: 1 << 1)
    static let bottom = WindowGeometryEdges(rawValue: 1 << 2)
    static let top = WindowGeometryEdges(rawValue: 1 << 3)

    static let horizontal: WindowGeometryEdges = [.left, .right]
    static let vertical: WindowGeometryEdges = [.bottom, .top]
    static let all: WindowGeometryEdges = [.left, .right, .bottom, .top]
}

/// Loop's incremental window actions: Larger / Smaller, Grow and Shrink per edge, and Move.
///
/// Pure on purpose. `WindowSnapService` reads the focused window's frame, asks this type for the target
/// and writes it back; the tests can then cover the arithmetic without touching a live window.
enum WindowGeometryIncrement: String, CaseIterable, Codable, Sendable, Identifiable {
    case larger, smaller
    case growTop, growBottom, growLeft, growRight
    case shrinkTop, shrinkBottom, shrinkLeft, shrinkRight
    case moveUp, moveDown, moveLeft, moveRight

    /// Loop's `sizeIncrement` default (`Defaults+Extensions.swift`): 20 pt per press.
    static let defaultStep: CGFloat = 20

    /// Loop never lets an incremental resize collapse a window below 100 pt on either axis.
    static let minimumSize: CGFloat = 100

    /// A resize that lands within this many points of the frame it started from keeps the frame, so a
    /// key held against the screen edge settles instead of jittering by a point.
    static let settleTolerance: CGFloat = 2

    var id: String { rawValue }

    var isResize: Bool { !isMove }

    var isMove: Bool {
        switch self {
        case .moveUp, .moveDown, .moveLeft, .moveRight: return true
        default: return false
        }
    }

    /// The edges this action changes when the window is free of the work-area edges.
    var resizeEdges: WindowGeometryEdges? {
        switch self {
        case .larger, .smaller: return .all
        case .growTop, .shrinkTop: return .top
        case .growBottom, .shrinkBottom: return .bottom
        case .growLeft, .shrinkLeft: return .left
        case .growRight, .shrinkRight: return .right
        default: return nil
        }
    }

    /// The new frame for a window currently at `frame`, inside `bounds` (both in Cocoa coordinates).
    func frame(from frame: CGRect, in bounds: CGRect, step: CGFloat = defaultStep) -> CGRect {
        let step = abs(step)
        guard step > 0, frame.width > 0, frame.height > 0, !bounds.isEmpty else { return frame }

        switch self {
        case .larger:
            let edges = Self.edgesFacingInterior(of: frame, in: bounds)
            guard !edges.isEmpty else { return frame }
            return resized(frame, edges: edges, by: step, in: bounds)
        case .smaller:
            return resized(frame, edges: .all, by: -step, in: bounds)
        case .growTop:
            return resized(frame, edges: .top, by: step, in: bounds)
        case .growBottom:
            return resized(frame, edges: .bottom, by: step, in: bounds)
        case .growLeft:
            return resized(frame, edges: .left, by: step, in: bounds)
        case .growRight:
            return resized(frame, edges: .right, by: step, in: bounds)
        case .shrinkTop:
            return resized(frame, edges: .top, by: -step, in: bounds)
        case .shrinkBottom:
            return resized(frame, edges: .bottom, by: -step, in: bounds)
        case .shrinkLeft:
            return resized(frame, edges: .left, by: -step, in: bounds)
        case .shrinkRight:
            return resized(frame, edges: .right, by: -step, in: bounds)
        case .moveUp:
            return moved(frame, by: CGVector(dx: 0, dy: step), in: bounds)
        case .moveDown:
            return moved(frame, by: CGVector(dx: 0, dy: -step), in: bounds)
        case .moveLeft:
            return moved(frame, by: CGVector(dx: -step, dy: 0), in: bounds)
        case .moveRight:
            return moved(frame, by: CGVector(dx: step, dy: 0), in: bounds)
        }
    }

    /// Edges a growing window can still move: the ones with work area between them and the screen edge.
    static func edgesFacingInterior(of frame: CGRect, in bounds: CGRect) -> WindowGeometryEdges {
        var edges: WindowGeometryEdges = []
        let epsilon: CGFloat = 1
        if frame.minX > bounds.minX + epsilon { edges.insert(.left) }
        if frame.maxX < bounds.maxX - epsilon { edges.insert(.right) }
        if frame.minY > bounds.minY + epsilon { edges.insert(.bottom) }
        if frame.maxY < bounds.maxY - epsilon { edges.insert(.top) }
        return edges
    }

    private func resized(_ frame: CGRect, edges: WindowGeometryEdges, by delta: CGFloat,
                         in bounds: CGRect) -> CGRect {
        var minX = frame.minX
        var maxX = frame.maxX
        var minY = frame.minY
        var maxY = frame.maxY

        if edges.contains(.left) { minX -= delta }
        if edges.contains(.right) { maxX += delta }
        if edges.contains(.bottom) { minY -= delta }
        if edges.contains(.top) { maxY += delta }

        // Never shrink past the floor: a frame already below it keeps its size instead of growing.
        let minWidth = min(Self.minimumSize, frame.width)
        let minHeight = min(Self.minimumSize, frame.height)
        if maxX - minX < minWidth {
            if edges.contains(.left) {
                minX = maxX - minWidth
            } else if edges.contains(.right) {
                maxX = minX + minWidth
            } else {
                minX = frame.midX - minWidth / 2
                maxX = frame.midX + minWidth / 2
            }
        }
        if maxY - minY < minHeight {
            if edges.contains(.bottom) {
                minY = maxY - minHeight
            } else if edges.contains(.top) {
                maxY = minY + minHeight
            } else {
                minY = frame.midY - minHeight / 2
                maxY = frame.midY + minHeight / 2
            }
        }

        minX = max(minX, bounds.minX)
        maxX = min(maxX, bounds.maxX)
        minY = max(minY, bounds.minY)
        maxY = min(maxY, bounds.maxY)
        guard maxX > minX, maxY > minY else { return frame }

        let result = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let settled = abs(result.width - frame.width) <= Self.settleTolerance
            && abs(result.height - frame.height) <= Self.settleTolerance
            && abs(result.minX - frame.minX) <= Self.settleTolerance
            && abs(result.minY - frame.minY) <= Self.settleTolerance
        return settled ? frame : result
    }

    private func moved(_ frame: CGRect, by offset: CGVector, in bounds: CGRect) -> CGRect {
        var result = frame.offsetBy(dx: offset.dx, dy: offset.dy)
        let maxX = bounds.maxX - result.width
        let maxY = bounds.maxY - result.height
        result.origin.x = result.width >= bounds.width
            ? bounds.minX
            : min(max(result.minX, bounds.minX), maxX)
        result.origin.y = result.height >= bounds.height
            ? bounds.minY
            : min(max(result.minY, bounds.minY), maxY)
        return result == frame ? frame : result
    }
}
