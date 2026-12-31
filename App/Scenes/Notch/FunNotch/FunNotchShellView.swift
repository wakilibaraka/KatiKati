import AppKit
import SwiftUI

// FunNotch preset — the open notch: the header row KatiKati already has, then a
// composed two-row grid that swaps for a context screen (media, pre-meeting,
// focus, charging) when the situation calls for it.
//
// The grid is FunNotch's (`Sources/Core/HomeLayout.swift` in `JoshuaT1105/FunNotch`,
// GPL-3.0; see NOTICE),
// reimplemented as `FunNotchGrid` in Core so the solver, the resize clamp and the
// context priority are unit tests — not eyeballs.

struct FunNotchShellView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var feed: LiveActivityFeed
    let metrics: NotchMetrics
    var plate: ResolvedNotchSurface? = nil
    /// Snapshot/probe seam: when set, the context rules read this instead of the live
    /// services, so one pass can draw every context. `nil` in the app.
    var contextStateOverride: FunNotchContextState? = nil

    @AppStorage(FunNotchLayoutStore.gridKey) private var gridRaw = ""
    @AppStorage(FunNotchLayoutStore.contextKey) private var contextRaw = ""
    @AppStorage(FunNotchLayoutStore.contextEnabledKey) private var contextSwitching = false
    @AppStorage(FunNotchScreenshotCatcher.enabledKey) private var catchScreenshots = false

    @ObservedObject private var telemetry = DockTelemetryFeed.shared
    @ObservedObject private var calendar = ProductivityServices.shared.calendar
    @ObservedObject private var focus = ProductivityServices.shared.focus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var contexts: [FunNotchLayoutCase: FunNotchGrid] {
        FunNotchLayoutStore.decodeContexts(contextRaw)
    }

    private var contextState: FunNotchContextState {
        if let forced = Self.forcedContextState() { return forced }
        return contextStateOverride ?? liveContextState
    }

    /// `DOCK_FUNNOTCH_CONTEXT`: the *facts* for one situation, not the answer. The resolver and its
    /// priority order still choose the case, exactly as they do for the live services.
    private static func forcedContextState() -> FunNotchContextState? {
        guard let raw = DebugSwitch.funNotchContext.value(), !raw.isEmpty else { return nil }
        let now = Date()
        var state = FunNotchContextState()
        state.now = now
        switch FunNotchLayoutCase(rawValue: raw) {
        case .meetingSoon?:
            state.nextMeetingStart = now.addingTimeInterval(5 * 60)
            state.nextMeetingEnd = now.addingTimeInterval(25 * 60)
        case .mediaPlaying?: state.isPlaying = true
        case .focusActive?: state.isFocusActive = true
        case .charging?: state.isCharging = true
        case .standard?: return state   // idle facts: the resolver lands on `.standard`
        case nil: return nil
        }
        return state
    }

    private var liveContextState: FunNotchContextState {
        let next = calendar.upcoming.first { $0.link != nil }
        return FunNotchContextState(
            isPlaying: !(feed.nowPlayingState.title ?? "").isEmpty,
            isCharging: telemetry.state.batteryCharging,
            isFocusActive: focus.model.isRunning,
            nextMeetingStart: next?.start,
            nextMeetingEnd: next?.end,
            now: Date()
        )
    }

    private var activeCase: FunNotchLayoutCase {
        guard contextSwitching else { return .standard }
        return FunNotchContextResolver.active(state: contextState, customised: Set(contexts.keys))
    }

    private var grid: FunNotchGrid {
        if let custom = contexts[activeCase] { return custom }
        return gridRaw.isEmpty ? .default : FunNotchGrid(encoded: gridRaw)
    }

    @AppStorage(NotchWidgetPages.defaultsKey) private var widgetPagesRaw = ""

    var body: some View {
        ZStack {
            let shape = NotchContinuousMaskShape(
                topCornerRadius: NotchDesignSpec.openCornerRadii.topFlaring,
                bottomCornerRadius: NotchDesignSpec.openCornerRadii.bottomSquircle,
                flaringTopEars: metrics.hasHardwareNotch
            )
            if let plate {
                shape.themedPlate(plate)
            } else {
                shape.fill(FunNotchTheme.matteBlack)
            }

            if model.activePage == .home {
                VStack(spacing: 0) {
                    FunNotchHeader(model: model, metrics: metrics)
                        .zIndex(1)
                    if let pages = NotchWidgetPages.decode(widgetPagesRaw), pages.home != nil {
                        NotchWidgetPageBody(pages: pages, feed: feed, onNavigate: model.goToPage)
                            .padding(.top, 4)
                    } else {
                        if contextSwitching, activeCase != .standard { contextChip }
                        gridBody.padding(.top, 4)
                    }
                }
                // The shape's flaring ears inset its body by `topFlaring` on each side, so the
                // content keeps that plus the grid padding — inside the black, never on the
                // transparent corner. The shape itself fills the panel.
                .padding(.horizontal, NotchDesignSpec.openCornerRadii.topFlaring + 6)
                // The header rides the ears, right under the screen edge, instead of sitting a row lower.
                .padding(.top, 2)
                .padding(.bottom, NotchDesignSpec.gridPadding.bottom)
            } else {
                // A tile or page icon that opens a page gets the real page: the grid is the home
                // surface, not the only surface. `NotchHomeView` draws the bodies, its own header
                // is off so the preset keeps this one (and the ears keep their roster).
                VStack(spacing: 0) {
                    FunNotchHeader(model: model, metrics: metrics)
                    NotchHomeView(model: model, feed: feed, metrics: metrics,
                                  calendarEnabled: true, showsHeader: false,
                                  surface: plate ?? NotchSurfaceAppearance().effectiveAppearance(isLowPowerMode: false))
                }
                .padding(.horizontal, NotchDesignSpec.openCornerRadii.topFlaring + 6)
                .padding(.top, 2)
            }
        }
        .onAppear {
            telemetry.retain()
            FunNotchScreenshotCatcher.shared.onCapture = { [weak model] url in
                model?.shelfStore?.stash(paths: [url.path])
            }
            FunNotchScreenshotCatcher.shared.setEnabled(catchScreenshots)
        }
        .onDisappear {
            telemetry.release()
            FunNotchScreenshotCatcher.shared.stop()
        }
        .onChange(of: catchScreenshots) { _, enabled in
            FunNotchScreenshotCatcher.shared.setEnabled(enabled)
        }
    }

    private var contextChip: some View {
        HStack(spacing: 4) {
            Image(systemName: activeCase.symbol).font(.system(size: 8, weight: .bold))
            Text(verbatim: activeCase.title).font(FunNotchTheme.label(9, weight: .semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white.opacity(0.5))
        .padding(.leading, 2)
        .padding(.top, 2)
        .transition(.opacity)
    }

    private var gridBody: some View {
        GeometryReader { geo in
            VStack(spacing: FunNotchTheme.rowSpacing) {
                ForEach(0..<2, id: \.self) { row in
                    rowView(row, width: geo.size.width)
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: Int, width: CGFloat) -> some View {
        let tiles = grid.tiles(inRow: row)
        let widths = FunNotchGrid.widths(
            forRow: tiles,
            available: max(0, width - FunNotchTheme.spacing * CGFloat(max(tiles.count - 1, 0)))
        )
        if !tiles.isEmpty {
            HStack(spacing: FunNotchTheme.spacing) {
                ForEach(tiles) { tile in
                    tileView(tile)
                        .frame(width: widths.first { $0.id == tile.id }?.width ?? 0)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .clipped()
        }
    }

    private func tileView(_ tile: FunNotchTile) -> some View {
        FunNotchTileContent(kind: tile.kind,
                            feed: feed,
                            isDropTargeted: model.isDropTargeted,
                            onNavigate: { page in model.goToPage(page) },
                            appPath: tile.appPath,
                            onChooseApp: { chooseApp(for: tile) })
        .contextMenu {
            Button { resize(tile, by: 1) } label: { Text(verbatim: String(localized: "Wider")) }
            Button { resize(tile, by: -1) } label: { Text(verbatim: String(localized: "Narrower")) }
            Divider()
            Button { commit(grid.removing(tileID: tile.id)) } label: { Text(verbatim: String(localized: "Remove")) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: tile.kind.title))
    }

    /// Only reachable from an `.openApp` tile that has no app yet: ask once, remember in the grid.
    private func chooseApp(for tile: FunNotchTile) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        commit(grid.settingAppPath(tileID: tile.id, path: url.path))
    }

    private func resize(_ tile: FunNotchTile, by delta: Int) {
        commit(grid.resized(tileID: tile.id, toSpan: tile.span + delta))
    }

    /// A context screen owns its own grid; the default screen owns the stored one.
    private func commit(_ next: FunNotchGrid) {
        if let custom = contexts[activeCase], custom != next {
            var all = contexts
            all[activeCase] = next
            contextRaw = FunNotchLayoutStore.encode(contexts: all)
        } else {
            gridRaw = next.encoded
        }
    }
}

/// The FunNotch header: the page roster split evenly around the camera housing, with the settings
/// gear on the right. It replaces the shared header for this preset only — the volume slider is
/// gone (the volume lives on the shell's own surfaces `controlCenterPanel`), the second half of the
/// pages now uses that space, and the row sits against the screen edge instead of a row lower.
private struct FunNotchHeader: View {
    @ObservedObject var model: NotchModel
    let metrics: NotchMetrics
    @AppStorage(CameraMirrorService.enabledKey) private var cameraMirrorPage = true
    @AppStorage(NotchPageLayout.defaultsKey) private var pageLayoutRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Teleprompter is part of this preset whatever the global page switch says, so the roster is
    /// the same on a fresh profile as on this one — no hidden runtime toggle holds it up. The page
    /// order the user set and any page they hid still apply, and the other skins keep their own
    /// `visible(teleprompter:)` behaviour because this is the FunNotch header only.
    private var pages: [NotchPage] {
        NotchPage.visible(teleprompter: true,
                          mirror: cameraMirrorPage,
                          layout: NotchPageLayout(raw: pageLayoutRaw))
    }

    /// An odd count gives the extra icon to the left, so the two ears differ by one at most.
    private var split: Int { (pages.count + 1) / 2 }

    var body: some View {
        HStack(spacing: 0) {
            icons(Array(pages.prefix(split)))
                .frame(maxWidth: .infinity, alignment: .leading)
            if metrics.hasHardwareNotch {
                Color.clear
                    .frame(width: metrics.closedSize.width)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 2) {
                icons(Array(pages.dropFirst(split)))
                gear
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 24)
        .foregroundStyle(.white)
        .onAppear(perform: applyPageDemoIfRequested)
    }

    /// `DOCK_NOTCH_PAGE=<raw>`: the icon's own action, so the state it produces is the state a
    /// click produces. Only a trace lever; with the variable unset this does nothing.
    private func applyPageDemoIfRequested() {
        guard let raw = DebugSwitch.funNotchPage.value(), let value = Int(raw),
              let page = NotchPage(rawValue: value), page != model.activePage else { return }
        // After the panel's own opening page has settled, so the trace page wins.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { select(page) }
    }

    private func icons(_ list: [NotchPage]) -> some View {
        HStack(spacing: 2) {
            ForEach(list) { tab($0) }
        }
    }

    private func tab(_ page: NotchPage) -> some View {
        let selected = model.activePage.navigationPage == page
        return Button { select(page) } label: {
            Image(systemName: page.symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Capsule().fill(Color.white.opacity(selected ? 0.16 : 0)))
                .foregroundStyle(selected ? .white : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: page.title))
        .help(Text(verbatim: page.title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func select(_ page: NotchPage) {
        let spring = NotchMotionSpec.pageStepSpring
        withAnimation(reduceMotion ? .easeOut(duration: 0.15)
                                   : .spring(response: spring.response, dampingFraction: spring.dampingRatio)) {
            model.goToPage(page)
        }
    }

    private var gear: some View {
        Button { model.collapse(); model.openSettings() } label: {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 10, weight: .semibold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: "KatiKati Settings"))
    }
}
