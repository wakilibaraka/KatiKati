// Loop — macOS window management made elegant.
// Copyright (C) 2026 Kai Azim.
// Adapted from Loop (GPL-3.0), https://github.com/MrKai77/Loop, Loop/Window Management/WindowRecords.swift.
// Re-expressed as a bounded per-window stack instead of Loop's single recorded frame.

import CoreGraphics
import Foundation

/// A small per-window frame stack behind Snap Undo, the maximize toggle, and "restore initial frame".
///
/// The key is the window's `CFHash`, the same identity `WindowSnapService` already used for its
/// one-deep maximize memory, so nothing new has to be trusted from a caller. Pure and bounded: a
/// window can only ever keep `maxDepth` undo steps plus the frame it had when it was first seen.
struct WindowFrameHistory: Sendable {
    /// How many frames a window can step back through. Loop keeps one (`WindowRecords`); a stack
    /// makes repeated grows, shrinks and snaps reversible without growing without bound.
    static let maxDepth = 24

    private var currentFrames: [Int: CGRect] = [:]
    private var initialFrames: [Int: CGRect] = [:]
    private var undoStacks: [Int: [CGRect]] = [:]

    init() {}

    /// The frame a window is believed to have now (the last frame recorded for it).
    func currentFrame(for window: Int) -> CGRect? { currentFrames[window] }

    /// The frame before the most recent recorded change, without consuming it.
    func previousFrame(for window: Int) -> CGRect? { undoStacks[window]?.last }

    /// The first frame ever recorded for a window, kept even after undo exhausts the stack.
    func initialFrame(for window: Int) -> CGRect? { initialFrames[window] }

    var trackedWindowCount: Int { currentFrames.count }

    /// Record that `frame` is the window's new reality, remembering the one it replaces. Recording
    /// the same frame twice (a no-op resize at the screen edge) adds nothing to the stack.
    mutating func record(window: Int, frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        if let current = currentFrames[window] {
            guard !Self.approximatelyEqual(current, frame) else { return }
            var stack = undoStacks[window] ?? []
            stack.append(current)
            if stack.count > Self.maxDepth { stack.removeFirst(stack.count - Self.maxDepth) }
            undoStacks[window] = stack
        }
        initialFrames[window] = initialFrames[window] ?? frame
        currentFrames[window] = frame
    }

    /// Pop the previous frame. The returned frame also becomes the current frame, so a second undo
    /// keeps walking back instead of undoing the same step twice.
    mutating func undo(window: Int) -> CGRect? {
        guard var stack = undoStacks[window], let previous = stack.popLast() else { return nil }
        undoStacks[window] = stack.isEmpty ? nil : stack
        currentFrames[window] = previous
        return previous
    }

    /// Forget the undo trail but keep the initial frame, which is what "restore initial frame" needs.
    mutating func clearUndoTrail(window: Int) {
        undoStacks[window] = nil
    }

    /// Synchronize a frame after an OS restore/clamp without adding an undo step.
    mutating func synchronizeCurrentFrame(window: Int, frame: CGRect) {
        guard frame.width > 0, frame.height > 0 else { return }
        initialFrames[window] = initialFrames[window] ?? frame
        currentFrames[window] = frame
    }

    mutating func forget(window: Int) {
        currentFrames[window] = nil
        initialFrames[window] = nil
        undoStacks[window] = nil
    }

    /// Drop windows that no longer exist, so the maps cannot grow for the life of the process.
    mutating func prune(keeping windows: Set<Int>) {
        currentFrames = currentFrames.filter { windows.contains($0.key) }
        initialFrames = initialFrames.filter { windows.contains($0.key) }
        undoStacks = undoStacks.filter { windows.contains($0.key) }
    }

    mutating func reset() {
        currentFrames.removeAll()
        initialFrames.removeAll()
        undoStacks.removeAll()
    }

    private static func approximatelyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }
}
