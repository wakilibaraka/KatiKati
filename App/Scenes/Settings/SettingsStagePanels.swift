import AppKit
import SwiftUI

/// What the stage draws on top of the wallpaper for the pages that have their own surface. Each view
/// reads settings only (no feed, no event tap, no panel), so it can't start anything.

/// Control Center: the panel on its side, at its width and anchor, with a block per enabled tile.
struct StageControlCenter: View {
    @ObservedObject var store: AppSettingsStore
    @AppStorage("com.katikati.controlcenter.side") private var sideRaw = EdgeSide.right.rawValue

    var body: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / LayoutThumbnailModel.referenceScreen.width
            let width = store.controlCenterSize.width * scale
            let tiles = store.controlCenterWidgets.count + store.controlCenterToggles.count
            // Height grows with content, capped to the screen like the real panel.
            let height = min(proxy.size.height * 0.86, (60 + CGFloat(tiles) * 34) * scale * 1.6)
            VStack {
                if store.controlCenterAnchor != .top { Spacer(minLength: 0) }
                panel(width: width, height: height, scale: scale)
                if store.controlCenterAnchor != .bottom { Spacer(minLength: 0) }
            }
            .padding(.vertical, 18 * scale + 6)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: sideRaw == EdgeSide.left.rawValue ? .leading : .trailing)
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: store.controlCenterSize)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: store.controlCenterAnchor)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: sideRaw)
    }

    private func panel(width: CGFloat, height: CGFloat, scale: CGFloat) -> some View {
        let count = max(1, store.controlCenterWidgets.count + store.controlCenterToggles.count)
        return RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(.ultraThinMaterial)
            .overlay(
                VStack(spacing: 3) {
                    ForEach(0..<min(count, 12), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(0.35))
                    }
                }
                .padding(5)
            )
            .frame(width: max(24, width), height: max(30, height))
    }
}

/// Radial Dial: a ring of wedges in the chosen theme's colours.
struct StageRadialDial: View {
    @AppStorage("com.katikati.dial.enabled") private var enabled = true
    @AppStorage("com.katikati.dial.theme") private var themeRaw = RadialDialTheme.lilacGlass.rawValue
    @AppStorage(RadialDialConfigStore.storageKey) private var slicesData = Data()

    private var theme: RadialDialTheme { RadialDialTheme(rawValue: themeRaw) ?? .lilacGlass }
    private var sliceCount: Int {
        _ = slicesData
        return max(2, min(10, RadialDialConfigStore.loadNodes().count))
    }

    private var palette: (fill: Color, edge: Color) {
        switch theme {
        case .lilacGlass: return (Color(red: 0.72, green: 0.58, blue: 0.95).opacity(0.55), .white.opacity(0.7))
        case .darkObsidian: return (Color.black.opacity(0.78), .white.opacity(0.18))
        case .systemFrosted: return (Color.white.opacity(0.45), .white.opacity(0.6))
        case .neonCyber: return (Color.black.opacity(0.8), Color(red: 0.1, green: 0.95, blue: 0.95))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height) * 0.62
            let count = sliceCount
            ZStack {
                ForEach(0..<count, id: \.self) { i in
                    Wedge(index: i, count: count)
                        .fill(palette.fill)
                        .overlay(Wedge(index: i, count: count).stroke(palette.edge, lineWidth: 1))
                }
                Circle().fill(palette.fill).overlay(Circle().stroke(palette.edge, lineWidth: 1)).frame(width: d * 0.3)
            }
            .frame(width: d, height: d)
            .opacity(enabled ? 1 : 0.3)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .animation(.easeOut(duration: 0.2), value: themeRaw)
        .animation(.spring(response: 0.32, dampingFraction: 0.78), value: slicesData)
    }

    private struct Wedge: Shape {
        let index: Int
        let count: Int

        func path(in rect: CGRect) -> Path {
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r = rect.width / 2
            let step = 360.0 / Double(count)
            let start = Angle(degrees: -90 + step * Double(index) + 1.5)
            let end = Angle(degrees: -90 + step * Double(index + 1) - 1.5)
            var p = Path()
            p.addArc(center: c, radius: r, startAngle: start, endAngle: end, clockwise: false)
            p.addArc(center: c, radius: r * 0.34, startAngle: end, endAngle: start, clockwise: true)
            p.closeSubpath()
            return p
        }
    }
}

/// Window Management: four sample windows laid out by the chosen preset, with the inner and outer gap.
struct StageTiling: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject private var engine = TilingEngine.shared
    @AppStorage(SnapGaps.outerKey) private var snapOuter = 0.0
    @AppStorage(SnapGaps.innerKey) private var snapInner = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zone: SnapPosition?
    @State private var shake = false

    var body: some View {
        GeometryReader { proxy in
            let outer = (zone == nil ? engine.gaps.outer : snapOuter) * 0.25
            let inner = (zone == nil ? engine.gaps.inner : snapInner) * 0.25
            let area = CGRect(origin: .zero, size: proxy.size).insetBy(dx: outer + 10, dy: outer + 22)
            ZStack(alignment: .topLeading) {
                ForEach(Array(Self.rects(preset: engine.preset, area: area, gap: inner).enumerated()), id: \.offset) { _, r in
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
                        .frame(width: max(2, r.width), height: max(2, r.height))
                        .offset(x: r.minX, y: r.minY)
                }
                if let zone, store.snapPreviewStyle != .off {
                    let rect = zone.frame(in: area).insetBy(dx: inner / 2, dy: inner / 2)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.accentColor.opacity(store.snapPreviewStyle == .filled ? 0.55 : 0))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.accentColor, lineWidth: 2))
                        .frame(width: max(0, rect.width), height: max(0, rect.height))
                        .offset(x: rect.minX, y: rect.minY)
                }
                if shake {
                    HStack(spacing: 4) {
                        snapButton(.leftHalf, title: Text("Left Half"), symbol: "rectangle.lefthalf.filled")
                        snapButton(.rightHalf, title: Text("Right Half"), symbol: "rectangle.righthalf.filled")
                        snapButton(.topLeft, title: Text("Top Left"), symbol: "rectangle.inset.topleft.filled")
                        snapButton(.maximize, title: Text("Maximize"), symbol: "rectangle.fill")
                    }
                    .padding(4)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                HStack {
                    snapButton(.leftHalf, title: Text("Left Half"), symbol: "rectangle.lefthalf.filled")
                    snapButton(.rightHalf, title: Text("Right Half"), symbol: "rectangle.righthalf.filled")
                    Button("Shake to Snap") { shake.toggle() }
                }
                .controlSize(.mini)
                .padding(4)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: engine.preset)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: engine.gaps)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: zone)
    }

    private func snapButton(_ candidate: SnapPosition, title: Text, symbol: String) -> some View {
        Button {
            zone = zone == candidate ? nil : candidate
            shake = false
        } label: {
            Image(systemName: symbol)
        }
        .controlSize(.mini)
        .accessibilityLabel(title)
    }

    /// Four sample windows from the engine's own solver; the maths lives in Core so the gesture
    /// preview, which the unit-test target also compiles, can draw the same picture.
    static func rects(preset: TilingLayoutPreset, area: CGRect, gap: CGFloat) -> [CGRect] {
        TilingPreview.rects(preset: preset, area: area, gap: gap)
    }
}

struct StageGreenButton: View {
    @ObservedObject var store: AppSettingsStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var active = false
    @State private var option = false
    @State private var exception: String?

