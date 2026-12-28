import AppKit
import Combine
import SwiftUI

/// TH-2 — the live lane probe. Reads one display's numbers and asks `NotchExclusionGeometry`
/// where an item may sit. It is the only place that turns `NSScreen` into the pure model; it runs when
/// a caller asks, never on a timer.
@MainActor
enum MenuBarLaneProbe {
    /// Points our own status items need before placing them is worth it.
    static let minimumOwnItemWidth: CGFloat = 28

    /// The lanes the notch and the island leave free on this display.
    ///
    /// `islandExpanded` is the island's live state: while it is open the panel covers a wider strip,
    /// so the lanes must be measured against that panel rather than the resting capsule. The gate
    /// gets the same numbers the readout prints.
    static func zone(on screen: NSScreen, clearance: CGFloat? = nil, islandExpanded: Bool = false) -> NotchExclusionZone {
        let plan = MenuBarThawStore().load()
        let effectiveClearance = clearance ?? (plan.keepItemsClearOfNotch ? plan.resolvedClearance : 0)
        let menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        let metrics = NotchGeometry.metrics(
            screenWidth: screen.frame.width,
            safeAreaTop: screen.safeAreaInsets.top,
            auxLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxRightWidth: screen.auxiliaryTopRightArea?.width,
            menuBarHeight: menuBarHeight)
        let island = NotchExclusionGeometry.islandSilhouette(
            hasHardwareNotch: metrics.hasHardwareNotch,
            closedSize: NotchGeometry.closedCapsuleSize(metrics, showsActivity: false),
            openSize: NotchGeometry.openSize,
            isExpanded: islandExpanded)
        return NotchExclusionGeometry.zone(
            forMetrics: metrics,
            in: screen.frame,
            menuBarHeight: menuBarHeight,
            islandSize: island,
            islandExpanded: islandExpanded,
            clearance: CGFloat(effectiveClearance))
    }

    /// Whether the right lane can hold one of our items at all.
    static func hasRoomForOwnItem(on screen: NSScreen?) -> Bool {
        guard let screen else { return false }
        return zone(on: screen).lane(fitting: minimumOwnItemWidth) != nil
    }
}

/// Pass 2 — the menu-bar readout is multi-metric (Stats-style): one status item per enabled
/// metric, each with its own display style, and a click menu with every reading plus the usual
/// shortcuts. Off by default: the items and the 1 s sampler exist only while at least one metric
/// is on, so a user who never enables it pays nothing (the Phase 20c discipline, kept).
@MainActor
final class MenuBarSystemItem: NSObject {
    /// The master switch; same key the old single CPU/MEM readout used.
    static let enabledKey = MenuBarStatModel.masterEnabledKey

    private struct RenderKey: Equatable {
        let style: MenuBarMetricStyle
        let pillLabel: String
        let tone: MenuBarBatteryPillTone?
        let charging: Bool
        let bucket: Int?
        let symbol: String?
    }

