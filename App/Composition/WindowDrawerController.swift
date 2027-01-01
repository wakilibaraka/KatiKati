import AppKit
import Carbon.HIToolbox
import Combine
import OSLog
import SwiftUI

/// Edge drawer: a left icon rail (Windows, Layouts, Clipboard, plus shortcuts to the existing Search and Apps
/// panels) over a content pane. Windows tab = searchable thumbnail grid. Opened with ⌃⌥W on the display under
/// the cursor; Esc or a click outside closes it.
// shortcut: edge hover polls the pointer at ~7 Hz and only watches the left edge of each display.
@MainActor
final class WindowDrawerController: ObservableObject {
    /// SD-1/SD-2: the rail's tabs are the pure `SideDeckTab` in `Core/Support/EdgeBarPrefs.swift`, so the
    /// notch removal, the badges and the search placeholders are unit-tested without a window.
    typealias Tab = SideDeckTab
    static let edgeHoverKey = "com.katikati.drawer.edgeHover"

    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let appName: String
        let bundleID: String?
        let cgWindowID: CGWindowID?
        let isMinimized: Bool
        let isActive: Bool
    }

    @Published var tab: Tab = .windows
    @Published var query = "" { didSet { selectionChanged() } }
    @Published private(set) var items: [Item] = []
    @Published private(set) var thumbnails: [String: NSImage] = [:]
    private var captureGeneration: UInt64 = 0
    private var captures: Task<Void, Never>?
    /// SD-2: the bell tab's All/Unread pill, plus one keyboard selection per navigable list.
    @Published var notificationsUnreadOnly = false
    @Published private(set) var windowSelection = SideDeckSelection()
    @Published private(set) var notificationSelection = SideDeckSelection()
    @Published private(set) var genericSelection = SideDeckSelection()
    @Published private(set) var panelWidth: CGFloat = SideDeckConfig.standard.width

    private let runtime: AppRuntime
    private let onSearch: () -> Void
    private let onApps: () -> Void
    private var panel: DrawerPanel?
    private var screenLockCancellable: AnyCancellable?
    private var screenPausedForLock = false
    private var clickMonitor: Any?
    private var keyMonitor: Any?
    /// SD-1: the resting handle owns the edge now — its tracking area replaces the old location poll.
    private var handle: SideDeckHandleWindow?
    private var peekWork: DispatchWorkItem?
    private var defaultsObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var workspaceObserver: NSObjectProtocol?
    private var focusDebounceWork: DispatchWorkItem?
    /// Supplies macOS + KatiKati Dock obstacles on a display so SideDeck clears both Docks and auto-hide lanes.
    var dockObstaclesProvider: ((NSScreen) -> [SideDeckConfig.DockObstacle])?

    /// The open deck's on-screen rect as a bridge clearance band. A closed or closing deck
    /// reserves nothing.
    func clearanceBand() -> ClearanceBand? {
        guard let panel, panel.isVisible, !isClosing, let screen = panel.screen ?? NSScreen.main
        else { return nil }
        let rect = DesktopDockClearance.bridge(panel.frame)
        return ClearanceBand(
            displayUUID: WijetiBridgeService.displayUUID(for: screen) ?? "",
            surface: .sideDeck,
            rect: rect,
            edge: WidgetPlacementRules.edge(for: rect, on: DesktopDockClearance.bridge(screen.frame)),
            autoHide: false,
            updatedAt: Date().timeIntervalSince1970
        )
    }
    /// RS-2: dismissal is a motion now, so `close()` no longer tears the panel down on the same run loop. The
    /// view reads `isClosing` to slide back toward its docked edge, and one scheduled `orderOut` finishes the
    /// job; a re-open before it fires cancels it and springs back from the current on-screen state.
    @Published private(set) var isClosing = false
    private var pendingOrderOut: DispatchWorkItem?
    private let motion = SideDeckMotion.standard
    private let log = Logger(subsystem: "com.katikati.app", category: "drawer")

    init(runtime: AppRuntime, onSearch: @escaping () -> Void, onApps: @escaping () -> Void) {
        self.runtime = runtime; self.onSearch = onSearch; self.onApps = onApps
    }

    func start() {
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.applyEdgeHover()
                self?.reclampFrame()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.applyEdgeHover()
                self?.reclampFrame()
            }
        }
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.scheduleFocusDisplayUpdate() }
        }
        screenPausedForLock = WijetiBridgeService.shared.isScreenLocked
        screenLockCancellable = WijetiBridgeService.shared.$isScreenLocked
            .receive(on: RunLoop.main)
            .sink { [weak self] locked in
                Task { @MainActor in self?.screenLockChanged(locked) }
            }
        applyEdgeHover()
        TendederoClotheslineController.shared.onNewScreenshot = { [weak self] in
            // NP-1: the screenshot still hangs itself; only the deck peek needs the owner's opt-in.
            guard TendederoPolicy.showSidebarOnNewItem() else { return }
            self?.peekTendedero()
        }
        // The dock's Screenshots tile and badge read this controller only when the user opts into
        // background monitoring or opens a Tendedero/Screenshots surface.
        if TendederoPolicy.shouldStartMonitoringAtLaunch() {
            TendederoClotheslineController.shared.start()
        }
    }

    func peekTendedero() {
        TendederoClotheslineController.shared.start()
        tab = .tendedero
        if panel == nil { open() }
        schedulePeekClose()
    }

    /// SideDeck stays out of the lock screen view: close an open deck and hide the handle until
    /// the session unlocks, then restore the handle through the normal edge-hover pass.
    private func screenLockChanged(_ locked: Bool) {
        guard locked != screenPausedForLock else { return }
        screenPausedForLock = locked
        if locked {
            if panel != nil { close() }
            handle?.hide()
        } else {
            applyEdgeHover()
        }
    }

    private func schedulePeekClose() {
        peekWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self, let panel = self.panel, self.tab == .tendedero, !self.isPinnedOpen else { return }
                if panel.frame.contains(NSEvent.mouseLocation) {
                    self.schedulePeekClose()
                } else {
                    self.close()
                }
            }
        }
        peekWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    /// SD-1: the 7 Hz `NSEvent.mouseLocation` poll is retired. The resting handle is a window with its own
    /// tracking area, so the deck learns about the pointer from the system instead of asking for it.
    private func applyEdgeHover() {
        if screenPausedForLock {
            handle?.hide()
            return
        }
        let config = SideDeckConfig.migrating(from: .standard)
        guard config.edgeActivation else {
            handle?.hide()
            handle = nil
            return
        }
        // Release 1: Weather Handle only shows while SideDeck is closed.
        if panel != nil && !isClosing {
            handle?.hide()
            return
        }
        if handle == nil {
            handle = SideDeckHandleWindow(onOpen: { [weak self] in
                guard let self, self.panel == nil else { return }
                self.open()
            })
        }
        if let screen = resolvedScreen(for: config) {
            let obstacles = dockObstaclesProvider?(screen) ?? []
            let anchor = Self.handleAnchorFrame(in: screen.visibleFrame, side: config.side, obstacles: obstacles)
            handle?.show(on: screen, side: config.side, mergedWeatherHandle: config.mergedWeatherHandle,
                         anchorFrame: anchor)
        }
    }

    /// Keeps the resting handle flush on the screen bezel, shifting inward only past a visible vertical Dock
    /// on the same edge so edge-throws always hit it.
    private static func handleAnchorFrame(
        in visible: CGRect,
        side: SideDeckConfig.Side,
        obstacles: [SideDeckConfig.DockObstacle]
    ) -> CGRect {
        var safe = visible
        for o in obstacles where !o.autoHide && o.matches(side) {
            if side == .left {
                let minX = max(safe.minX, o.frame.maxX + o.magnificationPad)
                safe = CGRect(x: minX, y: safe.minY, width: max(0, safe.maxX - minX), height: safe.height)
            } else {
                let maxX = min(safe.maxX, o.frame.minX - o.magnificationPad)
                safe = CGRect(x: safe.minX, y: safe.minY, width: max(0, maxX - safe.minX), height: safe.height)
            }
        }
        return safe
    }

    private func scheduleFocusDisplayUpdate() {
        focusDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.applyEdgeHover()
                if self.panel != nil && !self.isClosing {
                    self.reclampFrame()
                }
            }
        }
        focusDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    func reclampFrame() {
        guard let panel, !isClosing else { return }
        let config = SideDeckConfig.migrating(from: .standard)
        guard let screen = resolvedScreen(for: config) else { return }
        let target = config.panelFrame(
            in: screen.visibleFrame,
            screenFrame: screen.frame,
            dockObstacles: dockObstaclesProvider?(screen) ?? []
        )
        if panel.frame != target {
            panel.setFrame(target, display: true)
        }
        panelWidth = target.width
    }

    private func resolvedScreen(for config: SideDeckConfig) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let uuids = screens.map { WijetiBridgeService.displayUUID(for: $0) }
        let cursorUUID = screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            .flatMap { WijetiBridgeService.displayUUID(for: $0) }
        let idx = SideDeckConfig.resolveScreenIndex(
            pinnedUUID: config.pinnedDisplayUUID,
            focusedWindowDisplayUUID: focusedWindowDisplayUUID(screens: screens, uuids: uuids),
            cursorDisplayUUID: cursorUUID,
            screenUUIDs: uuids
        )
        return idx.map { screens[$0] } ?? screens.first
    }

    private func focusedWindowDisplayUUID(screens: [NSScreen], uuids: [String?]) -> String? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier,
              let focusedRect = Self.focusedAXWindowRect(pid: front.processIdentifier) else {
            return nil
        }
        // Convert Quartz top-left rect to AppKit bottom-left using primary screen height.
        let primaryHeight = screens.first?.frame.height ?? 0
        let appKitRect = CGRect(
            x: focusedRect.minX,
            y: primaryHeight - focusedRect.maxY,
            width: focusedRect.width,
            height: focusedRect.height
        )
        let center = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
        if let idx = screens.firstIndex(where: { $0.frame.contains(center) }) {
            return uuids[idx]
        }
        if let idx = screens.firstIndex(where: { $0.frame.intersects(appKitRect) }) {
            return uuids[idx]
        }
        return nil
    }

    private static func focusedAXWindowRect(pid: pid_t) -> CGRect? {
        let appEl = AXUIElementCreateApplication(pid)
        var winRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &winRef) == .success,
              let winRef else { return nil }
        let winEl = winRef as! AXUIElement
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(winEl, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(winEl, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef else { return nil }
        var pt = CGPoint.zero
        var sz = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pt),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &sz),
              sz.width > 1, sz.height > 1 else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    /// RS-2: a deck that is on its way out counts as closed, so the hotkey re-opens it instead of stacking a
    /// second dismissal on top of the one already in flight.
    func toggle() { panel == nil || isClosing ? open() : close() }

    /// Opens to `target`, switches to `target` if already open on another tab, or closes if already on `target`.
    func toggle(_ target: Tab) {
        if panel == nil || isClosing {
            show(target)
        } else if tab == target {
            close()
        } else {
            select(target)
        }
    }

    /// Gesture entry point: reveals the Windows section, opening the drawer when it is closed.
    func showWindows() { show(.windows) }

    func show(_ tab: Tab) {
        if panel == nil || isClosing { open() }
        select(tab)
    }

    func select(_ tab: Tab) {
        if tab == .tendedero { TendederoClotheslineController.shared.start() }
        self.tab = tab
        query = ""
        windowSelection = SideDeckSelection()
        notificationSelection = SideDeckSelection()
    }

    func runSearch() { close(); onSearch() }
    func runApps() { close(); onApps() }

    func activate(_ id: String) { close(); runtime.activate(windowID: id) }

    func canSnap(_ item: Item) -> Bool { item.cgWindowID != nil && !item.isMinimized }

    func snap(_ item: Item, to position: SnapPosition) {
        guard canSnap(item),
              let record = runtime.snapshot.windows[WindowID(rawValue: item.id)],
              let cgID = record.cgWindowID, record.status == .active || record.status == .inactive else { return }
        let candidates = AXWindowReader().inventoryWindows(forPID: record.pid,
                                                           messagingTimeout: TimeInterval(AXMessagingPolicy.defaultTimeoutSeconds))
        guard let window = candidates.windowsOrEmpty.first(where: { $0.cgWindowID == cgID && !$0.isMinimized }) else { return }
        if case .moved = WindowSnapService.apply(position, to: window.element) { close() }
    }

    func closeWindow(_ id: String) {
        runtime.close(windowID: id)
        items.removeAll { $0.id == id }
    }

    var filtered: [Item] {
        items.filter { WindowSwitcherModel.matches(query: query, title: $0.title, appName: $0.appName) }
    }

    /// SD-2: the inbox the bell tab draws — the same visible rows the rail's badge counts.
    var visibleNotifications: [NotificationHistoryEntry] {
        let mirror = NotificationMirrorService.shared
        return mirror.historyStore.visibleEntries(
            query: query,
            unreadOnly: notificationsUnreadOnly,
            sensitiveBundleIDs: mirror.activeSensitiveBundleIDs(),
            placeholder: String(localized: "Notification content hidden")
        )
    }

    var unreadNotificationCount: Int {
        SideDeckBadges.unreadNotificationCount(NotificationMirrorService.shared.historyStore.entries)
    }

    var stagedShelfCount: Int {
        SideDeckBadges.stagedShelfCount(TendederoClotheslineController.shared.store.items)
    }

    var selectedWindow: Item? {
        filtered.indices.contains(windowSelection.index) ? filtered[windowSelection.index] : nil
    }

    var selectedNotification: NotificationHistoryEntry? {
        let rows = visibleNotifications
        return rows.indices.contains(notificationSelection.index) ? rows[notificationSelection.index] : nil
    }

    /// The list under a selection changed (a query, a dismissed row): keep the highlight on a real row.
    private func selectionChanged() {
        windowSelection.clamp(count: filtered.count)
        notificationSelection.clamp(count: visibleNotifications.count)
        genericSelection.clamp(count: actionItemCount(for: tab))
    }

    private func actionItemCount(for tab: Tab) -> Int {
        switch tab {
        case .downloads: return DownloadManagerService.shared.items.count
        case .clipboard: return ProductivityServices.shared.clipboard.history.entries.count
        case .tendedero: return TendederoClotheslineController.shared.store.items.count
        case .quickAccess: return 2
        case .layouts: return 4
        case .dashboard: return 4
        default: return 0
        }
    }

    private var hasAIAccountSheet = false

    func setAIAccountSheetVisible(_ visible: Bool) { hasAIAccountSheet = visible }

    var isPinnedOpen: Bool { UserDefaults.standard.bool(forKey: SideDeckPrefs.pinKey) }

    // MARK: - Keyboard (SD-2)

    func moveSelection(_ delta: Int) {
        switch tab {
        case .windows: windowSelection.move(by: delta, count: filtered.count)
        case .notifications: notificationSelection.move(by: delta, count: visibleNotifications.count)
        case .quickAccess:
            if UserDefaults.standard.string(forKey: "com.katikati.sideDeck.quickAccessMode") != "launcher" {
                AppDelegate.shared?.commandBarPanel.moveEmbeddedSelection(delta)
            } else {
                genericSelection.move(by: delta, count: actionItemCount(for: tab))
            }
        default: genericSelection.move(by: delta, count: actionItemCount(for: tab))
        }
    }

    func activateSelection() {
        switch tab {
        case .windows: if let item = selectedWindow { activate(item.id) }
        case .notifications: if let entry = selectedNotification { openNotification(entry) }
        case .quickAccess:
            if genericSelection.index == 0 { runApps() } else { runSearch() }
        case .clipboard:
            let entries = ProductivityServices.shared.clipboard.history.entries
            if entries.indices.contains(genericSelection.index) {
                ProductivityServices.shared.clipboard.pastePlain(entries[genericSelection.index])
            }
        case .dashboard:
            let targets: [Tab] = [.windows, .notifications, .downloads, .weather]
            if targets.indices.contains(genericSelection.index) { select(targets[genericSelection.index]) }
        default: break
        }
    }

    func dismissSelection() {
        switch tab {
        case .windows: if let id = selectedWindow?.id { closeWindow(id) }
        case .notifications: if let entry = selectedNotification { dismissNotification(entry) }
        default: close()
        }
    }

    /// Opens the notification's app and marks the row read, exactly like a click on its card.
    func openNotification(_ entry: NotificationHistoryEntry) {
        NotificationMirrorService.shared.markRead(id: entry.id)
        guard let bundleIdentifier = entry.appBundleId,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func dismissNotification(_ entry: NotificationHistoryEntry) {
        NotificationMirrorService.shared.dismiss(id: entry.id)
        notificationSelection.clamp(count: visibleNotifications.count)
    }

    /// ⌫ and ⏎ stay out of the way while the search field is being edited; ↑/↓ always move the selection.
    func handleKey(_ event: NSEvent) -> Bool {
        if tab == .aiMissionControl, hasAIAccountSheet || event.keyCode != 53 { return false }
        if tab == .home, event.keyCode != 53 { return false }
        let editing = panel?.firstResponder is NSTextView
        switch event.keyCode {
        case 126: moveSelection(-1); return true
        case 125: moveSelection(1); return true
        case 36, 76: guard !editing else { return false }; activateSelection(); return true
        case 51: guard !editing else { return false }; dismissSelection(); return true
        case 53:
            // SD-1: Escape dismisses the deck through `close()` — the same path the foot chevron and
            // the click-away monitor use. The panel is key while this app owns the keyboard, but this
            // local monitor sees the event before the responder chain, so `cancelOperation` never
            // runs; the key map simply had no Escape case and let it fall through. Like the deck's
            // arrow keys, Escape reaches here only while the app is frontmost.
            close(); return true
        default: return false
        }
    }

    // MARK: - Showing

    private func open() {
        guard !screenPausedForLock else { return }
        // RS-2: an interrupted exit — the panel is still on screen, sliding away. Cancelling the pending
        // order-out and flipping `isClosing` back re-targets the same value-scoped spring from where the deck
        // currently is, so it returns without a jump and without a second entry animation.
        if let pendingOrderOut {
            pendingOrderOut.cancel()
            self.pendingOrderOut = nil
            isClosing = false
            // The dismissal took the input monitors with it; the deck is live again, so they come back.
            if let existing = self.panel {
                existing.makeKey()
                installMonitors(for: existing)
            }
            return
        }
        let snapshot = runtime.snapshot
        items = snapshot.orderedWindowIDs.compactMap { id -> Item? in
            guard let w = snapshot.windows[id] else { return nil }
            switch w.status {
            case .closedPending, .disappeared: return nil
            default: break
            }
            let app = NSRunningApplication(processIdentifier: w.pid)
            return Item(id: id.rawValue, title: w.title, appName: app?.localizedName ?? w.bundleIdentifier ?? "",
                        bundleID: w.bundleIdentifier, cgWindowID: w.cgWindowID,
                        isMinimized: w.status == .minimized, isActive: w.status == .active)
        }
        let config = SideDeckConfig.migrating(from: .standard)
        query = ""; tab = config.defaultTab; thumbnails = [:]
        windowSelection = SideDeckSelection(); notificationSelection = SideDeckSelection()

        let screen = resolvedScreen(for: config) ?? NSScreen.main ?? NSScreen.screens[0]
        // SD-1: the shell's geometry is `SideDeckConfig`'s, not a literal — full height, inset below the menu
        // bar and above the Dock, clearing both macOS and KatiKati Docks on whichever edge the owner chose.
        let frame = config.panelFrame(
            in: screen.visibleFrame,
            screenFrame: screen.frame,
            dockObstacles: dockObstaclesProvider?(screen) ?? []
        )
        panelWidth = frame.width
        handle?.hide()
        let panel = DrawerPanel(frame: frame)
        panel.onEscape = { [weak self] in self?.close() }
        let host = NSHostingView(rootView: WindowDrawerView(controller: self))
        // The Dock-safe frame owns sizing even when a page's ideal width is larger.
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
        installMonitors(for: panel)
        loadThumbnails()
        WijetiBridgeService.shared.publishLive()
    }

    /// RS-2: one place installs the deck's two input monitors, because a deck that is re-opened while it is
    /// sliding out gets them back — the dismissal removed them the moment it started.
    private func installMonitors(for panel: DrawerPanel) {
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self, let current = self.panel, !current.frame.contains(NSEvent.mouseLocation),
                      !self.isPinnedOpen, !self.hasAIAccountSheet else { return }
                self.close()
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            var handled = false
            MainActor.assumeIsolated { handled = self?.handleKey(event) ?? false }
            return handled ? nil : event
        }
        _ = panel
    }

    private func loadThumbnails() {
        captures?.cancel()
        let generation = captureGeneration
        let windows = items.filter { !$0.isMinimized }
        captures = Task { [weak self] in
            await WindowThumbnailCapture.capture(
                windowIDs: windows.compactMap(\.cgWindowID), maxPixelSize: CGSize(width: 420, height: 260)
            ) { cg, image in
                guard let self, self.captureGeneration == generation, self.panel != nil else { return }
                for window in windows where window.cgWindowID == cg {
                    self.thumbnails[window.id] = image
                }
            }
        }
    }

    /// RS-2: one dismiss path for Escape, the foot chevron, the click-away monitor and the Tendedero peek. It
    /// removes the input monitors immediately (nothing should respond to a deck that is leaving) and lets the
    /// view run the exit spring toward the docked edge; the window is ordered out once, after that spring has
    /// settled. Window frames are never animated — only content is.
    func close() {
        guard let panel, !isClosing else { return }
        captureGeneration &+= 1
        captures?.cancel()
        peekWork?.cancel()
        peekWork = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        isClosing = true
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.finishClose(panel) }
        }
        pendingOrderOut = work
        DispatchQueue.main.asyncAfter(deadline: .now() + motion.settleDelay, execute: work)
    }

    private func finishClose(_ panel: DrawerPanel) {
        pendingOrderOut = nil
        // The panel may have been replaced by a re-open; only the panel this call started closing is ours.
        guard self.panel === panel else { return }
        panel.orderOut(nil)
        self.panel = nil
        isClosing = false
        items = []
        thumbnails = [:]
        applyEdgeHover()
        WijetiBridgeService.shared.publishLive()
    }
}

