import Foundation

/// A surface KatiKati can hand to Wijeti. The raw values match `BridgeSurface` in
/// `Vendor/WijetiBridge/WijetiBridge.swift`, so one string means one thing on both sides.
/// Permanent canvas ownership split: Wijeti owns wallpaper, lock screen and desktop feature
/// widgets. KatiKati keeps Dock II, SideDeck, EdgeBar, Notch and Finder Desktop Folder Boxes.
enum CanvasOwnership {
    static let wijetiOwnsCanvas = true
}

enum DelegatedSurface: String, CaseIterable, Codable, Sendable {
    case wallpaper
    case desktopWidgets
    case lockScreen
    case displayAppearance

    /// One preference per surface: delegating the wallpaper must not silently hand over the lock
    /// screen as well.
    var defaultsKey: String { "com.katikati.wijeti.delegated.\(rawValue)" }

    /// Titles reuse existing catalog keys where they already exist, so a hand-off row costs a
    /// translation only when it introduces a word.
    var title: String {
        switch self {
        case .wallpaper: return String(localized: "Wallpaper")
        case .desktopWidgets: return String(localized: "Desktop")
        case .lockScreen: return String(localized: "Lock screen")
        case .displayAppearance: return String(localized: "Appearance")
        }
    }

    var bridgeSurface: BridgeSurface {
        BridgeSurface(rawValue: rawValue) ?? .wallpaper
    }
}

extension Notification.Name {
    /// Posted whenever a surface is handed to Wijeti or taken back. Posted on the main queue by
    /// the settings rows; readers reconcile their own rendering.
    static let surfaceDelegationChanged = Notification.Name("com.katikati.surfaceDelegationChanged")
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

    /// Whether KatiKati may paint anything on the desktop itself right now.
    ///
    /// The desktop surface is shared with Wijeti, and it is not only the boxes and to-dos: the
    /// music panels sit on the same desktop-icon layer. Every desktop painter asks this one
    /// question, so a hand-off hides them together instead of leaving music cards under Wijeti's
    /// widgets.
    static func paintsDesktop(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        !isDelegated(.desktopWidgets, defaults: defaults, environment: environment)
    }

    static func setDelegated(
        _ surface: DelegatedSurface,
        _ delegated: Bool,
        defaults: UserDefaults = .standard
    ) {
        defaults.set(delegated, forKey: surface.defaultsKey)
        // Every surface that can start or stop lives somewhere else: the wallpaper engine, the
        // desktop canvas, the lock cards. One notification lets each of them reconcile itself
        // instead of every settings row knowing about every subsystem.
        NotificationCenter.default.post(name: .surfaceDelegationChanged, object: surface)
    }

    /// Bridge form, ordered like `allCases` so the published JSON is stable.
    static func bridgeSurfaces(
        defaults: UserDefaults = .standard,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [BridgeSurface] {
        delegatedSurfaces(defaults: defaults, environment: environment).map(\.bridgeSurface)
    }
}
