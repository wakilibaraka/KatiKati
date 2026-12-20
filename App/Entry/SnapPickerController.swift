import AppKit
import SwiftUI

/// SN-2: snApp — a small glass grid of window layouts. The panel never activates, so the app the user
/// was working in stays frontmost and `WindowSnapService.apply` lands on *its* focused window, not on
/// KatiKati. Keys: ←/→ move, ↑/↓ jump a row, 1–9 and 0 pick a card, Return applies, Esc closes.
@MainActor
final class SnapPickerModel: ObservableObject {
    let presets = SnapLayoutCatalog.presets
    @Published private(set) var selected: Int?
    @Published private(set) var selectedZone: SnapPosition?
    /// AT-7: the zone under the pointer, so the picker can show where the window will land.
    @Published private(set) var hoveredZone: SnapPosition?
    private var selectedAreaIndex: Int?

    /// Flattened list of every individual shape across all cards so the arrow keys reach all zones.
    private var allAreas: [(presetIndex: Int, zone: SnapPosition)] {
        presets.enumerated().flatMap { presetIndex, preset in
            preset.areas.map { (presetIndex, $0.zone) }
        }
    }

    var onPick: ((SnapPosition) -> Void)?
    var onDismiss: (() -> Void)?
    var onHover: ((SnapPosition?) -> Void)?

    func hover(_ zone: SnapPosition?) {
        guard zone != hoveredZone else { return }
        hoveredZone = zone
        onHover?(zone)
    }

    /// Digit key codes, 1…9 and 0, in order (AT-7 added the vertical pair and the named sizes, the
    /// Loop-parity rows took the catalog past eight cards).
    fileprivate static let digitCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25, 29]

    /// A fresh open starts with nothing picked, so Return cannot fire a stale card.
    func reset(remembered: SnapPosition? = nil) {
        selected = nil
        selectedZone = nil
        selectedAreaIndex = nil
        hover(nil)
        if let remembered { selectRemembered(remembered) }
    }

    /// Preselects the zone the frontmost app was last snapped to. A zone that no card offers is
    /// ignored, so the picker still opens with nothing picked.
    func selectRemembered(_ zone: SnapPosition) {
        guard let index = allAreas.firstIndex(where: { $0.zone == zone }) else { return }
        selectedAreaIndex = index
        selected = allAreas[index].presetIndex
        selectedZone = zone
    }

    func move(by step: Int) {
        let zones = allAreas
        guard !zones.isEmpty else { return }
        let next = (selectedAreaIndex ?? (step > 0 ? -1 : 0)) + step
        let clamped = min(max(next, 0), zones.count - 1)
        selectedAreaIndex = clamped
        selected = zones[clamped].presetIndex
        selectedZone = zones[clamped].zone
    }

    /// ↑/↓: a whole row of cards. The same shape inside the target card stays selected when it has
    /// one, so a half-window on card 1 stays the matching half on card 5 instead of jumping to a
    /// different shape. Without a selection this starts at the first card, like ←/→.
    func moveByRow(_ step: Int) {
        guard let zone = selectedZone,
              let current = allAreas.firstIndex(where: { $0.zone == zone }) else {
            move(by: step > 0 ? 1 : -1)
            return
        }
        let currentCard = allAreas[current].presetIndex
        let areaIndex = presets[currentCard].areas.firstIndex { $0.zone == zone } ?? 0
        let targetCard = min(max(currentCard + step * SnapPanelHeader.columns, 0), presets.count - 1)
        let areas = presets[targetCard].areas
        guard !areas.isEmpty else { return }
        let targetArea = areas.indices.contains(areaIndex) ? areas[areaIndex] : areas[0]
        selected = targetCard
        selectedZone = targetArea.zone
        selectedAreaIndex = allAreas.firstIndex { $0.presetIndex == targetCard && $0.zone == targetArea.zone }
    }

    func commit() {
        if let zone = selectedZone {
            pick(zone: zone)
            return
        }
        guard let selected, presets.indices.contains(selected) else { return }
        pick(selected)
    }

    func pick(_ index: Int) {
        guard presets.indices.contains(index), let zone = presets[index].areas.first?.zone else { return }
        selected = index
        selectedZone = zone
        selectedAreaIndex = allAreas.firstIndex(where: { $0.presetIndex == index && $0.zone == zone })
        onDismiss?()
        onPick?(zone)
    }

    func pick(zone: SnapPosition) {
        if let areaIdx = allAreas.firstIndex(where: { $0.zone == zone }) {
            selectedAreaIndex = areaIdx
            selected = allAreas[areaIdx].presetIndex
        }
        selectedZone = zone
        onDismiss?()
        onPick?(zone)
    }

    /// Returns `true` when the key was ours; the panel swallows only those.
    func handle(keyCode: UInt16) -> Bool {
        switch keyCode {
        case 53: onDismiss?(); return true                 // esc
        case 123: move(by: -1); return true                // ←
        case 124: move(by: 1); return true                 // →
        case 126: moveByRow(-1); return true               // ↑
        case 125: moveByRow(1); return true                // ↓
        case 36, 76: commit(); return true                 // return / enter
        default:
            guard let digit = Self.digitCodes.firstIndex(of: keyCode), digit < presets.count else { return false }
            pick(digit)
            return true
        }
    }
}