private final class DrawerPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = PanelCollectionBehavior.standard
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

private struct WindowDrawerView: View {
    @ObservedObject var controller: WindowDrawerController
    @ObservedObject private var mirror = NotificationMirrorService.shared
    @ObservedObject private var shelf = TendederoClotheslineController.shared
    @ObservedObject private var monitor = ProductivityServices.shared.systemMonitor
    @ObservedObject private var weather = WeatherService.shared
    @AppStorage(WeatherUnits.temperatureKey) private var tempUnit: TemperatureUnit = .celsius
    @AppStorage(SideDeckPrefs.pinKey) private var pinned = false
    // OW-1: the HUD's two densities and the label scale live in `WidgetHUDDensityMode` / `WidgetTextScale`.
    @AppStorage(WidgetHUDDensityMode.defaultsKey) private var densityRaw = WidgetHUDDensityMode.expanded.rawValue
    @AppStorage(WidgetTextScale.defaultsKey) private var textScaleRaw = WidgetTextScale.regular.rawValue
    @State private var holdsMonitor = false
    /// SD-1: the shell's entry animation (0.98 → 1 with a fade) and the optional identity strip.
    @State private var appeared = false
    /// RS-3/RS-4: one namespace per selection row, so each plate slides between its items instead of blinking.
    @Namespace private var railSelection
    @Namespace private var dockSelection
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    /// RS-1: the deck's motion contract, shared by the shell, the rail and the page dock.
    private let motion = SideDeckMotion.standard
    @AppStorage(SideDeckConfig.defaultsKey + ".identityStrip") private var identityStripEnabled = false
    @AppStorage(SideDeckConfig.sizePresetKey) private var sizePreset: SideDeckConfig.SizePreset = .standard
    /// SD-1: which edge the deck is docked to, so the foot chevron can point away from it.
    @AppStorage(SideDeckConfig.defaultsKey + ".side") private var deckSideRaw = SideDeckConfig.Side.left.rawValue
    private var deckSide: SideDeckConfig.Side { SideDeckConfig.Side(rawValue: deckSideRaw) ?? .left }
    /// SV-1: the deck's appearance. Absence of the key means vivid, which is why the default here is vivid and
    /// not a migration: classic is an opt-out, never a rewrite of what the owner already had.
    @AppStorage(SideDeckConfig.defaultsKey + ".stylePreset") private var stylePresetRaw = SideDeckStylePreset.graphite.rawValue
    private var stylePreset: SideDeckStylePreset { SideDeckStylePreset(rawValue: stylePresetRaw) ?? .graphite }
    private var theme: SideDeckTheme { SideDeckTheme(preset: stylePreset, isDark: colorScheme == .dark) }
    private var pageAccent: SideDeckRGB? { theme.accent(for: controller.tab) }
    /// SV-7: the strip's own preference, and the width rule that keeps it out of a narrow deck.
    @AppStorage(SideDeckConfig.defaultsKey + ".edgeControls") private var edgeControlsEnabled = true
    private var showsEdgeStrip: Bool {
        SideDeckEdgeControls.shows(preset: stylePreset, enabled: edgeControlsEnabled,
                                   panelWidth: controller.panelWidth, identityStrip: identityStripEnabled,
                                   labeledRail: labeledRail)
    }
    @AppStorage("com.katikati.theme.followDockTheme") private var followDockTheme = true
    @AppStorage("com.katikati.theme.material") private var dockThemeToken = DockThemeStyle.auto.token
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool

