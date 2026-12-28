import AppKit
import Combine
import SwiftUI

/// The deck settings one panel needs (snapshot taken by the orchestrator; `Equatable` so an unchanged
/// snapshot makes `update` a no-op).
struct DeckSettings: Equatable {
    var scale: Double = 1
    var magnify = true
    var keepOpen = false
    var openOnHover = false
    var tabPreview = true
    var tileStyle: EdgeTileStyle = .glass
    var tabFont = ""
    var yRatio: Double = 0.5
    var prefs = EdgeBarPrefs()
}

/// One deck per `EdgeSlotSet.SlotKey` (Phase 7A-D2): a pill of colour dashes at rest that fans into shingled
/// paper tabs and round buttons when the pointer reaches the edge — after noty's deck (MIT, NOTICE §5).
/// Non-activating, all-Spaces panel, resized per state (never animated; content animates two frames later).
/// Owned by `TaskbarScreenOrchestrator`; never part of `units`. Pointer input arrives from the orchestrator's
/// existing mouse poll (`pollMouse`), so there is no extra global monitor.
@MainActor
final class EdgeBarPanelController {
    let slotKey: EdgeSlotSet.SlotKey
    private let snapshotStore: StatusTrioSnapshotStore
    private let popup = EdgeFlyoutController()
    private let notesPopup = EdgeNotesPopupController()
    /// Creates the notes controller on first use (§1.7e); nil if the store/key is unavailable.
    private let notesProvider: () -> NotesController?
    /// The notes controller only if something already created it. Used while the deck rests, so a resting deck never opens the
    /// Keychain (and never raises its password prompt); the key is read when the deck fans out or a note is used.
    private let notesPeek: () -> NotesController?
    private let nowPlayingProvider: () -> NowPlayingService

    private let model = DeckViewModel()
    private(set) var panel: NSPanel?
    private var notesCancellable: AnyCancellable?
    private weak var observedNotes: NotesController?

    private var content: [EdgeBarContent] = []
    private var settings = DeckSettings()
    private var visibleFrame: CGRect = .zero
    private var screenFrame: CGRect = .zero
    private var isHidden = true
    private var state: DeckState = .rest
    private var context = DeckContext()
    private var lastActivity = Date()
    private var lastKeepOpen = false
    private var idleTimer: Timer?
    private var exitWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var revealWork: DispatchWorkItem?
    private var hoverID: String?
    private var hoverWork: DispatchWorkItem?
    private var previewID: String?
    private var dwell = EdgeDwell()
    private var labelIndex: Int?
    private var labelWork: DispatchWorkItem?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var keyMonitor: Any?

    init(slotKey: EdgeSlotSet.SlotKey, snapshotStore: StatusTrioSnapshotStore, notes: @escaping () -> NotesController?,
         notesPeek: @escaping () -> NotesController?,
         nowPlaying: @escaping () -> NowPlayingService) {
        self.slotKey = slotKey
        self.snapshotStore = snapshotStore
        self.notesProvider = notes
        self.notesPeek = notesPeek
        self.nowPlayingProvider = nowPlaying
        model.onRight = slotKey.side == .right
        model.onTab = { [weak self] id, rect in self?.tabTapped(id, localRect: rect) }
        model.onButton = { [weak self] button, rect in self?.buttonTapped(button, localRect: rect) }
        notesPopup.onDismiss = { [weak self] outside in self?.notesSheetClosed(outsideClick: outside) }
        model.onReorder = { [weak self] id, slots in self?.notesProvider()?.move(id: id, by: slots) }
        model.onPillDrag = { [weak self] moving in self?.pillDrag(moving: moving) }
        model.onDragging = { [weak self] dragging in
            self?.context.isDragging = dragging
            if dragging { self?.cancelHover() }
        }
        model.onContext = { [weak self] action, id in self?.contextAction(action, id: id) }
        workspaceTokens.append(NotificationCenter.default.addObserver(
            forName: Notification.Name("com.katikati.edge.orderDidChange"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuildItems() }
        })
    }

    /// Called with (side, ratio) when an ⌥-drag of the pill ends, to persist the new height.
    var onYRatioChanged: ((EdgeSide, Double) -> Void)?
    private var liveRatio: Double?
    private var effectiveRatio: CGFloat { CGFloat(liveRatio ?? settings.yRatio) }