/// A borderless panel that can take keys without activating the app — the picker has to answer Esc and
/// the arrows while the user's editor still owns the keyboard *focus ring*, not the app activation.
final class SnapPickerPanel: NSPanel {
    var onKeyCode: ((UInt16) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        guard onKeyCode?(event.keyCode) == true else {
            super.keyDown(with: event)
            return
        }
    }
}

@MainActor
final class SnapPickerController: NSObject, NSWindowDelegate {
    static let shared = SnapPickerController()

    private let model = SnapPickerModel()
    private var panel: SnapPickerPanel?
    /// `AnyView`: the root carries the Hub's theme in its environment, so its concrete type is no
    /// longer `SnapPickerView`.
    private var hosting: NSHostingView<AnyView>?
    /// AT-7: a click-through ghost of the target frame, so a card is a picture of the result rather
    /// than a guess. Removed whenever the picker closes.
    private var ghostPanel: NSPanel?
    /// The app whose focused window the picker will snap; its last zone is preselected.
    private var targetBundleID: String?

    private override init() {
        super.init()
        model.onDismiss = { [weak self] in self?.dismiss() }
        // The picker applies through the same service the dock and the hot keys use, so a zone means the
        // same frame however it was chosen. The zone is also remembered for the frontmost app.
        model.onPick = { [weak self] zone in
            guard let self else { return }
            SnapZoneMemory.remember(zone, forBundleID: self.targetBundleID)
            WindowSnapService.apply(zone)
        }
        model.onHover = { [weak self] zone in self?.showGhost(zone) }
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    /// Shows the grid at the configured placement (AT-7), clamped to the screen under the pointer or
    /// the anchor. Density and placement are read on every open, so a Settings change applies live.
    /// `themeStyle` comes from the surface that opened the picker (the Hub's own theme), so the plate
    /// matches its neighbour; the socket and shake entries use the default `.auto`.
    func present(anchor: CGRect? = nil, themeStyle: DockThemeStyle = .auto) {
        let panel = ensurePanel()
        targetBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        model.reset(remembered: SnapZoneMemory.zone(forBundleID: targetBundleID))

        let pointer = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(anchor?.origin ?? pointer) })
                ?? NSScreen.main else { return }
        let placement = SnapPanelPlacement.current()
        let density = SnapGridDensity.current()
        hosting?.rootView = AnyView(SnapPickerView(model: model, density: density,
                                                  isFullScreen: placement == .fullScreen)
            .environment(\.dockThemeStyle, themeStyle))
        // Pure metrics, not `hosting.fittingSize`: the root was replaced one line ago and SwiftUI
        // has not laid it out yet, so a density change would size the window from the old card.
        var size = density.panelSize(cardCount: model.presets.count)
        if placement == .fullScreen {
            let visible = screen.visibleFrame
            size = CGSize(width: max(size.width, visible.width - 48),
                          height: max(size.height, visible.height - 48))
        }
        let frame = SnapPanelGeometry.frame(
            placement: placement,
            panelSize: size,
            pointer: pointer,
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            anchor: anchor,
            notchInset: screen.safeAreaInsets.top,
            menuBarHeight: screen.frame.maxY - screen.visibleFrame.maxY
        )
        panel.setFrame(frame, display: true)
        hosting?.setFrameSize(size)
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        panel?.orderOut(nil)
        ghostPanel?.orderOut(nil)
    }

    /// AT-7: draws the target zone on the display under the pointer while a card is hovered.
    private func showGhost(_ zone: SnapPosition?) {
        guard let zone, isVisible,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else {
            ghostPanel?.orderOut(nil)
            return
        }
        let panel = ensureGhostPanel()
        let frame = zone.frame(in: WindowSnapService.workArea(of: screen), gaps: SnapGaps.current())
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    private func ensureGhostPanel() -> NSPanel {
        if let ghostPanel { return ghostPanel }
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        let view = NSView()
        view.wantsLayer = true
        view.layer?.borderColor = NSColor.controlAccentColor.cgColor
        view.layer?.borderWidth = 1.5
        view.layer?.cornerRadius = 8
        view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.08).cgColor
        panel.contentView = view
        ghostPanel = panel
        return panel
    }

    private func ensurePanel() -> SnapPickerPanel {
        if let panel { return panel }

        let density = SnapGridDensity.current()
        let size = density.panelSize(cardCount: model.presets.count)
        let hosting = NSHostingView(rootView: AnyView(SnapPickerView(model: model, density: density)
            .environment(\.dockThemeStyle, .auto)))
        hosting.setFrameSize(size)
        let panel = SnapPickerPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.contentView = hosting
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        // The picker is the one elevated panel that must take clicks: its cards are the UI.
        // INPUT-HYGIENE: INTERACTIVE
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.onKeyCode = { [weak self] code in self?.model.handle(keyCode: code) ?? false }
        self.panel = panel
        self.hosting = hosting
        return panel
    }

    /// A click anywhere else is a dismissal, not a stray pick.
    func windowDidResignKey(_ notification: Notification) {
        dismiss()
    }
}

