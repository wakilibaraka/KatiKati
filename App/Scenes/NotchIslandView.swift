import SwiftUI
import UniformTypeIdentifiers

// Phase 8b-7 — the notch skin of the Live Island.
//
// Same data as the dock capsule (`LiveActivityFeed.shared`, `LiveActivityPolicy` winner, shared
// `LiveIslandStyle` glyphs/words) drawn inside boring.notch's vendored `NotchShape`. Closed: the black
// notch, growing a little on each side to show the live activity (only when something other than the
// clock is winning). Open (hover) or showing an event: a larger panel with the activity, music
// transport/progress, or the event headline. The window itself is sized by `NotchPanelController`; this
// view just fills it.

extension NotchOpenAnimation {
    var contentTransition: AnyTransition {
        switch self {
        case .boring:
            // Boring Notch's content transition at b7611bb, paired with its separate shell springs.
            return .scale(scale: 0.8, anchor: .top)
                .combined(with: .opacity)
                .animation(.smooth(duration: 0.35))
        case .liquid:
            return .scale(scale: 0.94, anchor: .top).combined(with: .opacity)
        case .snap:
            return .opacity
        case .bounce:
            return .scale(scale: 0.92, anchor: .top).combined(with: .opacity)
        }
    }
}

@MainActor
final class NotchModel: ObservableObject {
    /// Driven by `NotchPanelController`'s hover state machine (not by SwiftUI hover, which fed back into
    /// the window resize and made the notch flicker).
    @Published var isOpen = false
    @Published var event: LiveEventPresentation?
    @Published var skin: LiveIslandSkin = .boring
    @Published var islandBridge: IslandLiveBridge?
    /// 0...1 lift of the music glow; the controller sets 1 on a track change and eases it back (50d).
    @Published var glowBoost = 0.0
    @Published var activePage: NotchPage = .home
    /// Context-aware custom widget page override resolved when the notch opens.
    @Published var contextWidgetPageID: UUID?
    /// Phase 1.3b: false while the host holds no on-screen panel, so the surface draws nothing and its
    /// subviews release the feeds they retained.
    @Published var isSurfaceVisible = true
    /// Last paging direction (+1 forward, -1 back); drives the slide edge in `NotchHomeView`.
    @Published var pageDirection = 1
    /// Slice DN-1/DN-2: Priority-ordered queue for transient hardware HUDs and live activities.
    @Published var activityQueue = NotchActivityQueue(maxItems: 8)
    @Published var isDropTargeted = false
    /// NR-2: the wing under the 300 ms hover dwell (subtle highlight while waiting).
    @Published var restHighlightedWing: NotchWing?
    weak var shelfStore: ShelfStore?
    var activeHUDItem: NotchActivityItem? {
        activityQueue.items.first { $0.level != nil || $0.id.hasPrefix("clipboard|") || $0.id.hasPrefix("clipboardPaste|") }
    }
    var isExpanded: Bool { isOpen || event != nil }
    /// Shape sizes, set by the controller (closed width grows with the activity "sneak"). The window is
    /// as large as the larger of the two while a transition runs, so the shape animates inside it.
    @Published var closedSize = CGSize(width: NotchGeometry.fallbackNotchWidth, height: NotchGeometry.fallbackHeight)
    @Published var openSize = NotchGeometry.openSize
    /// Set by the controller: close the notch now (after an action such as opening Settings).
    var collapse: () -> Void = {}
    var openSettings: () -> Void = {}
    /// Set by the controller: open the notch now (the click-to-open mode).
    var requestOpen: () -> Void = {}
    var requestShelf: () -> Void = {}
    var openRestZone: (NotchRestZone) -> Void = { _ in }
    var stageDraggedItems: () -> Bool = { false }

    func stepPage(forward: Bool) {
        pageDirection = forward ? 1 : -1
        let tp = pagingOffersTeleprompter
        let mirror = NotchPage.isEnabled(CameraMirrorService.enabledKey)
        activePage = forward
            ? activePage.navigationPage.next(wrap: true, teleprompter: tp, mirror: mirror)
            : activePage.navigationPage.previous(wrap: true, teleprompter: tp, mirror: mirror)
    }

    /// The FunNotch header always offers Teleprompter, so this skin's paging must too — otherwise
    /// the icon opens a page the page-step path skips. Other skins keep their global switch.
    private var pagingOffersTeleprompter: Bool {
        // The model owns paging, so it reads the same capability the surface snapshot carries.
        (NotchPresetRegistry.descriptor(forSkin: skin)?.capabilities.drawsOwnShell ?? false)
            || NotchPage.isEnabled(TeleprompterModel.enabledKey)
    }

