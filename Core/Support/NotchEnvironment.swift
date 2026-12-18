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

    /// Whether the host currently shows this surface. A hidden surface draws nothing and must hold no
    /// live source (plan 1.3b).
    let isSurfaceVisible: Bool

    init(
        preset: NotchPresetID,
        isExpanded: Bool,
        activePage: NotchPage,
        hasHardwareNotch: Bool,
        closedSize: CGSize,
        openSize: CGSize,
        reduceMotion: Bool,
        isSurfaceVisible: Bool = true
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
        self.isSurfaceVisible = isSurfaceVisible
    }

    init(
        skin: LiveIslandSkin,
        isExpanded: Bool,
        activePage: NotchPage,
        hasHardwareNotch: Bool,
        closedSize: CGSize,
        openSize: CGSize,
        reduceMotion: Bool,
        isSurfaceVisible: Bool = true
    ) {
        self.init(
            preset: NotchPresetID(skin),
            isExpanded: isExpanded,
            activePage: activePage,
            hasHardwareNotch: hasHardwareNotch,
            closedSize: closedSize,
            openSize: openSize,
            reduceMotion: reduceMotion,
            isSurfaceVisible: isSurfaceVisible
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

/// What a surface actually draws, and therefore what it is allowed to keep live (plan 1.3b).
struct NotchDemand: OptionSet, Sendable {
    let rawValue: Int

    /// The shared activity feed (clock, media, timers) that the closed strip and the header read.
    static let activity = NotchDemand(rawValue: 1 << 0)
    /// User ear widgets: they read telemetry and need the meter running while they are drawn.
    static let earWidgets = NotchDemand(rawValue: 1 << 1)
    /// The per-display peripheral feed (battery buddy, devices card).
    static let devices = NotchDemand(rawValue: 1 << 2)
    /// System telemetry meters (CPU/memory/disk/network), needed by System tiles and the tools page.
    static let systemMonitor = NotchDemand(rawValue: 1 << 3)
    /// Calendar-backed content (agenda tile, meeting context).
    static let calendar = NotchDemand(rawValue: 1 << 4)
    /// The active page's own body. Only one page is drawn at a time, so only one page is demanded.
    static let pageContent = NotchDemand(rawValue: 1 << 5)
}

/// Pure demand contract shared by live and preview. A surface that is hidden demands nothing; a closed
/// strip demands only what its closed shape draws; expansion adds the page's own sources.
enum NotchDemandPolicy {
    static func demand(for environment: NotchEnvironmentSnapshot) -> NotchDemand {
        guard environment.isSurfaceVisible else { return [] }
        var demand: NotchDemand = [.activity, .pageContent]
        if environment.capabilities.supportsEarWidgets {
            demand.insert(.earWidgets)
        }
        guard environment.isExpanded else { return demand }
        demand.insert(.devices)
        demand.insert(.systemMonitor)
        if environment.navigationPage == .home {
            demand.insert(.calendar)
        }
        return demand
    }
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

/// Shared presenter ownership stack for Notch ↔ Floating Window tear-off & dock-back handoffs
/// (Teleprompter Studio, Floating Lyrics, Floating Shelf Basket).
struct PresenterHandoffStack: Equatable, Sendable {
    private(set) var presenters: [UUID] = []
    private(set) var activePresenter: UUID?

    var isEmpty: Bool { presenters.isEmpty }

    mutating func present(_ id: UUID, takeOver: Bool = false) {
        if !presenters.contains(id) {
            presenters.append(id)
        }
        if takeOver || activePresenter == nil {
            activePresenter = id
        }
    }

    @discardableResult
    mutating func dismiss(_ id: UUID) -> UUID? {
        presenters.removeAll { $0 == id }
        if activePresenter == id {
            activePresenter = presenters.last
        }
        return activePresenter
    }
}
