import CoreGraphics
import Foundation

/// The menu-bar readout's pure model (Pass 2): which metrics exist, what styles each may show,
/// where its preferences live, and how its numbers read. No AppKit and no IOKit — the status
/// items draw and the platform samplers read; this file only decides. Dual-compiled into the
/// test target so every decision below is unit-testable.
enum MenuBarMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, gpu, storage, battery, network
    var id: String { rawValue }
}

enum MenuBarMetricStyle: String, CaseIterable, Sendable {
    case percentage, barGraph, pieChart, available, used, iconOnly
    /// 59d: the battery's own readings, after BeteriApp's display types.
    case remainingTime, watts
    /// T1.1: percentage embedded inside a dynamic Green/Yellow/Red battery shell.
    case nestedPill
}

enum MenuBarBatteryPillTone: Equatable, Sendable {
    case healthy, warning, critical, charging
}

/// One tick of readings for every metric. `gpu` and `battery` are optional on purpose: a reader
/// with nothing to report ("–") is a real state and must never be faked as zero.
struct MenuBarStatValues: Equatable, Sendable {
    var cpu = 0.0
    var memory = 0.0
    var gpu: Double?
    var storageUsed = 0.0
    var storageFreeBytes = 0.0
    var storageTotalBytes = 0.0
    var battery: MenuBarBattery?
    var down = 0.0
    var up = 0.0
}

struct MenuBarBattery: Equatable, Sendable {
    var fraction = 0.0
    var isCharging = false
    /// 59c/59d: seconds to empty or full, and the watts going in.
    var secondsRemaining: Int?
    var watts: Double?
}

enum MenuBarStatModel {
    /// The master switch. Same key the old single CPU/MEM readout used, so anyone who had it on
    /// keeps a readout after the update.
    static let masterEnabledKey = "com.katikati.menuBarSystem.enabled"

    static func enabledKey(_ metric: MenuBarMetric) -> String { "com.katikati.menuBar.\(metric.rawValue).enabled" }
    static func styleKey(_ metric: MenuBarMetric) -> String { "com.katikati.menuBar.\(metric.rawValue).style" }

    /// Default-on metrics preserve the old readout: anyone who had the single CPU/MEM item on
    /// keeps a readout after the update, and flipping the master on shows the same pair.
    static func defaultEnabled(_ metric: MenuBarMetric) -> Bool { metric == .cpu || metric == .memory }

    /// An unset key reads the default — `bool(forKey:)` would silently turn every metric off.
    static func isEnabled(_ metric: MenuBarMetric, defaults: UserDefaults = .standard) -> Bool {
        (defaults.object(forKey: enabledKey(metric)) as? Bool) ?? defaultEnabled(metric)
    }

    /// Display name; the same string is the localization key used by the Settings rows and menu.
    static func displayName(_ metric: MenuBarMetric) -> String {
        switch metric {
        case .cpu: return String(localized: "CPU")
        case .memory: return String(localized: "Memory")
        case .gpu: return String(localized: "GPU")
        case .storage: return String(localized: "Storage")
        case .battery: return String(localized: "Battery")
        case .network: return String(localized: "Network")
        }
    }

    static func displayName(_ style: MenuBarMetricStyle) -> String {
        switch style {
        case .percentage: return String(localized: "Percentage")
        case .barGraph: return String(localized: "Bar Graph")
        case .pieChart: return String(localized: "Pie Chart")
        case .available: return String(localized: "Available")
        case .used: return String(localized: "Used")
        case .iconOnly: return String(localized: "Icon Only")
        case .remainingTime: return String(localized: "Time Remaining")
        case .watts: return String(localized: "Watts")
        case .nestedPill: return String(localized: "Battery Pill")
        }
    }

    static func styles(for metric: MenuBarMetric) -> [MenuBarMetricStyle] {
        switch metric {
        case .cpu, .memory, .gpu: return [.percentage, .barGraph, .pieChart]
        case .storage: return [.percentage, .available, .used]
        case .battery: return [.percentage, .nestedPill, .remainingTime, .watts, .iconOnly]
        case .network: return []
        }
    }

    static func defaultStyle(for metric: MenuBarMetric) -> MenuBarMetricStyle { .percentage }

    /// A style stored by another version or typed into `defaults` by hand is not a crash:
    /// anything the metric cannot show falls back to its default.
    static func style(_ raw: String?, for metric: MenuBarMetric) -> MenuBarMetricStyle {
        guard let raw, let style = MenuBarMetricStyle(rawValue: raw), styles(for: metric).contains(style) else {
            return defaultStyle(for: metric)
        }
        return style
    }

    /// The busy share behind the percentage styles: nil means the reader reported nothing.
    static func fraction(metric: MenuBarMetric, values: MenuBarStatValues) -> Double? {
        switch metric {
        case .cpu: return clamp01(values.cpu)
        case .memory: return clamp01(values.memory)
        case .gpu: return values.gpu.map(clamp01)
        case .storage: return clamp01(values.storageUsed)
        case .battery: return values.battery.map { clamp01($0.fraction) }
        case .network: return nil
        }
    }

    /// The status item's text; empty means the style draws an image instead (bar / pie / icon).
    static func statusText(metric: MenuBarMetric, style: MenuBarMetricStyle, values: MenuBarStatValues) -> String {
        if metric == .network {
            return menuRowText(metric: .network, values: values)
        }
        switch style {
        case .barGraph, .pieChart, .iconOnly, .nestedPill:
            return ""
        case .percentage:
            return fraction(metric: metric, values: values).map(SystemMonitorFormat.percent) ?? "–"
        case .available:
            return SystemMonitorFormat.bytes(values.storageFreeBytes)
        case .used:
            return SystemMonitorFormat.bytes(Double(values.storageTotalBytes) - values.storageFreeBytes)
        case .remainingTime:
            return PowerFacts.durationText(values.battery?.secondsRemaining) ?? "–"
        case .watts:
            return values.battery?.watts.map { String(format: "%.1f W", $0) } ?? "–"
        }
    }

    /// The click menu's one-line reading per metric — always the natural reading, whatever
    /// style the status item shows.
    static func menuRowText(metric: MenuBarMetric, values: MenuBarStatValues) -> String {
        switch metric {
        case .cpu, .memory, .gpu:
            return fraction(metric: metric, values: values).map(SystemMonitorFormat.percent) ?? "–"
        case .storage:
            let used = fraction(metric: .storage, values: values).map(SystemMonitorFormat.percent) ?? "–"
            return "\(used) · \(SystemMonitorFormat.bytes(values.storageFreeBytes))"
        case .battery:
            let reading = fraction(metric: .battery, values: values).map(SystemMonitorFormat.percent) ?? "–"
            guard let facts = PowerFacts.durationText(values.battery?.secondsRemaining) else { return reading }
            return "\(reading) · \(facts)"
        case .network:
            return "↓\(SystemMonitorFormat.bytes(values.down))/s ↑\(SystemMonitorFormat.bytes(values.up))/s"
        }
    }

    /// SF Symbol for the status button and the settings row.
    static func symbolName(metric: MenuBarMetric) -> String {
        switch metric {
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .gpu: return "gpu"
        case .storage: return "internaldrive"
        case .battery: return "battery.75"
        case .network: return "network"
        }
    }

    /// Live SF Symbol for the status button: battery tracks current charge & charger state.
    static func symbolName(metric: MenuBarMetric, values: MenuBarStatValues) -> String {
        metric == .battery ? batterySymbol(values.battery) : symbolName(metric: metric)
    }

    static func batteryPillTone(_ battery: MenuBarBattery?) -> MenuBarBatteryPillTone {
        if battery?.isCharging == true { return .charging }
        let fraction = clamp01(battery?.fraction ?? 0)
        if fraction < 0.20 { return .critical }
        if fraction < 0.45 { return .warning }
        return .healthy
    }

