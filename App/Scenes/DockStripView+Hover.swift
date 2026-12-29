import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// DockStripView · 悬停归属与名字气泡请求（整条一块跟踪区）。
// 2026-09-05 从 DockStripView.swift 按 extension 拆出，只搬不改。
extension DockStripView {
    // MARK: - 悬停归属（整条一块跟踪区）

    /// 重新判一次「指针压在谁身上」，**只有结论变了才写 `@State`**。
    /// 判定是纯函数 `StripHoverResolution`：缝隙里按到卡边的距离取近，边界与来向无关。
    ///
    /// 帧和原点显式传进来而不是读 `self`：它俩自己也是 `@State`，在 `onChange` /
    /// `onPreferenceChange` 闭包里读到的是旧值。
    func refreshHoveredEntry(frames: [String: CGRect], origin: CGRect) {
        // 起拖那一两帧**原地冻结**：载体正按卡槽此刻的「悬停 × 按压」姿态压在卡上，
        // 这时候把悬停清掉、卡开始回落，两者就对不上了（owner 2026-08-19「上下残影」）。
        guard !dragController.hoverFrozen else { return }
        let resolved: String? = {
            guard !isPanelHeightResizing else { return nil }
            // 手里拎着东西时不判悬停，落地之后也**先按住、等指针真动了再判**。三个理由：
            // ① 拖动途中指针扫过谁就给谁点亮、还弹名字气泡，本来就不对；
            // ② 松手位置必然压在刚落定的那张卡上——载体画的是**非悬停**态，
            //    卡一显形却已经是悬停态（安静档还要放大 1.10），两者尺寸不一样，
            //    交接那一帧就"啵"地跳一下；
            // ③ 卡以 1.0 停稳后立刻重判悬停，安静档会当场往上长 1.10——图标刚停稳又动一下，
            //    就是 owner 2026-08-19 报的「落位抖动」。AppKit 自己对拖放结束后的悬停也是
            //    等鼠标动了才发 mouseEntered。按住期由 `DragController.hoverHoldPayload` 管。
            guard !dragController.hoverSuppressed else { return nil }
            // 实验 B：外部拖放（从访达拖进来）悬停期同样不判悬停。上面 ① 那条理由逐字适用
            // ——手里拎着东西扫过谁就给谁点亮、还弹名字气泡，本来就不对；而且气泡是一扇
            // 浮动面板，拖动途中反复 order front / out 会不会扰动系统的拖放目标，正是要测的。
            guard !externalDropHoverActive else { return nil }
            guard let pointer = pointerBox.value, origin != .zero else { return nil }
            let point = CGPoint(x: pointer.x - origin.minX, y: origin.maxY - pointer.y)
            let hit = StripHoverResolution.chip(
                at: axisPoint(point),
                frames: isRail ? frames.mapValues(axisRect) : frames,
                gapBridge: StripHoverResolution.defaultGapBridge * dockScale
            )
            // 正在飞回去的 / 刚落定还没等到指针移动的那**一张**不给悬停，别的卡照常
            //（owner 2026-08-19：「图标飞行时鼠标划到其他图标上没有悬停效果」）。理由见
            // `DragController.hoverExemptPayload`。
            if let exempt = dragController.hoverExemptPayload,
               carriedStripEntryID(for: exempt) == hit { return nil }
            return hit
        }()
        HoverTrace.stripInput("hoveredEntry", surface: stripSurfaceID, changed: resolved != hoveredEntryID)
        if resolved != hoveredEntryID { hoveredEntryID = resolved }
        // The bubble anchor is the one piece of geometry the body renders from; derive it here, at
        // the write, so geometry churn under no hover never touches `@State` (`StripFrameBox`).
        let anchor: CGRect? = {
            guard let resolved, origin != .zero, let frame = frames[resolved] else { return nil }
            return CGRect(x: origin.minX + frame.minX, y: origin.maxY - frame.maxY,
                          width: frame.width, height: frame.height)
        }()
        if anchor != hoveredAnchor { hoveredAnchor = anchor }
    }

