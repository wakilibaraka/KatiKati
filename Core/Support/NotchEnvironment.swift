import CoreGraphics
import Foundation

// Phase 1.3a of Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md — one read-only description of a notch surface,
// plus typed actions, so views and presets stop deriving decisions from the preset's identity.
//
// The snapshot is a value: built by the host each time it draws, never a second source of live data and
// never a write path. Services stay where they are; actions name an intent and the host maps it onto the
// existing controller methods.
// Dual-compiled (App + Tests), no AppKit.

/// Everything a notch surface is allowed to know about itself in order to draw.
struct NotchEnvironmentSnapshot: Equatable, Sendable {
    /// Stable preset identity and the renderer it resolves to.
    let preset: NotchPresetID
    let route: NotchPresetRenderRoute
    let capabilities: NotchPresetCapabilities

    /// Surface state owned by the host.
    let isExpanded: Bool
    let activePage: NotchPage

    /// Geometry facts the shape and its content share.
    let hasHardwareNotch: Bool
    let closedSize: CGSize
    let openSize: CGSize

    /// Accessibility: the surface must not add its own motion when this is set.
    let reduceMotion: Bool

    init(
        preset: NotchPresetID,
        isExpanded: Bool,
        activePage: NotchPage,
        hasHardwareNotch: Bool,
        closedSize: CGSize,
        openSize: CGSize,
        reduceMotion: Bool
    ) {
        self.preset = preset
        self.route = NotchPresetRegistry.renderRoute(for: preset)
        self.capabilities = NotchPresetRegistry.descriptor(for: preset)?.capabilities ?? NotchPresetCapabilities()
        self.isExpanded = isExpanded
        self.activePage = activePage
        self.hasHardwareNotch = hasHardwareNotch
        self.closedSize = closedSize
        self.openSize = openSize
        self.reduceMotion = reduceMotion
    }

    init(
        skin: LiveIslandSkin,
        isExpanded: Bool,
        activePage: NotchPage,
        hasHardwareNotch: Bool,
        closedSize: CGSize,
        openSize: CGSize,
        reduceMotion: Bool
    ) {
        self.init(
            preset: NotchPresetID(skin),
            isExpanded: isExpanded,
            activePage: activePage,
            hasHardwareNotch: hasHardwareNotch,
            closedSize: closedSize,
            openSize: openSize,
            reduceMotion: reduceMotion
        )
    }

    /// The ear strip belongs to presets that declare it, and only on a display with a cutout to sit beside.
    var showsEarStrip: Bool { capabilities.supportsEarWidgets && isExpanded }

    /// FunNotch's header always offers Teleprompter; every other preset follows its global switch.
    var pagingAlwaysOffersTeleprompter: Bool { capabilities.drawsOwnShell }

    /// Liquid paints its own dark plate, so its content never follows the light appearance.
    var forcesDarkInk: Bool { route == .liquidShell }

    /// The page a navigation gesture targets, resolved from the host's current page.
    var navigationPage: NotchPage { activePage.navigationPage }
}

/// An intent a notch surface can raise. Presets and widgets emit these instead of calling the host.
enum NotchSurfaceAction: Equatable, Sendable {
    case open
    case close
    case toggleTools
    case stepPage(forward: Bool)
    case goToPage(NotchPage)
    case openShelf
    case openSettings
    case dismissActivity(String)
}

/// Where an intent is handled. One case per existing host entry point, so the router never invents a
/// parallel path: `NotchPanelController` already exposes open/collapse/page/tools/shelf/settings.
enum NotchActionDestination: Equatable, Sendable {
    case expand(page: NotchPage?)
    case collapse
    case page(NotchPage)
    case step(forward: Bool)
    case tools
    case shelf
    case settings
    case activity(String)
}

/// Pure action routing. The surface asks for an intent; the destination names the host operation that
/// already exists, so live and preview handle the same intent identically.
enum NotchActionRouter {
    static func destination(for action: NotchSurfaceAction, in environment: NotchEnvironmentSnapshot) -> NotchActionDestination {
        switch action {
        case .open:
            return .expand(page: nil)
        case .close:
            return .collapse
        case .toggleTools:
            // Already on Tools: the host collapses. Naming the page keeps that decision in the host.
            return environment.activePage == .studioHub ? .collapse : .tools
        case .stepPage(let forward):
            return .step(forward: forward)
        case .goToPage(let page):
            return .page(page)
        case .openShelf:
            return .shelf
        case .openSettings:
            return .settings
        case .dismissActivity(let id):
            return .activity(id)
        }
    }

    /// Whether the surface should offer the action at all. Pure, so a disabled control and the host
    /// agree; the host still guards every action it performs.
    static func isAvailable(_ action: NotchSurfaceAction, in environment: NotchEnvironmentSnapshot) -> Bool {
        switch action {
        case .open:
            return !environment.isExpanded
        case .close:
            return environment.isExpanded
        case .openShelf:
            return environment.route != .liquidShell
        case .openSettings, .toggleTools, .stepPage, .goToPage, .dismissActivity:
            return true
        }
    }
}