    private let snapshotStore = StatusTrioSnapshotStore.shared
    private var items: [String: NSStatusItem] = [:]
    private var imageCache: [MenuBarMetric: (key: RenderKey, image: NSImage?)] = [:]
    private var sink: AnyCancellable?
    private var holdsGPUConsumer = false
    private var observer: NSObjectProtocol?
    /// TH-2 follow-up — the two moments the lane can change without a settings write: a display is
    /// plugged in or removed, and the island opens or closes.
    private var screenObserver: NSObjectProtocol?
    private var islandSubscription: AnyCancellable?
    var onOpenHub: (NSStatusBarButton) -> Void = { _ in }
    var onOpenContextMenu: (NSStatusBarButton) -> Void = { _ in }

    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.apply() }
        }
        // TH-2 follow-up: the lane is a property of the display set, not of a settings value. Without
        // this observer an item placed on the built-in display stayed there after the user unplugged
        // the external one (or the menu bar moved to a screen with no lane), because `apply()` only
        // ran on a defaults write.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.apply() }
        }
        // An item created while the island is open would land behind the open panel and stay there.
        // The gate defers it; this re-runs the gate when the island closes.
        islandSubscription = LiveActivityFeed.shared.$isNotchExpanded
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.apply() }
        apply()
    }

    private func isOn(_ metric: MenuBarMetric) -> Bool { MenuBarStatModel.isEnabled(metric) }

    private func style(_ metric: MenuBarMetric) -> MenuBarMetricStyle {
        MenuBarStatModel.style(UserDefaults.standard.string(forKey: MenuBarStatModel.styleKey(metric)), for: metric)
    }

    private func apply() {
        let masterOn = UserDefaults.standard.bool(forKey: Self.enabledKey)
        let defaults = UserDefaults.standard
        let instances = MenuBarInstanceStore.current(defaults)
        if defaults.data(forKey: MenuBarInstanceStore.storageKey) == nil {
            MenuBarInstanceStore.save(instances, defaults: defaults)
        }
        let enabledMetrics = instances.compactMap { instance -> MenuBarMetric? in
            guard instance.enabled, instance.id.hasPrefix("metric.") else { return nil }
            return MenuBarMetric(rawValue: String(instance.id.dropFirst("metric.".count)))
        }
        // Metric items remain subject to the existing notch-safe lane gate.
        let hasLaneRoom = MenuBarLaneProbe.hasRoomForOwnItem(on: NSScreen.main ?? NSScreen.screens.first)
        let gatePlan = MenuBarMetricGate.plan(
            isMasterOn: masterOn,
            laneFits: hasLaneRoom,
            islandIsOpen: LiveActivityFeed.shared.isNotchExpanded,
            enabled: enabledMetrics.map(\.rawValue),
            existing: items.keys.compactMap(Self.metric(forInstanceID:)).map(\.rawValue))
        let removedMetricIDs = Set(gatePlan.remove.map { "metric.\($0)" })
        let allowedMetricIDs = Set(gatePlan.add.map { "metric.\($0)" })
            .union(items.keys.filter { Self.metric(forInstanceID: $0) != nil && !removedMetricIDs.contains($0) })
        let allowExtras = hasLaneRoom && !LiveActivityFeed.shared.isNotchExpanded
        let enabledExtras = instances.filter {
            $0.enabled && $0.id != MenuBarInstanceStore.primaryInstance.id && !$0.id.hasPrefix("metric.")
        }
        let desiredIDs = allowedMetricIDs.union(allowExtras ? Set(enabledExtras.map(\.id)) : [])
        for (id, item) in Array(items) where !desiredIDs.contains(id) {
            NSStatusBar.system.removeStatusItem(item)
            items[id] = nil
            if let metric = Self.metric(forInstanceID: id) { imageCache[metric] = nil }
        }
        for instance in instances where desiredIDs.contains(instance.id) && items[instance.id] == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            HoverTrace.statusItem(site: "menuBarInstance:\(instance.id)", length: item.length, square: false,
                                  title: item.button?.title ?? "", image: nil)
            item.menu = nil
            item.button?.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            item.button?.target = self
            item.button?.action = #selector(handleInstanceClick(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseDown])
            items[instance.id] = item
        }
        if items.isEmpty {
            if holdsGPUConsumer {
                holdsGPUConsumer = false
                snapshotStore.releaseGPU()
            }
            if sink != nil {
                sink = nil
                snapshotStore.release()
            }
        } else if sink == nil {
            snapshotStore.acquire()
            sink = snapshotStore.$snapshot.sink { [weak self] snapshot in self?.render(snapshot) }
        }
        let instancesByID = Dictionary(uniqueKeysWithValues: instances.map { ($0.id, $0) })
        let needsGPU = items.keys.compactMap { instancesByID[$0] }.contains(where: Self.requiresGPU)
        if needsGPU != holdsGPUConsumer {
            holdsGPUConsumer = needsGPU
            if needsGPU { snapshotStore.acquireGPU() } else { snapshotStore.releaseGPU() }
        }
        render(snapshotStore.snapshot)
    }

    @objc private func handleInstanceClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        switch StatusMenuController.clickAction(eventType: event?.type, modifierFlags: event?.modifierFlags ?? []) {
        case .toggleHub: onOpenHub(sender)
        case .contextMenu: onOpenContextMenu(sender)
        }
    }

    private static func requiresGPU(_ instance: MenuBarInstance) -> Bool {
        if metric(forInstanceID: instance.id) == .gpu { return true }
        guard let preset = StatusTrioPresetCatalog.preset(id: instance.presetID) else { return false }
        return preset.top == .gpu || preset.center == .gpu || preset.footer == .gpu
            || StatusTrioPresetCatalog.templateTokens(in: instance.template ?? preset.template).contains("gpu")
    }

    private func render(_ snapshot: StatusTrioSnapshot) {
        applySnapshotToItems(snapshot)
    }

    private func applySnapshotToItems(_ snapshot: StatusTrioSnapshot) {
        let system = snapshot.system
        let batteryStatus = snapshot.status.battery
        let values = MenuBarStatValues(
            cpu: system.cpu,
            memory: system.memory.fraction,
            gpu: snapshot.gpuUsage,
            storageUsed: system.disk.usedFraction,
            storageFreeBytes: Double(system.disk.free),
            storageTotalBytes: Double(system.disk.total),
            battery: batteryStatus.level.map {
                MenuBarBattery(
                    fraction: Double($0) / 100,
                    isCharging: batteryStatus.isCharging,
                    secondsRemaining: batteryStatus.facts.secondsRemaining,
                    watts: batteryStatus.facts.watts)
            },
            down: system.down,
            up: system.up)
        let instances = Dictionary(uniqueKeysWithValues: MenuBarInstanceStore.current().map { ($0.id, $0) })
        for (id, item) in items {
            guard let instance = instances[id] else { continue }
            guard let metric = Self.metric(forInstanceID: id) else {
                renderPresetInstance(instance, item: item)
                continue
            }
            let style = style(metric)
            let text = MenuBarStatModel.statusText(metric: metric, style: style, values: values)
            item.button?.title = text
            item.button?.image = image(metric: metric, style: style, values: values)
            item.button?.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
            item.button?.toolTip = "\(Self.name(metric)) \(MenuBarStatModel.menuRowText(metric: metric, values: values))"
        }
    }

    private func renderPresetInstance(_ instance: MenuBarInstance, item: NSStatusItem) {
        let snap = snapshotStore.snapshot
        let defaults = UserDefaults.standard
        let preset = StatusTrioPresetCatalog.preset(id: instance.presetID)
        switch instance.kind {
        case .text:
            let template = instance.template ?? preset?.template ?? "%cpu"
            let text = StatusTrioTemplate.expand(template, snapshot: snap)
            item.button?.image = nil
            item.button?.title = text
            item.button?.toolTip = text
        case .ring:
            let isDark = (item.button?.effectiveAppearance ?? NSApp.effectiveAppearance)
                .bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let key = StatusTrioRenderKey(
                status: snap.status,
                stroke: .current(defaults),
                semanticColor: defaults.bool(forKey: MenuBarHubPrefs.semanticAlertsKey),
                showCompactReadout: false,
                showBluetoothAudio: (defaults.object(forKey: MenuBarHubPrefs.bluetoothInRingKey) as? Bool) ?? true,
                primaryMetric: Self.primaryMetric(preset?.top ?? .battery),
                primaryLabelOverride: preset?.name,
                primaryReadoutOverride: preset.map { Self.readout(for: $0.center, snapshot: snap) },
                primaryReadoutIsPercent: preset == nil,
                primaryFractionOverride: preset.flatMap { Self.fraction(for: $0.top, snapshot: snap) },
                overridesPrimaryFraction: preset != nil,
                leftIndicatorMetric: .off,
                rightIndicatorMetric: .off,
                bottomIndicatorMetric: preset.map { Self.indicatorMetric($0.footer) } ?? .off,
                cpuUsage: snap.system.cpu,
                memoryUsage: snap.system.memory.fraction,
                isDarkMenuBar: isDark,
                hasUpdateDot: false,
                iconSize: StatusTrioAppearance.iconSize(defaults),
                ringShape: StatusTrioAppearance.ringShape(defaults),
                dockBackground: StatusTrioAppearance.dockBackground(defaults)
            )
            item.button?.title = ""
            item.button?.image = StatusTrioIconRenderer.image(for: key)
            item.button?.imagePosition = .imageOnly
            let center = preset.map { Self.readout(for: $0.center, snapshot: snap) } ?? ""
            let footer = preset.map { Self.readout(for: $0.footer, snapshot: snap) } ?? ""
            item.button?.toolTip = [preset?.name, center, footer].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    private static func metric(forInstanceID id: String) -> MenuBarMetric? {
        guard id.hasPrefix("metric.") else { return nil }
        return MenuBarMetric(rawValue: String(id.dropFirst("metric.".count)))
    }

    private static func primaryMetric(_ metric: StatusTrioPresetMetric) -> StatusTrioPrimaryMetric {
        switch metric {
        case .battery: return .battery
        case .cpu: return .cpu
        case .memory: return .memory
        case .volume: return .volume
        default: return .cpu
        }
    }

    private static func fraction(for metric: StatusTrioPresetMetric, snapshot: StatusTrioSnapshot) -> Double? {
        switch metric {
        case .battery: return snapshot.status.battery.level.map { Double($0) / 100 }
        case .cpu: return snapshot.system.cpu.isFinite ? snapshot.system.cpu : nil
        case .gpu: return snapshot.gpuUsage
        case .memory: return snapshot.system.memory.fraction.isFinite ? snapshot.system.memory.fraction : nil
        case .storage: return snapshot.system.disk.usedFraction.isFinite ? snapshot.system.disk.usedFraction : nil
        case .wifi: return snapshot.status.wifi.symbolVariableValue
        case .volume: return snapshot.status.volume.isMuted ? 0 : Double(snapshot.status.volume.level)
        case .network, .watts, .temperature, .fan, .input: return nil
        }
    }

    private static func readout(for metric: StatusTrioPresetMetric, snapshot: StatusTrioSnapshot) -> String {
        switch metric {
        case .battery: return snapshot.status.battery.level.map { "\($0)%" } ?? "–"
        case .cpu: return snapshot.system.cpu.isFinite ? SystemMonitorFormat.percent(snapshot.system.cpu) : "–"
        case .gpu: return snapshot.gpuUsage.map(SystemMonitorFormat.percent) ?? "–"
        case .memory: return snapshot.system.memory.fraction.isFinite ? SystemMonitorFormat.percent(snapshot.system.memory.fraction) : "–"
        case .storage: return snapshot.system.disk.usedFraction.isFinite ? SystemMonitorFormat.percent(snapshot.system.disk.usedFraction) : "–"
        case .network:
            return "↓\(SystemMonitorFormat.bytes(snapshot.system.down))/s ↑\(SystemMonitorFormat.bytes(snapshot.system.up))/s"
        case .watts: return snapshot.status.battery.facts.watts.map { String(format: "%.1f W", $0) } ?? "–"
        case .volume: return "\(snapshot.status.volume.percent)%"
        case .wifi: return SystemMonitorFormat.percent(snapshot.status.wifi.symbolVariableValue)
        case .temperature: return snapshot.cpuTemperature.map { String(format: "%.0f°", $0) } ?? "–"
        case .fan: return snapshot.fanRPM.map { "\(Int($0.rounded())) RPM" } ?? "–"
        case .input: return snapshot.inputDeviceName.map { String($0.prefix(8)) } ?? "–"
        }
    }

    private static func indicatorMetric(_ metric: StatusTrioPresetMetric) -> StatusTrioIndicatorMetric {
        switch metric {
        case .volume: return .volume
        case .memory: return .memory
        case .cpu: return .cpu
        case .network: return .network
        default: return .off
        }
    }

    private func image(metric: MenuBarMetric, style: MenuBarMetricStyle, values: MenuBarStatValues) -> NSImage? {
        let key: RenderKey
        switch style {
        case .nestedPill:
            key = RenderKey(
                style: style,
                pillLabel: MenuBarStatModel.batteryPillLabel(values.battery),
                tone: MenuBarStatModel.batteryPillTone(values.battery),
                charging: values.battery?.isCharging == true,
                bucket: nil,
                symbol: nil
            )
        case .barGraph, .pieChart:
            let bucket = Int(((MenuBarStatModel.imageFraction(metric: metric, values: values) ?? 0) * 100).rounded())
            key = RenderKey(style: style, pillLabel: "", tone: nil, charging: false, bucket: bucket, symbol: nil)
        case .iconOnly, .percentage, .available, .used, .remainingTime, .watts:
            let symbol = MenuBarStatModel.symbolName(metric: metric, values: values)
            key = RenderKey(style: style, pillLabel: "", tone: nil, charging: false, bucket: nil, symbol: symbol)
        }
        if let cached = imageCache[metric], cached.key == key {
            return cached.image
        }
        let rendered: NSImage?
        switch style {
        case .barGraph:
            rendered = Self.barImage(MenuBarStatModel.imageFraction(metric: metric, values: values))
        case .pieChart:
            rendered = Self.pieImage(MenuBarStatModel.imageFraction(metric: metric, values: values))
        case .iconOnly, .percentage, .available, .used, .remainingTime, .watts:
            rendered = key.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        case .nestedPill:
            rendered = Self.nestedBatteryPillImage(values.battery)
        }
        imageCache[metric] = (key, rendered)
        return rendered
    }

    private static func name(_ metric: MenuBarMetric) -> String { MenuBarStatModel.displayName(metric) }

    // MARK: - Template images for the drawing styles (tint to the menu bar automatically)

    private static func nestedBatteryPillImage(_ battery: MenuBarBattery?) -> NSImage {
        let label = MenuBarStatModel.batteryPillLabel(battery)
        let tone = MenuBarStatModel.batteryPillTone(battery)
        let charging = battery?.isCharging == true
        let font = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        let textColor: NSColor = tone == .warning ? NSColor(white: 0.08, alpha: 1) : .white
        let fillColor: NSColor = {
            switch tone {
            case .healthy, .charging: return .systemGreen
            case .warning: return .systemYellow
            case .critical: return .systemRed
            }
        }()
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let textSize = (label as NSString).size(withAttributes: attrs)
        let boltImage: NSImage? = charging
            ? NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(
                    NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
                        .applying(.init(hierarchicalColor: textColor))
                )
            : nil
        let boltWidth = boltImage?.size.width ?? 0
        let boltGap: CGFloat = boltWidth > 0 ? 1.5 : 0
        let contentWidth = textSize.width + boltGap + boltWidth
        let bodyWidth = ceil(max(26, contentWidth + 8))
        let totalWidth = bodyWidth + 2.5
        let image = NSImage(size: NSSize(width: totalWidth, height: 16), flipped: false) { _ in
            NSGraphicsContext.current?.shouldAntialias = true
            let bodyRect = NSRect(x: 0.5, y: 1.5, width: bodyWidth - 1, height: 13)
            let shell = NSBezierPath(roundedRect: bodyRect, xRadius: 3.5, yRadius: 3.5)
            fillColor.withAlphaComponent(0.92).setFill()
            shell.fill()
            fillColor.setStroke()
            shell.lineWidth = 1
            shell.stroke()

            let nubRect = NSRect(x: bodyWidth, y: 5.5, width: 1.5, height: 5)
            fillColor.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: nubRect, xRadius: 0.75, yRadius: 0.75).fill()

            let textOrigin = NSPoint(
                x: ((bodyWidth - contentWidth) / 2).rounded(.toNearestOrAwayFromZero),
                y: (bodyRect.midY + font.descender - font.capHeight / 2).rounded(.toNearestOrAwayFromZero)
            )
            (label as NSString).draw(at: textOrigin, withAttributes: attrs)

            if let boltImage {
                let boltSize = boltImage.size
                let boltRect = NSRect(
                    x: textOrigin.x + textSize.width + boltGap,
                    y: bodyRect.midY - boltSize.height / 2,
                    width: boltSize.width,
                    height: boltSize.height
                )
                boltImage.draw(in: boltRect)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func barImage(_ fraction: Double?) -> NSImage {
        let f = min(1, max(0, fraction ?? 0))
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSGraphicsContext.current?.shouldAntialias = true
            NSColor(white: 1, alpha: 0.3).setFill()
            NSBezierPath(roundedRect: NSRect(x: 1, y: 5, width: 14, height: 6), xRadius: 3, yRadius: 3).fill()
            NSColor(white: 1, alpha: 1).setFill()
            let snappedWidth = (max(2, 14 * f) * 2).rounded() / 2
            NSBezierPath(roundedRect: NSRect(x: 1, y: 5, width: snappedWidth, height: 6), xRadius: 3, yRadius: 3).fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func pieImage(_ fraction: Double?) -> NSImage {
        let f = min(1, max(0, fraction ?? 0))
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { _ in
            NSGraphicsContext.current?.shouldAntialias = true
            NSColor(white: 1, alpha: 0.25).setFill()
            NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 12, height: 12)).fill()
            NSColor(white: 1, alpha: 0.55).setStroke()
            let ring = NSBezierPath(ovalIn: NSRect(x: 2.5, y: 2.5, width: 11, height: 11))
            ring.lineWidth = 1
            ring.stroke()
            if f > 0 {
                let wedge = NSBezierPath()
                wedge.move(to: NSPoint(x: 8, y: 8))
                wedge.appendArc(withCenter: NSPoint(x: 8, y: 8), radius: 6, startAngle: 90, endAngle: 90 - 360 * f, clockwise: true)
                wedge.close()
                NSColor(white: 1, alpha: 1).setFill()
                wedge.fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - MB-2: Status Trio Ring Menu Bar Renderer

@MainActor
enum StatusTrioIconRenderer {
    private static var cache: [StatusTrioRenderKey: NSImage] = [:]

    /// Stacked day number over the month abbreviation, like a desk calendar. Template ink so it
    /// inverts with the menu bar; the month name comes from the user's locale.
    static func dateImage(hasUpdateDot: Bool, now: Date = Date()) -> NSImage {
        let day = Calendar.current.component(.day, from: now)
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        let month = formatter.string(from: now).uppercased().replacingOccurrences(of: ".", with: "")
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            NSGraphicsContext.current?.shouldAntialias = true
            let ink = NSColor.black
            let monthText = month as NSString
            let monthAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 7, weight: .semibold),
                .foregroundColor: ink,
                .kern: 0.2,
            ]
            let monthSize = monthText.size(withAttributes: monthAttrs)
            monthText.draw(at: NSPoint(x: ((20 - monthSize.width) / 2).rounded(), y: 11.5), withAttributes: monthAttrs)

            let dayText = "\(day)" as NSString
            let dayAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: ink,
            ]
            let daySize = dayText.size(withAttributes: dayAttrs)
            dayText.draw(at: NSPoint(x: ((20 - daySize.width) / 2).rounded(), y: 0.5), withAttributes: dayAttrs)

            if hasUpdateDot {
                let dot = NSRect(x: 15.5, y: 15.5, width: 4, height: 4)
                NSGraphicsContext.current?.compositingOperation = .clear
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.2, dy: -1.2)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                ink.setFill()
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "KatiKati"
        return image
    }

    static func image(for key: StatusTrioRenderKey) -> NSImage {
        if let cached = cache[key] { return cached }
        if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
        let scene = StatusTrioIconScene(key: key)
        let rendered = render(key: key, side: CGFloat(key.iconSize), background: nil, includeTrailingReadout: true)
        rendered.isTemplate = !(scene.semanticColor || (scene.primaryMetric == .battery && scene.isCharging))
        if cache.count >= 24 { cache.removeAll(keepingCapacity: true) }
        cache[key] = rendered
        return rendered
    }

    /// Fixed-size Dock preview/chip renderer. The Dock never follows the menu-bar size slider.
    static func dockImage(for key: StatusTrioRenderKey, isDark: Bool) -> NSImage {
        let scene = StatusTrioIconScene(key: key)
        let background: NSColor = {
            let effective = scene.dockBackground == .follow ? (isDark ? StatusTrioDockBackground.dark : StatusTrioDockBackground.light) : scene.dockBackground
            switch effective {
            case .dark: return NSColor.black.withAlphaComponent(0.72)
            case .light: return NSColor.white.withAlphaComponent(0.84)
            case .clear, .follow: return NSColor.clear
            }
        }()
        let rendered = render(key: key, side: 36, background: background, includeTrailingReadout: false)
        rendered.isTemplate = false
        return rendered
    }

    private static func render(
        key: StatusTrioRenderKey, side: CGFloat, background: NSColor?, includeTrailingReadout: Bool
    ) -> NSImage {
        let scene = StatusTrioIconScene(key: key, side: side)
        let side = scene.side
        let primaryInk: NSColor = scene.isDarkMenuBar
            ? NSColor.white.withAlphaComponent(0.92)
            : NSColor.black.withAlphaComponent(0.88)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
        let readoutAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: primaryInk]
        let trailing = includeTrailingReadout ? scene.readoutText : nil
        let readoutSize = trailing.map { ($0 as NSString).size(withAttributes: readoutAttrs) } ?? .zero
        let totalWidth = side + (trailing == nil ? 0 : 3 + ceil(readoutSize.width))

        let rendered = NSImage(size: NSSize(width: totalWidth, height: side), flipped: false) { _ in
            NSGraphicsContext.current?.shouldAntialias = true
            let center = NSPoint(x: side / 2, y: side / 2)
            let radius = side * 0.35
            let lineWidth = max(1.0, side / 24 * CGFloat(scene.stroke.lineWidth))

            if let background {
                drawTileBackground(background, shape: scene.ringShape, side: side, ink: primaryInk)
            }
            drawPrimaryRing(scene: scene, center: center, radius: radius, lineWidth: lineWidth, ink: primaryInk)
            drawTopMarker(scene: scene, center: center, radius: radius, side: side, ink: primaryInk)
            drawCenterGlyph(scene: scene, center: center, side: side, ink: primaryInk)
            drawFooterVolume(scene: scene, center: center, radius: radius, side: side, ink: primaryInk)
            if scene.leftIndicatorMetric != .off {
                drawIndicator(metric: scene.leftIndicatorMetric, level: scene.leftIndicatorLevel,
                              at: NSPoint(x: side * 0.14, y: center.y), scene: scene, ink: primaryInk)
            }
            if scene.rightIndicatorMetric != .off {
                drawIndicator(metric: scene.rightIndicatorMetric, level: scene.rightIndicatorLevel,
                              at: NSPoint(x: side * 0.86, y: center.y), scene: scene, ink: primaryInk)
            }
            if scene.primaryMetric == .battery && scene.isCharging {
                drawChargingBolt(center: center, radius: radius, side: side, ink: primaryInk)
            }
            if let text = trailing {
                let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: primaryInk]
                let size = (text as NSString).size(withAttributes: attrs)
                let origin = NSPoint(
                    x: side + 3,
                    y: (side / 2 + font.descender - font.capHeight / 2).rounded(.toNearestOrAwayFromZero)
                )
                (text as NSString).draw(at: NSPoint(x: origin.x, y: origin.y + (readoutSize.height - size.height) / 2),
                                        withAttributes: attrs)
            }
            if scene.hasUpdateDot {
                drawUpdateDot(iconSide: side, semanticColor: scene.semanticColor, ink: primaryInk)
            }
            return true
        }
        rendered.accessibilityDescription = accessibilityLabel(for: key)
        return rendered
    }

    private static func drawTileBackground(_ color: NSColor, shape: StatusTrioRingShape, side: CGFloat, ink: NSColor) {
        guard color.alphaComponent > 0 else { return }
        let rect = NSRect(x: 0.5, y: 0.5, width: side - 1, height: side - 1)
        let path: NSBezierPath
        switch shape {
        case .circle: path = NSBezierPath(ovalIn: rect)
        case .roundedSquare: path = NSBezierPath(roundedRect: rect, xRadius: side * 0.24, yRadius: side * 0.24)
        case .square: path = NSBezierPath(rect: rect)
        }
        color.setFill()
        path.fill()
        ink.withAlphaComponent(0.22).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    private static func drawPrimaryRing(
        scene: StatusTrioIconScene, center: NSPoint, radius: CGFloat, lineWidth: CGFloat, ink: NSColor
    ) {
        let fraction = scene.primaryBucket.map { Double($0) / 20.0 } ?? 0
        if scene.ringShape != .circle {
            let rect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            let track: NSBezierPath = scene.ringShape == .roundedSquare
                ? NSBezierPath(roundedRect: rect, xRadius: radius * 0.28, yRadius: radius * 0.28)
                : NSBezierPath(rect: rect)
            track.lineWidth = lineWidth
            ink.withAlphaComponent(0.32).setStroke()
            track.stroke()
        }
        let track = NSBezierPath()
        track.lineWidth = lineWidth
        track.lineCapStyle = .round
        track.appendArc(withCenter: center, radius: radius, startAngle: 140, endAngle: 40, clockwise: false)
        if scene.ringShape == .circle {
            ink.withAlphaComponent(0.32).setStroke()
            track.stroke()
        }
        guard fraction > 0 else { return }
        let endAngle = 140 + 260 * fraction
        let fill = NSBezierPath()
        fill.lineWidth = lineWidth
        fill.lineCapStyle = .round
        fill.appendArc(withCenter: center, radius: radius, startAngle: 140, endAngle: endAngle, clockwise: false)
        primaryColor(scene: scene, ink: ink).setStroke()
        fill.stroke()
    }

    private static func drawTopMarker(
        scene: StatusTrioIconScene, center: NSPoint, radius: CGFloat, side: CGFloat, ink: NSColor
    ) {
        let marker: String?
        if scene.primaryMetric == .battery {
            marker = scene.primaryReadout == "–" ? nil : "\(scene.primaryReadout)%"
        } else {
            marker = scene.batteryBucket.map { "\(min(100, $0 * 5))%" }
        }
        guard let marker else { return }
        let fontSize = max(5.0, side * 0.19)
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let size = (marker as NSString).size(withAttributes: attrs)
        let point = NSPoint(x: (center.x - size.width / 2).rounded(), y: center.y + radius - fontSize * 0.25)
        (marker as NSString).draw(at: point, withAttributes: attrs)
        if scene.isLowPowerMode {
            let badge = "L" as NSString
            let badgeAttrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: max(4.5, fontSize * 0.8), weight: .bold), .foregroundColor: ink]
            badge.draw(at: NSPoint(x: center.x + radius * 0.55, y: center.y + radius * 0.55), withAttributes: badgeAttrs)
        }
    }

    private static func drawCenterGlyph(scene: StatusTrioIconScene, center: NSPoint, side: CGFloat, ink: NSColor) {
        let symbol: String?
        if scene.primaryMetric == .battery {
            switch scene.link {
            case .wifi: symbol = "wifi"
            case .ethernet: symbol = "cable.connector"
            case .hotspot: symbol = "personalhotspot"
            case .bluetoothAudio: symbol = "headphones"
            case .offline: symbol = "wifi.slash"
            }
        } else {
            symbol = nil
        }
        if let symbol {
            let pointSize = max(6, side * 0.28)
            let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
                .applying(.init(hierarchicalColor: ink))
            if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) {
                let size = image.size
                image.draw(in: NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2 + side * 0.01,
                                      width: size.width, height: size.height))
                return
            }
        }
        drawPrimaryReadout(scene.primaryReadout, center: center, side: side, ink: ink)
    }

    private static func drawFooterVolume(scene: StatusTrioIconScene, center: NSPoint, radius: CGFloat, side: CGFloat, ink: NSColor) {
        let count = 3
        let active = min(count, max(0, scene.volumeDots))
        let diameter = max(1.6, side * 0.075)
        let gap = diameter * 1.75
        let baseY = center.y - radius + side * 0.02
        let startX = center.x - gap * CGFloat(count - 1) / 2
        let activeColor: NSColor = (scene.semanticColor && scene.link == .bluetoothAudio) ? .systemBlue : ink
        for index in 0..<count {
            let color: NSColor
            if index < active && !scene.isMuted {
                color = activeColor.withAlphaComponent(0.95)
            } else {
                color = ink.withAlphaComponent(0.26)
            }
            color.setFill()
            let x = startX + CGFloat(index) * gap
            NSBezierPath(ovalIn: NSRect(x: x - diameter / 2, y: baseY - diameter / 2, width: diameter, height: diameter)).fill()
        }
    }

    private static func drawPrimaryReadout(_ text: String, center: NSPoint, side: CGFloat, ink: NSColor) {
        var size = max(6.5, side * 0.34)
        var font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        let maxWidth = side * 0.48
        while size > 5.5, (text as NSString).size(withAttributes: [.font: font]).width > maxWidth {
            size -= 0.5
            font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let origin = NSPoint(
            x: (center.x - textSize.width / 2).rounded(.toNearestOrAwayFromZero),
            y: (center.y + font.descender - font.capHeight / 2).rounded(.toNearestOrAwayFromZero)
        )
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }

    private static func drawChargingBolt(center: NSPoint, radius: CGFloat, side: CGFloat, ink: NSColor) {
        let pointSize = max(4.5, side * 0.2)
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .bold)
            .applying(.init(hierarchicalColor: ink))
        let bolt = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        let width = max(5.2, side * 0.24)
        bolt?.draw(in: NSRect(x: center.x + radius * 0.45, y: center.y + radius * 0.72, width: width, height: width))
    }

    private static func drawIndicator(
        metric: StatusTrioIndicatorMetric,
        level: Int?,
        at point: NSPoint,
        scene: StatusTrioIconScene,
        ink: NSColor
    ) {
        guard metric != .off else { return }
        let alpha: CGFloat = [0.28, 0.48, 0.72, 1][min(3, max(0, level ?? 0))]
        let color: NSColor
        if scene.semanticColor, let level {
            switch level {
            case 3: color = .systemRed
            case 2: color = .systemYellow
            default: color = .systemGreen
            }
        } else {
            color = ink.withAlphaComponent(level == nil ? 0.28 : alpha)
        }
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: point.x - 1.2, y: point.y - 1.2, width: 2.4, height: 2.4)).fill()
    }

    private static func drawUpdateDot(iconSide: CGFloat, semanticColor: Bool, ink: NSColor) {
        let diameter: CGFloat = max(3, iconSide * 0.17)
        let dot = NSRect(x: iconSide - diameter, y: iconSide - diameter, width: diameter, height: diameter)
        if !semanticColor {
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.1, dy: -1.1)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            ink.setFill()
        } else {
            NSColor.systemRed.setFill()
        }
        NSBezierPath(ovalIn: dot).fill()
    }

    private static func primaryColor(scene: StatusTrioIconScene, ink: NSColor) -> NSColor {
        if scene.primaryMetric == .battery && scene.isCharging { return .systemGreen }
        guard scene.semanticColor else { return ink }
        if scene.primaryMetric == .battery && scene.isLowBattery { return .systemRed }
        if let bucket = scene.primaryBucket {
            if bucket >= 18 { return .systemRed }
            if bucket >= 14 { return .systemYellow }
            return .systemGreen
        }
        return ink
    }

    private static func accessibilityLabel(for key: StatusTrioRenderKey) -> String {
        let suffix = key.primaryReadoutIsPercent ? "%" : ""
        let reading = key.primaryReadout == "–" ? "" : " \(key.primaryReadout)\(suffix)"
        let update = key.hasUpdateDot ? ", \(String(localized: "KatiKati — update available"))" : ""
        return "\(key.primaryLabelOverride ?? key.primaryMetric.title)\(reading)\(update)"
    }
}

