import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct SideDeckHomeView: View {
    let columnCount: Int
    let isClosing: Bool
    @State private var showsGoogleHome = true
    @State private var hasLoadError = false
    @State private var reloadID = UUID()
    @Environment(\.sideDeckStyle) private var stylePreset
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide
    @Environment(\.sideDeckPageTint) private var pageTint

    private static let livingRoom: SmartHomePlan = {
        var plan = SmartHomePlan.demo
        plan.rooms = plan.rooms.filter { $0.id == "living" }
        plan.lights = []
        plan.acs = []
        return plan
    }()

    var body: some View {
        Group {
            if stylePreset == .graphite {
                // GR-3: both sources share one Graphite scaffold — a hero with the source switch, a reading
                // strip, a working area and a stat column — so switching sources never changes the page shape.
                if showsGoogleHome {
                    googleHomePage
                } else {
                    SideDeckSmartHomeView(columnCount: columnCount, graphiteSource: $showsGoogleHome)
                }
            } else {
                legacyBody
            }
        }
        .onChange(of: showsGoogleHome) { hasLoadError = false }
    }

    // MARK: - Graphite: Google Home

    private var googleHomePage: some View {
        SideDeckPageSkeleton(
            wide: graphiteWide,
            workspaceMinHeight: graphiteWide ? 460 : 360,
            hero: { homeHero },
            strip: { homeStrip },
            main: { googleHomeBrowser },
            cards: [AnyView(browserActionsCard)]
        )
    }

    private var accent: Color {
        (pageTint ?? SideDeckAccents.graphite(.home)).color
    }

    /// GR-3: the one source switch, drawn in the hero so the page's top row always names where it lives.
    private var sourcePicker: some View {
        Picker("Smart Home", selection: $showsGoogleHome) {
            Text(verbatim: "Google Home").tag(true)
            Text("Devices").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityIdentifier("SideDeckHomeSource")
    }

    private var homeHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: SideDeckTab.home.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(verbatim: SideDeckTab.home.title)
                    .font(SideDeckGraphite.eyebrowFont)
                    .textCase(.uppercase).kerning(0.6)
                    .foregroundStyle(Color.primary.opacity(0.7))
                Spacer(minLength: 0)
            }
            sourcePicker
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Living Room")
                        .font(SideDeckGraphite.heroFont(wide: graphiteWide))
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .accessibilityIdentifier("SideDeckHomeLivingRoom")
                    Text(verbatim: hasLoadError ? String(localized: "Couldn't load the page.") : "Google Home")
                        .font(SideDeckGraphite.heroDetailFont)
                        .foregroundStyle(hasLoadError ? Color.orange : Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if graphiteWide {
                    livingRoomPlan
                        .frame(width: 260, height: 130)
                }
            }
            if !graphiteWide {
                livingRoomPlan
                    .frame(height: 96)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    private var livingRoomPlan: some View {
        FloorPlanMiniature(plan: Self.livingRoom, devices: [], tint: .primary)
            .accessibilityHidden(true)
    }

    private var homeStrip: some View {
        SideDeckPageStrip {
            SideDeckStripCell(label: Text("Smart Home"), value: Text(verbatim: "Google Home"), showsRule: false)
            SideDeckStripCell(label: Text("Status"),
                              value: hasLoadError ? Text("Couldn't load the page.") : Text("Live"),
                              accent: hasLoadError ? Color.orange : nil)
        }
    }

    /// GR-3: the web view on the one card surface, at a height the deck can scroll and the page can use.
    private var googleHomeBrowser: some View {
        VStack(spacing: 0) {
            SideDeckCardHeader(Text("Browser"), symbol: "globe")
                .padding(.horizontal, SideDeckGraphite.cardPadding)
                .padding(.top, 12)
                .padding(.bottom, 8)
            if !isClosing {
                GoogleHomeWebView(hasLoadError: $hasLoadError)
                    .id(reloadID)
                    .accessibilityIdentifier("SideDeckGoogleHome")
                    .frame(height: graphiteWide ? 480 : 380)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    /// GR-3: the stat-column card — the browser's two actions as reachable rows instead of icon-only
    /// buttons floating over the web view.
    private var browserActionsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SideDeckCardHeader(Text("Browser"), symbol: "safari")
            Text(verbatim: "home.google.com")
                .font(SideDeckGraphite.metaFont)
                .foregroundStyle(.secondary)
            Button {
                hasLoadError = false
                reloadID = UUID()
            } label: {
                actionLabel(title: Text("Refresh"), symbol: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            Link(destination: GoogleHomeWebView.url) {
                actionLabel(title: Text("Open in Browser"), symbol: "safari")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("SideDeckGoogleHomeBrowser")
        }
        .padding(SideDeckGraphite.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionLabel(title: Text, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
            title.font(.system(size: 11, weight: .semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
        .contentShape(Rectangle())
    }

    // MARK: - Classic / Vivid (unchanged)

    private var legacyBody: some View {
        VStack(spacing: 10) {
            Picker("Smart Home", selection: $showsGoogleHome) {
                Text(verbatim: "Google Home").tag(true)
                Text("Devices").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("SideDeckHomeSource")

            if showsGoogleHome {
                let wide = columnCount > 1
                let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
                layout {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Living Room").font(.headline)
                            .accessibilityIdentifier("SideDeckHomeLivingRoom")
                        FloorPlanMiniature(plan: Self.livingRoom, devices: [], tint: .primary)
                            .accessibilityHidden(true)
                    }
                    .padding(10)
                    .frame(maxWidth: wide ? 300 : .infinity)
                    .frame(height: wide ? 230 : 120)
                    .sideDeckCard()
                    VStack(spacing: 6) {
                        HStack {
                            if hasLoadError {
                                Text("Couldn't load the page.").foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Button {
                                hasLoadError = false
                                reloadID = UUID()
                            } label: {
                                Label("Refresh", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                            }
                            Link(destination: GoogleHomeWebView.url) {
                                Label("Open in Browser", systemImage: "safari").labelStyle(.iconOnly)
                            }
                            .accessibilityIdentifier("SideDeckGoogleHomeBrowser")
                        }
                        .buttonStyle(.borderless)
                        if !isClosing {
                            GoogleHomeWebView(hasLoadError: $hasLoadError)
                                .id(reloadID)
                                .accessibilityIdentifier("SideDeckGoogleHome")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(8)
                    .sideDeckCard()
                }
            } else {
                SideDeckSmartHomeView(columnCount: columnCount)
            }
        }
    }
}

private struct GoogleHomeWebView: NSViewRepresentable {
    static let url = URL(string: "https://home.google.com/")!
    private static let profileID = UUID(uuidString: "139827DF-CE15-4B57-B366-29E2C4E97125")!
    @Binding var hasLoadError: Bool

    func makeCoordinator() -> Coordinator { Coordinator(hasLoadError: $hasLoadError) }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: Self.profileID)
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.load(URLRequest(url: Self.url))
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {}

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        @Binding private var hasLoadError: Bool

        init(hasLoadError: Binding<Bool>) {
            _hasLoadError = hasLoadError
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            hasLoadError = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            if (error as NSError).code != NSURLErrorCancelled { hasLoadError = true }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            if (error as NSError).code != NSURLErrorCancelled { hasLoadError = true }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            hasLoadError = true
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.targetFrame?.isMainFrame != false else { return .allow }
            guard let url = action.request.url, url.scheme == "https" else { return .cancel }
            if url.host == "home.google.com" || url.host == "accounts.google.com" { return .allow }
            if action.navigationType == .linkActivated { NSWorkspace.shared.open(url) }
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil { webView.load(action.request) }
            return nil
        }
    }
}

// HC-3 — the deck's Home page: the full home, not a glance at it.
//
// The plan, the scenes, every room with its lamps and AC, and the backends they come from. The page
// holds the shared store while it is on screen and releases it when the rail moves away, so a closed
// deck polls nothing.

struct SideDeckSmartHomeView: View {
    let columnCount: Int
    /// GR-3: supplied by `SideDeckHomeView` in Graphite so the Devices hero carries the same source
    /// switch as the Google Home hero. Nil keeps the page standalone.
    var graphiteSource: Binding<Bool>? = nil

    @ObservedObject private var store = SmartHomeStore.shared
    @ObservedObject private var scheduler = SmartHomeScheduleCoordinator.shared
    @Environment(\.sideDeckStyle) private var stylePreset
    @Environment(\.sideDeckGraphiteWide) private var graphiteWide

    @State private var azimuth = SmartHomePlan.demo.camera.azimuth
    @State private var elevation = SmartHomePlan.demo.camera.elevation
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var selectedRoomID: String?
    @State private var levelID: String?

    /// The shown level; falls back to the first when the saved one no longer exists.
    private var levelSelection: Binding<String?> {
        Binding(get: {
            let levels = store.plan.levels
            return levels.contains { $0.id == levelID } ? levelID : levels.first?.id
        }, set: { levelID = $0 })
    }
    @State private var isEditing = false
    @State private var providerToConfigure: SmartHomeProviderID?
    @State private var statusMessage: String?
    @State private var colorPushTask: Task<Void, Never>?
    @State private var isAddingSchedule = false
    @State private var newScheduleSceneID = "cozy"
    @State private var newScheduleKind = 0 // 0: time, 1: sunrise, 2: sunset
    @State private var newScheduleTime = Date()

    private var columns: [GridItem] {
        let count = stylePreset == .graphite ? (graphiteWide ? 2 : 1) : max(1, columnCount)
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: count)
    }

    private var accent: Color {
        let rgb = stylePreset == .graphite ? SideDeckAccents.graphite(.home) : SideDeckAccents.vivid(.home)
        return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
    }

    var body: some View {
        Group {
            if stylePreset == .graphite {
                graphiteBody
            } else {
                legacyBody
            }
        }
        .onAppear {
            store.hold()
            SmartHomeOfflineNotifier.shared.start(store: store)
            azimuth = store.plan.camera.azimuth
            elevation = store.plan.camera.elevation
        }
        .onDisappear { store.release() }
        .sheet(isPresented: $isEditing) {
            SmartHomePlanEditor(store: store) { isEditing = false }
        }
        .sheet(item: $providerToConfigure) { provider in
            SmartHomeProviderSetupSheet(provider: provider, store: store) {
                providerToConfigure = nil
            }
        }
    }

    // MARK: - Graphite (GR-3)

    private var legacyBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                planCard
                scenesCard
                roomsGrid
                energyCard
                providersCard
                footer
            }
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// GR-3: the Devices page on the shared Graphite scaffold — the floor plan as hero, the home's energy
    /// as the strip, the rooms as the working area, and the controls as the stat column. Each card is
    /// drawn once by the scaffold.
    private var graphiteBody: some View {
        SideDeckPageSkeleton(
            wide: graphiteWide,
            featuredHero: true,
            workspaceMinHeight: 220,
            hero: { planHero },
            strip: { energyStrip },
            main: { roomsGrid },
            cards: [
                AnyView(scenesContent
                    .padding(SideDeckGraphite.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)),
                AnyView(energyContent
                    .padding(SideDeckGraphite.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("SideDeckSmartHomeEnergy")),
                AnyView(VStack(alignment: .leading, spacing: 10) {
                    providersContent
                    Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                    footer
                }
                .padding(SideDeckGraphite.cardPadding)
                .frame(maxWidth: .infinity, alignment: .leading))
            ]
        )
    }

    /// GR-3: the hero — the floor plan at hero size, with the same source switch and plan controls the
    /// legacy card carries.
    private var planHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "house.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
                Text(verbatim: store.plan.name)
                    .font(SideDeckGraphite.eyebrowFont)
                    .textCase(.uppercase).kerning(0.6)
                    .foregroundStyle(Color.primary.opacity(0.7))
                    .lineLimit(1)
                if store.isShowingDemoDevices {
                    Text(String(localized: "Demo"))
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.18)))
                        .foregroundStyle(accent)
                }
                Spacer(minLength: 0)
            }
            if let graphiteSource {
                Picker("Smart Home", selection: graphiteSource) {
                    Text(verbatim: "Google Home").tag(true)
                    Text("Devices").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("SideDeckHomeSource")
            }
            if store.plan.levels.count > 1 {
                Picker(String(localized: "Levels"), selection: levelSelection) {
                    ForEach(store.plan.levels) { Text(verbatim: $0.name).tag($0.id as String?) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("SideDeckSmartHomeLevels")
            }
            let devices = store.devices
            let active = devices.filter(\.state.isOn).count
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: "\(active)/\(devices.count)")
                        .font(SideDeckGraphite.heroFont(wide: graphiteWide))
                        .monospacedDigit()
                    Text(String(localized: "Devices"))
                        .font(SideDeckGraphite.heroDetailFont)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(Text(String(localized: "Refresh")))
                .accessibilityIdentifier("SideDeckSmartHomeRefresh")
                Button {
                    isEditing = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(Text(String(localized: "Edit Layout")))
                .accessibilityIdentifier("SideDeckSmartHomeEdit")
            }
            FloorPlanCanvas(plan: store.plan.slice(level: levelSelection.wrappedValue), devices: store.devices,
                            azimuth: $azimuth, elevation: $elevation, zoom: $zoom, pan: $pan,
                            inkColor: .white.opacity(0.85),
                            selectedDeviceID: nil)
                .frame(height: graphiteWide ? 230 : 180)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .accessibilityIdentifier("SideDeckSmartHomePlan")
            zoomControls
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    private var zoomControls: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { zoom = min(zoom + 0.2, 3.5) }
            } label: { Image(systemName: "plus.magnifyingglass") }
                .buttonStyle(.plain)
            Button {
                withAnimation(.easeOut(duration: 0.2)) { zoom = max(zoom - 0.2, 0.5) }
            } label: { Image(systemName: "minus.magnifyingglass") }
                .buttonStyle(.plain)
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    azimuth = store.plan.camera.azimuth
                    elevation = store.plan.camera.elevation
                    zoom = 1; pan = .zero
                }
            } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain)
            Spacer(minLength: 0)
            if let statusMessage {
                Text(verbatim: statusMessage)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
    }

    /// GR-3: the home's energy reading as the page strip — today, the week, and the largest consumer.
    private var energyStrip: some View {
        let now = Date()
        let ledger = store.energySnapshot(now: now)
        let week = ledger.lastDays(7, endingAt: now)
        let today = week.last ?? 0
        let names = Dictionary(store.devices.map { ($0.planID, $0.name) }, uniquingKeysWith: { first, _ in first })
        let top = ledger.topDevices(1, endingAt: now).first
        return SideDeckPageStrip {
            SideDeckStripCell(label: Text("Today"), value: energyText(today), showsRule: false)
            SideDeckStripCell(label: Text("Last 7 Days"), value: energyText(week.reduce(0, +)))
            if let top {
                SideDeckStripCell(label: Text(verbatim: names[top.id] ?? top.id), value: energyText(top.wattHours))
            }
        }
    }

    private func energyText(_ wattHours: Double) -> Text {
        Text(Measurement(value: wattHours / 1000, unit: UnitEnergy.kilowattHours)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(2)))))
    }

    // MARK: - Plan

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label {
                    Text(verbatim: store.plan.name)
                } icon: {
                    Image(systemName: "house.fill").foregroundStyle(accent)
                }
                .font(.headline)
                Spacer(minLength: 0)
                if store.isShowingDemoDevices {
                    Text(String(localized: "Demo"))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.18)))
                        .foregroundStyle(accent)
                }
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(Text(String(localized: "Refresh")))
                .accessibilityIdentifier("SideDeckSmartHomeRefresh")
                Button {
                    isEditing = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.plain)
                .help(Text(String(localized: "Edit Layout")))
                .accessibilityIdentifier("SideDeckSmartHomeEdit")
            }

            if store.plan.levels.count > 1 {
                Picker(String(localized: "Levels"), selection: levelSelection) {
                    ForEach(store.plan.levels) { Text(verbatim: $0.name).tag($0.id as String?) }
                }
                .pickerStyle(.segmented).labelsHidden()
                .accessibilityIdentifier("SideDeckSmartHomeLevels")
            }

            FloorPlanCanvas(plan: store.plan.slice(level: levelSelection.wrappedValue), devices: store.devices,
                            azimuth: $azimuth, elevation: $elevation, zoom: $zoom, pan: $pan,
                            inkColor: stylePreset == .graphite ? .white.opacity(0.85) : .primary,
                            selectedDeviceID: nil)
                .frame(height: columnCount > 1 ? 320 : 220)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .accessibilityIdentifier("SideDeckSmartHomePlan")

            HStack(spacing: 6) {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { zoom = min(zoom + 0.2, 3.5) }
                } label: { Image(systemName: "plus.magnifyingglass") }
                    .buttonStyle(.plain)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { zoom = max(zoom - 0.2, 0.5) }
                } label: { Image(systemName: "minus.magnifyingglass") }
                    .buttonStyle(.plain)
                Button {
                    withAnimation(.easeOut(duration: 0.2)) {
                        azimuth = store.plan.camera.azimuth
                        elevation = store.plan.camera.elevation
                        zoom = 1; pan = .zero
                    }
                } label: { Image(systemName: "arrow.counterclockwise") }
                    .buttonStyle(.plain)
                Spacer(minLength: 0)
                if let statusMessage {
                    Text(verbatim: statusMessage)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .sideDeckCard()
    }

    // MARK: - Energy

    /// Drawn from the ledger at render time; nothing here schedules work.
    private var energyCard: some View {
        energyContent
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideDeckCard()
            .accessibilityIdentifier("SideDeckSmartHomeEnergy")
    }

    /// GR-3: the Energy body without its surface, shared with the Graphite stat column.
    private var energyContent: some View {
        let now = Date()
        let ledger = store.energySnapshot(now: now)
        let week = ledger.lastDays(7, endingAt: now)
        let today = week.last ?? 0
        let peak = max(week.max() ?? 0, 1)
        let names = Dictionary(store.devices.map { ($0.planID, $0.name) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 8) {
            SideDeckCardHeader(Text("Energy"), symbol: "bolt.fill")
            if week.allSatisfy({ $0 == 0 }) {
                Text(String(localized: "No usage recorded yet")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(localized: "Today")).font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Text(Measurement(value: today / 1000, unit: UnitEnergy.kilowattHours)
                        .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                numberFormatStyle: .number.precision(.fractionLength(2)))))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, value in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(accent.opacity(0.75))
                            .frame(height: max(3, 28 * value / peak))
                    }
                }
                .frame(height: 28, alignment: .bottom)
                .accessibilityLabel(Text(String(localized: "Last 7 Days")))
                ForEach(ledger.topDevices(3, endingAt: now), id: \.id) { entry in
                    HStack {
                        Text(verbatim: names[entry.id] ?? entry.id).font(.system(size: 11)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(Measurement(value: entry.wattHours / 1000, unit: UnitEnergy.kilowattHours)
                            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                                    numberFormatStyle: .number.precision(.fractionLength(2)))))
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            Text(String(localized: "Estimated from rated wattage"))
                .font(.system(size: 10)).foregroundStyle(.tertiary)
        }
    }

    // MARK: - Scenes

    /// A row of names does not fit a Compact column: at 360 pt four capsules in one line truncated every
    /// scene to an ellipsis. The grid keeps the names readable — four across in a wide deck, two rows of
    /// two in a narrow one — and the card spans the column instead of shrinking to its content.
    private var scenesCard: some View {
        scenesContent
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideDeckCard()
    }

    /// GR-3: the Scenes body without its surface, shared with the Graphite stat column.
    private var scenesContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            SideDeckCardHeader(Text("Scenes"), symbol: "theatermasks.fill")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)],
                      alignment: .leading, spacing: 8) {
                ForEach(store.plan.scenes) { scene in
                    sceneButton(scene)
                }
                Button {
                    Task { await store.allOff() }
                } label: {
                    Text(String(localized: "All Off"))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("SideDeckSmartHomeAllOff")
            }

            schedulesFooter
        }
    }

    private var schedulesFooter: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(String(localized: "Schedules"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button {
                    newScheduleSceneID = store.plan.scenes.first?.id ?? "cozy"
                    isAddingSchedule.toggle()
                } label: {
                    Image(systemName: isAddingSchedule ? "minus.circle" : "plus.circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("SideDeckSmartHomeAddSchedule")
            }
            if isAddingSchedule {
                HStack(spacing: 6) {
                    Picker(selection: $newScheduleSceneID) {
                        ForEach(store.plan.scenes) { scene in
                            Text(verbatim: scene.name).tag(scene.id)
                        }
                    } label: { EmptyView() }
                    .labelsHidden()
                    .pickerStyle(.menu)

                    Picker(selection: $newScheduleKind) {
                        Text(String(localized: "Time")).tag(0)
                        Text(String(localized: "Sunrise")).tag(1)
                        Text(String(localized: "Sunset")).tag(2)
                    } label: { EmptyView() }
                    .labelsHidden()
                    .pickerStyle(.menu)

                    if newScheduleKind == 0 {
                        DatePicker(selection: $newScheduleTime, displayedComponents: .hourAndMinute) {
                            EmptyView()
                        }
                        .labelsHidden()
                    }
                    Button(String(localized: "Add")) {
                        let comps = Calendar.current.dateComponents([.hour, .minute], from: newScheduleTime)
                        let trigger: SmartHomeScheduleTrigger = switch newScheduleKind {
                        case 1: .sunrise(offsetMinutes: 0)
                        case 2: .sunset(offsetMinutes: 0)
                        default: .time(hour: comps.hour ?? 19, minute: comps.minute ?? 0)
                        }
                        var next = scheduler.rules
                        next.append(SmartHomeScheduleRule(sceneID: newScheduleSceneID, trigger: trigger))
                        scheduler.save(next)
                        isAddingSchedule = false
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
                }
            }
            ForEach(scheduler.rules) { rule in
                HStack(spacing: 6) {
                    Text(verbatim: store.plan.scene(rule.sceneID)?.name ?? rule.sceneID)
                        .font(.system(size: 10.5, weight: .medium))
                    Text(verbatim: rule.trigger.label)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Toggle(isOn: Binding(
                        get: { rule.isEnabled },
                        set: { enabled in
                            var next = scheduler.rules
                            if let idx = next.firstIndex(where: { $0.id == rule.id }) {
                                next[idx].isEnabled = enabled
                                scheduler.save(next)
                            }
                        }
                    )) { EmptyView() }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Button {
                        scheduler.save(scheduler.rules.filter { $0.id != rule.id })
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 4)
    }

    private func sceneButton(_ scene: SmartHomeSceneSpec) -> some View {
        let selected = store.activeSceneID == scene.id
        return Button {
            Task { await store.activate(sceneID: scene.id) }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: scene.icon ?? "sparkles").font(.system(size: 11, weight: .semibold))
                Text(verbatim: scene.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(selected ? accent.opacity(0.9) : Color.primary.opacity(0.08)))
            .foregroundStyle(selected ? Color.black.opacity(0.85) : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("SideDeckSmartHomeScene-" + scene.id)
    }

    // MARK: - Rooms

    private var roomsGrid: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(store.plan.slice(level: levelSelection.wrappedValue).rooms) { room in
                roomCard(room)
            }
        }
    }

    private func roomCard(_ room: SmartHomeRoom) -> some View {
        let devices = store.devices(in: room.id)
        let active = devices.filter(\.state.isOn).count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(verbatim: room.name).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Text(verbatim: "\(active)/\(devices.count)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            // On the header, not the card: an identifier on the card is inherited by every row inside
            // it, so each lamp's own `SideDeckSmartHomeToggle-…` never reached the accessibility tree.
            .accessibilityIdentifier("SideDeckSmartHomeRoom-" + room.id)
            if devices.isEmpty {
                Text(String(localized: "No devices in this room."))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(devices) { device in
                    deviceRow(device)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .sideDeckCard()
    }

    private func deviceRow(_ device: SmartHomeDevice) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    Task { await store.toggle(device) }
                } label: {
                    Image(systemName: device.state.isOn
                          ? (device.kind == .light ? "lightbulb.fill" : "wind")
                          : (device.kind == .light ? "lightbulb" : "wind.snow"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(device.state.isOn ? accent : .secondary)
                        .frame(width: 18)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("SideDeckSmartHomeToggle-" + device.id)

                Text(verbatim: device.name)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)

                if device.kind == .airConditioner, let climate = device.state.climateReadout {
                    Text(verbatim: climate)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if device.kind == .airConditioner {
                    Text(verbatim: "\(Int(device.state.targetTemperature.rounded()))°")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                    Stepper {
                        EmptyView()
                    } onIncrement: {
                        Task { await store.setTargetTemperature(device,
                                                               celsius: device.state.targetTemperature + 1) }
                    } onDecrement: {
                        Task { await store.setTargetTemperature(device,
                                                               celsius: device.state.targetTemperature - 1) }
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                } else if device.supportsBrightness {
                    Text(verbatim: "\(Int((device.state.brightness * 100).rounded()))%")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 34, alignment: .trailing)
                }
            }
            if device.kind == .light, device.supportsBrightness {
                Slider(value: Binding(
                    get: { device.state.brightness },
                    set: { value in Task { await store.setBrightness(device, value: value) } }
                ), in: 0.02...1)
                .controlSize(.mini)
                .tint(accent)
                .accessibilityIdentifier("SideDeckSmartHomeDim-" + device.id)
            }
            if device.kind == .light, device.supportsColor {
                HStack(spacing: 5) {
                    ForEach(SmartHomePalette.swatches, id: \.self) { hex in
                        Button {
                            colorPushTask?.cancel()
                            Task { await store.setColor(device, hex: hex) }
                        } label: {
                            Circle()
                                .fill(Color(hexString: hex))
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    ColorPicker(selection: Binding(
                        get: { Color(hexString: device.state.colorHex ?? SmartHomePalette.swatches[0]) },
                        set: { picked in
                            guard let hex = picked.smartHomeHexString else { return }
                            colorPushTask?.cancel()
                            colorPushTask = Task {
                                try? await Task.sleep(nanoseconds: 120_000_000)
                                guard !Task.isCancelled else { return }
                                await store.setColor(device, hex: hex)
                            }
                        }
                    ), supportsOpacity: false) {
                        EmptyView()
                    }
                    .labelsHidden()
                    .controlSize(.mini)
                    .accessibilityIdentifier("SideDeckSmartHomeColorPicker-" + device.id)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Providers

    private var providersCard: some View {
        providersContent
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .sideDeckCard()
    }

    /// GR-3: the Providers body without its surface; the Graphite column adds the plan footer under it.
    private var providersContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            SideDeckCardHeader(Text("Providers"), symbol: "point.3.connected.trianglepath.dotted")
            ForEach(SmartHomeProviderID.allCases) { provider in
                HStack(spacing: 8) {
                    Image(systemName: provider.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text(verbatim: provider.title).font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 0)
                    Text(verbatim: store.connections[provider]?.label ?? SmartHomeConnectionState.notConfigured.label)
                        .font(.system(size: 10))
                        .foregroundStyle(store.connections[provider]?.isAvailable == true ? accent : .secondary)
                        .lineLimit(1)
                    if provider != .simulated {
                        Button {
                            providerToConfigure = provider
                        } label: {
                            Image(systemName: "gearshape")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("SideDeckSmartHomeProvider-" + provider.rawValue)
                    }
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Button(String(localized: "Import Plan…")) { importPlan() }
                .buttonStyle(.plain)
            Button(String(localized: "Export Plan…")) { exportPlan() }
                .buttonStyle(.plain)
            Button(String(localized: "Reset Demo Home")) {
                store.resetDemoHome()
                statusMessage = nil
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    // MARK: - Plan files

    private func importPlan() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a smart home plan.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.importPlan(from: Data(contentsOf: url))
            azimuth = store.plan.camera.azimuth
            elevation = store.plan.camera.elevation
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func exportPlan() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "plan.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportPlan().write(to: url, options: [.atomic])
            statusMessage = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}

/// The six colours a lamp can be set to without a colour picker, in the plan's own hex form.
enum SmartHomePalette {
    static let swatches = ["#ffd7a1", "#ff9d5c", "#ff6b6b", "#6a4cff", "#4cc9f0", "#7bffb2"]
}

// MARK: - Provider setup

/// One sheet for every backend: an address, a secret, and (for Smart Life) the project's device ids.
/// Nothing is written until Save; the secret goes to the keychain, never to preferences.
struct SmartHomeProviderSetupSheet: View {
    let provider: SmartHomeProviderID
    @ObservedObject var store: SmartHomeStore
    let onClose: () -> Void

    @State private var address = ""
    /// Smart Life's project credentials are not a bridge address, so they get their own field: sharing
    /// `address` meant the second text field silently overwrote the first on save.
    @State private var clientID = ""
    @State private var secret = ""
    @State private var devices = ""
    @State private var region = TuyaClient.Region.europe
    @State private var isEnabled = false
    @State private var errorMessage: String?

    private let secrets = SmartHomeKeychain.shared
    private let defaults = UserDefaults.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: provider.symbol).foregroundStyle(.secondary)
                Text(verbatim: provider.title).font(.headline)
                Spacer(minLength: 0)
            }

            if provider == .smartLife {
                labelled(String(localized: "Client id")) {
                    TextField("Client id", text: $clientID)
                        .textFieldStyle(.roundedBorder)
                }
                labelled(String(localized: "Client secret")) {
                    SecureField("Client secret", text: $secret)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("SmartHomeSecret")
                }
                labelled(String(localized: "Devices")) {
                    TextField("Device ids, comma separated", text: $devices)
                        .textFieldStyle(.roundedBorder)
                }
                Picker("Region", selection: $region) {
                    ForEach(TuyaClient.Region.allCases, id: \.self) { region in
                        Text(verbatim: region.rawValue).tag(region)
                    }
                }
                .pickerStyle(.menu)
            } else {
                labelled(String(localized: "Bridge address")) {
                    TextField(String(localized: "Bridge address"), text: $address)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("SmartHomeAddress")
                }
                labelled(String(localized: "Access token")) {
                    SecureField(String(localized: "Access token"), text: $secret)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("SmartHomeSecret")
                }
            }

            Toggle(String(localized: "Enabled"), isOn: $isEnabled)
                .toggleStyle(.switch)

            if let errorMessage {
                Text(verbatim: errorMessage)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer(minLength: 0)
                Button(String(localized: "Connect")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canConnect)
                Button(String(localized: "Disconnect")) { disconnect() }
            }
        }
        .padding(18)
        .frame(width: 380)
        .onAppear(perform: load)
    }

    /// Comma-separated Tuya device ids, the same split `SmartLifeProvider.deviceIDs` uses.
    private var deviceIDs: [String] {
        devices.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
    }

    /// Mirrors what each backend's `isConfigured` insists on, so Connect cannot store a credential
    /// set the store would immediately report as unconfigured. Switching a backend off needs nothing.
    private var canConnect: Bool {
        guard isEnabled else { return true }
        let hasSecret = !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if provider == .smartLife {
            return !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && hasSecret && !deviceIDs.isEmpty
        }
        return !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasSecret
    }

    private func labelled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            content()
        }
    }

    private func load() {
        isEnabled = SmartHomeSettings.isEnabled(provider, in: defaults)
        if provider == .smartLife {
            clientID = secrets.secret(for: provider, name: "clientID") ?? ""
            secret = secrets.secret(for: provider, name: "clientSecret") ?? ""
            devices = defaults.string(forKey: SmartHomeSettings.extraKey(provider, "devices")) ?? ""
            region = TuyaClient.Region(rawValue: defaults.string(
                forKey: SmartHomeSettings.extraKey(provider, "region")) ?? "") ?? .europe
        } else {
            address = SmartHomeSettings.address(provider, in: defaults) ?? ""
            secret = secrets.secret(for: provider,
                                    name: provider == .philipsHue ? "username" : "token") ?? ""
        }
    }

    private func save() {
        if provider == .smartLife {
            guard canConnect else {
                errorMessage = String(localized: "Smart Life is not configured.")
                return
            }
            secrets.setSecret(clientID, for: provider, name: "clientID")
            secrets.setSecret(secret, for: provider, name: "clientSecret")
            defaults.set(devices, forKey: SmartHomeSettings.extraKey(provider, "devices"))
            defaults.set(region.rawValue, forKey: SmartHomeSettings.extraKey(provider, "region"))
        } else {
            guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                errorMessage = String(localized: "That bridge address is not a URL.")
                return
            }
            guard canConnect else {
                errorMessage = String(localized: "Fill in the fields above to connect.")
                return
            }
            defaults.set(address, forKey: SmartHomeSettings.addressKey(provider))
            secrets.setSecret(secret, for: provider, name: provider == .philipsHue ? "username" : "token")
        }
        SmartHomeSettings.setEnabled(isEnabled, for: provider, in: defaults)
        errorMessage = nil
        Task { await store.refresh() }
        onClose()
    }

    private func disconnect() {
        SmartHomeSettings.setEnabled(false, for: provider, in: defaults)
        Task { await store.refresh() }
        onClose()
    }
}
