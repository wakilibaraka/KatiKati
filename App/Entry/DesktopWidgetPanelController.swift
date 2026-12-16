import AppKit
import QuickLookUI
import SwiftUI

struct DesktopWidgetPanelCallbacks {
    var onUpdateItem: (DesktopWidgetItem) -> Void
    var onRemoveBox: () -> Void
    var onSelectTab: (UUID) -> Void
    var onCycleTab: (Int) -> Void
    var onDetachTab: (UUID) -> Void
    var onMergeInto: (UUID) -> Void
    var onAcquireLock: (DesktopInteractionLock) -> Void
    var onReleaseLock: (DesktopInteractionLock) -> Void
    var onDragStarted: () -> Void
    var onDragChanged: (CGSize, Bool) -> Void
    var onDragEnded: (CGSize, Bool) -> Void
    var onResizeStarted: () -> Void
    var onResizeChanged: (DesktopResizeHandle, CGSize) -> Void
    var onResizeEnded: (DesktopResizeHandle, CGSize) -> Void
    /// ML-4: the music card's tuck button is owned by the panel, so the panel — not the card — leaves the screen.
    var onMusicStashToggle: () -> Void = {}
}

@MainActor
private final class DesktopWidgetHostState: ObservableObject {
    @Published var item: DesktopWidgetItem
    @Published var groupTabs: [DesktopWidgetItem]
    @Published var mergeTargets: [(id: UUID, title: String)]
    @Published var themeStyle: DockThemeStyle
    @Published var themeTuning: ThemeTuning
    @Published var usesLiquidGlass: Bool
    @Published var canvasTheme: DesktopCanvasThemeState
    @Published var canvasBounds: CGRect
    @Published var visibleFrame: CGRect
    @Published var isDropHighlighted = false
    @Published var createNewFolderTrigger = 0
    @Published var isTemporarilyExpanded = false
    @Published var activeLocks: Set<DesktopInteractionLock> = []

    init(
        group: DesktopPanelGroup,
        mergeTargets: [(id: UUID, title: String)],
        themeStyle: DockThemeStyle,
        themeTuning: ThemeTuning,
        usesLiquidGlass: Bool,
        canvasTheme: DesktopCanvasThemeState,
        canvasBounds: CGRect,
        visibleFrame: CGRect = .zero
    ) {
        self.item = group.activeItem
        self.groupTabs = group.tabs
        self.mergeTargets = mergeTargets
        self.themeStyle = themeStyle
        self.themeTuning = themeTuning
        self.usesLiquidGlass = usesLiquidGlass
        self.canvasTheme = canvasTheme
        self.canvasBounds = canvasBounds
        self.visibleFrame = visibleFrame
    }
}

private struct DesktopWidgetRootView: View {
    @ObservedObject var hostState: DesktopWidgetHostState
    let folderModelProvider: (DesktopWidgetItem) -> DesktopFolderBoxModel
    let callbacks: DesktopWidgetPanelCallbacks
    let onQuickLook: ([URL]) -> Void
    let onRevealInFinder: () -> Void
    let onExpandCapsule: () -> Void
    let onCollapseCapsule: () -> Void
    let onHoverChanged: (Bool) -> Void

    private var activeModel: DesktopFolderBoxModel {
        folderModelProvider(hostState.item)
    }

    private var itemCount: Int? {
        guard hostState.item.kind == .folder else { return nil }
        if case .loaded(let entries) = activeModel.loadState { return entries.count }
        return nil
    }