/// Single ref-counted owner of the existing status and monitor services. Every menu-bar instance,
/// the Dock chip and the panels read this one snapshot; adding consumers adds no polling.
@MainActor
final class StatusTrioSnapshotStore: ObservableObject {
    static let shared = StatusTrioSnapshotStore()

    @Published private(set) var snapshot = StatusTrioSnapshot()
    private let statusService = SystemStatusService()
    private let systemMonitor = SystemMonitorController.shared
    private var statusSink: AnyCancellable?
    private var monitorSink: AnyCancellable?
    private var nowPlayingSink: AnyCancellable?
    private var consumerCounter = StatusTrioConsumerCounter()
    private var gpuConsumers = 0
    private var isSamplingGPU = false
    private var isSamplingHardware = false
    private let samplerQueue = DispatchQueue(label: "com.katikati.status-trio.sampler", qos: .utility)

    var isRunning: Bool { consumerCounter.isRunning }

    func acquire() {
        let first = consumerCounter.acquire()
        guard first else { return }
        statusService.acquire()
        systemMonitor.acquire()
        statusSink = statusService.$status.sink { [weak self] _ in self?.refreshFromServices() }
        monitorSink = systemMonitor.$snapshot.sink { [weak self] _ in self?.refreshFromServices() }
        nowPlayingSink = NowPlayingService.shared.$state
            .map(\.isPlaying)
            .removeDuplicates()
            .sink { [weak self] _ in self?.refreshFromServices() }
        snapshot.batteryDetails = nil
        refreshFromServices()
    }

