import AppKit
import Security
import AVFoundation
import Combine
import ServiceManagement
import QuartzCore
import SwiftUI
import UserNotifications
import OSLog
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With `@NSApplicationDelegateAdaptor`, `NSApp.delegate` is SwiftUI's wrapper, not this class — so
    /// `NSApp.delegate as? AppDelegate` is nil. Anything that needs to call back into the delegate
    /// (notch gear, Settings › Restore Dock, edge-bar settings chip) goes through this instead.
    static private(set) weak var shared: AppDelegate?

    /// Window titles for the guide windows follow the localized bundle name (`InfoPlist.xcstrings`).
    static var localizedDisplayName: String {
        (Bundle.main.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (Bundle.main.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? "KatiKati"
    }

    /// Must be the **first** stored property: every other store writes defaults inside its own
    /// init, so a snapshot taken one step later can no longer tell a prior install apart.
    private let installLineage = InstallLineage.capture()
    private let inventoryLog = WindowInventoryAnomalyLog()
    /// 在场屏幕表的唯一来源：窗口清单（归属键）与任务条投影（多屏 ④ 按屏过滤）都读它。
    let displayTopologyStore = DisplayTopologyStore(initialSnapshot: DisplayIdentity.topologySnapshot())
    private(set) lazy var runtime = AppRuntime(
        inventoryLog: inventoryLog,
        displayTableProvider: { [displayTopologyStore] in displayTopologyStore.table },
        isAccessibilityTrusted: { [weak self] in self?.cachedAccessibilityTrusted ?? false }
    )
    let drawerStore = DrawerStore()
    let messagingStore = MessagingAppStore()
    let badgeStore = BadgeStore()
    let weatherService = WeatherService.shared

    let keptAppStore = KeptAppStore()
    /// 系统 Dock 的钉住列表也算「记得住顺序的保留应用」（Phase 42）：它们拿到名次才落在启动器组里，
    /// 而不是被 `StripOrdering` 当成本帧新出现的 id 尾插到窗口卡后面。钉住项排在自家保留项之后。
    lazy var stripOrderStore = StripOrderStore(
        keptIDsProvider: { [keptAppStore] in
            Set(keptAppStore.bundleIDs + keptAppStore.dockPinnedBundleIDs)
        },
        stableKeptOrderProvider: { [keptAppStore, messagingStore] in
            (keptAppStore.bundleIDs + keptAppStore.dockPinnedBundleIDs)
                .filter { !messagingStore.contains($0) }
        },
        inventoryLog: inventoryLog
    )
    let drawerOrderStore = DrawerOrderStore()
    let settingsStore = AppSettingsStore()
    let pinnedFolderStore = PinnedFolderStore()
    let shelfStore = ShelfStore()
    let runningApplicationStore = RunningApplicationStore()
    private(set) lazy var appMembershipController = AppMembershipController(
        keptAppStore: keptAppStore,
        drawerStore: drawerStore,
        messagingStore: messagingStore
    )
    /// lazy：sortOrderProvider 要引用 pinnedFolderStore（封面跟随该文件夹当前排序的第一个文件）。
    private(set) lazy var folderCoverStore = PinnedFolderCoverStore(
        sortOrderProvider: { [pinnedFolderStore] path in pinnedFolderStore.sortOrder(for: path) },
        isUnreadUntilOpened: { [pinnedFolderStore] path in pinnedFolderStore.isUnreadUntilOpened(path) },
        lastOpenedAtProvider: { [pinnedFolderStore] path in pinnedFolderStore.lastOpenedAt(for: path) }
    )
    private var panelCoordinator: TaskbarScreenOrchestrator?
    /// The notes controller the edge deck and the desktop widgets share (nil when the notes folder is unusable).
    @MainActor var notesController: NotesController? { panelCoordinator?.liveNotesController }
    private var windowLiftAvoidanceController: WindowLiftAvoidanceController?
    private lazy var launchAtLoginService = LaunchAtLoginService()
    private lazy var nativeDockPreferencesService = NativeDockPreferencesService()
    private let updateService = SparkleUpdateService()
    private lazy var settingsCoordinator = SettingsCoordinator(
        store: settingsStore,
        launchAtLoginService: launchAtLoginService,
        nativeDockPreferencesService: nativeDockPreferencesService,
        updateService: updateService,
        // 改键的真实注册入口。临时副本没有 monitor（也进不了设置窗口），兜底报失败。
        hotKeyRegistrar: { [weak self] shortcut in
            self?.edgeToggleHotKey?.update(shortcut: shortcut) ?? .monitorUnavailable
        }
    )
    private lazy var settingsWindowController = SettingsWindowController(
        store: settingsStore,
        coordinator: settingsCoordinator,
        // 直通 showWelcomeWindow()，不走 presentWelcomeGuideIfNeeded()——那条对
        // hasSeenWelcome 已置位的存量用户永远静默跳过，而存量用户正是这个入口的全部受众。
        // 入口 2026-09-01 从状态栏菜单搬进设置卡「通用」页（owner 拍板）；直通这一点不变。
        onShowWelcomeGuide: { [weak self] in self?.showWelcomeWindow() },
        // Slice B: the Dock Items page's Import row writes through the same store the strip draws.
        onImportDockPins: { [keptAppStore] in keptAppStore.importDockPins() },
        dockProfileActions: DockProfileActions(
            summaries: { [weak self] in self?.barProfileService.summaries() ?? [] },
            save: { [weak self] name in self?.barProfileService.saveCurrent(named: name) },
            apply: { [weak self] id in _ = self?.barProfileService.apply(id: id) },
            delete: { [weak self] id in self?.barProfileService.delete(id: id) }
        ),
        dockFrame: { [weak self] screen in
            guard let uuid = DisplayIdentity.uuidString(for: screen) else { return nil }
            return self?.panelCoordinator?.boundingFrame(forDisplayUUID: uuid)
        }
    )
    /// 常驻切换全局快捷键。回调只切设置（经 settingsStore），不经过 panelCoordinator——
    /// 后者在权限引导完成前是 nil，settingsStore 从 AppDelegate 构造起即存在。
    private var edgeToggleHotKey: GlobalHotKeyMonitor?
    private lazy var menuBarStatusCoordinator = MenuBarStatusCoordinator()
    private lazy var menuBarHubPanel: MenuBarHubPanelController = {
        let hub = MenuBarHubPanelController()
        hub.themeStyle = { [weak self] in self?.settingsStore.themeMaterial ?? .auto }
        hub.themeTuning = { [weak self] in self?.settingsStore.themeTuning ?? .identity }
        hub.onOpenSettings = { [weak self] in self?.openSettings(selecting: .menuBar) }
        // The hosted Control Centre reads the same stored toggles and tiles as the edge deck, so the
        // two homes are one panel rather than two that drift apart.
        hub.toggleOrder = { [weak self] in self?.settingsStore.controlCenterToggles ?? QuickToggleID.defaultOrder }
        hub.widgets = { [weak self] in
            (self?.settingsStore.controlCenterWidgets ?? TileKind.controlCenterDefault)
                .filter(TileKind.controlCenterDefault.contains)
        }
        // Its footer buttons drive the same destinations the deck's do; the hub closes first so the
        // menu panel never sits on top of the thing it just opened.
        hub.onLauncher = { [weak self] in self?.menuBarHubPanel.hide(); self?.launcherPanel.toggle() }
        hub.onCapture = { [weak self] in self?.menuBarHubPanel.hide(); ScreenshotCommand.run() }
        hub.onDrawer = { [weak self] in self?.menuBarHubPanel.hide(); self?.panelCoordinator?.toggleDrawer() }
        hub.onQuit = { NSApp.terminate(nil) }
        hub.onWillShow = { [weak self] in
            self?.controlCenterPanel.hide()
            self?.launcherPanel.dismiss()
            WidgetPanelController.weather.close()
            WidgetPanelController.calendar.close()
            self?.panelCoordinator?.closeAllDrawersAndPopups()
        }
        return hub
    }()
    private lazy var menuBarSystem: MenuBarSystemItem = {
        let item = MenuBarSystemItem()
        item.onOpenHub = { [weak self] button in self?.menuBarHubPanel.toggle(relativeTo: button) }
        item.onOpenContextMenu = { [weak self] button in
            self?.statusMenuController.presentMenuBarContextMenu(from: button)
        }
        return item
    }()
    /// DiskView's menu-bar item: drives with their capacity bars (off until the Settings › Advanced
    /// Menu Bar row turns it on).
    private lazy var driveMenuBar = DriveMenuBarItem()
    private lazy var windowSwitcher = WindowSwitcherController(runtime: runtime, settings: settingsStore)
    private let peek = PeekController()
    private lazy var windowStrip = WindowStripController(runtime: runtime)
    private lazy var windowBorder = WindowBorderController()
    func showSideDeck(_ tab: SideDeckTab) { windowDrawer.show(tab) }
    func openNotchPage(_ page: NotchPage) { notchPanel.openPage(page, pinForProbe: false) }
    func toggleNotchTools() { notchPanel.toggleTools() }
    func stepNotchPage(forward: Bool) { notchPanel.stepPage(forward: forward) }

    private lazy var windowDrawer = WindowDrawerController(
        runtime: runtime,
        onSearch: { [weak self] in self?.commandBarPanel.toggle() },
        onApps: { [weak self] in self?.launcherPanel.toggle() })
    private(set) lazy var layoutRestore = WindowLayoutRestoreController(runtime: runtime, displayTable: { [displayTopologyStore] in displayTopologyStore.table })
    /// Space transitions (ported from Spacewalk). Reads its effect and duration from the defaults on
    /// every switch, so Settings › Appearance needs no plumbing through the store.
    private let spaceTransition = SpaceTransitionController()
    private let shortcutService = ShortcutService()
    private let hyperkeyService = HyperkeyService()
    private var hyperkeySubscription: AnyCancellable?
    /// Created only while Settings → Shortcuts → Pinch is on.
    private var pinchMonitor: MultitouchPinchMonitor?
    private var pinchSubscription: AnyCancellable?
    /// 57c: shows/hides the floating launcher orb with its setting.
    private var launcherOrbSubscription: AnyCancellable?
    private let shortcutToast = ShortcutToastPresenter()
    /// Phase 8b-4B: the Live Island's app-wide event feed. A **single** instance on purpose — each
    /// island has its own rendering feed, so per-island detection would fire the same toast N times
    /// on a multi-display setup (see `LiveEventCenter`'s header).
    private let liveEventCenter = LiveEventCenter.shared
    /// Phase 8b-7: the notch skin of the Live Island. Built lazily — only while the setting is on.
    private let notchPanel = NotchPanelCoordinator()
    /// Phase 8e menu utilities. The cleaner polls only while its setting is on.
    private var linkCleanerSubscription: AnyCancellable?
    private lazy var colorPicker = ColorPickerService(toast: shortcutToast)
    private var notchSubscription: AnyCancellable?
    private var notchSkinSubscription: AnyCancellable?
    private var islandTouchSubscription: AnyCancellable?
    private var islandNonNotchSubscription: AnyCancellable?
    private var islandKeylineSubscription: AnyCancellable?
    private lazy var dragShakeWatcher = DragShakeWatcher(shelf: shelfStore)
    private var shelfShakeSubscription: AnyCancellable?
    private var shortcutSubscription: AnyCancellable?
    private var shortcutAvailabilitySubscription: AnyCancellable?
    private let screenTimeAlerts = ScreenTimeAlertPresenter()
    /// Widget placement: the dock geometry the bridge and the desktop canvas share.
    private var placementWired = false
    private var placementSubscription: AnyCancellable?
    private var placementScreenObserver: NSObjectProtocol?
    private var lastPlacementSignature = ""
    /// Phase 16g: the Control Center side panel (wifi deck button + the Quick Settings shortcut).
    private lazy var controlCenterPanel: ControlCenterPanelController = {
        let panel = ControlCenterPanelController()
        panel.widgets = { [weak self] in
            (self?.settingsStore.controlCenterWidgets ?? TileKind.controlCenterDefault)
                .filter(TileKind.controlCenterDefault.contains)
        }
        panel.toggleOrder = { [weak self] in self?.settingsStore.controlCenterToggles ?? QuickToggleID.defaultOrder }
        panel.panelSize = { [weak self] in self?.settingsStore.controlCenterSize ?? .default }
        panel.panelAnchor = { [weak self] in self?.settingsStore.controlCenterAnchor ?? .default }
        panel.panelStyle = { [weak self] in self?.settingsStore.controlCenterStyle ?? .default }
        panel.panelAnimation = { [weak self] in self?.settingsStore.controlCenterAnimation ?? .default }
        // The panel wears the dock's theme, not a look of its own (2026-10-22).
        panel.themeStyle = { [weak self] in self?.settingsStore.themeMaterial ?? .auto }
        panel.themeTuning = { [weak self] in self?.settingsStore.themeTuning ?? .identity }
        panel.bottomReserve = { [weak self] in
            guard let store = self?.settingsStore, store.stripPlacementMap.global == .bottom else { return 0 }
            return Double(store.dockPanelHeight.points + store.bottomGap + 8)
        }
        panel.onSettings = { [weak self] in self?.openSettings(nil) }
        panel.onLauncher = { [weak self] in self?.launcherPanel.toggle() }
        panel.onCapture = { ScreenshotCommand.run() }
        panel.onDrawer = { [weak self] in self?.panelCoordinator?.toggleDrawer() }
        panel.onQuit = { NSApp.terminate(nil) }
        // The Control Centre panel is a window of its own: showing or hiding it reorders the window
        // list, and the drawer capsule shares the dock's plate — put it back on top every time.
        panel.onSurfaceChanged = { [weak self] in self?.panelCoordinator?.reassertUtilitySurfaces() }
        panel.onWillShow = { [weak self] in
            self?.menuBarHubPanel.hide()
            self?.launcherPanel.dismiss()
            WidgetPanelController.weather.close()
            WidgetPanelController.calendar.close()
            self?.panelCoordinator?.closeAllDrawersAndPopups()
        }
        return panel
    }()
    /// Shown from the edge deck's wifi button (`AppDelegate.shared?.toggleControlCenter()`).
    func toggleControlCenter() { controlCenterPanel.toggle() }

    func openSettingsPreview(_ tab: SettingsTab) {
        guard !InputSuspension.shared.isSuspended else { return }
        switch tab {
        case .launcher: launcherPanel.show()
        case .commandBar: presentCommandBar(query: "")
        case .sideDeck: showSideDeck(SideDeckConfig.migrating(from: .standard).defaultTab)
        case .controlCenter:
            let mode = ControlCenterSurfaceMode.parse(UserDefaults.standard.string(forKey: ControlCenterSurfaceMode.storageKey))
            if !ControlCenterHosting.resolve(mode).standaloneShowsBackgroundActivity { controlCenterPanel.show() }
        default: break
        }
    }

    /// The menu-bar item hosts the Creative Hub or Control Centre, never both. Switching the
    /// Control Centre home closes whichever menu-bar surface and standalone panel are open, so the
    /// next click opens the chosen home and the old one cannot linger beside it. Posted by the
    /// Settings pane, which cannot reference this class (the test target compiles it).
    func controlCenterSurfaceDidChange() {
        menuBarHubPanel.hide()
        controlCenterPanel.hide()
    }
    /// Shown from the radial dial / command bar (`AppDelegate.shared?.toggleShelf()`).
    func toggleShelf() { panelCoordinator?.toggleShelf() }
    /// Toggled from double-tap ⌘, shortcut, or search button.
    func toggleCommandBar() { if !InputSuspension.shared.isSuspended { commandBarPanel.toggle() } }

    /// Desktop Search pill → Command Bar with the pill's query already filled in.
    func presentCommandBar(query: String) {
        if commandBarPanel.isShown { commandBarPanel.dismiss() }
        commandBarPanel.show(prefill: query)
    }
    private func applyPinch(_ on: Bool) {
        guard on, !InputSuspension.shared.isSuspended else { pinchMonitor?.stop(); pinchMonitor = nil; return }
        guard pinchMonitor == nil else { return }
        let monitor = MultitouchPinchMonitor()
        monitor.onPinch = { [weak self] in self?.launcherPanel.toggle() }
        if monitor.start() { pinchMonitor = monitor }
    }

    private(set) lazy var launcherPanel: LauncherPanelController = {
        let panel = LauncherPanelController()
        panel.onWillShow = { [weak self] in
            self?.controlCenterPanel.hide()
            WidgetPanelController.weather.close()
            WidgetPanelController.calendar.close()
            self?.panelCoordinator?.closeAllDrawersAndPopups()
        }
        panel.searchPosition = { [weak self] in self?.settingsStore.launcherSearchPosition ?? .top }
        panel.scrollDirection = { [weak self] in self?.settingsStore.launcherScrollDirection ?? .vertical }
        panel.pinnedRow = { [weak self] in self?.settingsStore.launcherPinnedRow ?? true }
        panel.look = { [weak self] in (self?.settingsStore.launcherTheme ?? .system, self?.settingsStore.launcherTint ?? .none) }
        panel.presentation = { [weak self] in self?.settingsStore.launcherPresentation ?? .default }
        panel.keptApps = { [weak self] in self?.keptAppStore.bundleIDs ?? [] }
        panel.anchorRect = { [weak self] in self?.liveUtilityAnchorRect("launcher") }
        panel.isKeptInDock = { [weak self] id in self?.keptAppStore.contains(id) ?? false }
        panel.toggleKeepInDock = { [weak self] id in
            guard let store = self?.keptAppStore else { return }
            if store.contains(id) { store.remove(id) } else { store.add(id) }
        }
        panel.openSettings = { [weak self] in self?.openSettings(selecting: .launcher) }
        panel.stashedApps = { [weak self] in
            let popIDs = PopStore.shared.items.filter { $0.kind == .app }.map(\.reference)
            return popIDs + (self?.drawerStore.bundleIDs ?? [])
        }
        panel.bottomBarReserve = { [weak self] in
            guard let store = self?.settingsStore, store.stripPlacementMap.global == .bottom else { return 0 }
            return Double(store.dockPanelHeight.points + store.bottomGap + 8)
        }
        panel.sideBarReserve = { [weak self] in
            guard let store = self?.settingsStore else { return (0, 0) }
            let reserve = Double(store.dockPanelHeight.points + store.bottomGap + 8)
            switch store.stripPlacementMap.global {
            case .bottom: return (0, 0)
            case .left: return (reserve, 0)
            case .right: return (0, reserve)
            }
        }
        return panel
    }()
    /// 57c: the floating orb that opens the same launcher. Built once; shown only while the setting is on.
    private lazy var launcherOrb: LauncherOrbController = {
        let orb = LauncherOrbController()
        orb.onTap = { [weak self] in self?.launcherPanel.toggle() }
        orb.iconStyle = { [weak self] in self?.settingsStore.launcherIcon ?? .liquidBento }
        return orb
    }()
    /// Phase 27: the ⌘Space command bar, kept separate from the full-screen launcher.
    private(set) lazy var commandBarPanel: CommandBarPanelController = {
        let panel = CommandBarPanelController()
        panel.barProfiles = barProfileService
        panel.onDefine = { [weak self] word in self?.dictionaryPanel.show(word: word) }
        return panel
    }()
    /// Port plan #4b: bar profiles. Lazy and inert until a profile is listed, saved or applied.
    private(set) lazy var barProfileService = BarProfileService(kept: keptAppStore, folders: pinnedFolderStore, settings: settingsStore)
    /// Phase 31: the colourful interactive radial dial / pie menu.
    private(set) lazy var radialDialPanel = RadialDialPanelController.shared
    /// Phase 23: the define/translate card for the current selection.
    private lazy var translatePanel = TranslatePanelController()
    private lazy var translationTool = TranslationToolPanelController()

    @objc func translateSelection(_ pasteboard: NSPasteboard, userData: String?,
                                  error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        guard let text = pasteboard.string(forType: .string),
              TranslationInput(text: text).isValid else {
            error.pointee = String(localized: "Unavailable") as NSString
            return
        }
        translationTool.show(text: text)
    }

    /// TR-4: on-demand OCR from the Screenshot OCR Translate shortcut. Esc stays silent;
    /// empty text and missing Screen Recording permission use the below-notch resting toast.
    private func runScreenshotOCRTranslate() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await ScreenOCRService.shared.capture()
            switch outcome {
            case .text(let text): self.translationTool.show(text: text)
            case .cancelled: break
            case .noText, .permissionDenied: ScreenOCRToast.show(outcome)
            }
        }
    }
    private lazy var dictionaryPanel = DictionaryPanelController()
    var terminalHasForegroundJob: Bool { terminalPanel.hasForegroundJob }
    private lazy var terminalPanel = TerminalPanelController()

    private func liveUtilityAnchorRect(_ id: String) -> CGRect? {
        panelCoordinator?.utilityAnchorScreenRect(id: id)
    }
    private var terminationTask: Task<Void, Never>?
    private var terminationSignalSources: [DispatchSourceSignal] = []
    private var debugWindow: NSWindow?
    /// 只在 `DOCK_HOVER_TRACE=1` 时存在，见 `startMainLoopStallProbeIfTracing`。
    private var mainLoopStallProbe: Timer?
    private var permissionWindow: NSWindow?
    private var permissionHostingView: NSHostingView<PermissionOnboardingWindowContent>?
    private var welcomeWindow: NSWindow?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var messagingAutoRegisterSubscription: AnyCancellable?
    private var badgeContextSubscription: AnyCancellable?
    /// Keeps the drawer pop's app items equal to the stashed apps (`PopStore.syncApps`).
    private var popAppsSubscription: AnyCancellable?
    private var windowLiftSettingSubscription: AnyCancellable?
    /// Recently Closed menu data is prepared off the menu-open path: resolving app URLs and asking
    /// LaunchServices for icons there validates code signatures and logs main-thread faults.
    private struct RecentlyClosedMenuSource {
        let id: String
        let url: URL
        let title: String
    }
    private var recentlyClosedSubscription: AnyCancellable?
    private var recentlyClosedCacheTask: Task<Void, Never>?
    private var recentlyClosedMenuSources: [RecentlyClosedMenuSource] = []
    private var recentlyClosedMenuEntries: [StatusMenuController.RecentlyClosedEntry] = []
    private var recentlyClosedIcons: [String: NSImage] = [:]
    private var recentlyClosedIconLoads: Set<String> = []
    private static let recentlyClosedPlaceholderIcon: NSImage = {
        let icon = NSImage(named: NSImage.applicationIconName) ?? NSImage(size: NSSize(width: 16, height: 16))
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }()
    private var trashSettingSubscription: AnyCancellable?
    /// 全局反转鼠标滚轮。active tap 需要辅助功能授权，所以挂在任务条运行期
    ///（startTaskbarRuntime 建、suspend/终止拆），与全屏 tap 同一生命周期语义。
    private var scrollReverserMonitor: ScrollReverserMonitor?
    private var scrollReverserSettingSubscription: AnyCancellable?
    private var desktopCanvasCoordinator: DesktopCanvasCoordinator?
    private var desktopDefaultsObserver: NSObjectProtocol?
    /// Lives for the whole process: the guide windows need the appearance too, so it is never
    /// cancelled with the taskbar's subscriptions.
    private var appearanceSubscription: AnyCancellable?
    private let permissionService = PermissionService()
    private var installLocation: AppInstallLocation = .other
    private var permissionCoordinator: PermissionRecoveryCoordinator?
    private var permissionWatchdogTimer: Timer?
    private var permissionWatchdogGate = PermissionWatchdogGate()
    private let permissionProbeQueue = DispatchQueue(label: "com.katikati.app.permission-probe", qos: .utility)
    private var cachedAccessibilityTrusted = false
    private var hasStartedApp = false
    /// Launched without the Accessibility grant: the bar, launcher and Control Center still run, the status menu asks for the
    /// permission, and the app relaunches itself once the grant lands (window management needs a fresh process).
    private var isLimitedMode = false
    private var limitedModeTimer: Timer?
    /// Applies the user's bindings, leaving out the actions whose feature is off so their chords
    /// reach the frontmost app instead of being swallowed by KatiKati.
    private func applyShortcuts(_ bindings: [ShortcutAction: ShortcutTrigger]) {
        let engine = TilingEngine.shared
        shortcutService.apply(
            bindings,
            unavailable: ShortcutAvailability.unavailable(
                workspacesEnabled: engine.workspacesEnabled,
                tilingEnabled: engine.isEnabled
            )
        )
        ShortcutCheatSheetService.shared.setKatiKatiBindings(bindings)
    }

    private var skipsPermissionGate: Bool { isLimitedMode || DebugSwitch.devSkipPermissions.isEnabled() }
    private let permissionLogger = Logger(subsystem: "com.katikati.app", category: "permissions")
    private lazy var statusMenuController = StatusMenuController(
        store: settingsStore,
        settingsCoordinator: settingsCoordinator,
        isAccessibilityTrusted: { [weak self] in self?.cachedAccessibilityTrusted ?? false },
        onShowDebugConsole: { [weak self] in self?.showDebugConsole() },
        onExportDebugSnapshot: { [weak self] in self?.exportDebugSnapshot() },
        onShowSettings: { [weak self] in self?.openSettings(nil) },
        onPickColor: { [weak self] in self?.colorPicker.pick() },
        recentlyClosed: { [weak self] in self?.recentlyClosedMenuEntries ?? [] },
        onShowLayoutSettings: { [weak self] in self?.openSettings(selecting: .appearance) },
        onToggleEditMode: { WidgetEditMode.shared.toggle() },
        isEditModeActive: { WidgetEditMode.shared.isEditing },
        onMenuVisibilityChanged: { [weak self] isOpen in
            self?.panelCoordinator?.setTaskbarMenuOpen(isOpen)
        },
        onRequestAccessibility: { [weak self] in self?.requestAccessibilityFromMenu() },
        onQuit: { NSApp.terminate(nil) },
        connectedScreens: { DisplayIdentity.connectedScreenOptions() },
        desktopBoxes: StatusMenuController.DesktopBoxesMenuHooks(
            isEnabled: { DesktopCanvasConfig.isFeatureEnabled() },
            hasBoxes: { [weak self] in !(self?.desktopCanvasCoordinator?.store.items.isEmpty ?? true) },
            isHiddenAll: { [weak self] in self?.desktopCanvasCoordinator?.isHiddenAll ?? false },
            setEnabled: { [weak self] on in self?.setDesktopCanvasEnabled(on) },
            addFolderBox: { [weak self] in self?.addDesktopFolderBox() },
            createStarterInboxBox: { [weak self] in self?.createDesktopStarterInboxBox() },
            toggleQuickReveal: { [weak self] in self?.toggleDesktopQuickReveal() },
            toggleHideAll: { [weak self] in self?.toggleDesktopHideAll() },
            autoOrganizeFolder: { [weak self] in self?.presentDesktopAutoOrganize() },
            openSettings: { [weak self] in self?.openDesktopBoxesSettings() }
        ),
        menuBarHub: StatusMenuController.MenuBarHubHooks(
            onToggleHub: { [weak self] button in self?.menuBarHubPanel.toggle(relativeTo: button) },
            onHideHub: { [weak self] in self?.menuBarHubPanel.hide() },
            onShowAbout: {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.orderFrontStandardAboutPanel(nil)
            },
            statusTrioImage: { [weak self] button, hasUpdate in
                self?.menuBarStatusCoordinator.renderStatusBarIcon(for: button, hasUpdateDot: hasUpdate)
            },
            toggleState: { [weak self] token in
                if token == "muteOutput" { return self?.menuBarStatusCoordinator.isOutputMuted ?? false }
                guard let id = QuickToggleID(rawValue: token) else { return false }
                return QuickToggleEngine.shared.states[id] ?? false
            },
            performToggle: { [weak self] token in
                if token == "muteOutput" { _ = self?.menuBarStatusCoordinator.toggleOutputMute(); return }
                guard let id = QuickToggleID(rawValue: token) else { return }
                QuickToggleEngine.shared.perform(id)
            },
            refreshToggleStates: { QuickToggleEngine.shared.refresh() },
            toggleHiddenMenuBarItems: { _ = MenuBarItemEngine.shared.toggle() }
        ),
        taskbarHeader: { [weak self] menu in
            guard let self else { return [] }
            let header = DockMenuChrome.stripHeader(store: self.settingsStore, menu: menu)
            guard self.notchPanel.canOpenSpacious else { return [header] }
            let item = NSMenuItem(title: String(localized: "Open Spacious Notch"),
                                  action: #selector(self.openSpaciousNotch), keyEquivalent: "")
            item.target = self
            item.image = MenuChrome.icon("rectangle.grid.2x2")
            return [header, item]
        }
    )

    @objc private func openSpaciousNotch() {
        notchPanel.openSpacious()
    }

    private let launchToken = UUID().uuidString
    private var safeLaunch = false
    // MARK: - Wijeti actions

    /// `wijeti://add-widget?id=…` from Wijeti, a browser or a script. It goes through the same
    /// installer the Settings row uses; a malformed or unknown link is logged and dropped, and
    /// nothing is added on the way.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == AutomationCommand.scheme {
                handleAutomationURL(url)
            } else {
                _ = handleWijetiURL(url)
            }
        }
    }

    @discardableResult
    func handleWijetiURL(_ url: URL) -> Bool {
        // A link that *launched* the app arrives before the desktop canvas exists, so there is no
        // coordinator to add to yet. Queue it (and drain once the canvas is up) instead of
        // refusing it: a cold launch and a warm launch must behave the same.
        guard normalLaunchStarted, DesktopCanvasManager.shared.activeCoordinator != nil else {
            pendingWijetiURLs.enqueue(url)
            NSLog("wijeti: queued %@ until the desktop canvas is up", url.absoluteString)
            return true
        }
        return applyWijetiURL(url)
    }

    /// The queued links, in arrival order. Empty in the normal case.
    private func drainPendingWijetiURLs() {
        guard !pendingWijetiURLs.isEmpty else { return }
        pendingWijetiURLs.drain { [weak self] url in
            self?.handleWijetiURL(url) ?? false
        }
    }

    private func applyWijetiURL(_ url: URL) -> Bool {
        switch WijetiWidgetCommandRouter.command(from: url) {
        case .success(.addWidget(let preset)):
            let installed = WijetiWidgetInstaller.install(preset)
            if !installed {
                NSLog("wijeti: %@ refused (desktop belongs to Wijeti, or no canvas is active)",
                      url.absoluteString)
            }
            return installed
        case .failure(let failure):
            NSLog("wijeti: rejected %@ (%@)", url.absoluteString, String(describing: failure))
            return false
        }
    }

    private var pendingWijetiURLs = WijetiURLQueue()
    private var normalLaunchStarted = false
    /// `katikati://` links that arrive before the launch has finished wiring its services.
    private var pendingAutomationURLs: [URL] = []
    private var ownsSafeLaunchMarker = false
    private var safetyObservers: [NSObjectProtocol] = []
    private var privacyObservers: [NSObjectProtocol] = []
    private static let launchMarker = "com.katikati.input.launchInProgress"
    private static let safeMarker = "com.katikati.input.safeLaunchInProgress"

    private func suspendInput(_ reason: InputSuspension.Reason) {
        guard InputSuspension.shared.set(reason, active: true) else { return }
        permissionLogger.notice("Input paused for \(String(describing: reason), privacy: .public)")
        panelCoordinator?.dismissInputOverlays()
        windowSwitcher.close()
        windowDrawer.close()
        radialDialPanel.dismiss()
        commandBarPanel.dismiss()
        MissionControlSession.shared.stop()
        CaptureController.cancelInteractiveCapture()
        spaceTransition.hideOverlay()
        GestureDispatcher.shared.syncMonitor()
        SystemResizeCursor.shared.reset()
        SystemCursorHider.shared.show()
        KeyGuardService.shared.endCleaningLock()
        applyPinch(false)
    }

    private func observeInputSafety() {
        let center = NSWorkspace.shared.notificationCenter
        let notifications = NotificationCenter.default
        privacyObservers = [
            notifications.addObserver(forName: PermissionBootstrap.privacySettingsWillOpen, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.suspendInput(.privacySettings) }
            },
            notifications.addObserver(forName: PermissionBootstrap.privacySettingsOpenFailed, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated {
                    if InputSuspension.shared.set(.privacySettings, active: false) { self?.resumeInputOverlays() }
                }
            }
        ]
        safetyObservers = [
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated { self?.suspendInput(.sessionInactive) }
            },
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in MainActor.assumeIsolated {
                    if InputSuspension.shared.set(.sessionInactive, active: false) { self?.resumeInputOverlays() }
                }
            },
            center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                [weak self] note in MainActor.assumeIsolated {
                    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if app?.bundleIdentifier == "com.apple.systempreferences" {
                        self?.suspendInput(.privacySettings)
                    } else {
                        if InputSuspension.shared.set(.privacySettings, active: false) { self?.resumeInputOverlays() }
                    }
                }
            }
        ]
    }

    private func resumeInputOverlays() {
        guard !InputSuspension.shared.isSuspended else { return }
        permissionLogger.notice("Input resumed")
        MissionControlSession.shared.applyEnabled(MissionControlSettings.isEnabled())
        applyPinch(settingsStore.launcherPinch)
        GestureDispatcher.shared.syncMonitor()
    }

    // Keep system integrations stopped until the user explicitly retries normal launch.
    private func presentSafeLaunch() {
        safeLaunch = true
        InputSuspension.shared.set(.shutdown, active: true)
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: Self.safeMarker)
        ownsSafeLaunchMarker = true
        installTerminationSignalHandlers()
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = String(localized: "KatiKati Safe Launch")
            alert.informativeText = String(localized: "KatiKati did not record a normal shutdown. Input hooks, capture, and system adjustments are paused until you continue.")
            alert.addButton(withTitle: String(localized: "Continue to KatiKati"))
            alert.addButton(withTitle: String(localized: "Quit")).keyEquivalent = "\u{1b}"
            guard alert.runModal() == .alertFirstButtonReturn else {
                NSApp.terminate(nil)
                return
            }
            // A retry keeps the interrupted-run marker until normal shutdown succeeds.
            defaults.removeObject(forKey: Self.safeMarker)
            self.ownsSafeLaunchMarker = false
            self.safeLaunch = false
            InputSuspension.shared.set(.shutdown, active: false)
            self.startNormalLaunch()
        }
    }

    /// One dispatch point for every shortcut, shared by Carbon hot keys, the hyper key, the
    /// `katikati://` URL scheme and the control socket's `run` command.
    func performShortcutAction(_ action: ShortcutAction) {
        guard !InputSuspension.shared.isSuspended else { return }
        switch action {
        case .launcher: self.launcherPanel.toggle()
        case .commandBar: self.commandBarPanel.toggle()
        case .translate: self.translatePanel.toggleSelection()
        case .screenshotOCRTranslate: self.runScreenshotOCRTranslate()
        // One cheat sheet, one entry point: the shortcut opens the same overlay the
        // Commands settings card and the notch's Tools button open.
        case .showCheatSheet: ShortcutCheatSheetService.shared.toggle(pinned: true)
        case .clipboardMenu: self.panelCoordinator?.toggleClipboardPopup(at: NSEvent.mouseLocation)
        case .pinboard: self.controlCenterPanel.toggle()
        case .quickSettings: self.controlCenterPanel.toggle()
        case .drawer: self.panelCoordinator?.toggleDrawer()
        case .notchTools: self.notchPanel.toggleTools()
        case .notchPageNext: self.notchPanel.stepPage(forward: true)
        case .notchPagePrevious: self.notchPanel.stepPage(forward: false)
        case .captureArea: CaptureController.captureAreaToClipboard()
        case .captureWindow: CaptureController.captureWindowToClipboard()
        case .pasteImageToFinder:
            // 53g: the toast is the whole report — the file appearing in Finder is the success case.
            switch ClipboardImagePaster.paste() {
            case .success(let url): self.shortcutToast.show(url.lastPathComponent, symbol: "photo.on.rectangle")
            case .failure(let failure): self.shortcutToast.show(failure.message, symbol: "exclamationmark.triangle.fill")
            }
        case .peek: self.peek.pressed()
        case .windowDrawer: self.windowDrawer.toggle()
        case .openDictionary:
            self.dictionaryPanel.toggle(anchorRect: self.liveUtilityAnchorRect("utility-dictionary"))
        case .toggleTerminal:
            self.terminalPanel.toggle(anchorRect: self.liveUtilityAnchorRect("utility-terminal"))
        case .dictate: DictationController.shared.toggle()
        case .dockFocus: NotificationCenter.default.post(name: .dockFocusToggle, object: nil)
        case .desktopQuickReveal: NotificationCenter.default.post(name: DesktopCanvasNotification.quickReveal, object: nil)
        case .desktopToggleHidden: NotificationCenter.default.post(name: DesktopCanvasNotification.toggleHidden, object: nil)
        case .weather: windowDrawer.toggle(.weather)
        case .clock: WidgetPanelController.calendar.toggle()
        case .keepAwake:
            let engine = QuickToggleEngine.shared
            engine.setKeepAwake(!engine.keepAwakeOn)
            self.shortcutToast.show(engine.keepAwakeOn ? String(localized: "Keep Awake On") : String(localized: "Keep Awake Off"),
                                    symbol: "cup.and.saucer.fill")
        case .toggleTiling:
            TilingEngine.shared.setEnabled(!TilingEngine.shared.isEnabled)
        case .cycleTilingLayout:
            TilingEngine.shared.cycleLayout()
        case .tilingFocusNext:
            TilingEngine.shared.focusNext()
        case .tilingFocusPrevious:
            TilingEngine.shared.focusPrevious()
        case .tilingSwapNext:
            TilingEngine.shared.swapNext()
        case .tilingSwapPrevious:
            TilingEngine.shared.swapPrevious()
        case .tilingGrowMain:
            TilingEngine.shared.adjustMainRatio(by: 0.05)
        case .tilingShrinkMain:
            TilingEngine.shared.adjustMainRatio(by: -0.05)
        case .tilingFlipMain:
            TilingEngine.shared.setOptions(TilingLayoutOptions(mainRatio: TilingEngine.shared.options.mainRatio, mirrored: !TilingEngine.shared.options.mirrored))
        case .tilingFloatFocused:
            TilingEngine.shared.releaseFocusedWindow()
        case .tilingRetileAll:
            TilingEngine.shared.retileAll()
        case .workspace1, .workspace2, .workspace3, .workspace4, .workspace5,
             .workspace6, .workspace7, .workspace8, .workspace9, .workspace10:
            if let target = action.workspaceSwitchTarget {
                TilingEngine.shared.switchWorkspace(target)
            }
        case .workspaceMove1, .workspaceMove2, .workspaceMove3, .workspaceMove4, .workspaceMove5,
             .workspaceMove6, .workspaceMove7, .workspaceMove8, .workspaceMove9, .workspaceMove10:
            if let target = action.workspaceMoveTarget {
                TilingEngine.shared.moveFocusedToWorkspace(target)
            }
        case .workspaceNext, .workspacePrevious:
            TilingEngine.shared.stepWorkspace(action.workspaceStepOffset ?? 0)
        case .workspaceMoveNext, .workspaceMovePrevious:
            TilingEngine.shared.moveFocusedWorkspace(action.workspaceStepOffset ?? 0)
        case .stripFocusNext:
            TilingEngine.shared.focusStripColumn(1)
        case .stripFocusPrevious:
            TilingEngine.shared.focusStripColumn(-1)
        case .stripMoveNext:
            TilingEngine.shared.moveStripColumn(1)
        case .stripMovePrevious:
            TilingEngine.shared.moveStripColumn(-1)
        case .stripCycleWidth:
            TilingEngine.shared.cycleStripWidth()
        case .stripStackLeft:
            TilingEngine.shared.stackStripLeft()
        case .stripToggleTabs:
            TilingEngine.shared.toggleStripTabs()
        case .stripTabNext:
            TilingEngine.shared.focusStripTab(1)
        case .stripTabPrevious:
            TilingEngine.shared.focusStripTab(-1)
        case .ribbonChain:
            TilingEngine.shared.applyQuickLayout(.chain)
        case .ribbonHalves:
            TilingEngine.shared.applyQuickLayout(.halves)
        case .ribbonTwoPlusOne:
            TilingEngine.shared.applyQuickLayout(.twoPlusOne)
        case .ribbonOnePlusTwo:
            TilingEngine.shared.applyQuickLayout(.onePlusTwo)
        case .ribbonThirds:
            TilingEngine.shared.applyQuickLayout(.thirds)
        case .ribbonQuarters:
            TilingEngine.shared.applyQuickLayout(.quarters)
        case .ribbonFive:
            TilingEngine.shared.applyQuickLayout(.fiveUp)
        case .ribbonSix:
            TilingEngine.shared.applyQuickLayout(.sixUp)
        case .radialDial:
            self.radialDialPanel.toggle()
        case .radialDialSnap:
            self.radialDialPanel.toggle(page: .snapping)
        case .radialDialTools:
            self.radialDialPanel.toggle(page: .tools)
        case .snapNextDisplay:
            WindowSnapService.moveToNextDisplay()
        case .windowInspector:
            WindowInspectorController.shared.toggle()
        case .cursorNextDisplay:
            DisplayBrightness.shared.jumpCursor()
        case .spaceNext:
            self.spaceTransition.switchSpace(.right)
        case .spacePrevious:
            self.spaceTransition.switchSpace(.left)
                        default:
                    // Phase 26a: snap-zone hotkeys — any action with a SnapPosition calls the service.
                    if let position = action.snapPosition {
                        WindowSnapService.apply(position)
                    } else if let increment = action.geometryIncrement {
                        WindowSnapService.apply(increment)
                    } else {
                        switch action {
                        case .snapUndo: WindowSnapService.undo()
                        case .snapRestoreInitial: WindowSnapService.restoreInitialFrame()
                        case .windowStash: WindowStashService.shared.toggleFocusedWindow()
                        case .smartHomeSceneCozy:
                            Task { @MainActor in await SmartHomeStore.shared.activate(sceneID: "cozy") }
                            self.shortcutToast.show(String(localized: "Smart Home: Cozy"), symbol: "flame")
                        case .smartHomeSceneMovie:
                            Task { @MainActor in await SmartHomeStore.shared.activate(sceneID: "movie") }
                            self.shortcutToast.show(String(localized: "Smart Home: Movie"), symbol: "film")
                        case .smartHomeSceneNight:
                            Task { @MainActor in await SmartHomeStore.shared.activate(sceneID: "night") }
                            self.shortcutToast.show(String(localized: "Smart Home: Night"), symbol: "moon")
                        case .smartHomeAllOff:
                            Task { @MainActor in await SmartHomeStore.shared.allOff() }
                            self.shortcutToast.show(String(localized: "Smart Home: All Off"), symbol: "power")
                        default: break
                        }
                    }
                }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // A stash from a previous run comes back on screen; its display may be gone, so the stash
        // itself is not resumed.
        WindowStashService.shared.restorePersistedStashes()
        let defaults = UserDefaults.standard
        let arguments = ProcessInfo.processInfo.arguments
        let explicitSafe = arguments.contains("--safe-launch")
        let afterPermission = arguments.contains("--permission-recovery")
        let siblings = Bundle.main.bundleIdentifier.map {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).filter {
                $0.processIdentifier != getpid() && !$0.isTerminated
            }
        } ?? []
        if let existing = siblings.first {
            let sameBundle = existing.bundleURL?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
            guard afterPermission, sameBundle, siblings.count == 1 else {
                existing.activate()
                exitBeforeRuntime()
                return
            }
            // The recovery coordinator quits its original process once Launch Services has opened
            // this one. Until that cleanup finishes, the replacement owns no system resources.
            Task { @MainActor [weak self] in
                for _ in 0..<100 where !existing.isTerminated {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                guard let self else { return }
                if existing.isTerminated {
                    self.startNormalLaunch()
                } else {
                    self.permissionLogger.error("Permission restart stopped because the previous instance is still running")
                    self.exitBeforeRuntime()
                }
            }
            return
        }
        let interrupted = defaults.string(forKey: Self.launchMarker) != nil
        // A deliberate safe boot still asks. An unclean shutdown does not: the marker means the last
        // run died, not that the user should click through a dialog before the bar comes back.
        if explicitSafe {
            presentSafeLaunch()
            return
        }
        if defaults.bool(forKey: Self.safeMarker) {
            // Unchanged: a safe boot that never completed — or a legacy KeepAlive agent relaunching
            // it — exits without asking again, so the alert cannot repeat on every watchdog restart.
            defaults.removeObject(forKey: Self.safeMarker)
            exitBeforeRuntime()
            return
        }
        if interrupted, !afterPermission {
            NSLog("katikati: previous run did not record a normal shutdown; starting normally")
        }
        startNormalLaunch()
    }

    private func exitBeforeRuntime() {
        safeLaunch = true
        DispatchQueue.main.async { NSApp.terminate(nil) }
    }

    private func startNormalLaunch() {
        normalLaunchStarted = true
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        let defaults = UserDefaults.standard
        defaults.set(launchToken, forKey: Self.launchMarker)
        observeInputSafety()
        // Watched folders are a shelf preference, not an accessibility-dependent surface: arm them
        // even in a transient (untrusted) launch, where the block below is skipped.
        ShelfWatchService.shared.start(store: shelfStore)
        // The surface Wijeti may own is decided here, from the same keys the engine reads, before
        // the engine and the bridge start:
        //   • the shared-data feed publishes real weather / media / calendar, then every 20 s;
        //   • the delegation observer tears down or restarts the wallpaper engine, the lock cards
        //     and the desktop canvas the moment a Settings row flips.
        WijetiBridgeService.shared.startSharedDataFeed()
        // Music companions stay in KatiKati even though Wijeti owns the wallpaper canvas.
        DiscordPresence.shared.start(service: DesktopWidgetServices.nowPlaying)
        MusicMenuBarLyricsBridge.shared.start(service: DesktopWidgetServices.nowPlaying)
        ContextPresetController.shared.configure(settings: settingsStore)
        WeatherPanelHost.service = weatherService
        WeatherPanelHost.onPrimaryClick = { [weak self] in self?.showSideDeck(.weather) }
        // 行缓冲 stdout：从命令行/后台启动时，print() 输出到文件默认是块缓冲，
        // 日志要攒满缓冲区才落盘。改成行缓冲后每条 print 立即写出，便于实时读日志。
        setvbuf(stdout, nil, _IOLBF, 0)
        installTerminationSignalHandlers()
        ClaudeApprovalService.shared.startIfEnabled()
        KeepAwakeService.shared.start()
        // MC-2: only when the section is on; the session installs its Dock observer and panels then,
        // and tears every one of them down when the overview closes or the switch flips off.
        MissionControlSession.shared.applyEnabled(MissionControlSettings.isEnabled())
        NotificationCenter.default.addObserver(
            forName: MissionControlSettings.changedNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                guard !InputSuspension.shared.isSuspended else { return }
                MissionControlSession.shared.applyEnabled(MissionControlSettings.isEnabled())
            }
        }
        NotificationCenter.default.addObserver(
            forName: .controlCenterSurfaceDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.controlCenterSurfaceDidChange() }
        }
        _ = DesktopPerformanceStore.shared
        WebDAVBackupService.shared.startScheduler()

        startMainLoopStallProbeIfTracing()
        StackPopupSnapshotProbe.runIfRequested()
        FunNotchSnapshotProbe.runIfRequested()
        ExpandedMediaCardProbe.runIfRequested()

        // Install lineage was captured before any store was constructed.
        let isFreshInstall = installLineage == .pristine
        // 全新安装把最大化避让播种为开；老用户维持关（它会改写别人应用的窗口尺寸，
        // 不能靠一次升级静默打开）。理由见 `AppSettingsStore.seedWindowLiftEnabledForFreshInstall`。
        // Downloads is part of the dock on every launch, not just a fresh install (owner 2026-10-31).
        pinnedFolderStore.ensureBuiltins()
        if isFreshInstall {
            settingsStore.seedWindowLiftEnabledForFreshInstall(lineage: installLineage)
            settingsStore.seedSnapDragEnabledForFreshInstall(lineage: installLineage)
            settingsStore.seedNotchStyleForFreshInstall(lineage: installLineage)
            settingsStore.armTaskbarPerDisplaySeedForFreshInstall(lineage: installLineage)
            keptAppStore.seedDefaultAppsForFreshInstall(lineage: installLineage) {
                NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil
            }
        }

        // The appearance setting is applied here and only here (`nil` = follow macOS). The frosted
        // material and Liquid Glass follow the **window's** `effectiveAppearance`, and SwiftUI's
        // `colorScheme` — which picks the `DockThemeTokens` column — comes from the same place, so
        // text and plate flip together. Do not set `appearance` on an individual panel or hosting
        // view: every window leaves it unset and inherits this one, including those created later
        // on demand (drawer, bubble, drag carrier) and the menus. The stack popups pin `darkAqua`
        // on their glass view alone (`stack-popup.md`).
        //
        // It stays ahead of the three launch branches (relocation guide, permission guide, normal
        // start) so each one's first window opens in the right appearance. `@Published` emits the
        // current value on subscription, which is what applies it at launch.
        appearanceSubscription = settingsStore.$appearanceMode
            .sink { NSApp.appearance = $0.nsAppearance }

        // 32b live-check aid: `DOCK_OPEN_SETTINGS=<tab>` presents one Settings page once the strip
        // has started, so an AX probe reads its real rows. Unset does nothing (`DebugSwitch`).
        if let raw = DebugSwitch.openSettings.value(), let tab = SettingsTab(rawValue: raw) {
            settingsWindowController.selectBeforePresenting(tab)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.openSettings(nil)
            }
        }

        // Live-check aids beside `DOCK_OPEN_SETTINGS`: present the Side Deck and the spacious notch
        // on chosen pages once the strip is up, so an AX probe reads the real rows. A build launched
        // with `DOCK_DEV_SKIP_PERMISSIONS=1` has no pointer route to either surface.
        if let raw = DebugSwitch.openDeck.value(), let tab = SideDeckTab(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.showSideDeck(tab)
            }
        }
        if let raw = DebugSwitch.openNotchPage.value(), let page = Int(raw).flatMap(NotchPage.init(rawValue:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                self?.notchPanel.openPage(page, pinForProbe: true)
            }
        }

        // 位置分类必须排在接管其他实例和注册热键**之前**。
        // 挂载磁盘映像双击运行时，那份临时副本一旦执行 terminateOtherInstances()，
        // 就会把用户正在用的 /Applications 实例杀掉，自己却只显示一个搬家引导；
        // 抢注了全局热键还会让正常实例的 ⌥⇧⌘D 失灵。
        let location = AppInstallLocation(
            bundleURL: Bundle.main.bundleURL,
            isReadOnlyVolume: { [permissionService] in permissionService.isReadOnlyVolume($0) }
        )
        installLocation = location
        let trusted = permissionService.hasRequiredPermissions()
        cachedAccessibilityTrusted = trusted
        isLimitedMode = !trusted && !location.isTransient
        logPermissionLaunch(installLocation: location, isTrusted: trusted)

        if !location.isTransient {
            // 先注册热键再建状态菜单：菜单构建时要读注册状态决定是否显示快捷键提示。
            // Carbon 热键不依赖辅助功能权限，不用等权限引导分支。
            // 用户自定义过就用存的组合；坏数据在 store 读入时已回落 nil（= 默认 ⌥⇧⌘D）。
            let shortcut = settingsStore.edgeToggleShortcut.map(GlobalHotKeyShortcut.init(stored:))
                ?? .edgeAutoHideMode
            let hotKey = GlobalHotKeyMonitor(shortcut: shortcut) { [weak self] in
                self?.settingsStore.toggleEdgeAutoHideMode()
            }
            edgeToggleHotKey = hotKey
            registerEdgeToggleHotKeyWithRetry(hotKey, remainingAttempts: 8)

            shortcutService.onAction = { [weak self] action in
                self?.performShortcutAction(action)
            }
            ShortcutDispatcher.perform = { [weak self] action in
                self?.performShortcutAction(action)
            }
            hyperkeyService.onAction = shortcutService.onAction
            let hyperkeyConfig = Publishers.CombineLatest4(
                settingsStore.$hyperkeyModifierMode,
                settingsStore.$hyperkeySourceKey,
                settingsStore.$hyperkeyTapAction,
                settingsStore.$hyperkeyForwardToSystem
            ).combineLatest(
                settingsStore.$hyperkeyTapThreshold,
                settingsStore.$hyperkeyExcludedApps
            )
            hyperkeySubscription = settingsStore.$shortcutBindings
                .combineLatest(settingsStore.$hyperkeyEnabled, hyperkeyConfig)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] bindings, enabled, cfg in
                    let ((mode, sourceKey, tapAction, forward), threshold, excludedRaw) = cfg
                    var map: [UInt16: ShortcutAction] = [:]
                    for (action, trigger) in bindings { if case let .hyper(code) = trigger { map[code] = action } }
                    let excluded = Set(excludedRaw.split { $0 == "," || $0.isWhitespace }.map(String.init))
                    self?.hyperkeyService.configure(
                        enabled: enabled,
                        bindings: map,
                        sourceKey: sourceKey,
                        config: HyperkeyConfig(
                            modifierMode: mode,
                            tapAction: tapAction,
                            forwardToSystem: forward,
                            tapThreshold: threshold
                        ),
                        excludedBundleIDs: excluded
                    )
                }
            shortcutSubscription = settingsStore.$shortcutBindings
                .receive(on: DispatchQueue.main)
                .sink { [weak self] in
                    self?.applyShortcuts($0)
                }
            // Toggling workspaces or tiling changes which chords may be registered, so the binding
            // set has to be re-applied (`apply` is idempotent and compares the pair).
            shortcutAvailabilitySubscription = TilingEngine.shared.$isEnabled
                .combineLatest(TilingEngine.shared.$workspacesEnabled)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _, _ in
                    guard let self else { return }
                    self.applyShortcuts(self.settingsStore.shortcutBindings)
                }
            pinchSubscription = settingsStore.$launcherPinch
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in self?.applyPinch(on) }
            launcherOrbSubscription = settingsStore.$launcherOrbEnabled
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in
                    guard let self else { return }
                    on ? self.launcherOrb.show() : self.launcherOrb.hide()
                }
            KeyGuardService.shared.onCommandBarToggle = { [weak self] in self?.toggleCommandBar() }
            KeyGuardService.shared.refresh()
            GestureDispatcher.shared.onAction = { [weak self] target in
                guard let self else { return }
                switch target {
                case .toggleNotch: self.notchPanel.toggleTools()
                case .commandBar: self.toggleCommandBar()
                case .launcher: self.launcherPanel.toggle()
                case .windowSwitcher: self.windowSwitcher.show()
                case .quickLayoutPicker: self.windowDrawer.showWindows()
                case .none, .spaceLeft, .spaceRight, .snapLeft, .snapRight, .stripNext, .stripPrevious,
                     .snapCycleLeft, .snapCycleRight, .maximize, .centerRestore,
                     .nextDisplay, .previousDisplay, .toggleTiling, .stripCycleWidth, .stripStack,
                     .stripTabs, .stripSwapNext, .stripSwapPrevious: break
                }
            }
            GestureDispatcher.shared.syncMonitor()
            QuitOnLastWindowService.shared.start()
            FocusFollowService.shared.startIfEnabled()
            StripScrollService.shared.startIfEnabled()
            NotificationMoveService.shared.refresh()
            PowerNotificationCenter.shared.suppressesToast = { [weak self] kind in
                switch kind {
                case .peripheralConnected, .peripheralDisconnected:
                    guard UserDefaults.standard.object(forKey: "com.katikati.notch.peripheralConnect") as? Bool ?? true else {
                        return false
                    }
                    return self?.settingsStore.notchIslandEnabled == true
                default:
                    return false
                }
            }
            PowerNotificationCenter.shared.start()
            HardwareHUDTakeoverService.shared.startObserving()
            DailyHelpersService.shared.deliver = { [weak self] in self?.liveEventCenter.deliver($0, now: Date()) }
            // PHN-2: Smart Pause reads the focus timer here, where the Edge layer is in scope.
            DailyHelpersService.shared.focusActiveProvider = { ProductivityServices.shared.focus.model.isRunning }
            DailyHelpersService.shared.start()

            let screenTime = ProductivityServices.shared.screenTime
            screenTime.onLimitAction = { [weak self, weak screenTime] id, name, action in
                guard let screenTime else { return }
                self?.screenTimeAlerts.show(bundleID: id, name: name, action: action, controller: screenTime)
            }
            screenTime.startIfEnabled()

            // Phase 8b-4B: start the Live Island's event feed last, once everything it watches is
            // live, so the seed snapshot is the real state — no phantom "events" from launch order.
            liveEventCenter.isSurfaceEnabled = { [weak self] surface in
                switch surface {
                case .dock: return self?.settingsStore.dockIslandEnabled ?? true
                case .notch: return (self?.settingsStore.notchIslandEnabled ?? false) && (self?.notchPanel.isUsable ?? false)
                }
            }
            linkCleanerSubscription = settingsStore.$linkCleanerEnabled
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { on in ProductivityServices.shared.clipboard.setLinkCleanerEnabled(on) }
            shelfShakeSubscription = settingsStore.$shelfShakeEnabled
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in self?.dragShakeWatcher.setEnabled(on) }
            notchSkinSubscription = settingsStore.$notchSkin
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] skin in self?.notchPanel.skin = skin }
            notchPanel.bindShelfStore(shelfStore)
            islandTouchSubscription = settingsStore.$islandTouchMode
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] mode in self?.notchPanel.touchModeSetting = mode }
            islandNonNotchSubscription = settingsStore.$islandNonNotchBehavior
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] behavior in self?.notchPanel.nonNotchBehavior = behavior }
            islandKeylineSubscription = settingsStore.$islandKeylineEnabled
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in self?.notchPanel.keylineEnabled = on }
            notchPanel.onOpenSettings = { [weak self] in self?.openSettings(selecting: .notch) }
            notchPanel.theme = { [weak self] in self?.settingsStore.nowPlayingTheme ?? .auto }
            liveEventCenter.register(sink: notchPanel, for: .notch)
            notchSubscription = settingsStore.$notchIslandEnabled
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] on in self?.notchPanel.setEnabled(on) }
            liveEventCenter.osBannersEnabled = { [weak self] in self?.settingsStore.liveEventOSBanners ?? false }
            liveEventCenter.route = { [weak self] in self?.settingsStore.liveEventRoute ?? .automatic }
            liveEventCenter.start()
            ProductivityServices.shared.clipboard.onRecordedWithCleaning = { [weak self] text, linkCleaned in
                let toastOn = ClipboardToastDefaults.isEnabled()
                guard toastOn, ClipboardToastPolicy.shouldToast(text) else { return }
                self?.liveEventCenter.deliver(
                    .clipboardCopied(preview: ClipboardHistory.previewLine(text), linkCleaned: linkCleaned),
                    now: Date()
                )
            }
            ProductivityServices.shared.clipboard.onPasted = { [weak self] text in
                let toastOn = ClipboardToastDefaults.isEnabled()
                guard toastOn, ClipboardToastPolicy.shouldToast(text) else { return }
                self?.liveEventCenter.deliver(.clipboardPasted(preview: ClipboardHistory.previewLine(text)), now: Date())
            }
            KeyGuardService.shared.onGlobalPasteHandler = {
                ProductivityServices.shared.clipboard.handleExternalPaste()
            }
            DownloadsMonitor.shared.onFinished = { [weak self] name in
                self?.liveEventCenter.deliver(.downloadFinished(name: name), now: Date())
            }
            RecentlyClosedStore.shared.start()
            refreshRecentlyClosedMenuCache()
            recentlyClosedSubscription = RecentlyClosedStore.shared.$list
                .dropFirst()
                .sink { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshRecentlyClosedMenuCache() }
                }
            // Phase 44b: unfinished torrents resume through the normal add path (no-op without aria2).
            DownloadManagerService.shared.restoreTorrentSession()

            _ = statusMenuController
            menuBarStatusCoordinator.onIconChanged = { [weak self] in
                self?.statusMenuController.refreshStatusIcon()
            }
            menuBarStatusCoordinator.start()
            MenuBarItemEngine.shared.start()
            HubScheduleCoordinator.shared.startIfNeeded()
            SmartHomeScheduleCoordinator.shared.reload()

            // 自动更新只在正常安装的副本上跑。挂载在 DMG 里的临时副本更新自己毫无意义
            // ——它卸载就没了——和上面不给它注册全局热键、不向系统申请权限是同一条理由。
            updateService.start()
        }

        let coordinator = PermissionRecoveryCoordinator(
            handler: self,
            permissionService: permissionService,
            installLocation: location
        )
        permissionCoordinator = coordinator
        // DOCK_DEV_SKIP_PERMISSIONS=1 (dev-only): follow the machine's trusted path so
        // `startApp` runs and panels render with no AX grant — the untrusted path would fire
        // `requestSystemPrompt` + onboarding (the prompt this switch exists to skip). Watchdog,
        // guide and suspension effects stay guarded below, so no revocation episode can follow.
        // OB-1 (onboarding): on a pristine install the reveal owns first launch. Arm the deferral
        // *before* `launched` so the Accessibility window cannot race it — this is what turns a
        // first run from "a permission checklist" into "the product".
        defersPermissionWindowForFirstRun = StartupUIPolicy.shouldPresentWelcomeGuide(
            isFirstRun: installLineage == .pristine,
            launchHidden: UserDefaults.standard.bool(forKey: StartupUIPolicy.launchHiddenKey)
        ) && !settingsStore.hasSeenWelcome
        coordinator.launched(trusted: trusted || skipsPermissionGate)
        presentWelcomeGuideIfNeeded()
        drainPendingAutomationURLs()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        WindowStashService.shared.restoreAll()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // 用户从系统设置切回来时立刻复检，不用等下一次轮询。
        guard normalLaunchStarted else { return }
        if InputSuspension.shared.set(.privacySettings, active: false) { resumeInputOverlays() }
        permissionCoordinator?.applicationDidBecomeActive()
        if !installLocation.isTransient {
            Task { @MainActor [weak self] in
                _ = await self?.settingsCoordinator.refreshLaunchAtLoginState()
            }
        }
    }

    private func logPermissionLaunch(installLocation: AppInstallLocation, isTrusted: Bool) {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info?["CFBundleVersion"] as? String ?? "unknown"
        var code: SecCode?
        var staticCode: SecStaticCode?
        var signature: CFDictionary?
        if SecCodeCopySelf([], &code) == errSecSuccess, let code,
           SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode {
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signature)
        }
        let signingInfo = signature as? [String: Any]
        let signingID = signingInfo?[kSecCodeInfoIdentifier as String] as? String ?? "unknown"
        let team = signingInfo?[kSecCodeInfoTeamIdentifier as String] as? String ?? "none"
        permissionLogger.info("""
            permission launch version=\(version, privacy: .public) \
            build=\(build, privacy: .public) \
            location=\(installLocation.rawValue, privacy: .public) \
            trusted=\(isTrusted, privacy: .public) \
            signingID=\(signingID, privacy: .public) team=\(team, privacy: .public) \
            bundlePath=\(Bundle.main.bundleURL.path, privacy: .private)
            """)
    }

    /// Retries Carbon hotkey registration briefly when an outgoing sibling instance still holds `⌥⇧⌘D` (`-9878`).
    private func registerEdgeToggleHotKeyWithRetry(_ hotKey: GlobalHotKeyMonitor, remainingAttempts: Int) {
        guard edgeToggleHotKey === hotKey else { return }
        let status = hotKey.start()
        if status == .registered { return }
        if remainingAttempts > 1 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.registerEdgeToggleHotKeyWithRetry(hotKey, remainingAttempts: remainingAttempts - 1)
            }
        } else {
            Logger(subsystem: "com.katikati.app", category: "hotkey")
                .warning("常驻切换全局快捷键注册失败：\(String(describing: status), privacy: .public)")
        }
    }

    /// SIGTERM / SIGINT 默认直接杀进程，绕过 `applicationShouldTerminate`，被抬起的窗口就留在原地
    /// （5b 演练实测）。改成走礼貌退出，让 `stopAndRestore` 先把窗口还回去。
    private func installTerminationSignalHandlers() {
        guard terminationSignalSources.isEmpty else { return }
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            // 不能直接在这个 GCD 块里调 terminate：它会在主队列块里嵌套跑事件循环，
            // 而 `stopAndRestore` 的 Task 也要靠主队列推进——两边互等，永远退不出去（演练实测）。
            // 用 runloop 定时器触发，才和 AppleEvent 退出走同一条路径。
            source.setEventHandler {
                NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0, inModes: [.common])
            }
            source.resume()
            terminationSignalSources.append(source)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard normalLaunchStarted else { return .terminateNow }
        suspendInput(.shutdown)
        KeyGuardService.shared.tearDown()
        hyperkeyService.tearDown()
        // 收尾等待（stopAndRestore）期间事件循环还在跑：先切断热键输入，避免设置被继续切换，
        // 并让协调器取消在飞的恢复任务——光设阶段拦不住已经进了 await 的 Task，
        // 那会在退出之后还去拉起一个新实例。
        edgeToggleHotKey?.stop()
        // 滚轮 tap 同理先拆：进程退出前多活一秒，全系统的滚动就多经手一秒。
        scrollReverserMonitor?.stop()
        scrollReverserMonitor = nil
        permissionCoordinator?.terminationRequested()

        guard terminationTask == nil else { return .terminateLater }

        terminationTask = Task { @MainActor [weak self] in
            guard let self else { sender.reply(toApplicationShouldTerminate: true); return }
            async let remap: Void = self.hyperkeyService.awaitRemapCleanup()
            await KeepAwakeService.shared.shutdown()
            await remap
            await self.nativeDockPreferencesService.awaitPendingStartupWrite()
            if self.cachedAccessibilityTrusted {
                await self.windowLiftAvoidanceController?.stopAndRestore()
            }
            self.terminationTask = nil
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    /// Phase 5: `katikati://run/<action>` and `katikati://list/{windows,screens}` land here. A URL
    /// has no reply channel, so only `run` does work; the control socket serves the lists.
    private func handleAutomationURL(_ url: URL) {
        guard normalLaunchStarted else {
            pendingAutomationURLs.append(url)
            return
        }
        dispatchAutomationURL(url)
    }

    private func drainPendingAutomationURLs() {
        guard !pendingAutomationURLs.isEmpty else { return }
        let queued = pendingAutomationURLs
        pendingAutomationURLs.removeAll()
        queued.forEach(dispatchAutomationURL)
    }

    private func dispatchAutomationURL(_ url: URL) {
        switch AutomationCommand.request(for: url) {
        case .success(.run(let action)):
            performShortcutAction(action)
        case .success(.listWindows), .success(.listScreens):
            break
        case .failure(let error):
            Logger(subsystem: "com.katikati.app", category: "automation")
                .error("\(error.message, privacy: .public) for \(url.absoluteString, privacy: .public)")
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Before every branch below, including the safe-launch early return: the MediaRemote helper is a
        // child process, and leaving it running is how a debug session ends with a `perl` orphan per launch.
        NowPlayingService.shared.stopHelper()
        let defaults = UserDefaults.standard
        if safeLaunch {
            if ownsSafeLaunchMarker { defaults.removeObject(forKey: Self.safeMarker) }
            return
        }
        safetyObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        privacyObservers.forEach { NotificationCenter.default.removeObserver($0) }
        defer {
            if defaults.string(forKey: Self.launchMarker) == launchToken {
                defaults.removeObject(forKey: Self.launchMarker)
            }
        }
        // Ribbon-only restore (RT-4): the strip parks columns off screen, so give those windows back
        // before the process goes. This used to hang off `suspendPanelsAndStores()`, which nothing
        // calls — the strip's windows stayed parked after a quit.
        TilingEngine.shared.restoreOnQuitIfNeeded()
        // Never leave a stashed window parked past the screen edge after a quit.
        WindowStashService.shared.restoreAll()
        // Give the system Dock back as the user had it before KatiKati hid it (next launch re-hides it).
        nativeDockPreferencesService.restoreOriginal()
        DisplayBrightness.shared.restoreAll()   // MD-5: never leave a display gamma-dimmed
        SystemResizeCursor.shared.reset()   // never leave the ▲▼ or a hidden pointer behind us
        SystemCursorHider.shared.show()
        trashSettingSubscription = nil
        TrashStateStore.shared.stop()
        TorrentEngine.shared.shutdown()   // never leave the aria2 child process behind
        edgeToggleHotKey?.stop()
        scrollReverserMonitor?.stop()
        scrollReverserMonitor = nil
        tearDownDesktopCanvas()
        DocumentUsageStore.shared.stop()
        permissionCoordinator?.terminationRequested()
        windowLiftAvoidanceController?.stop()
        // 私有空间进程一死 WindowServer 自会回收，这里只是不留垃圾空间。
        panelCoordinator?.overlaySpaceHost?.tearDown()
        runtime.stop()
    }

    // MARK: - 首次运行欢迎引导

    /// OB-1: the reveal was presented ahead of the Accessibility gate on this launch, so the
    /// recovery window is held back until the guide closes. Cleared on handover, and also on a
    /// Settings replay (which never arms it).
    private var defersPermissionWindowForFirstRun = false

    /// 首次运行的一次性引导：建议把系统 Dock 收起来。
    ///
    /// 只在 `startTaskbarRuntime()` 末尾调一次，也就是「权限已授、面板已建、任务条真的在跑」
    /// 的那一刻。临时副本（DMG 里双击运行的那份）永远走不到这里——它在
    /// `PermissionRecoveryMachine` 里只有 `showGuide` 一条效果——这是对的，那份副本
    /// 卸载就没了，不该教它配置系统。
    private func presentWelcomeGuideIfNeeded() {
        // Quiet start (General › “Launch hidden at login”): ordinary launches open nothing
        // (`StartupUIPolicy`). First-run setup is exempt — it shows exactly once.
        guard StartupUIPolicy.shouldPresentWelcomeGuide(
            isFirstRun: installLineage == .pristine,
            launchHidden: UserDefaults.standard.bool(forKey: StartupUIPolicy.launchHiddenKey)
        ) else { return }
        // 先用不需要 I/O 的两个条件挡一道，省掉绝大多数启动的那次异步读。
        guard !settingsStore.hasSeenWelcome else { return }

        let canWrite = nativeDockPreferencesService.isAvailable
        Task { @MainActor [weak self] in
            guard let self else { return }
            // A sandboxed copy can't read the pane either, so there is no round trip to make.
            let state = canWrite ? await self.nativeDockPreferencesService.currentAutohideState() : nil
            // 这一轮 await 期间用户可能已经从别处看过/改过了，所以重新读一遍标记。
            switch WelcomeGuideDecision.evaluate(
                hasSeenWelcome: self.settingsStore.hasSeenWelcome,
                canWriteDockPreferences: canWrite,
                dockAutohideEnabled: state?.enabled
            ) {
            case let .present(offersNativeDock):
                self.showWelcomeWindow(offersNativeDock: offersNativeDock)
            case .skipAndMarkSeen:
                // Nothing will appear (seen already, or the Dock is already auto-hidden). The
                // deferral must be released here too, or a fresh Mac with no Accessibility would
                // end up with *no* window at all — the one outcome worse than a checklist.
                self.settingsStore.setHasSeenWelcome(true)
                self.handOverToPermissionWindowIfNeeded()
            }
        }
    }

    /// `DOCK_PERMISSION_PROBE=<file>`: with the one pass already done, start the two paths that used to
    /// raise their own prompts — the camera mirror and the cleaning lock — record what they did, write
    /// the result and quit. The probe never answers or raises anything itself; it only observes.
    private func runPermissionProbeIfRequested() {
        guard let path = DebugSwitch.permissionProbe.value(), !path.isEmpty else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let cameraBefore = AVCaptureDevice.authorizationStatus(for: .video)
            let mirror = CameraMirrorService.shared
            PermissionBootstrap.trace("probe start cameraMirror")
            mirror.start()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            let cameraAfter = AVCaptureDevice.authorizationStatus(for: .video)
            let mirrorAvailability = String(describing: mirror.availability)
            let mirrorStarting = mirror.isStarting
            mirror.stop()
            PermissionBootstrap.trace("probe start cleaningLock")
            let listenBefore = CGPreflightListenEventAccess()
            let lockStarted = KeyGuardService.shared.startCleaningLock()
            try? await Task.sleep(nanoseconds: 800_000_000)
            let listenAfter = CGPreflightListenEventAccess()
            // The Login Item row's real action: register once, record what macOS says, then put the
            // login item back the way it was, so the probe leaves no trace on the owner's Mac.
            let loginBefore = SMAppService.mainApp.status.rawValue
            let loginBaseline = loginBefore
            var loginError = ""
            var loginAfterRegister = loginBaseline
            do {
                try SMAppService.mainApp.register()
                loginAfterRegister = SMAppService.mainApp.status.rawValue
            } catch {
                loginError = String(describing: error)
                loginAfterRegister = SMAppService.mainApp.status.rawValue
            }
            let loginRequiresApproval = SMAppService.mainApp.status == .requiresApproval
            // Put the login item back if the probe is what enabled it.
            if loginBefore != SMAppService.Status.enabled.rawValue {
                try? await SMAppService.mainApp.unregister()
            }
            let loginRestored = SMAppService.mainApp.status.rawValue
            let payload: [String: Any] = [
                "bootstrap": PermissionBootstrap.hasCompletedInitialRequest,
                "loginBefore": loginBefore,
                "loginBaseline": loginBaseline,
                "loginAfterRegister": loginAfterRegister,
                "loginRequiresApproval": loginRequiresApproval,
                "loginRestored": loginRestored,
                "loginError": loginError,
                "cameraBefore": String(describing: cameraBefore),
                "cameraAfter": String(describing: cameraAfter),
                "mirrorAvailability": mirrorAvailability,
                "mirrorStarting": mirrorStarting,
                "listenBefore": listenBefore,
                "listenAfter": listenAfter,
                "lockStarted": lockStarted
            ]
            let data = try? JSONSerialization.data(withJSONObject: payload,
                                                   options: [.prettyPrinted, .sortedKeys])
            try? data?.write(to: URL(fileURLWithPath: path))
            PermissionBootstrap.trace("probe written")
            NSApp.terminate(nil)
        }
    }

    /// - Parameter offersNativeDock: `nil` reads `NativeDockPreferencesService.isAvailable`. The
    ///   Settings replay passes nothing on purpose: replaying on a sandboxed copy should still show
    ///   the acts that work there.
    private func showWelcomeWindow(offersNativeDock: Bool? = nil) {
        if let welcomeWindow {
            welcomeWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let layoutContext = WelcomeGuideLayoutContext(
            initialMode: settingsStore.barLayoutMode,
            inputs: settingsStore.layoutThumbnailInputs,
            initialStyleID: settingsStore.currentDockStyle?.id ?? DockStyle.freshInstall.id,
            onPickStyle: { [weak self] style in
                self?.settingsStore.applyDockStyle(style, screenWidth: NSScreen.main?.frame.width ?? 1440)
            },
            initialTheme: settingsStore.themeMaterial,
            onPickTheme: { [weak self] theme in self?.settingsStore.setThemeMaterial(theme) },
            notchEnabled: settingsStore.notchIslandEnabled,
            onNotchToggle: { [weak self] on in self?.settingsStore.setNotchIslandEnabled(on) },
            // The grid reports what the bar draws and writes it back through `setBarSection`: the
            // strip's render order (slot layout plus the slot-less sections spliced from the widget
            // model). Reading `widgetLayout` alone showed Now Playing unchecked while its slot was on
            // the bar, and the four sections with no slot had no switch at all.
            initialVisibleSections: Set(DockModularityValidator.renderOrder(
                for: settingsStore.dockSlotLayout,
                mode: settingsStore.barLayoutMode,
                legacyOrder: settingsStore.widgetLayout.visibleOrder)),
            onToggleSection: { [weak self] section, on in
                self?.settingsStore.setBarSection(section, visible: on)
            },
            initialWings: settingsStore.dockWings,
            onPickWing: { [weak self] placement, preset in self?.settingsStore.setDockWing(preset, placement: placement) },
            // DP-8: the three-step guide writes these live too.
            initialPlacement: settingsStore.stripPlacementMap.global,
            onPickPlacement: { [weak self] placement in self?.settingsStore.setStripPlacement(placement) },
            initialCitySelection: weatherService.selection,
            searchCities: { [weak self] query in await self?.weatherService.searchCities(query) ?? [] },
            onAddCity: { [weak self] city in _ = self?.weatherService.addCity(city) },
            onPickCity: { [weak self] selection in self?.weatherService.select(selection) },
            notificationsAuthorized: {
                let settings = await UNUserNotificationCenter.current().notificationSettings()
                return settings.authorizationStatus == .authorized
            },
            aiTrackingEnabled: settingsStore.dockSlotLayout.visibleItems.contains(.aiTracking),
            onSetAITracking: { [weak self] on in self?.settingsStore.setDockSlotItem(.aiTracking, hidden: !on) },
            launcherDoubleTap: settingsStore.shortcutBindings[.launcher] == .doubleTap(.leftCommand)
                || settingsStore.shortcutBindings[.launcher] == .doubleTap(.rightCommand),
            onSetLauncherDoubleTap: { [weak self] (on: Bool) in
                self?.settingsStore.setShortcut(
                    .launcher,
                    on ? .doubleTap(.leftCommand) : .chord(.optionShiftSpace))
            },
            clipboardToastEnabled: ClipboardToastDefaults.isEnabled(),
            onSetClipboardToast: { on in UserDefaults.standard.set(on, forKey: ClipboardMonitor.notchToastKey) },
            initialAppIconPreset: settingsStore.appIconPreset,
            onPickAppIconPreset: { [weak self] preset in self?.settingsStore.setAppIconPreset(preset) },
            initialTrailingCapsule: settingsStore.dockSlotLayout.trailingCapsule,
            onPickTrailingCapsule: { [weak self] item in self?.settingsStore.setTrailingCapsule(item) },
            initialStarterAppGroup: !DockAppGroupStore.shared.groups.isEmpty,
            onToggleStarterAppGroup: { on in
                if on, DockAppGroupStore.shared.groups.isEmpty {
                    DockAppGroupStore.shared.createGroup(
                        name: String(localized: "Productivity"),
                        appIDs: ["com.apple.Safari", "com.apple.Notes", "com.apple.mail"]
                    )
                }
            }
        )
        let content = WelcomeGuideWindowContent(
            layout: layoutContext,
            onApply: { [weak self] selection in self?.applyWelcomeSelection(selection) },
            onDismiss: { [weak self] in self?.dismissWelcomeGuide() },
            offersNativeDock: offersNativeDock ?? nativeDockPreferencesService.isAvailable,
            startAt: DebugSwitch.welcomeStep.value().flatMap(WelcomeGuideStep.named)
        )
        let hosting = WelcomeGuideView.pinnedHostingView(content)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WelcomeGuideView.contentSize),
            // 和权限引导不同，这一扇**可关**：权限没授时 app 根本不能用，那扇窗关掉没有意义；
            // 这一扇只是个建议，用户有权直接叉掉（叉掉等同「以后再说」，见 windowWillClose）。
            // OB-2: borderless glass — the content draws its own rounded edge over the ambient stage.
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = Self.localizedDisplayName
        window.titleVisibility = NSWindow.TitleVisibility.hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        // The hosting view is **not** the window's content view: SwiftUI's `NSHostingView` grows the
        // window from `windowDidLayout` (`updateAnimatedWindowSize`) to fit the root's ideal height —
        // the root asks for 640, SwiftUI builds a 640+32 titlebar frame, and it re-applies that after
        // every correction, so no amount of re-pinning wins. A plain container as content view keeps
        // SwiftUI out of the window's geometry; the hosting view just fills the container.
        let container = NSView(frame: NSRect(origin: .zero, size: WelcomeGuideView.contentSize))
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = container.bounds
        container.addSubview(hosting)
        window.contentView = container
        hosting.sizingOptions = []
        // The hosting view is already pinned by `pinnedHostingView` (no sizing vote, no safe-area
        // inset); pin the window's **frame** too, so nothing downstream — a future act, a stray
        // `.frame` — can reshape the panel either. Frame-based on purpose: content-based min/max let
        // AppKit add the titlebar on top and the panel became 720x672 in the live run.
        WelcomeGuideView.pinPanelWindow(window)
        // **No `setContentSize` here.** It records a *content* size, and the first time a titled window
        // is shown AppKit turns that into a frame of content + 32 pt titlebar — the panel opened at
        // 720x640 and was 720x672 two seconds later in the live run. Geometry comes from `setFrame`
        // alone, in frame space, which `.fullSizeContentView` makes identical to the content box.
        window.delegate = self
        welcomeWindow = window

        // OB-2: the window is a fixed size, so there is nothing to measure. The old probe solved the
        // taller step once and froze that height for the window's life — which is what forced every
        // act to be the same height and made `comeBackNote` fade instead of collapse.
        //
        // Size first, then position. `center()` reads the window's *current* frame, so calling it
        // before the real content size has landed centres a placeholder and leaves the panel
        // drifting upward by half the difference. Centring is computed against `visibleFrame` so the
        // panel sits in the usable area rather than in the middle of the physical display.
        // `.fullSizeContentView`: the frame *is* the content box, so no `frameRect(forContentRect:)`
        // titlebar addition here either.
        let frameSize = WelcomeGuideView.contentSize
        let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        let panelFrame = WelcomeGuideView.centeredFrame(in: visibleFrame, frameSize: frameSize)
        window.setFrame(panelFrame, display: true)
        window.makeKeyAndOrderFront(nil)
        // Re-assert once the window is actually on screen: SwiftUI can still move a panel after it has
        // been ordered front, and the fixed size is a promise this panel keeps.
        DispatchQueue.main.async { [weak window] in
            guard let window else { return }
            if window.frame != panelFrame { window.setFrame(panelFrame, display: true) }
        }
        // 钨极此刻是 accessory app，不主动 activate 的话这扇窗会被压在前台应用后面，
        // 和 2026-07-29 那次「检查更新看起来失效」是同一个坑。
        // 注意**不要**顺手改成 .regular——那会让程序坞里冒出一个钨极图标，
        // 正好和这扇窗要讲的事情自相矛盾。
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 「应用推荐设置」：按用户勾了哪几条写系统 Dock 偏好。隐藏那一档是自动隐藏 + 不唤醒
    /// （owner 2026-08-20 定的推荐档位）。
    ///
    /// 走 `applyNativeDock(recommendations:)` 这个唯一写入口，四象限回读和镜像同步都是白拿的；
    /// 别在这里另起一条 defaults 写入。三条合成一次 `killall Dock`，屏幕只闪一次。
    private func applyWelcomeSelection(_ selection: WelcomeGuideSelection) {
        settingsStore.setHasSeenWelcome(true)
        closeWelcomeWindow()

        let recommendations = selection.recommendations(hideDelay: AppSettingsStore.neverWakeDelay)
        // 一条都没勾时按钮本就置灰，这是兜底：什么都不写，也就不该重启 Dock 让屏幕白闪一下。
        guard !recommendations.isEmpty else { return }

        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.settingsCoordinator.applyNativeDock(
                recommendations: recommendations
            )
            guard let error = outcome.error else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn’t Change Dock Settings")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// 「以后再说」，以及直接叉掉窗口。**照样记成已看过**——不再骚扰；
    /// 想改的人走状态栏菜单里那条系统 Dock 滑杆。
    private func dismissWelcomeGuide() {
        settingsStore.setHasSeenWelcome(true)
        closeWelcomeWindow()
    }

    private func closeWelcomeWindow() {
        guard let window = welcomeWindow else { return }
        welcomeWindow = nil
        window.delegate = nil
        // Order matters on teardown: the hosting view goes first, so the ambient stage's animations
        // stop with it and the closed window keeps no display-list work alive.
        window.contentView = nil
        window.orderOut(nil)
        window.close()
        handOverToPermissionWindowIfNeeded()
    }

    /// OB-1: the reveal runs ahead of the Accessibility gate on a pristine install, so closing it
    /// has to hand the stage back. Skipping the guide with no grant must never leave the taskbar in
    /// limited mode with no window explaining where the permission lives.
    private func handOverToPermissionWindowIfNeeded() {
        let shouldHandOver = WelcomeGuideHandover.shouldPresentRecoveryWindow(
            isFirstRunDeferred: defersPermissionWindowForFirstRun,
            isTrusted: permissionService.hasRequiredPermissions(),
            hasPresentation: permissionCoordinator?.presentation != nil
        )
        defersPermissionWindowForFirstRun = false
        guard shouldHandOver else { return }
        showPermissionWindow()
    }

    /// 引导窗口。文案长度随状态变化很大（排障区展开时几乎翻倍），
    /// 所以宽度固定、高度跟着内容走，并以当前屏幕可视高度封顶。
    private func showPermissionWindow() {
        guard let coordinator = permissionCoordinator else { return }
        // OB-1: the first-run reveal is on screen. The Accessibility window follows it, not the
        // other way round — `handOverToPermissionWindowIfNeeded()` raises it when the guide closes.
        guard !defersPermissionWindowForFirstRun else { return }
        if let permissionWindow {
            resizePermissionWindowToFit()
            permissionWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(rootView: PermissionOnboardingWindowContent(coordinator: coordinator))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: PermissionOnboardingView.contentWidth, height: 260),
            styleMask: [.titled, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = Self.localizedDisplayName
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        permissionWindow = window
        permissionHostingView = hosting
        resizePermissionWindowToFit()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func resizePermissionWindowToFit() {
        guard let window = permissionWindow, let coordinator = permissionCoordinator else { return }

        // 用一次性探针量「不加滚动时的自然高度」：真正的根视图外面套了 ScrollView，
        // 它自己的 fittingSize 量不出内容有多高。
        let probe = NSHostingView(rootView: PermissionOnboardingView(coordinator: coordinator))
        probe.setFrameSize(NSSize(width: PermissionOnboardingView.contentWidth, height: 0))
        probe.layoutSubtreeIfNeeded()
        let natural = probe.fittingSize.height

        let available = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let height = max(200, min(natural, available - 80))
        let size = NSSize(width: PermissionOnboardingView.contentWidth, height: height)
        guard window.contentView?.frame.size != size else { return }

        let before = window.frame
        window.setContentSize(size)
        // 保持视觉中心不动，别让窗口在文案变长时往下窜。
        let after = window.frame
        window.setFrameOrigin(NSPoint(
            x: before.midX - after.width / 2,
            y: before.midY - after.height / 2
        ))
    }

    private func closePermissionWindow() {
        permissionWindow?.orderOut(nil)
        permissionWindow?.close()
        permissionWindow = nil
        permissionHostingView = nil
    }

    private func startTaskbarRuntime() {
        // 系统 Dock 钉住的应用（Phase 42）：读在**建条之前**——`stripOrderStore` 这时才会初始化，
        // 而它初始化时就把名次名单读走了，晚读的 id 第一帧落不到启动器组里。
        // shortcut: 只在任务条运行期起步时读一次，运行中在系统 Dock 里新钉的应用要下次启动才出现。
        keptAppStore.adoptDockPins(NativeDockPinnedApps.read())
        appMembershipController.reconcileInvalidMemberships()
        runningApplicationStore.start()
        runtime.start()
        windowSwitcher.start()
        windowDrawer.start()
        windowStrip.start()
        windowBorder.start()
        layoutRestore.start()
        TilingEngine.shared.start(snapshotStream: runtime.$snapshot, initialSnapshot: runtime.snapshot)
        menuBarSystem.start()
        driveMenuBar.start()

        // Auto tier of the messaging list: register an app only when it both matches the
        // whitelist / social-networking category **and** currently has an identifiable main
        // window, then seed kept on first registration (default-keep). Kept no longer excludes
        // messaging, so there is no kept filter.
        //
        // The window snapshot is combined in because the capability gate needs titles — the
        // process store alone cannot tell whether the zone can represent the app. Registration
        // is once-and-for-all (see `MessagingAppStore.autoRegister`), so the "identifiable right
        // now" reading is only ever consumed for apps not yet in the list; existing members are
        // never re-tested and therefore never flap out of the zone.
        messagingAutoRegisterSubscription = runningApplicationStore.$runningBundleIDs
            .combineLatest(runtime.$snapshot)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] running, snapshot in
                guard let self else { return }
                let identifiable = MessagingZoneAdmission.mainWindowIdentifiableBundleIDs(
                    windows: StripItem.items(from: snapshot).map {
                        .init(bundleID: $0.bundleIdentifier ?? "",
                              title: $0.title,
                              isAppLevelFallback: $0.isAppLevelFallback)
                    },
                    titleMatchesAppName: { title, bundleID in
                        AppDisplayNameResolver.titleMatchesAppName(title, bundleID: bundleID)
                    }
                )
                self.appMembershipController.autoRegisterMessaging(
                    runningBundleIDs: running,
                    mainWindowIdentifiableBundleIDs: identifiable
                )
            }

        // 角标读取范围 = 消息应用**身份** ∩ 在跑 − 抽屉（2026-08-23 起不再要求在消息区里：
        // 信息 / Slack 这类进不了区的单窗口应用，红点画在它们常规区的卡上）。名单或在跑集合
        // 一变就推给 BadgeStore：可读集为空时它每 tick 零 AX 流量；集合变化触发重走 Dock 树，
        // 「消息应用刚启动、新磁贴上出角标」靠这条在 ~1s 内补上。订阅先于 badgeStore.start()，
        // 首次读取前上下文已就位（@Published 订阅即发当前值）。
        // `isMessagingApp` 回读 store：这里有 receive(on:) 异步派发，发布早已完成，读到的是新值。
        badgeContextSubscription = Publishers.CombineLatest4(
            messagingStore.$bundleIDs,
            drawerStore.$bundleIDs,
            runningApplicationStore.$runningBundleIDs,
            IconStudioController.shared.$state
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, drawer, running, studioState in
            guard let self else { return }
            let messaging = AppMembershipProjection.badgeEligibleIDs(
                isMessagingApp: { self.messagingStore.isMessagingApp($0) },
                drawerIDs: drawer,
                runningIDs: running
            )
            let drawerSet = Set(drawer)
            let studioIDs = studioState.badgeEligibleBundleIDs.filter { running.contains($0) && !drawerSet.contains($0) }
            self.badgeStore.updateMessagingContext(
                visibleMessagingIDs: Array(Set(messaging).union(studioIDs)).sorted(),
                runningBundleIDs: running
            )
        }

        // The drawer pop shows the stashed apps beside its files and folders. `DrawerStore` stays the
        // authority for which apps are stashed (strip exclusion, drag conversion); the pop mirrors it.
        popAppsSubscription = drawerStore.$bundleIDs
            .receive(on: DispatchQueue.main)
            .sink { ids in PopStore.shared.syncApps(drawerBundleIDs: ids) }

        let coordinator = TaskbarScreenOrchestrator(
            runtime: runtime,
            drawerStore: drawerStore,
            messagingStore: messagingStore,
            badgeStore: badgeStore,
            weatherService: weatherService,
            stripOrderStore: stripOrderStore,
            drawerOrderStore: drawerOrderStore,
            settingsStore: settingsStore,
            pinnedFolderStore: pinnedFolderStore,
            folderCoverStore: folderCoverStore,
            shelfStore: shelfStore,
            keptAppStore: keptAppStore,
            runningApplicationStore: runningApplicationStore,
            appMembershipController: appMembershipController,
            displayTopologyStore: displayTopologyStore
        )
        panelCoordinator = coordinator
        let dockFrame: (NSScreen) -> CGRect? = { [weak self] screen in
            guard let self, !self.settingsStore.edgeAutoHideEnabled else { return nil }
            return self.dockStrip(for: screen)
        }
        TilingEngine.shared.dockFrame = dockFrame
        WindowSnapService.dockFrame = dockFrame
        wireWidgetPlacement()
        runtime.onToggleDrawer = { [weak coordinator] in coordinator?.toggleDrawer() }
        runtime.onToggleLauncher = { [weak self] in self?.launcherPanel.toggle() }
        dictionaryPanel.utilityConfigProvider = { [weak self] in self?.settingsStore.dockUtilities ?? .default }
        dictionaryPanel.stripPlacementProvider = { [weak self] in self?.settingsStore.stripPlacement(forDisplay: nil) ?? .bottom }
        dictionaryPanel.usesLiquidGlassProvider = { [weak coordinator] in coordinator?.units().first?.coordinator.usesLiquidGlass ?? false }
        terminalPanel.utilityConfigProvider = { [weak self] in self?.settingsStore.dockUtilities ?? .default }
        terminalPanel.stripPlacementProvider = { [weak self] in self?.settingsStore.stripPlacement(forDisplay: nil) ?? .bottom }
        terminalPanel.usesLiquidGlassProvider = { [weak coordinator] in coordinator?.units().first?.coordinator.usesLiquidGlass ?? false }
        runtime.onToggleTranslate = { [weak self] in self?.translationTool.toggle() }
        runtime.onToggleDictionary = { [weak self] anchor in
            self?.dictionaryPanel.toggle(anchorRect: anchor ?? self?.liveUtilityAnchorRect("utility-dictionary"))
        }
        runtime.onToggleTerminal = { [weak self] anchor in
            self?.terminalPanel.toggle(anchorRect: anchor ?? self?.liveUtilityAnchorRect("utility-terminal"))
        }
        runtime.onToggleControlCenter = { [weak self] in self?.controlCenterPanel.toggle() }
        runtime.onToggleKeepAwake = {
            let engine = QuickToggleEngine.shared
            engine.setKeepAwake(!engine.keepAwakeOn)
            return engine.keepAwakeOn
        }
        runtime.isKeepAwakeOn = { QuickToggleEngine.shared.keepAwakeOn }
        // Menu height slider ↔ every bar's grip-drag transaction. Weak: the orchestrator is
        // dropped on permission loss.
        settingsCoordinator.taskbarHeightSessionHandler = { [weak coordinator] editing in
            coordinator?.setSettingsHeightSessionActive(editing)
        }
        settingsCoordinator.taskbarHeightUpdateHandler = { [weak coordinator] in
            coordinator?.commitSettingsPanelHeight()
        }
        coordinator.onAddFolder = { [weak self] in self?.presentAddPinnedFolderPanel() }
        // 右键任务条 / 胶囊弹钨极菜单。走到这里说明已授权且不是临时副本，
        // 状态栏菜单必然已经建好（`applicationDidFinishLaunching` 的非临时分支），
        // 不存在"凭空造出一个状态栏图标"的问题。
        coordinator.onRequestTaskbarMenu = { [weak self] event, view in
            self?.statusMenuController.popUpFromTaskbar(with: event, in: view)
        }
        coordinator.onAccessoryWillOpen = { [weak self] kind in
            guard kind == .drawer || kind == .popup else { return }
            self?.launcherPanel.dismiss()
            self?.controlCenterPanel.hide()
            WidgetPanelController.weather.close()
            WidgetPanelController.calendar.close()
        }
        WidgetPanelController.onAnyWillOpen = { [weak self] in
            self?.launcherPanel.dismiss()
            self?.controlCenterPanel.hide()
            self?.panelCoordinator?.closeAllDrawersAndPopups()
        }
        coordinator.start()
        let windowLiftAvoidanceController = WindowLiftAvoidanceController(host: coordinator)
        self.windowLiftAvoidanceController = windowLiftAvoidanceController
        // 避让默认关，起步先把持久化的开关状态灌进去；start() 自己认这个标志位，
        // 没勾选时它直接空转返回，两个定时器（空闲 1 Hz / 会话期 5 Hz 的全局扫描，
        // 以及 20 Hz tracked probe）都不会起来。
        windowLiftAvoidanceController.setEnabledBySetting(settingsStore.windowLiftEnabled)
        windowLiftAvoidanceController.start()
        // sink 用闭包参数里的新值：@Published 在赋值完成前发布，此刻回读 store 是旧值。
        // 走 self?.windowLiftAvoidanceController 而不是强捕获控制器——权限恢复路径会把它置 nil。
        windowLiftSettingSubscription = settingsStore.$windowLiftEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.windowLiftAvoidanceController?.setEnabledBySetting(enabled)
            }
        // 最常用文件的计数账本：目录监视 + 激活重采样都挂在任务条运行期。
        DocumentUsageStore.shared.start()
        TrashStateStore.shared.setEnabled(settingsStore.showTrash)
        TrashStateStore.shared.start(revealOpenedWindow: TrashStateStore.revealTrashWindow(runtime: runtime))
        trashSettingSubscription = settingsStore.$showTrash
            .removeDuplicates()
            .sink { enabled in TrashStateStore.shared.setEnabled(enabled) }
        // 反转滚轮同款接线。sink 用闭包参数里的新值，不回读 store（@Published 在赋值前发布）。
        applyScrollReverser(enabled: settingsStore.scrollReverserEnabled)
        scrollReverserSettingSubscription = settingsStore.$scrollReverserEnabled
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.applyScrollReverser(enabled: enabled)
            }
        badgeStore.start()
        // 任务条真的起来了才谈得上「建议怎么配」。放在这里而不是启动那一刻，是因为
        // 用户得先看见任务条长什么样，那句「它俩都在屏幕底边会互相遮挡」才有所指。
        applyDockIconPreference()
        presentWelcomeGuideIfNeeded()
        // Live-check aid: present the guide even on an install the first-run gates skip, so the one
        // permission pass can be observed deterministically. Unset in normal use.
        if DebugSwitch.welcomeGuide.isEnabled() { showWelcomeWindow() }
        runPermissionProbeIfRequested()
        runCheatSheetLiveCheckIfRequested()
        nativeDockPreferencesService.scheduleReapplyDesiredIfNeeded()
        syncDesktopCanvasState()
        desktopDefaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let shouldRun = DesktopCanvasConfig.isFeatureEnabled() && self.panelCoordinator != nil
                if shouldRun != (self.desktopCanvasCoordinator != nil) {
                    self.syncDesktopCanvasState()
                }
            }
        }
        // 探针结论（2026-07-06,阶段0探针3）：访达窗口 AX 属性表虽列有 AXDocument 但恒无值
        // （kAXErrorNoValue），AXProxy/AXTitleUIElement 也只有文件夹名无路径——「拖任务条访达
        // 窗口图标固定文件夹」不可行,已按预案砍掉,拖入固定区只走真实文件 URL（系统拖放）。
    }

    // MARK: - Cheat sheet live check

    /// Live-check aid (`DOCK_CHEAT_SHEET_CHECK=<file>`): exercises the three entry points the product
    /// offers — `.showCheatSheet` through `ShortcutService.onAction`, the Commands settings card's
    /// button, and the notch Tools button — records what the one overlay did, then quits. The two
    /// buttons call the same `toggle(pinned:)` the card and the notch call. Unset in normal use.
    private func runCheatSheetLiveCheckIfRequested() {
        guard let path = DebugSwitch.cheatSheetCheck.value(), !path.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self else { return }
            let report = self.cheatSheetLiveCheckReport()
            try? report.write(toFile: path, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    private func cheatSheetLiveCheckReport() -> String {
        let service = ShortcutCheatSheetService.shared
        var lines = ["# shortcut cheat sheet live check", ""]
        var windows: [Int] = []
        var failures: [String] = []

        func observe(_ entry: String) {
            let items = service.categories.flatMap(\.items)
            let katikati = service.categories.first { $0.title == "KatiKati" }?.items ?? []
            if let number = service.overlayWindowNumber { windows.append(number) }
            lines.append("""
            [\(entry)]
              visible=\(service.isVisible) pinned=\(service.isPinned) onScreen=\(service.isOverlayOnScreen) window=\(service.overlayWindowNumber.map(String.init) ?? "none")
              app=\(service.appName.isEmpty ? "(none)" : service.appName)
              categories=\(service.categories.map(\.title).joined(separator: " | "))
              items=\(items.count) katikati=\(katikati.count)
              katikatiIds=\(katikati.map(\.id).joined(separator: ","))
            """)
            if !service.isVisible { failures.append("\(entry): overlay not visible") }
            if !service.isOverlayOnScreen { failures.append("\(entry): no panel on screen") }
            if !service.isPinned { failures.append("\(entry): overlay not pinned") }
            if katikati.isEmpty { failures.append("\(entry): no KatiKati bindings listed") }
        }

        let expected = Set(settingsStore.shortcutBindings.filter { $0.value != .off }.keys.map { "katikati.\($0.rawValue)" })
        lines.append("storeBindings=\(expected.count)")

        // A. the shortcut: the exact closure Carbon invokes for `.showCheatSheet`.
        service.hide()
        shortcutService.onAction(.showCheatSheet)
        observe("shortcut(.showCheatSheet)")

        // Repeating it closes that panel instead of stacking a second one.
        shortcutService.onAction(.showCheatSheet)
        lines.append("")
        lines.append("[shortcut again] visible=\(service.isVisible) onScreen=\(service.isOverlayOnScreen)")
        if service.isVisible { failures.append("the shortcut twice did not close the overlay") }

        // B. Commands settings card: the button's action.
        service.hide()
        ShortcutCheatSheetService.shared.toggle(pinned: true)
        observe("settingsButton")

        // C. notch Tools: literally the same call.
        service.hide()
        ShortcutCheatSheetService.shared.toggle(pinned: true)
        observe("notchToolsButton")

        let katikati = service.categories.first { $0.title == "KatiKati" }?.items ?? []
        let listed = Set(katikati.map(\.id))
        lines.append("")
        lines.append("bindingsMatchStore=\(listed == expected)")
        if listed != expected { failures.append("KatiKati category \(listed.count) rows does not match the \(expected.count) live bindings") }

        if let commandBar = katikati.first(where: { $0.id == "katikati.commandBar" }) {
            service.searchQuery = commandBar.title
            let byName = ShortcutCheatSheetBuilder.filter(categories: service.categories, query: service.searchQuery, requiredModifiers: [])
            let names = byName.flatMap(\.items).map(\.id)
            lines.append("[filter name=\(commandBar.title)] categories=\(byName.map(\.title).joined(separator: " | ")) ids=\(names.joined(separator: ","))")
            if !names.contains(commandBar.id) { failures.append("a KatiKati row did not survive its own name filter") }

            let optionOnly = ShortcutCheatSheetBuilder.filter(categories: service.categories, query: "", requiredModifiers: [.option])
                .flatMap(\.items).map(\.id)
            let commandOnly = ShortcutCheatSheetBuilder.filter(categories: service.categories, query: "", requiredModifiers: [.command])
                .flatMap(\.items).map(\.id)
            lines.append("[filter ⌥] ids=\(optionOnly.joined(separator: ","))")
            lines.append("[filter ⌘] ids=\(commandOnly.joined(separator: ","))")
            if !optionOnly.contains(commandBar.id) { failures.append("the ⌥ filter dropped the ⌥Space binding") }
            if commandOnly.contains(commandBar.id) { failures.append("the ⌘ filter kept the ⌥Space binding") }
        } else {
            failures.append("no live KatiKati binding for commandBar")
        }
        service.searchQuery = ""

        if Set(windows).count != 1 {
            failures.append("entry points used \(Set(windows).count) overlay windows: \(windows)")
        }
        lines.append("overlayWindows=\(windows)")
        lines.append("")
        lines.append(failures.isEmpty ? "RESULT: PASS" : "RESULT: FAIL")
        lines.append(contentsOf: failures.map { " - \($0)" })
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Widget placement (shared with Wijeti)

    /// Dock II's strip on one display, shadow inset, exactly as the tiling engine knows it.
    private func dockStrip(for screen: NSScreen) -> CGRect? {
        guard let coordinator = panelCoordinator else { return nil }
        let frames = coordinator.units().map(\.coordinator.dockVisibleFrame)
            .filter { $0 != .zero && $0.intersects(screen.frame) }
        return frames.first.map { frames.dropFirst().reduce($0) { $0.union($1) } }
    }

    /// Every display that has a bar, as a bridge band. Published even while edge auto-hide hides
    /// the bar, marked `autoHide` so neither app reserves space it is not using.
    private func dockBands() -> [DockBand] {
        let autoHide = settingsStore.edgeAutoHideEnabled
        return NSScreen.screens.compactMap { screen in
            guard let strip = dockStrip(for: screen) else { return nil }
            return DesktopDockClearance.band(
                frame: strip,
                displayUUID: WijetiBridgeService.displayUUID(for: screen),
                screenFrame: screen.frame,
                autoHide: autoHide
            )
        }
    }

    /// Wires the one source of dock geometry into the bridge (Wijeti reads it) and into the desktop
    /// canvas (the boxes are laid out on it), so both apps share a single answer. Safe to call
    /// again when the canvas coordinator is recreated; the observation is installed once.
    /// SideDeck, edge bar and visible desktop folder box rects for the bridge clearance list.
    private func clearanceBands() -> [ClearanceBand] {
        var bands: [ClearanceBand] = []
        if let band = windowDrawer.clearanceBand() { bands.append(band) }
        bands += panelCoordinator?.edgeBarClearanceBands() ?? []
        bands += desktopCanvasCoordinator?.activeBoxClearanceBands() ?? []
        return bands
    }

    private func wireWidgetPlacement() {
        WijetiBridgeService.shared.dockBandProvider = { [weak self] in self?.dockBands() ?? [] }
        WijetiBridgeService.shared.clearanceBandProvider = { [weak self] in self?.clearanceBands() ?? [] }
        WijetiBridgeService.shared.weatherPreferenceProvider = { WijetiBridgeService.liveWeatherPreferences() }
        WijetiBridgeService.shared.layoutProvider = {
            let defaults = UserDefaults.standard
            return WidgetLayoutPublication(
                dockClearance: DesktopDockClearance.policy(defaults: defaults).rawValue,
                overlap: DesktopDockClearance.overlap(defaults: defaults).rawValue
            )
        }
        desktopCanvasCoordinator?.dockBandsProvider = { WijetiBridgeService.shared.dockBandsForPlacement() }
        desktopCanvasCoordinator?.dockClearanceProvider = { DesktopDockClearance.policy() }
        windowDrawer.dockObstaclesProvider = { [weak self] screen in
            self?.sideDeckDockObstacles(for: screen) ?? []
        }

        guard !placementWired else { return }
        placementWired = true
        // The bar's size, position and edge all arrive through the settings store; a 0.4 s debounce
        // coalesces the burst a resize produces into one re-lay.
        placementSubscription = settingsStore.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshWidgetPlacement() }
            }
        placementScreenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWidgetPlacement() }
        }
        refreshWidgetPlacement()
    }

    /// Republish the dock geometry and re-lay the boxes when it actually changed. Called when Dock
    /// II moves or resizes, the display set changes, or the user flips a placement policy.
    func refreshWidgetPlacement() {
        let signature = placementSignature()
        let changed = signature != lastPlacementSignature
        lastPlacementSignature = signature
        if changed { desktopCanvasCoordinator?.reapplyPlacementPolicy() }
        windowDrawer.reclampFrame()
        WijetiBridgeService.shared.publishLive()
    }

    /// Combines macOS Dock (via `com.apple.dock` + `visibleFrame`) and KatiKati Dock (`dockStrip`) into
    /// obstacles so SideDeck clears both Docks, their magnification zones, and auto-hide reveal lanes.
    private func sideDeckDockObstacles(for screen: NSScreen) -> [SideDeckConfig.DockObstacle] {
        var obstacles: [SideDeckConfig.DockObstacle] = []

        // 1. macOS Dock
        let dockDefaults = UserDefaults(suiteName: "com.apple.dock")
        let orientation = dockDefaults?.string(forKey: "orientation") ?? "bottom"
        let macAutoHide = dockDefaults?.bool(forKey: "autohide") ?? false
        let macMagnify = dockDefaults?.bool(forKey: "magnification") ?? false
        let macMagPad: CGFloat = macMagnify ? 12 : 0
        let sf = screen.frame
        let vf = screen.visibleFrame
        switch orientation {
        case "left":
            let w = max(0, vf.minX - sf.minX)
            let rect = CGRect(x: sf.minX, y: sf.minY, width: w, height: sf.height)
            obstacles.append(.init(edge: .left, frame: rect, magnificationPad: macMagPad, autoHide: macAutoHide))
        case "right":
            let w = max(0, sf.maxX - vf.maxX)
            let rect = CGRect(x: vf.maxX, y: sf.minY, width: w, height: sf.height)
            obstacles.append(.init(edge: .right, frame: rect, magnificationPad: macMagPad, autoHide: macAutoHide))
        default:
            let h = max(0, vf.minY - sf.minY)
            let rect = CGRect(x: sf.minX, y: sf.minY, width: sf.width, height: h)
            obstacles.append(.init(edge: .bottom, frame: rect, magnificationPad: macMagPad, autoHide: macAutoHide))
        }

        // 2. KatiKati Dock
        let uuid = WijetiBridgeService.displayUUID(for: screen)
        let placement = settingsStore.stripPlacement(forDisplay: uuid)
        let kkAutoHide = settingsStore.edgeAutoHideEnabled
        if let strip = dockStrip(for: screen) {
            let kkEdge: SideDeckConfig.DockObstacle.Edge = switch placement {
            case .bottom: .bottom
            case .left: .left
            case .right: .right
            }
            obstacles.append(.init(edge: kkEdge, frame: strip, magnificationPad: 12, autoHide: kkAutoHide))
        }

        return obstacles
    }

    /// Everything the layout depends on, in one string: cheap way to skip a reflow on an unrelated
    /// settings change (a theme tweak must not reposition the user's boxes).
    private func placementSignature() -> String {
        let defaults = UserDefaults.standard
        let bands = dockBands().map {
            "\($0.displayUUID):\($0.rect.x),\($0.rect.y),\($0.rect.width),\($0.rect.height):\($0.autoHide)"
        }
        return (bands + [
            DesktopDockClearance.policy(defaults: defaults).rawValue,
            DesktopDockClearance.overlap(defaults: defaults).rawValue,
        ]).joined(separator: "|")
    }

    /// Settings › Desktop Layout: one call for both rows, so the reflow and the republish always
    /// happen together and the peer never reads a policy the boxes are not running.
    func applyPlacementPolicy(dockClearance raw: String, overlap overlapRaw: String, announce: Bool) {
        let outcome = DesktopPlacementSwitch(defaults: .standard)
            .apply(dockClearance: raw, overlap: overlapRaw)
        if announce {
            // The forced modes are warned about as well as labelled: a toast the moment the switch
            // flips, carrying the one copy the warning enum owns.
            DesktopPlacementToast.present(outcome.warnings) { [shortcutToast] copy, symbol, seconds in
                shortcutToast.show(copy, symbol: symbol, seconds: seconds)
            }
        }
        refreshWidgetPlacement()
        NSLog(
            "desktop placement: policy=%@ overlap=%@ bands=%d work=%@ warnings=%@",
            outcome.publication.dockClearance,
            outcome.publication.overlap,
            dockBands().count,
            NSScreen.screens.map {
                let area = desktopCanvasCoordinator?.workArea(for: $0) ?? $0.visibleFrame
                return "\(Int(area.width))x\(Int(area.height))"
            }.joined(separator: ","),
            outcome.warnings.map(\.copy).joined(separator: ",")
        )
    }

    func syncDesktopCanvasState() {
        let shouldRun = DesktopCanvasConfig.isFeatureEnabled() && panelCoordinator != nil
        if shouldRun {
            if desktopCanvasCoordinator == nil {
                let coordinator = DesktopCanvasCoordinator(
                    settingsStore: settingsStore,
                    displayTopologyStore: displayTopologyStore
                )
                coordinator.start()
                desktopCanvasCoordinator = coordinator
                DesktopCanvasManager.shared.setActive(coordinator)
                wireWidgetPlacement()
                // A wijeti:// link that launched the app waited for exactly this moment.
                drainPendingWijetiURLs()
            }
        } else if let existing = desktopCanvasCoordinator {
            existing.tearDown()
            desktopCanvasCoordinator = nil
            DesktopCanvasManager.shared.setActive(nil)
        }
    }

    private func tearDownDesktopCanvas() {
        if let obs = desktopDefaultsObserver {
            NotificationCenter.default.removeObserver(obs)
            desktopDefaultsObserver = nil
        }
        desktopCanvasCoordinator?.flushNow()
        desktopCanvasCoordinator?.tearDown()
        desktopCanvasCoordinator = nil
        DesktopCanvasManager.shared.setActive(nil)
    }

    func setDesktopCanvasEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: DesktopCanvasConfig.enabledKey)
        syncDesktopCanvasState()
    }

    func addDesktopFolderBox() {
        setDesktopCanvasEnabled(true)
        desktopCanvasCoordinator?.presentAddFolderBoxPanel()
    }

    func createDesktopStarterInboxBox() {
        setDesktopCanvasEnabled(true)
        desktopCanvasCoordinator?.createStarterInboxBox()
    }

    func toggleDesktopQuickReveal() { desktopCanvasCoordinator?.toggleQuickReveal() }
    func toggleDesktopHideAll() { desktopCanvasCoordinator?.toggleHideAll() }
    func presentDesktopAutoOrganize() {
        setDesktopCanvasEnabled(true)
        desktopCanvasCoordinator?.presentAutoOrganizeSheet()
    }
    func openDesktopBoxesSettings() { openSettings(selecting: .desktop) }

    /// Settings › Fixed Space Order (54d): the Dock's own `mru-spaces` state, nil when unreadable.
    func fixedSpaceOrderState() async -> Bool? {
        await nativeDockPreferencesService.fixedSpaceOrderState()
    }

    func setFixedSpaceOrder(_ fixed: Bool) throws {
        try nativeDockPreferencesService.setFixedSpaceOrder(fixed)
    }

    /// Settings › Restore Dock: show the system Dock again and stop re-hiding it at launch.
    func restoreNativeDock() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            await nativeDockPreferencesService.awaitPendingStartupWrite()
            if nativeDockPreferencesService.hasCapturedOriginal {
                guard nativeDockPreferencesService.restoreOriginal(forget: true) else {
                    permissionLogger.error("Native Dock restoration skipped; retaining original")
                    return
                }
            } else {
                try? nativeDockPreferencesService.apply(delay: AppSettingsStore.neverHideDelay)
            }
            settingsStore.setNativeDockAutoHideDelay(AppSettingsStore.neverHideDelay)
        }
    }

    /// 文件夹 chip / 中转格右键的「添加固定文件夹…」入口。
    /// accessory app 必须先 activate，否则 NSOpenPanel 不上前台。
    func presentAddPinnedFolderPanel() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Pin")
        panel.message = String(localized: "Choose a folder to pin to the taskbar")
        if panel.runModal() == .OK {
            for url in panel.urls { pinnedFolderStore.add(url.path) }
        }
    }

    /// 设置窗口的存在前提是「任务条正常在跑」。
    ///
    /// 临时副本、还没授权、以及权限丢失后的恢复态，此刻用户唯一该做的事都是处理引导窗口——
    /// 这时再开一个完整设置面，只会盖在引导窗口上，而且里面的开关全都作用于一条根本没起来的
    /// 任务条（少数派用户 2026-08-03 反馈的正是这个自相矛盾的画面）。所以一律改为把引导窗口置前。
    @objc func openSettings(_ sender: Any?) {
        guard !installLocation.isTransient,
              hasStartedApp,
              // Dev skip: without a grant the guide would hijack Settings (where the theme /
              // appearance UI lives) — the whole point of running permission-free.
              permissionService.hasRequiredPermissions() || skipsPermissionGate else {
            showPermissionWindow()
            return
        }
        settingsWindowController.present()
        NotificationCenter.default.post(name: .dockSettingsOpened, object: nil)
    }

    /// Settings opened on a given tab (status menu › Layout › Layout Settings…).
    func openSettings(selecting tab: SettingsTab) {
        settingsWindowController.selectBeforePresenting(tab)
        openSettings(nil)
    }

    func exportDebugSnapshot() {
        runtime.exportDebugSnapshot()
    }

    func showDebugConsole() {
        if let existing = debugWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "任务条调试台"
        window.contentView = NSHostingView(
            rootView: DebugConsoleView()
                .environmentObject(runtime)
                .environmentObject(runtime.debugState)
        )
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        debugWindow = window
    }

    /// 主线程卡顿探针：只在 `DOCK_HOVER_TRACE=1` 时才装（`HoverTrace.isEnabled` 是常量，
    /// 关闭时这个计时器根本不创建，日常一分钱开销都没有）。
    ///
    /// 8ms 一次、跑在 `.common`——**必须是 `.common`**，否则菜单/拖拽期间它自己先停了，
    /// 而那正是最想量的时段。
    private func startMainLoopStallProbeIfTracing() {
        guard HoverTrace.isEnabled else { return }
        // 计时器回调是 Sendable 闭包，不能直接改捕获的 var；装进一个只在主线程用的盒子。
        let clock = StallProbeClock(expected: CACurrentMediaTime() + 0.008)
        let timer = Timer(timeInterval: 0.008, repeats: true) { _ in
            let now = CACurrentMediaTime()
            HoverTrace.mainLoopStall(lateMs: (now - clock.expected) * 1000)
            clock.expected = now + 0.008
        }
        RunLoop.main.add(timer, forMode: .common)
        mainLoopStallProbe = timer
    }

}