    var body: some View {
        if hostState.item.capsuleMode != .expanded && !hostState.isTemporarilyExpanded {
            DesktopCapsuleView(
                item: hostState.item,
                canvasTheme: hostState.canvasTheme,
                itemCount: itemCount,
                usesLiquidGlass: hostState.usesLiquidGlass,
                onUpdateItem: callbacks.onUpdateItem,
                onExpandTriggered: onExpandCapsule,
                onRemoveBox: callbacks.onRemoveBox,
                onAcquireLock: callbacks.onAcquireLock,
                onReleaseLock: callbacks.onReleaseLock,
                onDragStarted: callbacks.onDragStarted,
                onDragChanged: callbacks.onDragChanged,
                onDragEnded: callbacks.onDragEnded
            )
            .environment(\.dockThemeStyle, hostState.themeStyle)
            .environment(\.themeTuning, hostState.themeTuning)
        } else {
            let model = activeModel
            DesktopWidgetChromeView(
                item: hostState.item,
                canvasTheme: hostState.canvasTheme,
                canvasBounds: hostState.canvasBounds,
                groupTabs: hostState.groupTabs,
                mergeTargets: hostState.mergeTargets,
                itemCount: itemCount,
                usesLiquidGlass: hostState.usesLiquidGlass,
                isDropHighlighted: hostState.isDropHighlighted,
                onUpdateItem: callbacks.onUpdateItem,
                onSelectTab: callbacks.onSelectTab,
                onCycleTab: callbacks.onCycleTab,
                onDetachTab: callbacks.onDetachTab,
                onMergeInto: callbacks.onMergeInto,
                onNewFolder: { hostState.createNewFolderTrigger += 1 },
                onRevealInFinder: onRevealInFinder,
                onRemoveBox: callbacks.onRemoveBox,
                onAcquireLock: callbacks.onAcquireLock,
                onReleaseLock: callbacks.onReleaseLock,
                onDragStarted: callbacks.onDragStarted,
                onDragChanged: callbacks.onDragChanged,
                onDragEnded: callbacks.onDragEnded,
                onResizeStarted: callbacks.onResizeStarted,
                onResizeChanged: callbacks.onResizeChanged,
                onResizeEnded: callbacks.onResizeEnded,
                onHoverChanged: onHoverChanged,
                onCollapseCapsule: onCollapseCapsule
            ) {
                Group {
                switch hostState.item.kind {
                case .todo:
                    DesktopTodoBoxView(
                        tasks: ProductivityServices.shared.tasks,
                        onAcquireLock: callbacks.onAcquireLock,
                        onReleaseLock: callbacks.onReleaseLock
                    )
                case .clock:
                    if let weather = AppDelegate.shared?.weatherService {
                        DesktopClockBoxView(weather: weather)
                    }
                case .quickCapture:
                    DesktopQuickCaptureBoxView(
                        store: DesktopQuickCaptureStore.shared,
                        onAcquireLock: callbacks.onAcquireLock,
                        onReleaseLock: callbacks.onReleaseLock
                    )
                case .glance:
                    DesktopGlanceBoxView()
                case .weather:
                    if let weather = AppDelegate.shared?.weatherService {
                        DesktopWeatherBoxView(service: weather)
                    }
                case .music:
                    DesktopVinylBoxView(
                        service: DesktopWidgetServices.nowPlaying,
                        onRequestHeight: { height in
                            var item = hostState.item
                            item.frame.size.height = height
                            callbacks.onUpdateItem(item)
                        },
                        onStashToggle: { callbacks.onMusicStashToggle() }
                    )
                case .search:
                    DesktopSearchPillView()
                case .wordOfTheDay:
                    DesktopWordOfTheDayBoxView()
                case .yearProgress:
                    DesktopYearProgressBoxView()
                case .keepAwake:
                    DesktopKeepAwakeBoxView()
                case .habitStreak:
                    DesktopHabitStreakBoxView()
                case .storageGlance:
                    DesktopStorageGlanceBoxView()
                case .pinnedNote:
                    DesktopPinnedNoteBoxView(controller: AppDelegate.shared?.notesController)
                case .quickPasteClipboard:
                    DesktopClipboardBoxView()
                default:
                    DesktopFolderBoxView(
                        item: hostState.item,
                        model: model,
                        onUpdateItem: callbacks.onUpdateItem,
                        onQuickLook: onQuickLook,
                        onAcquireLock: callbacks.onAcquireLock,
                        onReleaseLock: callbacks.onReleaseLock,
                        onDropTargetedChanged: { hostState.isDropHighlighted = $0 },
                        createNewFolderTrigger: $hostState.createNewFolderTrigger
                    )
                }
            }
            .id(hostState.item.id)
        }
        .environment(\.dockThemeStyle, hostState.themeStyle)
        .environment(\.themeTuning, hostState.themeTuning)
        }
    }
}