    func release() {
        let last = consumerCounter.release()
        guard last else { return }
        gpuConsumers = 0
        if snapshot.gpuUsage != nil {
            var next = snapshot
            next.gpuUsage = nil
            snapshot = next
        }
        statusSink = nil
        monitorSink = nil
        nowPlayingSink = nil
        statusService.release()
        systemMonitor.release()
    }

    func acquireGPU() {
        guard consumerCounter.isRunning else { return }
        gpuConsumers += 1
        if gpuConsumers == 1 { sampleGPUIfNeeded() }
    }

    func releaseGPU() {
        guard gpuConsumers > 0 else { return }
        gpuConsumers -= 1
        guard gpuConsumers == 0, snapshot.gpuUsage != nil else { return }
        var next = snapshot
        next.gpuUsage = nil
        snapshot = next
    }

    func refreshHardwareSensors() {
        guard consumerCounter.isRunning, !isSamplingHardware else { return }
        isSamplingHardware = true
        samplerQueue.async { [weak self] in
            let cpu = HardwareSensorReader.cpuTemperature()
            let gpu = HardwareSensorReader.gpuTemperature()
            let fan = HardwareSensorReader.fanRPM()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSamplingHardware = false
                var next = self.snapshot
                next.cpuTemperature = cpu
                next.gpuTemperature = gpu
                next.fanRPM = fan
                if next != self.snapshot { self.snapshot = next }
            }
        }
    }

    @discardableResult
    func toggleMute() -> Bool {
        if statusService.isRunning { return statusService.toggleMute() }
        let target = !(SystemStatusService.isDefaultOutputMuted() ?? false)
        return SystemStatusService.setDefaultOutputMuted(target)
    }

    @discardableResult
    func setVolume(_ level: Float) -> Bool {
        if statusService.isRunning { return statusService.setVolume(level) }
        acquire()
        let wrote = statusService.setVolume(level)
        release()
        return wrote
    }

    private func refreshFromServices() {
        var next = snapshot
        next.status = statusService.status
        next.system = systemMonitor.snapshot
        let systemChanged = next.system != snapshot.system
        next.audioOutputName = next.status.audioOutputName
        next.inputDeviceName = next.status.inputDeviceName
        next.bluetoothAudioPlaying = next.status.bluetoothAudioDeviceName != nil
            && NowPlayingService.shared.state.isPlaying
        next.status.bluetoothAudioPlaying = next.bluetoothAudioPlaying
        next.memoryState = next.system.memory.pressureLabel
        if snapshot.batteryDetails == nil || snapshot.status.battery != next.status.battery {
            next.batteryDetails = BatteryDetailsReader.read(facts: next.status.battery.facts)
        }
        if next != snapshot { snapshot = next }
        if systemChanged { sampleGPUIfNeeded() }
    }

    private func sampleGPUIfNeeded() {
        guard gpuConsumers > 0, consumerCounter.isRunning, !isSamplingGPU else { return }
        isSamplingGPU = true
        samplerQueue.async { [weak self] in
            let value = SystemMonitorSampler.gpu()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSamplingGPU = false
                guard self.gpuConsumers > 0 else { return }
                var next = self.snapshot
                next.gpuUsage = value
                if next != self.snapshot { self.snapshot = next }
            }
        }
    }
}