    private var fullscreen: Bool {
        active && (option || exception != nil || store.greenButtonBehavior != .maximizeInCurrentSpace)
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 3) {
                ZStack {
                    if !fullscreen {
                        VStack {
                            Rectangle().fill(.thinMaterial).frame(height: 6)
                            Spacer()
                            Capsule().fill(.regularMaterial).frame(width: 48, height: 7)
                        }
                    }
                    RoundedRectangle(cornerRadius: 5)
                        .fill(.regularMaterial)
                        .overlay(alignment: .topLeading) {
                            Button { active.toggle() } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 7, weight: .bold))
                                    .padding(4)
                                    .background(.green, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Green Button"))
                            .padding(5)
                        }
                        .frame(width: proxy.size.width * (active ? (fullscreen ? 1 : 0.88) : 0.58),
                               height: proxy.size.height * (active ? (fullscreen ? 0.78 : 0.65) : 0.46))
                }
                HStack(spacing: 6) {
                    Toggle(isOn: $option) { Text(verbatim: "⌥") }.toggleStyle(.button)
                    if !store.greenButtonKeepFullscreenApps.isEmpty {
                        Picker("Keep full screen in these apps", selection: $exception) {
                            Text("None").tag(String?.none)
                            ForEach(store.greenButtonKeepFullscreenApps, id: \.self) { app in
                                Text(AppDisplayNameResolver.displayName(for: app)).tag(Optional(app))
                            }
                        }
                        .labelsHidden()
                    }
                }
                .controlSize(.mini)
                .padding(.bottom, 4)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: active)
        .onChange(of: store.greenButtonKeepFullscreenApps) { _, apps in
            if let exception, !apps.contains(exception) { self.exception = nil }
        }
    }
}

struct StageWindowSwitcher: View {
    @ObservedObject var store: AppSettingsStore
    @AppStorage(CommandTabTakeover.enabledKey) private var usesCommandTab = false
    @State private var selected = 0
    private let symbols = ["doc.text", "globe", "photo"]

