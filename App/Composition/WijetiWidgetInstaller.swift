import Foundation

/// The one place that turns a Wijeti preset into a KatiKati widget, whether it came from a Settings
/// row or from a `wijeti://add-widget` URL. Both paths end in the same call, so they cannot drift.
@MainActor
enum WijetiWidgetInstaller {
    /// Adds (or re-themes) the preset's host widget and returns whether anything was written.
    ///
    /// Refuses while the desktop surface belongs to Wijeti: a KatiKati widget drawn under a surface
    /// Wijeti owns would be a half-add — saved, persisted, and invisible.
    @discardableResult
    static func install(_ preset: WijetiWidgetPreset) -> Bool {
        guard !SurfaceDelegation.isDelegated(.desktopWidgets) else { return false }
        guard let coordinator = DesktopCanvasManager.shared.activeCoordinator else { return false }
        return coordinator.installWijetiPreset(preset)
    }
}