private final class DesktopWidgetPanel: NonConstrainingPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosts one desktop-layer `NSPanel` for a `DesktopPanelGroup` (supporting tabs, Quick Reveal, and QuickLook).
@MainActor
final class DesktopWidgetPanelController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let desktopLayerLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    let panelKey: UUID
    private let panel: DesktopWidgetPanel
    private let hostState: DesktopWidgetHostState
    private var tabModels: [UUID: DesktopFolderBoxModel] = [:]
    private let callbacks: DesktopWidgetPanelCallbacks

    private var activeLocks: Set<DesktopInteractionLock> = []
    private var collapseTask: Task<Void, Never>?
    private var quickLookURLs: [URL] = []
    private var keyMonitor: Any?
    private var wrappedCallbacks: DesktopWidgetPanelCallbacks?
    /// Released while hidden under Resource Saver, then rebuilt on the next show.
    private var hostingView: NSView?

    init(
        group: DesktopPanelGroup,
        mergeTargets: [(id: UUID, title: String)],
        themeStyle: DockThemeStyle,
        themeTuning: ThemeTuning,
        usesLiquidGlass: Bool,
        canvasTheme: DesktopCanvasThemeState,
        canvasBounds: CGRect,
        visibleFrame: CGRect = .zero,
        showOnAllSpaces: Bool,
        callbacks: DesktopWidgetPanelCallbacks
    ) {
        self.panelKey = group.panelKey
        self.callbacks = callbacks
        let state = DesktopWidgetHostState(
            group: group,
            mergeTargets: mergeTargets,
            themeStyle: themeStyle,
            themeTuning: themeTuning,
            usesLiquidGlass: usesLiquidGlass,
            canvasTheme: canvasTheme,
            canvasBounds: canvasBounds,
            visibleFrame: visibleFrame
        )
        self.hostState = state

        let visible = (visibleFrame.isEmpty || visibleFrame.height < 100) ? group.activeItem.frame : visibleFrame
        let initialFrame: CGRect
        if group.activeItem.capsuleMode == .expanded {
            initialFrame = group.activeItem.frame
        } else if case .edgeDocked(let edge) = group.activeItem.capsuleMode {
            let ratio = group.activeItem.edgePositionRatio(for: edge, in: visible)
            initialFrame = DesktopCapsuleLayout.dockedFrame(edge: edge, positionRatio: ratio, visibleFrame: visible)
        } else {
            initialFrame = DesktopCapsuleLayout.capsuleFrame(for: group.activeItem.frame, visibleFrame: visible)
        }

        let outerFrame = Self.outerPanelFrame(for: initialFrame)
        let panel = DesktopWidgetPanel(
            contentRect: outerFrame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.becomesKeyOnlyIfNeeded = true
        panel.isFloatingPanel = false
        panel.level = Self.desktopLayerLevel
        panel.title = group.activeItem.title
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = Self.collectionBehavior(showOnAllSpaces: showOnAllSpaces)
        self.panel = panel
        super.init()

        syncModels(for: group.tabs)
        let wrappedCallbacks = DesktopWidgetPanelCallbacks(
            onUpdateItem: callbacks.onUpdateItem,
            onRemoveBox: callbacks.onRemoveBox,
            onSelectTab: callbacks.onSelectTab,
            onCycleTab: callbacks.onCycleTab,
            onDetachTab: callbacks.onDetachTab,
            onMergeInto: callbacks.onMergeInto,
            onAcquireLock: { [weak self] lock in
                guard let self else { return }
                self.activeLocks.insert(lock)
                self.hostState.activeLocks = self.activeLocks
                self.collapseTask?.cancel()
                self.callbacks.onAcquireLock(lock)
            },
            onReleaseLock: { [weak self] lock in
                guard let self else { return }
                self.activeLocks.remove(lock)
                self.hostState.activeLocks = self.activeLocks
                self.callbacks.onReleaseLock(lock)
                if self.hostState.item.capsuleMode != .expanded, self.hostState.isTemporarilyExpanded {
                    self.scheduleCollapse()
                }
            },
            onDragStarted: callbacks.onDragStarted,
            onDragChanged: callbacks.onDragChanged,
            onDragEnded: callbacks.onDragEnded,
            onResizeStarted: callbacks.onResizeStarted,
            onResizeChanged: callbacks.onResizeChanged,
            onResizeEnded: callbacks.onResizeEnded,
            onMusicStashToggle: { [weak self] in self?.toggleMusicStash() }
        )
        self.wrappedCallbacks = wrappedCallbacks
        installSurface(with: wrappedCallbacks)
        installKeyMonitor()
    }

    private func installSurface(with wrappedCallbacks: DesktopWidgetPanelCallbacks) {
        guard hostingView == nil else { return }
        self.wrappedCallbacks = wrappedCallbacks
        let root = DesktopWidgetRootView(
            hostState: hostState,
            folderModelProvider: { [weak self] item in
                self?.model(for: item) ?? DesktopFolderBoxModel(
                    backingPath: item.backingPath ?? NSHomeDirectory(),
                    sortMode: item.sortMode,
                    manualOrder: item.manualOrder
                )
            },
            callbacks: wrappedCallbacks,
            onQuickLook: { [weak self] urls in self?.toggleQuickLook(for: urls) },
            onRevealInFinder: { [weak self] in
                guard let path = self?.hostState.item.backingPath else { return }
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            },
            onExpandCapsule: { [weak self] in self?.expandCapsule() },
            onCollapseCapsule: { [weak self] in self?.collapseCapsule() },
            onHoverChanged: { [weak self] isHovered in
                if isHovered {
                    self?.collapseTask?.cancel()
                    self?.collapseTask = nil
                } else {
                    self?.scheduleCollapse()
                }
            }
        )
        let host = FirstMouseHostingView(rootView: root)
        hostingView = host
        panel.contentView = host
    }

    private func ensureSurface() {
        if hostingView == nil, let wrappedCallbacks {
            installSurface(with: wrappedCallbacks)
        }
    }

    private func releaseSurfaceIfAllowed() {
        guard DesktopPerformanceStore.shared.settings.releasesHiddenSurfaces else { return }
        hostingView = nil
        panel.contentView = nil
    }

    var windowNumber: Int { panel.windowNumber }

    // MARK: - ML-4: panel-level edge stash

    private var musicStashEdge: MusicStashEdge?
    private var musicStashRevealed = false
    private var stashMonitor: Any?
    private var stashRestashTask: Task<Void, Never>?

    /// Tuck the whole panel off the nearest horizontal edge; a second call brings it back.
    func toggleMusicStash() {
        guard hostState.item.kind == .music else { return }
        guard musicStashEdge == nil else { clearMusicStash(); return }
        let visible = stashVisibleFrame()
        musicStashEdge = panel.frame.midX < visible.midX ? .left : .right
        musicStashRevealed = false
        installStashMonitor()
        applyStashFrame(animated: true)
    }

    func clearMusicStash() {
        guard musicStashEdge != nil else { return }
        musicStashEdge = nil
        musicStashRevealed = false
        removeStashMonitor()
        stashRestashTask?.cancel()
        stashRestashTask = nil
        applyStashFrame(animated: true)
    }

    private func stashVisibleFrame() -> CGRect {
        if hostState.visibleFrame.width > 100 { return hostState.visibleFrame }
        return panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? panel.frame
    }

    /// The panel's own frame including the stash offset, so every caller agrees on where it lives.
    private var stashedOuterFrame: CGRect {
        let target = effectiveWidgetFrame(for: hostState.item, isExpanded: hostState.isTemporarilyExpanded)
        let outer = Self.outerPanelFrame(for: target)
        guard let edge = musicStashEdge else { return outer }
        let visible = stashVisibleFrame()
        return musicStashRevealed
            ? MusicEdgeStash.revealedFrame(outer, in: visible, edge: edge)
            : MusicEdgeStash.stashedFrame(outer, in: visible, edge: edge)
    }

    private func applyStashFrame(animated: Bool) {
        let target = stashedOuterFrame
        guard panel.frame != target else { return }
        if animated { animateToOuterFrame(target) } else { panel.setFrame(target, display: true) }
    }

    /// A stashed panel only keeps `MusicEdgeStash.revealWidth` on screen, and it is not key, so it never sees
    /// the cursor arrive from the screen edge. A global mouse monitor (mouse events need no permission) does.
    private func installStashMonitor() {
        removeStashMonitor()
        stashMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved]) { [weak self] _ in
            Task { @MainActor in self?.revealStashIfNeeded() }
        }
    }

    private func removeStashMonitor() {
        if let stashMonitor { NSEvent.removeMonitor(stashMonitor) }
        stashMonitor = nil
    }

    private func revealStashIfNeeded() {
        guard let edge = musicStashEdge, !musicStashRevealed else { return }
        let visible = stashVisibleFrame()
        let zone = MusicEdgeStash.revealZone(in: panel.frame, edge: edge, visible: visible)
        guard zone.contains(NSEvent.mouseLocation) else { return }
        musicStashRevealed = true
        applyStashFrame(animated: true)
        scheduleRestash()
    }

    private func scheduleRestash() {
        stashRestashTask?.cancel()
        stashRestashTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard let self, let edge = self.musicStashEdge, self.musicStashRevealed else { return }
                let frame = self.panel.frame.insetBy(dx: -6, dy: -6)
                if frame.contains(NSEvent.mouseLocation) { continue }
                _ = edge
                self.musicStashRevealed = false
                self.applyStashFrame(animated: true)
                return
            }
        }
    }
    var currentFrame: CGRect {
        effectiveWidgetFrame(for: hostState.item, isExpanded: hostState.isTemporarilyExpanded)
    }
    var activeWidgetID: UUID { hostState.item.id }

    func update(
        group: DesktopPanelGroup,
        mergeTargets: [(id: UUID, title: String)],
        visibility: DesktopCanvasVisibility,
        themeStyle: DockThemeStyle,
        themeTuning: ThemeTuning,
        usesLiquidGlass: Bool,
        canvasTheme: DesktopCanvasThemeState,
        canvasBounds: CGRect,
        visibleFrame: CGRect = .zero,
        showOnAllSpaces: Bool
    ) {
        syncModels(for: group.tabs)
        hostState.item = group.activeItem
        hostState.groupTabs = group.tabs
        hostState.mergeTargets = mergeTargets
        hostState.themeStyle = themeStyle
        hostState.themeTuning = themeTuning
        hostState.usesLiquidGlass = usesLiquidGlass
        hostState.canvasTheme = canvasTheme
        hostState.canvasBounds = canvasBounds
        if !visibleFrame.isEmpty { hostState.visibleFrame = visibleFrame }

        let targetFrame = effectiveWidgetFrame(for: group.activeItem, isExpanded: hostState.isTemporarilyExpanded)
        if musicStashEdge != nil {
            applyStashFrame(animated: false)
        } else {
            let targetOuter = Self.outerPanelFrame(for: targetFrame)
            if panel.frame != targetOuter {
                panel.setFrame(targetOuter, display: true)
            }
        }
        let targetBehavior = Self.collectionBehavior(showOnAllSpaces: showOnAllSpaces)
        if panel.collectionBehavior != targetBehavior {
            panel.collectionBehavior = targetBehavior
        }

        applyVisibility(visibility, isWidgetHidden: group.activeItem.isHidden)
    }

    func applyLiveFrame(_ frame: CGRect, canvasBounds: CGRect? = nil) {
        var next = hostState.item
        next.frame = frame
        hostState.item = next
        if let canvasBounds { hostState.canvasBounds = canvasBounds }
        if musicStashEdge != nil {
            applyStashFrame(animated: false)
        } else {
            let outer = Self.outerPanelFrame(for: frame)
            if panel.frame != outer {
                panel.setFrame(outer, display: true)
            }
        }
    }

    func applyVisibility(_ visibility: DesktopCanvasVisibility, isWidgetHidden: Bool) {
        if isWidgetHidden || visibility == .hiddenAll {
            if panel.isVisible { panel.orderOut(nil) }
            releaseSurfaceIfAllowed()
            return
        }
        ensureSurface()
        switch visibility {
        case .desktopLayer:
            panel.isFloatingPanel = false
            if panel.level != Self.desktopLayerLevel { panel.level = Self.desktopLayerLevel }
            if !panel.isVisible { panel.orderFront(nil) }
        case .quickRevealed:
            if panel.level != .floating { panel.level = .floating }
            if !panel.isVisible { panel.orderFront(nil) }
            else { panel.orderFrontRegardless() }
        case .hiddenAll:
            if panel.isVisible { panel.orderOut(nil) }
            releaseSurfaceIfAllowed()
        }
    }

    /// The panel's frame while it is visible, for bridge clearance to Wijeti.
    func clearanceFrame() -> CGRect? {
        guard panel.isVisible else { return nil }
        return panel.frame
    }

    func contains(screenPoint: CGPoint) -> Bool {
        guard panel.isVisible else { return false }
        if musicStashEdge != nil { return panel.frame.contains(screenPoint) }
        let frame = effectiveWidgetFrame(for: hostState.item, isExpanded: hostState.isTemporarilyExpanded)
        return frame.contains(screenPoint)
    }

    func tearDown() {
        collapseTask?.cancel()
        collapseTask = nil
        removeStashMonitor()
        stashRestashTask?.cancel()
        stashRestashTask = nil
        musicStashEdge = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        for model in tabModels.values { model.stop() }
        tabModels.removeAll()
        if let ql = QLPreviewPanel.shared(), ql.isVisible, ql.dataSource === self {
            ql.orderOut(nil)
        }
        panel.orderOut(nil)
        hostingView = nil
        panel.contentView = nil
        panel.close()
    }

    // MARK: - Capsule Frame & Hover Mechanics

    private func effectiveWidgetFrame(for item: DesktopWidgetItem, isExpanded: Bool) -> CGRect {
        let visible = (hostState.visibleFrame.isEmpty || hostState.visibleFrame.height < 100)
            ? (panel.screen?.visibleFrame ?? item.frame)
            : hostState.visibleFrame
        if item.capsuleMode == .expanded || isExpanded {
            if case .edgeDocked(let edge) = item.capsuleMode {
                let ratio = item.edgePositionRatio(for: edge, in: visible)
                let cap = DesktopCapsuleLayout.dockedFrame(edge: edge, positionRatio: ratio, visibleFrame: visible)
                return DesktopCapsuleLayout.expandedFrame(from: cap, originalSize: item.frame.size, dockedEdge: edge, visibleFrame: visible)
            } else if item.capsuleMode == .capsule {
                let cap = DesktopCapsuleLayout.capsuleFrame(for: item.frame, visibleFrame: visible)
                return DesktopCapsuleLayout.expandedFrame(from: cap, originalSize: item.frame.size, dockedEdge: nil, visibleFrame: visible)
            } else {
                return item.frame
            }
        } else {
            switch item.capsuleMode {
            case .edgeDocked(let edge):
                let ratio = item.edgePositionRatio(for: edge, in: visible)
                return DesktopCapsuleLayout.dockedFrame(edge: edge, positionRatio: ratio, visibleFrame: visible)
            case .capsule:
                return DesktopCapsuleLayout.capsuleFrame(for: item.frame, visibleFrame: visible)
            case .expanded:
                return item.frame
            }
        }
    }

    private func animateToOuterFrame(_ outer: CGRect) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reduceMotion {
            panel.setFrame(outer, display: true)
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(outer, display: true)
            }
        }
    }

    private func expandCapsule() {
        guard hostState.item.capsuleMode != .expanded, !hostState.isTemporarilyExpanded else { return }
        collapseTask?.cancel()
        collapseTask = nil
        hostState.isTemporarilyExpanded = true
        animateToOuterFrame(stashedOuterFrame)
    }

    private func scheduleCollapse() {
        guard hostState.item.capsuleMode != .expanded, hostState.isTemporarilyExpanded else { return }
        collapseTask?.cancel()
        collapseTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard let self, !Task.isCancelled else { return }
            let mouseLoc = NSEvent.mouseLocation
            let isHovered = self.panel.frame.contains(mouseLoc)
            if !DesktopCapsuleHoverPolicy.shouldRemainExpanded(isHovered: isHovered, activeLocks: self.activeLocks) {
                self.hostState.isTemporarilyExpanded = false
                let targetFrame = self.effectiveWidgetFrame(for: self.hostState.item, isExpanded: false)
                self.animateToOuterFrame(Self.outerPanelFrame(for: targetFrame))
            }
        }
    }

    private func collapseCapsule() {
        guard hostState.item.capsuleMode != .expanded, hostState.isTemporarilyExpanded else { return }
        collapseTask?.cancel()
        collapseTask = nil
        hostState.isTemporarilyExpanded = false
        let targetFrame = effectiveWidgetFrame(for: hostState.item, isExpanded: false)
        animateToOuterFrame(Self.outerPanelFrame(for: targetFrame))
    }

    // MARK: - Models & Key Handling

    private func syncModels(for tabs: [DesktopWidgetItem]) {
        let liveIDs = Set(tabs.map(\.id))
        for (id, model) in tabModels where !liveIDs.contains(id) {
            model.stop()
            tabModels.removeValue(forKey: id)
        }
        for tab in tabs {
            _ = model(for: tab)
        }
    }

    private func model(for item: DesktopWidgetItem) -> DesktopFolderBoxModel {
        let path = item.kind == .folder ? (item.backingPath ?? NSHomeDirectory()) : "/var/empty"
        if let existing = tabModels[item.id] {
            existing.updateConfig(backingPath: path, sortMode: item.sortMode, manualOrder: item.manualOrder)
            return existing
        }
        let tabID = item.id
        let model = DesktopFolderBoxModel(
            backingPath: path,
            sortMode: item.sortMode,
            manualOrder: item.manualOrder,
            onManualOrderUpdated: { [weak self] updatedOrder in
                guard let self else { return }
                guard var target = self.hostState.groupTabs.first(where: { $0.id == tabID }) else { return }
                target.manualOrder = updatedOrder
                self.callbacks.onUpdateItem(target)
            }
        )
        tabModels[tabID] = model
        model.start()
        return model
    }

    private func toggleQuickLook(for urls: [URL]) {
        guard !urls.isEmpty, let ql = QLPreviewPanel.shared() else { return }
        if ql.isVisible && ql.dataSource === self && quickLookURLs == urls {
            ql.orderOut(nil)
            return
        }
        quickLookURLs = urls
        ql.dataSource = self
        ql.delegate = self
        if ql.isVisible { ql.reloadData() } else { ql.makeKeyAndOrderFront(nil) }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, NSApp.keyWindow === self.panel else { return event }
            if self.panel.firstResponder is NSTextView { return event }
            if event.keyCode == 48, event.modifierFlags.contains(.control), self.hostState.groupTabs.count > 1 {
                self.callbacks.onCycleTab(event.modifierFlags.contains(.shift) ? -1 : 1)
                return nil
            }
            if event.keyCode == 49, let model = self.tabModels[self.hostState.item.id] {
                let urls = model.selectedPaths.map { URL(fileURLWithPath: $0) }
                guard !urls.isEmpty else { return event }
                self.toggleQuickLook(for: urls)
                return nil
            }
            return event
        }
    }

    // MARK: - QLPreviewPanelDataSource & Delegate

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { quickLookURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0, index < quickLookURLs.count else { return nil }
            return quickLookURLs[index] as NSURL
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool { false }

    private static func outerPanelFrame(for widgetFrame: CGRect) -> CGRect {
        widgetFrame.insetBy(dx: -PanelLayoutMetrics.shadowPadding, dy: -PanelLayoutMetrics.shadowPadding)
    }

    private static func collectionBehavior(showOnAllSpaces: Bool) -> NSWindow.CollectionBehavior {
        showOnAllSpaces
            ? [.canJoinAllSpaces, .stationary, .ignoresCycle]
            : [.stationary, .ignoresCycle]
    }
}

