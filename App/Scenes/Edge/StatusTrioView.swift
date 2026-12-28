import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The three statuses the combined chip exposes; each opens its own popover (Phase 7A-5).
enum StatusKind: CaseIterable, Hashable {
    case wifi, battery, volume

    var popupSize: CGSize {
        switch self {
        case .wifi, .battery: return CGSize(width: 240, height: 112)
        case .volume: return CGSize(width: 240, height: 124)
        }
    }

    /// System Settings pane for the popover's "Open System Settings…" button.
    var settingsURL: URL? {
        switch self {
        case .wifi: return URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")
        case .battery: return URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension")
        case .volume: return URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension")
        }
    }
}

/// Popover content for one status (hosted by `EdgeFlyoutController`).
struct StatusPopupView: View {
    let kind: StatusKind
    @ObservedObject var snapshotStore: StatusTrioSnapshotStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch kind {
            case .wifi: wifi
            case .battery: battery
            case .volume: volume
            }
            Spacer(minLength: 0)
            Button("Open System Settings…") {
                if let url = kind.settingsURL { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(14)
        .frame(width: kind.popupSize.width, height: kind.popupSize.height, alignment: .topLeading)
        .onAppear { snapshotStore.acquire() }
        .onDisappear { snapshotStore.release() }
    }

    private var wifi: some View {
        let wifi = snapshotStore.snapshot.status.wifi
        let details = WiFiLinkDetails.read()
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Wi-Fi").font(.headline)
            if !wifi.isPoweredOn {
                Text("Wi-Fi Off").foregroundStyle(.secondary)
            } else if let ssid = wifi.ssid, wifi.isConnected {
                Text(verbatim: ssid)
                if let rssi = details.rssi {
                    Text(verbatim: "\(rssi) dBm").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                if let channel = details.channel, let band = details.band {
                    Text(verbatim: "Ch \(channel) · \(band)").font(.caption).foregroundStyle(.secondary)
                }
                if let rate = details.transmitRate {
                    Text(verbatim: String(format: "%.0f Mbps", rate)).font(.caption).foregroundStyle(.secondary)
                }
            } else if wifi.isConnected {
                Text(verbatim: "\(wifi.rssi ?? 0) dBm").foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("Not Connected").foregroundStyle(.secondary)
            }
        }
    }

    private var battery: some View {
        let battery = snapshotStore.snapshot.status.battery
        return VStack(alignment: .leading, spacing: 4) {
            Text("Battery").font(.headline)
            if let level = battery.level {
                Text(verbatim: "\(level)%").font(.title2.weight(.semibold)).monospacedDigit()
                Group {
                    if battery.isCharging { Text("Charging") }
                    else if battery.isPluggedIn { Text("Plugged In") }
                    else { Text("On Battery") }
                }
                .foregroundStyle(.secondary)
            } else {
                Text("No Battery").foregroundStyle(.secondary)
            }
        }
    }

    private var volume: some View {
        let volume = snapshotStore.snapshot.status.volume
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Volume").font(.headline)
                Spacer()
                Group {
                    if volume.isMuted { Text("Muted") } else { Text(verbatim: "\(volume.percent)%") }
                }
                .foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: Binding(
                get: { Double(volume.level) },
                set: { snapshotStore.setVolume(Float($0)) }
            ), in: 0...1)
        }
    }
}

/// Now-playing flyout: reuses the strip chip's popup view with a shared `NowPlayingService`.
struct NowPlayingFlyoutView: View {
    @ObservedObject var service: NowPlayingService

    var body: some View {
        NowPlayingPopup(state: service.state, theme: .auto, access: service.playerAccess,
                        onToggle: { service.togglePlayPause() }, onNext: { service.nextTrack() },
                        onPrevious: { service.previousTrack() }, onSeek: { service.seek(to: $0) })
            .padding(12)
    }
}

/// Bluetooth flyout (7A-8b): connected devices first with battery, a refresh button, and a link to
/// System Settings. The list is read only when the flyout opens (or on refresh) — never polled.
struct BluetoothFlyoutView: View {
    @State private var devices: [BluetoothDevice] = []
    @State private var loading = true
    @AppStorage(PeripheralWidgetPrefs.orderKey) private var orderRaw = "[]"
    @AppStorage(PeripheralWidgetPrefs.hiddenKey) private var hiddenRaw = "[]"
    @AppStorage(PeripheralWidgetPrefs.pinnedKey) private var pinnedID = ""

    static let size = CGSize(width: 300, height: 260)

    private var orderedDevices: [BluetoothDevice] {
        PeripheralWidgetPrefs.arranged(
            devices: devices,
            order: PeripheralWidgetPrefs.decodeIDs(orderRaw),
            hiddenIDs: Set(PeripheralWidgetPrefs.decodeIDs(hiddenRaw)),
            pinnedID: pinnedID,
            includeHidden: true
        )
    }

    var body: some View {
        let hiddenSet = Set(PeripheralWidgetPrefs.decodeIDs(hiddenRaw).map { $0.lowercased() })
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bluetooth").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(Text("Refresh"))
            }
            if orderedDevices.isEmpty && !loading {
                Text("No Bluetooth Devices").foregroundStyle(.secondary).font(.callout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(orderedDevices) { device in
                            row(device, hidden: hiddenSet.contains(device.id.lowercased()))
                        }
                    }
                }
            }
            Button("Open System Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .padding(14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .task { await load() }
    }

    private func row(_ d: BluetoothDevice, hidden: Bool) -> some View {
        let isPinned = !pinnedID.isEmpty && pinnedID.caseInsensitiveCompare(d.id) == .orderedSame
        return HStack(spacing: 8) {
            Image(systemName: d.richSymbolName).frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: d.name).lineLimit(1)
                if let breakdown = d.batteryBreakdown {
                    Text(verbatim: breakdown).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 4)
            if d.isCharging {
                Image(systemName: "bolt.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.green)
            }
            if let level = d.lowestBattery {
                Text(verbatim: "\(level)%").monospacedDigit().foregroundStyle(d.isCharging ? Color.green : (level <= 20 ? Color.red : Color.secondary))
            }
            Button {
                pinnedID = isPinned ? "" : d.id
            } label: {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundStyle(isPinned ? Color.yellow : Color.secondary.opacity(0.6))
            }
            .buttonStyle(.borderless)
            Circle().fill(d.isConnected ? Color.green : Color.secondary.opacity(0.3)).frame(width: 7, height: 7)
        }
        .opacity((d.isConnected && !hidden) ? 1 : 0.5)
    }

    @MainActor private func load() async {
        loading = true
        await DockDevicesFeed.shared.refreshIfStale(maxAge: 2)
        devices = DockDevicesFeed.shared.allDevices
        loading = false
    }
}

/// Phase 16h / redesigned 2026-10-22 (owner screenshot): the Control Center content.
///
/// **The chrome is the dock's.** `\.dockThemeStyle` and `\.themeTuning` are injected by the host, so
/// every preset the Appearance page offers — plus the vibrancy/contrast knobs — restyles this panel
/// the way it restyles the bar: the plate takes that preset's own overlay tint and rim, cards wear
/// the same `SettingsIridescentPalette` the Appearance swatches are drawn from, and text takes the
/// dock's label tints. Nothing here picks its own accent.
///
/// Layout, top to bottom: header (clock + battery), system & peripherals with live percentages,
/// Wi-Fi / Bluetooth bento, now playing, the switch grid (4 or 5 per row, see `ControlCenterGrid`),
/// the network row, three sliders, the utility row and the account footer.
/// The Bluetooth rune, drawn rather than borrowed: macOS ships no Bluetooth SF Symbol, and one
/// vector mark keeps the tile, the grid cell and the Dock widget telling the same story.
struct BluetoothRune: Shape {
    func path(in rect: CGRect) -> Path {
        let x = rect.minX, y = rect.minY
        let side = min(rect.width, rect.height)
        var p = Path()
        for stroke in BluetoothRuneGeometry.points(in: side) {
            guard let first = stroke.first else { continue }
            p.move(to: CGPoint(x: x + first.x, y: y + first.y))
            for point in stroke.dropFirst() { p.addLine(to: CGPoint(x: x + point.x, y: y + point.y)) }
        }
        return p
    }
}