    /// 该 entry 的气泡文案。`nil` = 这类 chip 不弹气泡。
    ///
    /// **弹的是应用名，不是窗口标题**（owner 2026-08-17，原生 Dock 的标签永远只写应用名）。
    /// 固定文件夹弹文件夹全名——卡上不写名字；分隔线不是 chip。
    private func bubbleTitle(for entry: StripEntry) -> String? {
        switch entry {
        case let .window(item):
            return appBubbleName(bundleID: item.bundleIdentifier, fallback: item.appID)
        case let .messagingApp(bid, _):
            return appBubbleName(bundleID: bid, fallback: bid)
        case let .keptApp(bid):
            return appBubbleName(bundleID: bid, fallback: bid)

        case .trash:
            return String(localized: "Trash")
        case .pop:
            return String(localized: "Drawer")
        case let .appGroup(id):
            return appGroupStore.group(id: id)?.name ?? String(localized: "App Group")
        case .backgroundApps:
            return String(localized: "Background & Activity")
        case .shelf:
            let count = shelfStore.itemPaths.count
            return count > 0
                ? String(format: String(localized: "Shelf · %d"), count)
                : String(localized: "Shelf — drag files here to park them")
        case let .pinnedFolder(path):
            return FileManager.default.displayName(atPath: path)
        case .divider, .externalDropGhost, .sectionPlaceholder, .utilityRun:
            // 空档本来就不上报悬停帧，走不到这儿；写死 nil 是第二道闸。
            return nil
        }
    }

    private func appBubbleName(bundleID: String?, fallback: String) -> String {
        let name = bundleID.map(AppDisplayNameResolver.displayName(for:)) ?? fallback
        return WindowDisplayTitle.resolve(rawTitle: nil, fallbackName: name)
    }

    /// 这一帧该给气泡面板什么。`nil` = 收气泡。
    ///
    /// 由「指针位置 + 卡片几何 + 档位」整体推出来，所以锚点漂移、应用名变化、档位切换
    /// 全都自动跟上，不需要每张卡各自补发 `.refresh`——那套「内容驱动的重发」连同它的
    /// 归属守卫一起没了，因为现在**只有一个人**能占用这块面板。
    ///
    /// 安静档不弹气泡（`hoverStyle.isExpressive`），与改造前的 `showsHover` 门槛一致。
    func bubbleRequest(projection: StripProjection) -> WindowTitleTooltipRequest? {
        guard !isPanelHeightResizing, hoverStyle.isExpressive,
              let id = hoveredEntryID,
              let anchor = hoveredAnchor,
              let entry = projection.entries.first(where: { $0.id == id }),
              let title = bubbleTitle(for: entry) else { return nil }
        return WindowTitleTooltipRequest(chipID: id, title: title, anchorVisibleRect: anchor)
    }

    /// Phase 9: the window chip the pointer is on, for the hover preview. Unlike `bubbleRequest` this is
    /// not gated by the hover style — previews work in the default quiet mode — and only real window
    /// chips qualify (not app-level fallbacks, the shelf, folders or Trash).
    func chipHoverRequest(projection: StripProjection) -> ChipHoverRequest? {
        guard !isPanelHeightResizing, dragController.carriedPayload == nil,
              let id = hoveredEntryID, let anchor = hoveredAnchor,
              let entry = projection.entries.first(where: { $0.id == id }),
              case let .window(item) = entry, !item.isAppLevelFallback else { return nil }
        return ChipHoverRequest(chipID: id, anchorVisibleRect: anchor)
    }

    /// The right-click handler for a window chip, or nil when the classic `NSMenu` should be used
    /// (setting, Finder, app-level fallbacks — those keep their specialised menus).
    func jumpListOpener(for item: StripItem) -> (() -> Void)? {
        guard !settingsStore.chipClassicMenu, !item.isAppLevelFallback,
              !FinderTaskbarPolicy.isFinder(item.bundleIdentifier) else { return nil }
        let id = item.id
        return { [self] in
            if let rect = chipScreenRect(forID: id) { onChipJumpList(id, rect) }
        }
    }

    /// Screen rect of a chip for the jump list's arrow.
    func chipScreenRect(forID id: String) -> CGRect? {
        chipFrames[id].map { stripFrameToScreen($0) }
    }

    /// 右键任务条底板时该不该弹钨极菜单。判定本身在纯 `StripContextMenuZone` 里，
    /// 这里只负责换算坐标、把四个区的帧凑齐（消息区 / 固定文件夹 / 中转格的帧各有独立的
    /// PreferenceKey，从来不合并进 `chipFrames`）。
    func taskbarMenuZoneClaims(atScreen global: CGPoint) -> Bool {
        guard let point = stripPoint(from: global) else { return false }
        // Gap scanning is along x; a rail transposes into the same shape (Phase 18c-2).
        return StripContextMenuZone.claims(
            point: axisPoint(point),
            chipFrames: allStripChipFrames().map(axisRect),
            bounds: axisRect(CGRect(origin: .zero, size: stripRootScreenRect.size)),
            minimumGapWidth: StripContextMenuZone.defaultMinimumGapWidth * dockScale
        )
    }