    var body: some View {
        let config = store.switcherStyleConfig
        let layout = store.switcherStyle == .list ? AnyLayout(VStackLayout(spacing: 2))
            : AnyLayout(HStackLayout(spacing: config.spacing * 0.4))
        VStack(spacing: 4) {
            if store.switcherStyle == .disabled {
                Text("Off").padding(8).background(.regularMaterial, in: Capsule())
            } else {
                layout {
                    ForEach(Array(symbols.enumerated()), id: \.offset) { index, icon in
                        Button { selected = index } label: {
                            VStack(spacing: 2) {
                                if store.switcherStyle.usesLiveThumbnails {
                                    RoundedRectangle(cornerRadius: 3).fill(.background.opacity(0.45))
                                        .frame(height: 20)
                                }
                                Image(systemName: icon).font(.system(size: min(28, config.iconSize * 0.38)))
                            }
                            .frame(minWidth: 22)
                            .padding(3)
                            .background(selected == index ? Color.accentColor.opacity(0.3) : .clear,
                                        in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Window") + Text(verbatim: " \(index + 1)"))
                        .accessibilityAddTraits(selected == index ? .isSelected : [])
                        .scaleEffect(store.switcherStyle == .carousel && selected != index ? 0.8 : 1)
                    }
                }
                .padding(6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .opacity(config.opacity)
                Button { selected = (selected + 1) % symbols.count } label: {
                    Text(verbatim: usesCommandTab ? "⌘⇥" : ((store.shortcutBindings[.windowSwitcher]
                        ?? ShortcutAction.windowSwitcher.defaultTrigger).displayGlyphs ?? "⌥⇥"))
                }
                .controlSize(.mini)
                .accessibilityLabel(Text("Window Switcher"))
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StageDockHover: View {
    @ObservedObject var store: AppSettingsStore
    @State private var wantsPreview = false
    @State private var showing = false
    @State private var minimized = false
    @State private var zoomed = false
    private var canShow: Bool { store.chipPreviewEnabled && wantsPreview }

    var body: some View {
        let preset = store.chipPreviewPreset
        VStack(spacing: 4) {
            if showing && canShow {
                let shape = RoundedRectangle(cornerRadius: preset.cornerRadius * 0.5)
                VStack(spacing: 4) {
                    if !minimized {
                        Image(systemName: "macwindow").font(.system(size: zoomed ? 29 : 19))
                    }
                    if preset.showsQuickActions {
                        HStack {
                            if preset.showsMinimizeQuickAction { Button("Minimize") { minimized.toggle() } }
                            if preset.showsMaximizeQuickAction { Button("Maximize") { zoomed.toggle() } }
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(6)
                .frame(width: max(100, CGFloat(preset.thumbWidth) * 0.52))
                .background(.regularMaterial, in: shape)
                .overlay(shape.fill(preset.tint == .appAccent ? Color.accentColor.opacity(0.16)
                                    : preset.tint == .darkObsidian ? Color.black.opacity(0.20) : .clear))
                .overlay(shape.strokeBorder(.primary.opacity(preset.shape.hasBorder ? 0.18 : 0)))
            }
            Button { wantsPreview.toggle() } label: { Image(systemName: "macwindow.on.rectangle") }
                .controlSize(.small)
                .accessibilityLabel(Text("Hover Preview"))
                .disabled(!store.chipPreviewEnabled)
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { wantsPreview = $0 }
        .task(id: "\(canShow)-\(store.chipPreviewDelayMs)") {
            showing = false
            guard canShow else { return }
            try? await Task.sleep(for: .milliseconds(store.chipPreviewDelayMs))
            guard !Task.isCancelled else { return }
            showing = true
        }
    }
}

struct StageDisplaySpaces: View {
    @ObservedObject private var engine = TilingEngine.shared
    @State private var selectedDisplay: NSScreen?

    var body: some View {
        let screens = NSScreen.screens
        let display = screens.first { $0 == selectedDisplay } ?? screens.first
        VStack(spacing: 5) {
            HStack {
                ForEach(screens, id: \.self) { screen in
                    Button { selectedDisplay = screen } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "display").font(.title2)
                            Text(screen.localizedName).font(.caption2).lineLimit(1)
                        }
                    }
                    .accessibilityAddTraits(screen == display ? .isSelected : [])
                }
            }
            if let display {
                Text(engine.preset(for: display).describedName).lineLimit(1)
                let names = engine.workspaceLabels(on: engine.screenKey(for: display))
                    .sorted { String(describing: $0.key) < String(describing: $1.key) }
                if !names.isEmpty {
                    Text(names.prefix(3).map(\.value).joined(separator: " · ")).lineLimit(1)
                }
                if let cap = engine.profile(for: display)?.maxWindowsPerSpace {
                    Text("Limit Windows per Space") + Text(verbatim: " · \(cap)")
                }
            }
        }
        .font(.caption)
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StageFocusQuit: View {
    @AppStorage(FocusFollowService.enabledKey) private var focusFollowsMouse = false
    @ObservedObject private var keyGuard = KeyGuardService.shared
    @ObservedObject private var quit = QuitOnLastWindowService.shared
    @State private var selected = 0
    @State private var isOpen = true

    var body: some View {
        VStack(spacing: 6) {
            if isOpen {
                HStack {
                    ForEach(0..<2) { window in
                        Button { selected = window } label: {
                            Image(systemName: selected == window ? "macwindow.badge.plus" : "macwindow")
                                .font(.title2).padding(5)
                        }
                        .accessibilityLabel(Text("Window") + Text(verbatim: " \(window + 1)"))
                        .accessibilityAddTraits(selected == window ? .isSelected : [])
                        .onHover { if $0 && focusFollowsMouse { selected = window } }
                    }
                }
            } else {
                Text(quit.isEnabled ? "Quit on Last Window Close" : "Closed").font(.caption)
            }
            HStack {
                Button(isOpen ? "Close" : "Open") { isOpen.toggle() }
                if keyGuard.isSlowQuitEnabled && isOpen {
                    Text("Hold ⌘Q to Quit")
                        .font(.caption2)
                        .padding(4)
                        .background(.primary.opacity(0.08), in: Capsule())
                        .onLongPressGesture(minimumDuration: keyGuard.slowQuitDuration) { isOpen = false }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { isOpen = false }
                }
            }
            .controlSize(.mini)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StageSettingsSurface: View {
    let tab: SettingsTab
    @ObservedObject var store: AppSettingsStore
    @ObservedObject private var notificationPlacement = NotificationMoveService.shared
    @AppStorage(MenuBarIconMode.defaultsKey) private var menuBarIcon = MenuBarIconMode.statusTrio.rawValue
    @AppStorage(MenuBarHubPrefs.compactReadoutKey) private var compactReadout = false
    @AppStorage(HubActionSlotID.defaultsKey) private var hubSlots = HubActionSlotID.serialize(HubActionSlotID.defaultSlots)
    @AppStorage(MenuBarStatModel.masterEnabledKey) private var statusEnabled = false
    // S4: the deck's shell is read on every pass, not once in `init`, so this strip cannot preview a
    // stale deck after the Side Deck pane changes a control.
    @AppStorage(SideDeckConfig.defaultsKey + ".side") private var sideDeckSide = SideDeckConfig.Side.left.rawValue
    @AppStorage(SideDeckConfig.defaultsKey + ".width") private var sideDeckWidth = 400.0
    @AppStorage(SideDeckConfig.sizePresetKey) private var sideDeckSizePreset = SideDeckConfig.SizePreset.standard.rawValue
    @AppStorage(SideDeckConfig.defaultsKey + ".identityStrip") private var sideDeckIdentityStrip = false
    @AppStorage(SideDeckConfig.defaultsKey + ".mergedWeatherHandle") private var sideDeckWeatherHandle = false
    @AppStorage(SideDeckConfig.defaultsKey + ".stylePreset") private var sideDeckStylePreset = SideDeckStylePreset.graphite.rawValue
    @AppStorage(DesktopCanvasConfig.enabledKey) private var desktopBoxesEnabled = true
    @AppStorage("com.katikati.commandbar.hints") private var commandHints = true
    @AppStorage(MusicSurfaceConfig.lockScreenCardKey) private var musicCard = false
    @AppStorage(MusicSurfaceConfig.wallpaperEnabledKey) private var artworkEnabled = false
    @AppStorage(MusicSurfaceConfig.wallpaperClassicKey) private var classicArtwork = true
    @AppStorage(MusicSurfaceConfig.wallpaperAnimatedKey) private var animatedArtwork = false
    @AppStorage(LockScreenPrefs.calendarEnabledKey) private var lockCalendar = false
    @AppStorage(LockScreenPrefs.glanceEnabledKey) private var lockGlance = true
    @AppStorage(WallpaperWidgetStore.configKey) private var lockClockData = Data()
    @State private var expanded = true
    @State private var sampleQuery = ""

    var body: some View {
        GeometryReader { geometry in
            switch tab {
            case .menuBar, .statusAudioDrives:
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: compactReadout ? 3 : 7) {
                        if statusEnabled {
                            ForEach(MenuBarMetric.allCases, id: \.self) { metric in
                                StageMenuBarMetric(metric: metric)
                            }
                            StageMenuBarDrives()
                        }
                        Button { expanded.toggle() } label: {
                            Image(systemName: menuBarIcon == MenuBarIconMode.date.rawValue ? "calendar"
                                  : menuBarIcon == MenuBarIconMode.classic.rawValue ? "menubar.rectangle" : "circle.dotted.circle")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Menu Bar"))
                    }
                    .padding(4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .background(.regularMaterial)
                    if expanded && tab == .menuBar {
                        let count = max(1, hubSlots.split(separator: ",").count)
                        sampleGrid(symbols: Array(["sparkles", "app", "magnifyingglass", "folder"].prefix(count)))
                            .padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            case .sideDeck:
                let config = SideDeckConfig(
                    side: SideDeckConfig.Side(rawValue: sideDeckSide) ?? .left,
                    width: CGFloat(sideDeckWidth),
                    identityStrip: sideDeckIdentityStrip,
                    mergedWeatherHandle: sideDeckWeatherHandle,
                    sizePreset: SideDeckConfig.SizePreset(rawValue: sideDeckSizePreset) ?? .standard,
                    stylePreset: SideDeckStylePreset(rawValue: sideDeckStylePreset) ?? .graphite
                )
                VStack(alignment: .leading, spacing: 5) {
                    Button { expanded.toggle() } label: { Image(systemName: "sidebar.leading") }
                        .buttonStyle(.plain).accessibilityLabel(Text("Side Deck"))
                    if expanded {
                        if config.identityStrip { Image(systemName: "person.crop.circle") }
                        sampleGrid(symbols: config.mergedWeatherHandle ? ["macwindow", "folder", "cloud.sun"] : ["macwindow", "folder"])
                        HStack(spacing: 3) {
                            Text(verbatim: SideDeckStylePreset(rawValue: sideDeckStylePreset)?.title ?? "")
                            Text(verbatim: "·")
                            config.sizePreset.title
                        }
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
                .padding(6)
                .frame(width: expanded ? max(48, config.width * 0.25) : 24, height: geometry.size.height * 0.84)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: config.side == .left ? .leading : .trailing)
            case .launcher, .commandBar:
                let position = tab == .commandBar ? LauncherSearchPosition.top : store.launcherSearchPosition
                let layout = position == .left || position == .right ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 5))
                layout {
                    if position == .top || position == .left { searchField }
                    if expanded && (tab == .launcher || commandHints) {
                        sampleGrid(symbols: sampleQuery.isEmpty ? ["app", "calendar", "photo", "folder"] : ["app", "folder"])
                    }
                    if position == .bottom || position == .right { searchField }
                }
                .padding(6)
                .frame(width: geometry.size.width * (tab == .launcher && store.launcherPresentation == .fullscreen ? 0.95 : 0.76))
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .notifications, .labs:
                let bounds = CGRect(origin: .zero, size: geometry.size)
                let slot = notificationPlacement.isEnabled ? notificationPlacement.slot : .topRight
                let frame = NotificationPlacement.frame(
                    slot: slot, workArea: bounds, banner: CGRect(x: 0, y: 0, width: 90, height: 26)
                )
                Label("Notifications", systemImage: "bell")
                    .font(.caption2).lineLimit(1)
                    .frame(width: frame.width, height: frame.height)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                    .position(x: frame.midX, y: frame.midY)
            case .lockScreenWidgets:
                let clock = (try? JSONDecoder().decode(WallpaperWidgetConfig.self, from: lockClockData)) ?? .default
                VStack(spacing: 5) {
                    if clock.lockScreenClock {
                        Text(verbatim: clock.uses24Hour ? "21:41" : "9:41")
                            .font(.system(size: 20, weight: clock.style == .bold ? .black : .medium, design: .rounded))
                        if clock.showsDate || clock.showsWeather {
                            HStack {
                                if clock.showsDate { Image(systemName: "calendar") }
                                if clock.showsWeather { Image(systemName: "cloud.sun") }
                            }
                            .font(.caption2)
                        }
                    }
                    sampleGrid(symbols: (musicCard ? ["music.note"] : []) + (lockCalendar ? ["calendar"] : [])
                               + (lockGlance ? ["battery.75percent"] : []))
                }
                .padding(7).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .liveMusicWallpaper:
                Image(systemName: artworkEnabled ? "music.note.house" : "photo")
                    .font(.system(size: animatedArtwork && !classicArtwork ? 46 : 34))
                    .padding(9)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            default:
                sampleGrid(symbols: desktopBoxesEnabled ? ["folder", "checklist", "note.text"] : ["photo"])
                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var searchField: some View {
        TextField("Search", text: $sampleQuery)
            .textFieldStyle(.roundedBorder)
            .controlSize(.mini)
            .accessibilityLabel(Text("Live preview"))
    }

    private func sampleGrid(symbols: [String]) -> some View {
        HStack(spacing: 4) {
            ForEach(symbols, id: \.self) { symbol in
                Image(systemName: symbol)
                    .frame(width: 18, height: 17)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    .accessibilityHidden(true)
            }
        }
        .font(.caption)
    }
}

private struct StageMenuBarMetric: View {
    let metric: MenuBarMetric
    @AppStorage private var enabled: Bool

    init(metric: MenuBarMetric) {
        self.metric = metric
        _enabled = AppStorage(wrappedValue: MenuBarStatModel.defaultEnabled(metric), MenuBarStatModel.enabledKey(metric))
    }

    var body: some View {
        if enabled { Text(MenuBarStatModel.displayName(metric)).font(.system(size: 8)).lineLimit(1) }
    }
}

private struct StageMenuBarDrives: View {
    @AppStorage(DriveMenuBarItem.enabledKey) private var enabled = false
    var body: some View {
        if enabled { Image(systemName: "internaldrive").font(.caption2).accessibilityLabel(Text("Drives")) }
    }
}

/// Shortcuts: keycaps for the feature shortcuts the user has bound. Reads the store only; no key monitor.
/// Which action the stage describes. Hovering a row, or picking a chip, sets it; nothing polls.
final class ShortcutStageFocus: ObservableObject {
    static let shared = ShortcutStageFocus()
    @Published var action: ShortcutAction?
}

/// Shortcuts: a mini keyboard that lights the focused binding, and what that binding will do.
/// Reads the store and the focus model only — no key monitor, no timers, no idle work.
struct StageShortcuts: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject private var focus = ShortcutStageFocus.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let letters: [[String]] = [
        ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
        ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
        ["Z", "X", "C", "V", "B", "N", "M"]
    ]
    private static let modifierCaps = ["⌃", "⌥", "⇧", "⌘", "✦", "fn"]
    private static let arrows = ["←", "↓", "↑", "→"]

    private var action: ShortcutAction {
        focus.action ?? Self.boundFeatureActions(in: store).first ?? .launcher
    }
    private var trigger: ShortcutTrigger { store.shortcutBindings[action] ?? action.defaultTrigger }
    private var keyboard: MiniKeyboardState { MiniKeyboardState.from(trigger) }
    private var conflict: ShortcutConflict {
        ShortcutConflictDetector.conflict(for: action, trigger: trigger, among: store.shortcutBindings)
    }

    /// Bound actions in the Core band: short enough to read as chips, and the ones people bind first.
    private static func boundFeatureActions(in store: AppSettingsStore) -> [ShortcutAction] {
        ShortcutAction.allCases.filter { $0.category == .core && (store.shortcutBindings[$0] ?? .off) != .off }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            keyboardMap
            inspector
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: keyboard)
    }

    private var keyboardMap: some View {
        VStack(spacing: 4) {
            HStack(spacing: 3) {
                keycap("esc", lit: false)
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], id: \.self) { keycap($0, lit: false) }
            }
            ForEach(Self.letters, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { keycap($0, lit: isMain($0)) }
                }
            }
            HStack(spacing: 3) {
                ForEach(Self.modifierCaps, id: \.self) { keycap($0, lit: keyboard.litModifiers.contains($0)) }
                keycap("Space", lit: keyboard.mainKey == "Space", wide: true)
                ForEach(Self.arrows, id: \.self) { keycap($0, lit: isMain($0)) }
            }
        }
    }

    private func isMain(_ label: String) -> Bool {
        keyboard.mainKey.map { $0.caseInsensitiveCompare(label) == .orderedSame } ?? false
    }

    private func keycap(_ label: String, lit: Bool, wide: Bool = false) -> some View {
        Text(verbatim: label)
            .font(.system(size: 9, weight: .medium, design: .rounded))
            .foregroundStyle(lit ? .white : Color.primary.opacity(0.72))
            .frame(width: wide ? 70 : 21, height: 19)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(lit ? Color.accentColor.opacity(0.78) : Color.white.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.white.opacity(lit ? 0.55 : 0.16), lineWidth: 1)
            )
            .overlay(
                // Double-tap and Hold keep a static ring: it reads as "timing" without animating.
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.white.opacity(keyboard.pulses && lit ? 0.5 : 0), lineWidth: 2)
            )
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: SettingsLayoutPane.shortcutActionName(action))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(verbatim: trigger.displayGlyphs ?? String(localized: "Off"))
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.ultraThinMaterial))
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 1))
                .fixedSize()
            statusLine
            chips
        }
        .frame(width: 196, alignment: .leading)
    }

    @ViewBuilder private var statusLine: some View {
        switch conflict {
        case .clear:
            Label { Text("Clear") } icon: { Image(systemName: "checkmark.circle") }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        case .internalDuplicate(let other):
            Label { Text("Another action uses the same shortcut") } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.system(size: 9))
                .foregroundStyle(.orange)
                .help(Text(verbatim: SettingsLayoutPane.shortcutActionName(other)))
        case .systemClash(let reason):
            Label { Text("Used by macOS") } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.system(size: 9))
                .foregroundStyle(.orange)
                .help(Text(verbatim: reason))
        }
    }

    private var chips: some View {
        HStack(spacing: 4) {
            ForEach(Array(Self.boundFeatureActions(in: store).prefix(4)), id: \.self) { candidate in
                Button { ShortcutStageFocus.shared.action = candidate } label: {
                    Text(verbatim: SettingsLayoutPane.shortcutActionName(candidate))
                        .font(.system(size: 8, weight: .medium))
                        .lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(action == candidate ? 0.24 : 0.08)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Downloads: a queue silhouette (no invented file names) over a 24-hour strip with the quiet-hours window.
struct StageDownloads: View {
    @AppStorage(TorrentSettings.quietStartHourKey) private var quietStart = 0
    @AppStorage(TorrentSettings.quietEndHourKey) private var quietEnd = 0

    var body: some View {
        VStack(spacing: 8) {
            ForEach([0.8, 0.45, 0.15], id: \.self) { progress in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .frame(height: 16)
                    .overlay(alignment: .leading) {
                        GeometryReader { p in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(.white.opacity(0.55))
                                .frame(width: p.size.width * progress)
                        }
                    }
            }
            quietStrip
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Lit cells are the hours when sharing is capped; equal hours means no window.
    private var quietStrip: some View {
        HStack(spacing: 1) {
            ForEach(0..<24, id: \.self) { hour in
                Rectangle().fill(isQuiet(hour) ? Color.indigo.opacity(0.85) : .white.opacity(0.3)).frame(height: 6)
            }
        }
        .clipShape(Capsule())
        .animation(.easeOut(duration: 0.2), value: quietStart)
        .animation(.easeOut(duration: 0.2), value: quietEnd)
    }

    private func isQuiet(_ hour: Int) -> Bool {
        if quietStart == quietEnd { return false }
        return quietStart < quietEnd ? (quietStart..<quietEnd).contains(hour) : (hour >= quietStart || hour < quietEnd)
    }
}

/// Edge Bars: miniature Right EdgeBar showing enabled items, style (Paper / Liquid Glass / Fluid / Bezel Dock),
/// size scale, and vertical edge position in real time.
struct StageEdgeBars: View {
    @ObservedObject var store: AppSettingsStore

    private var activeItems: [EdgeBarContent] {
        guard store.edgeBarPreset != .off else { return [] }
        var items = store.edgeContent[.right] ?? []
        if store.edgePrefs.showAppsInBar, !items.contains(.apps) {
            items.insert(.apps, at: 0)
        }
        return items
    }

    var body: some View {
        GeometryReader { proxy in
            let items = activeItems
            if !items.isEmpty {
                let scale = proxy.size.width / LayoutThumbnailModel.referenceScreen.width
                let deckScale = CGFloat(store.deckScale(for: .right))
                let unit = max(5, 11 * scale * deckScale)
                let spacing = max(1.5, 2.5 * scale * deckScale)
                let style = store.edgePrefs.barStyle
                let topInset = 18 * scale + 6
                let bottomInset = 26 * scale + 6
                let yRatio = CGFloat(store.deckYRatio(for: .right))

                GeometryReader { inner in
                    let barBoxHeight = estimatedHeight(items: items, unit: unit, spacing: spacing, style: style)
                    let travel = max(0, inner.size.height - barBoxHeight)
                    // yRatio 1 = top, yRatio 0 = bottom (matching DeckGeometry).
                    let yOffset = travel * (1 - yRatio)
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        previewStack(items: items, unit: unit, spacing: spacing, style: style)
                    }
                    .padding(.top, yOffset)
                }
                .padding(.top, topInset)
                .padding(.bottom, bottomInset)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.edgeBarPreset)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.edgePrefs)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.widgetTiles)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.productivityItems)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.edgeTileStyle)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.deckScale(for: .right))
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: store.deckYRatio(for: .right))
    }

    private func previewStack(items: [EdgeBarContent], unit: CGFloat, spacing: CGFloat, style: EdgeBarStyle) -> some View {
        VStack(alignment: .trailing, spacing: spacing) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, content in
                itemView(content, unit: unit, style: style)
            }
        }
        .padding(.vertical, style == .bezelDock ? max(4, unit * 0.55) : max(2, unit * 0.25))
        .padding(.leading, max(3, unit * 0.32))
        .padding(.trailing, max(3, unit * 0.28))
        .background {
            if style == .bezelDock {
                EdgeBezelDockShape(onRight: true, earRadius: max(4, unit * 0.45), cornerRadius: max(5, unit * 0.5))
                    .fill(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.95))
                    .overlay(
                        EdgeBezelDockShape(onRight: true, earRadius: max(4, unit * 0.45), cornerRadius: max(5, unit * 0.5))
                            .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                    )
            } else if style == .fluid {
                RoundedRectangle(cornerRadius: unit * 0.6, style: .continuous)
                    .fill(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92))
                    .overlay(RoundedRectangle(cornerRadius: unit * 0.6, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
            } else if style == .liquidGlass {
                RoundedRectangle(cornerRadius: unit * 0.6, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: unit * 0.6, style: .continuous).strokeBorder(.white.opacity(0.45), lineWidth: 0.5))
            }
        }
    }

