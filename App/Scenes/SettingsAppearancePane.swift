import AppKit
import SwiftUI

// Phase 6 Appearance tab: the Phase-4 theme presets (`com.katikati.theme.material`).
// Light/dark itself stays on General › Appearance
// (`appearanceMode`) — this page never duplicates that control.
//
// Phase 12 (2026-10-15): renders through `SettingsCard`/`SettingsRow` only, and only cards — the
// page margin comes from `SettingsWindowContent` through `SettingsPane` (`Docs/SETTINGS.md` rule 1),
// instead of this file cancelling an embedded pane's own margin with a negative padding.

struct SettingsAppearancePane: View {
    @ObservedObject var store: AppSettingsStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredThemeToken: String?

    private static let defaultCustom = DockThemeStyle.customRGBA(r: 0.23, g: 0.43, b: 0.65, a: 0.7)

    private var choices: [DockThemeStyle] {
        let custom: DockThemeStyle
        if case .customRGBA = store.themeMaterial { custom = store.themeMaterial } else { custom = Self.defaultCustom }
        return [.auto] + DockThemeStyle.presets + [custom]
    }

    var body: some View {
        Group {
            // Phase 12: preview, layout mode and size live here, as their own cards.
            SettingsCard(
                Text("Theme"),
                // Rule 8: the swatches are previews, and they say so. It used to be a two-line
                // paragraph under the grid, which rule 4 does not allow on a card either.
                note: Text("Swatches show the dock plate's tint; Auto follows light and dark, set in General.")
            ) {
                // 48 pt of minimum width, not 55: the swatch draws 48 wide and the cell owes it 4 pt
                // of padding each side, so a 55 pt cell is 62 pt of ink and only twelve of thirteen
                // swatches fit — the thirteenth wrapped to a second row (~55 pt the page does not
                // have). Same control, same preview, same names.
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 8)], spacing: 10) {
                    ForEach(choices, id: \.token) { style in
                        themeCard(style)
                    }
                }
                if case let .customRGBA(r, g, b, a) = store.themeMaterial {
                    customControls(r: r, g: g, b: b, a: a)
                }
                SettingsDivider()
                SettingsToggleRow(
                    Text("Follow Dock Theme"),
                    isOn: Binding(get: { store.followDockTheme }, set: store.setFollowDockTheme),
                    note: Text("Applies the dock's glass material and tint across Side Deck, Edge Bars, Notch, and Launcher.")
                )
                // 12f. Only a pinned preset tints the plate, so on Auto / System these two would be
                // controls that visibly do nothing — they appear with the theme that has a tint.
                if store.themeMaterial.tintsPlate {
                    SettingsDivider()
                    // The two plate knobs share a line (2026-10-18): both are label + track +
                    // readout, which fits half the card, and with them stacked the page ran past
                    // the window whenever a tinted theme was pinned.
                    SettingsSliderRow(
                        Text("Vibrancy"),
                        value: store.themeVibrancy,
                        range: DockThemeStyle.vibrancyRange,
                        step: 0.05,
                        valueText: "\(Int((store.themeVibrancy * 100).rounded()))%",
                        set: store.setThemeVibrancy
                    )
                
                    SettingsDivider()
                    SettingsSliderRow(
                        Text("Contrast"),
                        value: store.themeContrast,
                        range: DockThemeStyle.contrastRange,
                        step: 0.1,
                        valueText: String(format: "%.1f×", Double(store.themeContrast)),
                        set: store.setThemeContrast
                    )

                    // 2026-10-26. Same knob family as the two above and the one translucency
                    // handle that reaches every plate: the tint is drawn over the backdrop, so
                    // thickening it is what makes the plate read solid.
                    SettingsDivider()
                    SettingsSliderRow(
                        Text("Translucency"),
                        value: store.themeTranslucency,
                        range: DockThemeStyle.translucencyRange,
                        step: 0.05,
                        valueText: "\(Int((store.themeTranslucency * 100).rounded()))%",
                        set: store.setThemeTranslucency
                    )
                
                }
            }
            SettingsWallpaperPane(store: store, onlySection: .accent)
        }
    }

    // MARK: - Theme cards

    private func themeCard(_ style: DockThemeStyle) -> some View {
        let isSelected = isSame(style, store.themeMaterial)
        let isHovered = hoveredThemeToken == style.token
        let palette = SettingsIridescentPalette.resolve(style: style, colorScheme: colorScheme)
        return Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.76)) {
                store.setThemeMaterial(style)
            }
        } label: {
            VStack(spacing: 4) {
                ThemeSwatch(style: style)
                    .frame(width: 48, height: 32)
                    .shadow(color: isSelected ? palette.glowColor : .clear, radius: 5, x: 0, y: 2)
                ThemeName(style: style)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .regular))
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(height: 26, alignment: .top)
            }
            .padding(4)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(
                        isSelected
                            ? AnyShapeStyle(palette.subtleSurfaceGradient)
                            : AnyShapeStyle(Color.primary.opacity(isHovered ? 0.06 : 0.0))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? AnyShapeStyle(palette.pillGradient)
                            : AnyShapeStyle(Color.primary.opacity(isHovered ? 0.16 : 0.0)),
                        lineWidth: isSelected ? 2 : 1
                    )
            )
            .scaleEffect(isHovered ? 1.04 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.75), value: isHovered)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredThemeToken = inside ? style.token : (hoveredThemeToken == style.token ? nil : hoveredThemeToken)
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .settingsFindable(Text(style.menuTitle))
    }

    private func isSame(_ lhs: DockThemeStyle, _ rhs: DockThemeStyle) -> Bool {
        if case .customRGBA = lhs, case .customRGBA = rhs { return true }
        return lhs == rhs
    }

    private func customControls(r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) -> some View {
        HStack(spacing: SettingsMetrics.controlSpacing) {
            Text("Custom Tint")
            ColorPicker("Custom Tint", selection: Binding(
                get: { Color(.sRGB, red: Double(r), green: Double(g), blue: Double(b)) },
                set: { newColor in
                    guard let c = NSColor(newColor).usingColorSpace(.sRGB) else { return }
                    store.setThemeMaterial(.customRGBA(r: c.redComponent, g: c.greenComponent, b: c.blueComponent, a: a))
                }
            ), supportsOpacity: false)
            .labelsHidden()
            Text("Opacity")
            Slider(value: Binding(
                get: { a },
                set: { store.setThemeMaterial(.customRGBA(r: r, g: g, b: b, a: $0)) }
            ), in: 0.2...1)
        }
    }

}