/// Event-driven coordinator driving KatiKati's primary Status Trio menu-bar icon (0% idle CPU).
@MainActor
final class MenuBarStatusCoordinator {
    private let snapshotStore = StatusTrioSnapshotStore.shared
    private var snapshotSink: AnyCancellable?
    private var defaultsObserver: NSObjectProtocol?
    private var holdsSnapshot = false
    var onIconChanged: () -> Void = {}

    var isOutputMuted: Bool { snapshotStore.snapshot.status.volume.isMuted }

    func start() {
        guard defaultsObserver == nil else { return }
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncObservation()
                self?.onIconChanged()
            }
        }
        syncObservation()
        onIconChanged()
    }

    @discardableResult
    func toggleOutputMute() -> Bool {
        snapshotStore.toggleMute()
    }

    func renderStatusBarIcon(for button: NSStatusBarButton?, hasUpdateDot: Bool) -> NSImage? {
        let mode = MenuBarIconMode.current()
        if mode == .date { return StatusTrioIconRenderer.dateImage(hasUpdateDot: hasUpdateDot) }
        guard mode == .statusTrio else { return nil }
        let appearance = button?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let defaults = UserDefaults.standard
        let showBT = (defaults.object(forKey: MenuBarHubPrefs.bluetoothInRingKey) as? Bool) ?? true
        let snap = snapshotStore.snapshot
        let key = StatusTrioRenderKey(
            status: snap.status,
            stroke: .current(defaults),
            semanticColor: defaults.bool(forKey: MenuBarHubPrefs.semanticAlertsKey),
            showCompactReadout: defaults.bool(forKey: MenuBarHubPrefs.compactReadoutKey),
            showBluetoothAudio: showBT,
            primaryMetric: MenuBarHubPrefs.primaryMetric(defaults),
            leftIndicatorMetric: MenuBarHubPrefs.indicatorMetric(.left, defaults: defaults),
            rightIndicatorMetric: MenuBarHubPrefs.indicatorMetric(.right, defaults: defaults),
            bottomIndicatorMetric: MenuBarHubPrefs.indicatorMetric(.bottom, defaults: defaults),
            cpuUsage: snap.system.cpu,
            memoryUsage: snap.system.memory.fraction,
            isDarkMenuBar: isDark,
            hasUpdateDot: hasUpdateDot,
            iconSize: StatusTrioAppearance.iconSize(defaults),
            ringShape: StatusTrioAppearance.ringShape(defaults),
            dockBackground: StatusTrioAppearance.dockBackground(defaults)
        )
        return StatusTrioIconRenderer.image(for: key)
    }

    private func syncObservation() {
        let wantsRing = MenuBarIconMode.current() == .statusTrio
        if wantsRing, !holdsSnapshot {
            snapshotStore.acquire()
            holdsSnapshot = true
            snapshotSink = snapshotStore.$snapshot.sink { [weak self] _ in self?.onIconChanged() }
        } else if !wantsRing, holdsSnapshot {
            snapshotSink = nil
            holdsSnapshot = false
            snapshotStore.release()
        }
    }
}