    /// Whether a section's own widget menu may claim this right-click. A section overlay sits above
    /// the chips inside it (utilities hosts trash and pinned folders), so it has to step aside for
    /// any chip frame that is not its own reported one.
    func sectionMenuZoneClaims(atScreen global: CGPoint, sectionID: String) -> Bool {
        guard let point = stripPoint(from: global) else { return false }
        return StripContextMenuZone.sectionClaims(
            point: axisPoint(point),
            ownID: sectionID,
            frames: frames.chipRegistry.frames.mapValues(axisRect)
        )
    }

    /// Drag-to-resize grip (and its ▲▼ glyph): the right-click zones kept clear of the chips.
    func resizeGripZoneClaims(atScreen global: CGPoint) -> Bool {
        // The grip drags the bar's height with the pointer's y; a rail's thickness is its width,
        // so the grip stays off there and rail thickness comes from Settings (Phase 18c-2).
        guard !isRail else { return false }
        guard let point = stripPoint(from: global) else { return false }
        return StripContextMenuZone.gripClaims(
            point: point,
            chipFrames: allStripChipFrames(),
            bounds: CGRect(origin: .zero, size: stripRootScreenRect.size),
            minimumGapWidth: StripContextMenuZone.defaultMinimumGapWidth * dockScale,
            chipClearance: StripContextMenuZone.defaultGripChipClearance * dockScale
        )
    }

    /// ▲▼ hover only: the grip predicate, but never while the left button is already held. A press
    /// that began anywhere else — a card or drawer-icon drag, a file dragged in, a press still under
    /// the 8pt drag threshold — cannot turn into a resize, so the glyph would promise a drag that
    /// isn't there. A grip press is unaffected: the coordinator ignores hover during its drag, and
    /// `finishDrag` re-reports hover directly, not through here.
    func resizeGripHoverClaims(atScreen global: CGPoint) -> Bool {
        guard NSEvent.pressedMouseButtons & 1 == 0, dragController.draggingPayload == nil else { return false }
        return resizeGripZoneClaims(atScreen: global)
    }

    /// Every chip the strip draws, from the one registry. This used to be a hand-maintained union of
    /// seven tables, and the chip that was missing from it was hit-test-dead while still hovering and
    /// still showing its tooltip; there is nothing to extend by hand now.
    /// Writes the chip registry to `DOCK_CHIP_FRAMES_OUT` so a live pass can click a chip by name.
    ///
    /// The frames are in the `"strip"` space; the root rect is converted once to CG screen coordinates
    /// (top-left origin, the system `CGEvent` takes) so the reader does no geometry of its own. Only when
    /// the switch is set — an unset run does no file I/O at all.
    func dumpChipFramesIfRequested() {
        guard let path = DebugSwitch.chipFramesOut.value() else { return }
        let root = frames.stripRootScreenRect
        guard root != .zero else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(CGPoint(x: root.midX, y: root.midY)) }
            ?? NSScreen.main
        let screenHeight = screen?.frame.height ?? 0
        var chips: [[String: Any]] = []
        for zone in StripChipZone.allCases {
            for (id, frame) in frames.chipRegistry.frames(in: zone) {
                chips.append(["id": id, "zone": zone.rawValue,
                              "x": frame.minX, "y": frame.minY,
                              "w": frame.width, "h": frame.height])
            }
        }
        let payload: [String: Any] = [
            "rootLeft": root.minX,
            "rootTop": screenHeight - (root.minY + root.height),
            "rootWidth": root.width,
            "rootHeight": root.height,
            "screenHeight": screenHeight,
            "chips": chips,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
        else { return }
        // Atomic: a reader polling the file never sees a half-written payload.
        try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    private func allStripChipFrames() -> [CGRect] {
        let hiddenTrash = settingsStore.showsTrashSlot ? CGRect.zero : frames.trashFrame
        return frames.chipRegistry.all.filter { hiddenTrash == .zero || $0 != hiddenTrash }
    }
}
