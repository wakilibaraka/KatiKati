import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Phase 8b-7 — Settings rows for the Live Island: where it shows (dock capsule, notch) and where its
/// event alerts go. Now one card of shared rows, so the block looks the same on every page it sits
/// on. Titles are whole literals (localization gate stays one-to-one).
struct LiveIslandSettingsBlock: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject private var timeTravel = SurfaceTimeTravelCoordinator.shared
    @State private var showPlayground = false
    @State private var screens = NSScreen.screens
    @Binding var selectedDisplayID: CGDirectDisplayID?
    @State private var storedDesigns = NotchDesign.stored()
    @State private var storedSkins = NotchDisplaySkin.stored()
    @State private var placementMode = IslandPlacementMode.current().rawValue

    private var activeScreen: NSScreen? {
        if let selectedDisplayID, let match = screens.first(where: { $0.displayID == selectedDisplayID }) {
            return match
        }
        if let builtIn = screens.first(where: { ($0.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? false) || $0.safeAreaInsets.top > 0 }) {
            return builtIn
        }
        return screens.first ?? NSScreen.main
    }

    private var activeHasNotch: Bool {
        (activeScreen?.safeAreaInsets.top ?? 0) > 0
    }

    private var activeIsBuiltIn: Bool {
        activeScreen?.displayID.map { CGDisplayIsBuiltin($0) != 0 } ?? activeHasNotch
    }

    private var activeDesign: NotchDesign {
        guard let screen = activeScreen, let id = screen.displayID.map(String.init) else { return .notch }
        return NotchDesign.resolve(
            display: id,
            displayUUID: DisplayIdentity.uuidString(for: screen),
            hasHardwareNotch: activeHasNotch,
            stored: storedDesigns
        ).effective(for: activeSkin, hasHardwareNotch: activeHasNotch)
    }

    private var activeSkin: LiveIslandSkin {
        guard let screen = activeScreen, let id = screen.displayID.map(String.init) else { return store.notchSkin }
        return NotchDisplaySkin.resolve(
            display: id,
            displayUUID: DisplayIdentity.uuidString(for: screen),
            fallback: store.notchSkin,
            stored: storedSkins
        )
    }

    private var activeDisplayHasSkinOverride: Bool {
        guard let screen = activeScreen, let id = screen.displayID.map(String.init) else { return false }
        let uuid = DisplayIdentity.uuidString(for: screen)
        if let uuid, !uuid.isEmpty, storedSkins[uuid] != nil { return true }
        return storedSkins[id] != nil
    }

    private var disconnectedPresetKeys: [String] {
        let connected = Set(screens.flatMap { screen in
            [DisplayIdentity.uuidString(for: screen), screen.displayID.map(String.init)].compactMap { $0 }
        })
        return storedSkins.keys.filter { !connected.contains($0) }.sorted()
    }

    var body: some View {
        SettingsCard(Text("Dynamic Notch"), appearance: .quiet) {
            SettingsToggleRow(
                Text("Show on Notch"),
                isOn: Binding(get: { store.notchIslandEnabled }, set: { store.setNotchIslandEnabled($0) })
            )
            .help(Text("Shows or hides the Dynamic Notch at the top of the screen."))

            SettingsDivider()
            screenContextHeader

            if screens.count > 1 {
                SettingsDivider()
                SettingsRow(Text("Island Placement")) {
                    Picker(selection: Binding(
                        get: { placementMode },
                        set: { raw in
                            placementMode = raw
                            UserDefaults.standard.set(raw, forKey: IslandPlacementMode.defaultsKey)
                        }
                    )) {
                        Text("All Displays").tag(IslandPlacementMode.allDisplays.rawValue)
                        Text("Built-in Display Only").tag(IslandPlacementMode.builtInOnly.rawValue)
                        Text("Follow the Pointer").tag(IslandPlacementMode.followActiveDisplay.rawValue)
                        Text("Floating Pill on Other Displays").tag(IslandPlacementMode.externalFloatingPill.rawValue)
                    } label: { Text("Island Placement") }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
            }

            SettingsDivider()
            HStack {
                Text("Notch Style")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if activeDisplayHasSkinOverride, let screen = activeScreen, let id = screen.displayID {
                    Button {
                        NotchDisplaySkin.set(nil, for: String(id))
                        if let uuid = DisplayIdentity.uuidString(for: screen) { NotchDisplaySkin.set(nil, for: uuid) }
                        storedSkins = NotchDisplaySkin.stored()
                    } label: {
                        Text(verbatim: "Use Global Default")
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
            }
            NotchStylePreviewGallery(
                selected: Binding(
                    get: { activeSkin },
                    set: { next in
                        if let screen = activeScreen, let id = screen.displayID,
                           screens.count > 1 || activeDisplayHasSkinOverride {
                            NotchDisplaySkin.set(next, for: DisplayIdentity.uuidString(for: screen) ?? String(id))
                            storedSkins = NotchDisplaySkin.stored()
                        } else {
                            store.setNotchSkin(next)
                        }
                    }
                ),
                isEnabled: store.notchIslandEnabled
            )
            .help(Text("The shape preview is a demo: the silhouette only, never live activity."))
            if !disconnectedPresetKeys.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Disconnected Displays")
                        .font(.caption.weight(.semibold))
                    ForEach(disconnectedPresetKeys, id: \.self) { key in
                        if let preset = storedSkins[key] {
                            HStack {
                                Text(verbatim: preset.title)
                                Spacer()
                                Text(verbatim: String(key.prefix(8)))
                                    .monospaced()
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            screens = NSScreen.screens
        }

        NotchWidgetPagesCard()

        if activeDesign != .off {
            NotchBehaviorCard()
            NotchWingsCard()
            NotchContextProfilesCard()
            NotchPagesCard(store: store)
            DisclosureGroup {
                VStack(spacing: 12) {
                    advancedSettings
                }
                .padding(.top, 8)
            } label: {
                Text("Advanced")
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private var screenContextHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            if screens.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(screens, id: \.displayID) { screen in
                            let id = screen.displayID ?? 0
                            let isSelected = activeScreen?.displayID == screen.displayID
                            let hasNotch = screen.safeAreaInsets.top > 0
                            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
                            Button {
                                selectedDisplayID = screen.displayID
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isBuiltIn ? "laptopcomputer" : "display")
                                        .font(.system(size: 11, weight: .semibold))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: screen.localizedName)
                                            .font(.system(size: 11, weight: .semibold))
                                            .lineLimit(1)
                                        Text(verbatim: hasNotch ? "Camera Cutout" : "External / No Cutout")
                                            .font(.system(size: 9))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if let screen = activeScreen, let id = screen.displayID.map(String.init) {
                let uuid = DisplayIdentity.uuidString(for: screen)
                HStack(spacing: 8) {
                    Image(systemName: activeIsBuiltIn ? "laptopcomputer" : "display")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(verbatim: screen.localizedName)
                                .font(.system(size: 12, weight: .semibold))
                            Text(verbatim: activeHasNotch ? "Camera Cutout" : "No Cutout")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        Text(verbatim: activeSkin.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Picker(selection: Binding(
                        get: { activeDesign },
                        set: { design in
                            NotchDesign.set(design, for: uuid ?? id)
                            storedDesigns = NotchDesign.stored()
                        }
                    )) {
                        if activeHasNotch {
                            Text("Notch").tag(NotchDesign.notch)
                        } else {
                            Text("Floating Pill").tag(NotchDesign.notch)
                        }
                        Text("Wide Bar").tag(NotchDesign.wideBar)
                        // S3: the picker offers only what this display can honour, so a chosen design is
                        // never silently collapsed to `.notch` by `effective(...)`.
                        if NotchDesign.isAvailable(.attached, hasHardwareNotch: activeHasNotch, skin: activeSkin),
                           NotchDesign.isAvailable(.autoHide, hasHardwareNotch: activeHasNotch, skin: activeSkin),
                           NotchDesign.isAvailable(.hudOnly, hasHardwareNotch: activeHasNotch, skin: activeSkin) {
                            Text("Attached to Menu Bar").tag(NotchDesign.attached)
                            Text("Auto-Hide").tag(NotchDesign.autoHide)
                            Text("HUD Only").tag(NotchDesign.hudOnly)
                        }
                        Text("Off").tag(NotchDesign.off)
                    } label: { Text("Island Placement") }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                    if !NotchDesign.isAvailable(.attached, hasHardwareNotch: activeHasNotch, skin: activeSkin)
                        || !NotchDesign.isAvailable(.autoHide, hasHardwareNotch: activeHasNotch, skin: activeSkin)
                        || !NotchDesign.isAvailable(.hudOnly, hasHardwareNotch: activeHasNotch, skin: activeSkin) {
                        // The footnote names the missing rows instead of leaving a shorter menu unexplained.
                        Text("Unavailable")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    @ViewBuilder
    private var advancedSettings: some View {
        if activeDesign == .wideBar {
            SettingsCard(
                Text(verbatim: "Wide Bar Mode"),
                note: Text(verbatim: "This display shows a flush edge strip without a cutout. Switch mode above to a floating preset for pill settings.")
            ) {
                NotchControlsCardContentOnly()
            }
        } else if activeSkin.renderRoute == .liquidShell {
            SettingsCard(
                Text("Liquid Notch"),
                note: Text("Optional modules stay off until enabled for zero idle CPU."),
                appearance: .quiet
            ) {
                LiquidExtrasSettingsRows()
            }
            NotchControlsCard()
        } else if activeSkin.usesFunNotchShell {
            FunNotchSettingsRows()
        } else if activeSkin.usesIslandSurfaceEngine {
            IslandGlassAndMorphCard()
            NotchActivityCard()
            NotchLayoutCard()
            SettingsCard(Text("Dynamic Island"), appearance: .quiet) {
                SettingsRow(Text("Touch Optimization")) {
                    Picker(
                        "Touch Optimization",
                        selection: Binding(get: { store.islandTouchMode }, set: { store.setIslandTouchMode($0) })
                    ) {
                        Text("Automatic").tag(IslandTouchModeSetting.automatic)
                        Text("Always On").tag(IslandTouchModeSetting.alwaysOn)
                        Text("Off").tag(IslandTouchModeSetting.off)
                    }
                    .labelsHidden().pickerStyle(.menu).fixedSize()
                }
                if !activeHasNotch || screens.count > 1 {
                    SettingsDivider()
                    SettingsRow(Text("Non-Notch Idle")) {
                        Picker(
                            "Non-Notch Idle",
                            selection: Binding(get: { store.islandNonNotchBehavior }, set: { store.setIslandNonNotchBehavior($0) })
                        ) {
                            Text("Floating Pill").tag(IslandNonNotchIdleBehavior.compactPill)
                            Text("Auto-Hide").tag(IslandNonNotchIdleBehavior.autoHideAtRest)
                            Text("Wide Bar").tag(IslandNonNotchIdleBehavior.wideBarAtRest)
                        }
                        .labelsHidden().pickerStyle(.menu).fixedSize()
                    }
                }
                SettingsDivider()
                SettingsToggleRow(
                    Text("OLED Keyline"),
                    isOn: Binding(get: { store.islandKeylineEnabled }, set: { store.setIslandKeylineEnabled($0) })
                )
                SettingsDivider()
                SettingsRow(Text("Island Playground")) {
                    Button(String(localized: "Open Playground")) {
                        showPlayground = true
                    }
                    .buttonStyle(.bordered)
                }
                .sheet(isPresented: $showPlayground) {
                    IslandPlaygroundSheet(store: store)
                }
            }
            NotchControlsCard()
        } else {
            NotchActivityCard()
            NotchLayoutCard()
            SettingsCard(Text("Appearance"), appearance: .quiet) { NotchAnimationPicker() }
            NotchControlsCard()
            DroppyCustomizationCard()
        }
        NotchAppearanceCard(
            displayID: activeScreen.flatMap { DisplayIdentity.uuidString(for: $0) },
            displayName: activeScreen?.localizedName
        )
        SettingsCard(Text("Focus"), appearance: .quiet) {
            SettingsToggleRow(Text("Focus"), isOn: $timeTravel.focusDeferralEnabled)
            SettingsRow(Text("Suggestions")) {
                Button("Reset") { timeTravel.resetSuggestionBackoff() }
                    .buttonStyle(.bordered)
            }
        }
    }
}

private struct IslandGlassAndMorphCard: View {
    @AppStorage(IslandSurfaceGlassPolicy.liquidGlassEnabledKey) private var liquidGlassEnabled = true
    @AppStorage(IslandSurfaceGlassPolicy.metalMorphOptInKey) private var metalMorphOptIn = false

    var body: some View {
        SettingsCard(
            Text("Surface Material"),
            note: Text(verbatim: "Built-in camera cutouts stay pure black while collapsed. Liquid Glass appears while expanded and on notchless displays; Low Power Mode keeps the surface solid."),
            appearance: .quiet
        ) {
            SettingsToggleRow(Text("Liquid Glass Surface"), isOn: $liquidGlassEnabled)
            SettingsDivider()
            SettingsToggleRow(
                Text("Metal Liquid Morph (Opt-In)"),
                isOn: $metalMorphOptIn
            )
            .help(Text("Enables GPU SDF liquid morphing across all notch presets (disabled in Low Power Mode and Reduce Motion)."))
        }
    }
}

private struct NotchHUDControlToggles: View {
    @AppStorage(NotchHUDPresentation.showWhenOpenKey) private var showOpenHUD = true
    @AppStorage(NotchHUDPresentation.showPercentageKey) private var showHUDPercentage = true
    @AppStorage("com.katikati.notch.peripheralConnect") private var peripheralConnect = true
    @AppStorage(HardwareHUDTakeoverService.enabledKey) private var hudTakeover = false
    @AppStorage("com.katikati.notch.aiUsageAlerts") private var aiUsageAlerts = true

    var body: some View {
        SettingsToggleRow(Text("Show HUD When Open"), isOn: $showOpenHUD)
        SettingsToggleRow(Text("Show HUD Percentages"), isOn: $showHUDPercentage)
        SettingsToggleRow(Text("AirPods & Peripheral Connect Card"), isOn: $peripheralConnect)
        SettingsToggleRow(
            Text("Replace System Volume & Brightness HUD"),
            isOn: $hudTakeover,
            note: Text("Replaces macOS volume, brightness, and keyboard backlight OSD when the notch or island is active. Needs Accessibility access; unsupported keys pass through.")
        )
        SettingsToggleRow(Text("AI Quota Alerts"), isOn: $aiUsageAlerts)
    }
}

private struct NotchControlsCardContentOnly: View {
    var body: some View {
        NotchHUDControlToggles()
    }
}

private struct NotchControlsCard: View {
    @AppStorage(NotchTransportControl.defaultsKey) private var transportRaw = NotchTransportControl.initialRaw
    @AppStorage(NotchSkipStep.defaultsKey) private var skipStepRaw = NotchSkipStep.defaultValue.rawValue

    var body: some View {
        let controls = NotchTransportControl.decode(transportRaw)
        let skipStep = NotchSkipStep.resolved(skipStepRaw)
        SettingsCard(Text("Notch Controls"), appearance: .quiet) {
            SettingsRow(Text("Music Transport")) {
                Button("Reset") { transportRaw = NotchTransportControl.initialRaw }
                    .buttonStyle(.bordered)
            }
            List {
                ForEach(controls) { control in
                    HStack {
                        Label(control.title(step: skipStep), systemImage: control.symbol(step: skipStep))
                        Spacer()
                        Button {
                            transportRaw = NotchTransportControl.encode(controls.filter { $0 != control })
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .disabled(controls.count == 1)
                        .accessibilityLabel(Text("Remove Control"))
                    }
                }
                .onMove { source, destination in
                    var reordered = controls
                    reordered.move(fromOffsets: source, toOffset: destination)
                    transportRaw = NotchTransportControl.encode(reordered)
                }
            }
            .listStyle(.plain)
            .scrollDisabled(true)
            .frame(height: CGFloat(controls.count) * 27 + 8)
            Menu("Add Control") {
                ForEach(NotchTransportControl.allCases.filter { !controls.contains($0) }) { control in
                    Button(control.title(step: skipStep)) { transportRaw = NotchTransportControl.encode(controls + [control]) }
                }
            }
            .disabled(controls.count == NotchTransportControl.allCases.count)
            SettingsDivider()
            SettingsRow(Text("Skip Step")) {
                Picker("Skip Step", selection: $skipStepRaw) {
                    ForEach(NotchSkipStep.allCases) { step in
                        Text(verbatim: "\(step.rawValue)s").tag(step.rawValue)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize()
            }
            SettingsDivider()
            NotchHUDControlToggles()
        }
    }
}

/// NS-2: the notch plate's material. Presets are milled colours, the custom swatch is the owner's own
/// hex, and transparency defaults to 0 % — solid OLED black with no blur pass behind it.
private struct NotchAppearanceCard: View {
    var displayID: String?
    var displayName: String?
    @AppStorage(NotchSurfaceAppearance.StorageKey.displays) private var displayAppearances = ""
    @AppStorage(NotchSurfaceAppearance.StorageKey.favorites) private var favoriteIDs = ""
    @State private var displayScope = false
    @State private var search = ""
    @State private var onlyFavorites = false
    @State private var expandedPreview = false
    @AppStorage(NotchSurfaceAppearance.StorageKey.preset) private var presetRaw = NotchColorPreset.oledBlack.rawValue
    @AppStorage(NotchSurfaceAppearance.StorageKey.customHex) private var customHex = NotchSurfaceAppearance.defaultCustomHex
    @AppStorage(NotchSurfaceAppearance.StorageKey.transparency) private var transparency = NotchSurfaceAppearance.defaultTransparency

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var appearanceFileError: String?

    private var preset: NotchColorPreset { appearance.preset }
    private var scopedDisplayID: String? { displayScope ? displayID : nil }
    private var favoritePresets: Set<String> { Set(favoriteIDs.split(separator: ",").map(String.init)) }
    private var visiblePresets: [NotchColorPreset] {
        NotchColorPreset.allCases.filter { option in
            (!onlyFavorites || favoritePresets.contains(option.rawValue))
                && (search.isEmpty || option.title.localizedStandardContains(search))
        }
    }

    private var appearance: NotchSurfaceAppearance {
        if let scopedDisplayID, let recipe = NotchSurfaceAppearance.displayRecipes(displayAppearances)[scopedDisplayID] {
            return recipe
        }
        return NotchSurfaceAppearance(preset: NotchColorPreset(rawValue: presetRaw) ?? .oledBlack,
                                      customHex: customHex, transparency: transparency)
    }

    private func edit(_ change: (inout NotchSurfaceAppearance) -> Void) {
        var next = appearance
        change(&next)
        if let scopedDisplayID {
            if let raw = NotchSurfaceAppearance.updatingDisplayRecipe(displayAppearances, displayID: scopedDisplayID, appearance: next) {
                displayAppearances = raw
            }
        } else {
            presetRaw = next.preset.rawValue
            customHex = next.customHex
            transparency = next.clampedTransparency
        }
    }

    var body: some View {
        SettingsCard(
            Text("Notch Appearance"),
            note: Text("The plate is solid OLED black until you lower its opacity."),
            appearance: .quiet
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if let displayName, displayID != nil {
                    Picker("Display", selection: $displayScope) {
                        Text("All Displays").tag(false)
                        Text(verbatim: displayName).tag(true)
                    }
                    .pickerStyle(.segmented)
                    if let scopedDisplayID, NotchSurfaceAppearance.displayRecipes(displayAppearances)[scopedDisplayID] != nil {
                        Button("Default") {
                            if let raw = NotchSurfaceAppearance.updatingDisplayRecipe(
                                displayAppearances, displayID: scopedDisplayID, appearance: nil
                            ) { displayAppearances = raw }
                        }
                    }
                }
                Text("Color Preset").font(.system(size: 13))
                HStack {
                    TextField("Search", text: $search)
                    Toggle("Favorites", isOn: $onlyFavorites)
                    Toggle("Favorite", isOn: Binding(
                        get: { favoritePresets.contains(preset.rawValue) },
                        set: { enabled in
                            var ids = favoritePresets
                            if enabled { ids.insert(preset.rawValue) } else { ids.remove(preset.rawValue) }
                            favoriteIDs = ids.sorted().joined(separator: ",")
                        }
                    ))
                    Button("Shuffle") {
                        if let next = visiblePresets.filter({ $0 != preset && $0 != .custom }).randomElement() {
                            edit { $0.preset = next }
                        }
                    }
                    .disabled(!visiblePresets.contains { $0 != preset && $0 != .custom })
                }
                if visiblePresets.isEmpty {
                    Text("No matches").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 32, maximum: 42))], alignment: .leading) {
                        ForEach(visiblePresets) { swatch($0) }
                    }
                }
            }
            .padding(.vertical, 4)
            SettingsDivider()
            SettingsSliderRow(
                Text("Transparency"),
                value: appearance.clampedTransparency * 100,
                range: 0...85,
                step: 1,
                valueText: "\(Int((appearance.clampedTransparency * 100).rounded()))%",
                note: Text("0% keeps the plate solid OLED black; 85% lets the desktop frost through.")
            ) { percent in
                edit { $0.transparency = percent / 100 }
            }
            SettingsDivider()
            Toggle("Expand", isOn: $expandedPreview)
            appearancePreview
            HStack {
                Button("Import", action: importAppearance)
                    .buttonStyle(SettingsGelButtonStyle())
                Button("Export", action: exportAppearance)
                    .buttonStyle(SettingsGelButtonStyle())
                Button("Reset to OLED Black") { reset() }
                    .buttonStyle(SettingsGelButtonStyle())
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            if let appearanceFileError {
                Text(verbatim: appearanceFileError).foregroundStyle(.secondary)
            }
        }
    }

    private var appearancePreview: some View {
        let surface = appearance.fixedLightInkSurface(
            reduceTransparency: reduceTransparency, increaseContrast: contrast == .increased
        )
        let radii = expandedPreview ? NotchDesignSpec.openCornerRadii : NotchDesignSpec.closedCornerRadii
        return NotchContinuousMaskShape(
            topCornerRadius: radii.topFlaring,
            bottomCornerRadius: radii.bottomSquircle,
            flaringTopEars: false
        )
        .themedPlate(surface)
        .overlay {
            Label("Preview", systemImage: "rectangle.topthird.inset.filled")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
        }
        .frame(width: expandedPreview ? 250 : 170, height: expandedPreview ? 85 : 32)
    }

    private func importAppearance() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appearanceFileError = nil
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let bytes = try file.read(upToCount: 4097) ?? Data()
            guard bytes.count <= 4096 else { throw CocoaError(.fileReadCorruptFile) }
            let recipe = try JSONDecoder().decode(NotchSurfaceAppearance.self, from: bytes)
            edit { $0 = NotchSurfaceAppearance(
                preset: recipe.preset, customHex: recipe.customHex, transparency: recipe.clampedTransparency
            ) }
        } catch {
            appearanceFileError = error.localizedDescription
        }
    }

    private func exportAppearance() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "katikati-notch-appearance.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appearanceFileError = nil
        do {
            try JSONEncoder().encode(appearance).write(to: url, options: .atomic)
        } catch {
            appearanceFileError = error.localizedDescription
        }
    }

    @ViewBuilder private func swatch(_ option: NotchColorPreset) -> some View {
        if option == .custom {
            ColorPicker("Custom", selection: customColor, supportsOpacity: false)
                .labelsHidden()
                .frame(width: 26, height: 26)
                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3)
                    .opacity(preset == .custom ? 1 : 0))
                .help(Text("Custom"))
        } else {
            Button { edit { $0.preset = option } } label: {
                Circle()
                    .fill(option.baseHex.color)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2.5).padding(-3)
                        .opacity(preset == option ? 1 : 0))
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: option.title))
            .accessibilityLabel(Text(verbatim: option.title))
            .accessibilityAddTraits(preset == option ? .isSelected : [])
        }
    }

    /// The custom well writes `#RRGGBB` back into the stored hex, and selects the custom swatch so the
    /// notch immediately wears the picked colour.
    private var customColor: Binding<Color> {
        Binding(
            get: { NotchHexColor.rgba(appearance.customHex).color },
            set: { newValue in
                let color = NSColor(newValue).usingColorSpace(.sRGB) ?? .black
                let hex = String(format: "#%02X%02X%02X",
                                   Int((color.redComponent * 255).rounded()),
                                   Int((color.greenComponent * 255).rounded()),
                                   Int((color.blueComponent * 255).rounded()))
                edit { $0.customHex = hex; $0.preset = .custom }
            }
        )
    }

    private func reset() {
        edit { $0 = NotchSurfaceAppearance() }
    }
}

/// The miniature plays the same transition once when a style is selected.
private struct NotchAnimationPicker: View {
    @AppStorage(NotchOpenAnimation.defaultsKey) private var stored = NotchOpenAnimation.boring.rawValue
    // The highlight lagged one pick behind the stored value in this pane, so it is local state that the
    // button sets together with the stored value.
    @State private var selected = UserDefaults.standard.string(forKey: NotchOpenAnimation.defaultsKey) ?? NotchOpenAnimation.boring.rawValue
    @State private var previewRequest = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: "Open Animation").font(.system(size: 13))
            HStack(spacing: 8) {
                ForEach(NotchOpenAnimation.allCases) { style in
                    Button {
                        selected = style.rawValue
                        stored = style.rawValue
                        previewRequest += 1
                    } label: {
                        VStack(spacing: 6) {
                            NotchAnimationDemo(style: style, request: selected == style.rawValue ? previewRequest : 0)
                            Text(verbatim: style.title).font(.system(size: 11, weight: .semibold))
                            Text(verbatim: style.summary)
                                .font(.system(size: 9)).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(selected == style.rawValue ? 0.1 : 0.04)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: selected == style.rawValue ? 2 : 0))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "\(style.title): \(style.summary)"))
                    .accessibilityAddTraits(selected == style.rawValue ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct NotchAnimationDemo: View {
    let style: NotchOpenAnimation
    let request: Int
    @State private var open = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let spring = open ? style.openSpring : style.closeSpring
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.primary.opacity(0.06))
            UnevenRoundedRectangle(bottomLeadingRadius: open ? 10 : 5, bottomTrailingRadius: open ? 10 : 5, style: .continuous)
                .fill(.black)
                .frame(width: open ? 74 : 40, height: open ? 38 : 9)
                .overlay(alignment: .top) {
                    if open {
                        VStack(spacing: 3) {
                            Capsule().fill(.white.opacity(0.85)).frame(width: 40, height: 4)
                            Capsule().fill(.white.opacity(0.4)).frame(width: 28, height: 3)
                        }
                        .padding(.top, 12)
                        .transition(style.contentTransition)
                    }
                }
        }
        .frame(height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .animation(reduceMotion ? nil : .spring(response: spring.response, dampingFraction: spring.dampingRatio), value: open)
        .task(id: request) {
            open = false
            guard request > 0, !reduceMotion else { return }
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled else { return }
            open = true
            try? await Task.sleep(for: .milliseconds(680))
            if !Task.isCancelled { open = false }
        }
        .accessibilityHidden(true)
    }
}

/// Opening behavior, timings, haptics and display, after vorssaint-utils' Behavior tab. Copy is verbatim
/// (not localized yet), like the Open Animation picker above.
private struct NotchBehaviorCard: View {
    @AppStorage(NotchOpenMode.defaultsKey) private var mode = NotchOpenMode.hover.rawValue
    @AppStorage(NotchBehavior.hoverDelayKey) private var hoverDelay = NotchBehavior.defaultHoverDelay
    @AppStorage(NotchBehavior.closeDelayKey) private var closeDelay = NotchBehavior.defaultCloseDelay
    @AppStorage(NotchBehavior.hapticKey) private var haptic = true

    var body: some View {
        SettingsCard(Text(verbatim: "Notch Behavior"), appearance: .quiet) {
            SettingsRow(Text(verbatim: "Opening")) {
                Picker(selection: $mode) {
                    Text(verbatim: "Expand on hover").tag(NotchOpenMode.hover.rawValue)
                    Text(verbatim: "Click to open").tag(NotchOpenMode.click.rawValue)
                } label: { Text(verbatim: "Opening") }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsDivider()
            DisclosureGroup {
                if mode == NotchOpenMode.hover.rawValue {
                    delay("Activation time", "Keep the pointer over the notch for this long to open it.",
                          $hoverDelay, NotchBehavior.hoverDelayRange)
                }
                delay("Closing time", "Wait this long after the pointer leaves the notch before closing it.",
                      $closeDelay, NotchBehavior.closeDelayRange)
                SettingsToggleRow(Text(verbatim: "Haptic feedback"), isOn: $haptic)
            } label: {
                Text("Timing & Feedback")
            }
            .padding(.vertical, 4)
        }
    }

    private func delay(_ title: String, _ hint: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: title).font(.system(size: 13))
                Spacer()
                Text(verbatim: String(format: "%.2f s", value.wrappedValue)).monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.05) { Text(verbatim: title) }.labelsHidden()
            Text(verbatim: hint).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// NR-5: resting-wing preferences — default anchors, coexistence and hover behavior. Every control writes the
/// same keys `NotchWingPreferences.current()` reads, so the resting wings update live.
private struct NotchWingsCard: View {
    @AppStorage(NotchWingPreferences.leftAnchorKey) private var leftRaw = NotchRestSlot.storage.rawValue
    @AppStorage(NotchWingPreferences.rightAnchorKey) private var rightRaw = NotchRestSlot.battery.rawValue
    @AppStorage(NotchWingPreferences.coexistenceKey) private var coexistence = true
    @AppStorage(NotchWingHoverBehavior.defaultsKey) private var hoverRaw = NotchWingHoverBehavior.dwellToWing.rawValue

    private var preferences: NotchWingPreferences {
        NotchWingPreferences(
            leftAnchor: NotchRestSlot(rawValue: leftRaw) ?? .storage,
            rightAnchor: NotchRestSlot(rawValue: rightRaw) ?? .battery,
            allowsCoexistence: coexistence,
            hoverBehavior: NotchWingHoverBehavior(rawValue: hoverRaw) ?? .dwellToWing
        )
    }

    var body: some View {
        let prefs = preferences
        SettingsCard(Text("Notch Wings"), appearance: .quiet) {
            SettingsPickerRow(
                Text("Left Wing Anchor"),
                selection: Binding(get: { prefs.leftAnchor }, set: { setAnchor($0, left: true) })
            ) {
                Text("Storage").tag(NotchRestSlot.storage)
                Text("Battery").tag(NotchRestSlot.battery)
            }
            SettingsDivider()
            SettingsPickerRow(
                Text("Right Wing Anchor"),
                selection: Binding(get: { prefs.rightAnchor }, set: { setAnchor($0, left: false) })
            ) {
                Text("Storage").tag(NotchRestSlot.storage)
                Text("Battery").tag(NotchRestSlot.battery)
            }
            SettingsDivider()
            SettingsToggleRow(Text("Allow Two Activities"), isOn: $coexistence)
            SettingsDivider()
            SettingsPickerRow(
                Text("Wing Hover"),
                selection: Binding(get: { prefs.hoverBehavior }, set: { hoverRaw = $0.rawValue })
            ) {
                Text("Open Home on Hover").tag(NotchWingHoverBehavior.openHome)
                Text("Dwell 300 ms to Wing").tag(NotchWingHoverBehavior.dwellToWing)
            }
        }
    }

    /// Picking the anchor already used on the other side swaps the two instead of leaving a duplicate.
    private func setAnchor(_ slot: NotchRestSlot, left: Bool) {
        let prefs = preferences
        if left {
            if slot == prefs.rightAnchor {
                rightRaw = (slot == .storage ? NotchRestSlot.battery : .storage).rawValue
            }
            leftRaw = slot.rawValue
        } else {
            if slot == prefs.leftAnchor {
                leftRaw = (slot == .storage ? NotchRestSlot.battery : .storage).rawValue
            }
            rightRaw = slot.rawValue
        }
    }
}

/// Settings editor for the context-aware notch profiles: each enabled row opens its page when the
/// frontmost app, Focus, or display role matches. Writes the same defaults key
/// `NotchContextProfiles.load()` reads, so the next open uses the edited list.
private struct NotchContextProfilesCard: View {
    private enum DisplayScope: String, CaseIterable, Hashable { case any, builtin, external }

    @State private var profiles = NotchContextProfiles.load()

    private static let selectablePages: [NotchPage] = [
        .home, .aiTracker, .teleprompter, .studioHub, .shelf, .calendar, .peripherals, .keepAwake, .smartHome
    ]

    var body: some View {
        SettingsCard(Text("Context Profiles"), note: Text("Opens a page when an app, Focus or display matches."), appearance: .quiet) {
            ForEach(profiles.indices, id: \.self) { index in
                profileEditor(index)
                SettingsDivider()
            }
            SettingsRow(Text("Context Profiles")) {
                Button("Add Profile") { addProfile() }
                    .buttonStyle(SettingsGelButtonStyle())
                    .controlSize(.small)
                    .disabled(profiles.count >= NotchContextProfiles.maxProfiles)
            }
        }
        .onChange(of: profiles) { _, next in NotchContextProfiles.save(next) }
    }

    @ViewBuilder
    private func profileEditor(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle(isOn: $profiles[index].isEnabled) { Text(verbatim: profiles[index].name) }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .accessibilityLabel(Text(verbatim: profiles[index].name))
                TextField("Name", text: $profiles[index].name)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                Button("Delete", role: .destructive) { profiles.remove(at: index) }
                    .buttonStyle(SettingsGelButtonStyle())
                    .controlSize(.small)
            }
            HStack(spacing: 10) {
                Picker("Page", selection: pageBinding(index)) {
                    Text("None").tag(NotchPage?.none)
                    ForEach(Self.selectablePages) { page in
                        Text(verbatim: page.title).tag(Optional(page))
                    }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
                Picker("Display", selection: displayBinding(index)) {
                    Text("Any Display").tag(DisplayScope.any)
                    Text("Built-in Display").tag(DisplayScope.builtin)
                    Text("External Display").tag(DisplayScope.external)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
                Toggle("Requires Focus", isOn: $profiles[index].requiresFocusRunning)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            TextField("App Bundle IDs", text: bundleBinding(index))
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)
        }
        .padding(.vertical, 2)
    }

    private func pageBinding(_ index: Int) -> Binding<NotchPage?> {
        Binding(
            get: { index < profiles.count ? profiles[index].page : nil },
            set: { next in if index < profiles.count { profiles[index].pageRawValue = next?.rawValue } }
        )
    }

    private func displayBinding(_ index: Int) -> Binding<DisplayScope> {
        Binding(
            get: {
                guard index < profiles.count else { return .any }
                switch profiles[index].isBuiltinDisplay {
                case true: return .builtin
                case false: return .external
                case nil: return .any
                }
            },
            set: { scope in
                guard index < profiles.count else { return }
                switch scope {
                case .any: profiles[index].isBuiltinDisplay = nil
                case .builtin: profiles[index].isBuiltinDisplay = true
                case .external: profiles[index].isBuiltinDisplay = false
                }
            }
        )
    }

    private func bundleBinding(_ index: Int) -> Binding<String> {
        Binding(
            get: { index < profiles.count ? profiles[index].bundleIDs.joined(separator: ", ") : "" },
            set: { raw in
                guard index < profiles.count else { return }
                profiles[index].bundleIDs = raw
                    .split(whereSeparator: { $0 == "," || $0.isWhitespace })
                    .map(String.init)
                    .filter { !$0.isEmpty }
            }
        )
    }

    private func addProfile() {
        guard profiles.count < NotchContextProfiles.maxProfiles else { return }
        let page: NotchPage = NotchPagingPolicy.storedPinnedPage() ?? .home
        profiles.append(NotchContextProfile(
            id: UUID().uuidString,
            name: String(localized: "New Profile"),
            page: page
        ))
    }
}

/// What the closed island shows at rest, and when the charge turns red (vorssaint-utils' Activity tab,
/// the parts KatiKati has data for; indicators and Lock Screen are not ported).
private struct NotchActivityCard: View {
    @AppStorage(NotchRestContent.defaultsKey) private var rest = NotchRestContent.initial.rawValue
    @AppStorage(NotchMusicGlow.defaultsKey) private var glow = NotchMusicGlow.default.rawValue
    @AppStorage("com.katikati.notch.trackToast") private var trackToast = true
    @AppStorage("com.katikati.notch.batteryBuddy") private var batteryBuddy = true
    @AppStorage(NotchBehavior.musicBatteryKey) private var musicBattery = true
    @AppStorage(NotchBehavior.lowBatteryTintKey) private var tintsLow = true
    // 59b: the same low level the Notifications page edits, not a second one.
    @ObservedObject private var alerts = PowerNotificationCenter.shared

    private var threshold: Int {
        alerts.rules.lowThreshold ?? NotchBehavior.defaultLowBatteryThreshold
    }

    var body: some View {
        SettingsCard(Text(verbatim: "Notch At Rest"), appearance: .quiet) {
            HStack(spacing: 8) {
                choice(.battery, Text("Battery"), "battery.75percent")
                choice(.storage, Text("Disk Space"), "internaldrive")
                choice(.systemStats, Text("System Stats"), "cpu")
            }
            .padding(.vertical, 4)
            HStack(spacing: 8) {
                choice(.timeBattery, Text(verbatim: "Time & battery"), "clock")
                choice(.time, Text("Time"), "clock.fill")
                choice(.nothing, Text("None"), "minus")
            }
            .padding(.bottom, 4)
            SettingsDivider()
            SettingsRow(Text(verbatim: "Music glow")) {
                Picker(selection: $glow) {
                    Text(verbatim: "Halo").tag(NotchMusicGlow.halo.rawValue)
                    Text(verbatim: "Pulse").tag(NotchMusicGlow.pulse.rawValue)
                    Text(verbatim: "Edge line").tag(NotchMusicGlow.edge.rawValue)
                } label: { Text(verbatim: "Music glow") }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "New song pill"), isOn: $trackToast)
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "Low Bluetooth battery pill"), isOn: $batteryBuddy)
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "Battery during music"), isOn: $musicBattery)
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "Turn red when low"), isOn: $tintsLow)
            if tintsLow {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: "Low level").font(.system(size: 13))
                        Spacer()
                        Text(verbatim: "\(threshold)%").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: Binding(get: { Double(threshold) },
                                          set: { level in alerts.updateRules { $0.lowThreshold = Int(level.rounded()) } }),
                           in: Double(NotchBehavior.lowBatteryRange.lowerBound)...Double(NotchBehavior.lowBatteryRange.upperBound),
                           step: 1) { Text(verbatim: "Low level") }.labelsHidden()
                    Text(verbatim: "Shows the charge in red at or below this level while on battery.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func choice(_ value: NotchRestContent, _ title: Text, _ symbol: String) -> some View {
        let selected = NotchRestContent.resolved(raw: rest) == value
        return Button { rest = value.rawValue } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .medium))
                title.font(.system(size: 11, weight: .semibold))
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(selected ? 0.1 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.accentColor, lineWidth: selected ? 2 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Open-panel size, translucency and outline (vorssaint-utils' Layout tab, the parts that map onto
/// KatiKati's scaled pages; notch/camera fit and the capsule silhouette are not ported).
private struct NotchLayoutCard: View {
    @AppStorage(NotchSizePreset.defaultsKey) private var preset = NotchSizePreset.standard.rawValue
    @AppStorage(NotchSizePreset.customScaleKey) private var customScale = 1.0
    @AppStorage(NotchSizePreset.outlineKey) private var outline = false
    @AppStorage(NotchSizePreset.translucentKey) private var translucent = false

    var body: some View {
        SettingsCard(Text(verbatim: "Notch Layout"), appearance: .quiet) {
            HStack(spacing: 8) {
                ForEach(NotchSizePreset.allCases, id: \.rawValue) { item in
                    Button { preset = item.rawValue } label: {
                        Text(verbatim: item.rawValue.capitalized)
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(preset == item.rawValue ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(preset == item.rawValue ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
            if preset == NotchSizePreset.custom.rawValue {
                SettingsDivider()
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(verbatim: "Size").font(.system(size: 13))
                        Spacer()
                        Text(verbatim: "\(Int((customScale * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $customScale, in: NotchSizePreset.customScaleRange, step: 0.05) { Text(verbatim: "Size") }
                        .labelsHidden()
                }
                .padding(.vertical, 4)
            }
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "Translucent background"), isOn: $translucent)
            SettingsDivider()
            SettingsToggleRow(Text(verbatim: "Show outline"), isOn: $outline)
        }
    }
}

/// 51c: reorder, hide, and choose the default opening page of the notch. Hiding the last shown page switches the notch off, after a warning.
private struct NotchPagesCard: View {
    @ObservedObject var store: AppSettingsStore
    @AppStorage(NotchPageLayout.defaultsKey) private var raw = ""
    @AppStorage(TeleprompterModel.enabledKey) private var teleprompter = false
    @AppStorage(CameraMirrorService.enabledKey) private var mirror = true
    @AppStorage(NotchPagingPolicy.pinnedDefaultPageKey) private var pinnedDefaultRaw: Int = -1
    @State private var pendingHide: NotchPage?

    private var layout: NotchPageLayout { NotchPageLayout(raw: raw) }
    /// Every page that exists right now, in the owner's order, hidden ones included.
    private var pages: [NotchPage] {
        layout.order.filter { NotchPage.visible(teleprompter: teleprompter, mirror: mirror, layout: NotchPageLayout()).contains($0) }
    }

    var body: some View {
        SettingsCard(Text("Notch Pages"), appearance: .quiet) {
            HStack {
                Text(verbatim: "Default Opening Page")
                    .font(.subheadline)
                Spacer()
                Picker(selection: Binding(
                    get: {
                        guard let page = NotchPage(rawValue: pinnedDefaultRaw)?.navigationPage,
                              pages.contains(page), !layout.hidden.contains(page) else { return -1 }
                        return page.rawValue
                    },
                    set: { pinnedDefaultRaw = $0 }
                )) {
                    Text("Automatic").tag(-1)
                    ForEach(pages.filter { !layout.hidden.contains($0) }) { page in
                        Text(verbatim: page.title).tag(page.rawValue)
                    }
                } label: { Text(verbatim: "Default Opening Page") }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
            }
            SettingsDivider()
            List {
                ForEach(pages) { page in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Label { Text(verbatim: page.title) } icon: { Image(systemName: page.symbol) }
                        Spacer()
                        Button { toggle(page) } label: {
                            Image(systemName: layout.hidden.contains(page) ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(Text(verbatim: (layout.hidden.contains(page) ? "Show " : "Hide ") + page.title))
                    }
                    .opacity(layout.hidden.contains(page) ? 0.45 : 1)
                }
                .onMove { from, to in
                    var moved = pages
                    moved.move(fromOffsets: from, toOffset: to)
                    raw = NotchPageLayout(order: moved + layout.order, hidden: layout.hidden).raw
                }
            }
            .listStyle(.plain)
            .scrollDisabled(true)
            .frame(height: CGFloat(pages.count) * 32 + 8)
            HStack {
                Button {
                    raw = ""
                    teleprompter = false
                    mirror = true
                    pinnedDefaultRaw = -1
                    if !store.notchIslandEnabled { store.setNotchIslandEnabled(true) }
                } label: {
                    Text(verbatim: "Show All & Reset Order")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
            }
            if !store.notchIslandEnabled {
                Text(verbatim: "The notch is off. Show a page to bring it back.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog(Text(verbatim: "Hide the last page?"), isPresented: Binding(get: { pendingHide != nil }, set: { if !$0 { pendingHide = nil } })) {
            Button(role: .destructive) { if let page = pendingHide { setHidden(page, true); store.setNotchIslandEnabled(false) } } label: {
                Text(verbatim: "Hide and turn the notch off")
            }
        } message: { Text(verbatim: "With every page hidden the notch has nothing to show, so it will be turned off.") }
    }

    private func toggle(_ page: NotchPage) {
        if layout.hidden.contains(page) {
            setHidden(page, false)
            if !store.notchIslandEnabled { store.setNotchIslandEnabled(true) }
        } else if pages.allSatisfy({ $0 == page || layout.hidden.contains($0) }) {
            pendingHide = page
        } else {
            setHidden(page, true)
        }
    }

    private func setHidden(_ page: NotchPage, _ hide: Bool) {
        var next = layout
        if hide { next.hidden.insert(page) } else { next.hidden.remove(page) }
        raw = next.raw
    }
}

private struct NotchWidgetPagesCard: View {
    @AppStorage(NotchWidgetPages.defaultsKey) private var raw = ""
    @State private var selectedID: UUID?
    @State private var wijetiWidgets: [String: InlineWidgetKind] = [:]
    @State private var name = ""
    @State private var fileFailed = false
    @Environment(\.undoManager) private var undoManager

    private var data: NotchWidgetPages? { NotchWidgetPages.decode(raw) }

    var body: some View {
        SettingsCard(Text("Widget Pages"), appearance: .quiet) {
            if let data {
                HStack {
                    TextField("Name", text: $name)
                    Button("Add") {
                        let page = NotchWidgetPages.Page(id: UUID(), name: trimmedName, widgets: [])
                        update { $0.pages.append(page) }
                        selectedID = page.id
                        name = ""
                    }
                    .disabled(trimmedName.isEmpty || trimmedName.count > 80 || data.pages.count >= NotchWidgetPages.pageLimit)
                }

                if !data.pages.isEmpty {
                    Picker("Widget Pages", selection: $selectedID) {
                        Text("Default").tag(UUID?.none)
                        ForEach(data.pages) { page in Text(verbatim: page.name).tag(Optional(page.id)) }
                    }
                    if let page = data.pages.first(where: { $0.id == selectedID }) {
                        pageEditor(page, data: data)
                    }
                }
                HStack {
                    if data.homeID != nil {
                        Button("Restore Built-in Home") { update { $0.homeID = nil } }
                    }
                    if data.dockID != nil {
                        Button("Remove Dock Pages") { update { $0.dockID = nil } }
                    }
                }
            } else {
                Text("Widget Pages Unavailable")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Import", action: importPages)
                Button("Export", action: exportPages).disabled(data?.pages.isEmpty != false)
            }
        }
        .onAppear { selectedID = data?.homeID }
        .wijetiWidgetCatalog($wijetiWidgets)
        .alert("Widget Pages Unavailable", isPresented: $fileFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func pageEditor(_ page: NotchWidgetPages.Page, data: NotchWidgetPages) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Rename") { edit(page.id) { $0.name = trimmedName }; name = "" }
                    .disabled(trimmedName.isEmpty || trimmedName.count > 80)
                Button("Copy") {
                    let copy = NotchWidgetPages.Page(id: UUID(), name: page.name, widgets: page.widgets)
                    update { $0.pages.append(copy) }
                    selectedID = copy.id
                }
                .disabled(data.pages.count >= NotchWidgetPages.pageLimit)
                Button("Delete", role: .destructive) {
                    update { $0.removePage(page.id) }
                    selectedID = nil
                }
            }

            HStack {
                Button("Move Up") { update { $0.movePage(page.id, by: -1) } }
                    .disabled(data.pages.first?.id == page.id)
                Button("Move Down") { update { $0.movePage(page.id, by: 1) } }
                    .disabled(data.pages.last?.id == page.id)
                if data.hiddenIDs.contains(page.id) {
                    Button("Show") { update { $0.hiddenIDs.remove(page.id) } }
                } else {
                    Button("Hide") { update { $0.hiddenIDs.insert(page.id) } }
                }
            }

            ForEach(Array(page.widgets.enumerated()), id: \.element) { index, id in
                HStack {
                    if let kind = NotchWidgetPages.kind(for: id) {
                        Label { Text(verbatim: kind.title) } icon: { Image(systemName: kind.symbol) }
                    } else if let kind = wijetiWidgets[id] {
                        kind.label
                        Text(verbatim: "Wijeti").foregroundStyle(.secondary)
                    } else {
                        Text("Widget Unavailable")
                    }
                    Text(NotchWidgetPages.kind(for: id).map(NotchWidgetPages.supportsDock) == true
                         || NotchWidgetPages.isWijetiID(id) ? "Dock" : "Notch")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Move Up", systemImage: "chevron.up") {
                        edit(page.id) { $0.widgets.swapAt(index, index - 1) }
                    }
                    .disabled(index == 0)
                    .labelStyle(.iconOnly)
                    Button("Move Down", systemImage: "chevron.down") {
                        edit(page.id) { $0.widgets.swapAt(index, index + 1) }
                    }
                    .disabled(index + 1 == page.widgets.count)
                    .labelStyle(.iconOnly)
                    Button("Remove", systemImage: "minus.circle") {
                        edit(page.id) { $0.widgets.removeAll { $0 == id } }
                    }
                    .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .draggable(page.id.uuidString + ":" + id)
                .dropDestination(for: String.self) { payloads, _ in
                    let prefix = page.id.uuidString + ":"
                    guard payloads.count == 1, let payload = payloads.first,
                          payload.hasPrefix(prefix), var next = self.data,
                          next.moveWidget(String(payload.dropFirst(prefix.count)), to: id, in: page.id),
                          let encoded = next.encoded() else { return false }
                    save(encoded)
                    return true
                }
            }
            HStack {
                Menu("Add") {
                    ForEach(NotchWidgetPages.catalog, id: \.self) { kind in
                        let id = NotchWidgetPages.id(for: kind)
                        Button { edit(page.id) { $0.widgets.append(id) } } label: {
                            Label { Text(verbatim: kind.title) } icon: { Image(systemName: kind.symbol) }
                        }
                        .disabled(page.widgets.contains(id))
                    }
                    if !wijetiWidgets.isEmpty {
                        Section {
                            ForEach(wijetiWidgets.keys.sorted(), id: \.self) { id in
                                Button { edit(page.id) { $0.widgets.append(id) } } label: {
                                    wijetiWidgets[id]?.label
                                }
                                .disabled(page.widgets.contains(id))
                            }
                        } header: {
                            Text(verbatim: "Wijeti")
                        }
                    }
                }
                .fixedSize()
                .disabled(page.widgets.count >= NotchWidgetPages.widgetLimit)
                Text(verbatim: "\(page.widgets.count) / \(NotchWidgetPages.widgetLimit)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Use as Home") { update { $0.homeID = page.id } }
                    .disabled(page.id == data.homeID || page.widgets.isEmpty || data.hiddenIDs.contains(page.id))
                Button("Use in Dock") { update { $0.dockID = page.id } }
                    .disabled(page.id == data.dockID || !NotchWidgetPages.canUseInDock(page) || data.hiddenIDs.contains(page.id))
            }
        }
    }

    private func edit(_ id: UUID, _ change: (inout NotchWidgetPages.Page) -> Void) {
        update { data in
            guard let index = data.pages.firstIndex(where: { $0.id == id }) else { return }
            change(&data.pages[index])
        }
    }

    private func importPages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let bytes = try file.read(upToCount: NotchWidgetPages.byteLimit + 1) ?? Data()
            guard !bytes.isEmpty, let text = String(data: bytes, encoding: .utf8),
                  let imported = NotchWidgetPages.decode(text) else {
                fileFailed = true
                return
            }
            save(text)
            selectedID = imported.homeID ?? imported.pages.first?.id
        } catch {
            fileFailed = true
        }
    }

    private func exportPages() {
        guard let raw = data?.encoded() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "katikati-widget-pages.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(raw.utf8).write(to: url, options: .atomic)
        } catch {
            fileFailed = true
        }
    }

    private func update(_ change: (inout NotchWidgetPages) -> Void) {
        guard var data else { return }
        change(&data)
        guard let next = data.encoded() else { return }
        save(next)
    }

    private func save(_ next: String) {
        guard next != raw else { return }
        let previous = raw
        let storage = $raw
        undoManager?.registerUndo(withTarget: UserDefaults.standard) { _ in
            storage.wrappedValue = previous
        }
        raw = next
    }
}

/// SLICE DP-2: Droppy glass material, accent theme, DropClip toggle, and shelf widget configuration.
private struct DroppyCustomizationCard: View {
    @AppStorage(DroppyShelfConfigStore.glassKey) private var glassRaw = DroppyGlassMaterial.dynamicGlass.rawValue
    @AppStorage(DroppyShelfConfigStore.accentKey) private var accentRaw = DroppyAccentTheme.oceanBlue.rawValue
    @AppStorage(DroppyShelfConfigStore.orderKey) private var orderRaw = ""
    @AppStorage(DroppyShelfConfigStore.hiddenKey) private var hiddenRaw = DroppyShelfConfigStore.encodeHidden(DroppyShelfConfigStore.defaultHidden)
    @AppStorage(NotchCompactHome.CompactCardOverflow.storageKey) private var compactOverflowRaw = NotchCompactHome.defaultOverflow.rawValue
    @AppStorage(NotchSurfaceAppearance.StorageKey.transparency) private var transparency = NotchSurfaceAppearance.defaultTransparency
    @AppStorage(DropClipPolicy.enabledKey) private var dropClipEnabled = true

    private var glassMaterial: DroppyGlassMaterial { DroppyGlassMaterial(rawValue: glassRaw) ?? .dynamicGlass }
    private var hiddenSet: Set<DroppyShelfWidgetKind> { DroppyShelfConfigStore.decodeHidden(hiddenRaw) }
    private var compactOverflow: NotchCompactHome.CompactCardOverflow {
        NotchCompactHome.CompactCardOverflow(rawValue: compactOverflowRaw) ?? NotchCompactHome.defaultOverflow
    }

    var body: some View {
        SettingsCard(
            Text("Droppy & Shelf"),
            note: Text("Configure notch glass material, shelf accent, DropClip pill, and visible shelf widgets."),
            appearance: .quiet
        ) {
            SettingsRow(Text("Glass Material")) {
                Picker(selection: Binding(
                    get: { glassMaterial },
                    set: { material in
                        glassRaw = material.rawValue
                        transparency = material.baseTransparency
                    }
                )) {
                    ForEach(DroppyGlassMaterial.allCases) { material in
                        Text(verbatim: material.title).tag(material)
                    }
                } label: { EmptyView() }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            SettingsDivider()
            VStack(alignment: .leading, spacing: 6) {
                Text("Accent Theme").font(.system(size: 13))
                HStack(spacing: 10) {
                    ForEach(DroppyAccentTheme.allCases) { theme in
                        Button { accentRaw = theme.rawValue } label: {
                            Circle()
                                .fill(NotchHexColor.rgba(theme.hex).color)
                                .frame(width: 22, height: 22)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                                .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2).padding(-3)
                                    .opacity(accentRaw == theme.rawValue ? 1 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(Text(verbatim: theme.title))
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.vertical, 4)
            SettingsDivider()
            SettingsToggleRow(Text("DropClip Selection Pill"), isOn: $dropClipEnabled)
            SettingsDivider()
            SettingsRow(Text("Compact Card Row")) {
                Picker(selection: Binding(
                    get: { compactOverflow },
                    set: { compactOverflowRaw = $0.rawValue }
                )) {
                    ForEach(NotchCompactHome.CompactCardOverflow.allCases) { mode in
                        Text(verbatim: mode.title).tag(mode)
                    }
                } label: { EmptyView() }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            Text("Choose how Tools cards fit in Compact.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SettingsDivider()
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Shelf Widgets").font(.system(size: 13))
                    Spacer()
                    Button {
                        orderRaw = DroppyShelfConfigStore.encodeOrder(DroppyShelfWidgetKind.allCases)
                        hiddenRaw = DroppyShelfConfigStore.encodeHidden(DroppyShelfConfigStore.defaultHidden)
                        glassRaw = DroppyGlassMaterial.dynamicGlass.rawValue
                        accentRaw = DroppyAccentTheme.oceanBlue.rawValue
                    } label: {
                        Text("Reset Shelf")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                ForEach(DroppyShelfWidgetKind.allCases) { kind in
                    SettingsToggleRow(
                        Text(verbatim: kind.title),
                        isOn: Binding(
                            get: { !hiddenSet.contains(kind) },
                            set: { visible in
                                var next = hiddenSet
                                if visible { next.remove(kind) } else { next.insert(kind) }
                                hiddenRaw = DroppyShelfConfigStore.encodeHidden(next)
                            }
                        )
                    )
                }
            }
        }
    }
}

private struct IslandPlaygroundSheet: View {
    @ObservedObject var store: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var bridge = IslandLiveBridge()
    @State private var simulatedTopology = "m5_oled"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Island Playground")
                    .font(.headline)
                Spacer()
                Button(String(localized: "Close")) {
                    bridge.clearPlayground()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            // Simulated screen backdrop + interactive Dynamic Island stage
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: simulatedTopology == "m5_oled"
                                ? [Color.black, Color(white: 0.08)]
                                : [Color(red: 0.1, green: 0.14, blue: 0.24), Color(red: 0.05, green: 0.06, blue: 0.1)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                IslandSurfaceView(driver: bridge.driver, registry: bridge.registry) {
                    Text(verbatim: "KatiKati Bento Suite")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                }
            }
            .frame(width: 520, height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 8) {
                Picker(selection: $simulatedTopology) {
                    Text(verbatim: "M5 OLED Touch").tag("m5_oled")
                    Text(verbatim: "M1-M4 Notch").tag("classic_notch")
                    Text(verbatim: "External Display").tag("external")
                } label: {
                    Text(verbatim: "Topology")
                }
                .pickerStyle(.segmented)
                .onChange(of: simulatedTopology) { _, next in
                    applyTopology(next)
                }
            }

            HStack(spacing: 8) {
                Button { bridge.runPlayground(.singleTimer) } label: { Text(verbatim: "Timer") }
                Button { bridge.runPlayground(.splitMusicAndTimer) } label: { Text(verbatim: "Split (Music + Timer)") }
                Button { bridge.runPlayground(.downloadAlert) } label: { Text(verbatim: "Download Alert") }
                Button { bridge.runPlayground(.aiAgentAndCall) } label: { Text(verbatim: "AI Agent + Call") }
                Button { bridge.runPlayground(.etaDelivery) } label: { Text(verbatim: "ETA Template") }
            }
            .buttonStyle(.bordered)

            HStack(spacing: 8) {
                Button { bridge.driver.store.expand() } label: { Text(verbatim: "Expand") }
                Button { bridge.driver.store.collapse() } label: { Text(verbatim: "Collapse") }
                Button { bridge.clearPlayground() } label: { Text(verbatim: "Reset Idle") }
                Spacer()
                Text(verbatim: "Tip: drag down from pill to test 1:1 rubber-banding")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
        }
        .padding(18)
        .frame(width: 560)
        .onAppear {
            applyTopology(simulatedTopology)
            bridge.runPlayground(.splitMusicAndTimer)
        }
    }

    private func applyTopology(_ id: String) {
        let topology: IslandDisplayTopology
        switch id {
        case "m5_oled":
            topology = IslandDisplayTopology.resolve(
                screenWidth: 1728,
                screenHeight: 1117,
                safeAreaTop: 46,
                auxLeftWidth: 798,
                auxRightWidth: 798,
                menuBarHeight: 46,
                isBuiltinDisplay: true,
                isOLED: true,
                supportsMultiTouch: true
            )
        case "classic_notch":
            topology = IslandDisplayTopology.resolve(
                screenWidth: 1728,
                screenHeight: 1117,
                safeAreaTop: 38,
                auxLeftWidth: 760,
                auxRightWidth: 760,
                menuBarHeight: 38,
                isBuiltinDisplay: true,
                isOLED: false,
                supportsMultiTouch: false
            )
        default:
            topology = IslandDisplayTopology.resolve(
                screenWidth: 2560,
                screenHeight: 1440,
                safeAreaTop: 0,
                auxLeftWidth: nil,
                auxRightWidth: nil,
                menuBarHeight: 24,
                isBuiltinDisplay: false,
                isOLED: false,
                supportsMultiTouch: false
            )
        }
        let touch = topology.isTouchOptimized(setting: store.islandTouchMode)
        bridge.driver.stageWidth = 520
        bridge.driver.keylineSetting = topology.keylineSetting(userEnabled: store.islandKeylineEnabled)
        bridge.driver.updateDisplayTopology(topology, touchEnabled: touch, nonNotchBehavior: store.islandNonNotchBehavior)
    }
}

private struct LiquidExtrasSettingsRows: View {
    @AppStorage(LiquidExtrasKeys.sportsEnabled) private var sportsEnabled = false
    @AppStorage(LiquidExtrasKeys.videoInIslandEnabled) private var videoInIslandEnabled = true
    @AppStorage(LiquidExtrasKeys.notificationsEnabled) private var notificationsEnabled = true

    var body: some View {
        LiquidAgentHookToggleRow()
        SettingsDivider()
        SettingsToggleRow(Text("Sports Scores"), isOn: $sportsEnabled)
            .help(Text("Show live ESPN scoreboard balls for followed leagues."))
        SettingsDivider()
        SettingsToggleRow(Text("Video in Island"), isOn: $videoInIslandEnabled)
            .help(Text("Allow mirroring browser video inside the Liquid Notch."))
        SettingsDivider()
        SettingsToggleRow(Text("Notch Notifications"), isOn: $notificationsEnabled)
            .help(Text("Show transient event alerts inside the Liquid Notch."))
    }
}

private struct NotchStylePreviewGallery: View {
    @Binding var selected: LiveIslandSkin
    let isEnabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A single eight-up row cut the names to "Compact…", "Dynamic I…", "Workspac…" once the
        // Settings window narrowed. The grid drops to a second row instead, and a name may use two
        // lines, so every preset reads in full at the narrowest window the panel allows.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
            ForEach(LiveIslandSkin.allCases, id: \.self) { skin in
                let active = selected == skin
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85)) { selected = skin }
                } label: {
                    VStack(spacing: 6) {
                        thumbnail(for: skin)
                            .frame(height: 36)
                            .allowsHitTesting(false)
                        titleText(for: skin)
                            .font(.system(size: 11, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .primary : .secondary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(active ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: active ? 1.5 : 1)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .opacity(isEnabled ? 1 : 0.45)
        .padding(.top, 4)
    }

    private func titleText(for skin: LiveIslandSkin) -> some View {
        Text(skin.title)
    }

    @ViewBuilder
    private func thumbnail(for skin: LiveIslandSkin) -> some View {
        switch skin {
        case .liquid:
            HStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black)
                    HStack {
                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor).frame(width: 8, height: 8)
                        Spacer()
                        HStack(spacing: 1) {
                            Capsule().fill(Color.accentColor).frame(width: 1.5, height: 5)
                            Capsule().fill(Color.accentColor).frame(width: 1.5, height: 9)
                            Capsule().fill(Color.accentColor).frame(width: 1.5, height: 6)
                        }
                    }
                    .padding(.horizontal, 5)
                }
                .frame(width: 56, height: 18)
                Circle().fill(Color.black)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                    .overlay(Circle().fill(Color.accentColor).frame(width: 5, height: 5))
                    .frame(width: 14, height: 14)
            }
        case .workspace, .lintel, .spacious:
            NotchAdaptivePreview(skin: skin)
                .padding(4)
                .frame(width: 68, height: 28)
                .background(.black, in: RoundedRectangle(cornerRadius: 6))
        case .boring:
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black)
                    .overlay(
                        HStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.22))
                            RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.14))
                        }
                        .padding(4)
                    )
                    .frame(width: 68, height: 28)
            }
        case .classic:
            let size = NotchGeometry.previewSize(for: skin, expanded: true)
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black)
                .overlay(
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.35)).frame(width: 12, height: 12)
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.16)).frame(height: 6)
                    }
                    .padding(.horizontal, 6)
                )
                .aspectRatio(size.width / size.height, contentMode: .fit)
                .frame(width: 60)
        case .funNotch:
            VStack(spacing: 3) {
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.18)).frame(width: 26, height: 12)
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.12)).frame(width: 14, height: 12)
                }
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.10)).frame(width: 14, height: 9)
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.10)).frame(width: 14, height: 9)
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.10)).frame(width: 12, height: 9)
                }
            }
            .padding(5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black))
        case .dynamicIsland:
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.34)))
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .overlay(
                    HStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.20))
                        RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.12))
                    }
                    .padding(4)
                )
                .frame(width: 68, height: 28)
        }
    }
}