// MARK: - ML-3: lock-screen music card (opt-in, private SkyLight space)

/// Draws the same `MusicGlassCardView` over the lock UI while the Mac is locked. There is no public API for
/// this: the card is pinned into the app's private SkyLight space (`OverlaySpaceHost`) and, when any of
/// those symbols is missing, the controller simply never shows anything. It is click-through because
/// `loginwindow` refuses synthesized input in the auth context — the card is a glanceable control surface,
/// never a way to drive the password prompt.
@MainActor
final class LockScreenMusicCardController {
    static let shared = LockScreenMusicCardController()

    private var panel: NSPanel?
    private var backdropPanel: NSPanel?
    private var clockPanel: NSPanel?
    private var spaceHost: OverlaySpaceHost?
    private var observers: [NSObjectProtocol] = []
    private var widgetObserver: NSObjectProtocol?
    private var isRunning = false
    private var isLocked = false

    private init() {}

    /// DW-13: the same controller hosts the clock layer, so a Mac with only the clock enabled still gets a lock
    /// surface. Each surface is independent: the music card can be off while the clock is on, and vice versa.
    static var isEnabled: Bool {
        guard !CanvasOwnership.wijetiOwnsCanvas else { return false }
        // While Wijeti owns the lock screen, KatiKati's cards stay off even with the switch on:
        // the switch records what the user wants, the delegation decides who draws it.
        guard !SurfaceDelegation.isDelegated(.lockScreen) else { return false }
        return UserDefaults.standard.bool(forKey: MusicSurfaceConfig.lockScreenCardKey)
            || WallpaperWidgetStore.load().lockScreenClock
    }