/// Localized preset names. Literals, so the localization gate sees every key.
private struct ThemeName: View {
    let style: DockThemeStyle

    var body: some View {
        Text(style.menuTitle)
    }
}


// The dedicated page the dynamic wallpaper grew into: one stage that shows the actual scene model, the three
// pillars (time/solar, weather, environment) and the dock accent studio. Everything it previews is computed by
// the pure Core types (`SolarDaylightEvaluator`, `TerrainMimicCatalog`, `DockAccentSpec`) — the page draws the
// same values the engine paints with, so the preview cannot drift from the desktop.
struct SettingsWallpaperPane: View {
    @ObservedObject var store: AppSettingsStore
    var tabState: SettingsTabState? = nil
    var onlySection: SettingsPageSection? = nil
    @State private var editSurface: MusicSurface = .desktop
    @AppStorage(MusicSurfaceConfig.menuBarLyricsKey) private var menuBarLyrics = false
    @AppStorage(MusicSurfaceConfig.discordPresenceKey) private var discordPresence = false
    @AppStorage(MusicSurfaceConfig.leftSlotKey) private var musicLeftSlot = MusicControlAssignment.defaultLeft.rawValue
    @AppStorage(MusicSurfaceConfig.rightSlotKey) private var musicRightSlot = MusicControlAssignment.defaultRight.rawValue
    @State private var draftStops: [String] = []

    @ViewBuilder
    var body: some View {
        if onlySection == .music {
            musicCard
        } else {
            accentCard.onAppear(perform: loadDraft)
        }
    }

