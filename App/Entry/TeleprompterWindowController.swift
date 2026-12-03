import AppKit
import SwiftUI

// The floating presenter owns its window lifecycle, including AppKit's close button.

@MainActor
final class TeleprompterWindowController: NSObject, NSWindowDelegate {
    static let shared = TeleprompterWindowController()
    private var window: NSWindow?
    private let presenter = UUID()

    func show() {
        if window == nil {
            let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
                            styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
            w.title = String(localized: "Teleprompter")
            w.level = .floating
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.hidesOnDeactivate = false
            w.backgroundColor = .black
            w.contentView = NSHostingView(rootView: TeleprompterView(presenter: presenter, onHide: { [weak self] in
                self?.hide()
            }))
            w.setFrameAutosaveName("KatiKatiTeleprompter")
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        TeleprompterModel.shared.present(presenter, takeOver: true)
    }

    func hide() {
        window?.orderOut(nil)
        TeleprompterModel.shared.dismiss(presenter)
    }

    func windowWillClose(_ notification: Notification) {
        TeleprompterModel.shared.dismiss(presenter)
    }
}