    /// Idempotent. Refuses to run when the private space cannot be created.
    func start() {
        guard !isRunning, Self.isEnabled, OverlaySpaceHost.isEnabled else { return }
        guard let host = OverlaySpaceHost.make() else { return }
        spaceHost = host
        isRunning = true
        let distributed = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            observers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isLocked = locked
                    if locked { self?.show() } else { self?.hide() }
                }
            })
        }
        widgetObserver = NotificationCenter.default.addObserver(
            forName: WallpaperWidgetStore.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isLocked else { return }
                self.show()
            }
        }
    }

    func stop() {
        isRunning = false
        isLocked = false
        hide()
        let distributed = DistributedNotificationCenter.default()
        observers.forEach { distributed.removeObserver($0) }
        observers = []
        if let widgetObserver { NotificationCenter.default.removeObserver(widgetObserver) }
        widgetObserver = nil
        spaceHost?.tearDown()
        spaceHost = nil
    }

    func refresh() {
        if Self.isEnabled {
            start()
            if isLocked { show() }
        } else {
            stop()
        }
    }

    private func show() {
        guard isRunning, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        isLocked = true
        let defaults = UserDefaults.standard
        let widgets = WallpaperWidgetStore.load()
        let musicEnabled = defaults.bool(forKey: MusicSurfaceConfig.lockScreenCardKey)
        let showsCalendar = defaults.bool(forKey: LockScreenPrefs.calendarEnabledKey)
        let showsGlance = defaults.object(forKey: LockScreenPrefs.glanceEnabledKey) as? Bool ?? true
        let showsBackdrop = defaults.bool(forKey: LockScreenPrefs.fullArtBackdropKey)

        let selection = MusicSurfaceConfig.styleSelection()
        let cardLayout = selection.layout(for: .lockScreen) == .slim ? .full : selection.layout(for: .lockScreen)
        let musicHeight = cardLayout.lockHeight(showsVolumeRow: MusicSurfaceConfig.isLockVolumeEnabled)
        let totalHeight = LockScreenSurfacePolicy.stackHeight(
            musicHeight: musicHeight,
            showsCalendar: showsCalendar,
            calendarRowCount: 3,
            showsGlance: showsGlance
        )
        let size = CGSize(width: MusicCardLayout.lockWidth, height: totalHeight)
        let frame = CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.minY + max(120, screen.frame.height * 0.14),
            width: size.width,
            height: size.height
        )

        var pinNumbers: [Int] = []
        // DW-13: the clock layer is independent of the music card, so it is drawn first and always at the top.
        if widgets.lockScreenClock {
            let clock = clockPanel ?? makePanel(assignToMain: false)
            clockPanel = clock
            clock.contentView = NSHostingView(rootView: WallpaperLockClockView(config: widgets))
            let size = CGSize(width: min(screen.frame.width * 0.60, 780), height: 190)
            clock.setFrame(CGRect(x: screen.frame.midX - size.width / 2,
                                  y: screen.frame.maxY - size.height - 110,
                                  width: size.width, height: size.height), display: true)
            clock.orderFrontRegardless()
            if clock.windowNumber > 0 { pinNumbers.append(clock.windowNumber) }
        } else {
            clockPanel?.orderOut(nil)
            clockPanel?.contentView = nil
        }
        guard musicEnabled else {
            panel?.orderOut(nil)
            panel?.contentView = nil
            backdropPanel?.orderOut(nil)
            backdropPanel?.contentView = nil
            if let spaceHost, !pinNumbers.isEmpty { _ = spaceHost.pin(windowNumbers: pinNumbers) }
            return
        }
        if showsBackdrop {
            let bg = backdropPanel ?? makePanel(assignToMain: false)
            backdropPanel = bg
            bg.contentView = NSHostingView(rootView: LockScreenFullArtBackdropView(service: DesktopWidgetServices.nowPlaying))
            bg.setFrame(screen.frame, display: true)
            bg.orderFrontRegardless()
            if bg.windowNumber > 0 { pinNumbers.append(bg.windowNumber) }
        } else {
            backdropPanel?.orderOut(nil)
            backdropPanel?.contentView = nil
        }

        let window = panel ?? makePanel(assignToMain: true)
        let stack = LockScreenStackView(
            nowPlaying: DesktopWidgetServices.nowPlaying,
            selection: selection,
            showsCalendar: showsCalendar,
            showsGlance: showsGlance,
            musicHeight: musicHeight
        )
        window.contentView = NSHostingView(rootView: stack)
        window.setFrame(frame, display: true)
        window.orderFrontRegardless()
        if window.windowNumber > 0 { pinNumbers.append(window.windowNumber) }
        // Best effort: the private space is what puts it over the lock UI. Read-back is the only proof.
        if let spaceHost, !pinNumbers.isEmpty {
            _ = spaceHost.pin(windowNumbers: pinNumbers)
        }
    }

    private func hide() {
        isLocked = false
        panel?.orderOut(nil)
        panel?.contentView = nil
        backdropPanel?.orderOut(nil)
        backdropPanel?.contentView = nil
        clockPanel?.orderOut(nil)
        clockPanel?.contentView = nil
    }

    private func makePanel(assignToMain: Bool) -> NSPanel {
        let window = LockScreenMusicCardPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        if assignToMain { panel = window }
        return window
    }
}

