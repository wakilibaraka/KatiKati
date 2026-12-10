import Combine
import Foundation

/// Stable Settings destinations shared by the app and unit tests.
enum SettingsTab: String, CaseIterable {
    case general
    case menuBar
    case appearance
    case wallpaper
    case dockItems
    case appIcons
    case shelf
    case barWidgets
    case desktop
    case weather
    case music
    case notch
    /// HC-3: the page that configures the notch's smart home surface (the closed ear's pill, the open
    /// page and the Side Deck's plan all read the same stored state).
    case smartHome
    case notifications
    case sideDeck
    case edgeBars
    case tiling
    case windowManagement
    case launcher
    case commandBar
    case controlCenter
    case shortcuts
    case keyboard
    case keyVisualizer
    case mouse
    case mouseGestures
    case quitApps
    case radialDial
    case aiTracking
    case downloads
    case clipboard
    case tools
    case experimental
    case advanced
    case permissions
    case backupSync
    case statusAudioDrives
    case iconStudio
    case maximize
    case dockWindows
    case displaysSpaces
    case lockScreenWidgets
    case liveMusicWallpaper
    case labs

    init?(rawValue: String) {
        switch rawValue {
        case "widgets": self = .dockItems
        case "drawer": self = .launcher
        case "drawerShelf": self = .shelf
        case "missionControl", "mission-control": self = .experimental
        case "quit": self = .quitApps
        case "info": self = .general
        default:
            guard let tab = Self.allCases.first(where: { $0.rawValue == rawValue }) else { return nil }
            self = tab
        }
    }

    var title: String {
        switch self {
        case .general: return String(localized: "General & Language")
        case .menuBar: return String(localized: "Menu Bar & Thaw")
        case .appearance: return String(localized: "Appearance & Themes")
        case .wallpaper: return String(localized: "Wallpaper")
        case .dockItems: return String(localized: "Dock Layout")
        case .appIcons: return String(localized: "Apps, Folders & Groups")
        case .shelf: return String(localized: "Shelf")
        case .barWidgets: return String(localized: "Dock Widgets")
        case .desktop: return String(localized: "Desktop & Wallpaper")
        case .weather: return String(localized: "Weather")
        case .music: return String(localized: "Music")
        case .notch: return String(localized: "Notch & Live Island")
        case .smartHome: return String(localized: "Smart Home")
        case .notifications: return String(localized: "Notifications")
        case .sideDeck: return String(localized: "SideDeck")
        case .edgeBars: return String(localized: "Edge Bar")
        case .tiling: return String(localized: "Snap Layouts & Tiling")
        case .windowManagement: return String(localized: "Window Switcher")
        case .launcher: return String(localized: "Launcher")
        case .commandBar: return String(localized: "Command Bar")
        case .controlCenter: return String(localized: "Control Center")
        case .shortcuts: return String(localized: "Shortcuts & Input")
        case .keyboard: return String(localized: "Keyboard")
        case .keyVisualizer: return String(localized: "Key Visualizer")
        case .mouse: return String(localized: "Mouse")
        case .mouseGestures: return String(localized: "Trackpad Gestures")
        case .quitApps: return String(localized: "Focus & Quit Behavior")
        case .radialDial: return String(localized: "Radial Dial")
        case .aiTracking: return String(localized: "AI Tracking")
        case .downloads: return String(localized: "Downloads")
        case .clipboard: return String(localized: "Clipboard")
        case .tools: return String(localized: "Tools")
        case .experimental: return String(localized: "Mission Control Overlay")
        case .advanced: return String(localized: "Advanced & Diagnostics")
        case .permissions: return String(localized: "Permissions")
        case .backupSync: return String(localized: "Backup & Sync")
        case .statusAudioDrives: return String(localized: "Status, Audio & Drives")
        case .iconStudio: return String(localized: "Icon Studio")
        case .maximize: return String(localized: "Maximize & Green Button")
        case .dockWindows: return String(localized: "Dock Windows & Hover Previews")
        case .displaysSpaces: return String(localized: "Displays & Spaces")
        case .lockScreenWidgets: return String(localized: "Lock Screen Widgets")
        case .liveMusicWallpaper: return String(localized: "Live Music Wallpaper")
        case .labs: return String(localized: "Private-API & Beta Labs")
        }
    }