    /// `DOCK_EDGE_FAN=1`: decks start fanned (inspection aid: behaves like keep-open).
    private static let forceFan = DebugSwitch.edgeFan.isEnabled(in: ProcessInfo.processInfo.environment)

    var allSpacesPanels: [NSPanel] { panel.map { [$0] } ?? [] }

    /// The shown deck's on-screen rect as a bridge clearance band, so Wijeti keeps clear of it.
    func clearanceBand() -> ClearanceBand? {
        guard let panel, panel.isVisible,
              let screen = panel.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(panel.frame) })
        else { return nil }
        let rect = DesktopDockClearance.bridge(panel.frame)
        return ClearanceBand(
            displayUUID: WijetiBridgeService.displayUUID(for: screen) ?? "",
            surface: .edgeBar,
            rect: rect,
            edge: WidgetPlacementRules.edge(for: rect, on: DesktopDockClearance.bridge(screen.frame)),
            autoHide: false,
            updatedAt: Date().timeIntervalSince1970
        )
    }
    private var side: EdgeSide { slotKey.side }

    // MARK: Update (orchestrator → controller)

    /// Idempotent: repositions, rebuilds items and shows/hides without disturbing an open fan.
    func update(screen: NSScreen?, visible: Bool, content: [EdgeBarContent], settings: DeckSettings) {
        guard visible, let screen, !content.isEmpty else {
            hide()
            return
        }
        let settingsChanged = self.settings != settings
        let contentChanged = self.content != content
        self.settings = settings
        self.content = content
        visibleFrame = screen.visibleFrame
        screenFrame = screen.frame
        let keepOpen = settings.keepOpen || Self.forceFan
        context.keepOpen = keepOpen
        context.openOnHover = settings.openOnHover

        if contentChanged || settingsChanged || panel == nil { rebuildItems() }
        updateWorkspaceObservation(needed: content.contains(.apps) || settings.prefs.showAppsInBar)
        let panel = self.panel ?? makePanel()
        self.panel = panel

        if keepOpen != lastKeepOpen {
            lastKeepOpen = keepOpen
            apply(.keepOpenChanged)
        }
        applyFrame()
        if isHidden {
            panel.orderFrontRegardless()
            isHidden = false
        }
    }

    func hide() {
        guard !isHidden else { return }
        popup.dismiss()
        notesPopup.dismiss(notify: false)
        stopTimers()
        stopKeyMonitor()
        panel?.orderOut(nil)
        isHidden = true
        state = .rest
        model.state = .rest
        model.showsFan = false
        model.revealed = false
    }

    func tearDown() {
        popup.tearDown()
        notesPopup.tearDown()
        stopTimers()
        stopWorkspaceObservation()
        notesCancellable = nil
        panel?.orderOut(nil)
        panel = nil
        isHidden = true
    }

    // MARK: Items

    private func rebuildItems() {
        model.scale = settings.scale
        model.magnify = settings.magnify
        model.tileStyle = settings.tileStyle
        model.iconSet = settings.prefs.iconSet
        model.barStyle = settings.prefs.barStyle
        model.magnifyPeak = CGFloat(settings.prefs.magnifyAmount.peak)
        model.showRunningDots = settings.prefs.showRunningDots
        model.collapseToButton = settings.prefs.collapseToButton
        popup.style = settings.prefs.flyoutStyle
        popup.barStyle = settings.prefs.barStyle
        notesPopup.barStyle = settings.prefs.barStyle
        model.tabFont = settings.tabFont

        var buttons: [DeckButton] = []
        var hasNotes = false
        var addedApps = false
        if settings.prefs.showAppsInBar && !content.contains(.apps) {
            buttons += Self.resolveEdgeApps(runningOnly: settings.prefs.appsRunningOnly).map(DeckButton.app)
            addedApps = true
        }
        var emittedBluetoothWifi = false
        var emittedRemindersTasks = false
        var emittedSystemBattery = false
        var emittedTimeAlarms = false
        var emittedCaptureScreenshot = false

        for item in content {
            switch item {
            case .apps:
                guard !addedApps else { continue }
                buttons += Self.resolveEdgeApps(runningOnly: settings.prefs.appsRunningOnly).map(DeckButton.app)
                addedApps = true
            case .focus: buttons.append(.focus)
            case .clock: buttons.append(.clock)
            case .batteryWifi: buttons.append(.batteryWifi)
            case .habits: buttons.append(.habits)
            case .hydration: buttons.append(.hydration)
            case .food: buttons.append(.food)
            case .notesPreview: buttons.append(.notesPreview)
            case .counter: buttons.append(.counter)
            case .stickyNote: buttons.append(.stickyNote)
            case .analogClock: buttons.append(.analogClock)
            case .notes: hasNotes = true
            case .newNote: buttons.append(.newNote)
            case .settings: buttons.append(.settings)
            case .status:
                if !emittedBluetoothWifi { buttons.append(.bluetoothWifi); emittedBluetoothWifi = true }
                if !emittedSystemBattery { buttons.append(.systemAndBattery); emittedSystemBattery = true }
                buttons.append(.status(.volume))
            case let .widget(tile):
                switch tile {
                case .bluetooth:
                    if !emittedBluetoothWifi { buttons.append(.bluetoothWifi); emittedBluetoothWifi = true }
                case .systemMonitor:
                    if !emittedSystemBattery { buttons.append(.systemAndBattery); emittedSystemBattery = true }
                default:
                    buttons.append(.widget(tile))
                }
            case let .productivity(pItem):
                switch pItem {
                case .reminders, .tasks:
                    if !emittedRemindersTasks { buttons.append(.remindersAndTasks); emittedRemindersTasks = true }
                case .time, .alarms:
                    if !emittedTimeAlarms { buttons.append(.timeAndAlarms); emittedTimeAlarms = true }
                case .capture, .screenshot:
                    if !emittedCaptureScreenshot { buttons.append(.captureAndScreenshot); emittedCaptureScreenshot = true }
                default:
                    buttons.append(.productivity(pItem))
                }
            }
        }
        let customOrder = EdgeCustomOrder.decode(UserDefaults.standard.string(forKey: EdgeCustomOrder.defaultsKey) ?? "[]")
        buttons = EdgeCustomOrder.sort(
            order: customOrder,
            items: buttons,
            id: { $0.edgeItem?.rawValue },
            isPinnedLast: { $0 == .settings }
        )
        model.buttons = buttons
        model.accentDashes = buttons.map { NotePalette.entry(at: $0.accent) }

        if hasNotes, let notes = model.showsFan ? notesProvider() : (observedNotes ?? notesPeek()) {
            if observedNotes !== notes {
                observedNotes = notes
                model.tabs = notes.notes
                notesCancellable = notes.$notes.receive(on: DispatchQueue.main).sink { [weak self] list in
                    self?.model.tabs = list
                    self?.applyFrame()
                }
            }
        } else if !hasNotes {
            model.tabs = []
            notesCancellable = nil
            observedNotes = nil
        }
    }

    // MARK: Frames

    private func applyFrame() {
        guard let panel else { return }
        let m = model.metrics
        let frame: CGRect
        if model.showsFan {
            let stack = model.layout(panelHeight: visibleFrame.height).stackHeight
            let maxWidth: CGFloat? = model.buttons.contains(where: { $0.isRichCard }) ? max(52, m.tabWidth * 1.75) : nil
            frame = DeckGeometry.fanFrame(m, side: side, visible: visibleFrame, stackHeight: stack,
                                          itemCount: model.pillItemCount, yRatio: effectiveRatio, maxWidth: maxWidth)
        } else {
            frame = DeckGeometry.restFrame(m, side: side, visible: visibleFrame, itemCount: model.pillItemCount,
                                           yRatio: effectiveRatio)
        }
        panel.ignoresMouseEvents = !model.showsFan
        guard panel.frame != frame else { return }
        // The frame and its content must reach the window server together — never animate the panel.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        panel.setFrame(frame, display: true, animate: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    private func restZone() -> CGRect {
        DeckGeometry.restFrame(model.metrics, side: side, visible: visibleFrame, itemCount: model.pillItemCount,
                               yRatio: effectiveRatio).insetBy(dx: -settings.prefs.zoneInset.dx, dy: -settings.prefs.zoneInset.dy)
    }

    // MARK: Pointer (existing orchestrator mouse poll)

    func pollMouse(_ mouse: CGPoint) {
        guard !isHidden, panel != nil else { return }
        switch state {
        case .rest:
            let option = NSEvent.modifierFlags.contains(.option)
            // ⌥ over the pill = grab it (panel takes mouse events); otherwise hovering fans the deck.
            if liveRatio == nil {
                panel?.ignoresMouseEvents = !DeckGeometry.acceptsRestOptionGrab(mouse: mouse, pillFrame: panel?.frame ?? .zero, optionDown: option)
            }
            if liveRatio == nil, !option {
                // 13a/13d: the pointer must rest on the pill for the open delay; one left sitting there after a fold is ignored.
                let pressed = NSEvent.pressedMouseButtons & 1 != 0
                if dwell.update(inside: restZone().contains(mouse), pressed: pressed, now: Date(),
                                delay: settings.prefs.openDelay, clickOnly: settings.prefs.openOnClick) {
                    apply(.pointerEntered)
                }
            }
        case .fan, .expanded:
            dwell.disarm()
            let inside = (panel?.frame.insetBy(dx: -8, dy: -8).contains(mouse) ?? false)
                || popup.isShown || notesPopup.isShown
            if inside {
                lastActivity = Date()
                exitWork?.cancel()
                exitWork = nil
                updatePointer(mouse)
                trackHover(mouse)
                trackLabel(mouse)
            } else if state == .fan, exitWork == nil {
                model.pointerY = nil
                cancelHover()
                cancelLabel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.exitWork = nil
                    let m = NSEvent.mouseLocation
                    if !(self.panel?.frame.insetBy(dx: -8, dy: -8).contains(m) ?? false), !self.popup.isShown {
                        self.apply(.pointerExitConfirmed)
                    }
                }
                exitWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + DeckTiming.exitConfirmDelay, execute: work)
            }
        }
    }

    // MARK: ⌥-drag the pill (vertical only: notes/widgets are bound to their edges)

    private func pillDrag(moving: Bool) {
        guard state == .rest, let panel else { return }
        if moving {
            if liveRatio == nil { NSCursor.closedHand.push() }
            let h = DeckGeometry.pillHeight(model.metrics, itemCount: model.pillItemCount)
            let ratio = DeckGeometry.yRatio(forPointerY: NSEvent.mouseLocation.y, pillHeight: h, visible: visibleFrame)
            liveRatio = Double(ratio)
            applyFrame()
        } else if let ratio = liveRatio {
            NSCursor.pop()
            liveRatio = nil
            onYRatioChanged?(side, ratio)
            settings.yRatio = ratio
            applyFrame()
            panel.ignoresMouseEvents = true
        }
    }

    // MARK: Hover (preview card / hover-to-open), driven by the same mouse poll

    private func tabUnderPointer(_ mouse: CGPoint) -> String? {
        guard let panel, model.showsFan else { return nil }
        return model.tabFrames.first { _, local in
            CGRect(x: panel.frame.minX + local.minX, y: panel.frame.maxY - local.maxY, width: local.width, height: local.height)
                .contains(mouse)
        }?.key
    }

    /// Pointer y in the panel's top-left space, only while it is over the button column's x-range.
    private func updatePointer(_ mouse: CGPoint) {
        guard settings.magnify, let panel, state == .fan, !context.isDragging else { model.pointerY = nil; return }
        let y = panel.frame.maxY - mouse.y
        if model.pointerY.map({ abs($0 - y) > 0.5 }) ?? true { model.pointerY = y }
    }

    private func trackHover(_ mouse: CGPoint) {
        guard state == .fan, !context.isDragging else { cancelHover(); return }
        let over = tabUnderPointer(mouse)
        if over == hoverID { return }
        hoverWork?.cancel(); hoverWork = nil
        hoverID = over
        guard let id = over else {
            // Left the tab: drop a preview unless the pointer moved onto the card itself.
            if previewID != nil, !(popup.isShown && popup.frame.insetBy(dx: -4, dy: -4).contains(mouse)) { dismissPreview() }
            return
        }
        if previewID != nil, previewID != id { dismissPreview() }
        let delay = settings.openOnHover ? DeckTiming.hoverOpenDelay : DeckTiming.previewDelay
        guard settings.openOnHover || settings.tabPreview else { return }
        let work = DispatchWorkItem { [weak self] in self?.hoverRested(id) }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Hover names (13b)

    private func trackLabel(_ mouse: CGPoint) {
        guard settings.prefs.hoverLabels, state == .fan, !context.isDragging else { cancelLabel(); return }
        let idx = model.buttonFrames.first { screenRect($0.value)?.contains(mouse) ?? false }?.key
        if idx == labelIndex { return }
        cancelLabel()
        labelIndex = idx
        guard let idx, !(popup.isShown && !(popup.shownID?.hasPrefix("label.") ?? false)) else { return }
        let work = DispatchWorkItem { [weak self] in self?.showLabel(idx) }
        labelWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func showLabel(_ idx: Int) {
        guard labelIndex == idx, state == .fan, !context.isDragging, model.buttons.indices.contains(idx),
              let local = model.buttonFrames[idx], let anchor = screenRect(local) else { return }
        let bubble = DeckLabelBubble(button: model.buttons[idx])
        let size = NSHostingView(rootView: bubble).fittingSize
        popup.toggle(id: "label.\(idx)", anchor: anchor, side: side, visibleFrame: visibleFrame,
                     size: CGSize(width: max(40, size.width), height: max(24, size.height)), content: AnyView(bubble))
    }

    private func cancelLabel() {
        labelWork?.cancel(); labelWork = nil
        labelIndex = nil
        if popup.shownID?.hasPrefix("label.") == true { popup.dismiss() }
    }

    private func hoverRested(_ id: String) {
        guard hoverID == id, state == .fan, !context.isDragging,
              let panel, let local = model.tabFrames[id], let notes = notesProvider() else { return }
        let anchor = CGRect(x: panel.frame.minX + local.minX, y: panel.frame.maxY - local.maxY, width: local.width, height: local.height)
        if settings.openOnHover {
            apply(.hoverRested(id))
            if state == .expanded(id) {
                popup.dismiss()
                notesPopup.toggle(anchor: anchor, side: side, visibleFrame: visibleFrame, controller: notes, select: id, tabFont: settings.tabFont)
            }
        } else if let note = notes.note(id: id) {
            previewID = id
            popup.toggle(
                id: "preview.\(id)", anchor: anchor, side: side, visibleFrame: visibleFrame, size: DeckPreviewCard.size,
                content: AnyView(DeckPreviewCard(note: note, onRight: side == .right, onOpen: { [weak self] in
                    self?.dismissPreview()
                    self?.tabTapped(id, localRect: local)
                }))
            )
        }
    }

    private func dismissPreview() {
        previewID = nil
        popup.dismiss()
    }

    private func cancelHover() {
        hoverWork?.cancel(); hoverWork = nil
        hoverID = nil
        if previewID != nil { dismissPreview() }
    }

    private func contextAction(_ action: DeckContextAction, id: String) {
        guard let notes = notesProvider() else { return }
        switch action {
        case .togglePin: notes.togglePin(id: id)
        case let .color(i): notes.setColor(id: id, i)
        case .archive:
            notes.setArchived(id: id, true)
            apply(.noteRemoved(id))
        case .delete:
            notes.delete(id: id)
            apply(.noteRemoved(id))
        }
    }

    // MARK: State machine glue

    private func apply(_ event: DeckEvent) {
        let next = DeckStateMachine.reduce(state, event, context)
        if next != state { transition(to: next) }
    }

    private func transition(to new: DeckState) {
        let old = state
        guard old != new, panel != nil else { return }
        state = new
        model.state = new
        lastActivity = Date()
        shrinkWork?.cancel(); shrinkWork = nil
        revealWork?.cancel(); revealWork = nil

        if new.rank >= old.rank {
            if !model.showsFan {
                // Resize first, reveal two display frames later (animating the resize drags the deck across the screen).
                model.showsFan = true
                rebuildItems()   // first moment the note tabs are needed: this is what reads the Keychain key
                applyFrame()
                let work = DispatchWorkItem { [weak self] in
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { self?.model.revealed = true }
                }
                revealWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0 / 60.0, execute: work)
            } else {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { model.revealed = true }
            }
        } else if new == .rest {
            // Let the exit animation play at full size, then shrink the panel to the pill.
            model.revealed = false
            model.showAll = false
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.state == .rest else { return }
                self.model.showsFan = false
                self.applyFrame()
            }
            shrinkWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        }
        if new != .rest, new.expandedID == nil { notesPopup.dismiss(notify: false) }
        if new == .rest {
            popup.dismiss()
            stopKeyMonitor()
        } else {
            startKeyMonitorIfNeeded()
        }
        updateIdleWatch()
    }

    private func updateIdleWatch() {
        let resting = context.restingState
        if state.rank > resting.rank, idleTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.idleTick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            idleTimer = timer
        } else if state.rank <= resting.rank {
            idleTimer?.invalidate()
            idleTimer = nil
        }
    }

    private func idleTick() {
        if popup.isShown || notesPopup.isShown { lastActivity = Date(); return }
        // A pointer parked on the fanned deck counts as activity (the poll only sees movement, so a resting pointer
        // would otherwise let the fan fold from under it).
        if state == .fan, panel?.frame.insetBy(dx: -8, dy: -8).contains(NSEvent.mouseLocation) == true { lastActivity = Date(); return }
        context.openNoteIsPinned = state.expandedID.flatMap { id in model.tabs.first { $0.id == id }?.pinned } ?? false
        apply(.idle(Date().timeIntervalSince(lastActivity)))
    }

    private func stopTimers() {
        idleTimer?.invalidate(); idleTimer = nil
        hoverWork?.cancel(); hoverWork = nil
        exitWork?.cancel(); exitWork = nil
        shrinkWork?.cancel(); shrinkWork = nil
        revealWork?.cancel(); revealWork = nil
        stopKeyMonitor()
    }

    private func startKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.state != .rest, self.panel?.isVisible == true else { return event }
            return self.handleDeckKey(event) ? nil : event
        }
    }

    private func stopKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        model.keyboardSelectionIndex = nil
    }

    private func handleDeckKey(_ event: NSEvent) -> Bool {
        let count = model.buttons.count
        switch event.keyCode {
        case 53: // Esc
            apply(.pointerExitConfirmed)
            return true
        case 126: // Up
            guard count > 0 else { return false }
            let current = model.keyboardSelectionIndex ?? count
            model.keyboardSelectionIndex = (current - 1 + count) % count
            lastActivity = Date()
            return true
        case 125: // Down
            guard count > 0 else { return false }
            let current = model.keyboardSelectionIndex ?? -1
            model.keyboardSelectionIndex = (current + 1) % count
            lastActivity = Date()
            return true
        case 36, 76: // Return
            guard let idx = model.keyboardSelectionIndex, model.buttons.indices.contains(idx),
                  let rect = model.buttonFrames[idx] else { return false }
            buttonTapped(model.buttons[idx], localRect: rect)
            return true
        default:
            return false
        }
    }

    // MARK: Panel

    private func makePanel() -> NSPanel {
        let panel = NonConstrainingPanel(
            contentRect: CGRect(x: 0, y: 0, width: 40, height: 40),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.collectionBehavior = PanelCollectionBehavior.standard
        panel.isFloatingPanel = true
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: DeckRootView(model: model))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        return panel
    }

    // MARK: Taps

    /// SwiftUI reports frames in top-left view space; convert to bottom-left screen space.
    private func screenRect(_ localRect: CGRect) -> CGRect? {
        guard let panel else { return nil }
        return CGRect(x: panel.frame.minX + localRect.minX, y: panel.frame.maxY - localRect.maxY,
                      width: localRect.width, height: localRect.height)
    }

    private func tabTapped(_ id: String, localRect: CGRect) {
        guard let anchor = screenRect(localRect), let notes = notesProvider() else { return }
        popup.dismiss()
        lastActivity = Date()
        let wasOpen = state == .expanded(id)
        apply(.tabClicked(id))
        if wasOpen {
            notesPopup.dismiss(notify: false)
        } else {
            notesPopup.toggle(anchor: anchor, side: side, visibleFrame: visibleFrame, controller: notes, select: id, tabFont: settings.tabFont)
        }
    }

    private func notesSheetClosed(outsideClick: Bool) {
        apply(outsideClick ? .outsideClick : .escape)
    }

    private func buttonTapped(_ button: DeckButton, localRect: CGRect) {
        guard let anchor = screenRect(localRect) else { return }
        lastActivity = Date()
        switch button {
        case let .app(appItem):
            notesPopup.dismiss(notify: false)
            popup.dismiss()
            if let running = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == appItem.bundleID }) {
                running.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: appItem.bundleID) {
                NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            }
        case .newNote where settings.prefs.barStyle == .liquidGlass:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "quickadd", anchor: anchor, side: side, visibleFrame: visibleFrame, size: GlassQuickAddView.size,
                         content: AnyView(GlassQuickAddView(notes: { [weak self] in self?.notesProvider() },
                                                            onDone: { [weak self] in self?.popup.dismiss() })),
                         takesKey: true)
        case .newNote:
            guard let notes = notesProvider() else { return }
            let note = notes.create()
            popup.dismiss()
            apply(.tabClicked(note.id))
            notesPopup.toggle(anchor: anchor, side: side, visibleFrame: visibleFrame, controller: notes, select: note.id, tabFont: settings.tabFont)
        case .settings:
            AppDelegate.shared?.openSettings(selecting: .edgeBars)
        case let .status(kind):
            notesPopup.dismiss(notify: false)
            if kind == .wifi {
                // Phase 16g: the wifi button opens the Control Center side panel (was the small flyout).
                popup.dismiss()
                AppDelegate.shared?.toggleControlCenter()
            } else {
                popup.toggle(
                    id: "status.\(kind)", anchor: anchor, side: side, visibleFrame: visibleFrame,
                    size: kind.popupSize, content: AnyView(StatusPopupView(kind: kind, snapshotStore: snapshotStore))
                )
            }
        case let .productivity(item):
            notesPopup.dismiss(notify: false)
            if item == .screenshot {
                // Select an area; the image goes to the clipboard and nowhere else.
                popup.dismiss()
                let task = Process()
                task.executableURL = URL(fileURLWithPath: ScreenshotCommand.launchPath)
                task.arguments = ScreenshotCommand.arguments
                try? task.run()
                return
            }
            if item == .capture {
                // The selector needs the screen clear: close any flyout, select, then show the result at the button.
                popup.dismiss()
                ProductivityServices.shared.capture.start { [weak self] in
                    guard let self else { return }
                    self.popup.toggle(id: "productivity.capture", anchor: anchor, side: self.side, visibleFrame: self.visibleFrame,
                                      size: ProductivityFlyout.size(.capture), content: AnyView(CaptureResultView()))
                }
                return
            }
            guard let view = ProductivityFlyout.view(item) else { return }
            popup.toggle(id: "productivity.\(item.rawValue)", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: ProductivityFlyout.size(item), content: view, takesKey: ProductivityFlyout.takesKey(item))
        case let .widget(tile):
            notesPopup.dismiss(notify: false)
            switch tile {
            case .aiUsage:
                AppDelegate.shared?.showSideDeck(.aiMissionControl)
            case .weather:
                popup.dismiss()
                WidgetPanelController.weather.toggle()
            case .systemMonitor:
                popup.toggle(id: "widget.systemMonitor", anchor: anchor, side: side, visibleFrame: visibleFrame,
                             size: SystemMonitorFlyoutView.size, content: AnyView(SystemMonitorFlyoutView()))
            case .bluetooth:
                popup.toggle(id: "widget.bluetooth", anchor: anchor, side: side, visibleFrame: visibleFrame,
                             size: BluetoothFlyoutView.size, content: AnyView(BluetoothFlyoutView()))
            case .nowPlaying:
                popup.toggle(id: "widget.nowPlaying", anchor: anchor, side: side, visibleFrame: visibleFrame,
                             size: CGSize(width: 300, height: 120),
                             content: AnyView(NowPlayingFlyoutView(service: nowPlayingProvider())))
            }
        case .focus:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.focus", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: CGSize(width: 320, height: 360), content: AnyView(TasksFlyoutView()), takesKey: true)
        case .clock:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.clock", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: ClockFlyoutView.size, content: AnyView(ClockFlyoutView()))
        case .batteryWifi:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.batteryWifi", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: BluetoothWifiFlyoutView.size, content: AnyView(BluetoothWifiFlyoutView(snapshotStore: snapshotStore)))
        case .habits:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.habits", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: HabitsFlyoutView.size, content: AnyView(HabitsFlyoutView()), takesKey: true)
        case .hydration:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.hydration", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: HydrationFlyoutView.size, content: AnyView(HydrationFlyoutView()))
        case .food:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.food", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: FoodFlyoutView.size, content: AnyView(FoodFlyoutView()))
        case .notesPreview:
            if let notes = notesProvider() {
                let firstID = notes.notes.first?.id ?? notes.create().id
                popup.dismiss()
                apply(.tabClicked(firstID))
                notesPopup.toggle(anchor: anchor, side: side, visibleFrame: visibleFrame, controller: notes, select: firstID, tabFont: settings.tabFont)
            }
        case .counter:
            EdgeCounterStore.shared.increment()
        case .stickyNote:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.stickyNote", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: StickyNoteFlyoutView.size, content: AnyView(StickyNoteFlyoutView()), takesKey: true)
        case .analogClock:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "sydedock.analogClock", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: ClockFlyoutView.size, content: AnyView(ClockFlyoutView()))
        case .bluetoothWifi:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "merged.bluetoothWifi", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: BluetoothWifiFlyoutView.size, content: AnyView(BluetoothWifiFlyoutView(snapshotStore: snapshotStore)))
        case .remindersAndTasks:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "merged.remindersTasks", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: RemindersTasksFlyoutView.size, content: AnyView(RemindersTasksFlyoutView()), takesKey: true)
        case .systemAndBattery:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "merged.systemBattery", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: SystemBatteryFlyoutView.size, content: AnyView(SystemBatteryFlyoutView(snapshotStore: snapshotStore)))
        case .timeAndAlarms:
            notesPopup.dismiss(notify: false)
            popup.toggle(id: "merged.timeAlarms", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: TimeAlarmsFlyoutView.size, content: AnyView(TimeAlarmsFlyoutView()), takesKey: true)
        case .captureAndScreenshot:
            notesPopup.dismiss(notify: false)
            let onCap = { [weak self] in
                guard let self else { return }
                self.popup.dismiss()
                ProductivityServices.shared.capture.start { [weak self] in
                    guard let self else { return }
                    self.popup.toggle(id: "productivity.capture", anchor: anchor, side: self.side, visibleFrame: self.visibleFrame,
                                      size: ProductivityFlyout.size(.capture), content: AnyView(CaptureResultView()))
                }
            }
            let onShot = { [weak self] in
                self?.popup.dismiss()
                let task = Process()
                task.executableURL = URL(fileURLWithPath: ScreenshotCommand.launchPath)
                task.arguments = ScreenshotCommand.arguments
                try? task.run()
            }
            popup.toggle(id: "merged.captureScreenshot", anchor: anchor, side: side, visibleFrame: visibleFrame,
                         size: CaptureScreenshotFlyoutView.size,
                         content: AnyView(CaptureScreenshotFlyoutView(onCapture: onCap, onScreenshot: onShot)))
        }
    }

    // MARK: ExtraDock Apps

    private func updateWorkspaceObservation(needed: Bool) {
        if needed, workspaceTokens.isEmpty {
            let center = NSWorkspace.shared.notificationCenter
            let names: [NSNotification.Name] = [
                NSWorkspace.didLaunchApplicationNotification,
                NSWorkspace.didTerminateApplicationNotification,
                NSWorkspace.didActivateApplicationNotification,
            ]
            workspaceTokens = names.map { name in
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    Task { @MainActor in
                        self?.rebuildItems()
                        self?.applyFrame()
                    }
                }
            }
        } else if !needed, !workspaceTokens.isEmpty {
            stopWorkspaceObservation()
        }
    }

    private func stopWorkspaceObservation() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach { center.removeObserver($0) }
        workspaceTokens = []
    }

    static func resolveEdgeApps(runningOnly: Bool, maxCount: Int = 8) -> [EdgeAppItem] {
        var seen = Set<String>()
        var result: [EdgeAppItem] = []
        let selfID = Bundle.main.bundleIdentifier
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, bid != selfID, seen.insert(bid).inserted else { continue }
            result.append(EdgeAppItem(bundleID: bid, name: app.localizedName ?? bid, isRunning: true, isActive: app.isActive))
        }
        if !runningOnly {
            let kept = UserDefaults.standard.stringArray(forKey: KeptAppStore.defaultsKey)
                ?? UserDefaults.standard.stringArray(forKey: "stripKeptAppOrderV1")
                ?? []
            for bid in kept where seen.insert(bid).inserted {
                result.append(EdgeAppItem(
                    bundleID: bid,
                    name: SettingsLayoutPane.appName(forBundleID: bid),
                    isRunning: false,
                    isActive: false
                ))
            }
        }
        return Array(result.prefix(maxCount))
    }
}