    static func batteryPillLabel(_ battery: MenuBarBattery?) -> String {
        guard let battery else { return "–" }
        return "\(Int((clamp01(battery.fraction) * 100).rounded()))%"
    }

    /// Battery icon that tracks the level and the charger.
    static func batterySymbol(_ battery: MenuBarBattery?) -> String {
        guard let battery else { return "battery.0" }
        let base: String
        switch clamp01(battery.fraction) {
        case ..<0.15: base = "battery.0"
        case ..<0.40: base = "battery.25"
        case ..<0.65: base = "battery.50"
        case ..<0.90: base = "battery.75"
        default: base = "battery.100"
        }
        return battery.isCharging ? base + ".bolt" : base
    }

    /// Drawing data for the bar and pie styles.
    static func imageFraction(metric: MenuBarMetric, values: MenuBarStatValues) -> Double? {
        fraction(metric: metric, values: values)
    }

    private static func clamp01(_ value: Double) -> Double { min(1, max(0, value)) }
}

// MARK: - MB-1: Status Trio ring, Left-Click Creative Hub & Right-Click Simple Menu

enum MenuBarIconMode: String, CaseIterable, Sendable {
    case statusTrio, classic
    /// Stacked day number over the month abbreviation, like a desk calendar.
    case date

    static let defaultsKey = "com.katikati.menuBar.iconMode"

    static func current(_ defaults: UserDefaults = .standard) -> MenuBarIconMode {
        defaults.string(forKey: defaultsKey).flatMap(MenuBarIconMode.init(rawValue:)) ?? .statusTrio
    }
}

enum StatusTrioStrokeWeight: String, CaseIterable, Sendable {
    case light, regular, bold

    static let defaultsKey = "com.katikati.menuBar.statusTrio.stroke"

    var lineWidth: Double {
        switch self {
        case .light: return 1.15
        case .regular: return 1.55
        case .bold: return 2.0
        }
    }

    static func current(_ defaults: UserDefaults = .standard) -> StatusTrioStrokeWeight {
        defaults.string(forKey: defaultsKey).flatMap(StatusTrioStrokeWeight.init(rawValue:)) ?? .regular
    }
}

enum MenuBarHubPrefs {
    static let semanticAlertsKey = "com.katikati.menuBar.statusTrio.semanticAlerts"
    static let compactReadoutKey = "com.katikati.menuBar.statusTrio.compactReadout"
    static let bluetoothInRingKey = "com.katikati.menuBar.statusTrio.bluetoothInRing"
    static let primaryMetricKey = "com.katikati.menuBar.statusTrio.primaryMetric"

    static func indicatorKey(_ position: StatusTrioIndicatorPosition) -> String {
        "com.katikati.menuBar.statusTrio.\(position.rawValue)Indicator"
    }

    static func primaryMetric(_ defaults: UserDefaults = .standard) -> StatusTrioPrimaryMetric {
        defaults.string(forKey: primaryMetricKey).flatMap(StatusTrioPrimaryMetric.init(rawValue:)) ?? .battery
    }

    static func indicatorMetric(
        _ position: StatusTrioIndicatorPosition,
        defaults: UserDefaults = .standard
    ) -> StatusTrioIndicatorMetric {
        defaults.string(forKey: indicatorKey(position))
            .flatMap(StatusTrioIndicatorMetric.init(rawValue:)) ?? position.defaultMetric
    }

    static func needsSystemMonitor(_ defaults: UserDefaults = .standard) -> Bool {
        let metrics = [primaryMetric(defaults).monitorMetric] + StatusTrioIndicatorPosition.allCases.map {
            indicatorMetric($0, defaults: defaults).monitorMetric
        }
        return metrics.contains(true)
    }
}

enum StatusTrioPrimaryMetric: String, CaseIterable, Identifiable, Sendable {
    case battery, memory, cpu, volume

    var id: String { rawValue }

    var title: String {
        switch self {
        case .battery: return String(localized: "Battery")
        case .memory: return String(localized: "Memory")
        case .cpu: return String(localized: "CPU")
        case .volume: return String(localized: "Volume")
        }
    }

    fileprivate var monitorMetric: Bool { self == .cpu || self == .memory }

    func fraction(status: SystemStatus, cpu: Double, memory: Double) -> Double? {
        switch self {
        case .battery: return status.battery.level.map { Double($0) / 100 }
        case .memory: return Self.clamp(memory)
        case .cpu: return Self.clamp(cpu)
        case .volume: return status.volume.isMuted ? 0 : Double(status.volume.level)
        }
    }

    func readout(status: SystemStatus, cpu: Double, memory: Double) -> String {
        guard let fraction = fraction(status: status, cpu: cpu, memory: memory) else { return "–" }
        return "\(Int((fraction * 100).rounded()))"
    }

    private static func clamp(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return min(1, max(0, value))
    }
}

enum StatusTrioIndicatorPosition: String, CaseIterable, Identifiable, Sendable {
    case left, right, bottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .left: return String(localized: "Left")
        case .right: return String(localized: "Right")
        case .bottom: return String(localized: "Bottom")
        }
    }

    var defaultMetric: StatusTrioIndicatorMetric {
        switch self {
        case .left: return .volume
        case .right: return .memory
        case .bottom: return .cpu
        }
    }
}

enum StatusTrioIndicatorMetric: String, CaseIterable, Identifiable, Sendable {
    case off, volume, memory, cpu, network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return String(localized: "Off")
        case .volume: return String(localized: "Volume")
        case .memory: return String(localized: "Memory")
        case .cpu: return String(localized: "CPU")
        case .network: return String(localized: "Network")
        }
    }

    fileprivate var monitorMetric: Bool { self == .cpu || self == .memory }

    func fraction(status: SystemStatus, cpu: Double, memory: Double, showBluetoothAudio: Bool) -> Double? {
        switch self {
        case .off: return nil
        case .volume: return status.volume.isMuted ? 0 : Double(status.volume.level)
        case .memory: return memory.isFinite ? min(1, max(0, memory)) : nil
        case .cpu: return cpu.isFinite ? min(1, max(0, cpu)) : nil
        case .network:
            switch status.activeLink(showBluetoothAudio: showBluetoothAudio) {
            case .wifi(let steps): return Double(steps) / 3
            case .ethernet, .hotspot, .bluetoothAudio: return 1
            case .offline: return 0
            }
        }
    }

    func level(status: SystemStatus, cpu: Double, memory: Double, showBluetoothAudio: Bool) -> Int? {
        guard let fraction = fraction(status: status, cpu: cpu, memory: memory,
                                      showBluetoothAudio: showBluetoothAudio) else { return nil }
        return Int((fraction * 3).rounded())
    }
}

struct StatusTrioRenderKey: Equatable, Hashable, Sendable {
    let batteryBucket: Int?
    let isCharging: Bool
    let isLowBattery: Bool
    let isLowPowerMode: Bool
    let link: NetworkLinkKind
    let volumeDots: Int
    let isMuted: Bool
    let stroke: StatusTrioStrokeWeight
    let semanticColor: Bool
    let isDarkMenuBar: Bool
    let hasUpdateDot: Bool
    let readoutText: String?
    let primaryMetric: StatusTrioPrimaryMetric
    let primaryLabelOverride: String?
    let primaryReadout: String
    let primaryReadoutIsPercent: Bool
    let primaryBucket: Int?
    let leftIndicatorMetric: StatusTrioIndicatorMetric
    let leftIndicatorLevel: Int?
    let rightIndicatorMetric: StatusTrioIndicatorMetric
    let rightIndicatorLevel: Int?
    let bottomIndicatorMetric: StatusTrioIndicatorMetric
    let bottomIndicatorLevel: Int?
    let iconSize: Double
    let ringShape: StatusTrioRingShape
    let dockBackground: StatusTrioDockBackground

