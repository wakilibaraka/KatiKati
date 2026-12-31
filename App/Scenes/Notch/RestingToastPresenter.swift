import AppKit
import SwiftUI

// NR-4b — the one below-notch toast panel. App notification toasts, clipboard toasts, shortcut
// confirmations and transient Volume/Brightness/Keyboard HUDs all present here: measured dark-glass
// plate anchored directly below the resting notch, width clamped to the active screen's safe area.
// Interactive only while a toast is on screen: hover pauses the countdown and a click dismisses
// (or runs the optional action). No global monitor and no idle timer — the only scheduled work is
// the one-shot dismiss work for the toast that is visible.
// INPUT-HYGIENE: INTERACTIVE — hover-pause and tap-to-dismiss; ignoresMouseEvents must remain false.

@MainActor
final class RestingToastPresenter {
    static let shared = RestingToastPresenter()

    private var panel: NSPanel?
    private var timer = RestingToastTimer(duration: 0)
    private var dismissWork: DispatchWorkItem?
    private var actionHandler: (() -> Void)?
    private var lockObserversInstalled = false

    /// Present (or replace) the single toast. `notchFrame` is the AppKit frame of the resting notch
    /// capsule; nil anchors under the top-centre resting notch of the active screen.
    func show(_ content: RestingToastContent, below notchFrame: CGRect? = nil,
              displayID: CGDirectDisplayID? = nil, duration: TimeInterval,
              presentationTier: LiveEventPresentationTier = .peek,
              action: (() -> Void)? = nil) {
        installLockObservers()
        guard let screen = resolveScreen(displayID: displayID, notchFrame: notchFrame) else { return }
        let layout = RestingToastLayout.layout(
            title: content.title,
            detail: content.detail,
            screenWidth: screen.frame.width,
            hasIcon: !content.symbol.isEmpty,
            hasAction: content.actionTitle != nil && action != nil
        )
        guard layout.width > 0 else { return }
        let anchor = notchFrame ?? Self.restingNotchFrame(on: screen)
        self.actionHandler = action
        let view = RestingToastView(
            content: content,
            layout: layout,
            presentationTier: presentationTier,
            onHover: { [weak self] hovering in self?.hoverChanged(hovering) },
            onDismiss: { [weak self] in self?.hide(animated: true) },
            onAction: action == nil ? nil : { [weak self] in self?.invokeAction() }
        )
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: layout.width, height: layout.estimatedHeight)
        let measured = host.fittingSize
        let height = measured.height.isFinite && measured.height > 0 ? measured.height : layout.estimatedHeight
        let size = CGSize(width: layout.width, height: max(1, height))
        host.frame = NSRect(origin: .zero, size: size)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.contentView = host
        panel.ignoresMouseEvents = false
        let origin = RestingToastLayout.anchorOrigin(
            toastSize: size, notchFrame: anchor, screenFrame: screen.frame
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        timer = RestingToastTimer(duration: duration)
        timer.start(now: Date().timeIntervalSinceReferenceDate)
        scheduleDismiss()
    }

    /// Quick dismiss from any caller (notch collapse, screen lock, display retarget).
    func hide(animated: Bool) {
        dismissWork?.cancel(); dismissWork = nil
        timer.stop()
        actionHandler = nil
        guard let panel else { return }
        self.panel = nil
        if animated {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.18
                panel.animator().alphaValue = 0
            }, completionHandler: { panel.orderOut(nil) })
        } else {
            panel.orderOut(nil)
        }
    }

    private func invokeAction() {
        let handler = actionHandler
        hide(animated: true)
        handler?()
    }

    private func hoverChanged(_ hovering: Bool) {
        let now = Date().timeIntervalSinceReferenceDate
        if hovering {
            guard timer.pause(now: now) else { return }
            dismissWork?.cancel(); dismissWork = nil
        } else {
            guard timer.resume(now: now) else { return }
            scheduleDismiss()
        }
    }

    private func scheduleDismiss() {
        dismissWork?.cancel(); dismissWork = nil
        guard let deadline = timer.deadline else { return }
        let delay = max(0.01, deadline - Date().timeIntervalSinceReferenceDate)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            guard self.timer.hasExpired(now: Date().timeIntervalSinceReferenceDate) else { return }
            self.hide(animated: true)
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func installLockObservers() {
        guard !lockObserversInstalled else { return }
        lockObserversInstalled = true
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.hide(animated: false)
        }
        // Screen-lock only: sessionDidResignActive also fires on ordinary app switches.
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name("com.apple.screenIsLocked"),
                                                          object: nil, queue: .main) { [weak self] _ in
            self?.hide(animated: false)
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = false
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        return p
    }

    private func resolveScreen(displayID: CGDirectDisplayID?, notchFrame: CGRect?) -> NSScreen? {
        if let displayID, let match = NSScreen.screens.first(where: { Self.screenNumber($0) == displayID }) {
            return match
        }
        if let notchFrame {
            let center = CGPoint(x: notchFrame.midX, y: notchFrame.midY)
            if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return match
            }
        }
        return NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
    }

    private static func screenNumber(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    /// Resting notch capsule frame at the top centre of a screen: the hardware notch/cut-out row on
    /// a built-in display, or the menu bar/notch row on a notchless external display.
    static func restingNotchFrame(on screen: NSScreen) -> CGRect {
        let topHeight: CGFloat
        if screen.safeAreaInsets.top > 0 {
            topHeight = screen.safeAreaInsets.top
        } else {
            let menu = screen.frame.maxY - screen.visibleFrame.maxY
            topHeight = menu > 0 ? menu : NotchDesignSpec.fallbackHeight
        }
        let height = max(1, topHeight)
        return CGRect(x: screen.frame.midX - 155, y: screen.frame.maxY - height, width: 310, height: height)
    }
}