    /// One-line page subtitle under the shell header. Whole literals:
    /// the localizer sees each key, and the header renders the resolved value verbatim.
    var subtitle: String {
        switch self {
        case .general, .menuBar, .windowManagement, .experimental, .permissions, .backupSync,
             .iconStudio, .maximize, .dockWindows, .displaysSpaces, .lockScreenWidgets,
             .liveMusicWallpaper, .labs, .smartHome: return ""
        case .statusAudioDrives: return String(localized: "System metrics, drive capacity, and status items.")
        case .appearance: return String(localized: "Themes, icons, and bar layout.")
        case .wallpaper: return String(localized: "Dynamic scenes, daylight and weather, and the dock accent.")
        case .dockItems: return String(localized: "Dock position, modular slots, detached capsule, utilities, and flanking wings.")
        case .appIcons: return String(localized: "Instance presets, spacing, dynamic resizing, app groups, and hover feedback.")
        case .shelf: return String(localized: "Floating card stack, shake-to-shelf, Notch File Tray, and space pinning.")
        case .barWidgets: return String(localized: "In-dock widgets: Weather, Now Playing, Clock, styles, and order.")
        case .desktop: return String(localized: "Folder boxes, to-dos, notes, and glanceable widgets on your desktop.")
        case .weather: return String(localized: "Weather units, layout, and warnings.")
        case .music: return String(localized: "The desktop music widget, its preset, and playback style.")
        case .notch: return String(localized: "The Dynamic Notch: skin, pages, size, and alerts.")
        case .notifications: return String(localized: "Battery, charging, peripherals, and banner placement.")
        case .sideDeck: return String(localized: "Placement, width, and how the deck opens.")
        case .edgeBars: return String(localized: "Side bars: preset, placement, widgets, and size.")
        case .tiling: return String(localized: "Auto-tiling, presets, gaps, and floating apps.")
        case .launcher: return String(localized: "Search, results, and hidden apps.")
        case .commandBar: return String(localized: "Command hints and the command bar.")
        case .controlCenter: return String(localized: "Tiles, quick settings, and placement.")
        case .shortcuts: return String(localized: "Every key combination: features, snap zones, tiling, and hold timing.")
        case .keyboard: return String(localized: "Super/Hyper, Caps Lock, Finder keys, pause, and cleaning.")
        case .keyVisualizer: return String(localized: "The key overlay: what it shows, how it looks, and where it sits.")
        case .mouse: return String(localized: "Focus follows the pointer, scroll direction, and click feedback.")
        case .mouseGestures: return String(localized: "Multitouch swipes, pinches, taps, and the live visualizer.")
        case .quitApps: return String(localized: "Quit protection, quit-on-close, and idle apps.")
        case .radialDial: return String(localized: "The pie menu: actions, theme, and triggers.")
        case .aiTracking: return String(localized: "Claude Code hooks, tool approvals, token limits, and telemetry.")
        case .downloads: return String(localized: "Torrents: speed, schedule, and quiet hours.")
        case .clipboard: return String(localized: "History, privacy, storage, and the popup.")
        case .tools: return String(localized: "Commands, snippets, and the shortcut cheat sheet.")
        case .advanced: return String(localized: "Rarely touched switches that need extra powers.")
        }
    }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .appearance: return "paintpalette"
        case .wallpaper: return "sparkles.rectangle.stack"
        case .dockItems: return "dock.rectangle"
        case .appIcons: return "app.badge"
        case .shelf: return "tray.and.arrow.down"
        case .barWidgets: return "rectangle.3.offgrid"
        case .desktop: return "macwindow.on.rectangle"
        case .weather: return "cloud.sun"
        case .music: return "music.note"
        case .notch: return "capsule.tophalf.filled"
        case .smartHome: return "lightbulb.fill"
        case .notifications: return "bell"
        case .sideDeck: return "sidebar.left"
        case .edgeBars: return "sidebar.right"
        case .tiling: return "rectangle.split.2x2"
        case .windowManagement: return "macwindow"
        case .launcher: return "magnifyingglass"
        case .commandBar: return "terminal"
        case .controlCenter: return "switch.2"
        case .shortcuts: return "command"
        case .keyboard: return "keyboard"
        case .keyVisualizer: return "captions.bubble"
        case .mouse: return "computermouse"
        case .mouseGestures: return "hand.draw"
        case .quitApps: return "power"
        case .radialDial: return "circle.hexagongrid"
        case .aiTracking: return "brain.head.profile"
        case .downloads: return "arrow.down.circle"
        case .clipboard: return "doc.on.clipboard"
        case .tools: return "hammer"
        case .experimental: return "flask"
        case .advanced: return "wrench.and.screwdriver"
        case .permissions: return "hand.raised"
        case .backupSync: return "arrow.trianglehead.clockwise.rotate.90"
        case .statusAudioDrives: return "gauge.with.dots.needle.50percent"
        case .iconStudio: return "app.dashed"
        case .maximize: return "arrow.up.left.and.arrow.down.right"
        case .dockWindows: return "macwindow.on.rectangle"
        case .displaysSpaces: return "display.2"
        case .lockScreenWidgets: return "lock"
        case .liveMusicWallpaper: return "music.note.house"
        case .labs: return "testtube.2"
        }
    }

    /// The section's own hue (sRGB 0...1), used for its sidebar icon and selection.
    var hue: (red: Double, green: Double, blue: Double) {
        switch self {
        case .general: return (0.56, 0.56, 0.58)
        case .menuBar: return (0.15, 0.65, 0.95)
        case .appearance: return (0.96, 0.33, 0.50)
        case .wallpaper: return (0.34, 0.50, 0.86)
        case .dockItems: return (0.72, 0.52, 0.20)
        case .appIcons: return (0.92, 0.48, 0.15)
        case .shelf: return (0.48, 0.36, 0.88)
        case .barWidgets: return (0.44, 0.52, 0.96)
        case .desktop: return (0.20, 0.60, 0.86)
        case .weather: return (0.30, 0.72, 0.78)
        case .music: return (0.86, 0.30, 0.56)
        case .notch: return (0.30, 0.30, 0.34)
        case .smartHome: return (0.98, 0.72, 0.35)
        case .notifications: return (0.96, 0.46, 0.24)
        case .sideDeck: return (0.24, 0.48, 0.92)
        case .edgeBars: return (0.10, 0.70, 0.66)
        case .tiling: return (0.20, 0.52, 0.98)
        case .windowManagement: return (0.25, 0.35, 0.65)
        case .launcher: return (0.38, 0.36, 0.90)
        case .commandBar: return (0.85, 0.35, 0.35)
        case .controlCenter: return (1.00, 0.55, 0.15)
        case .shortcuts: return (0.98, 0.72, 0.10)
        case .keyboard: return (0.30, 0.78, 0.48)
        case .keyVisualizer: return (0.62, 0.86, 0.34)
        case .mouse: return (0.44, 0.58, 0.72)
        case .mouseGestures: return (0.36, 0.62, 0.92)
        case .quitApps: return (0.80, 0.24, 0.36)
        case .radialDial: return (0.92, 0.36, 0.78)
        case .aiTracking: return (0.64, 0.28, 0.92)
        case .downloads: return (0.12, 0.72, 0.88)
        case .clipboard: return (0.95, 0.62, 0.20)
        case .tools: return (0.20, 0.78, 0.35)
        case .experimental: return (0.74, 0.36, 0.68)
        case .advanced: return (0.42, 0.46, 0.54)
        case .permissions, .backupSync: return Self.general.hue
        case .statusAudioDrives: return Self.menuBar.hue
        case .iconStudio: return Self.appIcons.hue
        case .maximize, .dockWindows, .displaysSpaces: return Self.windowManagement.hue
        case .lockScreenWidgets, .liveMusicWallpaper, .labs: return Self.experimental.hue
        }
    }

    /// Words a reader might search for besides the title (not localized; matched as typed).
    var searchTerms: String {
        switch self {
        case .general: return "general launch login language updates about reset"
        case .menuBar: return "menu bar thaw notch clearance lanes sections groups profiles cpu memory gpu storage battery network disk drives"
        case .appearance: return "theme layout mode position bar height spacing icons dark light colour accent"
        case .wallpaper: return "wallpaper dynamic time solar daylight weather terrain city countryside mountains coast gradient mesh accent scene"
        case .dockItems: return "dock layout position slots detached capsule utilities background activity wings battery peripherals telemetry ram network disk floating stack"
        case .appIcons: return "app icons hover presets spacing dynamic resizing groups keep in dock"
        case .shelf: return "shelf file tray notch card stack shake storage expire unpinned system dock spaces"
        case .barWidgets: return "bar widgets weather now playing clock styles presets order"
        case .desktop: return "desktop boxes folder todo to-do quick capture glance weather vinyl music capsule dock edge quick reveal panorama displays display identify default edid topology pin layout how to"
        case .weather: return "units temperature wind forecast warnings hero animations"
        case .music: return "music now playing album art widget poster stage card strip desktop"
        case .notch: return "island skin style open panel"
        case .smartHome: return "smart home lights scenes rooms providers floor plan pill"
        case .notifications: return "battery charging low power peripheral bluetooth history banners"
        case .sideDeck: return "side deck edge width hover activation dwell identity strip weather handle swap graphite vivid size preset default page lights floor plan smart home deck style"
        case .edgeBars: return "dock side bar auto hide edge"
        case .tiling: return "tiling snap gaps preset layout bsp monocle"
        case .windowManagement: return "window management switcher alt-tab cmd-tab option-tab alttab cmdtab swicher"
        case .launcher: return "search apps files spotlight"
        case .commandBar: return "command bar hints script commands"
        case .controlCenter: return "panel tiles toggles anchor width"
        case .shortcuts: return "hotkey keyboard keys record snap tiling hold time"
        case .keyboard: return "hyper super caps lock caps protect finder keys pause cleaning visualizer input monitoring"
        case .keyVisualizer: return "key visualizer overlay typed keystrokes recording filter style linger font position mouse clicks"
        case .mouse: return "pointer focus follows mouse scroll direction clicks wheel"
        case .mouseGestures: return "trackpad gesture swipe pinch tap multitouch conflict mission control"
        case .quitApps: return "quit close confirmation hold command q idle apps rules"
        case .radialDial: return "pie menu wheel theme"
        case .aiTracking: return "ai agent claude codex token budget tracking approval hook"
        case .downloads: return "torrent bittorrent seed upload quiet hours aria2"
        case .clipboard: return "clipboard history pin paste plain privacy ignore retention popup shortcuts"
        case .tools: return "color picker teleprompter calculator snippets keycastr keyclu visualizer cheat sheet"
        case .experimental: return "mission control overview spaces labels badges borders tint wash hover actions"
        case .advanced: return "reset debug permissions accessibility screen recording"
        case .permissions: return "accessibility screen recording input monitoring grant privacy"
        case .backupSync: return "backup sync webdav import export restore wijeti"
        case .statusAudioDrives: return "status battery cpu gpu ram storage drives audio volume"
        case .iconStudio: return "custom icon icons artwork shaders"
        case .maximize: return "maximize maximise zoom green button full screen fullscreen exceptions"
        case .dockWindows: return "hover previews peek thumbnails chips desktop window box delay"
        case .displaysSpaces: return "display displays monitor spaces workspace profiles cap overflow"
        case .lockScreenWidgets: return "lock screen locksreen lockscreen music clock"
        case .liveMusicWallpaper: return "album art music wallpaper animated artwork"
        case .labs: return "experimental beta labs private api skylight gesture pinch sensor"
        }
    }

    static func restored(rawValue: String?, legacyWindowSection: String?) -> SettingsTab {
        guard let rawValue, let tab = Self(rawValue: rawValue) else { return .general }
        guard tab == .windowManagement else { return tab }
        switch legacyWindowSection {
        case "hover", "desktop": return .dockWindows
        case "windows": return .maximize
        case "snapping": return .tiling
        default: return .windowManagement
        }
    }
}