// MARK: - MB-6: Left-Click Creative Hub Glass Flyout Controller

private final class HubFlyoutPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onEscape: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
/// The adaptive plate the menu-bar Control Centre needs (the edge deck gets one from its flyout).
private struct HubPlate: NSViewRepresentable {
    nonisolated init() {}

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

final class MenuBarHubPanelController {
    private var panel: HubFlyoutPanel?
    private var outsideMonitor: Any?
    private var anchorScreenRect: CGRect = .zero

    var onWillShow: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var themeStyle: () -> DockThemeStyle = { .auto }
    var themeTuning: () -> ThemeTuning = { .identity }
    /// The hosted Control Centre is the same panel as the deck's: same stored toggles and widget
    /// tiles, so moving the home never changes which switches a person sees.
    var toggleOrder: () -> [QuickToggleID] = { QuickToggleID.defaultOrder }
    var widgets: () -> [TileKind] = { TileKind.controlCenterDefault }
    /// The footer row is part of that panel, so its four buttons drive the same actions instead of
    /// being drawn and doing nothing.
    var onLauncher: () -> Void = {}
    var onCapture: () -> Void = {}
    var onDrawer: () -> Void = {}
    var onQuit: () -> Void = {}
    var isShown: Bool { panel?.isVisible ?? false }