private final class LockScreenMusicCardPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - §10 desktop music widget controller

/// One remembered music panel per display. The panel is created at the level the preset policy allows —
/// poster below the Finder icons (and click-through), everything else above the icons — and never above a
/// normal app window. `.fullScreenNone` keeps it out of full-screen spaces, and its animations stop whenever
/// the window is hidden or covered.
@MainActor
final class MusicDesktopWidgetController {
    static let shared = MusicDesktopWidgetController()

    private final class MusicSurfacePanel: NSPanel {
        var hostedPreset: MusicDesktopWidgetPreset?
        var displayID: String = ""
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    private var panels: [String: MusicSurfacePanel] = [:]
    private var placements: [String: MusicDesktopWidgetPlacement] = [:]
    private var observers: [NSObjectProtocol] = []
    private let store = MusicDesktopWidgetFrameStore()
    private var isRunning = false

    private init() {}

    /// Idempotent: the app calls this once at launch; Settings calls `reload()` after a change.
    func start() {
        guard !CanvasOwnership.wijetiOwnsCanvas else { return }
        guard !isRunning else { reload(); return }
        isRunning = true
        print("[musicdesk] start enabled=\(MusicSurfaceConfig.isDesktopWidgetEnabled) preset=\(MusicSurfaceConfig.desktopPreset().rawValue) screens=\(NSScreen.screens.count)")
        reload()
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: MusicSurfaceConfig.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicDesktopWidgetController.shared.reload() }
        })
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicDesktopWidgetController.shared.reload() }
        })
        // The desktop surface can be handed to Wijeti while this controller is running: the same
        // switch that stops the canvas must stop these panels, or two apps paint one desktop.
        observers.append(center.addObserver(forName: .surfaceDelegationChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { MusicDesktopWidgetController.shared.reload() }
        })
    }

    func stop() {
        isRunning = false
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
        placements.removeAll()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
    }

    /// Rebuilds the panels for the current preset, display set and enabled state.
    func reload() {
        guard !CanvasOwnership.wijetiOwnsCanvas else { return }
        guard isRunning else { return }
        let enabled = MusicSurfaceConfig.isDesktopWidgetEnabled && SurfaceDelegation.paintsDesktop()
        if MusicSurfaceConfig.isDesktopWidgetEnabled, !SurfaceDelegation.paintsDesktop() {
            print("[musicdesk] suppressed: the desktop surface is handed to Wijeti")
        }
        let preset = MusicSurfaceConfig.desktopPreset()
        guard enabled else {
            panels.values.forEach { panel in
                Self.setAnimations(paused: true, on: panel)
                panel.orderOut(nil)
            }
            return
        }
        var seen = Set<String>()
        for screen in NSScreen.screens {
            let id = Self.displayID(for: screen)
            seen.insert(id)
            let panel = panels[id] ?? makePanel(displayID: id)
            panels[id] = panel
            let bounds = screen.visibleFrame
            // A placement whose panel has gone (display reconnected) is rebuilt around the new panel.
            let reusable = placements[id].flatMap { $0.panel == nil ? nil : $0 }
            let placement = reusable ?? MusicDesktopWidgetPlacement(panel: panel,
                                                                    displayID: id,
                                                                    preset: preset,
                                                                    bounds: bounds,
                                                                    store: store)
            placement.update(preset: preset, bounds: bounds)
            placements[id] = placement
            configure(panel, preset: preset,
                      interaction: preset == .poster ? nil : placement.interaction)
            let rect = placement.restoredFrame ?? MusicDesktopWidgetGeometry.rect(for: preset, in: bounds)
            placement.applyFrame(MusicDesktopWidgetGeometry.clamp(rect, into: bounds), display: true)
            panel.orderFrontRegardless()
            Self.setAnimations(paused: MusicDesktopWidgetPolicy.pausesAnimations(isHidden: false,
                                                                                 isOccluded: !panel.occlusionState.contains(.visible)),
                               on: panel)
        }
        for (id, panel) in panels where !seen.contains(id) {
            panel.orderOut(nil)
            panels[id] = nil
            placements[id] = nil
        }
    }

    private func makePanel(displayID: String) -> MusicSurfacePanel {
        let panel = MusicSurfacePanel(contentRect: CGRect(x: 0, y: 0, width: 320, height: 240),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered,
                                      defer: false)
        panel.displayID = displayID
        panel.isFloatingPanel = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: panel, queue: .main) { [weak panel] _ in
            guard let panel else { return }
            MainActor.assumeIsolated { MusicDesktopWidgetController.shared.persist(panel) }
        })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { [weak panel] _ in
            guard let panel else { return }
            MainActor.assumeIsolated {
                MusicDesktopWidgetController.setAnimations(paused: !panel.occlusionState.contains(.visible), on: panel)
            }
        })
        return panel
    }

    private func configure(_ panel: MusicSurfacePanel,
                           preset: MusicDesktopWidgetPreset,
                           interaction: MusicDesktopWidgetInteraction?) {
        let level = MusicDesktopWidgetPolicy.windowLevel(for: preset)
        // Invariant: a music panel never reaches a normal app window's level.
        assert(level < MusicDesktopWidgetPolicy.normalWindowLevel, "music panel above app windows")
        panel.level = NSWindow.Level(rawValue: level)
        panel.ignoresMouseEvents = MusicDesktopWidgetPolicy.ignoresMouseEvents(for: preset)
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        if panel.hostedPreset != preset {
            let host = NSHostingView(rootView: MusicDesktopPresetView(preset: preset, interaction: interaction))
            host.wantsLayer = true
            panel.contentView = host
            panel.hostedPreset = preset
        }
    }

    /// A window move or live resize finished: snap and record it for this display.
    private func persist(_ panel: MusicSurfacePanel) {
        placements[panel.displayID]?.commit()
    }

    private static func setAnimations(paused: Bool, on panel: NSPanel) {
        panel.contentView?.layer?.speed = paused ? 0 : 1
    }

    private static func displayID(for screen: NSScreen) -> String {
        let number = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if number != 0, let unmanaged = CGDisplayCreateUUIDFromDisplayID(number) {
            let uuid = unmanaged.takeRetainedValue()
            if let text = CFUUIDCreateString(nil, uuid) { return text as String }
        }
        return screen.localizedName
    }

}