    @ViewBuilder
    private func itemView(_ content: EdgeBarContent, unit: CGFloat, style: EdgeBarStyle) -> some View {
        switch content {
        case .apps:
            VStack(spacing: max(1.5, unit * 0.2)) {
                ForEach(0..<4, id: \.self) { idx in
                    let appColors: [Color] = [.blue, .orange, .green, .purple]
                    RoundedRectangle(cornerRadius: max(2, unit * 0.24), style: .continuous)
                        .fill(appColors[idx].opacity(0.9))
                        .frame(width: unit, height: unit)
                        .overlay(alignment: .trailing) {
                            if store.edgePrefs.showRunningDots && idx < 3 {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: max(2, unit * 0.22), height: max(2, unit * 0.22))
                                    .offset(x: 1.5)
                            }
                        }
                }
            }
        case .notes:
            VStack(spacing: -unit * 0.22) {
                ForEach(0..<3, id: \.self) { idx in
                    let entry = NotePalette.entry(at: idx)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(style == .fluid || style == .bezelDock ? Color(white: 0.14) : entry.paperColor)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(entry.dashColor).frame(width: 1.5)
                        }
                        .frame(width: unit * 1.15, height: unit * 0.95)
                }
            }
        case .status:
            HStack(spacing: 1.5) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(Color.white.opacity(0.75)).frame(width: max(2, unit * 0.28), height: max(2, unit * 0.28))
                }
            }
        case .focus:
            VStack(spacing: 1.5) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .strokeBorder(Color.blue, lineWidth: 1)
                    .frame(width: unit * 0.7, height: unit * 0.7)
                    .overlay(Image(systemName: "bolt.fill").font(.system(size: unit * 0.35)).foregroundColor(.white))
                RoundedRectangle(cornerRadius: 1.5, style: .continuous).fill(Color.white.opacity(0.3)).frame(width: unit * 0.7, height: unit * 0.25)
            }
            .frame(width: unit * 0.95, height: unit * 1.3)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .clock:
            VStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color.white.opacity(0.8)).frame(width: unit * 0.65, height: unit * 0.25)
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color.white.opacity(0.4)).frame(width: unit * 0.5, height: unit * 0.18)
            }
            .frame(width: unit * 0.95, height: unit * 0.85)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .batteryWifi:
            HStack(spacing: 2) {
                Circle().strokeBorder(Color.white, lineWidth: 1).frame(width: unit * 0.35, height: unit * 0.35)
                Image(systemName: "wifi").font(.system(size: unit * 0.3)).foregroundColor(.white)
            }
            .frame(width: unit * 0.95, height: unit * 0.5)
            .background(Capsule().fill(Color.black.opacity(0.8)))
        case .habits:
            VStack(spacing: 1.5) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 1.5) {
                        ForEach(0..<4, id: \.self) { _ in
                            Circle().fill(Color.blue.opacity(0.7)).frame(width: 2, height: 2)
                        }
                    }
                }
            }
            .frame(width: unit * 0.95, height: unit * 0.85)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .hydration:
            VStack(spacing: 1) {
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color.cyan.opacity(0.5)).frame(width: unit * 0.5, height: unit * 0.2)
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color.cyan).frame(width: unit * 0.7, height: unit * 0.4)
            }
            .frame(width: unit * 0.95, height: unit * 1.0)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .food:
            VStack(spacing: 1.5) {
                Image(systemName: "fork.knife").font(.system(size: unit * 0.35)).foregroundColor(.orange)
                RoundedRectangle(cornerRadius: 1, style: .continuous).fill(Color.white.opacity(0.5)).frame(width: unit * 0.5, height: unit * 0.2)
            }
            .frame(width: unit * 0.95, height: unit * 0.95)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .notesPreview:
            VStack(alignment: .leading, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 1.5) {
                        Circle().strokeBorder(Color.white.opacity(0.4), lineWidth: 0.5).frame(width: 2, height: 2)
                        RoundedRectangle(cornerRadius: 0.5).fill(Color.white.opacity(0.6)).frame(width: unit * 0.45, height: 1.5)
                    }
                }
            }
            .frame(width: unit * 0.95, height: unit * 1.1)
            .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.black.opacity(0.8)))
        case .widget(.aiUsage):
            Image(systemName: "chart.donut")
                .font(.system(size: unit * 0.62, weight: .semibold))
                .foregroundStyle(AIUsagePalette.coral)
                .frame(width: unit * 1.15, height: unit * 1.12)
                .background(AIUsagePalette.card, in: RoundedRectangle(cornerRadius: 3))
        case .counter, .stickyNote, .analogClock, .newNote, .settings, .widget, .productivity:
            let tint = buttonTint(content)
            Circle()
                .fill(style == .bezelDock || style == .fluid ? Color.white.opacity(0.18) : (store.edgeTileStyle == .coloured ? tint : Color.white.opacity(0.45)))
                .overlay(Circle().strokeBorder(tint.opacity(style == .bezelDock || style == .fluid ? 0.85 : 0.35), lineWidth: 0.75))
                .frame(width: unit * 0.86, height: unit * 0.86)
        }
    }

    private func buttonTint(_ content: EdgeBarContent) -> Color {
        switch content {
        case .focus: return .blue
        case .clock: return .white
        case .batteryWifi: return .green
        case .habits: return .purple
        case .hydration: return .cyan
        case .food: return .orange
        case .notesPreview: return .yellow
        case .counter: return .indigo
        case .stickyNote: return .yellow
        case .analogClock: return .teal
        case .newNote: return NotePalette.entry(at: 0).dashColor
        case .settings: return NotePalette.entry(at: 7).dashColor
        case let .widget(tile):
            let idx: Int
            switch tile {
            case .weather: idx = 1
            case .nowPlaying: idx = 2
            case .bluetooth: idx = 4
            case .systemMonitor: idx = 6
            case .aiUsage: return AIUsagePalette.coral
            }
            return NotePalette.entry(at: idx).dashColor
        case let .productivity(item):
            let idx: Int
            switch item {
            case .reminders: idx = 3
            case .alarms: idx = 6
            case .time: idx = 5
            case .tasks: idx = 2
            case .clipboard: idx = 1
            case .capture: idx = 4
            case .screenshot: idx = 2
            case .windows: idx = 7
            case .screenTime: idx = 0
            }
            return NotePalette.entry(at: idx).dashColor
        default: return .white
        }
    }

    private func estimatedHeight(items: [EdgeBarContent], unit: CGFloat, spacing: CGFloat, style: EdgeBarStyle) -> CGFloat {
        let rows = items.reduce(CGFloat(0)) { acc, item in
            switch item {
            case .apps: return acc + 4 * unit + 3 * max(1.5, unit * 0.2)
            case .notes: return acc + 2.5 * unit
            case .status: return acc + unit * 0.35
            default: return acc + unit * 0.86
            }
        }
        return rows + CGFloat(max(0, items.count - 1)) * spacing + (style == .bezelDock ? unit * 1.1 : unit * 0.5)
    }
}

