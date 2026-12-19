import AppKit
import SwiftUI

/// A small confirmation ("Keep Awake On") for actions fired from a shortcut, which otherwise give no sign
/// they ran. NR-4b: drawn on the shared below-notch toast surface (`RestingToastPresenter`), so it has
/// the resting notch's plate/rim/radius and never clips long localized copy.
@MainActor
final class ShortcutToastPresenter {
    /// What this presenter was last asked to say, and how many toasts it was asked for. Recorded on
    /// every call, so a headless test can prove the real presenter was reached.
    private(set) var lastMessage: String?
    private(set) var lastSymbol: String?
    private(set) var presentationCount = 0

    /// `renders: false` runs the real presentation path — recording the copy, one toast per call —
    /// but never orders a window, so tests can exercise this class without drawing on the screen.
    private let renders: Bool

    init(renders: Bool = true) {
        self.renders = renders
    }

    /// `seconds` lets a warning linger long enough to be read; confirmations keep the default.
    func show(_ message: String, symbol: String, seconds: TimeInterval = 1.1) {
        lastMessage = message
        lastSymbol = symbol
        presentationCount += 1
        guard renders else { return }
        RestingToastPresenter.shared.show(
            RestingToastContent(symbol: symbol, title: message),
            duration: max(0.4, seconds)
        )
    }
}