    /// RS-2: one boolean drives entry and exit, so the same value-scoped spring retargets mid-flight instead of
    /// replaying an entry from the off-screen value.
    /// RS-5: it drives the silhouette too, so `close()` collapses the deck back into its nub before the one-shot
    /// order-out, and a re-open during that collapse grows it out again from wherever it currently is.
    private var presented: Bool { appeared && !controller.isClosing }

    /// RS-5: the shell's silhouette — a nub on the docked edge, at the resting handle's spot, growing into the
    /// panel. Reduce Motion keeps the finished panel and lets only the opacity move.
    private var morphProgress: CGFloat {
        SideDeckMorph.progress(reduceMotion: reduceMotion, presented: presented)
    }

    private var morphShape: SideDeckMorphShape {
        SideDeckMorphShape(progress: morphProgress, edge: deckSide, expandedRadius: EdgeStyleTokens.glassRadius)
    }

    private var density: WidgetHUDDensityMode { WidgetHUDDensityMode.parse(densityRaw) }
    private var textScale: WidgetTextScale { WidgetTextScale.parse(textScaleRaw) }
    private var activeDockTheme: DockThemeStyle { followDockTheme ? (DockThemeStyle(token: dockThemeToken) ?? .auto) : .auto }
    private var themeTokens: DockThemeTokens { .resolved(for: colorScheme, style: activeDockTheme) }