    init(
        status: SystemStatus,
        stroke: StatusTrioStrokeWeight,
        semanticColor: Bool,
        showCompactReadout: Bool,
        showBluetoothAudio: Bool = true,
        primaryMetric: StatusTrioPrimaryMetric = .battery,
        primaryLabelOverride: String? = nil,
        primaryReadoutOverride: String? = nil,
        primaryReadoutIsPercent: Bool = true,
        primaryFractionOverride: Double? = nil,
        overridesPrimaryFraction: Bool = false,
        leftIndicatorMetric: StatusTrioIndicatorMetric = .volume,
        rightIndicatorMetric: StatusTrioIndicatorMetric = .memory,
        bottomIndicatorMetric: StatusTrioIndicatorMetric = .cpu,
        cpuUsage: Double = 0,
        memoryUsage: Double = 0,
        isDarkMenuBar: Bool,
        hasUpdateDot: Bool,
        iconSize: Double = StatusTrioAppearance.defaultIconSize,
        ringShape: StatusTrioRingShape = .circle,
        dockBackground: StatusTrioDockBackground = .follow
    ) {
        self.batteryBucket = status.battery.level.map { min(20, max(0, ($0 + 2) / 5)) }
        self.isCharging = status.battery.isCharging
        self.isLowBattery = status.isBatteryLow
        self.isLowPowerMode = status.battery.facts.isLowPowerMode
        self.link = status.activeLink(showBluetoothAudio: showBluetoothAudio)
        self.volumeDots = Self.volumeDotCount(for: status.volume)
        self.isMuted = status.volume.isMuted
        self.stroke = stroke
        self.semanticColor = semanticColor
        self.isDarkMenuBar = isDarkMenuBar
        self.hasUpdateDot = hasUpdateDot
        self.primaryMetric = primaryMetric
        self.primaryLabelOverride = primaryLabelOverride
        self.primaryReadout = primaryReadoutOverride ?? primaryMetric.readout(status: status, cpu: cpuUsage, memory: memoryUsage)
        self.primaryReadoutIsPercent = primaryReadoutIsPercent
        let fraction = overridesPrimaryFraction
            ? primaryFractionOverride
            : (primaryFractionOverride ?? primaryMetric.fraction(status: status, cpu: cpuUsage, memory: memoryUsage))
        self.primaryBucket = fraction
            .map { Int(($0 * 20).rounded()) }
        self.leftIndicatorMetric = leftIndicatorMetric
        self.leftIndicatorLevel = leftIndicatorMetric.level(
            status: status, cpu: cpuUsage, memory: memoryUsage, showBluetoothAudio: showBluetoothAudio)
        self.rightIndicatorMetric = rightIndicatorMetric
        self.rightIndicatorLevel = rightIndicatorMetric.level(
            status: status, cpu: cpuUsage, memory: memoryUsage, showBluetoothAudio: showBluetoothAudio)
        self.bottomIndicatorMetric = bottomIndicatorMetric
        self.bottomIndicatorLevel = bottomIndicatorMetric.level(
            status: status, cpu: cpuUsage, memory: memoryUsage, showBluetoothAudio: showBluetoothAudio)
        self.readoutText = showCompactReadout
            ? Self.compactReadoutText(for: primaryMetric, status: status, cpu: cpuUsage, memory: memoryUsage)
            : nil
        self.iconSize = StatusTrioAppearance.clampIconSize(iconSize)
        self.ringShape = ringShape
        self.dockBackground = dockBackground
    }

    static func volumeDotCount(for volume: VolumeStatus) -> Int {
        if volume.isMuted || volume.level <= 0.01 { return 0 }
        if volume.level < 0.34 { return 1 }
        if volume.level < 0.67 { return 2 }
        return 3
    }

    static func compactReadoutText(
        for metric: StatusTrioPrimaryMetric,
        status: SystemStatus,
        cpu: Double,
        memory: Double
    ) -> String? {
        guard let fraction = metric.fraction(status: status, cpu: cpu, memory: memory) else { return nil }
        return "\(Int((fraction * 100).rounded()))%"
    }
}

/// The hub's finish. These are readability presets, not a second theme: the dock theme still supplies
/// the colours, while the preset raises the plate's scrim so text never sits on raw wallpaper.
/// `glass` keeps today's look with a small legibility floor; the rest trade translucency for contrast.
enum HubAppearancePreset: String, CaseIterable, Identifiable, Sendable {
    case glass, tinted, solid, contrast

    static let `default`: HubAppearancePreset = .glass
    static let storageKey = "com.katikati.menuBarHub.appearance"

    var id: String { rawValue }

    static func parse(_ raw: String?) -> HubAppearancePreset {
        raw.flatMap(HubAppearancePreset.init(rawValue:)) ?? .default
    }

    var title: String {
        switch self {
        case .glass: return String(localized: "Glass")
        case .tinted: return String(localized: "Tinted")
        case .solid: return String(localized: "Solid")
        case .contrast: return String(localized: "High Contrast")
        }
    }

    /// Opacity of a black (dark mode) or white (light mode) layer over the glass plate.
    var plateScrim: Double {
        switch self {
        case .glass: return 0.10
        case .tinted: return 0.22
        case .solid: return 0.78
        case .contrast: return 0.92
        }
    }

    /// Cards need a little more fill as the plate becomes opaque, or their edges disappear.
    var cardScale: Double {
        switch self {
        case .glass: return 1
        case .tinted: return 1.15
        case .solid: return 1.5
        case .contrast: return 1.9
        }
    }

    /// Secondary ink is drawn from the theme's primary ink at this alpha, never from a washed tint.
    var secondaryInk: Double { HubReadability.secondaryInk(secondaryInkRaw) }

    /// The one finish that adds colour to the plate instead of only dimming it.
    var accentTint: Double { self == .tinted ? 0.16 : 0 }

    private var secondaryInkRaw: Double {
        switch self {
        case .glass: return 0.82
        case .tinted: return 0.84
        case .solid: return 0.88
        case .contrast: return 0.94
        }
    }
}

enum HubReadability {
    /// Below this, a subtitle on a photograph stops being a label.
    static let minimumSecondaryInk = 0.82

    static func secondaryInk(_ raw: Double) -> Double { min(1, max(raw, minimumSecondaryInk)) }
}

enum MenuBarHubTab: String, CaseIterable, Identifiable, Sendable {
    case switches, statusAudio, shortcutsEvolutions, schedules

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .switches: return "switch.2"
        case .statusAudio: return "waveform.path.ecg"
        case .shortcutsEvolutions: return "bolt.horizontal.fill"
        case .schedules: return "calendar.badge.clock"
        }
    }

    static let visibleTabsKey = "com.katikati.menuBarHub.visibleTabs"

    static func visibleTabs(_ defaults: UserDefaults = .standard) -> [MenuBarHubTab] {
        guard let raw = defaults.string(forKey: visibleTabsKey) else { return allCases }
        var seen = Set<MenuBarHubTab>()
        let parsed = raw.split(separator: ",").compactMap { MenuBarHubTab(rawValue: String($0)) }.filter { seen.insert($0).inserted }
        return parsed.isEmpty ? allCases : parsed
    }

    static func serialize(_ tabs: [MenuBarHubTab]) -> String { tabs.map(\.rawValue).joined(separator: ",") }
}

enum HubActionSlotID: String, CaseIterable, Identifiable, Sendable {
    case keepAwake, darkMode, captureOCR, notchToggle
    case muteOutput, hideDesktopIcons, emptyTrash, lockScreen, nightShift, dockAutoHide