    private var accentCard: some View {
        SettingsCard(
            Text("Dock Accent"),
            note: Text("One colour, a gradient of up to four, or the wallpaper's own sampled palette.")
        ) {
            SettingsSegmentedRow(
                Text("Style"),
                selection: Binding(get: { store.dockAccent.style }, set: { style in
                    // Pressing Style has to stick: with no stops entered yet a gradient form would normalize back to
                    // wallpaper-adaptive on the spot, so the switch seeds the stops it needs from the palette first.
                    store.setDockAccent(store.dockAccent.switching(to: style, wallpaperAccent: sampledAccentHexes))
                    draftStops = padded(store.dockAccent.hexStops)
                })
            ) {
                Text("Solid").tag(DockAccentStyle.solid)
                Text("Gradient").tag(DockAccentStyle.linearGradient)
                Text("Mesh").tag(DockAccentStyle.mesh)
                Text("Wallpaper").tag(DockAccentStyle.wallpaperAdaptive)
            }
            SettingsDivider()
            HStack(spacing: 10) {
                ForEach(0..<3, id: \.self) { index in
                    TextField(Self.hexPlaceholder, text: Binding(
                        get: { index < draftStops.count ? draftStops[index] : "" },
                        set: { new in
                            var stops = padded(draftStops)
                            stops[index] = new
                            draftStops = stops
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                    .frame(width: 88)
                }
                Spacer(minLength: 0)
                Button("Apply Accent") { applyAccent() }
                    .buttonStyle(SettingsGelButtonStyle())
            }
            SettingsDivider()
            SettingsSliderRow(
                Text("Angle"),
                value: store.dockAccent.angleDegrees,
                range: 0...359,
                step: 1,
                valueText: "\(Int(store.dockAccent.angleDegrees.rounded()))°",
                set: { angle in
                    var spec = store.dockAccent
                    spec.angleDegrees = angle
                    store.setDockAccent(spec)
                }
            )
            SettingsDivider()
            SettingsRow(Text("Accent Preview")) {
                LinearGradient(colors: accentPreviewColors, startPoint: .leading, endPoint: .trailing)
                    .frame(width: 180, height: 18)
                    .clipShape(Capsule())
                    .accessibilityHidden(true)
            }
        }
    }

    private var musicCard: some View {
        SettingsCard(
            Text("Music"),
            note: Text("Theme, scrubber, controls and copy for KatiKati's own music surfaces.")
        ) {
            SettingsSegmentedRow(Text("Theme"), selection: Binding(
                get: { musicTheme },
                set: { style in updateStyle { $0.theme = style } }
            )) {
                ForEach(MusicSurfaceTheme.allCases, id: \.self) { style in
                    themeTitle(style).tag(style)
                }
            }
            SettingsDivider()
            SettingsToggleRow(Text("Match across Wallpaper, Lock Screen & Desktop"),
                              isOn: Binding(get: { musicStyleMatches }, set: { on in
                var selection = MusicSurfaceConfig.styleSelection()
                selection.matchesAcrossSurfaces = on
                MusicSurfaceConfig.saveStyleSelection(selection)
            }),
                              note: Text("One style for the wallpaper, the lock-screen card and the desktop widget. Turn off for per-surface overrides."))
            if !musicStyleMatches {
                SettingsDivider()
                SettingsSegmentedRow(Text("Edit Surface"), selection: $editSurface) {
                    ForEach(MusicSurface.allCases, id: \.self) { surface in
                        surfaceTitle(surface).tag(surface)
                    }
                }
            }
            SettingsDivider()
            SettingsRow(Text("Scrubber")) {
                Picker("Scrubber", selection: Binding(
                    get: { musicScrubber },
                    set: { value in updateStyle { $0.scrubber = value } }
                )) {
                    ForEach(MusicScrubberStyle.allCases, id: \.self) { style in
                        scrubberTitle(style).tag(style)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            SettingsDivider()
            SettingsRow(Text("Card Layout")) {
                Picker("Card Layout", selection: Binding(
                    get: { musicLayout },
                    set: { value in updateStyle { $0.layout = value } }
                )) {
                    ForEach(MusicCardLayout.allCases, id: \.self) { layout in
                        layoutTitle(layout).tag(layout)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }
            SettingsDivider()
            SettingsToggleRow(Text("Menu Bar Synced Lyrics"), isOn: Binding(get: { menuBarLyrics }, set: { on in
                menuBarLyrics = on
                MusicSurfaceConfig.notifyChange()
            }), note: Text("Shows the active lyric line next to the menu bar icon. Off by default."))
            SettingsDivider()
            SettingsToggleRow(Text("Discord Rich Presence"), isOn: Binding(get: { discordPresence }, set: { on in
                discordPresence = on
                MusicSurfaceConfig.notifyChange()
            }), note: Text("Shares the current track with Discord over a local socket. Requires a Discord application id; off by default."))
            SettingsDivider()
            SettingsRow(Text("Left Control")) { musicSlotPicker(.left) }
            SettingsDivider()
            SettingsRow(Text("Right Control")) { musicSlotPicker(.right) }
        }
    }

    // MARK: - §5.7 style bindings

    private var musicStyleMatches: Bool { MusicSurfaceConfig.styleSelection().matchesAcrossSurfaces }

    private var musicTheme: MusicSurfaceTheme {
        MusicSurfaceConfig.styleSelection().theme(for: editSurface)
    }

    private var musicScrubber: MusicScrubberStyle {
        MusicSurfaceConfig.styleSelection().scrubber(for: editSurface)
    }

    private var musicLayout: MusicCardLayout {
        MusicSurfaceConfig.styleSelection().layout(for: editSurface)
    }

    private func updateStyle(_ mutate: (inout MusicSurfaceStyle) -> Void) {
        var selection = MusicSurfaceConfig.styleSelection()
        var style = selection.style(for: editSurface)
        mutate(&style)
        selection.set(style, for: editSurface)
        MusicSurfaceConfig.saveStyleSelection(selection)
    }

    private func themeTitle(_ theme: MusicSurfaceTheme) -> Text {
        switch theme {
        case .clearGlass: return Text("Clear Glass")
        case .semiGlass: return Text("Semi Glass")
        case .tintedGlass: return Text("Tinted Glass")
        case .oledBlack: return Text("OLED Black")
        case .crispLight: return Text("Crisp Light")
        }
    }

    private func scrubberTitle(_ style: MusicScrubberStyle) -> Text {
        switch style {
        case .slim: return Text("Slim")
        case .pill: return Text("Pill")
        case .dotted: return Text("Dotted")
        case .waveform: return Text("Waveform")
        }
    }

    private func layoutTitle(_ layout: MusicCardLayout) -> Text {
        switch layout {
        case .slim: return Text("Slim")
        case .full: return Text("Full")
        case .hero: return Text("Hero")
        }
    }

    private func surfaceTitle(_ surface: MusicSurface) -> Text {
        switch surface {
        case .wallpaper: return Text("Wallpaper")
        case .lockScreen: return Text("Lock Screen")
        case .desktop: return Text("Desktop")
        }
    }

    private func musicSlotPicker(_ side: MusicControlSide) -> some View {
        Picker("Left Control", selection: Binding(
            get: { side == .left ? musicLeftSlot : musicRightSlot },
            set: { raw in
                var assignment = MusicSurfaceConfig.assignment()
                if let slot = MusicControlSlot(rawValue: raw) { assignment.set(slot, on: side) }
                musicLeftSlot = assignment.left.rawValue
                musicRightSlot = assignment.right.rawValue
                MusicSurfaceConfig.notifyChange()
            }
        )) {
            ForEach(MusicControlSlot.allCases) { slot in
                Text(slot.title).tag(slot.rawValue)
            }
        }
        .labelsHidden()
        .frame(width: 150)
    }

    private var accentPreviewColors: [Color] {
        store.dockAccent.resolved(wallpaperAccent: sampledAccentHexes).map {
            Color(red: $0.red, green: $0.green, blue: $0.blue)
        }
    }

    /// The wallpaper's own sampled accent as hex, the same palette the dock reads when nothing is entered.
    private var sampledAccentHexes: [String] {
        WijetiBridgeService.shared.wallpaperAccentHexes
    }

    private func loadDraft() {
        draftStops = padded(store.dockAccent.hexStops)
    }

    private func padded(_ stops: [String]) -> [String] {
        var result = Array(stops.prefix(3))
        while result.count < 3 { result.append("") }
        return result
    }

    /// Applies the entered stops as one edit: empty fields are dropped, invalid hexes are refused by the model (a
    /// gradient short of its minimum falls back to wallpaper-adaptive rather than painting one arbitrary colour).
    private func applyAccent() {
        var spec = store.dockAccent
        let entered = draftStops.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !entered.isEmpty { spec.hexStops = entered }
        // The Angle slider writes the store live, so Apply must not carry a stale copy over it.
        store.setDockAccent(spec)
        draftStops = padded(store.dockAccent.hexStops)
    }

    /// Not a localized string: the format hint for a hex field reads the same in every language, and declaring it
    /// as a `String` keeps `TextField` on its verbatim initializer instead of making the catalog carry it.
    private static let hexPlaceholder = "#RRGGBB"

}

struct SettingsMusicPane: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject var tabState: SettingsTabState

    var body: some View {
        SettingsWallpaperPane(store: store, tabState: tabState, onlySection: .music)
    }
}

struct SpaceSwitchingSettingsCard: View {
    @AppStorage(SpaceTransitionSettings.effectKey) private var effect = SpaceTransitionEffect.fade
    @AppStorage(SpaceTransitionSettings.durationKey) private var duration = SpaceTransitionSettings.defaultDuration

    var body: some View {
        SettingsCard(
            Text("Space Switching"),
            note: Text("Freezes the picture, lets the Dock switch underneath, then plays the effect. Needs macOS 26 or newer, Screen Recording and Accessibility; older systems post the switch plain.")
        ) {
            SettingsSegmentedRow(Text("Effect"), selection: $effect) {
                Text("Instant").tag(SpaceTransitionEffect.instant)
                Text("Fade").tag(SpaceTransitionEffect.fade)
            }
            SettingsDivider()
            SettingsSliderRow(Text("Duration"), value: duration, range: SpaceTransitionSettings.durationRange, step: 0.02,
                              valueText: "\(Int((duration * 1000).rounded())) ms", set: { duration = $0 })
        }
    }
}