enum SettingsGroup: String, CaseIterable, Identifiable {
    case system, dock, menuBar, notch, sidebar, quickAccess, windows, experimental

    var id: Self { self }

    var title: String {
        switch self {
        case .system: String(localized: "System")
        case .dock: String(localized: "Dock")
        case .menuBar: String(localized: "Menu Bar")
        case .notch: String(localized: "Notch")
        case .sidebar: String(localized: "Sidebar")
        case .quickAccess: String(localized: "Quick Access")
        case .windows: String(localized: "Windows & Workspaces")
        case .experimental: String(localized: "Experimental")
        }
    }

    var tabs: [SettingsTab] {
        switch self {
        case .system: [.general, .permissions, .shortcuts, .keyboard, .keyVisualizer, .mouse, .backupSync, .notifications, .advanced, .aiTracking]
        case .dock: [.dockItems, .appIcons, .appearance, .iconStudio, .barWidgets, .weather, .music, .shelf]
        case .menuBar: [.menuBar, .statusAudioDrives]
        case .notch: [.notch, .smartHome]
        case .sidebar: [.sideDeck, .edgeBars]
        case .quickAccess: [.controlCenter, .commandBar, .launcher, .radialDial, .clipboard, .downloads, .tools]
        case .windows: [.tiling, .maximize, .windowManagement, .dockWindows, .displaysSpaces, .quitApps, .desktop, .wallpaper]
        case .experimental: [.experimental, .lockScreenWidgets, .liveMusicWallpaper, .labs, .mouseGestures]
        }
    }
}

