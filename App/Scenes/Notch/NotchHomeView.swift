import AppKit
import SwiftUI

/// Open state of the full notch skin: header row on top, flanked by the configurable Notch Page Roster,
/// then the active Bento Page (AI, Music, Calendar, Storage, Downloads, Teleprompter, Camera Check-in,
/// Studio Hub, Keep Awake). The page slide follows the paging direction;
/// reduced-motion falls back to a plain fade.
struct NotchHomeView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var feed: LiveActivityFeed
    let metrics: NotchMetrics
    let calendarEnabled: Bool
    /// The FunNotch grid shows the page bodies under its own header, so it turns this one off.
    var showsHeader = true
    /// Plan 1.5: `.compact` keeps native type in the compact preset's own window instead of scaling the
    /// 640 pt home down to 75 %.
    var layout: NotchHomeLayout = .full
    /// The width the page actually renders in (Liquid pages float wider than `model.openSize`).
    var openWidthOverride: CGFloat? = nil
    /// Shared theme surface inherited from the notch plate (5.3).
    var surface: ResolvedNotchSurface = NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(NotchWidgetPages.defaultsKey) private var widgetPagesRaw = ""
    static let forward = AnyTransition.asymmetric(
        insertion: .move(edge: .trailing).combined(with: .opacity),
        removal: .move(edge: .leading).combined(with: .opacity))
    static let backward = AnyTransition.asymmetric(
        insertion: .move(edge: .leading).combined(with: .opacity),
        removal: .move(edge: .trailing).combined(with: .opacity))

    private var horizontalInset: CGFloat {
        metrics.hasHardwareNotch
            ? NotchDesignSpec.openCornerRadii.topFlaring + NotchDesignSpec.gridPadding.leading
            : NotchDesignSpec.openSidePadding
    }

    private var resolvedOpenWidth: CGFloat { openWidthOverride ?? model.openSize.width }

    var body: some View {
        VStack(spacing: 0) {
            // 59d: the battery card hangs out of the header, so the header must draw above the page.
            if showsHeader {
                NotchHeaderView(model: model, metrics: metrics,
                                openWidth: resolvedOpenWidth,
                                horizontalInset: horizontalInset)
                    .fixedSize(horizontal: false, vertical: true)
                    .zIndex(1)
            }

            Group {
                switch model.activePage {
                case .home:
                    if let pages = NotchWidgetPages.decode(widgetPagesRaw), pages.home != nil || model.contextWidgetPageID != nil {
                        NotchWidgetPageBody(pages: pages, feed: feed, preferredPageID: model.contextWidgetPageID, onNavigate: model.goToPage)
                    } else if model.skin.usesAdaptiveDashboard {
                        adaptiveOverview
                    } else {
                        overview
                    }
                case .smartHome:
                    NotchSmartHomePage()
                case .shelf:
                    DroppyFileTrayView(accentColor: .accentColor, expanded: true, isDropTargeted: model.isDropTargeted)
                        .padding(NotchDesignSpec.cardPadding)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .notchCard()
                case .aiTracker:
                    NotchAIPageView(compact: layout == .compact)
                case .audioDeck:
                    NotchMusicPageView(feed: feed, compact: layout == .compact, surface: surface)
                case .calendar:
                    NotchProductivityPageView(feed: feed, compact: layout == .compact)
                case .peripherals:
                    NotchPeripheralsPageView()
                case .teleprompter:
                    NotchTeleprompterPageView { model.collapse() }
                case .cameraMirror:
                    NotchMirrorPageView(compact: layout == .compact)
                case .studioHub:
                    NotchToolsView(isDropTargeted: model.isDropTargeted,
                                   openWidth: openWidthOverride ?? (layout == .compact ? model.openSize.width : NotchGeometry.openSize.width))
                case .keepAwake:
                    NotchKeepAwakePageView(compact: layout == .compact)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, 4)
            .transition(reduceMotion ? .opacity : (model.pageDirection >= 0 ? Self.forward : Self.backward))
            .id(model.activePage.navigationPage)
        }
        // Inset by flaring top ear radius and horizontal grid padding
        .padding(.horizontal, horizontalInset)
        .padding(.bottom, NotchDesignSpec.gridPadding.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var adaptiveOverview: some View {
        let fit = NotchDashboardFit.resolve(
            openWidth: model.openSize.width,
            openHeight: model.openSize.height,
            hasHardwareNotch: metrics.hasHardwareNotch,
            usesAdaptivePadding: model.skin.usesAdaptiveDashboard
        )
        switch model.skin {
        case .workspace:
            Group {
                if fit.showsCalendar {
                    HStack(spacing: 10) {
                        dashboardMusic.frame(minWidth: 250)
                        VStack(spacing: 8) {
                            dashboardTile(.nextEvent)
                            dashboardTile(.timer)
                        }
                        .frame(minWidth: 156, idealWidth: 170, maxWidth: 200)
                    }
                } else {
                    VStack(spacing: 8) {
                        dashboardMusic
                        if fit.showsBottomRow {
                            dashboardTile(.nextEvent).frame(height: 76)
                        }
                    }
                }
            }
            .background {
                workspaceScene
                    .clipShape(RoundedRectangle(cornerRadius: NotchDesignSpec.cardCornerRadius, style: .continuous))
                    .accessibilityHidden(true)
            }
        case .lintel:
            if fit.showsCalendar {
                HStack(spacing: 8) {
                    dashboardTile(.nowPlaying).frame(minWidth: 150)
                    dashboardTile(.nextEvent).frame(minWidth: 100)
                    dashboardTile(.timer).frame(minWidth: 168, maxWidth: 185)
                }
            } else {
                dashboardTile(.nowPlaying)
            }
        case .spacious, _:
            VStack(spacing: 8) {
                HStack(spacing: NotchDashboardFit.topRowSpacing) {
                    dashboardMusic.frame(minWidth: fit.showsCalendar ? NotchDashboardFit.musicMinWidth : nil)
                    if fit.showsCalendar {
                        dashboardTile(.calendar)
                            .frame(minWidth: NotchDashboardFit.calendarMinWidth, maxWidth: 285)
                    }
                }
                if !fit.bottomTiles.isEmpty {
                    HStack(spacing: NotchDashboardFit.bottomRowSpacing) {
                        ForEach(fit.bottomTiles, id: \.self) { kind in
                            dashboardTile(kind)
                        }
                    }
                    .frame(height: 76)
                }
            }
        }
    }

    private var workspaceScene: some View {
        LinearGradient(colors: [Color(red: 0.19, green: 0.29, blue: 0.41), .black],
                       startPoint: .topTrailing, endPoint: .bottomLeading)
            .overlay {
                Canvas { context, size in
                    let ridges: [[CGPoint]] = [
                        [CGPoint(x: 0, y: 0.63), CGPoint(x: 0.28, y: 0.36),
                         CGPoint(x: 0.48, y: 0.67), CGPoint(x: 0.76, y: 0.24), CGPoint(x: 1, y: 0.51)],
                        [CGPoint(x: 0, y: 0.81), CGPoint(x: 0.42, y: 0.58),
                         CGPoint(x: 0.63, y: 0.74), CGPoint(x: 0.85, y: 0.47), CGPoint(x: 1, y: 0.65)]
                    ]
                    for (index, ridge) in ridges.enumerated() {
                        var path = Path()
                        path.move(to: CGPoint(x: 0, y: size.height))
                        for point in ridge {
                            path.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height))
                        }
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.closeSubpath()
                        context.fill(path, with: .color(index == 0 ? .white.opacity(0.10) : .black.opacity(0.24)))
                    }
                }
            }
    }

    private var dashboardMusic: some View {
        NotchMusicPanel(feed: feed, isIdle: (feed.nowPlayingState.title ?? "").isEmpty, compact: true, surface: surface)
            .padding(NotchDesignSpec.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .notchCard()
    }

    private func dashboardTile(_ kind: FunNotchTileKind) -> some View {
        FunNotchTileContent(kind: kind, feed: feed, onNavigate: openDetails)
            .onAppear { if kind == .systemStats { DockTelemetryFeed.shared.retain() } }
            .onDisappear { if kind == .systemStats { DockTelemetryFeed.shared.release() } }
    }

    private var overview: some View {
        let native = layout == .compact
        let showsCalendar = calendarEnabled && (!native || NotchCompactHome.showsCalendar(openWidth: resolvedOpenWidth))
        return HStack(alignment: .top, spacing: native
                      ? NotchCompactHome.nativeSpacing
                      : NotchLayoutSpec.homeSpacing) {
            NotchMusicPanel(feed: feed, isIdle: (feed.nowPlayingState.title ?? "").isEmpty, compact: true, surface: surface)
                .padding(NotchDesignSpec.cardPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .notchCard()
            if showsCalendar {
                NotchCalendarPanel(calendar: ProductivityServices.shared.calendar) {
                    openDetails(.calendar)
                }
                    .padding(NotchDesignSpec.cardPadding)
                    .frame(width: NotchLayoutSpec.calendarColumnWidth, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .notchCard()
            }
        }
    }

    private func openDetails(_ page: NotchPage) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
            model.goToPage(page)
        }
    }

}

struct NotchWidgetPageBody: View {
    let pages: NotchWidgetPages
    @ObservedObject var feed: LiveActivityFeed
    var showsDockPages = false
    var preferredPageID: UUID? = nil
    var onNavigate: (NotchPage) -> Void
    @State private var selectedID: UUID?
    @State private var wijetiWidgets: [String: InlineWidgetKind] = [:]

    private var availablePages: [NotchWidgetPages.Page] {
        showsDockPages ? pages.visiblePages.filter(NotchWidgetPages.canUseInDock) : pages.visiblePages
    }

    private var defaultID: UUID? { showsDockPages ? pages.dockID : (preferredPageID ?? pages.homeID) }

    private var page: NotchWidgetPages.Page? {
        availablePages.first { $0.id == selectedID }
            ?? availablePages.first { $0.id == defaultID }
            ?? availablePages.first
    }

    var body: some View {
        if let page {
            VStack(spacing: 4) {
                if availablePages.count > 1 {
                    Picker("Widget Pages", selection: Binding(
                        get: { page.id },
                        set: { selectedID = $0 }
                    )) {
                        ForEach(availablePages) { item in Text(verbatim: item.name).tag(item.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 8)], spacing: 8) {
                        ForEach(page.widgets, id: \.self) { widgetID in
                            if let kind = NotchWidgetPages.kind(for: widgetID) {
                                FunNotchTileContent(kind: kind, feed: feed, onNavigate: onNavigate)
                                    .onAppear { if kind == .systemStats || kind == .battery || kind == .diskSpace {
                                        DockTelemetryFeed.shared.retain()
                                    } }
                                    .onDisappear { if kind == .systemStats || kind == .battery || kind == .diskSpace {
                                        DockTelemetryFeed.shared.release()
                                    } }
                            } else {
                                if let kind = wijetiWidgets[widgetID] {
                                    WijetiInlineWidget(kind: kind)
                                } else {
                                    Text("Widget Unavailable").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(height: 110)
                    }
                }
                .id(page.id)
            }
            .onChange(of: defaultID) { selectedID = nil }
            .wijetiWidgetCatalog($wijetiWidgets)
        }
    }
}

extension InlineWidgetKind {
    var label: Text {
        switch self {
        case .clock: Text("Clock")
        case .dayProgress: Text("Day")
        }
    }
}

extension View {
    func wijetiWidgetCatalog(_ catalog: Binding<[String: InlineWidgetKind]>) -> some View {
        let reload = { catalog.wrappedValue = WijetiBridgeService.shared.inlineWidgets }
        return onAppear(perform: reload)
            .onReceive(DistributedNotificationCenter.default().publisher(for: BridgeContract.wijetiChanged)) { _ in reload() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { event in
                let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                if app?.bundleIdentifier == BridgeContract.wijetiBundleID { reload() }
            }
    }
}

private struct WijetiInlineWidget: View {
    let kind: InlineWidgetKind

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    kind.label.font(.caption)
                    Spacer()
                    Text(verbatim: "Wijeti").font(.caption2)
                }
                .foregroundStyle(.secondary)
                switch kind {
                case .clock:
                    Text(context.date, style: .time).font(.title2.monospacedDigit())
                    Text(context.date, style: .date).font(.caption).lineLimit(1)
                case .dayProgress:
                    let progress = DayProgress.make(now: context.date)
                    Text(verbatim: "\(progress.percent)%").font(.title2.monospacedDigit())
                    ProgressView(value: progress.fraction)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .notchCard()
        }
    }
}

/// NP-2: the open notch's one card. Every page wears the same 0.10 white fill, 1 pt 0.08 rim and 18 pt
/// continuous radius, so no page can invent its own tint, border or radius. 0.10 is deliberate: 0.06 let
/// desktop text read through the cards (live-checked 2026-10-17).
struct NotchCardSurface: ViewModifier {
    var fillOpacity: Double = NotchDesignSpec.cardFillOpacity
    var strokeOpacity: Double = NotchDesignSpec.cardStrokeOpacity

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: NotchDesignSpec.cardCornerRadius, style: .continuous)
        return content
            .background(
                shape.fill(Color.white.opacity(fillOpacity))
                    .overlay(shape.strokeBorder(Color.white.opacity(strokeOpacity),
                                                lineWidth: NotchDesignSpec.cardStrokeWidth))
            )
            .clipShape(shape)
    }
}

extension View {
    /// The one card surface every notch page draws.
    func notchCard() -> some View { modifier(NotchCardSurface()) }
}

/// DockSet-style Peripherals & AirPods hub inside the Notch: Mac battery + active audio output hero
/// on the left, connected Bluetooth battery breakdown list + platform boundary note on the right.
struct NotchPeripheralsPageView: View {
    @ObservedObject private var telemetry = DockTelemetryFeed.shared
    @ObservedObject private var devicesFeed = DockDevicesFeed.shared
    @State private var audioOutputs: [AudioOutputDevice] = []
    @State private var showsDeviceInfo = false

    private var overview: DockPeripheralBatteryOverview {
        DockPeripheralBatteryOverview.build(
            macPercent: telemetry.state.batteryFraction.map { Int(($0 * 100).rounded()) },
            macCharging: telemetry.state.batteryCharging,
            macOnAC: telemetry.state.batteryFraction == nil || telemetry.state.batteryCharging,
            devices: devicesFeed.devices
        )
    }

    var body: some View {
        HStack(spacing: NotchDesignSpec.cardSpacing) {
            heroCard
                .frame(width: 196)
                .frame(maxHeight: .infinity)
                .notchCard()

            peripheralsListCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .notchCard()
        }
        .onAppear {
            telemetry.retain()
            devicesFeed.retain()
            audioOutputs = AudioOutputSwitcher.devices()
        }
        .onDisappear {
            telemetry.release()
            devicesFeed.release()
        }
    }

    private var heroCard: some View {
        let macTint = batteryColor(overview.macPercent, charging: overview.macCharging)
        let activeAudio = audioOutputs.first(where: \.isDefault)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: overview.macPercent == nil ? "desktopcomputer" : "laptopcomputer")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text("This Mac")
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    devicesFeed.refreshNow()
                    audioOutputs = AudioOutputSwitcher.devices()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(devicesFeed.isRefreshing ? 0.38 : 0.72))
                }
                .buttonStyle(.plain)
                .disabled(devicesFeed.isRefreshing)
                .accessibilityLabel(Text("Refresh"))
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: overview.macPercent.map { "\($0)%" } ?? "AC")
                    .font(.system(size: 25, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                if overview.macCharging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.green)
                }
                if let watts = telemetry.state.batteryWatts {
                    Text(verbatim: String(format: "%.0fW", watts))
                        .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.60))
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .transaction { $0.animation = nil }

            miniBar(fraction: Double(overview.macPercent ?? 100) / 100.0, tint: macTint)

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Menu {
                    ForEach(audioOutputs) { output in
                        Button {
                            AudioOutputSwitcher.setDefault(output.id)
                            audioOutputs = AudioOutputSwitcher.devices()
                        } label: {
                            if output.isDefault {
                                Label(output.name, systemImage: "checkmark")
                            } else {
                                Text(verbatim: output.name)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "airplayaudio")
                            .font(.system(size: 10, weight: .semibold))
                        Text(verbatim: activeAudio?.name ?? String(localized: "Audio Output"))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .layoutPriority(1)
                    }
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule(style: .continuous).fill(Color.white.opacity(0.10)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.70))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Bluetooth Settings"))
            }
        }
        .padding(NotchDesignSpec.cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var peripheralsListCard: some View {
        let activeAudioName = audioOutputs.first(where: \.isDefault)?.name
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Bluetooth devices").font(.system(size: 11, weight: .semibold))
                Spacer()
                Button { showsDeviceInfo.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("About device battery levels"))
                    .popover(isPresented: $showsDeviceInfo) {
                        Text("Shows Mac and Bluetooth accessories. macOS does not share iPhone or Apple Watch battery levels with third-party apps.")
                            .frame(width: 235)
                            .padding()
                    }
            }
            if overview.connectedPeripherals.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "airpodspro")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.42))
                    Text("No Bluetooth peripherals connected")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ViewThatFits(in: .vertical) {
                    peripheralRows(activeAudioName: activeAudioName)
                    ScrollView(.vertical, showsIndicators: false) {
                        peripheralRows(activeAudioName: activeAudioName)
                    }
                }
            }
        }
        .padding(NotchDesignSpec.cardPadding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func peripheralRows(activeAudioName: String?) -> some View {
        VStack(spacing: 5) {
            ForEach(overview.connectedPeripherals) { device in
                let isAudioActive = device.isAudioPeripheral && (activeAudioName?.localizedCaseInsensitiveCompare(device.name) == .orderedSame)
                HStack(spacing: 8) {
                    Image(systemName: device.richSymbolName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(batteryColor(device.lowestBattery))
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(verbatim: device.name)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            if isAudioActive {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.green)
                            }
                        }
                        if let breakdown = device.batteryBreakdown {
                            Text(verbatim: breakdown)
                                .font(.system(size: 9, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if let level = device.lowestBattery {
                        miniBar(fraction: Double(level) / 100.0, tint: batteryColor(level))
                            .frame(width: 32)
                        Text(verbatim: "\(level)%")
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(batteryColor(level))
                            .frame(minWidth: 30, alignment: .trailing)
                    } else {
                        Text("Connected")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
    }

    private func miniBar(fraction: Double, tint: Color) -> some View {
        let clamped = min(max(fraction, 0), 1)
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(Color.white.opacity(0.14))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: max(4, geo.size.width * CGFloat(clamped)))
            }
        }
        .frame(height: 4)
    }

    private func batteryColor(_ percent: Int?, charging: Bool = false) -> Color {
        if charging { return .green }
        guard let percent else { return .white.opacity(0.65) }
        if percent <= 20 { return .red }
        if percent <= 40 { return .orange }
        return .green
    }
}