// MARK: - 权限状态机的副作用执行

extension AppDelegate: PermissionEffectHandler {
    func startApp() {
        guard !hasStartedApp else { return }
        hasStartedApp = true
        startTaskbarRuntime()
        if isLimitedMode { startLimitedModePolling() }
    }

    /// Checks for the grant every 3 s (a cheap trust query) and relaunches into full mode as soon as it lands.
    private func startLimitedModePolling() {
        limitedModeTimer?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.permissionService.hasRequiredPermissions() else { return }
                self.limitedModeTimer?.invalidate()
                self.limitedModeTimer = nil
                self.relaunchIntoFullMode()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        limitedModeTimer = timer
    }

    private func relaunchIntoFullMode() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        config.arguments = ["--permission-recovery"]
        // The new instance terminates the other instances itself at launch; quit as a fallback if it failed to start.
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if error != nil { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { NSApp.terminate(nil) }
        }
    }

    /// Status-menu entry in limited mode: registers the app in the Accessibility list (the menu item itself opens the pane).
    private func requestAccessibilityFromMenu() {
        permissionService.requestAccessibilityPermission()
    }

    func setActivationPolicy(_ policy: PermissionActivationPolicy) {
        switch policy {
        case .accessory:
            NSApp.setActivationPolicy(.accessory)
        case .regular:
            // 没有权限时任务条不会创建任何面板，保持 accessory 会让用户只能看到一个
            // 不一定明显的状态栏图标；先用普通应用策略把引导窗口带到前台。
            NSApp.setActivationPolicy(.regular)
        }
    }

    /// General › “Hide Dock icon”. The permission guide wins while untrusted: it needs
    /// `.regular` to bring its window forward, and without the grants the app cannot run.
    func applyDockIconPreference() {
        let hidden = UserDefaults.standard.bool(forKey: StartupUIPolicy.hideDockIconKey)
        NSApp.setActivationPolicy(hidden && !isLimitedMode ? .accessory : .regular)
    }

    func showGuideWindow() {
        guard !skipsPermissionGate else { return }
        showPermissionWindow()
    }
    func updateGuideWindow() { resizePermissionWindowToFit() }
    func closeGuideWindow() { closePermissionWindow() }

    func openAccessibilitySettings() {
        guard let url = AccessibilitySettingsLink.url else { return }
        NSWorkspace.shared.open(url)
    }

    func openApplicationsFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
    }

    func releaseHotKey() { edgeToggleHotKey?.stop() }

    func registerHotKey() { _ = edgeToggleHotKey?.start() }

    /// 反转滚轮的唯一开合入口：开 = 建 monitor + 起 tap，关 = 拆干净。
    /// `settingEnabled` 由调用方传（订阅的新值或起步时的 store 值），不在这里回读 store——
    /// @Published 在赋值完成前发布，sink 里回读拿到的是旧值（仓库惯例）。
    private func applyScrollReverser(enabled settingEnabled: Bool) {
        let enabled = ScrollReverserDecision.isEnabled(
            settingEnabled: settingEnabled,
            environment: ProcessInfo.processInfo.environment
        )
        if enabled {
            guard scrollReverserMonitor == nil else { return }
            let monitor = ScrollReverserMonitor()
            scrollReverserMonitor = monitor
            monitor.start()
        } else {
            scrollReverserMonitor?.stop()
            scrollReverserMonitor = nil
        }
    }

    func terminateSelf() { NSApp.terminate(nil) }

    // MARK: 运行期恢复

    /// 5 秒一采样。防抖判定在纯 `PermissionLossDetector` 里，这里只负责喂数据。
    /// 注意这**不是**窗口快照的保护机制——那个由 `WindowLiftAvoidanceController`
    /// 自己在轮询里自检；有会话/待还原状态时仍是 0.2 秒，空闲无快照时才降到 1 秒。
    func startWatchdog() {
        // Dev skip / limited mode: no 5s AX sampling → no trustVerdict events → no revocation episode
        // can suspend the panels we just started without a grant.
        guard !skipsPermissionGate else { return }
        stopWatchdog()
        permissionWatchdogGate.start()
        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.schedulePermissionProbe()
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        permissionWatchdogTimer = timer
    }

    func stopWatchdog() {
        permissionWatchdogTimer?.invalidate()
        permissionWatchdogTimer = nil
        permissionWatchdogGate.stop()
    }

    private func schedulePermissionProbe() {
        guard let generation = permissionWatchdogGate.beginProbe() else { return }
        let permissionService = permissionService
        permissionProbeQueue.async { [weak self] in
            let trusted = permissionService.hasRequiredPermissions()
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.permissionWatchdogGate.completeProbe(generation: generation) else { return }
                self.cachedAccessibilityTrusted = trusted
                self.permissionCoordinator?.sampleTrust(trusted)
            }
        }
    }

    func freezeLiftSnapshots() {
        windowLiftAvoidanceController?.beginPermissionUncertainty()
    }

    func unfreezeLiftSnapshots() {
        windowLiftAvoidanceController?.endPermissionUncertainty()
    }

    func suspendPanelsAndStores() {
        guard !skipsPermissionGate else { return }
        suspendInput(.accessibilityRecovery)
        GestureDispatcher.shared.syncMonitor()
        trashSettingSubscription = nil
        TrashStateStore.shared.stop()
        // 设置窗口也要一起收：权限一丢任务条整条被拆掉，留着一扇改任务条外观的窗
        // 既没有意义，也会挡住紧接着弹出的恢复引导。
        settingsWindowController.close()
        // 欢迎引导同理，而且更刺眼：任务条已经没了，屏幕上还留着一扇教你怎么配置它的窗。
        closeWelcomeWindow()
        messagingAutoRegisterSubscription?.cancel()
        messagingAutoRegisterSubscription = nil
        badgeContextSubscription?.cancel()
        badgeContextSubscription = nil
        runtime.onToggleDrawer = nil
        runtime.onToggleLauncher = nil
        runtime.onToggleDictionary = nil
        runtime.onToggleTranslate = nil
        runtime.onToggleTerminal = nil
        runtime.onToggleControlCenter = nil
        runtime.onToggleKeepAwake = nil
        runtime.isKeepAwakeOn = nil
        pinchSubscription?.cancel()
        pinchSubscription = nil
        launcherOrbSubscription?.cancel()
        launcherOrbSubscription = nil
        pinchMonitor?.stop()
        pinchMonitor = nil
        shortcutSubscription?.cancel()
        shortcutSubscription = nil
        shortcutService.tearDown()
        hyperkeyService.tearDown()
        HardwareHUDTakeoverService.shared.tearDown()
        KeyGuardService.shared.tearDown()
        NotificationMoveService.shared.tearDown()
        PowerNotificationCenter.shared.stop()
        TilingEngine.shared.restoreOnQuitIfNeeded()
        TilingEngine.shared.stop()
        radialDialPanel.tearDown()
        scrollReverserSettingSubscription?.cancel()
        scrollReverserSettingSubscription = nil
        scrollReverserMonitor?.stop()
        scrollReverserMonitor = nil
        tearDownDesktopCanvas()
        DocumentUsageStore.shared.stop()
        panelCoordinator?.suspendAndRelease()
        panelCoordinator = nil
        badgeStore.stop()
        runtime.stop()
        runningApplicationStore.stop()
    }

    /// 权限刚回来，AX 才写得动窗口——整条恢复链把还原推迟到这一刻就是为了这个。
    func restoreLiftedWindows(episode: UInt64) async {
        await windowLiftAvoidanceController?.restoreAndStopForPermissionRecovery()
        windowLiftAvoidanceController = nil
    }

    /// Rebuild the status menu's Recently Closed rows from the current list. Runs at launch and
    /// when the list changes, never from `menuWillOpen`; the menu only reads the cached entries.
    private func refreshRecentlyClosedMenuCache() {
        recentlyClosedCacheTask?.cancel()
        recentlyClosedCacheTask = Task { @MainActor [weak self] in
            let restorable = await RecentlyClosedStore.shared.restorable()
            let named = await Task.detached(priority: .utility) {
                restorable.map { ($0, AppDisplayNameResolver.displayName(for: $0.id)) }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.recentlyClosedMenuSources = named.map {
                RecentlyClosedMenuSource(id: $0.0.id, url: $0.0.url, title: $0.1)
            }
            self.rebuildRecentlyClosedMenuEntries()
            for source in self.recentlyClosedMenuSources {
                self.loadRecentlyClosedIconIfNeeded(source)
            }
        }
    }

    private func rebuildRecentlyClosedMenuEntries() {
        recentlyClosedMenuEntries = recentlyClosedMenuSources.map { source in
            StatusMenuController.RecentlyClosedEntry(
                title: source.title,
                icon: recentlyClosedIcons[source.id] ?? Self.recentlyClosedPlaceholderIcon,
                restore: { RecentlyClosedStore.shared.restore(source.url) }
            )
        }
    }

    /// Icons are the expensive part: LaunchServices resolves the app and validates its signature.
    /// Load them on a utility task and publish the finished image back on the main actor.
    private func loadRecentlyClosedIconIfNeeded(_ source: RecentlyClosedMenuSource) {
        guard recentlyClosedIcons[source.id] == nil,
              recentlyClosedIconLoads.insert(source.id).inserted
        else { return }
        Task.detached(priority: .utility) { [weak self] in
            let sourceIcon = NSWorkspace.shared.icon(forFile: source.url.path)
            let icon = (sourceIcon.copy() as? NSImage) ?? sourceIcon
            icon.size = NSSize(width: 16, height: 16)
            await MainActor.run {
                guard let self else { return }
                self.recentlyClosedIcons[source.id] = icon
                self.recentlyClosedIconLoads.remove(source.id)
                self.rebuildRecentlyClosedMenuEntries()
            }
        }
    }

    func launchNewInstance(episode: UInt64) async -> Result<Void, Error> {
        let configuration = NSWorkspace.OpenConfiguration()
        // 这里制造第二个实例是**故意**的：新实例的 terminateOtherInstances() 会来收掉本实例。
        // 和「build_and_run.sh 里禁用 open -n」那条护栏不是一回事——那条禁的是构建脚本
        // 不等旧进程退出就凭空多开一份，制造出两条一模一样的任务条。
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["--permission-recovery"]
        configuration.activates = true
        let url = Bundle.main.bundleURL

        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
                // 这个 completion 在并发队列上回调。这里只 resume，
                // 后续动状态机 / 热键 / 界面的活儿都在协调器的 @MainActor Task 里做。
                if let error {
                    continuation.resume(returning: .failure(error))
                } else {
                    continuation.resume(returning: .success(()))
                }
            }
        }
    }
}

extension AppDelegate: NSWindowDelegate {
    /// 用户直接叉掉欢迎引导，等同「以后再说」——**照样要记成已看过**，
    /// 否则叉一次、下次启动又弹一次。
    ///
    /// 程序主动关窗那条路（`closeWelcomeWindow()`）不会走到这里：它先把 `welcomeWindow`
    /// 置 nil、把 delegate 摘掉，然后才 `close()`。所以这个回调只代表「用户自己关的」，
    /// 不会和 `applyWelcomeSelection(_:)` / `dismissWelcomeGuide()` 重复标记。
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === welcomeWindow else { return }
        welcomeWindow = nil
        window.delegate = nil
        settingsStore.setHasSeenWelcome(true)
        handOverToPermissionWindowIfNeeded()
    }
}

/// 主循环卡顿探针的时钟（只在主线程的定时器回调里读写；`@unchecked` 因为 Timer 闭包要求 Sendable）。
private final class StallProbeClock: @unchecked Sendable {
    var expected: CFTimeInterval
    init(expected: CFTimeInterval) { self.expected = expected }
}

private extension AppearanceMode {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}