/// Live preview for Shelf: shows the Notch File Tray auto-open pill and the Floating Card Stack / Compact Grid above the Dock.
struct StageShelf: View {
    @ObservedObject var store: AppSettingsStore
    @AppStorage(ShelfPolicy.presentationStyleKey) private var styleRaw = ShelfPresentationStyle.floatingCardStack.rawValue
    @AppStorage(ShelfPolicy.showTextExcerptKey) private var showTextExcerpt = true
    @AppStorage(ShelfPolicy.notchAutoOpenOnDragKey) private var notchAutoOpenOnDrag = true
    @AppStorage(ShelfPolicy.syncNotchTrayKey) private var syncNotchTray = true

    private var presentationStyle: ShelfPresentationStyle { ShelfPresentationStyle(rawValue: styleRaw) ?? .floatingCardStack }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            VStack(spacing: 0) {
                if notchAutoOpenOnDrag {
                    HStack(spacing: 5) {
                        Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 8, weight: .semibold)).foregroundStyle(.cyan)
                        Text("Notch File Tray").font(.system(size: 8, weight: .semibold)).foregroundStyle(.white)
                        if syncNotchTray { Circle().fill(.green).frame(width: 4, height: 4) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.75)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.75))
                    .padding(.top, max(16, h * 0.14))
                }
                Spacer(minLength: 0)
                shelfPreview(width: min(110, w * 0.34))
                    .padding(.bottom, max(24, h * 0.18))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: styleRaw)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: showTextExcerpt)
        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: notchAutoOpenOnDrag)
    }

    @ViewBuilder
    private func shelfPreview(width: CGFloat) -> some View {
        if presentationStyle == .floatingCardStack {
            VStack(spacing: 4) {
                Text("Browse").font(.system(size: 7.5, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 3)
                    .background(Capsule().fill(Color(red: 0.44, green: 0.40, blue: 0.70).opacity(0.92)))
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(white: 0.10))
                    .frame(width: width * 0.82, height: 26)
                    .overlay(RoundedRectangle(cornerRadius: 3).fill(.blue.opacity(0.4)).padding(4))
                    .rotationEffect(.degrees(-2))
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(white: 0.96))
                    .frame(width: width * 0.82, height: showTextExcerpt ? 30 : 20)
                    .overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 2) {
                            Capsule().fill(Color.black.opacity(0.75)).frame(width: width * 0.42, height: 2.5)
                            if showTextExcerpt {
                                Capsule().fill(Color.black.opacity(0.38)).frame(width: width * 0.62, height: 2)
                                Capsule().fill(Color.black.opacity(0.32)).frame(width: width * 0.50, height: 2)
                            }
                        }.padding(.horizontal, 6)
                    }
                    .rotationEffect(.degrees(1.6))
            }
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(16), spacing: 4), count: 3), spacing: 4) {
                ForEach(0..<6, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(.white.opacity(0.65)).frame(width: 16, height: 16)
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.ultraThinMaterial))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.3), lineWidth: 0.75))
        }
    }
}