    var id: String { rawValue }
    static let defaultsKey = "com.katikati.menuBarHub.boxGrid"
    static let defaultSlots: [HubActionSlotID] = [.keepAwake, .darkMode, .captureOCR, .notchToggle]

    static func slots(_ defaults: UserDefaults = .standard) -> [HubActionSlotID] {
        var seen = Set<HubActionSlotID>()
        var result = (defaults.string(forKey: defaultsKey) ?? "")
            .split(separator: ",")
            .compactMap { HubActionSlotID(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        for fallback in defaultSlots + allCases where result.count < 4 && seen.insert(fallback).inserted {
            result.append(fallback)
        }
        return Array(result.prefix(4))
    }

    static func serialize(_ slots: [HubActionSlotID]) -> String { slots.prefix(4).map(\.rawValue).joined(separator: ",") }
}

enum HubActionWidth: String, Sendable {
    case half, full
}

/// Per-position tile widths: the owner sets the shape of each of the four slots, so replacing an
/// action keeps the half/full rhythm they chose for that spot.
enum HubActionLayout {
    static let widthsKey = "com.katikati.menuBarHub.boxWidths"
    static let defaultWidths: [HubActionWidth] = [.half, .half, .half, .half]

    static func widths(_ defaults: UserDefaults = .standard) -> [HubActionWidth] {
        let parsed = (defaults.string(forKey: widthsKey) ?? "")
            .split(separator: ",")
            .compactMap { HubActionWidth(rawValue: String($0)) }
        return (0..<4).map { $0 < parsed.count ? parsed[$0] : .half }
    }

    static func serializeWidths(_ widths: [HubActionWidth]) -> String {
        (0..<4).map { ($0 < widths.count ? widths[$0] : .half).rawValue }.joined(separator: ",")
    }
}

/// The quick-action strip at the top of a Dock right-click menu. Tokens only: titles are localized
/// by the menu that builds it, so Core stays free of AppKit and localization tables.
struct DockMenuTileDescriptor: Equatable, Sendable {
    let id: String
    let symbol: String
}

enum DockMenuModel {
    static func appTiles(isHidden: Bool, isKept: Bool) -> [DockMenuTileDescriptor] {
        [
            DockMenuTileDescriptor(id: isHidden ? "show" : "hide", symbol: isHidden ? "eye" : "eye.slash"),
            DockMenuTileDescriptor(id: "newWindow", symbol: "macwindow.badge.plus"),
            DockMenuTileDescriptor(id: isKept ? "unpin" : "pin", symbol: isKept ? "pin.slash" : "pin"),
            DockMenuTileDescriptor(id: "quit", symbol: "power"),
        ]
    }

    /// Folders and files share the first three tiles; only the last one differs in wording
    /// (Move to Trash for both, because the grid menus act on the item, not on the whole view).
    static func fileTiles(isDirectory: Bool) -> [DockMenuTileDescriptor] {
        [
            DockMenuTileDescriptor(id: "open", symbol: isDirectory ? "folder" : "doc.text"),
            DockMenuTileDescriptor(id: "reveal", symbol: "magnifyingglass"),
            DockMenuTileDescriptor(id: "copy", symbol: "doc.on.doc"),
            DockMenuTileDescriptor(id: "trash", symbol: "trash"),
        ]
    }

    static func fileStatus(isDirectory: Bool) -> String { isDirectory ? "Folder" : "File" }

    /// The strip background menu's four destinations. They are shortcuts to rows that already exist
    /// further down that menu (Settings…, Control Centre, auto-hide, Dock Layout), never a second
    /// source of truth, and they stay fixed in count and order so the header never reflows.
    static func stripTiles() -> [DockMenuTileDescriptor] {
        [
            DockMenuTileDescriptor(id: "settings", symbol: "gearshape"),
            DockMenuTileDescriptor(id: "controlCenter", symbol: "switch.2"),
            DockMenuTileDescriptor(id: "autoHide", symbol: "eye.slash"),
            DockMenuTileDescriptor(id: "position", symbol: "rectangle.3.group"),
        ]
    }

    /// Where the strip sits, as the menu's own word for it. Callers localize the words; Core only
    /// names the edge so the header never grows a string the localizer has not seen.
    static func stripPlacementToken(_ placement: StripPlacement) -> String {
        switch placement {
        case .bottom: return "Bottom"
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}

extension HubSwitchID {
    /// True when this row's control is already one of the four action tiles: page one would show
    /// the same setting twice, once as a tile and once as a switch.
    func isDuplicated(by slots: [HubActionSlotID]) -> Bool {
        switch self {
        case .system(let toggle): return slots.contains { $0.rawValue == toggle.rawValue }
        case .surface(.notch): return slots.contains(.notchToggle)
        default: return false
        }
    }
}

enum MenuBarRightClickConfig {
    static let defaultsKey = "com.katikati.menuBar.rightClickToggles"
    static let defaultTokens = ["keepAwake", "darkMode", "hideDesktopIcons", "muteOutput"]
    static let allowedTokens = ["keepAwake", "darkMode", "hideDesktopIcons", "muteOutput", "muteMic", "nightShift", "dockAutoHide", "showHiddenFiles"]

    static func toggleTokens(_ defaults: UserDefaults = .standard) -> [String] {
        guard let raw = defaults.string(forKey: defaultsKey) else { return defaultTokens }
        var seen = Set<String>()
        return raw.split(separator: ",").map(String.init)
            .filter { allowedTokens.contains($0) && seen.insert($0).inserted }
    }

    static func serialize(_ tokens: [String]) -> String {
        var seen = Set<String>()
        return tokens.filter { allowedTokens.contains($0) && seen.insert($0).inserted }.joined(separator: ",")
    }
}

// MARK: - MB-9…MB-11: opt-in modules

/// Tier B modules share one token list under one key. A missing key, an empty value or an unknown
/// token all mean **off**: a stale name must never start a module the owner did not enable, and every
/// module's heavy work (CoreAudio taps, shortcuts import, filesystem scans) is built only by its view,
/// so an off module costs nothing at launch.
enum HubModule: String, CaseIterable, Identifiable, Sendable {
    case agents, audioMixer, uninstaller

    var id: String { rawValue }

    static let storageKey = "com.katikati.menuBarHub.modules"

    static func enabled(_ raw: String?) -> Set<HubModule> {
        guard let raw else { return [] }
        return Set(raw.split(separator: ",").compactMap { HubModule(rawValue: String($0)) })
    }

    static func isEnabled(_ module: HubModule, raw: String?) -> Bool {
        enabled(raw).contains(module)
    }

    /// Canonical order, so the key is stable whichever order the boxes were ticked in.
    static func serialize(_ modules: Set<HubModule>) -> String {
        allCases.filter(modules.contains).map(\.rawValue).joined(separator: ",")
    }
}

/// Where the hub's pointer tip sits, in points from the panel's leading edge.
///
/// The tip tracks the status-item icon's centre so the panel visibly hangs off the icon in every
/// icon preset (trio glyph, compact readout, classic symbol, lyric-width item). Near a screen edge
/// the panel itself is pushed inside the visible frame, and the tip then stops at `edgeInset`
/// instead of sliding onto the panel's corner fillet — it still points at the icon, never off-panel.
enum HubCaretPlan {
    /// Height of the pointer strip added above the 560 pt body; the body is untouched.
    static let height: CGFloat = 10
    /// Half the pointer's base width (22 pt base, the same visual weight as a 20 pt glyph).
    static let halfWidth: CGFloat = 11
    /// Keeps the base clear of the 20 pt corner radius so the pointer never sits on the fillet.
    static let edgeInset: CGFloat = 22

    static func centerX(iconCenter: CGFloat, panelWidth: CGFloat) -> CGFloat {
        let minimum = halfWidth + edgeInset
        let maximum = panelWidth - minimum
        guard maximum >= minimum else { return panelWidth / 2 }
        return min(max(iconCenter, minimum), maximum)
    }
}

/// One cell of the hub's month grid. `day` is nil for the leading/trailing blanks that keep the
/// weekday columns aligned.
struct HubCalendarCell: Equatable, Sendable {
    let day: Int?
    let isToday: Bool
}

/// Pure month grid for the Schedules tab: six weeks, weeks starting on the calendar's `firstWeekday`,
/// one cell marked as today. No dates are stored, so it cannot drift from the user's calendar.
enum HubCalendarGrid {
    static let columns = 7
    static let rows = 6

    static func monthStart(for date: Date, calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    static func cells(for month: Date, calendar: Calendar = .current, today: Date = Date()) -> [HubCalendarCell] {
        let start = monthStart(for: month, calendar: calendar)
        let weekday = calendar.component(.weekday, from: start)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        return (0..<(columns * rows)).map { index in
            let day = index - leading + 1
            guard day >= 1, day <= count else { return HubCalendarCell(day: nil, isToday: false) }
            let date = calendar.date(byAdding: .day, value: day - 1, to: start) ?? start
            return HubCalendarCell(day: day, isToday: calendar.isDate(date, inSameDayAs: today))
        }
    }

    /// The calendar's own one-letter weekday names, rotated to `firstWeekday`.
    static func weekdaySymbols(_ calendar: Calendar = .current) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return (0..<columns).map { symbols[(offset + $0) % symbols.count] }
    }
}

// MARK: - ST-1/ST-2: Status Trio appearance and Dock chip preferences

enum StatusTrioRingShape: String, CaseIterable, Identifiable, Sendable {
    case circle, roundedSquare, square

    var id: String { rawValue }

    var title: String {
        switch self {
        case .circle: return "Circle"
        case .roundedSquare: return "Rounded Square"
        case .square: return "Square"
        }
    }
}

enum StatusTrioDockBackground: String, CaseIterable, Identifiable, Sendable {
    case follow, dark, light, clear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .follow: return "Follow"
        case .dark: return "Dark"
        case .light: return "Light"
        case .clear: return "Clear"
        }
    }
}

enum StatusTrioAppearance {
    static let iconSizeKey = "com.katikati.menuBar.statusTrio.iconSize"
    static let ringShapeKey = "com.katikati.menuBar.statusTrio.ringShape"
    static let dockBackgroundKey = "com.katikati.menuBar.statusTrio.dockBackground"
    static let minIconSize = 16.0
    static let maxIconSize = 36.0
    static let defaultIconSize = 24.0

    static func clampIconSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultIconSize }
        return min(maxIconSize, max(minIconSize, value))
    }

