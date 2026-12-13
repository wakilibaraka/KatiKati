import AppKit
import SwiftUI
import Combine

@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate {
    private let store: AppSettingsStore
    private let settingsCoordinator: SettingsCoordinator
    // 闭包注入而非直接依赖 PermissionService：测试 target 编译本文件但不含 PermissionService.swift。
    private let isAccessibilityTrusted: () -> Bool
    private let onShowDebugConsole: () -> Void
    private let onRequestAccessibility: () -> Void
    private let onExportDebugSnapshot: () -> Void
    private let onShowSettings: () -> Void
    private let onPickColor: () -> Void
    /// Restore entries for "Recently Closed" (provided by the app layer; this file is dual-compiled).
    struct RecentlyClosedEntry { let title: String; let icon: NSImage?; let restore: () -> Void }
    private let recentlyClosed: () -> [RecentlyClosedEntry]
    /// Phase 8a: restore-last-closed apps. Rebuilt each time the menu opens (never while it is open).
    private let recentlyClosedItem = NSMenuItem(title: String(localized: "Recently Closed"), action: nil, keyEquivalent: "")
    private let onShowLayoutSettings: () -> Void
    private let onToggleEditMode: () -> Void
    private let isEditModeActive: () -> Bool
    /// 菜单开 / 关。任务条的边缘自动隐藏要在菜单开着时停摆，否则空闲计时照跑，
    /// 任务条会从弹出的菜单底下缩掉（同 `folderPopupOpen`）。走闭包是因为
    /// `PanelCoordinator` 在权限引导完成前根本不存在。
    private let onMenuVisibilityChanged: (Bool) -> Void
    private let onQuit: () -> Void
    /// 当前显隐快捷键的展示字形。走闭包现取：用户改键后组标题要在下次打开时跟着变。
    // 闭包注入：注册状态归 AppDelegate 持有的 GlobalHotKeyMonitor，菜单每次刷新时现查。
    /// 在场屏快照的来源。闭包注入而非直接调 `DisplayIdentity`：测试 target 编译本文件
    /// 但不含 `Platform/`（同 `isAccessibilityTrusted` 的理由）。
    private let connectedScreens: () -> [(uuid: String, title: String)]
    /// 屏幕快照缓存。**菜单路径只读它，绝不现算**——`localizedName` 会读 IODisplay，
    /// 菜单路径上的主线程系统 I/O 会让 macOS 合并 mouse-moved 事件（菜单划不动）。
    private var connectedScreensCache: [(uuid: String, title: String)] = []
    private var screenParametersObserver: NSObjectProtocol?
    private var iconSetSubscription: AnyCancellable?
    /// 待装新版的提示：图标上那个点要在菜单关着时也能亮起来，所以单独订阅。
    private var pendingUpdateSubscription: AnyCancellable?
    private var systemTruthRefreshTask: Task<Void, Never>?
    private var isMenuOpen = false
    private var isPreparedForTaskbarPresentation = false
    /// 本次菜单是不是从任务条右键弹出来的。菜单锚在任务条上沿，任务条一缩它就悬空了，
    /// 所以这条路径下**不做实时预览**（owner 2026-08-03）；状态栏图标那条不受影响。
    private var isPresentedFromTaskbar = false

    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let permissionWarningItem = NSMenuItem(title: String(localized: "Grant Accessibility for Full Functionality…"), action: #selector(openAccessibilitySettings), keyEquivalent: "")
    private let permissionWarningSeparator = NSMenuItem.separator()
    private let settingsItem = NSMenuItem(title: String(localized: "KatiKati Settings…"), action: #selector(showSettings), keyEquivalent: ",")
    /// ML-5: compact popover with the three music/desktop quick toggles.
    private let musicQuickControlsItem = NSMenuItem(title: String(localized: "Music & Desktop…"), action: #selector(showMusicQuickControls), keyEquivalent: "")
    /// 登录项 2026-08-24 当天两度搬家：随菜单去重挪去设置窗口，owner 复议后**回到菜单做第一项**、
    /// 设置窗口不再放（仍不重复）。别再挪回设置窗口，除非 owner 再开口。
    private let launchAtLoginItem = NSMenuItem(title: String(localized: "Open at Login"), action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
    private let openLoginItemsSettingsItem = NSMenuItem(title: String(localized: "Open Login Items Settings…"), action: #selector(openLoginItemsSettings), keyEquivalent: "")
    /// 「安装 vX.Y.Z…」：**只在有待装新版时可见**（2026-08-24 菜单去重）。登录项、检查更新、
    /// 版本号都只住设置窗口了；这一行是菜单里唯一的更新表面，因为它是一条**消息**不是命令——
    /// 红点要在用户没主动去查的时候也能被看见。可见性只允许在 `prepareMenuForPresentation`
    /// 翻转（菜单开着时增删行会让任务条锚点漂移，见 refreshInstallUpdateItem）。
    private let installUpdateItem = NSMenuItem(title: "", action: #selector(installPendingUpdate), keyEquivalent: "")
    /// 「单/多屏模式 ▸」：二级子菜单，单屏 / 多屏两组（owner 2026-08-26 把这个
    /// 设置从设置窗口搬到菜单，不两边都放）。做成子菜单是为了**主菜单只多一行、高度恒定**——
    /// 屏幕数变化不会改主菜单高度，任务条那条按左上角定位的路径就不会漂。
    /// 整行的显隐只允许在 `prepareMenuForPresentation` 翻转（菜单开着时增删行的老规矩）。
    private let taskbarScreenItem = NSMenuItem(title: String(localized: "Single/Multi-Display Mode"), action: nil, keyEquivalent: "")
    /// **刻意不设 delegate**：`menuWillOpen` / `menuDidClose` 不区分 menu 参数，
    /// 子菜单一开一关会被当成主菜单开关，提前解除边缘自动隐藏抑制。内容改为在父菜单
    /// 显示前（`prepareMenuForPresentation`）建好。
    private let taskbarScreenMenu = NSMenu()
    /// Phase 6「布局 ▸」：五种模式 + 底边浮动/贴边 + 打开设置的布局页。行固定，只改勾选。
    private let layoutItem = NSMenuItem(title: String(localized: "Layout"), action: nil, keyEquivalent: "")
    private let layoutMenu = NSMenu()
    private var layoutModeItems: [BarLayoutMode: NSMenuItem] = [:]
    private var bottomEdgeItems: [(gap: CGFloat, item: NSMenuItem)] = []
    private var edgeHeaderItem: NSMenuItem?
    private let positionItem = NSMenuItem(title: String(localized: "Position"), action: nil, keyEquivalent: "")
    private let positionMenu = NSMenu()
    private var positionItems: [StripPlacement: NSMenuItem] = [:]
    private let addItemsItem = NSMenuItem(title: String(localized: "Add Widget or Utility"), action: nil, keyEquivalent: "")
    private let addItemsMenu = NSMenu()
    private lazy var customizeLayoutItem = NSMenuItem(title: String(localized: "Customize Dock Layout…"), action: #selector(toggleDockEditMode), keyEquivalent: "")
    /// Desktop Folder Boxes submenu hooks (injected as closures so unit tests compiling this file do not pull App coordinators).
    struct DesktopBoxesMenuHooks: Sendable {
        var isEnabled: @MainActor () -> Bool = { false }
        var hasBoxes: @MainActor () -> Bool = { false }
        var isHiddenAll: @MainActor () -> Bool = { false }
        var setEnabled: @MainActor (Bool) -> Void = { _ in }
        var addFolderBox: @MainActor () -> Void = {}
        var createStarterInboxBox: @MainActor () -> Void = {}
        var toggleQuickReveal: @MainActor () -> Void = {}
        var toggleHideAll: @MainActor () -> Void = {}
        var autoOrganizeFolder: @MainActor () -> Void = {}
        var openSettings: @MainActor () -> Void = {}
    }
    private let desktopBoxes: DesktopBoxesMenuHooks
    /// MB-3: Left-click Creative Hub + live Status Trio icon + customizable right-click menu hooks
    /// (closures keep `StatusMenuController` compilable inside `KatiKatiTests` without `Platform/`).
    struct MenuBarHubHooks {
        var onToggleHub: @MainActor (NSStatusBarButton) -> Void = { _ in }
        var onHideHub: @MainActor () -> Void = {}
        var onShowAbout: @MainActor () -> Void = {}
        var statusTrioImage: @MainActor (NSStatusBarButton?, Bool) -> NSImage? = { _, _ in nil }
        var toggleState: @MainActor (String) -> Bool = { _ in false }
        var performToggle: @MainActor (String) -> Void = { _ in }
        var refreshToggleStates: @MainActor () -> Void = {}
        /// Thaw's hidden-items toggle, shown in the right-click menu while Thaw is installed. The
        /// bridge lives in `Platform/Thaw`, which the test target does not compile, so the two calls
        /// arrive as closures; the default means the row simply does not exist.
        var thawIsInstalled: @MainActor () -> Bool = { false }
        var toggleThawHiddenItems: @MainActor () -> Void = {}
    }
    private let menuBarHub: MenuBarHubHooks
    /// The strip background menu's hub-style header. Injected because `DockMenuChrome` lives in
    /// `AppMenuFragments.swift`, which the unit-test target does not compile; nil there leaves the
    /// menu exactly as it was. Never called for the menu-bar context menu.
    private let taskbarHeader: (NSMenu) -> [NSMenuItem]
    /// Header + its trailing rule, present only while the taskbar-anchored menu is on screen.
    private var taskbarHeaderItems: [NSMenuItem] = []
    private let menuBarContextMenu = NSMenu()
    private let desktopBoxesItem = NSMenuItem(title: String(localized: "Desktop Boxes"), action: nil, keyEquivalent: "")
    private let desktopBoxesMenu = NSMenu()
    /// Hat and row of the taskbar height slider; the same value as the grip on the bar.
    private let taskbarSizeSectionItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let taskbarSizeSliderView = TaskbarSizeMenuItemView(accessibilityTitle: String(localized: "Taskbar Size"))

    init(store: AppSettingsStore,
         settingsCoordinator: SettingsCoordinator,
         isAccessibilityTrusted: @escaping () -> Bool,
         onShowDebugConsole: @escaping () -> Void,
         onExportDebugSnapshot: @escaping () -> Void,
         onShowSettings: @escaping () -> Void,
         onPickColor: @escaping () -> Void = {},
         recentlyClosed: @escaping () -> [RecentlyClosedEntry] = { [] },
         onShowLayoutSettings: @escaping () -> Void,
         onToggleEditMode: @escaping () -> Void = {},
         isEditModeActive: @escaping () -> Bool = { false },
         onMenuVisibilityChanged: @escaping (Bool) -> Void = { _ in },
         onRequestAccessibility: @escaping () -> Void = {},
         onQuit: @escaping () -> Void,
         connectedScreens: @escaping () -> [(uuid: String, title: String)] = { [] },
         desktopBoxes: DesktopBoxesMenuHooks = DesktopBoxesMenuHooks(),
         menuBarHub: MenuBarHubHooks = MenuBarHubHooks(),
         taskbarHeader: @escaping (NSMenu) -> [NSMenuItem] = { _ in [] }) {
        self.store = store
        self.settingsCoordinator = settingsCoordinator
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.onShowDebugConsole = onShowDebugConsole
        self.onRequestAccessibility = onRequestAccessibility
        self.onExportDebugSnapshot = onExportDebugSnapshot
        self.onShowSettings = onShowSettings
        self.onPickColor = onPickColor
        self.recentlyClosed = recentlyClosed
        self.onShowLayoutSettings = onShowLayoutSettings
        self.onToggleEditMode = onToggleEditMode
        self.isEditModeActive = isEditModeActive
        self.onMenuVisibilityChanged = onMenuVisibilityChanged
        self.onQuit = onQuit
        self.connectedScreens = connectedScreens
        self.desktopBoxes = desktopBoxes
        self.menuBarHub = menuBarHub
        self.taskbarHeader = taskbarHeader
        super.init()
        configureStatusItem()
        HoverTrace.statusItem(site: "statusMenuController", length: statusItem.length, square: true,
                              title: statusItem.button?.title ?? "", image: nil)
        configureMenu()
        refreshCheckmarks()
        refreshInstallUpdateItem(allowsLayoutChange: true)
        // 更新提示要在**菜单关着**的时候就出现在图标上——那是它存在的全部意义，
        // 所以不能等 `menuWillOpen`。`objectWillChange` 在赋值完成前发出，
        // 隔一轮再读才拿得到新值（同上面那条注释的理由）。
        pendingUpdateSubscription = settingsCoordinator.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.refreshStatusItemBadge()
                // 文字与可用态可以随时跟着变；**行的显隐不行**——菜单开着时增删行，
                // 任务条那条路径按左上角定位，底边会从任务条上沿漂走（行数不变规则）。
                self.refreshInstallUpdateItem(allowsLayoutChange: !self.isMenuOpen)
            }
        // Appearance › Icon set swaps the menu-bar mark immediately (no relaunch).
        iconSetSubscription = store.$iconSet
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusItemBadge() }
        refreshStatusItemBadge()
        refreshSystemTruth()
        // 屏幕列表只在拔插时重算一次，菜单打开时读缓存（见 connectedScreensCache）。
        connectedScreensCache = connectedScreens()
        screenParametersObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.connectedScreensCache = self.connectedScreens()
            }
        }
    }

    deinit {
        if let screenParametersObserver {
            NotificationCenter.default.removeObserver(screenParametersObserver)
        }
    }

    enum StatusMenuClickAction: Equatable, Sendable { case toggleHub, contextMenu }

    nonisolated static func clickAction(eventType: NSEvent.EventType?, modifierFlags: NSEvent.ModifierFlags) -> StatusMenuClickAction {
        (eventType == .rightMouseDown || eventType == .rightMouseUp || modifierFlags.contains(.control)) ? .contextMenu : .toggleHub
    }

    nonisolated static func contextMenuAnchor(buttonBounds: CGRect, isFlipped: Bool) -> NSPoint {
        NSPoint(x: 0, y: isFlipped ? buttonBounds.maxY + 4 : -4)
    }

    private func configureStatusItem() {
        statusItem.menu = nil
        statusItem.button?.target = self
        statusItem.button?.action = #selector(handleStatusItemClick(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseDown])
        menuBarContextMenu.delegate = self
        refreshStatusItemBadge()
        installMenuBarLyric()
    }

    func refreshStatusIcon() {
        refreshStatusItemBadge()
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        switch Self.clickAction(eventType: event?.type, modifierFlags: event?.modifierFlags ?? []) {
        case .contextMenu:
            presentMenuBarContextMenu(from: sender)
        case .toggleHub:
            menuBarHub.onToggleHub(sender)
        }
    }

    private func presentMenuBarContextMenu(from button: NSStatusBarButton) {
        menuBarHub.onHideHub()
        menuBarHub.refreshToggleStates()
        rebuildMenuBarContextMenu()
        statusItem.menu = nil
        button.highlight(true)
        defer { button.highlight(false) }
        let anchor = Self.contextMenuAnchor(buttonBounds: button.bounds, isFlipped: button.isFlipped)
        menuBarContextMenu.popUp(positioning: nil, at: anchor, in: button)
    }

    private func rebuildMenuBarContextMenu() {
        menuBarContextMenu.removeAllItems()
        if !isAccessibilityTrusted() {
            let warn = NSMenuItem(title: String(localized: "Grant Accessibility for Full Functionality…"),
                                  action: #selector(openAccessibilitySettings), keyEquivalent: "")
            warn.target = self
            warn.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: String(localized: "Warning"))
            menuBarContextMenu.addItem(warn)
            menuBarContextMenu.addItem(.separator())
        }
        let tokens = MenuBarRightClickConfig.toggleTokens()
        for token in tokens {
            let item = NSMenuItem(title: Self.rightClickToggleTitle(token),
                                  action: #selector(performMenuBarRightClickToggle(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = token
            item.state = menuBarHub.toggleState(token) ? .on : .off
            menuBarContextMenu.addItem(item)
        }
        if !tokens.isEmpty { menuBarContextMenu.addItem(.separator()) }
        // The status item hosts one surface: Control Centre when the owner moved it to the menu
        // bar, otherwise the Creative Hub. Name the row for the surface it actually opens.
        let menuBarSurface = ControlCenterSurfaceMode.parse(
            UserDefaults.standard.string(forKey: ControlCenterSurfaceMode.storageKey)
        )
        // The Hub does not vanish without a word: while the menu-bar item hosts Control Centre,
        // the menu says where the Hub went before naming the surface the item actually opens.
        // Spelled inline rather than through AppMenuFragments: this controller is also compiled
        // by the test target, which has no scene layer. Same grammar — symbol plus a gray row.
        if menuBarSurface == .menuBar {
            let paused = NSMenuItem(
                title: String(localized: "Creative Hub is paused while Control Center is in the Menu Bar."),
                action: nil,
                keyEquivalent: ""
            )
            paused.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
            paused.isEnabled = false
            menuBarContextMenu.addItem(paused)
        }
        let hubTitle = menuBarSurface == .menuBar
            ? String(localized: "Control Center")
            : String(localized: "Open Creative Hub")
        let hubItem = NSMenuItem(title: hubTitle, action: #selector(openCreativeHubFromMenu), keyEquivalent: "")
        hubItem.target = self
        menuBarContextMenu.addItem(hubItem)
        let settings = NSMenuItem(title: String(localized: "KatiKati Settings…"), action: #selector(showSettings), keyEquivalent: ",")
        settings.target = self
        settings.keyEquivalentModifierMask = [.command]
        menuBarContextMenu.addItem(settings)
        let about = NSMenuItem(title: String(localized: "About KatiKati"), action: #selector(showAboutFromMenu), keyEquivalent: "")
        about.target = self
        menuBarContextMenu.addItem(about)
        // Thaw owns the hidden items, so the row exists only while it is installed. The same label
        // as the Settings row, because it is the same action.
        if menuBarHub.thawIsInstalled() {
            let thawItem = NSMenuItem(title: String(localized: "Toggle hidden items"),
                                      action: #selector(toggleThawHiddenItems), keyEquivalent: "")
            thawItem.target = self
            menuBarContextMenu.addItem(thawItem)
        }
        if let version = settingsCoordinator.pendingUpdateVersion {
            let update = NSMenuItem(title: String(format: String(localized: "Install %@…"), version),
                                    action: #selector(installPendingUpdate), keyEquivalent: "")
            update.target = self
            update.attributedTitle = Self.pendingUpdateTitle(update.title)
            menuBarContextMenu.addItem(update)
        }
        menuBarContextMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: String(localized: "Quit KatiKati"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menuBarContextMenu.addItem(quitItem)
    }

    @objc private func toggleThawHiddenItems() {
        menuBarHub.toggleThawHiddenItems()
    }

    @objc private func performMenuBarRightClickToggle(_ sender: NSMenuItem) {
        guard let token = sender.representedObject as? String else { return }
        menuBarHub.performToggle(token)
    }

    @objc private func openCreativeHubFromMenu() {
        guard let button = statusItem.button else { return }
        DispatchQueue.main.async { [menuBarHub] in menuBarHub.onToggleHub(button) }
    }

    @objc private func showAboutFromMenu() {
        DispatchQueue.main.async { [menuBarHub] in menuBarHub.onShowAbout() }
    }

    private static func rightClickToggleTitle(_ token: String) -> String {
        switch token {
        case "keepAwake": return String(localized: "Keep Awake")
        case "darkMode": return String(localized: "Dark Mode")
        case "hideDesktopIcons": return String(localized: "Hide Desktop")
        case "muteOutput": return String(localized: "Mute Audio")
        case "muteMic": return String(localized: "Mute Mic")
        case "nightShift": return String(localized: "Night Shift")
        case "dockAutoHide": return String(localized: "Dock Auto-hide")
        case "showHiddenFiles": return String(localized: "Hidden Files")
        default: return token
        }
    }

    // MARK: - ML-5: optional synced lyric in the menu bar

    /// The bridge (app side) owns the Now Playing and lyrics reads; this file only renders the string, so it
    /// stays compilable by the unit-test target.
    private func installMenuBarLyric() {
        guard menuBarLyricObserver == nil else { return }
        menuBarLyricObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("com.katikati.music.menuBarLyric"), object: nil, queue: .main
        ) { [weak self] note in
            Task { @MainActor in self?.applyMenuBarLyric(note.object as? String) }
        }
    }

    private func applyMenuBarLyric(_ line: String?) {
        guard line != lastMenuBarLyric else { return }
        lastMenuBarLyric = line
        if let line, !line.isEmpty {
            statusItem.length = NSStatusItem.variableLength
            statusItem.button?.title = " " + line
        } else {
            let wideImage = (statusItem.button?.image?.size.width ?? 0) > 22
            statusItem.length = wideImage ? NSStatusItem.variableLength : NSStatusItem.squareLength
            statusItem.button?.title = ""
        }
    }

    private var menuBarLyricObserver: NSObjectProtocol?
    private var lastMenuBarLyric: String?

    private func configureMenu() {
        menu.delegate = self

        permissionWarningItem.target = self
        permissionWarningItem.image = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: String(localized: "Warning"))
        permissionWarningItem.isHidden = true
        permissionWarningSeparator.isHidden = true
        menu.addItem(permissionWarningItem)
        menu.addItem(permissionWarningSeparator)

        // 登录时启动 = 菜单第一项（owner 2026-08-24 定；权限警告只在异常态出现，不算数）。
        launchAtLoginItem.target = self
        menu.addItem(launchAtLoginItem)
        openLoginItemsSettingsItem.target = self
        menu.addItem(openLoginItemsSettingsItem)
        menu.addItem(.separator())

        // Live on both entry points, the taskbar-anchored menu included: the bar grows under
        // the menu or leaves a gap below it, but never disappears from under it the way a
        // wake-delay change could.
        taskbarSizeSectionItem.attributedTitle = Self.sectionTitle(String(localized: "Taskbar Size"))
        taskbarSizeSectionItem.isEnabled = false
        menu.addItem(taskbarSizeSectionItem)
        taskbarSizeSliderView.onEditingChanged = { [weak self] editing in
            self?.settingsCoordinator.setTaskbarHeightEditing(editing)
        }
        taskbarSizeSliderView.onHeightChange = { [weak self] height in
            self?.settingsCoordinator.setTaskbarHeight(height)
        }
        let taskbarSizeItem = NSMenuItem()
        taskbarSizeItem.view = taskbarSizeSliderView
        menu.addItem(taskbarSizeItem)
        configureLayoutMenu()
        menu.addItem(layoutItem)
        configurePositionMenu()
        menu.addItem(positionItem)
        addItemsItem.submenu = addItemsMenu
        rebuildAddItemsMenu()
        menu.addItem(addItemsItem)
        customizeLayoutItem.target = self
        menu.addItem(customizeLayoutItem)
        desktopBoxesItem.submenu = desktopBoxesMenu
        menu.addItem(desktopBoxesItem)
        menu.addItem(.separator())

        // 单/多屏模式一行（owner 2026-10-21 起，唤醒滑块与四个开关已离开菜单）。
        // `taskbarScreenItem` 的显隐仍只在 `prepareMenuForPresentation` 翻转
        //（菜单在屏时增删行会让任务条弹出路径的锚点漂移）。
        taskbarScreenItem.submenu = taskbarScreenMenu
        taskbarScreenItem.isHidden = true
        menu.addItem(taskbarScreenItem)
        menu.addItem(.separator())
        #if DEBUG
        let debugMenu = NSMenu()
        let showDebug = NSMenuItem(title: String(localized: "Show Debug Console"), action: #selector(showDebugConsole), keyEquivalent: "")
        showDebug.target = self
        debugMenu.addItem(showDebug)
        let exportSnapshot = NSMenuItem(title: String(localized: "Export Taskbar Snapshot"), action: #selector(exportDebugSnapshot), keyEquivalent: "")
        exportSnapshot.target = self
        debugMenu.addItem(exportSnapshot)
        let debugItem = NSMenuItem(title: String(localized: "Debug"), action: nil, keyEquivalent: "")
        debugItem.submenu = debugMenu
        menu.addItem(debugItem)
        menu.addItem(.separator())
        #endif

        // 「设置…」和「退出」归为底部一组（owner 2026-08-03）：菜单栏应用的普遍习惯是
        // 把这类"进另一个界面"的入口放在下面，上面留给随手切的开关。
        // 登录项 / 检查更新 / 版本号已于 2026-08-24 去重，只留设置窗口。
        recentlyClosedItem.submenu = NSMenu()
        recentlyClosedItem.isHidden = true
        menu.addItem(recentlyClosedItem)
        settingsItem.target = self
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)

        installUpdateItem.target = self
        installUpdateItem.isHidden = true
        menu.addItem(installUpdateItem)

        let quitItem = NSMenuItem(title: String(localized: "Quit KatiKati"), action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }


    /// 任务条 / 胶囊右键的弹出入口。
    ///
    /// 和状态栏图标**共用同一个 `NSMenu` 实例**：菜单里的两条滑块和确认按钮是有状态的自绘 NSView，
    /// 克隆一份会立刻出现"两个滑块各记各的草稿"。`menuWillOpen` 的既有逻辑（回灌系统 Dock 真值、
    /// 刷新勾选、丢弃未确认草稿）走的是同一个 delegate，所以两个入口行为完全一致。
    func popUpFromTaskbar(with event: NSEvent, in view: NSView) {
        isPresentedFromTaskbar = true
        prepareMenuForPresentation()
        // Mounted before `menu.size` is measured: the anchor positions the whole menu by its top
        // edge, so a header added after measuring would push the rows off the strip.
        installTaskbarHeader()
        isPreparedForTaskbarPresentation = true
        let local = view.convert(event.locationInWindow, from: nil)
        let visibleInView = view.window.flatMap { w -> CGRect? in
            guard let v = w.screen?.visibleFrame else { return nil }
            return view.convert(w.convertFromScreen(v), from: nil)
        }
        let anchor = Self.taskbarMenuAnchor(localPoint: local, viewBounds: view.bounds, menuSize: menu.size,
                                            placement: store.stripPlacementMap.global, visibleBoundsInView: visibleInView)
        menu.popUp(positioning: nil, at: anchor, in: view)
        isPreparedForTaskbarPresentation = false
    }

    /// Mounts the app-layer header on the shared menu for this presentation only. Removed again when
    /// the menu closes: the same instance is the strip's whole menu, and the header's status pill must
    /// be rebuilt from live settings on the next open, never left over from the last one.
    private func installTaskbarHeader() {
        removeTaskbarHeader()
        let items = taskbarHeader(menu)
        guard !items.isEmpty else { return }
        taskbarHeaderItems = items + [.separator()]
        for (index, item) in taskbarHeaderItems.enumerated() {
            menu.insertItem(item, at: index)
        }
    }

    private func removeTaskbarHeader() {
        guard !taskbarHeaderItems.isEmpty else { return }
        for item in taskbarHeaderItems {
            let index = menu.index(of: item)
            if index >= 0 { menu.removeItem(at: index) }
        }
        taskbarHeaderItems = []
    }

    static func taskbarMenuAnchor(
        localPoint: CGPoint, viewBounds: CGRect, menuSize: CGSize, placement: StripPlacement, visibleBoundsInView: CGRect? = nil
    ) -> NSPoint {
        guard placement.isVertical else { return NSPoint(x: localPoint.x, y: viewBounds.maxY + menuSize.height) }
        let gap: CGFloat = 6
        let x = placement == .left ? (viewBounds.maxX + gap) : (viewBounds.minX - gap - menuSize.width)
        var topY = localPoint.y + menuSize.height / 2
        if let bounds = visibleBoundsInView {
            let minTop = bounds.minY + menuSize.height + gap, maxTop = bounds.maxY - gap
            topY = maxTop >= minTop ? min(max(topY, minTop), maxTop) : maxTop
        }
        return NSPoint(x: x, y: topY)
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === menuBarContextMenu {
            statusItem.menu = nil
            onMenuVisibilityChanged(false)
            return
        }
        isMenuOpen = false
        isPresentedFromTaskbar = false
        removeTaskbarHeader()
        // A menu dismissed mid-drag must not leave the bars in the resize transaction.
        settingsCoordinator.setTaskbarHeightEditing(false)
        onMenuVisibilityChanged(false)
        // 关闭后再预热一次；所有结果只进缓存，供下次展示直接使用。
        refreshSystemTruth()
    }

    func menuWillOpen(_ menu: NSMenu) {
        if menu === menuBarContextMenu {
            onMenuVisibilityChanged(true)
            return
        }
        isMenuOpen = true
        onMenuVisibilityChanged(true)
        if !isPreparedForTaskbarPresentation {
            prepareMenuForPresentation()
        }
        isPreparedForTaskbarPresentation = false
        refreshSystemTruth()
    }

    private func refreshRecentlyClosed() {
        let entries = recentlyClosed()
        recentlyClosedItem.isHidden = entries.isEmpty
        guard let submenu = recentlyClosedItem.submenu else { return }
        submenu.removeAllItems()
        for entry in entries {
            let item = NSMenuItem(title: entry.title, action: #selector(restoreClosedApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.restore as AnyObject   // boxed closure; invoked by the action
            item.image = entry.icon
            submenu.addItem(item)
        }
    }

    /// 只读本地缓存并同步 AppKit 对象，不执行任何系统 I/O。
    /// 任务条入口会在量 `menu.size` 前先走这里，确保锚点使用本次真实高度。
    private func prepareMenuForPresentation() {
        let granted = isAccessibilityTrusted()
        permissionWarningItem.isHidden = granted
        permissionWarningSeparator.isHidden = granted
        refreshRecentlyClosed()
        rebuildAddItemsMenu()
        refreshCheckmarks()
        refreshInstallUpdateItem(allowsLayoutChange: true)
        // 没点确认就关菜单 = 作废：什么都不写，下次打开一切从系统真值重新起步。
        // （否则「随手拨一下看看」也会招来一次 killall Dock——关个菜单屏幕突然闪一下，
        // 正是这次要消除的怪异感。）
        //
        // **作废放在「打开时」而不是 `menuDidClose`**，是为了不依赖确认控件的形态。
        // 现在的确认是自定义 view 里的 `NSButton`，action 直接发送，放哪儿都安全；
        // 但只要有人把它改回普通 `NSMenuItem`，`menuDidClose` 就会变成陷阱——AppKit 的顺序是
        // 先关菜单、`menuDidClose` 回调、**然后**才发送菜单项 action，草稿会赶在确认之前
        // 被清空，`commitDraft()` 拿到 nil，整个确认功能静默失效（本轮踩过并修掉）。
        taskbarSizeSliderView.sync(height: store.dockPanelHeight)
        rebuildTaskbarScreenMenu()
        rebuildDesktopBoxesMenu()
    }

    /// 重建「单/多屏模式 ▸」。**只从 `prepareMenuForPresentation` 调**——它是唯一
    /// 允许改行显隐的路径（菜单在屏时增删行会让任务条锚点漂移）。
    private func rebuildTaskbarScreenMenu() {
        let presentation = TaskbarScreenMenuPresentation(
            placement: store.taskbarScreenPlacement,
            connectedScreens: connectedScreensCache
        )
        taskbarScreenItem.isHidden = presentation.isHidden
        taskbarScreenMenu.removeAllItems()
        for row in presentation.rows {
            switch row {
            case .header(let title):
                // 组标题同主菜单那两条：disabled + attributedTitle（二级标签色），不设 keyEquivalent。
                let header = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                header.attributedTitle = Self.sectionTitle(title)
                header.isEnabled = false
                taskbarScreenMenu.addItem(header)
            case .separator:
                taskbarScreenMenu.addItem(.separator())
            case .option(let item):
                let menuItem = NSMenuItem(
                    title: item.title,
                    action: #selector(selectTaskbarScreen(_:)),
                    keyEquivalent: ""
                )
                menuItem.target = self
                // 选择以 token 字符串走 representedObject。**不能用 ClosureMenuItem**：
                // `AppMenuFragments.swift` 只编进 app target，本文件在测试 target 也编译。
                menuItem.representedObject = item.selection.token
                menuItem.state = item.isChecked ? .on : .off
                // Options sit one step in from their group header.
                menuItem.indentationLevel = 1
                // Same line, not `NSMenuItem.subtitle`: a subtitle makes the row taller than its siblings.
                if let hint = item.hint {
                    menuItem.attributedTitle = Self.titleWithHint(
                        item.title,
                        hint,
                        alignedAfter: TaskbarScreenMenuPresentation.pinnedTitlePrefix
                    )
                }
                taskbarScreenMenu.addItem(menuItem)
            }
        }
    }

    /// 系统读取在服务专用队列执行。任务条菜单按左上角定位，显示后改高度会让底边漂移，
    /// 所以那条路径只更新缓存；状态栏菜单没有这个锚点约束，可以就地吸收新真值。
    /// （登录项那半 2026-08-24 随去重删过一轮，owner 复议登录项回菜单后一并恢复。）
    private func refreshSystemTruth() {
        systemTruthRefreshTask?.cancel()
        let settingsCoordinator = settingsCoordinator
        systemTruthRefreshTask = Task { @MainActor [weak self] in
            let accepted = await settingsCoordinator.refreshLaunchAtLoginState()
            guard let self,
                  !Task.isCancelled,
                  self.isMenuOpen,
                  !self.isPresentedFromTaskbar else { return }
            if accepted {
                self.refreshCheckmarks(allowsLayoutChange: false)
            }
        }
    }

    /// `allowsLayoutChange` = 本次刷新可不可以增删菜单行。展示前（`prepareMenuForPresentation`）
    /// 可以，异步真值回来时**不可以**——理由见 `refreshLaunchAtLoginState`。
    private func refreshCheckmarks(allowsLayoutChange: Bool = true) {
        refreshLaunchAtLoginState(allowsLayoutChange: allowsLayoutChange)
        refreshLayoutStates()
    }

    private func refreshLaunchAtLoginState(allowsLayoutChange: Bool) {
        let presentation = LaunchAtLoginMenuPresentation(state: settingsCoordinator.launchAtLoginState)
        launchAtLoginItem.title = presentation.title
        launchAtLoginItem.state = presentation.isChecked ? .on : .off
        launchAtLoginItem.isEnabled = presentation.isEnabled
        // 菜单已经在屏幕上时**只改文字与勾选，绝不增删行**。登录项处于 `.requiresApproval`
        //（刚注册、等系统设置里批准）时这一行会冒出来，异步真值回来得晚，行一多菜单高度就变——
        // 用户看到的是"内容自己跳了一下"，而任务条那条路径按左上角定位，高度一变底边还会漂。
        // 迟一轮不要紧：下次 `prepareMenuForPresentation` 在菜单显示**之前**会补上。
        guard allowsLayoutChange else { return }
        openLoginItemsSettingsItem.isHidden = !presentation.showsSettingsItem
    }

    /// 「安装 vX.Y.Z…」行的唯一刷新入口。`allowsLayoutChange` = 本次刷新可不可以改行的显隐：
    /// 展示前（`prepareMenuForPresentation`）与菜单关着时可以，菜单开着时**不可以**——
    /// 增删行会改菜单高度，任务条那条路径按左上角定位，底边会从任务条上沿漂走。
    /// 迟一轮不要紧：下次 `prepareMenuForPresentation` 在菜单显示**之前**会补上。
    private func refreshInstallUpdateItem(allowsLayoutChange: Bool) {
        // 有一版在等着装的时候，这行直接写出版本号并挂一个红点（owner 2026-08-20 画的样子）——
        // 「安装 0.9.2…」加个红点是一条消息；主动的「检查更新…」入口只在设置窗口（2026-08-24）。
        if let version = settingsCoordinator.pendingUpdateVersion {
            let title = String(format: String(localized: "Install %@…"), version)
            installUpdateItem.title = title
            installUpdateItem.attributedTitle = Self.pendingUpdateTitle(title)
            // 那个「●」在 VoiceOver 里会被念成「实心圆」，所以另给一句人话。
            installUpdateItem.setAccessibilityLabel(
                String(format: String(localized: "Install %@ — update available"), version)
            )
            // 可用态归 Sparkle：正在下载 / 安装时它自己会报 false，不再维护"在飞"标志。
            installUpdateItem.isEnabled = settingsCoordinator.canCheckForUpdates
            if allowsLayoutChange { installUpdateItem.isHidden = false }
        } else {
            // ⚠️ attributedTitle 必须清回 nil。留着的话 `title` 再怎么改都不生效，
            // 这行会永远卡在上一次那个版本号上。
            installUpdateItem.attributedTitle = nil
            installUpdateItem.setAccessibilityLabel(nil)
            if allowsLayoutChange { installUpdateItem.isHidden = true }
        }
    }

    /// 两条分组标题的样式。**必须走 `attributedTitle`**：组标题是 `action: nil` 的 disabled 项，
    /// 没有 `textColor` 可设，系统按 disabled 画成菜单里最淡的一档，owner 2026-09-01 嫌太灰。
    /// 加深到 `secondaryLabelColor`——比可点的菜单项弱，但看得清；**不要为了变黑把它改成
    /// enabled**，那样鼠标划过会高亮成蓝条，而组标题不高亮是对的（owner 2026-08-04）。
    ///
    /// ⚠️ 字体必须显式给：`attributedTitle` 不给就掉成系统默认字号（同 `pendingUpdateTitle`）。
    /// ⚠️ 设了 `attributedTitle` 之后**再赋 `title` 不生效**，更新标题也得走这里。
    private static func sectionTitle(_ text: String) -> NSAttributedString {
        NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
    }

    /// Title followed by grey hint text on the same line. The hint starts where the screen name
    /// starts on the rows below (`prefix` = 「固定在 」): the gap after the title is one space
    /// kerned out by however much narrower the title is than the prefix. A title wider than the
    /// prefix (English) just gets the plain space.
    /// Fonts and colours must be explicit, same as `sectionTitle` — an attributed title without
    /// them falls back to black at the default size and vanishes in dark menus.
    private static func titleWithHint(_ title: String, _ hint: String, alignedAfter prefix: String) -> NSAttributedString {
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.labelColor
        ]
        // Measured without trailing whitespace on either side, so both widths mean the same thing.
        let prefixWidth = (prefix.trimmingCharacters(in: .whitespaces) as NSString).size(withAttributes: titleAttributes).width
        let titleWidth = (title as NSString).size(withAttributes: titleAttributes).width
        var gapAttributes = titleAttributes
        gapAttributes[.kern] = max(0, prefixWidth - titleWidth)
        let text = NSMutableAttributedString(string: title, attributes: titleAttributes)
        text.append(NSAttributedString(string: " ", attributes: gapAttributes))
        text.append(NSAttributedString(
            string: hint,
            attributes: [
                .font: NSFont.menuFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
        ))
        return text
    }

    /// 「安装 X.Y.Z…」+ 右上角一个红点。
    ///
    /// ⚠️ **标题部分必须显式给颜色和字体**：`attributedTitle` 不给就是死黑 + 系统默认字号，
    /// 深色菜单下直接看不见。红点这里可以是真红色——菜单背景不是菜单栏，
    /// 没有菜单栏图标那条 template 反色的约束（那一条见 `statusItemImage(badged:)`）。
    private static func pendingUpdateTitle(_ title: String) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: title,
            attributes: [
                .font: NSFont.menuFont(ofSize: 0),
                .foregroundColor: NSColor.labelColor
            ]
        )
        text.append(NSAttributedString(
            string: "●",
            attributes: [
                .font: NSFont.systemFont(ofSize: 7),
                .foregroundColor: NSColor.systemRed,
                // 抬到文字右上角，贴着最后一个字符——owner 画的就是这个位置。
                .baselineOffset: 5
            ]
        ))
        return text
    }

    /// 菜单栏图标：有待装的新版时点一个小圆点。
    ///
    /// **必须和菜单项分开刷**——菜单项只在菜单将开时同步，而这个点的全部意义就是
    /// 「菜单没打开时也看得见」。所以它挂在 `settingsCoordinator` 的变更订阅上。
    private func refreshStatusItemBadge() {
        let hasUpdate = settingsCoordinator.pendingUpdateVersion != nil
        let image = menuBarHub.statusTrioImage(statusItem.button, hasUpdate)
            ?? Self.statusItemImage(badged: hasUpdate, iconSet: store.iconSet)
        statusItem.button?.image = image
        let hasLyric = !(lastMenuBarLyric?.isEmpty ?? true)
        statusItem.length = (hasLyric || (image?.size.width ?? 0) > 22)
            ? NSStatusItem.variableLength
            : NSStatusItem.squareLength
    }

    /// Status items live in a fixed 22 pt working area. Scale the classic symbol and the drawn
    /// asset to the trio renderer's 20 pt height so switching presets doesn't change icon weight.
    private static func scaledToMenuBarHeight(_ image: NSImage) -> NSImage? {
        guard image.size.height > 0 else { return nil }
        let copy = image.copy() as? NSImage ?? image
        let height: CGFloat = 20
        copy.size = NSSize(width: image.size.width * height / image.size.height, height: height)
        return copy
    }

    /// 状态栏图标。`badged` 时在右上角画一个小圆点。
    ///
    /// ⚠️ **整张图仍然是 template**（单色，由系统按明暗和高亮自动反色）。圆点做不成红色：
    /// 红点要求 `isTemplate = false`，那会一并丢掉系统的自动反色，深色菜单栏和菜单展开时
    /// 的高亮底上图标都会糊掉。所以用「先挖空一圈、再填实心点」的画法让它和图形本体分开，
    /// 靠形状而不是颜色让人看见。
    private static func statusItemImage(badged: Bool, iconSet: IconSet) -> NSImage? {
        let drawn = iconSet != .classic ? NSImage(named: "MenuBarIcon") : nil
        let symbol = NSImage(systemSymbolName: iconSet == .classic ? IconSet.classicMenuBarSymbol : "rectangle.3.offgrid.fill",
                             accessibilityDescription: "KatiKati")?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 16, weight: .regular))
        let base = drawn.flatMap(Self.scaledToMenuBarHeight) ?? symbol
        guard let base else { return nil }
        base.isTemplate = true
        guard badged else {
            base.accessibilityDescription = "KatiKati"
            return base
        }

        let size = base.size
        let image = NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)

            let diameter = max(3.5, size.width * 0.24)
            let dot = NSRect(
                x: rect.maxX - diameter,
                y: rect.maxY - diameter,
                width: diameter,
                height: diameter
            )
            // 先把点周围掏空一圈，再填实心——否则单色的点贴在同样单色的图形上会连成一片。
            let moat = dot.insetBy(dx: -1.2, dy: -1.2)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: moat).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            NSColor.black.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = String(localized: "KatiKati — update available")
        return image
    }

    @objc private func toggleLaunchAtLogin() {
        guard let enable = LaunchAtLoginMenuModel.requestedEnabledValue(afterSelecting: settingsCoordinator.launchAtLoginState) else { return }
        if case .failure(let error) = settingsCoordinator.setLaunchAtLogin(enable) {
            presentError(title: String(localized: "Couldn’t Change Open at Login"), message: error.localizedDescription)
        }
        refreshCheckmarks()
    }

    @objc private func selectTaskbarScreen(_ sender: NSMenuItem) {
        guard let token = sender.representedObject as? String,
              let selection = TaskbarScreenMenuPresentation.Selection(token: token) else { return }
        switch selection {
        case .followMouse:
            store.setTaskbarScreenPlacement(.followMouse)
        case .allScreens:
            store.setTaskbarScreenPlacement(.allScreens)
        case .allScreensPerDisplay:
            store.setTaskbarScreenPlacement(.allScreensPerDisplay)
        case .screen(let uuid):
            // name 只是展示快照：在场屏取去重后的展示名；重选那块断开的屏时沿用旧快照。
            let name = connectedScreensCache.first(where: { $0.uuid == uuid })?.title
                ?? store.taskbarScreenPlacement.pinnedSelection?.name
                ?? ""
            store.setTaskbarScreenPlacement(.pinned(PinnedScreenSelection(uuid: uuid, name: name)))
        }
    }

    @objc private func openLoginItemsSettings() {
        settingsCoordinator.openLoginItemsSettings()
    }

    /// Sparkle 自带全套结果界面，而且用户主动发起的检查它保证会置前，
    /// 所以这里既不用 `NSAlert`、也不用 `runModalInForeground`。
    /// 只从「安装 vX.Y.Z…」触发：对一版已就绪的更新，`checkForUpdates()` 就是「继续安装」；
    /// 主动检查的入口在设置窗口（2026-08-24 菜单去重）。
    @objc private func installPendingUpdate() {
        menu.cancelTrackingWithoutAnimation()
        settingsCoordinator.checkForUpdates()
    }

    @objc private func openAccessibilitySettings() {
        onRequestAccessibility()
        guard let url = AccessibilitySettingsLink.url else { return }
        NSWorkspace.shared.open(url)
    }


    private func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "OK"))
        Self.runModalInForeground(alert)
    }

    /// 钨极是 `.accessory` 应用（无程序坞图标）。这类应用直接 `runModal()` 时**不会**把自己
    /// 带到前台，弹窗会落在当前前台应用的窗口后面——用户点了菜单项却看不到任何反应，
    /// 表现和「功能坏了」完全一样（真实用户就是这么报的「检查更新失效」）。
    /// 只要前台有任何窗口就中招，也就是几乎总是中招。
    ///
    /// `AppDelegate` 里每个 `runModal()` / 面板展示之前都调了 `NSApp.activate`，
    /// 唯独状态菜单这四处漏了。所有弹窗一律走这里，别再各自 `runModal()`。
    @discardableResult
    private static func runModalInForeground(_ alert: NSAlert) -> NSApplication.ModalResponse {
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal()
    }

    @objc private func showDebugConsole() { onShowDebugConsole() }
    @objc private func exportDebugSnapshot() { onExportDebugSnapshot() }
    @objc private func showMusicQuickControls() {
        guard let button = statusItem.button else { return }
        MusicQuickControlsPopoverController.shared.show(relativeTo: button)
    }

    @objc private func showSettings() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [onShowSettings] in onShowSettings() }
    }
    @objc private func restoreClosedApp(_ sender: NSMenuItem) {
        guard let restore = sender.representedObject as? (() -> Void) else { return }
        restore()
    }
    @objc private func quit() { onQuit() }

    // MARK: - Layout submenu (Phase 6)

    private func configureLayoutMenu() {
        layoutMenu.removeAllItems()
        layoutMenu.addItem(Self.headerItem(String(localized: "Layout Mode")))
        for mode in BarLayoutMode.allCases {
            let item = NSMenuItem(title: Self.layoutModeTitle(mode), action: #selector(selectLayoutMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
            item.indentationLevel = 1
            layoutModeItems[mode] = item
            layoutMenu.addItem(item)
        }
        layoutMenu.addItem(.separator())
        let edgeHeader = Self.headerItem(Self.edgeSectionTitle(for: store.stripPlacementMap.global))
        edgeHeaderItem = edgeHeader
        layoutMenu.addItem(edgeHeader)
        bottomEdgeItems = [
            (PanelLayoutMetrics.floatingBottomGap, String(localized: "Floating")),
            (PanelLayoutMetrics.huggingBottomGap, String(localized: "Hugging")),
        ].map { gap, title in
            let item = NSMenuItem(title: title, action: #selector(selectBottomEdge(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = Double(gap)
            item.indentationLevel = 1
            layoutMenu.addItem(item)
            return (gap, item)
        }
        layoutMenu.addItem(.separator())
        let settingsItem = NSMenuItem(title: String(localized: "Layout Settings…"), action: #selector(showLayoutSettings), keyEquivalent: "")
        settingsItem.target = self
        layoutMenu.addItem(settingsItem)
        layoutItem.submenu = layoutMenu
        refreshLayoutStates()
    }

    /// State only — never adds/removes rows, so it is safe while the menu is open.
    /// A custom bottom gap (slider) checks neither preset.
    private func refreshLayoutStates() {
        let placement = store.stripPlacementMap.global
        layoutModeItems[.windows]?.title = Self.layoutModeTitle(.windows, isVertical: placement.isVertical)
        edgeHeaderItem?.attributedTitle = Self.sectionTitle(Self.edgeSectionTitle(for: placement))
        for (mode, item) in layoutModeItems {
            item.state = mode == store.barLayoutMode ? .on : .off
        }
        for entry in bottomEdgeItems {
            entry.item.state = entry.gap == store.bottomGap ? .on : .off
        }
        for (option, item) in positionItems {
            item.state = option == placement ? .on : .off
        }
        customizeLayoutItem.state = isEditModeActive() ? .on : .off
    }

    private static func headerItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = sectionTitle(title)
        item.isEnabled = false
        return item
    }

    private func configurePositionMenu() {
        positionMenu.removeAllItems()
        let titles: [StripPlacement: String] = [
            .bottom: String(localized: "Bottom"),
            .left: String(localized: "Left"),
            .right: String(localized: "Right"),
        ]
        positionItems = Dictionary(uniqueKeysWithValues: StripPlacement.allCases.map { option in
            let item = NSMenuItem(title: titles[option] ?? option.rawValue, action: #selector(selectStripPlacement(_:)), keyEquivalent: "")
            item.target = self; item.representedObject = option.rawValue
            positionMenu.addItem(item)
            return (option, item)
        })
        positionItem.submenu = positionMenu
    }

    private func rebuildAddItemsMenu() {
        addItemsMenu.removeAllItems()
        func addRow(_ title: String, raw: String, visible: Bool, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: ""); item.target = self
            item.representedObject = raw; item.state = visible ? .on : .off; item.indentationLevel = 1
            addItemsMenu.addItem(item)
        }
        addItemsMenu.addItem(Self.headerItem(String(localized: "Widgets")))
        let layout = store.dockSlotLayout
        for s in BarSection.canonicalOrder where s != .launcher && s != .apps {
            let slotVisible = layout.items.contains { $0.item.section == s && !$0.isHidden }
            addRow(WidgetCatalog.localizedTitle(for: s), raw: s.rawValue, visible: slotVisible, action: #selector(toggleWidgetSectionFromMenu(_:)))
        }
        addItemsMenu.addItem(.separator())
        addItemsMenu.addItem(Self.headerItem(String(localized: "Utilities")))
        let utilityLayout = store.dockSlotLayout
        for k in DockUtilityKind.allCases {
            guard let item = DockSlotItem(rawValue: k.rawValue) else { continue }
            let visible = utilityLayout.visibleItems.contains(item)
            addRow(k.title, raw: k.rawValue, visible: visible, action: #selector(toggleUtilityFromMenu(_:)))
        }
    }

    static func layoutModeTitle(_ mode: BarLayoutMode, isVertical: Bool = false) -> String {
        switch mode {
        case .windows: return isVertical ? String(localized: "Full Height") : String(localized: "Full Width")
        case .split3: return String(localized: "Split 3")
        case .split4: return String(localized: "Split 4")
        case .split5: return String(localized: "Split 5")
        case .centered: return String(localized: "Centered")
        }
    }

    static func edgeSectionTitle(for placement: StripPlacement) -> String {
        switch placement {
        case .bottom: return String(localized: "Bottom Edge")
        case .left: return String(localized: "Left Edge")
        case .right: return String(localized: "Right Edge")
        }
    }

    @objc private func selectLayoutMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = BarLayoutMode(rawValue: raw) else { return }
        store.setBarLayoutMode(mode)
        refreshLayoutStates()
    }

    @objc private func selectBottomEdge(_ sender: NSMenuItem) {
        guard let gap = sender.representedObject as? Double else { return }
        store.setBottomGap(CGFloat(gap))
        refreshLayoutStates()
    }

    @objc private func showLayoutSettings() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [onShowLayoutSettings] in onShowLayoutSettings() }
    }

    @objc private func selectStripPlacement(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let p = StripPlacement(rawValue: raw) else { return }
        store.setStripPlacement(p); refreshLayoutStates()
    }
    @objc private func toggleWidgetSectionFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let s = BarSection(rawValue: raw) else { return }
        guard let item = store.dockSlotLayout.items.first(where: { $0.item.section == s })?.item else { return }
        let visible = store.dockSlotLayout.visibleItems.contains(item)
        store.setDockSlotItem(item, hidden: visible)
    }
    @objc private func toggleUtilityFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let k = DockUtilityKind(rawValue: raw) else { return }
        guard let item = DockSlotItem(rawValue: k.rawValue) else { return }
        store.setDockSlotItem(item, hidden: store.dockSlotLayout.visibleItems.contains(item))
    }
    @objc private func toggleDockEditMode() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [onToggleEditMode] in onToggleEditMode() }
    }

    private func rebuildDesktopBoxesMenu() {
        desktopBoxesMenu.removeAllItems()
        let enabled = desktopBoxes.isEnabled()

        let toggleItem = NSMenuItem(
            title: String(localized: "Enable Desktop Boxes"),
            action: #selector(toggleDesktopBoxesEnabledFromMenu),
            keyEquivalent: ""
        )
        toggleItem.target = self
        toggleItem.state = enabled ? .on : .off
        desktopBoxesMenu.addItem(toggleItem)

        if enabled {
            desktopBoxesMenu.addItem(.separator())
            let addItem = NSMenuItem(
                title: String(localized: "Add Folder Box…"),
                action: #selector(addDesktopFolderBoxFromMenu),
                keyEquivalent: ""
            )
            addItem.target = self
            desktopBoxesMenu.addItem(addItem)

            let starterItem = NSMenuItem(
                title: String(localized: "Create Starter Box"),
                action: #selector(createStarterBoxFromMenu),
                keyEquivalent: ""
            )
            starterItem.target = self
            desktopBoxesMenu.addItem(starterItem)

            let organizeItem = NSMenuItem(
                title: String(localized: "Auto-Organize Folder…"),
                action: #selector(autoOrganizeDesktopFolderFromMenu),
                keyEquivalent: ""
            )
            organizeItem.target = self
            desktopBoxesMenu.addItem(organizeItem)

            if desktopBoxes.hasBoxes() {
                desktopBoxesMenu.addItem(.separator())
                let revealItem = NSMenuItem(
                    title: String(localized: "Quick Reveal Desktop Boxes"),
                    action: #selector(toggleDesktopQuickRevealFromMenu),
                    keyEquivalent: ""
                )
                revealItem.target = self
                desktopBoxesMenu.addItem(revealItem)

                let hideTitle = desktopBoxes.isHiddenAll()
                    ? String(localized: "Show All Desktop Boxes")
                    : String(localized: "Hide All Desktop Boxes")
                let hideItem = NSMenuItem(
                    title: hideTitle,
                    action: #selector(toggleDesktopHideAllFromMenu),
                    keyEquivalent: ""
                )
                hideItem.target = self
                desktopBoxesMenu.addItem(hideItem)
            }
        }

        desktopBoxesMenu.addItem(.separator())
        let settingsMenuItem = NSMenuItem(
            title: String(localized: "Desktop Boxes Settings…"),
            action: #selector(openDesktopBoxesSettingsFromMenu),
            keyEquivalent: ""
        )
        settingsMenuItem.target = self
        desktopBoxesMenu.addItem(settingsMenuItem)
    }

    @objc private func toggleDesktopBoxesEnabledFromMenu() {
        desktopBoxes.setEnabled(!desktopBoxes.isEnabled())
    }

    @objc private func addDesktopFolderBoxFromMenu() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [desktopBoxes] in desktopBoxes.addFolderBox() }
    }

    @objc private func createStarterBoxFromMenu() {
        desktopBoxes.createStarterInboxBox()
    }

    @objc private func autoOrganizeDesktopFolderFromMenu() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [desktopBoxes] in desktopBoxes.autoOrganizeFolder() }
    }

    @objc private func toggleDesktopQuickRevealFromMenu() {
        DispatchQueue.main.async { [desktopBoxes] in desktopBoxes.toggleQuickReveal() }
    }

    @objc private func toggleDesktopHideAllFromMenu() {
        desktopBoxes.toggleHideAll()
    }

    @objc private func openDesktopBoxesSettingsFromMenu() {
        menu.cancelTrackingWithoutAnimation()
        DispatchQueue.main.async { [desktopBoxes] in desktopBoxes.openSettings() }
    }
}