/// One rune at any optical size; the stroke scales with the square so a 12 pt Dock mark and a
/// 32 pt tile mark stay equally legible.
struct BluetoothGlyph: View {
    var side: CGFloat = 16
    var color: Color = .primary

    var body: some View {
        BluetoothRune()
            .stroke(color, style: StrokeStyle(lineWidth: BluetoothRuneGeometry.lineWidth(for: side),
                                             lineCap: .round, lineJoin: .round))
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

/// The edge deck's second job once Control Centre moves to the menu bar: a compact list of the
/// apps running without a window, reading the same store the drawer tab uses.
struct BackgroundActivityDeckView: View {
    @ObservedObject private var store = BackgroundAppsStore.shared
    @Environment(\.dockThemeStyle) private var dockThemeStyle
    @Environment(\.colorScheme) private var colorScheme

    private var theme: DockThemeTokens { .resolved(for: colorScheme, style: dockThemeStyle) }
    private var palette: SettingsIridescentPalette { .resolve(style: dockThemeStyle, colorScheme: colorScheme) }
    private var ink: Color { theme.labelActive.color }
    private var inkSoft: Color { theme.labelSubtitle.color }

    /// What a person would call their own background activity: `BackgroundActivity` drops the OS
    /// machinery and nested helpers, so this list never shows loginwindow or WindowManager.
    private var items: [BackgroundActivity.Item] {
        BackgroundActivity.visible(store.facts
            .filter { !store.ignored.contains($0.bundleID) }
            .map { BackgroundActivity.Item(
                bundleID: $0.bundleID,
                name: AppDisplayNameResolver.displayName(for: $0.bundleID),
                policy: $0.policy,
                isHelper: $0.isHelper) })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(inkSoft)
                Text("Background Apps").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                Spacer(minLength: 6)
                if !items.isEmpty { countBadge }
            }
            if items.isEmpty {
                Text("None").font(.system(size: 11)).foregroundStyle(inkSoft)
            } else {
                ForEach(items, id: \.bundleID) { item in row(item) }
            }
            Spacer(minLength: 0)
            if !store.ignored.isEmpty { hiddenBar }
            homeBar
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The visible way out, right on the deck that took the new job: what happened, and one click
    /// back to the standalone Control Centre. The alert on the switch is the first telling; this is
    /// the one that stays until the owner decides.
    private var homeBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "menubar.rectangle")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(inkSoft)
            Text("Control Center is now in the Menu Bar")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(inkSoft)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button { useEdgeInstead() } label: {
                Text("Use Edge Instead")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.primary.opacity(0.09)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(Text("Use Edge Instead"))
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.045)))
    }

    /// Hiding a row writes the same ignore list the drawer uses; it is a preference, not a
    /// deletion. This keeps the way back on the deck that did the hiding, and Settings › Behavior
    /// carries the same reset.
    private var hiddenBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(inkSoft)
            Text(verbatim: "\(store.ignored.count)")
                .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(inkSoft)
            Spacer(minLength: 4)
            Button { store.unignoreAll() } label: {
                Text("Show Hidden Apps")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(Text("Show Hidden Apps"))
        }
        .padding(.horizontal, 5)
    }

    private func useEdgeInstead() {
        UserDefaults.standard.set(ControlCenterSurfaceMode.edge.rawValue,
                                  forKey: ControlCenterSurfaceMode.storageKey)
        NotificationCenter.default.post(name: .controlCenterSurfaceDidChange, object: nil)
        // The notification closes this deck; reopen in place as the Control Centre grid so the undo
        // is something the owner sees, not just a preference that changed underneath them.
        DispatchQueue.main.async { AppDelegate.shared?.toggleControlCenter() }
    }

    private var countBadge: some View {
        Text(verbatim: "\(items.count)")
            .font(.system(size: 10, weight: .semibold)).monospacedDigit()
            .foregroundStyle(inkSoft)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.07)))
    }

    private func row(_ item: BackgroundActivity.Item) -> some View {
        HStack(spacing: 10) {
            iconTile(item)
            Text(verbatim: item.name)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(ink).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.055)))
        .nativeContextMenu { menu(for: item) }
    }

    /// Row right-click, in the shared menu grammar: the app's icon and name, Open / Show / Quit
    /// tiles, then the same actions as rows plus hiding the app from this deck.
    private func menu(for item: BackgroundActivity.Item) -> NSMenu {
        let nsMenu = NSMenu()
        let appIcon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        nsMenu.addItem(DockMenuChrome.header(
            icon: appIcon,
            title: item.name,
            status: nil,
            tiles: [
                .init(symbol: "arrow.up.forward.app", caption: String(localized: "Open")) { activate(item) },
                .init(symbol: "eye", caption: String(localized: "Show")) { show(item) },
                .init(symbol: "power", caption: String(localized: "Quit App")) { quit(item) },
            ],
            menu: nsMenu
        ))
        nsMenu.addItem(.separator())
        MenuChrome.action(String(localized: "Open"), symbol: "arrow.up.forward.app", in: nsMenu) { activate(item) }
        MenuChrome.action(String(localized: "Show"), symbol: "eye", in: nsMenu) { show(item) }
        MenuChrome.action(String(localized: "Quit App"), symbol: "power", in: nsMenu) { quit(item) }
        nsMenu.addItem(.separator())
        MenuChrome.action(String(localized: "Hide from Background Apps"), symbol: "eye.slash", in: nsMenu) {
            store.ignore(item.bundleID)
        }
        return nsMenu
    }

    private func runningApp(_ item: BackgroundActivity.Item) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: item.bundleID).first
    }

    private func activate(_ item: BackgroundActivity.Item) {
        guard let app = runningApp(item) else { launch(item); return }
        if app.isHidden { _ = app.unhide() }
        if !app.activate(options: [.activateIgnoringOtherApps]) { launch(item) }
    }

    private func show(_ item: BackgroundActivity.Item) {
        guard let app = runningApp(item) else { launch(item); return }
        _ = app.unhide()
        if !app.activate(options: [.activateIgnoringOtherApps]) { launch(item) }
    }

    /// A windowless agent can refuse `activate` because it has nothing to raise. Opening the
    /// bundle through LaunchServices reaches it either way, and for a hidden regular app it is
    /// also what brings the window back.
    private func launch(_ item: BackgroundActivity.Item) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func quit(_ item: BackgroundActivity.Item) {
        runningApp(item)?.terminate()
    }

    /// A real bundle icon when the app resolves one; otherwise a monogram in the panel's accent
    /// gradient, so no row is ever a bare white placeholder.
    @ViewBuilder
    private func iconTile(_ item: BackgroundActivity.Item) -> some View {
        let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
        if let icon, !icon.representations.isEmpty, !icon.isTemplate {
            Image(nsImage: icon).resizable().interpolation(.high)
                .frame(width: 26, height: 26)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [palette.primaryAccent.opacity(0.85),
                                                  palette.secondaryAccent.opacity(0.75)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(verbatim: BackgroundActivity.monogram(for: item.name, bundleID: item.bundleID))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white)
            }
            .frame(width: 26, height: 26)
        }
    }
}