    /// Direct jumps (header icons, dots, context menu) animate toward the target page.
    func goToPage(_ page: NotchPage) {
        let tp = pagingOffersTeleprompter
        let mirror = NotchPage.isEnabled(CameraMirrorService.enabledKey)
        pageDirection = NotchPageDirection.between(
            from: activePage.navigationPage, to: page.navigationPage,
            visible: NotchPage.visible(teleprompter: tp, mirror: mirror))
        activePage = page
    }
}

struct NotchIslandView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject private var feed = LiveActivityFeed.shared
    @AppStorage(TeleprompterModel.enabledKey) private var teleprompterPage = false
    @AppStorage(CameraMirrorService.enabledKey) private var cameraMirrorPage = true
    @AppStorage(NotchPageLayout.defaultsKey) private var pageLayoutRaw = ""   // re-renders the page pill's roster
    @AppStorage(NotchEdgeStyle.sharpKey) private var sharpEdges = false
    @AppStorage(NotchRestContent.defaultsKey) private var restContent = NotchRestContent.initial.rawValue
    @AppStorage(NotchBehavior.musicBatteryKey) private var musicBattery = true
    @AppStorage(NotchOpenAnimation.defaultsKey) private var openAnimation = NotchOpenAnimation.boring.rawValue
    @AppStorage(NotchSizePreset.outlineKey) private var showOutline = false
    @AppStorage(NotchSizePreset.translucentKey) private var translucent = false
    @AppStorage(NotchHUDPresentation.showPercentageKey) private var showHUDPercentage = true
    @AppStorage(NotchMusicGlow.defaultsKey) private var glowStyle = NotchMusicGlow.default.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    /// NS-2: the stored plate look, read straight from defaults so Settings repaints the notch live.
    @AppStorage(NotchSurfaceAppearance.StorageKey.displays) private var displayAppearances = ""
    @AppStorage(NotchSurfaceAppearance.StorageKey.preset) private var surfacePresetRaw = NotchColorPreset.oledBlack.rawValue
    @AppStorage(NotchSurfaceAppearance.StorageKey.customHex) private var surfaceCustomHex = NotchSurfaceAppearance.defaultCustomHex
    @AppStorage(NotchSurfaceAppearance.StorageKey.transparency) private var surfaceTransparency = NotchSurfaceAppearance.defaultTransparency
    @AppStorage("com.katikati.theme.followDockTheme") private var followDockTheme = true
    @AppStorage("com.katikati.theme.material") private var dockThemeToken = DockThemeStyle.auto.token
    let metrics: NotchMetrics
    let theme: NowPlayingTheme
    /// 51h: external-display wide bar — the closed state shows `NotchWideBarView` instead of the ear chips.
    var wideBar = false
    var attached = false
    var appearanceDisplayID: String? = nil

    private var activeDockThemeStyle: DockThemeStyle {
        followDockTheme ? (DockThemeStyle(token: dockThemeToken) ?? .obsidianDark) : .obsidianDark
    }

    /// NS-1/NS-2: the plate actually drawn this frame. Low Power Mode and the clamp live in the pure
    /// model; this view only reads the three stored values.
    private var surfaceAppearance: NotchSurfaceAppearance {
        if let appearanceDisplayID,
           let recipe = NotchSurfaceAppearance.displayRecipes(displayAppearances)[appearanceDisplayID] {
            return recipe
        }
        return NotchSurfaceAppearance(
            preset: NotchColorPreset(rawValue: surfacePresetRaw) ?? .oledBlack,
            customHex: surfaceCustomHex,
            transparency: surfaceTransparency
        )
    }

    private var detectedMeetingPlatform: MeetingCallPlatform? {
        feed.detectedMeetingPlatform
    }

    /// The closed chips only fade: blur or scale on a 32pt strip reads as a jump.
    private static let closedFade = AnyTransition.opacity

    /// The scheme the notch's own content is drawn in.
    ///
    /// Not the app's appearance: the notch paints its plate itself, and every stored preset is black
    /// or near-black (`NotchColorPreset.baseHex`), as is the liquid skin — so in Light appearance
    /// `.primary`/`.secondary` inside the open panel resolved to black on black (`NotchMusicPanel`,
    /// `NotchMeetingControlBar`, `NotchAIPageView`). The plate decides, with the same luminance test
    /// used elsewhere for artwork: only a pale custom plate flips the content back to dark ink.
    /// Phase 1.3a: the surface's read-only self-description. Every routing decision below reads this
    /// instead of the skin, so a preset cannot drift from the registry that describes it.
    private var environment: NotchEnvironmentSnapshot {
        NotchEnvironmentSnapshot(
            skin: model.skin,
            isExpanded: model.isExpanded,
            activePage: model.activePage,
            hasHardwareNotch: metrics.hasHardwareNotch,
            closedSize: model.closedSize,
            openSize: model.openSize,
            reduceMotion: reduceMotion,
            isSurfaceVisible: model.isSurfaceVisible
        )
    }

    private var plateContentScheme: ColorScheme {
        guard !environment.forcesDarkInk else { return .dark }
        let plate = resolvedPlate.baseColor
        let luminance = 0.2126 * plate.r + 0.7152 * plate.g + 0.0722 * plate.b
        return luminance > 0.55 ? .light : .dark
    }

    private var resolvedPlate: ResolvedNotchSurface {
        surfaceAppearance.effectiveAppearance(
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            reduceTransparency: reduceTransparency,
            increaseContrast: contrast == .increased
        )
    }

    private var fixedLightInkPlate: ResolvedNotchSurface? {
        guard !metrics.hasHardwareNotch, !ProcessInfo.processInfo.isLowPowerModeEnabled,
              surfaceAppearance.preset != .oledBlack || surfaceAppearance.clampedTransparency > 0 else { return nil }
        return surfaceAppearance.fixedLightInkSurface(
            reduceTransparency: reduceTransparency,
            increaseContrast: contrast == .increased
        )
    }

    var body: some View {
        notchContent
            .environment(\.colorScheme, plateContentScheme)
            .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $model.isDropTargeted) { _ in
                model.stageDraggedItems()
            }
            .onChange(of: model.isDropTargeted) { _, targeted in
                let autoOpen = UserDefaults.standard.object(forKey: ShelfPolicy.notchAutoOpenOnDragKey) as? Bool ?? true
                if targeted, autoOpen { model.requestShelf() }
            }
    }

    @ViewBuilder
    private var notchContent: some View {
        // Plan 1.2/1.3a: the renderer comes from the capability descriptor surfaced by the snapshot.
        let route = environment.route
        if !environment.isSurfaceVisible {
            // Plan 1.3b: a hidden surface demands nothing, so it builds no page body and no live view.
            Color.clear
        } else if route == .funNotchShell {
            Group {
                if model.isExpanded {
                    FunNotchShellView(model: model, feed: feed, metrics: metrics, plate: fixedLightInkPlate)
                } else {
                    FunNotchClosedView(model: model, feed: feed, metrics: metrics, plate: fixedLightInkPlate)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if route == .liquidShell {
            LiquidNotchShellView(model: model, feed: feed, metrics: metrics, plate: fixedLightInkPlate)
        } else if route == .islandSurface, let bridge = model.islandBridge {
            let dockStyle = activeDockThemeStyle.tintsPlate ? activeDockThemeStyle : .obsidianDark
            let resolution = NotchTheme.resolve(
                hasHardwareNotch: metrics.hasHardwareNotch,
                tintsPlate: !metrics.hasHardwareNotch || (followDockTheme && activeDockThemeStyle.tintsPlate),
                tokens: DockThemeStyleTokens.resolve(style: dockStyle, appearance: .dark)
            )
            Color.clear.overlay(alignment: .top) {
                IslandSurfaceView(driver: bridge.driver, registry: bridge.registry, themeResolution: resolution, plate: followDockTheme && activeDockThemeStyle.tintsPlate ? nil : fixedLightInkPlate, restModel: model, restMetrics: metrics) {
                    bentoSuiteView
                }
            }
        } else {
            legacyNotchBody
        }
    }

    private var bentoSuiteView: some View {
        NotchHomeView(model: model, feed: feed, metrics: metrics, calendarEnabled: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder
    private var legacyNotchBody: some View {
        let expanded = model.isExpanded
        let activity = feed.activity
        let style = NotchOpenAnimation(rawValue: openAnimation) ?? .boring
        let calculatedLayout = NotchGeometryCalculator.calculate(
            screenBounds: CGRect(origin: .zero, size: model.openSize),
            topInset: metrics.hasHardwareNotch || attached ? max(1, model.closedSize.height) : 0,
            menuBarHeight: metrics.closedSize.height,
            closedSize: model.closedSize,
            openSize: model.openSize,
            isExpanded: expanded,
            sharpEdges: sharpEdges
        )
        // boring.notch physics: open spring (0.42 / 0.80) for organic expansion,
        // close spring (0.45 / 1.0) for critically-damped snap back into bezel.
        let spring = expanded ? style.openSpring : style.closeSpring
        let motion: Animation = reduceMotion
            ? .easeInOut(duration: NotchMotionSpec.reducedMotionDuration)
            : .spring(response: spring.response, dampingFraction: spring.dampingRatio, blendDuration: 0)
        let size = expanded ? model.openSize : model.closedSize
        let reveal = reduceMotion ? AnyTransition.opacity : style.contentTransition
        let surface = resolvedPlate
        let maskShape = NotchContinuousMaskShape(
            topCornerRadius: calculatedLayout.topCornerRadius,
            bottomCornerRadius: calculatedLayout.bottomCornerRadius,
            flaringTopEars: calculatedLayout.flaringTopEars,
            usesBoringOutline: model.skin == .boring
        )
        ZStack(alignment: .top) {
            maskShape.themedPlate(surface)
            if model.skin.usesAdaptiveDashboard, metrics.hasHardwareNotch {
                Color.black
                    .frame(height: metrics.closedSize.height)
                    .accessibilityHidden(true)
            }
            if showOutline {
                maskShape.stroke(Color.white.opacity(0.18), lineWidth: 1)
            }
            Group {
                if !expanded {
                    if isRestingWingContent {
                        NotchRestWingsView(model: model, metrics: metrics).transition(Self.closedFade)
                    } else {
                        closedContent(activity).padding(.horizontal, 14).transition(Self.closedFade)
                    }
                } else if model.event == nil {
                    if environment.preset == .compact || model.skin.usesAdaptiveDashboard {
                        NotchHomeView(model: model, feed: feed, metrics: metrics, calendarEnabled: true,
                                      layout: environment.preset == .compact || model.openSize.width < NotchCompactHome.calendarColumnMinimumWidth ? .compact : .full)
                            .transition(reveal)
                    } else {
                        let full = NotchGeometry.openSize
                        let scale = model.openSize.width / full.width
                        NotchHomeView(model: model, feed: feed, metrics: metrics, calendarEnabled: true)
                            .frame(width: full.width, height: full.height, alignment: .top)
                            .scaleEffect(scale, anchor: .top)
                            .frame(width: full.width * scale, height: full.height * scale, alignment: .top)
                            .transition(reveal)
                    }
                } else {
                    openContent(activity).padding(.horizontal, 24).transition(reveal)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(maskShape)
        .contentShape(Rectangle())
        .onTapGesture { if !expanded { model.requestOpen() } }
        .contextMenu {
            Section {
                ForEach(NotchPage.visible(teleprompter: teleprompterPage, mirror: cameraMirrorPage)) { page in
                    Button {
                        withAnimation(.spring(response: NotchMotionSpec.pageStepSpring.response, dampingFraction: NotchMotionSpec.pageStepSpring.dampingRatio)) {
                            model.goToPage(page)
                        }
                    } label: {
                        HStack {
                            Text(page.title)
                            if model.activePage.navigationPage == page {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Divider()
            Button {
                model.collapse()
            } label: {
                Text(verbatim: "Collapse Notch")
            }
            Button {
                model.openSettings()
            } label: {
                Text(verbatim: "KatiKati Settings…")
            }
        }
        .shadow(
            color: metrics.hasHardwareNotch ? .clear : Color.black.opacity(0.32),
            radius: metrics.hasHardwareNotch ? 0 : 10,
            x: 0,
            y: metrics.hasHardwareNotch ? 0 : 4
        )
        .animation(motion, value: expanded)
        .animation(motion, value: model.closedSize)
        .animation(motion, value: model.activeHUDItem?.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .colorScheme(.dark)
    }

    // MARK: Closed — glyph left of the notch, value right of it

    private var compactExternalPill: Bool {
        model.skin.usesAdaptiveDashboard && !metrics.hasHardwareNotch && !wideBar
    }

    /// NR-2/NR-3a: the resting state draws the two arbitrated wings (no HUD, wide bar or explicit off).
    /// Meeting, music, AI, downloads, smart home and timers now become wing claims instead of taking over.
    private var isRestingWingContent: Bool {
        model.activeHUDItem == nil && !wideBar && restContent != NotchRestContent.nothing.rawValue
    }

    private func closedContent(_ activity: LiveActivity) -> some View {
        if let hud = model.activeHUDItem {
            return AnyView(inlineHUDContent(hud))
        }
        if wideBar { return AnyView(NotchWideBarView(width: model.closedSize.width, height: model.closedSize.height)) }
        if let platform = detectedMeetingPlatform {
            return AnyView(
                HStack(spacing: 4) {
                    Image(systemName: platform.sfSymbol)
                        .foregroundColor(.green)
                        .font(.system(size: 11, weight: .bold))
                    Text(verbatim: platform.displayName)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Image(systemName: "waveform")
                        .foregroundColor(.green)
                        .font(.system(size: 10))
                }
            )
        }
        if activity.kind == .clock {
            return restContent == NotchRestContent.nothing.rawValue ? AnyView(Color.clear) : AnyView(NotchDockChips(metrics: metrics, compact: compactExternalPill))
        }
        if compactExternalPill {
            return AnyView(
                HStack(spacing: 7) {
                    Image(systemName: LiveIslandStyle.symbolName(for: activity.kind))
                        .foregroundStyle(LiveIslandStyle.tint(for: activity.kind))
                        .accessibilityHidden(true)
                    LiveIslandStyle.valueText(for: activity)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .monospacedDigit()
                }
                .font(.system(size: 11, weight: .semibold))
                .frame(maxHeight: metrics.closedSize.height)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(LiveIslandStyle.labelText(for: activity.kind))
                .accessibilityValue(Text(verbatim: LiveIslandStyle.valueString(for: activity) ?? ""))
            )
        }
        return AnyView(activityContent(activity))
    }

    @ViewBuilder
    private func inlineHUDContent(_ hud: NotchActivityItem) -> some View {
        if hud.id.hasPrefix("clipboard|") || hud.id.hasPrefix("clipboardPaste|")
            || hud.icon == "doc.on.clipboard" || hud.icon == "doc.on.clipboard.fill" || hud.icon == "link.badge.plus" {
            clipboardToastContent(hud)
        } else {
            let level = hud.level ?? 0
            let tint: Color = hud.id == "hud.brightness" ? .yellow : (hud.id == "hud.keyboard" ? .orange : (level <= 0 ? .secondary : .cyan))
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: hud.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tint)
                    if !metrics.hasHardwareNotch {
                        Text(verbatim: hud.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                    }
                }
                .frame(width: metrics.hasHardwareNotch ? NotchGeometry.sneakSide - 14 : nil, alignment: .leading)

                if !compactExternalPill {
                    Spacer(minLength: metrics.hasHardwareNotch ? max(0, metrics.closedSize.width - 8) : 8)
                }

                HStack(spacing: 5) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.18))
                            Capsule().fill(tint)
                                .frame(width: max(4, proxy.size.width * level))
                        }
                    }
                    .frame(width: 28, height: 4)
                    if showHUDPercentage {
                        Text(level, format: .percent.precision(.fractionLength(0)))
                            .font(.system(size: 10, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                }
                .frame(width: NotchGeometry.sneakSide - 6, alignment: .trailing)
            }
            .frame(maxHeight: metrics.closedSize.height)
        }
    }

    private func clipboardToastContent(_ hud: NotchActivityItem) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                if let appIcon = NSWorkspace.shared.frontmostApplication?.icon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .frame(width: 15, height: 15)
                        .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                } else {
                    Image(systemName: hud.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.cyan)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: hud.title)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    if let glimpse = hud.subtitle, !glimpse.isEmpty {
                        Text(verbatim: glimpse)
                            .font(.system(size: 9, weight: .regular))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: metrics.hasHardwareNotch ? NotchGeometry.sneakSide - 10 : nil, alignment: .leading)

            Spacer(minLength: metrics.hasHardwareNotch ? max(0, metrics.closedSize.width - 8) : 8)

            if let latest = ProductivityServices.shared.clipboard.history.displayOrder.first {
                Button {
                    ProductivityServices.shared.clipboard.pastePlain(latest)
                } label: {
                    Text("Paste Plain")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .frame(width: NotchGeometry.sneakSide - 8, alignment: .trailing)
            }
        }
        .frame(maxHeight: metrics.closedSize.height)
    }

    private func activityContent(_ activity: LiveActivity) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 4) {
                if let art = musicArtwork(for: activity) {
                    art.resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    MusicEqualizerBars(isActive: feed.nowPlayingState.isPlaying, tint: .white.opacity(0.85))
                        .frame(width: 16, height: 12)
                } else {
                    Image(systemName: LiveIslandStyle.symbolName(for: activity.kind))
                        .foregroundStyle(LiveIslandStyle.tint(for: activity.kind))
                }
                if let second = feed.secondaryActivity {
                    Image(systemName: LiveIslandStyle.symbolName(for: second.kind))
                        .foregroundStyle(LiveIslandStyle.tint(for: second.kind))
                }
            }
            .font(.system(size: 12, weight: .semibold))
            .frame(width: NotchGeometry.sneakSide - 14, alignment: .leading)
            Spacer(minLength: metrics.closedSize.width - 8)
            if case .music = activity.content {
                if musicBattery {
                    NotchLiveBattery().frame(width: NotchGeometry.sneakSide - 14, alignment: .trailing)   // battery stays put while music plays unless user opts out
                } else {
                    Color.clear.frame(width: NotchGeometry.sneakSide - 14)
                }
            } else if let value = LiveIslandStyle.valueText(for: activity) {
                value
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .minimumScaleFactor(0.5)
                    .truncationMode(.tail)
                    .frame(width: NotchGeometry.sneakSide - 8, alignment: .trailing)
            }
        }
        .frame(maxHeight: metrics.closedSize.height)
        .background(alignment: .leading) { musicGlow(for: activity) }
    }

    /// 50d: the artwork colour glowing behind the artwork on the left ear while music is the winning activity.
    @ViewBuilder
    private func musicGlow(for activity: LiveActivity) -> some View {
        if case .music = activity.content, let accent = ArtworkAccentCache.accent(for: feed.nowPlayingState.artworkData) {
            let style = NotchMusicGlow(rawValue: glowStyle) ?? .default
            let color = Color(red: accent.red, green: accent.green, blue: accent.blue)
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !style.isAnimated(reduceMotion: reduceMotion))) { context in
                let level = style.level(at: context.date.timeIntervalSinceReferenceDate, boost: model.glowBoost, reduceMotion: reduceMotion)
                Group {
                    if style == .edge {
                        Capsule().fill(color).frame(width: NotchGeometry.sneakSide - 12, height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom).padding(.leading, 6)
                    } else {
                        Ellipse().fill(color).frame(width: 40, height: metrics.closedSize.height * 0.9)
                            .blur(radius: 10)
                    }
                }
                .opacity(level)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // MARK: Open — event headline, or the activity with its controls

    @ViewBuilder
    private func openContent(_ activity: LiveActivity) -> some View {
        VStack(spacing: 8) {
            Spacer().frame(height: metrics.closedSize.height - 6)
            if let platform = detectedMeetingPlatform {
                NotchMeetingControlBar(call: MeetingCallState(platform: platform))
            }
            if let event = model.event {
                NotchEventCard(event: event, lifetime: NotchMotionSpec.eventLifetime) { model.event = nil }
            } else {
                HStack(spacing: 10) {
                    if let art = musicArtwork(for: activity) {
                        art.resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    } else {
                        Image(systemName: LiveIslandStyle.symbolName(for: activity.kind))
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(LiveIslandStyle.tint(for: activity.kind))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        LiveIslandStyle.labelText(for: activity.kind)
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        if let value = LiveIslandStyle.valueText(for: activity) {
                            value.font(.system(size: 15, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        }
                    }
                    Spacer()
                    if case .music = activity.content { transport }
                }
                if case .music = activity.content {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let fraction = feed.nowPlayingState.progress(at: context.date) {
                            ProgressView(value: fraction).progressViewStyle(.linear).tint(.pink)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    /// The playing app's own artwork, when the activity is music and the player handed one over.
    private func musicArtwork(for activity: LiveActivity) -> Image? {
        guard case .music = activity.content, let data = feed.nowPlayingState.artworkData, let image = NSImage(data: data) else { return nil }
        return Image(nsImage: image)
    }

    private var transport: some View {
        HStack(spacing: 16) {
            Button { feed.previousTrack() } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel(Text("Back"))
            Button { feed.togglePlayPause() } label: { Image(systemName: feed.nowPlayingState.isPlaying ? "pause.fill" : "play.fill") }
                .accessibilityLabel(feed.nowPlayingState.isPlaying ? Text("Pause") : Text("Play"))
            Button { feed.nextTrack() } label: { Image(systemName: "forward.end.fill") }
                .accessibilityLabel(Text("Forward"))
        }
        .buttonStyle(.plain)
        .font(.system(size: 14))
        .foregroundStyle(.white)
    }
}

private struct LiquidBlur: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View { content.blur(radius: amount) }
}