    static func iconSize(_ defaults: UserDefaults = .standard) -> Double {
        let stored = defaults.object(forKey: iconSizeKey) as? Double ?? defaultIconSize
        return clampIconSize(stored)
    }

    static func ringShape(_ defaults: UserDefaults = .standard) -> StatusTrioRingShape {
        defaults.string(forKey: ringShapeKey).flatMap(StatusTrioRingShape.init(rawValue:)) ?? .circle
    }

    static func dockBackground(_ defaults: UserDefaults = .standard) -> StatusTrioDockBackground {
        defaults.string(forKey: dockBackgroundKey).flatMap(StatusTrioDockBackground.init(rawValue:)) ?? .follow
    }
}

enum DockWiFiRingSource: String, CaseIterable, Identifiable, Sendable {
    case wifi, volume
    var id: String { rawValue }
    var title: String { self == .wifi ? "Wi-Fi" : "Volume" }
}

enum DockWiFiGlyph: String, CaseIterable, Identifiable, Sendable {
    case auto, wifi, bluetooth, volume
    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .wifi: return "Wi-Fi"
        case .bluetooth: return "Bluetooth"
        case .volume: return "Volume"
        }
    }
}

enum DockWiFiTileShape: String, CaseIterable, Identifiable, Sendable {
    case circle, roundedSquare
    var id: String { rawValue }
    var title: String { self == .circle ? "Circle" : "Rounded Square" }
}

struct DockWiFiItemPrefs: Equatable, Sendable {
    static let ringSourceKey = "com.katikati.dock.wifi.ringSource"
    static let glyphKey = "com.katikati.dock.wifi.glyph"
    static let tileShapeKey = "com.katikati.dock.wifi.tileShape"
    static let showDotsKey = "com.katikati.dock.wifi.showDots"
    static let backgroundKey = "com.katikati.dock.wifi.background"
    static let semanticColorKey = "com.katikati.dock.wifi.semanticColor"
    static let scrollEnabledKey = "com.katikati.dock.wifi.scrollEnabled"
    static let scrollStepKey = "com.katikati.dock.wifi.scrollStep"
    static let naturalDirectionKey = "com.katikati.dock.wifi.naturalDirection"

    var ringSource: DockWiFiRingSource = .wifi
    var glyph: DockWiFiGlyph = .auto
    var tileShape: DockWiFiTileShape = .circle
    var showDots = true
    var background: StatusTrioDockBackground = .follow
    var semanticColor = false
    var scrollEnabled = true
    var scrollStep = 0.04
    var naturalDirection = false

    static func clampScrollStep(_ value: Double) -> Double {
        guard value.isFinite else { return 0.04 }
        return min(0.1, max(0.005, value))
    }

    static func current(_ defaults: UserDefaults = .standard) -> DockWiFiItemPrefs {
        var prefs = DockWiFiItemPrefs()
        prefs.ringSource = defaults.string(forKey: ringSourceKey).flatMap(DockWiFiRingSource.init(rawValue:)) ?? .wifi
        prefs.glyph = defaults.string(forKey: glyphKey).flatMap(DockWiFiGlyph.init(rawValue:)) ?? .auto
        prefs.tileShape = defaults.string(forKey: tileShapeKey).flatMap(DockWiFiTileShape.init(rawValue:)) ?? .circle
        prefs.showDots = (defaults.object(forKey: showDotsKey) as? Bool) ?? true
        prefs.background = defaults.string(forKey: backgroundKey).flatMap(StatusTrioDockBackground.init(rawValue:)) ?? .follow
        prefs.semanticColor = defaults.bool(forKey: semanticColorKey)
        prefs.scrollEnabled = (defaults.object(forKey: scrollEnabledKey) as? Bool) ?? true
        prefs.scrollStep = clampScrollStep(defaults.object(forKey: scrollStepKey) as? Double ?? 0.04)
        prefs.naturalDirection = defaults.bool(forKey: naturalDirectionKey)
        return prefs
    }

    /// Converts a wheel delta into a volume change. Natural direction reverses the sign.
    func volumeDelta(delta: CGFloat, precise: Bool) -> Float {
        let direction: CGFloat = naturalDirection ? -1 : 1
        let scale = precise ? scrollStep * 0.2 : scrollStep
        return Float(delta * direction * scale)
    }
}

// MARK: - ST-1/ST-6: Presets and unified menu-bar instance store

enum StatusTrioPresetKind: String, Codable, Sendable { case text, ring }

enum StatusTrioPresetMetric: String, CaseIterable, Codable, Sendable {
    case battery, cpu, memory, gpu, storage, network, watts, volume, wifi, temperature, fan, input
}

struct StatusTrioPreset: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: StatusTrioPresetKind
    let top: StatusTrioPresetMetric
    let center: StatusTrioPresetMetric
    let footer: StatusTrioPresetMetric
    let template: String
    let isOriginal: Bool
}