struct ControlCenterView: View {
    @ObservedObject var engine: QuickToggleEngine
    let order: [QuickToggleID]
    /// Phase 16l/16n: user widgets. Battery/batteries drive the peripherals card, network the row.
    let widgetTiles: [TileKind]
    var style: ControlCenterStyle = .classic
    @ObservedObject private var status = StatusTrioSnapshotStore.shared
    @ObservedObject private var nowPlaying = NowPlayingService.shared
    @State private var confirming: QuickToggleID?
    /// Phase 16i: read once on appear; nil when the private API is unavailable (slider hidden).
    @State private var brightness: Double? = DisplayBrightness.levelForCursorScreen()
    /// MD-5: the external panel's own volume; nil when it does not answer VCP `0x62` (row hidden).
    @State private var displayVolume: Double?
    @State private var keyLight: Double? = KeyboardBacklight.isAvailable ? KeyboardBacklight.current() : nil
    /// 57a: wheel travel left over between events on the volume row.
    @State private var volumeScroll = ControlCenterScroll.State()
    /// Connected Bluetooth devices that report a battery. Read once per open and on demand — the read
    /// shells out to `system_profiler`, so it is never polled.
    @State private var peripherals: [BluetoothDevice] = []
    @State private var peripheralsLoading = true
    /// `CC-4` edit mode: while on, a card can be dragged in front of another. It is a local state, not
    /// a stored preference — the panel's Esc / outside-click behaviour is unchanged.
    @State private var editing = false
    @State private var dragging: ControlCenterTileID?
    /// The layout the last drop produced, so the cards move now instead of on the next open.
    @State private var editedLayout: ControlCenterLayoutSpec?
    /// Heights of every packed row except the independent grid row. The grid takes the leftover
    /// height on a tall panel; a Short display scrolls the whole panel instead of clipping.
    @State private var fixedRowsHeight: CGFloat = 0

    var onSettings: () -> Void = {}
    var onLauncher: () -> Void = {}
    var onCapture: () -> Void = {}
    var onDrawer: () -> Void = {}
    var onQuit: () -> Void = {}

    /// Shared with the host so the panel's plate and this wash cannot drift apart.
    static let cornerRadius: CGFloat = 22
    static let ipadCornerRadius: CGFloat = 30
    private var isPad: Bool { style == .ipad }
    private var panelRadius: CGFloat { isPad ? Self.ipadCornerRadius : Self.cornerRadius }
    private var cardRadius: CGFloat { isPad ? 20 : Metrics.cardRadius }

    @Environment(\.dockThemeStyle) private var dockThemeStyle
    @Environment(\.themeTuning) private var themeTuning
    @Environment(\.colorScheme) private var colorScheme

    private enum Metrics {
        static let padding: CGFloat = 12
        static let sectionGap: CGFloat = 9
        static let cardRadius: CGFloat = 16
        static let cardPadding: CGFloat = 10
        static let circle: CGFloat = 38
        static let gridGap: CGFloat = 7
        /// One switch row: circle + gap + label. The grid's capacity is measured in these.
        static let gridPitch: CGFloat = 61
        static let rowGap: CGFloat = 7
        static let barHeight: CGFloat = 3
    }

    private var theme: DockThemeTokens { .resolved(for: colorScheme, style: dockThemeStyle) }
    private var palette: SettingsIridescentPalette { .resolve(style: dockThemeStyle, colorScheme: colorScheme) }
    /// Dock label tints: black on the light column, white on the dark one, so text flips with the plate.
    private var ink: Color { theme.labelActive.color }
    /// The bar's subtitle tint, floored: this panel's copy sits on a translucent card over the
    /// wallpaper, where the bar's value reads as a smudge.
    private var inkSoft: Color {
        theme.labelSubtitle.withMinimumOpacity(ControlCenterReadability.minimumSecondaryAlpha).color
    }

    private var connectivity: [QuickToggleID] { [.wifi, .bluetooth] }
    private var quickActions: [QuickToggleID] { order.filter { !connectivity.contains($0) } }

    var body: some View {
        GeometryReader { proxy in
            let rows = packedSections
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: Metrics.sectionGap) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(alignment: .top, spacing: Metrics.sectionGap) {
                            ForEach(row.tiles, id: \.id) { tile in
                                packedTile(tile, panelHeight: proxy.size.height, rowCount: rows.count)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        .background(rowHeightReader(containsGrid: row.tiles.contains { $0.id == .section(.quickSettings) }))
                    }
                }
                .padding(Metrics.padding)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(plateWash)
        .overlay(plateRim)
        .onPreferenceChange(ControlCenterFixedHeightKey.self) { fixedRowsHeight = $0 }
        .onAppear { engine.refresh(); status.acquire() }
        .onDisappear { status.release() }
        .task {
            await refreshPeripherals()
            // Trigger async DDC probe (no main-thread wait); slider updates on `didUpdateNotification`.
            displayVolume = DisplayBrightness.volumeForCursorScreen()
        }
        .onReceive(NotificationCenter.default.publisher(for: DisplayBrightness.didUpdateNotification)) { _ in
            if let current = DisplayBrightness.levelForCursorScreen() {
                brightness = current
            }
            displayVolume = DisplayBrightness.volumeForCursorScreen()
        }
    }

    // MARK: - Preset layout

    /// A Custom layout only wins when it decodes; otherwise the preset renders, so a truncated
    /// preferences value can never empty the panel.
    private var layoutSpec: ControlCenterLayoutSpec {
        // An edit made in this open wins over what was read at open, so the drop is visible at once.
        if let editedLayout { return editedLayout }
        return ControlCenterLayoutCodec.load()
    }

    /// `CC-4`: a card is a drag source only in edit mode, so a normal click never starts a drag.
    @ViewBuilder
    private func packedTile(_ tile: ControlCenterTileSpec, panelHeight: CGFloat, rowCount: Int) -> some View {
        if editing {
            sectionView(tile.id, panelHeight: panelHeight, rowCount: rowCount)
                .opacity(dragging == tile.id ? 0.4 : 1)
                .onDrag {
                    dragging = tile.id
                    return NSItemProvider(object: tile.id.token as NSString)
                }
                .onDrop(of: [.utf8PlainText], delegate: ControlCenterDropDelegate(
                    target: tile.id, dragging: $dragging, move: performMove))
        } else {
            sectionView(tile.id, panelHeight: panelHeight, rowCount: rowCount)
        }
    }

    /// Only fixed rows report their height; the grid row is the flexible remainder.
    @ViewBuilder
    private func rowHeightReader(containsGrid: Bool) -> some View {
        if !containsGrid {
            GeometryReader { proxy in
                Color.clear.preference(key: ControlCenterFixedHeightKey.self, value: proxy.size.height)
            }
        }
    }

    /// Writes the drop as a Custom layout. `ControlCenterLayoutCodec.store` sets both the layout and
    /// the preset, so a relaunch reopens in Custom at the order the user just made.
    private func performMove(_ moving: ControlCenterTileID, before target: ControlCenterTileID) {
        guard let next = layoutSpec.move(moving, before: target) else { return }
        ControlCenterLayoutCodec.store(next)
        editedLayout = next
    }

    private var panelWidth: CGFloat {
        ControlCenterSize.parse(UserDefaults.standard.string(forKey: ControlCenterSize.storageKey)).width
    }

    /// Section cards speak the packer's columns: a standard section shares its row, wider ones take
    /// the full width. Below 400 pt every row becomes one column.
    private var packedSections: [ControlCenterPackedRow] {
        let columns = ControlCenterPacker.columns(width: panelWidth)
        let tiles = layoutSpec.tiles.map { tile -> ControlCenterTileSpec in
            if tile.id == .section(.quickSettings) {
                return ControlCenterTileSpec(id: tile.id, size: .hero)
            }
            return tile.size == .standard
                ? ControlCenterTileSpec(id: tile.id, size: .wide)
                : ControlCenterTileSpec(id: tile.id, size: .hero)
        }
        return ControlCenterPacker.rows(tiles, columns: columns)
    }

    private var dedupeOptions: ControlCenterDedupeOptions { .stored() }

    /// Music surfaces that already show a now-playing card. The notch wins over the dock widget,
    /// but either one is enough to suppress this panel's card.
    private var musicSurfaces: Set<ControlCenterMusicSurface> {
        let defaults = UserDefaults.standard
        var surfaces: Set<ControlCenterMusicSurface> = []
        if defaults.object(forKey: "com.katikati.liveIsland.notch") as? Bool ?? false { surfaces.insert(.notch) }
        if defaults.object(forKey: "com.katikati.music.widgetEnabled") as? Bool ?? false { surfaces.insert(.dock) }
        return surfaces
    }