// MARK: - Mission Control (MC-3)

/// The Mission Control surface, shared by the live overlay and the stage preview so the two cannot
/// disagree: every border, tint, badge and dim comes from the same `MissionControl*` resolution.
/// `frames` are already in this view's coordinate space (top-left origin, like Mission Control).
/// Real app icons for the badges, cached: `NSWorkspace` is not cheap enough to ask on every hover
/// redraw, and the same bundle appears on several windows.
enum MissionControlAppIcon {
    private final class Cache: @unchecked Sendable {
        let images = NSCache<NSString, NSImage>()
    }
    private static let cache = Cache()

    static func image(for bundleID: String?) -> NSImage? {
        guard let bundleID, !bundleID.isEmpty else { return nil }
        if let cached = cache.images.object(forKey: bundleID as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 32, height: 32)
        cache.images.setObject(icon, forKey: bundleID as NSString)
        return icon
    }
}

struct MissionControlSurface: View {
    var frames: [MissionControlWindowFrame]
    var configuration: MissionControlConfiguration
    var hoveredID: MissionControlWindowFrame.ID?
    var focusedID: MissionControlWindowFrame.ID?
    var query: String = ""
    var spaceTitle: String?
    var spaceAccent: MissionControlColor?
    var showsButtons = false
    /// Only the display that owns the keyboard target (or hover) shows the filter readout.
    var showsFilterChip = true
    var onAction: ((MissionControlWindowAction) -> Void)?

