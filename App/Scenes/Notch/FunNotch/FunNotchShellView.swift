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

    var body: some View {
        ZStack {
            NotchContinuousMaskShape(
                topCornerRadius: NotchDesignSpec.openCornerRadii.topFlaring,
                bottomCornerRadius: NotchDesignSpec.openCornerRadii.bottomSquircle,
                flaringTopEars: metrics.hasHardwareNotch
            )
            .fill(FunNotchTheme.matteBlack)

            VStack(spacing: 0) {
                NotchHeaderView(model: model, metrics: metrics)
                    .zIndex(1)
                if contextSwitching, activeCase != .standard {
                    contextChip
                }
                gridBody
                    .padding(.top, 4)
            }
            // The shape's flaring ears inset its body by `topFlaring` on each side, so the
            // content keeps that plus the grid padding — inside the black, never on the
            // transparent corner. The shape itself fills the panel.
            .padding(.horizontal, NotchDesignSpec.openCornerRadii.topFlaring + 6)
            .padding(.top, NotchDesignSpec.openCornerRadii.topFlaring - 4)
            .padding(.bottom, NotchDesignSpec.gridPadding.bottom)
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
                            isDropTargeted: model.isDropTargeted) { page in
            model.goToPage(page)
        }
        .contextMenu {
            Button { resize(tile, by: 1) } label: { Text(verbatim: String(localized: "Wider")) }
            Button { resize(tile, by: -1) } label: { Text(verbatim: String(localized: "Narrower")) }
            Divider()
            Button { commit(grid.removing(tileID: tile.id)) } label: { Text(verbatim: String(localized: "Remove")) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: tile.kind.title))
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