    private var hidesNowPlaying: Bool {
        ControlCenterDedupe.hidesNowPlaying(surfacesOn: musicSurfaces, options: dedupeOptions)
    }

    private var hidesSystemRow: Bool {
        ControlCenterDedupe.hidesSystemRow(hasBatteryPill: true, options: dedupeOptions)
    }

    @ViewBuilder
    private func sectionView(_ id: ControlCenterTileID, panelHeight: CGFloat, rowCount: Int) -> some View {
        switch id {
        case .section(let section):
            switch section {
            case .header:
                header
            case .peripherals:
                if widgetTiles.contains(.battery) || widgetTiles.contains(.batteries) { peripheralsCard }
            case .connectivity:
                HStack(spacing: 8) {
                    ForEach(connectivity, id: \.self) { id in connectivityCard(id) }
                }
            case .nowPlaying:
                if !hidesNowPlaying { nowPlayingCard }
            case .quickSettings:
                switchGrid(panelHeight: panelHeight, rowCount: rowCount)
            case .network:
                if widgetTiles.contains(.network) { card(padding: 9, label: Text("Network")) { ControlCenterNetworkRow() } }
            case .sliders:
                sliderRows
            case .utilities:
                utilityRow
            case .account:
                card(padding: 8, label: Text("Manage accounts")) { ControlCenterAccountRow() }
            }
        case .toggle(let toggle):
            cell(toggle)
        }
    }

    // MARK: - Panel chrome (the dock theme's own)

    /// The preset's plate tint, exactly as the bar's backdrop computes it (`DockPanelBackdrop`).
    /// `nil` for Auto/System: those presets tint nothing, so neither does this panel.
    @ViewBuilder
    private var plateWash: some View {
        if !isPad, let top = dockThemeStyle.plateOverlay(baseTint: theme.styleTokens.baseTint,
                                                 vibrancy: themeTuning.vibrancy,
                                                 contrast: themeTuning.contrast,
                                                 translucency: themeTuning.translucency) {
            RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
                .fill(DockGlassBackdrop.overlayPaint(
                    top: top,
                    bottom: dockThemeStyle.plateOverlayBottom(
                        baseTintBottom: theme.styleTokens.baseTintBottom,
                        vibrancy: themeTuning.vibrancy,
                        contrast: themeTuning.contrast,
                        translucency: themeTuning.translucency)))
                .allowsHitTesting(false)
        }
    }

    private var plateRim: some View {
        RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
            .strokeBorder(theme.panelRimStyle, lineWidth: theme.panelRimLineWidth)
            .padding(0.25)
            .allowsHitTesting(false)
    }