    private var colouring: MissionControlColouring { configuration.colouring }
    private var naming: MissionControlNaming { configuration.naming }
    private var framing: MissionControlFraming { configuration.framing }
    private var presentation: MissionControlPresentation { configuration.presentation }
    private var appearance: MissionControlAppearance { presentation.appearance }
    private var appearanceStyle: MissionControlAppearanceStyle { appearance.style }
    private var ink: Color { Color(red: 0.16, green: 0.14, blue: 0.11) }
    private var badgeTextColor: Color { appearanceStyle.isLight ? ink : .white }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let groupStyle = framing.groupBorder() {
                ForEach(MissionControlGrouping.groups(for: frames, padding: presentation.groupPadding)) { group in
                    RoundedRectangle(cornerRadius: presentation.cornerRadius + 6, style: .continuous)
                        .stroke(
                            colouring.borderColor(
                                forBundleID: group.bundleID,
                                category: .inferred(fromBundleID: group.bundleID),
                                state: .standard
                            ).color.opacity(0.55),
                            style: StrokeStyle(lineWidth: 1.5, dash: groupStyle == .dashed ? [7, 5] : [])
                        )
                        .frame(width: group.frame.width, height: group.frame.height)
                        .position(x: group.frame.midX, y: group.frame.midY)
                        .allowsHitTesting(false)
                }
            }
            ForEach(frames) { frame in
                window(frame)
            }
            if naming.showsWindowBadges, !frames.isEmpty {
                ForEach(MissionControlBadgeLayout.placements(frames: frames, bounds: badgeBounds)) { placement in
                    if let frame = frames.first(where: { $0.id == placement.frameID }),
                       let badge = naming.badge(app: frame.appName, title: frame.title) {
                        badgeContent(badge, bundleID: frame.bundleID)
                            .frame(width: placement.rect.width, alignment: .leading)
                            .position(x: placement.rect.midX, y: placement.rect.midY)
                            .allowsHitTesting(false)
                    }
                }
            }
            if let spaceTitle {
                spacePill(spaceTitle)
            }
            if presentation.showsFilterChip, showsFilterChip, !query.isEmpty {
                filterChip(query)
            }
        }
        .animation(.spring(response: 0.24, dampingFraction: 0.85), value: hoveredID)
        .animation(.easeInOut(duration: 0.18), value: query)
    }

    private func window(_ frame: MissionControlWindowFrame) -> some View {
        let hovered = frame.id == hoveredID
        let keyboardTargeted = frame.id == focusedID
        let style = framing.style(isFocused: frame.isFocused || keyboardTargeted, isHovered: hovered, state: frame.state)
        let colour = colouring.borderColor(
            forBundleID: frame.bundleID, category: frame.category, state: frame.state
        )
        // Only the frame under the pointer (or the keyboard target) gets a strong tint; every other
        // frame whispers, so overlapping thumbnails can never stack into an opaque sheet.
        let tint = MissionControlTintBudget.alpha(
            base: colouring.tint(forBundleID: frame.bundleID, category: frame.category),
            tintMultiplier: appearanceStyle.tintMultiplier,
            isEmphasised: hovered || keyboardTargeted
        )
        let opacity = MissionControlFilter.opacity(query: query, title: frame.title, app: frame.appName)
        let shape = RoundedRectangle(cornerRadius: presentation.cornerRadius, style: .continuous)
        return ZStack(alignment: .topLeading) {
            if appearanceStyle.isLight {
                shape.fill(Color(red: 0.99, green: 0.97, blue: 0.92).opacity(0.74))
            } else {
                shape.fill(colour.color.opacity(tint))
            }
            if appearanceStyle.usesMaterial {
                shape.fill(.ultraThinMaterial).opacity(0.28)
            }
            appearanceBorder(shape: shape, categoryColour: colour)
            border(style, colour: colour, shape: shape)
            if hovered, showsButtons, let onAction {
                HStack(spacing: 5) {
                    ForEach(configuration.actions.buttons.shownActions, id: \.self) { action in
                        Button { onAction(action) } label: {
                            actionDot(action, size: 22)
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: action.rawValue.capitalized))
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(chromeFill.opacity(0.6)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(8)
            }
        }
        .frame(width: max(1, frame.frame.width), height: max(1, frame.frame.height))
        .opacity(opacity)
        .position(x: frame.frame.midX, y: frame.frame.midY)
        .accessibilityLabel(Text(verbatim: naming.badgeTitle(app: frame.appName, title: frame.title) ?? frame.appName))
    }

    /// The union of every frame, which bounds where packed badges may land.
    private var badgeBounds: CGRect {
        guard let first = frames.first else { return .zero }
        return frames.dropFirst().reduce(first.frame) { $0.union($1.frame) }
    }

    /// The app icon and the two lines that name the window: app name bold, document title under it.
    /// This is the part the default look leans on, since the border overlay is off. Placement is done
    /// by `MissionControlBadgeLayout` in the surface's own coordinate space, not inside each frame.
    private func badgeContent(_ badge: MissionControlBadge, bundleID: String?) -> some View {
        HStack(spacing: 5) {
            if naming.showsAppIcon {
                if let icon = MissionControlAppIcon.image(for: bundleID) {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: badge.app)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                if let title = badge.title {
                    Text(verbatim: title)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(badgeTextColor.opacity(0.78))
                        .lineLimit(1)
                }
            }
        }
        .foregroundStyle(badgeTextColor)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background { badgeBackground() }
        .overlay(Capsule().stroke(badgeStroke, lineWidth: 0.75))
        .frame(maxWidth: 230, alignment: .leading)
    }

    @ViewBuilder
    private func badgeBackground() -> some View {
        switch appearance {
        case .liquidGlass:
            Capsule().fill(.ultraThinMaterial)
        case .paper:
            Capsule().fill(Color(red: 1.0, green: 0.985, blue: 0.95).opacity(0.97))
        case .trafficLight, .colourful:
            Capsule().fill(.black.opacity(min(1, presentation.badgeOpacity + appearanceStyle.badgeOpacityDelta)))
        }
    }

    private var badgeStroke: Color {
        appearanceStyle.isLight ? ink.opacity(0.18) : .white.opacity(0.28)
    }

    @ViewBuilder
    private func appearanceBorder(shape: RoundedRectangle, categoryColour: MissionControlColor) -> some View {
        switch appearanceStyle.borderStyle {
        case .none:
            EmptyView()
        case .hairline:
            shape.stroke(.white.opacity(0.5), lineWidth: 1)
        case .solid:
            shape.stroke(
                categoryColour.color.opacity(appearanceStyle.isLight ? 0.5 : 0.8),
                lineWidth: max(1.5, presentation.borderWidth * 0.7)
            )
        case .dashed:
            shape.stroke(categoryColour.color, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
        case .glow:
            shape.stroke(categoryColour.color, lineWidth: 1.5)
                .shadow(color: categoryColour.color.opacity(0.8), radius: 8)
        }
    }

    private var chromeFill: Color {
        appearanceStyle.isLight ? Color(red: 0.99, green: 0.97, blue: 0.92) : .black
    }

    private var chromeTextColor: Color { appearanceStyle.isLight ? ink : .white }

    /// The five actions as the window's own controls: close/minimize/zoom take the macOS traffic
    /// light colours in the default look; the other materials stay monochrome.
    private func actionDot(_ action: MissionControlWindowAction, size: CGFloat) -> some View {
        let traffic = appearance.actionColor(for: action)
        return Image(systemName: Self.symbol(for: action))
            .font(.system(size: size * 0.43, weight: .bold))
            .foregroundStyle(traffic == nil ? (appearanceStyle.isLight ? ink : .white) : Color(red: 0.16, green: 0.12, blue: 0.10))
            .frame(width: size, height: size)
            .background(Circle().fill(traffic?.color ?? chromeFill.opacity(0.7)))
            .overlay(Circle().stroke(traffic == nil ? (appearanceStyle.isLight ? ink.opacity(0.2) : .white.opacity(0.35)) : .black.opacity(0.12), lineWidth: 0.75))
    }

    @ViewBuilder
    private func border(_ style: MissionControlBorderStyle, colour: MissionControlColor, shape: RoundedRectangle) -> some View {
        switch style {
        case .none:
            EmptyView()
        case .hairline:
            shape.stroke(colour.color, lineWidth: max(1, presentation.borderWidth * 0.4))
        case .solid:
            shape.stroke(colour.color, lineWidth: presentation.borderWidth)
        case .dashed:
            shape.stroke(colour.color, style: StrokeStyle(lineWidth: max(1, presentation.borderWidth * 0.8), dash: [6, 4]))
        case .glow:
            shape.stroke(colour.color, lineWidth: max(1, presentation.borderWidth * 0.8))
                .shadow(color: colour.color.opacity(0.85), radius: 9)
        }
    }

    private func spacePill(_ title: String) -> some View {
        let accent = (spaceAccent ?? presentation.accentFallback).color
        return HStack(spacing: 6) {
            Circle().fill(accent).frame(width: 7, height: 7)
            Text(verbatim: title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(chromeTextColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background { pillBackground }
        .overlay(Capsule().stroke(accent.opacity(0.85), lineWidth: 1))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: presentation.spaceTitlePlacement))
        .padding(10)
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var pillBackground: some View {
        switch appearance {
        case .liquidGlass:
            Capsule().fill(.ultraThinMaterial)
        case .paper:
            Capsule().fill(Color(red: 1.0, green: 0.985, blue: 0.95).opacity(0.97))
        case .trafficLight, .colourful:
            Capsule().fill(.black.opacity(0.55))
        }
    }

    /// The type-to-filter readout: the query, how many windows match, and Escape as the way out.
    private func filterChip(_ text: String) -> some View {
        let matches = frames.filter {
            MissionControlFilter.matches(query: text, title: $0.title, app: $0.appName)
        }.count
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease.circle.fill")
                .font(.system(size: 10, weight: .semibold))
            Text(verbatim: "\(text)  ·  \(matches)/\(frames.count)")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
        }
        .foregroundStyle(chromeTextColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background { pillBackground }
        .overlay(Capsule().stroke(appearanceStyle.isLight ? ink.opacity(0.18) : .white.opacity(0.25), lineWidth: 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.alignment(for: presentation.spaceTitlePlacement.opposite))
        .padding(12)
        .allowsHitTesting(false)
    }

    static func alignment(for placement: MissionControlPlacement) -> Alignment {
        switch placement {
        case .top: return .top
        case .bottom: return .bottom
        case .leading: return .leading
        case .trailing: return .trailing
        }
    }

    static func symbol(for action: MissionControlWindowAction) -> String {
        switch action {
        case .close: return "xmark"
        case .minimize: return "minus"
        case .zoom: return "arrow.up.left.and.arrow.down.right"
        case .hide: return "eye.slash"
        case .quit: return "power"
        }
    }
}

private extension MissionControlColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// MC-3: the stage's Mission Control preview. It draws the same `MissionControlSurface` the live
/// overlay uses, over four symbolic thumbnails, and reloads whenever the section writes a setting —
/// so Naming, Framing, Colouring and the hover cluster are visible before Mission Control opens.
/// Shared sample scene for every Mission Control preview. The inline Settings card and the optional
/// stage both render this, so the sample windows, hover target and scaling cannot drift apart.
struct MissionControlPreview: View {
    var configuration: MissionControlConfiguration
    var hoveredID: MissionControlWindowFrame.ID? = 2

    private var sampleFrames: [MissionControlWindowFrame] {
        [
            frame(1, app: "Safari", title: "Release notes", x: 0.05, y: 0.14, w: 0.41, h: 0.35,
                  focused: true, bundle: "com.apple.Safari"),
            frame(2, app: "Xcode", title: "KatiKati", x: 0.53, y: 0.08, w: 0.40, h: 0.37,
                  bundle: "com.apple.dt.Xcode"),
            frame(3, app: "Terminal", title: "swift test", x: 0.08, y: 0.58, w: 0.37, h: 0.30,
                  bundle: "com.apple.Terminal"),
            frame(4, app: "Slack", title: "Design", x: 0.52, y: 0.55, w: 0.35, h: 0.31,
                  state: .minimized, bundle: "com.tinyspeck.slackmacgap")
        ]
    }

    var body: some View {
        GeometryReader { proxy in
            MissionControlSurface(
                frames: sampleFrames.map { offset($0, in: proxy.size) },
                configuration: configuration,
                hoveredID: hoveredID,
                focusedID: 1,
                spaceTitle: configuration.naming.spaceTitle(forSpaceID: "2", index: 2),
                spaceAccent: configuration.colouring.accent(forSpaceID: "2"),
                showsButtons: true
            )
            .padding(10)
        }
    }

    private func frame(
        _ id: UInt32, app: String, title: String,
        x: Double, y: Double, w: Double, h: Double,
        state: MissionControlWindowState = .standard,
        focused: Bool = false, bundle: String?
    ) -> MissionControlWindowFrame {
        MissionControlWindowFrame(
            id: id, bundleID: bundle, appName: app, title: title,
            frame: CGRect(x: x, y: y, width: w, height: h),
            state: state, isFocused: focused
        )
    }

    private func offset(_ frame: MissionControlWindowFrame, in size: CGSize) -> MissionControlWindowFrame {
        MissionControlWindowFrame(
            id: frame.id, bundleID: frame.bundleID, appName: frame.appName, title: frame.title,
            frame: CGRect(
                x: frame.frame.minX * size.width, y: frame.frame.minY * size.height,
                width: frame.frame.width * size.width, height: frame.frame.height * size.height
            ),
            state: frame.state, isFocused: frame.isFocused
        )
    }
}

/// MC-3: the stage's Mission Control preview. It reloads the shared sample scene whenever the
/// section writes a setting, so Naming, Framing, Colouring and the hover cluster are visible before
/// Mission Control opens.
struct StageMissionControl: View {
    var store: AppSettingsStore
    @State private var configuration = MissionControlSettings.load()

    var body: some View {
        MissionControlPreview(configuration: configuration)
            .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
                configuration = MissionControlSettings.load()
            }
    }
}

/// MC-2: the hover control cluster in its own small, click-accepting panel. Keeping it separate from
/// the full-screen surface is what lets the surface ignore the mouse and leave Mission Control's own
/// navigation untouched.
struct MissionControlControlCluster: View {
    var actions: [MissionControlWindowAction]
    var appearance: MissionControlAppearance = .trafficLight
    var onAction: (MissionControlWindowAction) -> Void

    private var isLight: Bool { appearance.style.isLight }
    private var fill: Color {
        isLight ? Color(red: 0.99, green: 0.97, blue: 0.92) : (appearance.style.usesMaterial ? .clear : .black)
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(actions, id: \.self) { action in
                Button { onAction(action) } label: {
                    let traffic = appearance.actionColor(for: action)
                    Image(systemName: MissionControlSurface.symbol(for: action))
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(traffic == nil ? (isLight ? Color(red: 0.16, green: 0.14, blue: 0.11) : .white) : Color(red: 0.16, green: 0.12, blue: 0.10))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(traffic?.color ?? fill.opacity(appearance.style.usesMaterial ? 0 : 0.72)))
                        .overlay(Circle().stroke(
                            traffic == nil
                                ? (isLight ? Color.black.opacity(0.2) : .white.opacity(0.4))
                                : .black.opacity(0.12),
                            lineWidth: 0.75
                        ))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: action.rawValue.capitalized))
            }
        }
        .padding(4)
        .background { clusterBackground }
    }

    @ViewBuilder
    private var clusterBackground: some View {
        switch appearance {
        case .liquidGlass:
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.ultraThinMaterial)
        case .paper:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(red: 1.0, green: 0.985, blue: 0.95).opacity(0.97))
        case .trafficLight, .colourful:
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.black.opacity(0.35))
        }
    }
}