enum SettingsPageSection: String {
    case startup, language, icon, hub, menu, layout, items, profiles, themes, desktop, wallpaper
    case widgets, displays, search, performance, music, accent, alerts, history, status, names, framing, colors, actions
    case groups, feedback, placement, shortcuts

    var title: String {
        switch self {
        case .startup: String(localized: "Startup")
        case .language: String(localized: "App language")
        case .icon: String(localized: "Menu Bar Icon")
        case .hub: String(localized: "Creative Hub")
        case .menu: String(localized: "Right-Click Menu")
        case .layout: String(localized: "Layout")
        case .items: String(localized: "Dock Items")
        case .profiles: String(localized: "Dock Profiles")
        case .themes: String(localized: "Theme")
        case .desktop: String(localized: "Desktop")
        case .wallpaper: String(localized: "Wallpaper")
        case .widgets: String(localized: "Widgets")
        case .displays: String(localized: "Displays")
        case .search: String(localized: "Search")
        case .performance: String(localized: "Performance")
        case .music: String(localized: "Music")
        case .accent: String(localized: "Dock Accent")
        case .alerts: String(localized: "Event Alerts")
        case .history: String(localized: "Notification History")
        case .status: String(localized: "Status")
        case .names: String(localized: "Space Names")
        case .framing: String(localized: "Window Borders")
        case .colors: String(localized: "Colors")
        case .actions: String(localized: "Actions")
        case .groups: String(localized: "App Groups")
        case .feedback: String(localized: "Icon Feedback & Hover")
        case .placement: String(localized: "Position")
        case .shortcuts: String(localized: "Shortcuts")
        }
    }
}

/// controller → SwiftUI 的选中页桥。所选标签跨重启记住（侧栏改版 2026-10-18，与窗口位置同时开始持久化）。
@MainActor
final class SettingsTabState: ObservableObject {
    static let defaultsKey = "com.katikati.settings.tab"

    @Published var selected: SettingsTab {
        didSet { UserDefaults.standard.set(selected.rawValue, forKey: Self.defaultsKey) }
    }

    /// The sidebar query that opened this page; the shell scrolls to the first row matching it.
    @Published var findQuery = ""
    @Published var subsections: [SettingsTab: String] = [:]

    init() {
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: Self.defaultsKey)
        let legacySection = defaults.string(forKey: "com.katikati.windowManagement.section")
        selected = SettingsTab.restored(rawValue: stored, legacyWindowSection: legacySection)
        if stored == SettingsTab.windowManagement.rawValue, let legacySection {
            subsections[selected] = legacySection
            defaults.set(selected.rawValue, forKey: Self.defaultsKey)
            defaults.removeObject(forKey: "com.katikati.windowManagement.section")
        }
    }
}