enum StatusTrioPresetCatalog {
    static let reference: [StatusTrioPreset] = [
        .init(id: "ref.network", name: "Network", kind: .text, top: .network, center: .network, footer: .network, template: "↑%up\n↓%down", isOriginal: false),
        .init(id: "ref.cpuTemp", name: "CPU + Temperature", kind: .text, top: .cpu, center: .temperature, footer: .cpu, template: "%cpu\n%cpuTemp", isOriginal: false),
        .init(id: "ref.gpuTemp", name: "GPU + Temperature", kind: .text, top: .gpu, center: .temperature, footer: .gpu, template: "%gpu\n%gpuTemp", isOriginal: false),
        .init(id: "ref.ram", name: "RAM", kind: .text, top: .memory, center: .memory, footer: .memory, template: "%ram", isOriginal: false),
        .init(id: "ref.ssd", name: "SSD", kind: .text, top: .storage, center: .storage, footer: .storage, template: "%disk", isOriginal: false),
        .init(id: "ref.power", name: "Power", kind: .text, top: .watts, center: .watts, footer: .battery, template: "%watts", isOriginal: false),
        .init(id: "ref.fan", name: "Fan", kind: .text, top: .fan, center: .fan, footer: .fan, template: "%fan", isOriginal: false),
        .init(id: "ref.cpu", name: "CPU", kind: .text, top: .cpu, center: .cpu, footer: .cpu, template: "%cpu", isOriginal: false),
        .init(id: "ref.gpu", name: "GPU", kind: .text, top: .gpu, center: .gpu, footer: .gpu, template: "%gpu", isOriginal: false),
        .init(id: "ref.ring.cpu", name: "CPU Ring", kind: .ring, top: .cpu, center: .cpu, footer: .temperature, template: "", isOriginal: false),
        .init(id: "ref.ring.batteryPower", name: "Battery Power Ring", kind: .ring, top: .battery, center: .watts, footer: .battery, template: "", isOriginal: false),
        .init(id: "ref.ring.fanTemperature", name: "Fan Temperature Ring", kind: .ring, top: .temperature, center: .fan, footer: .cpu, template: "", isOriginal: false),
        .init(id: "ref.ring.airPodsInput", name: "AirPods Input Ring", kind: .ring, top: .battery, center: .input, footer: .volume, template: "", isOriginal: false)
    ]

    static let original: [StatusTrioPreset] = [
        .init(id: "kk.ring.katiTrio", name: "Kati Trio", kind: .ring, top: .battery, center: .wifi, footer: .volume, template: "", isOriginal: true),
        .init(id: "kk.ring.chargeCurrent", name: "Charge Current", kind: .ring, top: .battery, center: .watts, footer: .battery, template: "", isOriginal: true),
        .init(id: "kk.ring.computePulse", name: "Compute Pulse", kind: .ring, top: .cpu, center: .cpu, footer: .memory, template: "", isOriginal: true),
        .init(id: "kk.ring.signalScout", name: "Signal Scout", kind: .ring, top: .wifi, center: .wifi, footer: .network, template: "", isOriginal: true),
        .init(id: "kk.ring.studioMonitor", name: "Studio Monitor", kind: .ring, top: .input, center: .input, footer: .volume, template: "", isOriginal: true),
        .init(id: "kk.ring.diskKeeper", name: "Disk Keeper", kind: .ring, top: .storage, center: .storage, footer: .storage, template: "", isOriginal: true),
        .init(id: "kk.ring.thermalDuo", name: "Thermal Duo", kind: .ring, top: .cpu, center: .temperature, footer: .gpu, template: "", isOriginal: true),
        .init(id: "kk.text.flowline", name: "Flowline", kind: .text, top: .network, center: .network, footer: .network, template: "↑%up\n↓%down", isOriginal: true),
        .init(id: "kk.text.thermalLens", name: "Thermal Lens", kind: .text, top: .cpu, center: .temperature, footer: .cpu, template: "%cpu · %thermal", isOriginal: true),
        .init(id: "kk.text.memoryLedger", name: "Memory Ledger", kind: .text, top: .memory, center: .memory, footer: .memory, template: "%ram · %memoryState · %memUsed", isOriginal: true),
        .init(id: "kk.text.chargeCurve", name: "Charge Curve", kind: .text, top: .battery, center: .watts, footer: .battery, template: "%battery · %watts · %remaining", isOriginal: true),
        .init(id: "kk.text.studioLine", name: "Studio Line", kind: .text, top: .input, center: .volume, footer: .volume, template: "%audio · %volume", isOriginal: true),
        .init(id: "kk.text.signalCard", name: "Signal Card", kind: .text, top: .wifi, center: .network, footer: .wifi, template: "%ssid · %rssi", isOriginal: true),
        .init(id: "kk.text.diskLedger", name: "Disk Ledger", kind: .text, top: .storage, center: .storage, footer: .storage, template: "%disk · %diskFree", isOriginal: true),
        .init(id: "kk.text.katiMix", name: "Kati Mix", kind: .text, top: .cpu, center: .memory, footer: .cpu, template: "%cpu\n%ram", isOriginal: true)
    ]

    static let all: [StatusTrioPreset] = reference + original
    static let allowedTokens: Set<String> = [
        "cpu", "gpu", "ram", "disk", "diskFree", "battery", "watts", "cpuTemp", "gpuTemp", "fan",
        "up", "down", "volume", "thermal", "memoryState", "memUsed", "remaining", "audio", "input", "ssid", "rssi"
    ]

    static func preset(id: String) -> StatusTrioPreset? { all.first { $0.id == id } }

    static func templateTokens(in template: String) -> [String] {
        template.split(separator: "%", omittingEmptySubsequences: false).dropFirst().map { part in
            String(part.prefix { $0.isLetter })
        }
    }

    static var isValid: Bool {
        let ids = all.map(\.id)
        guard Set(ids).count == ids.count, all.count == 28 else { return false }
        return all.allSatisfy { preset in
            guard !preset.id.isEmpty, !preset.name.isEmpty else { return false }
            return templateTokens(in: preset.template).allSatisfy(allowedTokens.contains)
        }
    }
}

enum MenuBarInstanceKind: String, Codable, Sendable { case ring, text }

struct MenuBarInstance: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: MenuBarInstanceKind
    var presetID: String
    var enabled: Bool
    var template: String?
}

/// One persisted source for every menu bar status item: the primary ring, migrated multi-metric
/// items, and user-added presets share the 20-item cap and one snapshot.
enum MenuBarInstanceStore {
    static let storageKey = "com.katikati.menuBar.statusTrio.instances"
    static let maxInstances = 20

    static let primaryInstance = MenuBarInstance(
        id: "primary", kind: .ring, presetID: "kk.ring.katiTrio", enabled: true, template: nil
    )

    static func metricInstanceID(_ metric: MenuBarMetric) -> String { "metric.\(metric.rawValue)" }

    static func metricPresetID(_ metric: MenuBarMetric) -> String {
        switch metric {
        case .cpu: return "ref.cpu"
        case .memory: return "ref.ram"
        case .gpu: return "ref.gpu"
        case .storage: return "ref.ssd"
        case .battery: return "ref.power"
        case .network: return "ref.network"
        }
    }

    static func defaultTemplate(for metric: MenuBarMetric) -> String {
        switch metric {
        case .cpu: return "%cpu"
        case .memory: return "%ram"
        case .gpu: return "%gpu"
        case .storage: return "%disk"
        case .battery: return "%battery"
        case .network: return "↑%up\n↓%down"
        }
    }

    static func metricInstance(_ metric: MenuBarMetric) -> MenuBarInstance {
        MenuBarInstance(id: metricInstanceID(metric), kind: .text, presetID: metricPresetID(metric),
                        enabled: true, template: defaultTemplate(for: metric))
    }

