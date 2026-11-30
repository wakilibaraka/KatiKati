import AppKit
import Combine
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: AppSettingsStore
    private let coordinator: SettingsCoordinator
    /// 「通用」页那颗「重新打开新手引导」按钮。闭包注入：引导窗归 `AppDelegate` 开
    /// （必须直通 `showWelcomeWindow()`，见那边的注释）。
    private let onShowWelcomeGuide: () -> Void
    /// Slice B (OpenTaskbar behavior, MIT): copies the system Dock's pins into the kept apps.
    private let onImportDockPins: (() -> Int)?
    private let dockProfileActions: DockProfileActions?
    private let dockFrame: (NSScreen) -> CGRect?
    private var window: NSWindow?
    private var hostingView: NSHostingView<SettingsWindowView>?
    private var sessionSubscriptions: Set<AnyCancellable> = []
    /// The selected section; persisted by `SettingsTabState`, so a relaunch reopens on it.
    private let tabState = SettingsTabState()
    private static let frameAutosaveName = "KatiKatiSettings"

    init(
        store: AppSettingsStore,
        coordinator: SettingsCoordinator,
        onShowWelcomeGuide: @escaping () -> Void,
        onImportDockPins: (() -> Int)?,
        dockProfileActions: DockProfileActions?,
        dockFrame: @escaping (NSScreen) -> CGRect?
    ) {
        self.store = store
        self.coordinator = coordinator
        self.onShowWelcomeGuide = onShowWelcomeGuide
        self.onImportDockPins = onImportDockPins
        self.dockProfileActions = dockProfileActions
        self.dockFrame = dockFrame
    }

    func present() {
        let window = window ?? makeWindow()
        if window.isVisible && hostingView != nil {
            repairPlacement(center: false)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingView(
            rootView: SettingsWindowView(
                store: store,
                coordinator: coordinator,
                tabState: tabState,
                onShowWelcomeGuide: onShowWelcomeGuide,
                onImportDockPins: onImportDockPins,
                dockProfileActions: dockProfileActions
            )
        )
        // The sidebar draws under the titlebar; the hosting view's safe area keeps content clear of it.
        window.contentView = host
        hostingView = host
        repairPlacement(center: true)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.repairPlacement(center: false) }
            .store(in: &sessionSubscriptions)
        store.objectWillChange
            .debounce(for: .milliseconds(120), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.repairPlacement(center: false) }
            .store(in: &sessionSubscriptions)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 外部收尾入口（权限丢失挂起）。`close()` 会触发 `windowWillClose`，清理走那一条路。
    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window, notification.object as? NSWindow === window else { return }
        sessionSubscriptions.removeAll()
        window.contentView = NSView()
        hostingView = nil
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        repairPlacement(center: false)
    }

    /// Opens on `tab`: switches in place if the window is up, otherwise primes the shared state.
    func selectBeforePresenting(_ tab: SettingsTab) {
        tabState.selected = tab
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(
                x: 0, y: 0,
                width: SettingsMetrics.idealWindowWidth, height: SettingsMetrics.idealWindowHeight
            ),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentMinSize = NSSize(width: SettingsMetrics.minWindowWidth, height: SettingsMetrics.minWindowHeight)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // Free resize with a remembered frame, like System Settings. The first launch uses the
        // ideal size; `repairPlacement` pulls a frame saved on a vanished display back on-screen.
        if !window.setFrameUsingName(Self.frameAutosaveName) { window.center() }
        window.setFrameAutosaveName(Self.frameAutosaveName)
        window.level = .normal
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        self.window = window
        return window
    }

    private func repairPlacement(center: Bool) {
        guard let window, !window.inLiveResize else { return }
        let visibleFrames = NSScreen.screens.map(workArea)
        let preferred = preferredScreen().map(workArea)
        guard let repaired = AccessoryWindowPresentation.repairedFrame(
            windowFrame: window.frame,
            visibleFrames: visibleFrames,
            preferredVisibleFrame: preferred,
            isFirstPresentation: center
        ) else { return }
        window.setFrame(repaired, display: false)
    }

    private func workArea(on screen: NSScreen) -> CGRect {
        DockReserve.workArea(visible: screen.visibleFrame, screen: screen.frame, dock: dockFrame(screen))
    }

    private func preferredScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? window?.screen ?? NSScreen.main
    }
}
