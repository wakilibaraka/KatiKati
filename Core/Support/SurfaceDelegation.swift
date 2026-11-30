import Foundation

/// A surface KatiKati can hand to Wijeti. The raw values match `BridgeSurface` in
/// `Vendor/WijetiBridge/WijetiBridge.swift`, so one string means one thing on both sides.
enum DelegatedSurface: String, CaseIterable, Codable, Sendable {
    case wallpaper
    case desktopWidgets
    case lockScreen
    case displayAppearance

    /// One preference per surface: delegating the wallpaper must not silently hand over the lock
    /// screen as well.
    var defaultsKey: String { "com.katikati.wijeti.delegated.\(rawValue)" }

    var title: String {
        switch self {
        case .wallpaper: return "Wallpaper"
        case .desktopWidgets: return "Desktop widgets"
        case .lockScreen: return "Lock screen"
        case .displayAppearance: return "Display & appearance"
        }
    }

    var bridgeSurface: BridgeSurface {
        BridgeSurface(rawValue: rawValue) ?? .wallpaper
    }
}

/// Who owns a surface right now.
///
/// The preference is the user's answer; `DOCK_SURFACES_DELEGATED=1` force-enables every surface
/// on this machine for a live pass without touching anyone's saved settings.
enum SurfaceDelegation {
    static func isDelegated(
        _ surface: DelegatedSurface,
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        if DebugSwitch.surfacesDelegated.isEnabled(in: environment) { return true }
        return defaults.bool(forKey: surface.defaultsKey)
    }

    static func delegatedSurfaces(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DelegatedSurface] {
        DelegatedSurface.allCases.filter { isDelegated($0, defaults: defaults, environment: environment) }
    }

    static func setDelegated(
        _ surface: DelegatedSurface,
        _ delegated: Bool,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(delegated, forKey: surface.defaultsKey)
    }

    /// Bridge form, ordered like `allCases` so the published JSON is stable.
    static func bridgeSurfaces(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [BridgeSurface] {
        delegatedSurfaces(defaults: defaults, environment: environment).map(\.bridgeSurface)
    }
}