    static func isKnown(_ instance: MenuBarInstance) -> Bool {
        guard !instance.id.isEmpty, instance.id != primaryInstance.id else { return false }
        if instance.id.hasPrefix("metric.") {
            let raw = String(instance.id.dropFirst("metric.".count))
            guard let metric = MenuBarMetric(rawValue: raw), instance.presetID == metricPresetID(metric) else { return false }
            return instance.kind == .text
                && !(instance.template ?? defaultTemplate(for: metric)).isEmpty
                && StatusTrioPresetCatalog.templateTokens(in: instance.template ?? defaultTemplate(for: metric))
                    .allSatisfy(StatusTrioPresetCatalog.allowedTokens.contains)
        }
        guard let preset = StatusTrioPresetCatalog.preset(id: instance.presetID) else { return false }
        if instance.kind == .ring { return preset.kind == .ring }
        let template = instance.template ?? preset.template
        return !template.isEmpty
            && StatusTrioPresetCatalog.templateTokens(in: template).allSatisfy(StatusTrioPresetCatalog.allowedTokens.contains)
    }

    static func normalize(_ input: [MenuBarInstance]) -> [MenuBarInstance] {
        var seen: Set<String> = [primaryInstance.id]
        var out = [primaryInstance]
        for instance in input where instance.id != primaryInstance.id
            && seen.insert(instance.id).inserted && isKnown(instance) {
            out.append(instance)
            if out.count == maxInstances { break }
        }
        return out
    }

    static func migrated(defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        var out = [primaryInstance]
        for metric in MenuBarMetric.allCases where MenuBarStatModel.isEnabled(metric, defaults: defaults) {
            out.append(metricInstance(metric))
        }
        return normalize(out)
    }

    static func current(_ defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        if let data = defaults.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([MenuBarInstance].self, from: data) {
            return normalize(decoded)
        }
        return migrated(defaults: defaults)
    }

    static func save(_ instances: [MenuBarInstance], defaults: UserDefaults = .standard) {
        let normalized = normalize(instances)
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: storageKey)
        }
    }

    @discardableResult
    static func syncingMetric(_ metric: MenuBarMetric, enabled: Bool, defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        var all = current(defaults)
        let id = metricInstanceID(metric)
        if let index = all.firstIndex(where: { $0.id == id }) {
            all[index].enabled = enabled
        } else if enabled, all.count < maxInstances {
            all.append(metricInstance(metric))
        }
        all = normalize(all)
        save(all, defaults: defaults)
        return all
    }

    static func canAdd(_ instances: [MenuBarInstance]) -> Bool {
        normalize(instances).count < maxInstances
    }

    @discardableResult
    static func adding(presetID: String, template: String? = nil, kind: MenuBarInstanceKind? = nil,
                       defaults: UserDefaults = .standard) -> [MenuBarInstance]? {
        guard let preset = StatusTrioPresetCatalog.preset(id: presetID) else { return nil }
        var all = current(defaults)
        guard all.count < maxInstances else { return nil }
        let instance = MenuBarInstance(
            id: "\(presetID).\(UUID().uuidString)",
            kind: kind ?? (preset.kind == .ring ? .ring : .text),
            presetID: presetID,
            enabled: true,
            template: template ?? (preset.kind == .text ? preset.template : nil)
        )
        guard isKnown(instance) else { return nil }
        all.append(instance)
        all = normalize(all)
        save(all, defaults: defaults)
        return all
    }

    @discardableResult
    static func removing(id: String, defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        var all = current(defaults)
        guard id != primaryInstance.id else { return all }
        all.removeAll { $0.id == id }
        all = normalize(all)
        save(all, defaults: defaults)
        return all
    }

    @discardableResult
    static func moving(id: String, by delta: Int, defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        var all = current(defaults)
        guard id != primaryInstance.id, let index = all.firstIndex(where: { $0.id == id }) else { return all }
        let target = min(max(0, index + delta), all.count - 1)
        guard target != index else { return all }
        let item = all.remove(at: index)
        all.insert(item, at: target)
        all = normalize(all)
        save(all, defaults: defaults)
        return all
    }

    @discardableResult
    static func setEnabled(id: String, enabled: Bool, defaults: UserDefaults = .standard) -> [MenuBarInstance] {
        var all = current(defaults)
        guard id != primaryInstance.id, let index = all.firstIndex(where: { $0.id == id }) else { return all }
        all[index].enabled = enabled
        all = normalize(all)
        save(all, defaults: defaults)
        return all
    }
}

// MARK: - ST-3/ST-6: Hardware cards and status-panel order

struct HardwareRingCardModel: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable { case cpu, gpu, ram, ssd }

    let kind: Kind
    let title: String
    let topText: String
    let centerText: String
    let fraction: Double?
    var id: String { kind.rawValue }

    static func cards(
        cpu: Double,
        gpu: Double?,
        memory: Double,
        diskUsed: Double,
        diskFreeBytes: Double,
        diskTotalBytes: Double,
        memoryUsedBytes: Double? = nil,
        memoryState: String? = nil,
        cpuTemperature: Double? = nil,
        gpuTemperature: Double? = nil
    ) -> [HardwareRingCardModel] {
        func clamped(_ value: Double?) -> Double? {
            guard let value, value.isFinite else { return nil }
            return min(1, max(0, value))
        }
        func percent(_ value: Double?) -> String {
            guard let value = clamped(value) else { return "–" }
            return "\(Int((value * 100).rounded()))%"
        }
        func temp(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "–" }
            return "\(Int(value.rounded()))°"
        }
        let free = max(0, diskFreeBytes)
        let usedBytes = max(0, diskTotalBytes - free)
        let memoryCenter: String
        if let memoryUsedBytes, memoryUsedBytes > 0 {
            memoryCenter = SystemMonitorFormat.bytes(memoryUsedBytes)
        } else {
            memoryCenter = memoryState ?? "–"
        }
        return [
            .init(kind: .cpu, title: "CPU", topText: percent(cpu), centerText: temp(cpuTemperature), fraction: clamped(cpu)),
            .init(kind: .gpu, title: "GPU", topText: percent(gpu), centerText: temp(gpuTemperature), fraction: clamped(gpu)),
            .init(kind: .ram, title: "RAM", topText: percent(memory), centerText: memoryCenter, fraction: clamped(memory)),
            .init(kind: .ssd, title: "SSD", topText: percent(diskUsed),
                  centerText: usedBytes > 0 ? SystemMonitorFormat.bytes(usedBytes).replacingOccurrences(of: " ", with: "") : "–",
                  fraction: clamped(diskUsed))
        ]
    }
}

enum StatusPanelModule: String, CaseIterable, Identifiable, Codable, Sendable {
    case wifi, bluetooth, battery, audio, hardware, network

    var id: String { rawValue }
    var title: String {
        switch self {
        case .wifi: return String(localized: "Wi-Fi")
        case .bluetooth: return String(localized: "Bluetooth")
        case .battery: return String(localized: "Battery")
        case .audio: return String(localized: "Audio")
        case .hardware: return String(localized: "Hardware")
        case .network: return String(localized: "Network")
        }
    }
}

enum StatusPanelOrder {
    static let defaultsKey = "com.katikati.statusPanel.order"
    static let defaultOrder: [StatusPanelModule] = [.wifi, .bluetooth, .battery, .audio, .hardware, .network]

    static func current(_ defaults: UserDefaults = .standard) -> [StatusPanelModule] {
        current(rawValue: defaults.string(forKey: defaultsKey))
    }

    static func current(rawValue raw: String?) -> [StatusPanelModule] {
        let raw = raw ?? ""
        var out = raw.split(separator: ",").compactMap { StatusPanelModule(rawValue: String($0)) }
        var seen = Set<StatusPanelModule>()
        out = out.filter { seen.insert($0).inserted }
        for module in defaultOrder where seen.insert(module).inserted { out.append(module) }
        return out
    }

    static func save(_ modules: [StatusPanelModule], defaults: UserDefaults = .standard) {
        defaults.set(modules.map(\.rawValue).joined(separator: ","), forKey: defaultsKey)
    }