    func toggle(relativeTo button: NSStatusBarButton) { isShown ? hide() : show(relativeTo: button) }

    func show(relativeTo button: NSStatusBarButton) {
        onWillShow()
        guard let window = button.window else { return }
        let buttonRect = window.convertToScreen(button.convert(button.bounds, to: nil))
        anchorScreenRect = buttonRect

        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = (screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 8, dy: 8)
        // The status item hosts whichever surface the owner chose: the Creative Hub, or the Control
        // Centre when they moved it to the menu bar (the two stay mutually exclusive).
        let surfaceMode = ControlCenterSurfaceMode.parse(UserDefaults.standard.string(forKey: ControlCenterSurfaceMode.storageKey))
        let hostResolution = ControlCenterHosting.resolve(surfaceMode)
        let size = hostResolution.menuBarShowsControlCentre
            ? CGSize(width: ControlCenterSize.parse(UserDefaults.standard.string(forKey: ControlCenterSize.storageKey)).width, height: 792)
            : CGSize(width: MenuBarCreativeHubView.panelWidth,
                     height: MenuBarCreativeHubView.panelHeight + HubCaretPlan.height)
        let x = min(max(buttonRect.midX - size.width / 2, visible.minX), visible.maxX - size.width)
        // No gap now: the pointer strip takes the old 6 pt gap and its tip touches the icon's edge.
        let y = max(visible.minY, buttonRect.minY + 1 - size.height)
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let caretX = operatorX(buttonRect: buttonRect, frame: frame)

        let p = panel ?? makePanel()
        panel = p
        let root: AnyView = hostResolution.menuBarShowsControlCentre
            ? AnyView(ControlCenterView(
                engine: .shared,
                order: toggleOrder(),
                widgetTiles: widgets().filter(TileKind.controlCenterDefault.contains),
                style: ControlCenterStyle.parse(UserDefaults.standard.string(forKey: ControlCenterStyle.storageKey)),
                onSettings: { [weak self] in self?.hide(); self?.onOpenSettings() },
                onLauncher: onLauncher,
                onCapture: onCapture,
                onDrawer: onDrawer,
                onQuit: onQuit)
                .frame(width: size.width, height: size.height)
                // The edge deck supplies this plate itself; the menu-bar panel has no plate, so
                // without it the packed cards sit on bare desktop and turn illegible.
                .background(HubPlate().ignoresSafeArea())
                .clipShape(RoundedRectangle(cornerRadius: ControlCenterView.cornerRadius, style: .continuous))
                .environment(\.dockThemeStyle, themeStyle())
                .environment(\.themeTuning, themeTuning()))
            : AnyView(MenuBarCreativeHubView(
                onDismiss: { [weak self] in self?.hide() },
                onOpenSettings: { [weak self] in self?.hide(); self?.onOpenSettings() },
                caretX: caretX
            )
            .environment(\.dockThemeStyle, themeStyle())
            .environment(\.themeTuning, themeTuning()))

        let hosting = NSHostingView(rootView: root)
        hosting.frame = CGRect(origin: .zero, size: size)
        p.contentView = hosting
        p.setFrame(frame, display: true)
        p.makeKeyAndOrderFront(nil)
        installOutsideMonitor()
    }

    /// The icon's centre expressed inside the panel, so a clamped panel still points at the icon.
    private func operatorX(buttonRect: CGRect, frame: CGRect) -> CGFloat {
        buttonRect.midX - frame.minX
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
    }

    private func makePanel() -> HubFlyoutPanel {
        let p = HubFlyoutPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.isFloatingPanel = true
        p.isMovable = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.onEscape = { [weak self] in self?.hide() }
        return p
    }

    private func installOutsideMonitor() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel else { return }
                let pt = NSEvent.mouseLocation
                if !panel.frame.contains(pt) && !self.anchorScreenRect.contains(pt) { self.hide() }
            }
        }
    }
}