    var body: some View {
        VStack(spacing: 0) {
            headerCapsule
                .padding(.horizontal, 4)
                .padding(.top, 4)
            if showsReadings {
                compactStrip
            }
            HStack(spacing: SideDeckMetrics.railGap) {
                rail
                if identityStripEnabled { identityStrip }
                content
                    .environment(\.sideDeckGraphiteWide, panelColumns > 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                // SV-7: the edge control column, on the side of the deck away from the rail. It is only built
                // while it has room, so the default-width deck never pays for it and no window is created.
                if showsEdgeStrip && stylePreset != .graphite {
                    SideDeckEdgeHUD()
                        .frame(maxHeight: .infinity)
                }
            }
            .padding(SideDeckMetrics.panelPadding)
            pageDock
                .padding(.bottom, 10)
        }
        // A long page (the German Compact Weather deck, 366 pt) must not stretch the panel past the
        // width the Dock-safe frame resolved: the solver, not SwiftUI's content minimum, owns the width.
        .frame(width: controller.panelWidth)
        // RS-5: the content is revealed by the silhouette's growth — dark while the deck is still a capsule,
        // there once it has unfolded — so there is no second fade to keep in step with the shape.
        .modifier(SideDeckMorphReveal(progress: morphProgress))
        // SD-1/RS-5: one radius, one owner for the material, and the same morph path that clips the shell: the
        // surface goes solid under Reduce Transparency and thickens its rim at Increase Contrast, and it can
        // never draw a body the content is not also clipped to.
        .background {
            SideDeckPanelSurface(
                shape: morphShape,
                tint: followDockTheme && activeDockTheme.tintsPlate ? themeTokens.styleTokens.baseTint.color : nil,
                rimTint: followDockTheme && activeDockTheme.tintsPlate ? themeTokens.styleTokens.rim.color.opacity(0.28) : nil
            )
        }
        // SV-4: the page's own wash sits over the glass, so the deck reads as its domain before a card is drawn.
        // Nothing is added in the classic preset, where `pageAccent` is nil.
        .background {
            if let accent = pageAccent {
                morphShape.fill(accent.color.opacity(theme.panelTint))
            }
        }
        .environment(\.dockThemeStyle, activeDockTheme)
        .environment(\.sideDeckStyle, stylePreset)
        .environment(\.sideDeckPageTint, pageAccent)
        // GR-1: graphite is a dark deck by design, so its pages inherit dark ink and dark controls whatever the
        // system appearance is. The other presets keep following the system, as they always have.
        .environment(\.colorScheme, stylePreset == .graphite ? .dark : colorScheme)
        .clipShape(morphShape)
        // RS-2/RS-5: entry and exit are one motion with two directions. The deck grows out of the edge it is
        // docked to — the nub is where the resting handle is — and the 0.98 scale and 8 pt travel are now the
        // settle at the head of that growth rather than the whole of it. Reduce Motion keeps the finished panel
        // and cross-fades it, so the deck still arrives and leaves without travelling through space.
        .scaleEffect(presented ? 1 : motion.scale(reduceMotion: reduceMotion),
                     anchor: deckSide == .left ? .leading : .trailing)
        .offset(x: presented ? 0 : SideDeckConfig(side: deckSide).entryOffset(reduceMotion: reduceMotion))
        .opacity(reduceMotion ? (presented ? 1 : 0) : 1)
        .animation(.spring(response: motion.morphResponse, dampingFraction: motion.morphDamping), value: presented)
        .onAppear {
            searchFocused = true
            syncMonitorHold()
            appeared = true
        }
        .onChange(of: densityRaw) { _ in syncMonitorHold() }
        .onChange(of: sizePreset) {
            controller.reclampFrame()
            syncMonitorHold()
        }
        .onChange(of: controller.tab) { _ in syncMonitorHold() }
        .onDisappear { releaseMonitorHold() }
    }

    private var showsReadings: Bool {
        (sizePreset == .compact || density.isCompact) && controller.tab != .aiMissionControl && controller.tab != .storage
    }

    /// Compact needs readings, and readings cost a 1 s timer: hold it only while the strip is on screen.
    private func syncMonitorHold() {
        let shouldHold = showsReadings
        if shouldHold, !holdsMonitor {
            monitor.acquire()
            holdsMonitor = true
        } else if !shouldHold {
            releaseMonitorHold()
        }
    }

    private func releaseMonitorHold() {
        guard holdsMonitor else { return }
        monitor.release()
        holdsMonitor = false
    }

    /// OW-1: the whole stack as one line — the same live readings the pane shows, at the owner's text step.
    /// A missing reading is left out rather than drawn as a zero.
    private var compactStrip: some View {
        let s = monitor.snapshot
        let size = textScale.scaled(11)
        let unread = SideDeckBadges.unreadNotificationCount(mirror.historyStore.entries)
        let staged = SideDeckBadges.stagedShelfCount(shelf.store.items)
        return ViewThatFits(in: .horizontal) {
            compactRow(size: size, cpu: s.cpu, mem: s.memory.fraction, down: s.down,
                       unread: unread, staged: staged, showNet: true, showSystem: true)
            compactRow(size: size, cpu: s.cpu, mem: s.memory.fraction, down: s.down,
                       unread: unread, staged: staged, showNet: false, showSystem: true)
            compactRow(size: size, cpu: s.cpu, mem: s.memory.fraction, down: s.down,
                       unread: unread, staged: staged, showNet: false, showSystem: false)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func compactRow(size: CGFloat, cpu: Double, mem: Double, down: Double,
                            unread: Int, staged: Int, showNet: Bool, showSystem: Bool) -> some View {
        HStack(spacing: 10) {
            compactPageMenu
            compactWeatherChip(size: size)
            if showSystem {
                reading("cpu", SystemMonitorFormat.percent(cpu), size: size)
                reading("memorychip", SystemMonitorFormat.percent(mem), size: size)
            }
            if showNet {
                reading("arrow.down", SystemMonitorFormat.bytes(down) + "/s", size: size)
            }
            if unread > 0 { reading("bell.fill", "\(unread)", size: size) }
            if staged > 0 { reading("tray.full", "\(staged)", size: size) }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func compactWeatherChip(size: CGFloat) -> some View {
        let state = weather.currentState
        if state.hasData {
            let temp = WeatherUnits.degrees(state.temperatureCelsius, tempUnit)
            let pop = state.detail?.hourly.first?.precipProbability ?? 0
            let context: String = {
                if pop >= 20 { return "\(Int(pop.rounded()))%" }
                if let today = state.detail?.daily.first {
                    return "H:\(WeatherUnits.degrees(today.high, tempUnit)) L:\(WeatherUnits.degrees(today.low, tempUnit))"
                }
                return ""
            }()
            Button { controller.select(.weather) } label: {
                HStack(spacing: 4) {
                    Image(systemName: state.glyphName).font(.system(size: size)).foregroundStyle(.secondary)
                    Text(verbatim: context.isEmpty ? temp : "\(temp) · \(context)")
                        .font(.system(size: size, weight: .medium)).monospacedDigit()
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// RS-4: compact used to drop the rail and everything it reaches, leaving no way to change pages. The
    /// current page is the menu now, built from the same `SideDeckTab` titles the rail and dock already use —
    /// no new strings, no second navigation model.
    private var compactPageMenu: some View {
        Menu {
            ForEach(SideDeckTab.allCases, id: \.self) { tab in
                Button { controller.select(tab) } label: { Text(verbatim: tab.title) }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: controller.tab.symbol).font(.system(size: 10, weight: .semibold))
                Text(verbatim: controller.tab.title)
                    .font(.system(size: textScale.scaled(11), weight: .medium))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(verbatim: controller.tab.title))
    }

    private func reading(_ symbol: String, _ value: String, size: CGFloat) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: max(9, textScale.scaled(10))))
            Text(verbatim: value)
        }
        .font(.system(size: size, weight: .medium, design: .rounded).monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }

    /// SD-2 (render 2): the header capsule — 54 pt tall on a full radius, spanning the panel: avatar and the
    /// owner's name, the translucent search pill with its 24 pt leading glyph, then the density pill and the
    /// bell with its unread dot.
    private var headerCapsule: some View {
        HStack(spacing: 10) {
            // GR-1: the studio panel's header names the page and its date instead of the owner — the deck already
            // knows whose it is, and the page is the one fact a glance at the header needs.
            if stylePreset == .graphite {
                HStack(spacing: 9) {
                    // GR-3: the page's own glyph, in the page's accent, anchors the header.
                    Image(systemName: controller.tab.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle((pageAccent?.color ?? Color.white).opacity(0.95))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: controller.tab.title)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.95))
                            .lineLimit(1)
                            .accessibilityIdentifier("SideDeckGraphitePage-" + controller.tab.rawValue)
                        Text(verbatim: Date().formatted(.dateTime.weekday(.wide).month(.wide).day()))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.white.opacity(SideDeckGraphite.tertiaryInk))
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            } else {
                Circle()
                    .fill(Color.accentColor.opacity(0.18))
                    .frame(width: 34, height: 34)
                    .overlay(Text(verbatim: initials).font(.system(size: 13, weight: .semibold)))
                Text(verbatim: NSFullUserName())
                    .font(.system(size: 15, weight: .semibold))
                    // RS-4: large text reads too far apart at default tracking; small text needs the opposite.
                    .tracking(-0.01)
                    .lineLimit(1)
            }
            if controller.tab == .home {
                Spacer(minLength: 0)
            } else {
                searchPill.layoutPriority(1)
            }
            Button { sizePreset = sizePreset.next } label: {
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Size Preset"))
            .accessibilityValue(sizePreset.title)
            .accessibilityIdentifier("SideDeckSizePreset")
            .help(sizePreset.next.title)
            Button { controller.select(.notifications) } label: {
                Image(systemName: SideDeckTab.notifications.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.primary.opacity(0.08)))
                    .overlay(alignment: .topTrailing) {
                        if controller.unreadNotificationCount > 0 {
                            Circle().fill(Color.accentColor).frame(width: 7, height: 7).offset(x: 2, y: -2)
                        }
                    }
            }
            .buttonStyle(.plain)
            .help(Text("Notifications"))
        }
        .padding(.horizontal, 12)
        .frame(height: 54)
        .background(Capsule(style: .continuous).fill(headerPlate))
    }

    /// SV-4: the header capsule takes the page's accent instead of the neutral 6 % ink, so the top of the deck
    /// changes with the page it is showing. Classic keeps the original fill.
    private var headerPlate: Color {
        // GR-1: the header is a card-weight surface in graphite, not a coloured capsule.
        if stylePreset == .graphite { return SideDeckGraphite.color(SideDeckGraphite.card) }
        guard let accent = pageAccent else { return Color.primary.opacity(0.06) }
        return accent.color.opacity(theme.plateTint * 0.5)
    }

    /// SV-4: the page-dock pill wears the destination it selects, so the dock is a colour legend for the deck.
    /// Classic keeps the ink pill, including its Increase Contrast step.
    private func dockPlate(for tab: SideDeckTab) -> Color {
        if stylePreset == .graphite { return SideDeckGraphite.color(SideDeckGraphite.tile) }
        guard let accent = theme.accent(for: tab) else {
            return Color.primary.opacity(colorSchemeContrast == .increased ? 0.26 : 0.14)
        }
        return accent.color.opacity(theme.plateTint * 0.7)
    }

    /// The avatar's letters: the owner's initials, which need no localized string.
    private var initials: String {
        let letters = NSFullUserName().split(separator: " ").prefix(2).compactMap(\.first)
        return letters.isEmpty ? "K" : String(letters).uppercased()
    }

    /// The translucent search pill: one field for every tab, its placeholder the pure tab helper.
    private var searchPill: some View {
        HStack(spacing: 6) {
            if controller.tab == .translation {
                Text("Translation").font(.system(size: 12, weight: .semibold))
                Spacer()
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 24)
                TextField(controller.tab.searchPlaceholder, text: $controller.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !controller.query.isEmpty {
                    Button { controller.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(Text("Clear"))
                }
            }
            Menu {
                ForEach(WidgetTextScale.allCases, id: \.self) { scale in
                    Button { textScaleRaw = scale.rawValue } label: { textScaleTitle(scale) }
                }
            } label: {
                Image(systemName: "textformat.size").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Text Size"))
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Capsule(style: .continuous).fill(Color.primary.opacity(stylePreset == .graphite ? 0.06 : 0.05)))
        .overlay {
            if stylePreset == .graphite {
                Capsule(style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 0.75)
            }
        }
    }

    /// SD-2 (render 2): the floating page dock — a 44 pt capsule with a white selected pill and a trailing
    /// "+". SD-8 owns page visibility, so the plus is wired to page selection here and nothing more.
    private var pageDock: some View {
        ViewThatFits(in: .horizontal) {
            pageDock(iconOnly: false).fixedSize(horizontal: true, vertical: false)
            pageDock(iconOnly: true)
        }
        .padding(.horizontal, 4)
    }

    private func pageDock(iconOnly: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach([SideDeckTab.windows, .notifications, .downloads, .storage, .weather], id: \.self) { tab in
                let selected = controller.tab == tab
                Button { controller.select(tab) } label: {
                    Group {
                        if iconOnly { Image(systemName: tab.symbol) }
                        else { Text(verbatim: tab.title).lineLimit(1).minimumScaleFactor(0.85) }
                    }
                        .font(.system(size: 11, weight: selected ? .semibold : .regular))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(dockPlate(for: tab))
                                    .matchedGeometryEffect(id: SideDeckSelectionPlate.pageDock, in: dockSelection)
                            }
                        }
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.62))
                }
                .buttonStyle(SideDeckDockButtonStyle())
                .accessibilityLabel(Text(verbatim: tab.title))
                .help(Text(verbatim: tab.title))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Menu {
                ForEach(SideDeckRailLayout.Group.allCases, id: \.self) { group in
                    if group != .reach { Divider() }
                    let tabs = SideDeckRailLayout.tabs(in: group) + (group == .pages ? [.markets] : [])
                    ForEach(tabs, id: \.self) { tab in
                        Button { controller.select(tab) } label: {
                            Label { Text(verbatim: tab.title) } icon: { Image(systemName: tab.symbol) }
                        }
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.primary.opacity(0.10)))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Open"))
            .accessibilityLabel(Text("Open"))
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
        .background(Capsule(style: .continuous)
            .fill(stylePreset == .graphite ? SideDeckGraphite.color(SideDeckGraphite.card) : Color.primary.opacity(0.07)))
        .overlay(Capsule(style: .continuous)
            .strokeBorder(stylePreset == .graphite ? Color.white.opacity(0.07) : Color.primary.opacity(0.10), lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .animation(.spring(response: motion.selectionResponse, dampingFraction: motion.selectionDamping),
                   value: controller.tab)
    }

    /// SD-2: the bento column count, from the plan's breakpoints over the panel's content width. This is the
    /// one place it is computed, so every grid in the deck agrees on it.
    /// RS-1: the shell's own measurements, subtracted in one place, so a rail-width change cannot desync the
    /// grids from the column they are drawn beside.
    private var panelColumns: Int {
        SideDeckConfig.columns(forPanelWidth: controller.panelWidth, identityStrip: identityStripEnabled,
                               labeledRail: labeledRail)
    }

    /// SV-9: the wide deck names its rail. The rule is Core's (`SideDeckRailLayout.showsLabels`), so the column
    /// that is drawn, the chrome the grids subtract and the width Expanded asks for can never disagree.
    private var labeledRail: Bool { SideDeckRailLayout.showsLabels(panelWidth: controller.panelWidth) }

    private var railWidth: CGFloat {
        labeledRail ? SideDeckMetrics.railWidthLabeled : SideDeckMetrics.railWidth
    }

    /// SD-2: one field for every tab. Its placeholder is the pure tab helper, so it always names what
    /// the list under it actually filters.
    private var searchBar: some View {
        HStack(spacing: 6) {
            if controller.tab == .translation {
                Text("Translation").font(.system(size: 12, weight: .semibold))
                Spacer()
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.secondary)
                TextField(controller.tab.searchPlaceholder, text: $controller.query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !controller.query.isEmpty {
                    Button { controller.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(Text("Clear"))
                }
            }
            // OW-1: fold the stack into one line, and pick the label step the strip draws at.
            Button { densityRaw = density.toggled.rawValue } label: {
                Image(systemName: density.toggleSymbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(density.isCompact ? Text("Expand") : Text("Compact"))
            Menu {
                ForEach(WidgetTextScale.allCases, id: \.self) { scale in
                    Button { textScaleRaw = scale.rawValue } label: { textScaleTitle(scale) }
                }
            } label: {
                Image(systemName: "textformat.size").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Text Size"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func textScaleTitle(_ scale: WidgetTextScale) -> Text {
        switch scale {
        case .small: return Text("Small")
        case .regular: return Text("Medium")
        case .large: return Text("Large")
        }
    }

    @ViewBuilder private var content: some View {
        switch controller.tab {
        case .home: SideDeckHomeView(columnCount: panelColumns, isClosing: controller.isClosing)
        case .windows: if stylePreset == .graphite { graphiteWindows } else { windows }
        case .notifications: SideDeckNotificationsView(columnCount: panelColumns, controller: controller)
        case .downloads: SideDeckDownloadsPane(feed: LiveActivityFeed.shared, columnCount: panelColumns)
        case .dictionary: SideDeckDictionaryPane(query: $controller.query)
        case .translation: ScrollView { TranslationToolView().padding(12) }
        case .dashboard:
            // SV-10: one controls surface. Where the strip is drawn, the dashboard row is not.
            SideDeckDashboardView(columnCount: panelColumns, showsEdgeControls: stylePreset == .graphite ? edgeControlsEnabled : !showsEdgeStrip) {
                controller.select($0)
            }
        case .storage: SideDeckStorageView(columnCount: panelColumns)
        case .weather: SideDeckWeatherView(columnCount: panelColumns)
        case .aiMissionControl:
            SideDeckAIMissionControlView(query: controller.query, textScale: textScale,
                                       onAccountSheetChange: controller.setAIAccountSheetVisible)
        case .quickAccess:
            SideDeckQuickAccessView(
                onLauncher: controller.runApps,
                onCommandBar: controller.runSearch,
                onCloseDeck: { [weak controller] in controller?.close() }
            )
        case .layouts:
            if stylePreset == .graphite { graphiteLayouts } else {
            VStack(spacing: 8) {
                WindowsFlyoutView()
                Text("Drag a window onto a layout slot").font(.system(size: 11)).foregroundStyle(.secondary)
                dragRow
                Spacer(minLength: 0)
            }
            }
        case .clipboard: ClipboardFlyoutView(query: controller.query)
        case .emoji: EmojiDrawerPane(query: $controller.query)
        case .tendedero: LeftSidebarClotheslineView(query: controller.query)
        case .scratchpad: ScratchpadPane()
        case .markets: TickerPane()
        }
    }

    /// SD-1 (render 3): the optional identity strip — a 90° caption, a hairline and a Settings capsule at its
    /// foot. Off by default; the caption is the brand, so it is shown verbatim rather than as a new key.
    private var identityStrip: some View {
        VStack(spacing: 10) {
            Text(verbatim: "KATIKATI")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(-90))
                .fixedSize()
                .frame(maxHeight: .infinity)
            Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 24)
            Button {
                // The app has no `showSettingsWindow:` responder action (SwiftUI Settings scenes are opened
                // through `AppDelegate`, like every other surface); sending it did nothing.
                AppDelegate.shared?.openSettings(selecting: .sideDeck)
            } label: {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .help(Text("Settings"))
            .accessibilityLabel(Text("Settings"))
        }
        .padding(.vertical, 8)
        .frame(width: SideDeckMetrics.identityStripWidth)
    }

    /// RS-3/RS-6: the rail is three groups in one structural column, and the *whole* grouped run scrolls when
    /// the column cannot hold it — the foot (Pin, Collapse) stays outside the scroll, so the way out never
    /// scrolls away and no destination is ever cropped. The grouping, the rhythm and the scroll threshold are
    /// `SideDeckRailLayout`'s, so this view cannot drift from the arithmetic the unit tests prove.
    private var rail: some View {
        // The column's own frame is the height authority: `fit` is fed the rail's real height, not a guess at
        // the shell's chrome. A minimum-height deck therefore scrolls, and a tall one does not.
        GeometryReader { proxy in
            railColumn(fit: SideDeckRailLayout.fit(availableHeight: proxy.size.height))
                .frame(width: railWidth, height: proxy.size.height)
        }
        // SD-1 (renders 2–3): the rail is its own capsule — its own width, 26 pt radius and a soft shadow that
        // lifts it off the panel behind it.
        .frame(width: railWidth)
        // RS-3: structural weight. The rail is the column the deck is built around, so it takes the heavier
        // material and a deeper shadow — a light sheet on a light sheet was the one stacking rule the rail broke.
        .background(SideDeckRailSurface(
            shape: RoundedRectangle(cornerRadius: 26, style: .continuous),
            tint: followDockTheme && activeDockTheme.tintsPlate ? themeTokens.styleTokens.baseTint.color : nil))
        .shadow(color: .black.opacity(stylePreset == .graphite ? 0 : 0.20), radius: 16, y: 6)
        // GR-3: a hairline in the gap between rail and page separates the navigation column from the content.
        .overlay(alignment: .trailing) {
            if stylePreset == .graphite {
                Rectangle()
                    .fill(Color.white.opacity(0.05))
                    .frame(width: 1)
                    .padding(.vertical, 10)
                    .offset(x: SideDeckMetrics.railGap / 2)
                    .accessibilityHidden(true)
            }
        }
        // The selection plate's slide: value-scoped, so it is never an unscoped animation and retargets cleanly.
        .animation(.spring(response: motion.selectionResponse, dampingFraction: motion.selectionDamping),
                   value: controller.tab)
    }

    /// RS-6: the column itself. The grouped run gets exactly the height the model leaves it, so it can only
    /// scroll — never overflow — and the Pin/Collapse pair is the pinned foot below it.
    private func railColumn(fit: SideDeckRailLayout.Fit) -> some View {
        VStack(spacing: SideDeckRailLayout.groupSpacing) {
            ScrollView(.vertical, showsIndicators: fit.needsScroll) {
                VStack(spacing: SideDeckRailLayout.groupSpacing) {
                    railGroup(.reach)
                    railHairline
                    railGroup(.pages)
                    railHairline
                    railGroup(.tools)
                }
            }
            // Only bounces when there is something to scroll: no idle motion, no overscroll on a tall screen.
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: fit.viewport)
            // RS-6: Pin used to be a bare `.buttonStyle(.plain)` toggle — one of the rail's two controls with no
            // pointer-down and no hover. It is a rail button now, with its own selection plate so pinning never
            // drags the plate off the destination it belongs to.
            SideDeckRailButton(symbol: pinned ? "pin.fill" : "pin", title: Text("Pin Strip Open"),
                               showsTitle: labeledRail, label: Text("Pin"),
                               selected: pinned, selectionNamespace: railSelection,
                               plateID: SideDeckSelectionPlate.pin) { pinned.toggle() }
            // SD-1 (render 2): the bottom chevron folds the deck away. It goes through the same `close()` the
            // panel's click-away monitor uses — one close path, not a second one — and points away from the
            // docked edge. Pinning holds the deck open, collapsing dismisses it, so the two do not compete.
            SideDeckRailButton(symbol: deckSide == .left ? "chevron.left" : "chevron.right",
                               title: Text("Collapse"), showsTitle: labeledRail, label: Text("Collapse"),
                               selected: false, selectionNamespace: railSelection) { controller.close() }
        }
        .padding(.vertical, SideDeckRailLayout.padding)
        // SV-9: the named rail keeps its plates inside the capsule; the glyph rail is already narrow enough.
        .padding(.horizontal, labeledRail ? 8 : 0)
    }

    /// RS-6: one run of the rail. The pages come from Core's grouping, so the rail cannot gain or lose a
    /// destination without `SideDeckRailLayout` saying so.
    @ViewBuilder private func railGroup(_ group: SideDeckRailLayout.Group) -> some View {
        VStack(spacing: SideDeckRailLayout.itemSpacing) {
            if group == .reach {
                // Reach and navigation: the two commands that leave the deck, and the page that opens a window.
                railItem("magnifyingglass", Text("Search"), selected: false) { controller.runSearch() }
                railItem(SideDeckTab.windows.symbol, Text(verbatim: SideDeckTab.windows.title), tab: .windows)
                railItem("square.grid.2x2", Text("Apps"), selected: false) { controller.runApps() }
            } else {
                ForEach(SideDeckRailLayout.tabs(in: group), id: \.self) { tab in
                    railItem(tab.symbol, Text(verbatim: tab.title), tab: tab, badge: railBadge(tab))
                }
            }
        }
    }

    /// The two live counts the rail has always carried; every other destination is unbadged.
    private func railBadge(_ tab: SideDeckTab) -> Int {
        switch tab {
        case .notifications: return controller.unreadNotificationCount
        case .tendedero: return controller.stagedShelfCount
        default: return 0
        }
    }

    /// RS-3: one rail item, with the shared selection namespace so the plate travels between items.
    private func railItem(_ symbol: String, _ title: Text, tab: SideDeckTab, badge: Int = 0) -> some View {
        SideDeckRailButton(symbol: symbol, title: title, showsTitle: labeledRail,
                           selected: controller.tab == tab, badge: badge,
                           selectionNamespace: railSelection, accent: theme.accent(for: tab)) { controller.select(tab) }
            .accessibilityIdentifier("SideDeckTab-" + tab.rawValue)
    }

    private func railItem(_ symbol: String, _ title: Text, selected: Bool,
                          action: @escaping () -> Void) -> some View {
        SideDeckRailButton(symbol: symbol, title: title, showsTitle: labeledRail, selected: selected,
                           selectionNamespace: railSelection, action: action)
    }

    /// RS-3: one hairline between groups — hierarchy without a second surface.
    private var railHairline: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(width: 22, height: 1)
            .accessibilityHidden(true)
    }

    private var graphiteWindows: some View {
        SideDeckPageSkeleton(wide: panelColumns > 1, hero: {
            if let selected = controller.selectedWindow ?? controller.filtered.first {
                card(selected, selected: true, fillsHero: true)
            } else {
                SideDeckGraphiteHero(tab: .windows, value: Text(verbatim: "0"), detail: Text("No matching windows"))
            }
        }, strip: { windowStrip }, main: { windows }, cards: windowStats)
    }

    private var graphiteLayouts: some View {
        SideDeckPageSkeleton(wide: panelColumns > 1, hero: {
            WindowsFlyoutView().sideDeckGraphiteWorkspace()
        }, strip: { windowStrip }, main: {
            VStack(spacing: 12) {
                Text("Drag a window onto a layout slot").font(.callout).foregroundStyle(.secondary)
                dragRow
            }.sideDeckGraphiteWorkspace()
        }, cards: windowStats)
    }

    private var windowStrip: some View {
        SideDeckPageStrip {
            ForEach(Array(controller.filtered.prefix(3).enumerated()), id: \.element.id) { index, item in
                SideDeckStripCell(label: Text(verbatim: item.appName), value: Text(verbatim: item.title), showsRule: index > 0)
            }
            if controller.filtered.isEmpty {
                SideDeckStripCell(label: Text("Windows"), value: Text("No matching windows"), showsRule: false)
            }
        }
    }

    private var windowStats: [AnyView] {
        [AnyView(SideDeckGraphiteMetric(label: Text("Windows"), value: Text(verbatim: controller.filtered.count.formatted()))),
         AnyView(SideDeckGraphiteMetric(label: Text("Apps"), value: Text(verbatim: Set(controller.filtered.map(\.appName)).count.formatted())))]
    }

    private var windows: some View {
        VStack(spacing: 10) {
            SideDeckPageFlow {
                // GR-3: in the Graphite two-region column the grid takes the width the page gives it, so
                // the window cards keep the same size they have in the rest of the deck.
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                         count: stylePreset == .graphite ? min(panelColumns, 2) : panelColumns),
                          spacing: 10) {
                    ForEach(Array(controller.filtered.enumerated()), id: \.element.id) { index, item in
                        card(item, selected: controller.windowSelection.index == index)
                    }
                }
            }
            if controller.filtered.isEmpty { Text("No matching windows").foregroundStyle(.secondary) }
        }
        .padding(stylePreset == .graphite ? 0 : 12)
    }

    /// Window icons to drag onto a slot in the Layouts picker above.
    private var dragRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(controller.items) { item in
                    Group {
                        if let id = item.bundleID {
                            Image(nsImage: AppIconResolver.icon(for: id)).resizable()
                        } else {
                            Image(systemName: "macwindow").resizable().scaledToFit()
                        }
                    }
                    .frame(width: 32, height: 32)
                    .onDrag { NSItemProvider(object: item.id as NSString) }
                    .help(Text(verbatim: item.title))
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 40)
    }

    private func card(_ item: WindowDrawerController.Item, selected: Bool = false, fillsHero: Bool = false) -> some View {
        let size: SideDeckWidgetSize = panelColumns == 1 ? .medium : .large
        let icon = item.bundleID.map { Image(nsImage: AppIconResolver.icon(for: $0)) }
            ?? Image(systemName: "macwindow")
        return VStack(alignment: .leading, spacing: size.spacing) {
            Button { controller.activate(item.id) } label: {
                RoundedRectangle(cornerRadius: size.radius / 2)
                    .fill(Color.primary.opacity(0.08))
                    .aspectRatio(fillsHero ? nil : 16.0 / 10.0, contentMode: .fit)
                    .frame(height: fillsHero ? (panelColumns > 1 ? 200 : 120) : nil)
                    .overlay {
                        GeometryReader { proxy in
                            if let image = controller.thumbnails[item.id] {
                                Image(nsImage: image).resizable().scaledToFit()
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                            } else {
                                icon.resizable().scaledToFit().frame(width: 36, height: 36)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: size.radius / 2))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: item.title.isEmpty ? item.appName : item.title))
            HStack(spacing: 6) {
                icon.resizable().scaledToFit().frame(width: 16, height: 16).accessibilityHidden(true)
                Text(verbatim: item.appName).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                if item.isMinimized || item.isActive {
                    (item.isMinimized ? Text("Minimized") : Text("Active"))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if !item.title.isEmpty {
                Text(verbatim: item.title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            HStack {
                Button("Focus") { controller.activate(item.id) }.accessibilityIdentifier("SideDeckFocusWindow")
                Spacer(minLength: 0)
                Menu {
                    Button("Left Half") { controller.snap(item, to: .leftHalf) }
                    Button("Right Half") { controller.snap(item, to: .rightHalf) }
                    Button("Maximize") { controller.snap(item, to: .maximize) }
                } label: {
                    Image(systemName: "rectangle.split.2x1").accessibilityLabel(Text("Snap Window"))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .disabled(!controller.canSnap(item))
                Button { controller.closeWindow(item.id) } label: {
                    Image(systemName: "xmark").accessibilityLabel(Text("Close window"))
                }
                .help(Text("Close window"))
            }
            .controlSize(.small)
        }
        .padding(size.padding)
        .sideDeckCard(radius: size.radius)
        .overlay(RoundedRectangle(cornerRadius: size.radius)
            .strokeBorder(selected ? Color.accentColor : size.hairline(in: colorScheme), lineWidth: 1)
            .allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(selected ? "SideDeckSelectedWindow" : "SideDeckWindow")
    }
}

/// Emoji tab: search by name, click to copy.
private struct EmojiDrawerPane: View {
    /// SD-2: the deck's one search field filters emoji by name too.
    @Binding var query: String
    @State private var copied: String?

    @Environment(\.sideDeckStyle) private var deckStyle
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide

    var body: some View {
        if deckStyle == .graphite {
            let matches = EmojiCatalog.matching(query)
            SideDeckPageSkeleton(wide: graphiteWide, hero: {
                SideDeckGraphiteHero(tab: .emoji, value: Text(verbatim: copied ?? matches.first?.char ?? "—"))
            }, strip: {
                SideDeckPageStrip {
                    ForEach(Array(matches.prefix(5).enumerated()), id: \.element.char) { index, entry in
                        SideDeckStripCell(label: Text(verbatim: entry.name), value: Text(verbatim: entry.char), showsRule: index > 0)
                    }
                    if matches.isEmpty {
                        SideDeckStripCell(label: Text("Emoji"), value: Text(verbatim: "0"), showsRule: false)
                    }
                }
            }, main: {
                legacyBody.sideDeckGraphiteWorkspace()
            }, cards: [AnyView(SideDeckGraphiteMetric(label: Text("Emoji"), value: Text(verbatim: matches.count.formatted())))])
        } else {
            legacyBody
        }
    }

    private var legacyBody: some View {
        VStack(spacing: 10) {
            SideDeckPageFlow {
                let columns = deckStyle == .graphite
                    ? [GridItem(.adaptive(minimum: 40), spacing: 4)]
                    : Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(EmojiCatalog.matching(query).prefix(300)), id: \.char) { entry in
                        Text(verbatim: entry.char).font(.system(size: 24))
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(copied == entry.char ? Color.accentColor.opacity(0.3) : Color.clear))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.char, forType: .string)
                                copied = entry.char
                            }
                            .help(Text(verbatim: entry.name))
                    }
                }
            }
            Text(copied == nil ? "Click an emoji to copy it" : "Copied").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(12)
    }
}