    static func moving(_ module: StatusPanelModule, by delta: Int, defaults: UserDefaults = .standard) -> [StatusPanelModule] {
        var all = current(defaults)
        guard let index = all.firstIndex(of: module) else { return all }
        let target = min(max(0, index + delta), all.count - 1)
        guard target != index else { return all }
        all.swapAt(index, target)
        save(all, defaults: defaults)
        return all
    }
}

/// One shared value snapshot read by every menu-bar instance, the Dock chip and the panels.
struct StatusTrioSnapshot: Equatable, Sendable {
    var status = SystemStatus()
    var system = SystemSnapshot()
    var gpuUsage: Double?
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var fanRPM: Double?
    var memoryState: String?
    var audioOutputName: String?
    var inputDeviceName: String?
    var bluetoothAudioPlaying = false
    var batteryDetails: BatteryDetails?
}

/// Pure ref-count of snapshot consumers. Extracted so the acquire/release/isRunning behaviour of
/// `StatusTrioSnapshotStore` can be tested without the store's service side effects.
struct StatusTrioConsumerCounter: Equatable, Sendable {
    private(set) var consumers: Int = 0
    var isRunning: Bool { consumers > 0 }
    /// Returns true when this acquire transitions 0 -> 1 (first consumer).
    mutating func acquire() -> Bool {
        let first = consumers == 0
        consumers += 1
        return first
    }
    /// Returns true when this release transitions 1 -> 0 (last consumer).
    mutating func release() -> Bool {
        guard consumers > 0 else { return false }
        consumers -= 1
        return consumers == 0
    }
}

enum StatusTrioTemplate {
    static func expand(_ template: String, snapshot: StatusTrioSnapshot, gpu: Double? = nil) -> String {
        let status = snapshot.status
        let system = snapshot.system
        func percent(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "–" }
            return "\(Int((min(1, max(0, value)) * 100).rounded()))%"
        }
        func bytes(_ value: Double) -> String { SystemMonitorFormat.bytes(value) }
        let replacements: [String: String] = [
            "%cpu": percent(system.cpu),
            "%gpu": percent(gpu ?? snapshot.gpuUsage),
            "%ram": percent(system.memory.fraction),
            "%disk": percent(system.disk.usedFraction),
            "%diskFree": bytes(Double(system.disk.free)),
            "%battery": status.battery.level.map { "\($0)%" } ?? "–",
            "%watts": status.battery.facts.watts.map { String(format: "%.1f W", $0) } ?? "–",
            "%cpuTemp": snapshot.cpuTemperature.map { String(format: "%.0f°", $0) } ?? "–",
            "%gpuTemp": snapshot.gpuTemperature.map { String(format: "%.0f°", $0) } ?? "–",
            "%fan": snapshot.fanRPM.map { "\(Int($0.rounded())) RPM" } ?? "–",
            "%up": bytes(system.up),
            "%down": bytes(system.down),
            "%volume": "\(status.volume.percent)%",
            "%thermal": status.battery.facts.thermal.name,
            "%memoryState": snapshot.memoryState ?? "–",
            "%memUsed": bytes(Double(system.memory.used)),
            "%remaining": PowerFacts.durationText(status.battery.facts.secondsRemaining) ?? "–",
            "%audio": snapshot.audioOutputName ?? "–",
            "%input": snapshot.inputDeviceName ?? "–",
            "%ssid": status.wifi.ssid ?? String(localized: "Wi-Fi"),
            "%rssi": status.wifi.rssi.map { "\($0) dBm" } ?? "–"
        ]
        var out = template
        for (token, value) in replacements {
            out = out.replacingOccurrences(of: token, with: value)
        }
        return out
    }
}

// MARK: - ST-1c/ST-2a: Pure Status Trio icon scene (value types + geometry)

/// Pure description of the three-region Status Trio icon. No AppKit/SwiftUI side effects:
/// callers build a scene from a render key and the renderer draws it.
struct StatusTrioIconScene: Equatable, Hashable, Sendable {
    // Style
    let side: CGFloat
    let stroke: StatusTrioStrokeWeight
    let ringShape: StatusTrioRingShape
    let dockBackground: StatusTrioDockBackground
    let semanticColor: Bool
    let isDarkMenuBar: Bool
    let hasUpdateDot: Bool

    // Top region: battery / charging / LPM marker
    let isCharging: Bool
    let isLowBattery: Bool
    let isLowPowerMode: Bool
    let batteryBucket: Int?

    // Middle region: Wi-Fi / BT audio / input source / metric / watts
    let link: NetworkLinkKind
    let primaryMetric: StatusTrioPrimaryMetric
    let primaryReadout: String
    let primaryBucket: Int?
    let readoutText: String?

    // Footer region: volume dots / arc
    let volumeDots: Int
    let isMuted: Bool

    // Indicator dots
    let leftIndicatorMetric: StatusTrioIndicatorMetric
    let leftIndicatorLevel: Int?
    let rightIndicatorMetric: StatusTrioIndicatorMetric
    let rightIndicatorLevel: Int?
    let bottomIndicatorMetric: StatusTrioIndicatorMetric
    let bottomIndicatorLevel: Int?

    // Region descriptors
    enum TopMarker: String, Equatable, Hashable, Sendable { case battery, charging, lowPowerMode }
    enum MiddleContent: Equatable, Hashable, Sendable {
        case wifi, bluetoothAudio, inputSource, metric(StatusTrioPrimaryMetric), watts, none
    }
    enum FooterContent: Equatable, Hashable, Sendable {
        case volumeDots(Int), volumeArc, none
    }

    let topMarker: TopMarker
    let middleContent: MiddleContent
    let footerContent: FooterContent

    // Geometry (pure)
    var center: CGPoint { CGPoint(x: side / 2, y: side / 2) }
    var radius: CGFloat { side * 0.35 }
    var lineWidth: CGFloat { max(1.0, side / 24 * CGFloat(stroke.lineWidth)) }
    /// The ring draws a 260° arc.
    var arcFraction: Double { 260.0 / 360.0 }
    var clampedSide: CGFloat { min(36, max(16, side)) }

    init(key: StatusTrioRenderKey, side: CGFloat? = nil) {
        let resolvedSide = side ?? CGFloat(key.iconSize)
        self.side = min(36, max(16, resolvedSide))
        self.stroke = key.stroke
        self.ringShape = key.ringShape
        self.dockBackground = key.dockBackground
        self.semanticColor = key.semanticColor
        self.isDarkMenuBar = key.isDarkMenuBar
        self.hasUpdateDot = key.hasUpdateDot
        self.isCharging = key.isCharging
        self.isLowBattery = key.isLowBattery
        self.isLowPowerMode = key.isLowPowerMode
        self.batteryBucket = key.batteryBucket
        self.link = key.link
        self.primaryMetric = key.primaryMetric
        self.primaryReadout = key.primaryReadout
        self.primaryBucket = key.primaryBucket
        self.readoutText = key.readoutText
        self.volumeDots = key.volumeDots
        self.isMuted = key.isMuted
        self.leftIndicatorMetric = key.leftIndicatorMetric
        self.leftIndicatorLevel = key.leftIndicatorLevel
        self.rightIndicatorMetric = key.rightIndicatorMetric
        self.rightIndicatorLevel = key.rightIndicatorLevel
        self.bottomIndicatorMetric = key.bottomIndicatorMetric
        self.bottomIndicatorLevel = key.bottomIndicatorLevel

        self.topMarker = key.isCharging ? .charging : (key.isLowPowerMode ? .lowPowerMode : .battery)
        self.middleContent = .metric(key.primaryMetric)
        self.footerContent = key.volumeDots > 0 ? .volumeDots(key.volumeDots) : .none
    }
}