    private var cardStroke: Color {
        isPad ? Color.white.opacity(colorScheme == .dark ? 0.10 : 0.65) : Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)
    }

    /// The Finish row tunes the card wash only; the dock theme's colours stay untouched.
    private var cardFill: AnyShapeStyle {
        let alpha = ControlCenterReadability.cardAlpha(for: ControlCenterGlassStyle.parse(
            UserDefaults.standard.string(forKey: ControlCenterGlassStyle.storageKey)))
        if isPad { return AnyShapeStyle(Color.white.opacity(colorScheme == .dark ? alpha + 0.02 : 0.55)) }
        return AnyShapeStyle(LinearGradient(colors: [Color.primary.opacity(colorScheme == .dark ? alpha : alpha * 0.75),
                                              palette.cardTintBottom],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private var activeFill: AnyShapeStyle {
        AnyShapeStyle(LinearGradient(colors: [palette.primaryAccent.opacity(0.30), palette.secondaryAccent.opacity(0.13)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// `label` names the card for VoiceOver, so a card reads as one group ("System & Peripherals,
    /// group") instead of a run of loose buttons. Cards whose own heading already says the name keep
    /// that heading out of the tree, so the name is never read twice.
    private func card<Content: View>(active: Bool = false, padding: CGFloat = Metrics.cardPadding,
                                     label: Text? = nil,
                                     @ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(active ? activeFill : cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .strokeBorder(active ? AnyShapeStyle(palette.primaryAccent.opacity(0.45))
                                         : AnyShapeStyle(cardStroke),
                                  lineWidth: 1)
            )
            .accessibilityElement(children: .contain)
            .modifier(ControlCenterCardLabel(label: label))
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 7) {
            Text("Quick Settings")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(ink)
            clockPill
            Spacer(minLength: 4)
            editPill
            batteryPill
        }
        .padding(.horizontal, 1)
    }

    /// `CC-4` toolbar pill: the only way in and out of edit mode, so a drag is never accidental.
    private var editPill: some View {
        Button {
            editing.toggle()
            if !editing { editedLayout = nil }
            dragging = nil
        } label: {
            Text(editing ? "Done" : "Edit")
                .font(.system(size: ControlCenterReadability.captionSize, weight: .semibold))
                .foregroundStyle(editing ? Color.white : ink)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(editing ? AnyShapeStyle(palette.pillGradient)
                                                  : AnyShapeStyle(Color.primary.opacity(0.08))))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(Text(editing ? "Done" : "Edit"))
        .accessibilityLabel(Text(editing ? "Done" : "Edit"))
    }

    private var clockPill: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Text(verbatim: Self.clockFormatter.string(from: context.date))
                .font(.system(size: ControlCenterReadability.captionSize, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(inkSoft)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
        }
    }

    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }()

    private var batteryPill: some View {
        let battery = status.snapshot.status.battery
        return HStack(spacing: 4) {
            Image(systemName: battery.isCharging ? "bolt.fill" : "battery.75")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(battery.isCharging ? Color.green : palette.primaryAccent)
            // Fixed slot: a missing reading must not resize the header.
            Text(verbatim: battery.level.map { "\($0)%" } ?? "–")
                .font(.system(size: 11.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ink)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
        .overlay(Capsule().strokeBorder(cardStroke, lineWidth: 0.5))
        .help(Text(verbatim: battery.facts.summary ?? ""))
        // One reading, not an image description followed by a loose number.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Battery"))
        .accessibilityValue(Text(verbatim: battery.level.map { "\($0)%" } ?? "–"))
    }

    // MARK: - System & peripherals

    @ViewBuilder
    private var peripheralsCard: some View {
        // Single battery readout: the header pill keeps the number, so the redundant row goes.
        let showsThisMac = widgetTiles.contains(.battery) && !hidesSystemRow
        let showsDevices = widgetTiles.contains(.batteries)
        if showsThisMac || showsDevices {
            card(label: Text("System & Peripherals")) {
                VStack(alignment: .leading, spacing: Metrics.rowGap) {
                    HStack(spacing: 6) {
                        Text("System & Peripherals")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ink)
                            // The card's own group label already says this.
                            .accessibilityHidden(true)
                        if status.snapshot.status.battery.isCharging {
                            Text("Charging")
                                .font(.system(size: ControlCenterReadability.detailSize, weight: .semibold))
                                .foregroundStyle(Color.green)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.green.opacity(0.14)))
                        }
                        // 59e: the OS's own power saving, shown where the reading is.
                        if status.snapshot.status.battery.facts.isLowPowerMode {
                            Text("Low Power")
                                .font(.system(size: ControlCenterReadability.detailSize, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        }
                        Spacer(minLength: 0)
                        Button { Task { await refreshPeripherals() } } label: {
                            HStack(spacing: 4) {
                                Text(verbatim: deviceCount(peripheralCount))
                                    .font(.system(size: 10.5, weight: .medium))
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(inkSoft)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(Text("Refresh"))
                    }
                    if showsThisMac {
                        deviceRow(symbol: "laptopcomputer",
                                  name: String(localized: "This Mac"),
                                  // 59d: time to empty/full, charging watts, heat.
                                  detail: status.snapshot.status.battery.facts.summary,
                                  level: status.snapshot.status.battery.level,
                                  charging: status.snapshot.status.battery.isCharging,
                                  low: (status.snapshot.status.battery.level ?? 100) <= 20 && !status.snapshot.status.battery.isCharging)
                    }
                    if showsDevices {
                        if peripheralsLoading && peripherals.isEmpty {
                            ProgressView().controlSize(.small)
                        } else {
                            ForEach(peripherals) { device in
                                deviceRow(symbol: device.symbolName,
                                          name: device.name,
                                          detail: device.batteryBreakdown,
                                          level: device.lowestBattery,
                                          charging: false,
                                          low: device.isLowBattery)
                            }
                            if peripherals.isEmpty {
                                Text("No connected devices report a battery")
                                    .font(.system(size: ControlCenterReadability.captionSize))
                                    .foregroundStyle(inkSoft)
                            }
                        }
                    }
                }
            }
        }
    }

    private var peripheralCount: Int {
        (widgetTiles.contains(.battery) && status.snapshot.status.battery.level != nil ? 1 : 0) + peripherals.count
    }

    private func deviceRow(symbol: String, name: String, detail: String?, level: Int?,
                           charging: Bool, low: Bool) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(inkSoft)
                    .frame(width: 18)
                Text(verbatim: name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .foregroundStyle(ink)
                if let detail {
                    Text(verbatim: "· " + detail)
                        .font(.system(size: ControlCenterReadability.detailSize))
                        .lineLimit(1)
                        .foregroundStyle(inkSoft)
                }
                Spacer(minLength: 4)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.green)
                }
                Text(verbatim: level.map { "\($0)%" } ?? "–")
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(low ? Color.red : ink)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(levelGradient(charging: charging, low: low))
                        .frame(width: proxy.size.width * CGFloat(level ?? 0) / 100)
                }
            }
            .frame(height: Metrics.barHeight)
            .padding(.leading, 24)
        }
        .accessibilityElement(children: .combine)
    }

    private func levelGradient(charging: Bool, low: Bool) -> LinearGradient {
        let colors: [Color] = charging ? [Color(red: 0.20, green: 0.78, blue: 0.45), Color(red: 0.13, green: 0.66, blue: 0.40)]
            : low ? [Color(red: 0.95, green: 0.30, blue: 0.30), Color(red: 0.98, green: 0.55, blue: 0.25)]
            : [palette.primaryAccent, palette.secondaryAccent]
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }

    @ViewBuilder
    private func accentIcon(symbol: String, on: Bool, size: CGFloat = 32, rune: Bool = false) -> some View {
        Group {
            if rune {
                BluetoothGlyph(side: size * 0.52, color: on ? .white : inkSoft)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(on ? Color.white : inkSoft)
            }
        }
            .frame(width: size, height: size)
            .background(Circle().fill(on ? AnyShapeStyle(palette.pillGradient)
                                          : AnyShapeStyle(Color.primary.opacity(0.09))))
            .overlay(Circle().strokeBorder(on ? Color.white.opacity(0.35) : Color.white.opacity(0.06), lineWidth: 1))
            .shadow(color: on ? palette.glowColor : .clear, radius: 6, y: 2)
    }

    // MARK: - Wi-Fi / Bluetooth

    private func connectivityCard(_ id: QuickToggleID) -> some View {
        let on = engine.states[id] ?? false
        return card(active: on, padding: 0, label: id.title) {
            ZStack(alignment: .topTrailing) {
                Button { engine.perform(id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        accentIcon(symbol: id.symbolName, on: on, rune: id == .bluetooth)
                        VStack(alignment: .leading, spacing: 1) {
                            id.title
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(ink)
                                .lineLimit(1)
                            Text(verbatim: connectivityDetail(id, on: on))
                                .font(.system(size: ControlCenterReadability.captionSize))
                                .foregroundStyle(inkSoft)
                                .lineLimit(1)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { openSettings(for: id) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(inkSoft)
                        .padding(9)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Text("Open System Settings…"))
            }
        }
    }

    private func connectivityDetail(_ id: QuickToggleID, on: Bool) -> String {
        guard on else { return String(localized: "Off") }
        switch id {
        case .wifi:
            let wifi = status.snapshot.status.wifi
            guard wifi.isPoweredOn else { return String(localized: "Off") }
            return wifi.ssid.flatMap { $0.isEmpty ? nil : $0 } ?? String(localized: "Not Connected")
        case .bluetooth:
            return deviceCount(peripherals.count)
        default:
            return ""
        }
    }

    /// "1 Device" / "4 Devices" — the count plus a localized noun.
    private func deviceCount(_ count: Int) -> String {
        let noun = count == 1 ? String(localized: "Device") : String(localized: "Devices")
        return "\(count) " + noun
    }

    private func openSettings(for id: QuickToggleID) {
        let raw = id == .wifi ? "x-apple.systempreferences:com.apple.wifi-settings-extension"
                              : "x-apple.systempreferences:com.apple.BluetoothSettings"
        guard let url = URL(string: raw) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Now playing

    private var nowPlayingCard: some View {
        let state = nowPlaying.state
        let hasTrack = state.title != nil
        return card(padding: 9, label: Text("Now Playing")) {
            VStack(spacing: 6) {
                HStack(spacing: 9) {
                    artwork(state)
                    VStack(alignment: .leading, spacing: 1) {
                        Group {
                            if let title = state.title {
                                Text(verbatim: title)
                            } else {
                                Text("Nothing Playing")
                            }
                        }
                        .font(.system(size: 12.5, weight: hasTrack ? .semibold : .regular))
                        .foregroundStyle(hasTrack ? ink : inkSoft)
                        .lineLimit(1)
                        // Non-breaking space: keeps the second line (and the card height) when no artist.
                        Text(verbatim: state.artist ?? " ")
                            .font(.system(size: 10.5))
                            .foregroundStyle(inkSoft)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    transport("backward.end.fill", String(localized: "Previous")) { nowPlaying.previousTrack() }
                    transport(state.isPlaying ? "pause.fill" : "play.fill",
                              String(localized: state.isPlaying ? "Pause" : "Play")) { nowPlaying.togglePlayPause() }
                    transport("forward.end.fill", String(localized: "Next")) { nowPlaying.nextTrack() }
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.10))
                            Capsule()
                                .fill(LinearGradient(colors: [palette.primaryAccent, palette.secondaryAccent],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: proxy.size.width * CGFloat((state.progress(at: context.date) ?? 0)))
                        }
                    }
                    .frame(height: 3)
                }
                .opacity(hasTrack ? 1 : 0)
            }
        }
        .disabled(!hasTrack)
        .opacity(hasTrack ? 1 : 0.85)
    }

    private func artwork(_ state: NowPlayingState) -> some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(LinearGradient(colors: [palette.primaryAccent.opacity(0.9), palette.secondaryAccent.opacity(0.8)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 38, height: 38)
            .overlay(
                Group {
                    if let data = state.artworkData, let image = NSImage(data: data) {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Image(systemName: "music.note")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            )
    }

    private func transport(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(ink)
                .frame(width: 26, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: label))
        .accessibilityLabel(Text(verbatim: label))
    }

    // MARK: - Switch grid

    /// The grid is the panel's spring: it takes whatever height the fixed sections leave on a tall
    /// panel and its rows sit centred in it. When that height cannot hold four rows at four per
    /// row, it goes five per row instead; if the panel is still too short, the ScrollView scrolls.
    @ViewBuilder
    private func switchGrid(panelHeight: CGFloat, rowCount: Int) -> some View {
        if !quickActions.isEmpty {
            let gaps = CGFloat(max(0, rowCount - 1)) * Metrics.sectionGap
            let leftover = panelHeight - Metrics.padding * 2 - gaps - fixedRowsHeight
            let rowsFit = max(1, Int(max(0, leftover) / Metrics.gridPitch))
            let columns = ControlCenterGrid.columns(count: quickActions.count, rowsFit: rowsFit)
            let gridRows = ControlCenterGrid.rows(count: quickActions.count, columns: columns)
            let needed = CGFloat(gridRows) * Metrics.gridPitch
            let height = max(needed, leftover)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns),
                      alignment: .center,
                      spacing: Metrics.gridGap) {
                ForEach(quickActions, id: \.self) { id in cell(id) }
            }
            .frame(maxWidth: .infinity)
            .frame(height: max(0, height), alignment: .center)
            .animation(.easeOut(duration: 0.18), value: quickActions.count)
        }
    }

    /// The grid's 18 pt mark, with the rune where a symbol does not exist.
    @ViewBuilder
    private func gridGlyph(_ id: QuickToggleID, active: Bool) -> some View {
        if engine.flash == id {
            Image(systemName: "checkmark")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? Color.white : ink)
        } else if id == .bluetooth {
            BluetoothGlyph(side: 18, color: active ? .white : ink)
        } else {
            Image(systemName: id.symbolName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(active ? Color.white : ink)
        }
    }

    private func cell(_ id: QuickToggleID) -> some View {
        let on = engine.states[id] ?? false
        let gone = engine.unavailable.contains(id)
        let armed = confirming == id
        return Button {
            if id.needsConfirm && !armed {
                confirming = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if confirming == id { confirming = nil } }
                return
            }
            confirming = nil
            engine.perform(id)
        } label: {
            VStack(spacing: 4) {
                gridGlyph(id, active: on || armed)
                    .frame(width: Metrics.circle, height: Metrics.circle)
                    .background(Circle().fill(armed ? AnyShapeStyle(Color.red.opacity(0.9))
                                                    : on ? AnyShapeStyle(palette.pillGradient)
                                                         : AnyShapeStyle(Color.primary.opacity(0.09))))
                    .overlay(Circle().strokeBorder(on || armed ? Color.white.opacity(0.30)
                                                               : Color.white.opacity(0.06),
                                                   lineWidth: 1))
                    .overlay(armed ? Image(systemName: "exclamationmark")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .offset(x: 13, y: -13) : nil)
                    .shadow(color: on || armed ? palette.glowColor : .clear, radius: 6, y: 2)
                    .scaleEffect(armed ? 1.06 : 1)
                id.title
                    .font(.system(size: ControlCenterReadability.captionSize, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(ControlCenterReadability.minimumLabelScale)
                    // A toggle's name is the panel's primary copy, not a subtitle.
                    .foregroundStyle(ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, isPad ? 6 : 0)
            .background(isPad ? RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(on ? activeFill : cardFill) : nil)
            .overlay(isPad ? RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(on ? palette.primaryAccent.opacity(0.45) : cardStroke, lineWidth: 1) : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(gone ? 0.35 : 1)
        .disabled(gone)
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: on)
        // A switch has to say whether it is on, not just look different.
        .accessibilityValue(Text(on ? "On" : "Off"))
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            if id == .vpn {
                ForEach(engine.vpnServices, id: \.id) { service in
                    Button {
                        engine.toggleVPNService(service)
                    } label: {
                        if service.connected {
                            Label(service.name, systemImage: "checkmark")
                        } else {
                            Text(verbatim: service.name)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Sliders

    @ViewBuilder
    private var sliderRows: some View {
        VStack(spacing: 6) {
            volumeRow
            if let brightness {
                sliderRow(icon: "sun.max.fill", label: Text("Brightness"),
                          value: Binding(get: { brightness }, set: { self.brightness = $0; DisplayBrightness.setOnCursorScreen($0) }))
            }
            if let displayVolume {
                sliderRow(icon: "speaker.wave.2.fill", label: Text("Display Volume"),
                          value: Binding(get: { displayVolume }, set: { self.displayVolume = $0; DisplayBrightness.setVolumeOnCursorScreen($0) }))
            }
            if let keyLight {
                sliderRow(icon: "keyboard", label: Text("Keyboard"),
                          value: Binding(get: { keyLight }, set: { self.keyLight = $0; KeyboardBacklight.set($0) }))
            }
        }
    }

    private var volumeRow: some View {
        let volume = status.snapshot.status.volume
        return sliderRow(icon: volume.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                         label: Text("Volume"),
                         value: Binding(get: { Double(volume.level) }, set: { _ = status.setVolume(Float($0)) }))
            // Scrolling anywhere on the row nudges the volume. The catcher claims wheel events only, so the
            // slider underneath keeps its drag and clicks.
            .overlay {
                VolumeScrollCatcher { deltaY, precise in
                    guard let next = ControlCenterScroll.consume(
                        deltaY: deltaY, precise: precise, level: Double(status.snapshot.status.volume.level),
                        state: &volumeScroll) else { return }
                    _ = status.setVolume(Float(next))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
    }

    /// iPadOS skin: a thick capsule whose fill is the value, icon on the left and number on the right.
    /// The label rides inside the capsule (the classic skin puts it above the card). This panel has
    /// two speaker rows — system volume and the external display's own volume — so without the text
    /// they are indistinguishable both to the eye and to VoiceOver.
    private func padSliderRow(icon: String, label: Text? = nil, value: Binding<Double>) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [palette.primaryAccent, palette.secondaryAccent],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(44, proxy.size.width * CGFloat(value.wrappedValue)))
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    if let label {
                        label.font(.system(size: 11.5, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: "\(Int((value.wrappedValue * 100).rounded()))")
                        .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                }
                .foregroundStyle(ink)
                .padding(.horizontal, 14)
                .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                value.wrappedValue = Double(min(1, max(0, drag.location.x / proxy.size.width)))
            })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(label ?? Text(verbatim: ""))
        .accessibilityValue(Text(verbatim: "\(Int((value.wrappedValue * 100).rounded()))"))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 0.05 : -0.05
            value.wrappedValue = min(1, max(0, value.wrappedValue + step))
        }
    }

    private func sliderRow(icon: String, label: Text? = nil, value: Binding<Double>) -> some View {
        if isPad { return AnyView(padSliderRow(icon: icon, label: label, value: value)) }
        return AnyView(sliderRowClassic(icon: icon, label: label, value: value))
    }

    /// Classic skin: the row's name is drawn in the leading column, next to its glyph. This panel has
    /// two speaker rows (system volume and the external display's own volume) and the value numbers
    /// alone never say which is which, so the name is part of the drawing, not only of the AX tree —
    /// `card(label:)` names the group for VoiceOver, which is invisible on screen.
    private func sliderRowClassic(icon: String, label: Text? = nil, value: Binding<Double>) -> some View {
        card(padding: 8, label: label) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .foregroundStyle(inkSoft)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                if let label {
                    label.font(.system(size: 11, weight: .medium))
                        .foregroundStyle(inkSoft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(width: 84, alignment: .leading)
                        .accessibilityHidden(true)
                }
                Slider(value: value, in: 0...1)
                    .controlSize(.small)
                    .tint(palette.primaryAccent)
                Text(verbatim: "\(Int((value.wrappedValue * 100).rounded()))")
                    .font(.system(size: 11.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(inkSoft)
                    .frame(width: 26, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Bottom rows

    private var utilityRow: some View {
        HStack(spacing: 6) {
            utility("gearshape", "KatiKati Settings", onSettings)
            utility("square.grid.2x2", "Launcher", onLauncher)
            utility("camera.viewfinder", "Capture", onCapture)
            utility("rectangle.stack", "Drawer", onDrawer)
            utility("power", "Quit", onQuit)
        }
    }

    private func utility(_ symbol: String, _ label: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: symbol).font(.system(size: 14, weight: .medium))
                    .modifier(DockSettingsSpin(bundleID: symbol == "gearshape" ? "com.katikati.app" : nil))
                Text(label)
                    .font(.system(size: ControlCenterReadability.detailSize, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(ControlCenterReadability.minimumLabelScale)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(cardStroke, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Peripherals

    /// Connected peripherals with a battery reading, at most four (the card is a list, not a scroll view).
    @MainActor private func refreshPeripherals() async {
        peripheralsLoading = true
        await DockDevicesFeed.shared.refreshIfStale(maxAge: 5)
        peripherals = Array(DockDevicesFeed.shared.devices.filter { $0.lowestBattery != nil }.prefix(4))
        peripheralsLoading = false
    }
}


/// 57a: takes wheel events over one Control Center row and hands their travel to a closure. Every other event
/// falls through, so buttons and the volume slider keep working — same `hitTest` shape as
/// `WheelScrollInterceptorView`, without the scroll-view coupling.
private struct VolumeScrollCatcher: NSViewRepresentable {
    let onScroll: (CGFloat, Bool) -> Void

    func makeNSView(context: Context) -> VolumeScrollCatcherView { VolumeScrollCatcherView() }

    func updateNSView(_ nsView: VolumeScrollCatcherView, context: Context) { nsView.onScroll = onScroll }
}

private final class VolumeScrollCatcherView: NSView {
    var onScroll: ((CGFloat, Bool) -> Void)?

    /// Flexible, or SwiftUI gives a content-less view a zero frame and it never receives a wheel event.
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric) }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil, NSApp.currentEvent?.type == .scrollWheel else { return nil }
        return self
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.deltaY != 0 else { return super.scrollWheel(with: event) }
        onScroll?(event.deltaY, event.hasPreciseScrollingDeltas)
    }
}

// MARK: - Control Center compact widget rows (Phase 16r)

/// Live down/up rates; samples only while the row is on screen. The parent card supplies the chrome.
private struct ControlCenterNetworkRow: View {
    @ObservedObject private var monitor = ProductivityServices.shared.systemMonitor

    var body: some View {
        let snapshot = monitor.snapshot
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.up").font(.system(size: 12, weight: .medium)).frame(width: 18)
            Text("Network").font(.system(size: 12, weight: .semibold))
                // The card's own group label already says this.
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            Text(verbatim: SystemMonitorFormat.bytes(snapshot.down) + "/s").font(.system(size: 11.5)).monospacedDigit()
            Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            Text(verbatim: SystemMonitorFormat.bytes(snapshot.up) + "/s").font(.system(size: 11.5)).monospacedDigit()
        }
        .onAppear { monitor.acquire() }
        .onDisappear { monitor.release() }
    }
}

// MARK: - Control Center account row (Phase 16u)

/// The current macOS user (avatar + name) with a gear button; both open Users & Groups
/// ("Manage accounts"). Read once per open; picture falls back to a person glyph.
private struct ControlCenterAccountRow: View {
    @State private var user: CurrentUser?

    var body: some View {
        Button(action: CurrentUserReader.openUsersGroups) {
            HStack(spacing: 10) {
                avatar
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: user?.fullName ?? NSUserName())
                        .font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text("Manage accounts").font(.system(size: ControlCenterReadability.captionSize))
                        .foregroundStyle(Color.primary.opacity(ControlCenterReadability.minimumSecondaryAlpha))
                }
                Spacer(minLength: 0)
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task { user = CurrentUserReader.read() }
    }

    @ViewBuilder
    private var avatar: some View {
        if let data = user?.avatar, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable().scaledToFill()
                .frame(width: 36, height: 36)
                .clipShape(Circle())
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 33)).foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
        }
    }
}

// MARK: - Control Centre cards: VoiceOver grouping and edit-mode drag

/// Sum of the fixed packed-row heights. The grid row is excluded, so the grid can take the
/// leftover panel height without creating a layout loop.
private struct ControlCenterFixedHeightKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
}

/// `CC-4`/VoiceOver: a card is one named group whose controls stay individually reachable. The label
/// is optional so a card without a name is still a group, just an unnamed one.
private struct ControlCenterCardLabel: ViewModifier {
    let label: Text?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let label {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

/// `CC-4`: a drop lands the dragged card in front of the card it was released on. The item provider is
/// never read — the drag source lives in this panel, so `dragging` already carries the identity.
private struct ControlCenterDropDelegate: DropDelegate {
    let target: ControlCenterTileID
    @Binding var dragging: ControlCenterTileID?
    let move: (ControlCenterTileID, ControlCenterTileID) -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        guard let dragging else { return false }
        move(dragging, target)
        self.dragging = nil
        return true
    }
}
import SwiftUI

/// ST-3b: glass tile with a split-arc gauge for one hardware metric (CPU/GPU/RAM/SSD).
/// Reads only the shared snapshot via `HardwareRingCardModel`; samples nothing itself.
struct HardwareRingCardView: View {
    let model: HardwareRingCardModel
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // Track
                Circle()
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 6)
                // Fill arc
                Circle()
                    .trim(from: 0, to: max(0, min(1, model.fraction ?? 0)))
                    .stroke(arcColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(verbatim: model.topText)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                    Text(verbatim: model.centerText)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            Text(verbatim: model.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08), lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: "\(model.title): \(model.topText)"))
    }

    private var arcColor: Color {
        switch model.kind {
        case .cpu: return .blue
        case .gpu: return .purple
        case .ram: return .green
        case .ssd: return .orange
        }
    }
}

/// A four-card strip driven by a shared snapshot's hardware values.
struct HardwareRingCardStrip: View {
    let models: [HardwareRingCardModel]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(models) { HardwareRingCardView(model: $0) }
        }
    }
}
import AppKit
import SwiftUI

// MARK: - ST-4b/ST-4c: Bluetooth devices panel

struct BluetoothDevicesPanel: View {
    @State private var devices: [BluetoothDevice] = []
    @State private var loading = false
    @State private var inFlight: Set<String> = []
    @State private var listeningMode: String? = AudioOutputSwitcher.bluetoothListeningMode()
    @AppStorage(PeripheralWidgetPrefs.orderKey) private var orderRaw = "[]"
    @AppStorage(PeripheralWidgetPrefs.hiddenKey) private var hiddenRaw = "[]"
    @AppStorage(PeripheralWidgetPrefs.pinnedKey) private var pinnedID = ""

    private var orderedDevices: [BluetoothDevice] {
        PeripheralWidgetPrefs.arranged(
            devices: devices,
            order: PeripheralWidgetPrefs.decodeIDs(orderRaw),
            hiddenIDs: Set(PeripheralWidgetPrefs.decodeIDs(hiddenRaw)),
            pinnedID: pinnedID,
            includeHidden: true)
    }
    private var hiddenIDs: Set<String> { Set(PeripheralWidgetPrefs.decodeIDs(hiddenRaw).map { $0.lowercased() }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bluetooth Devices").font(.headline)
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(orderedDevices) { device in
                        btRow(device, hidden: hiddenIDs.contains(device.id.lowercased()))
                    }
                    if devices.isEmpty && !loading {
                        Text("No Bluetooth Devices").foregroundStyle(.secondary).font(.callout)
                    }
                }
            }
            .frame(maxHeight: 220)
            if AudioOutputSwitcher.canSetBluetoothListeningMode() {
                Divider()
                HStack {
                    Text("Listening Mode").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    ForEach(["off", "transparency", "anc"], id: \.self) { mode in
                        Button(mode.capitalized) {
                            if AudioOutputSwitcher.setBluetoothListeningMode(mode) {
                                listeningMode = AudioOutputSwitcher.bluetoothListeningMode()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .tint(listeningMode == mode ? .accentColor : .secondary)
                    }
                }
            }
            Button("Open Bluetooth Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link).font(.caption)
        }
        .padding(12)
        .task { await load() }
    }

    private func btRow(_ device: BluetoothDevice, hidden: Bool) -> some View {
        let busy = inFlight.contains(device.address ?? device.id)
        let isPinned = !pinnedID.isEmpty && pinnedID.caseInsensitiveCompare(device.id) == .orderedSame
        return HStack(spacing: 8) {
            Image(systemName: device.richSymbolName).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: device.name).lineLimit(1)
                if let breakdown = device.batteryBreakdown {
                    Text(verbatim: breakdown).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                }
                if device.name.lowercased().contains("airpods") {
                    airPodsBattery(device)
                }
            }
            Spacer(minLength: 4)
            if device.lowestBattery != nil || device.isCharging {
                Text(verbatim: device.lowestBattery.map { "\($0)%" } ?? "")
                    .monospacedDigit().font(.caption)
                    .foregroundStyle(device.isCharging ? .green : ( (device.lowestBattery ?? 100) <= 20 ? .red : .secondary))
            }
            Button {
                guard !device.address.isEmpty else { return }
                let address = device.address
                inFlight.insert(address)
                Task {
                    let ok = BluetoothConnectionController.setConnected(address: address, connect: !device.isConnected)
                    await load()
                    inFlight.remove(address)
                    _ = ok
                }
            } label: {
                if busy { ProgressView().controlSize(.mini) }
                else { Image(systemName: device.isConnected ? "link" : "link.badge.plus") }
            }
            .buttonStyle(.borderless)
            .disabled(busy)
            .help(Text(device.isConnected ? "Disconnect" : "Connect"))
            Button {
                pinnedID = isPinned ? "" : device.id
            } label: {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .foregroundStyle(isPinned ? Color.yellow : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isPinned ? "Unpin" : "Pin")
        }
        .opacity(device.isConnected && !hidden ? 1 : 0.6)
    }

    private func airPodsBattery(_ device: BluetoothDevice) -> some View {
        HStack(spacing: 6) {
            if let l = device.batteryLeft { batteryChip("L", l, device.isCharging) }
            if let r = device.batteryRight { batteryChip("R", r, device.isCharging) }
            if let c = device.batteryCase { batteryChip("Case", c, device.isCharging) }
        }
    }

    private func batteryChip(_ label: String, _ level: Int, _ charging: Bool) -> some View {
        HStack(spacing: 2) {
            Text(verbatim: label).font(.caption2.weight(.semibold))
            Text(verbatim: "\\(level)%").font(.caption2).monospacedDigit()
            if charging { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(.green) }
        }
        .padding(.horizontal, 4).padding(.vertical, 1)
        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
    }

    @MainActor private func load() async {
        loading = true
        devices = await BluetoothDeviceReader.read()
        listeningMode = AudioOutputSwitcher.bluetoothListeningMode()
        loading = false
    }
}

// MARK: - ST-4d: Audio I/O panel

struct AudioIOPanel: View {
    @State private var outputs: [AudioOutputDevice] = AudioOutputSwitcher.devices(input: false)
    @State private var inputs: [AudioOutputDevice] = AudioOutputSwitcher.devices(input: true)
    @State private var volume: Double = AudioOutputSwitcher.outputVolume() ?? 0.5
    @State private var naturalDirection: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Audio").font(.headline)
            Text("Output").font(.caption).foregroundStyle(.secondary)
            ForEach(outputs) { dev in
                deviceRow(dev, input: false)
            }
            Text("Input").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(inputs) { dev in
                deviceRow(dev, input: true)
            }
            Divider()
            HStack {
                Text("Volume").font(.caption)
                Slider(value: $volume, in: 0...1) { _ in
                    _ = AudioOutputSwitcher.setOutputVolume(volume)
                }
                Text(verbatim: "\\(Int(volume * 100))%").monospacedDigit().font(.caption)
            }
            Toggle("Natural scroll direction for volume wheel", isOn: $naturalDirection)
                .font(.caption)
            Button("Open Sound Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link).font(.caption)
        }
        .padding(12)
        .onAppear {
            outputs = AudioOutputSwitcher.devices(input: false)
            inputs = AudioOutputSwitcher.devices(input: true)
            volume = AudioOutputSwitcher.outputVolume() ?? 0.5
        }
    }

    private func deviceRow(_ dev: AudioOutputDevice, input: Bool) -> some View {
        HStack {
            Image(systemName: input ? "mic.fill" : "speaker.wave.2.fill").frame(width: 18)
            Text(verbatim: dev.name).lineLimit(1)
            Spacer()
            Button("Use") {
                _ = AudioOutputSwitcher.setDefault(dev.id, input: input)
                outputs = AudioOutputSwitcher.devices(input: false)
                inputs = AudioOutputSwitcher.devices(input: true)
            }
            .buttonStyle(.bordered).controlSize(.mini)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - ST-5: Battery details panel + power flow + energy impact

struct BatteryDetailsPanel: View {
    @ObservedObject private var snapshotStore = StatusTrioSnapshotStore.shared
    @State private var details: BatteryDetails = BatteryDetailsReader.read()
    @State private var rows: [EnergyImpactRow] = []
    @State private var sampling = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Battery Details").font(.headline)
            grid
            Divider()
            Text("Power Flow").font(.subheadline.weight(.semibold))
            powerFlowView
            Divider()
            HStack {
                Text("Energy Impact").font(.subheadline.weight(.semibold))
                Spacer()
                Toggle("Enable", isOn: $sampling).controlSize(.small)
            }
            if sampling {
                energyImpactView
            } else {
                Text("Off by default. Samples only while this panel is open.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button("Open Battery Settings…") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") { NSWorkspace.shared.open(url) }
            }
            .buttonStyle(.link).font(.caption)
        }
        .padding(12)
        .onAppear { snapshotStore.acquire() }
        .onDisappear { snapshotStore.release() }
        .onChange(of: sampling) { _, enabled in
            if enabled {
                Task { await refresh() }
            } else {
                rows = []
            }
        }
        .task { await refresh() }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 4) {
            kv("Cycles", details.formattedCycles)
            kv("Health", details.formattedHealth)
            kv("Voltage", details.formattedVoltage)
            kv("Current", details.formattedCurrent)
            kv("Adapter", details.adapterWatts.map { String(format: "%.1f W", $0) } ?? "–")
            kv("System", details.systemWatts.map { String(format: "%.1f W", $0) } ?? "–")
            kv("Battery", details.batteryWatts.map { String(format: "%.1f W", $0) } ?? "–")
            if let limit = details.chargeLimit { kv("Charge Limit", "\\(limit)%") }
            kv("Low Power Mode", details.isLowPowerMode ? "On" : "Off")
        }
    }

    private func kv(_ key: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: key).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: value).font(.caption).monospacedDigit()
        }
    }

    private var flow: PowerFlow { PowerFlow(details: details, isCharging: details.isCharging, adapterWatts: details.adapterWatts) }

    private var powerFlowView: some View {
        HStack(spacing: 12) {
            flowNode("Input", PowerFlow.wattsText(flow.inputWatts))
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            flowNode("Battery", PowerFlow.wattsText(flow.batteryWatts))
            Image(systemName: "arrow.right").foregroundStyle(.secondary)
            flowNode("System", PowerFlow.wattsText(flow.systemWatts))
        }
        .padding(.vertical, 4)
    }

    private func flowNode(_ title: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: title).font(.caption2).foregroundStyle(.secondary)
            Text(verbatim: value).font(.caption.weight(.semibold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
    }

    private var energyImpactView: some View {
        VStack(alignment: .leading, spacing: 4) {
            if rows.isEmpty {
                Text("Sampling…").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(rows.prefix(5)) { row in
                    HStack {
                        Text(verbatim: row.name).lineLimit(1)
                        Spacer()
                        Text(verbatim: row.displayValue).font(.caption).monospacedDigit()
                    }
                }
            }
        }
    }

    @MainActor private func refresh() async {
        details = snapshotStore.snapshot.batteryDetails
            ?? BatteryDetailsReader.read(facts: snapshotStore.snapshot.status.battery.facts)
        if sampling {
            let processes = TopProcessReader.read(limit: 20)
            let now = Date().timeIntervalSince1970
            let samples = processes.map { p in
                EnergyImpactSample(timestamp: now, pid: p.pid ?? 0, name: p.name,
                                  cpuActivity: p.cpu, energyJoules: nil)
            }
            rows = EnergyImpactModel.ranked(samples: samples, now: now, window: 60, limit: 5)
        }
    }
}