/// The picker's plate: the system popover material, the same one the menu-bar Hub draws on.
private struct SnapPickerPlate: NSViewRepresentable {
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

/// Scales the shape under the pointer on mouse-down, not on mouse-up: the press has to feel like it
/// landed before the click resolves (Designing Fluid Interfaces: respond on touch-down).
private struct SnapShapeButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.14, dampingFraction: 0.7),
                       value: configuration.isPressed)
    }
}

struct SnapPickerView: View {
    @ObservedObject var model: SnapPickerModel
    /// AT-7: cards resize with the density setting; the keyboard model does not change.
    var density: SnapGridDensity = .regular
    var isFullScreen = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dockThemeStyle) private var dockThemeStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var ink: Color { scheme == .dark ? .white : .black }
    private var fill: Color { ink.opacity(scheme == .dark ? 0.10 : 0.06) }
    private var stroke: Color { ink.opacity(scheme == .dark ? 0.16 : 0.10) }
    private var accent: Color { .accentColor }
    private var theme: DockThemeTokens { .resolved(for: scheme, style: dockThemeStyle) }
    private var stateAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)
    }

    var body: some View {
        VStack(spacing: SnapPanelHeader.gap) {
            header
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: density.spacing), count: density.columns),
                spacing: density.spacing
            ) {
                ForEach(Array(model.presets.enumerated()), id: \.offset) { index, preset in
                    card(index, preset)
                }
            }
            .frame(width: density.gridSize(cardCount: model.presets.count).width)
        }
        // One natural-width group: the title measures with the cards instead of with the plate, so the
        // full-screen plate has something to centre as a whole. Every other placement is already this
        // wide, so the frame is a no-op there.
        .frame(width: density.gridSize(cardCount: model.presets.count).width)
        .padding(density.padding)
        .frame(maxWidth: isFullScreen ? .infinity : nil, maxHeight: isFullScreen ? .infinity : nil)
        .background {
            // The same popover material the Hub and every other floating popover use. A local
            // `NSVisualEffectView` keeps this file self-contained (the test target compiles it too,
            // without the dock's glass layer).
            ZStack {
                SnapPickerPlate()
                    .clipShape(RoundedRectangle(cornerRadius: DockShape.panelCornerRadius, style: .continuous))
                // A full-screen plate is also the backdrop, so its empty area dismisses like a click
                // outside the panel does at every other placement. The layer sits behind the cards,
                // so a card always wins the hit test and this only sees clicks the grid did not take.
                if isFullScreen {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.onDismiss?() }
                }
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: DockShape.panelCornerRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [theme.panelRimTop.color, theme.panelRimBottom.color],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: max(1, theme.panelRimLineWidth)
                )
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(SnapPanelHeader.titleKey)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ink.opacity(0.7))
            Spacer(minLength: 8)
        }
        .frame(height: SnapPanelHeader.height)
        .padding(.horizontal, 2)
    }

    private func card(_ index: Int, _ preset: SnapLayoutPreset) -> some View {
        let ownsSelection = model.selected == index
        let isHovered = preset.zones.contains { $0 == model.hoveredZone }
        return VStack(alignment: .leading, spacing: density.captionGap) {
            stage(of: preset, selected: ownsSelection)
                .frame(width: density.previewSize.width, height: density.previewSize.height)
            caption(index, preset, highlighted: ownsSelection)
                .frame(width: density.previewSize.width, height: density.captionHeight)
        }
        .padding(density.cardPadding)
        .frame(width: density.cardSize.width, height: density.cardSize.height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: SnapPanelHeader.cardCornerRadius, style: .continuous)
            .fill(fill))
        .overlay(RoundedRectangle(cornerRadius: SnapPanelHeader.cardCornerRadius, style: .continuous)
            .strokeBorder(ownsSelection ? accent.opacity(0.55) : (isHovered ? accent.opacity(0.20) : stroke),
                          lineWidth: ownsSelection ? 1.5 : 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(SnapLayoutCatalog.titleKey(for: preset)))
        .animation(stateAnimation, value: model.selectedZone)
        .animation(stateAnimation, value: model.hoveredZone)
    }

    private func caption(_ index: Int, _ preset: SnapLayoutPreset, highlighted: Bool) -> some View {
        HStack(spacing: density.captionNumberGap) {
            Text(SnapLayoutCatalog.titleKey(for: preset))
                .font(.system(size: density.captionFontSize, weight: .medium))
                .tracking(density.captionTracking)
                .foregroundStyle(ink.opacity(0.82))
                .lineLimit(1)
                // A safety net for longer translations, not the mechanism: at the base locale every
                // title already fits the measure this frame hands it.
                .minimumScaleFactor(0.9)
                .frame(width: density.captionLabelWidth, alignment: .leading)
            if SnapPickerModel.digitCodes.indices.contains(index) {
                number(index, highlighted: highlighted)
            }
        }
        .frame(width: density.previewSize.width, height: density.captionHeight, alignment: .leading)
    }

    /// The 1–9 and 0 key hints. A keycap badge where the row has room; at compact the same figure without
    /// the badge, so the title keeps its full measure and nothing has to be cut off.
    @ViewBuilder private func number(_ index: Int, highlighted: Bool) -> some View {
        if density.captionShowsKeycapBadge {
            Text(verbatim: "\((index + 1) % 10)")
                .font(.system(size: density.captionNumberFontSize, weight: .semibold, design: .rounded))
                .foregroundStyle(highlighted ? Color.white : ink.opacity(0.55))
                .frame(width: density.captionNumberWidth, height: SnapPanelHeader.keycapSize)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(highlighted ? accent : ink.opacity(0.06)))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(highlighted ? accent : ink.opacity(0.08), lineWidth: 1))
        } else {
            Text(verbatim: "\((index + 1) % 10)")
                .font(.system(size: density.captionNumberFontSize, weight: .semibold, design: .rounded))
                .foregroundStyle(highlighted ? accent : ink.opacity(0.45))
                .frame(width: density.captionNumberWidth, height: density.captionHeight,
                       alignment: .trailing)
        }
    }

    /// The quiet well the schematic sits in. Its size comes from `previewSize`, so the caption below
    /// it can never be pushed outside the card.
    private func stage(of preset: SnapLayoutPreset, selected: Bool) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(Array(preset.areas.enumerated()), id: \.offset) { _, area in
                    shape(area, in: geo.size, selected: selected && model.selectedZone == area.zone)
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: SnapPanelHeader.stageCornerRadius, style: .continuous)
            .fill(ink.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: SnapPanelHeader.stageCornerRadius, style: .continuous)
            .strokeBorder(ink.opacity(0.06), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: SnapPanelHeader.stageCornerRadius, style: .continuous))
    }

    /// Draws each selectable area inside the stage as its own button so every half, quarter, third,
    /// ⅔ band and maximize zone is individually clickable and keyboard-selectable. Hover lights the
    /// shape; the card rim only brightens enough to say "this card is under the pointer".
    private func shape(_ area: SnapLayoutPreset.Area, in size: CGSize, selected isSelected: Bool) -> some View {
        let cell = SnapStageRect.cell(unit: area.unit, in: size)
        let track = SnapStageRect.shapeRect(unit: area.unit, in: size, inset: SnapPanelHeader.shapeInset)
        let band = SnapStageRect.shapeRect(unit: area.displayUnit, in: size, inset: SnapPanelHeader.shapeInset)
        let isHovered = model.hoveredZone == area.zone
        let active = isSelected || isHovered
        let bandFrame = CGRect(x: band.minX - cell.minX, y: band.minY - cell.minY,
                               width: band.width, height: band.height)
        let trackFrame = CGRect(x: track.minX - cell.minX, y: track.minY - cell.minY,
                                width: track.width, height: track.height)
        return Button { model.pick(zone: area.zone) } label: {
            ZStack(alignment: .topLeading) {
                if area.showsTrack {
                    RoundedRectangle(cornerRadius: SnapPanelHeader.shapeCornerRadius, style: .continuous)
                        .fill(ink.opacity(0.04))
                        .frame(width: trackFrame.width, height: trackFrame.height)
                        .offset(x: trackFrame.minX, y: trackFrame.minY)
                }
                RoundedRectangle(cornerRadius: SnapPanelHeader.shapeCornerRadius, style: .continuous)
                    .fill(active ? accent.opacity(isSelected ? 0.55 : 0.35)
                                 : ink.opacity(SnapPanelHeader.shapeDefaultOpacity))
                    .overlay(RoundedRectangle(cornerRadius: SnapPanelHeader.shapeCornerRadius, style: .continuous)
                        .strokeBorder(active ? accent : Color.clear, lineWidth: 1.25))
                    .frame(width: bandFrame.width, height: bandFrame.height)
                    .offset(x: bandFrame.minX, y: bandFrame.minY)
            }
            .frame(width: cell.width, height: cell.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(SnapShapeButtonStyle(reduceMotion: reduceMotion))
        .onHover { inside in
            if inside { model.hover(area.zone) }
            else if model.hoveredZone == area.zone { model.hover(nil) }
        }
        .accessibilityLabel(Text(area.zone.localizedTitle))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .offset(x: cell.minX, y: cell.minY)
    }
}