// MARK: - ML-5: menu-bar quick controls

/// Three circular toggles plus a Settings row. Flip the lock-screen switch posts the shared surface
/// notification; the lock card controller lives in the app target and reacts to it, so this file stays
/// dual-compiled with the test target.
struct MusicQuickControlsView: View {
    @AppStorage(DesktopCanvasConfig.enabledKey) private var desktopEnabled = true
    @AppStorage(MusicSurfaceConfig.enabledKey) private var musicEnabled = true
    @AppStorage(MusicSurfaceConfig.lockScreenCardKey) private var lockCardEnabled = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                toggle("Desktop", symbol: "macwindow.on.rectangle", isOn: $desktopEnabled)
                toggle("Now Playing", symbol: "music.note", isOn: $musicEnabled)
                toggle("Lock Screen", symbol: "lock.fill", isOn: $lockCardEnabled)
            }
            .frame(maxWidth: .infinity, alignment: .center)

            Divider()

            Button {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                HStack {
                    Text("Settings…")
                    Spacer()
                    Image(systemName: "gearshape")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
        }
        .padding(14)
        .frame(width: 232)
        .onChange(of: lockCardEnabled) { _, _ in
            MusicSurfaceConfig.notifyChange()
        }
    }

    private func toggle(_ title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        VStack(spacing: 4) {
            Button {
                isOn.wrappedValue.toggle()
                MusicSurfaceConfig.notifyChange()
            } label: {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                    .frame(width: 42, height: 42)
                    .background(
                        Circle().fill(isOn.wrappedValue ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.06))
                    )
                    .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(title))
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(isOn.wrappedValue ? String(localized: "On") : String(localized: "Off"))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(isOn.wrappedValue ? Color.accentColor : .secondary)
        }
        .frame(width: 62)
    }
}

@MainActor
final class MusicQuickControlsPopoverController: NSObject, NSPopoverDelegate {
    static let shared = MusicQuickControlsPopoverController()

    private var popover: NSPopover?

    func show(relativeTo button: NSStatusBarButton) {
        let popover = popover ?? {
            let created = NSPopover()
            created.behavior = .transient
            created.animates = true
            created.contentViewController = NSHostingController(rootView: MusicQuickControlsView())
            created.delegate = self
            self.popover = created
            return created
        }()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }
}
