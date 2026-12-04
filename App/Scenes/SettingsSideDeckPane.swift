import SwiftUI

/// SD-8: Settings › Side Deck — the shell's own preferences and the edge swap it shares with the Edge
/// Bar. Every control writes `SideDeckConfig`, so this pane, the resting handle and the panel cannot
/// disagree about the keys.
struct SettingsSideDeckPane: View {
    @ObservedObject var store: AppSettingsStore
    /// The deck's stored shell, read once: every control here owns its field and writes it back.
    @State private var config = SideDeckConfig.migrating()
    @AppStorage(SideDeckConfig.sizePresetKey) private var sizePreset: SideDeckConfig.SizePreset = .standard

    var body: some View {
        SettingsCard(
            Text("Side Deck"),
            note: Text("Placement, width, and how the deck opens.")
        ) {
            SettingsPickerRow(Text("Edge"), selection: Binding(
                get: { config.side },
                set: { move(to: $0) }
            )) {
                Text("Left").tag(SideDeckConfig.Side.left)
                Text("Right").tag(SideDeckConfig.Side.right)
            }
            SettingsDivider()
            SettingsButtonRow(Text("Swap Left / Right Sides")) { swapSides() }
            SettingsDivider()
            // SV-1: the new look is the default; Classic restores the deck as it shipped.
            SettingsPickerRow(Text("Style"), selection: Binding(
                get: { config.stylePreset },
                set: { config.stylePreset = $0; config.write() }
            )) {
                ForEach(SideDeckStylePreset.allCases, id: \.self) { preset in
                    Text(verbatim: preset.title).tag(preset)
                }
            }
            SettingsDivider()
            SettingsPickerRow(Text("Size Preset"), selection: $sizePreset) {
                ForEach(SideDeckConfig.SizePreset.allCases, id: \.self) { preset in
                    preset.title.tag(preset)
                }
            }
            SettingsDivider()
            SettingsSliderRow(
                Text("Size"),
                value: config.width,
                range: SideDeckConfig.widthRange,
                step: 10,
                valueText: "\(Int(config.width)) pt",
                set: { value in
                    config.width = value
                    config.write()
                }
            )
            .disabled(sizePreset != .standard)
            SettingsDivider()
            SettingsToggleRow(Text("Edge Activation"), isOn: binding(\.edgeActivation))
            SettingsDivider()
            SettingsToggleRow(Text("Identity Strip"), isOn: binding(\.identityStrip))
            SettingsDivider()
            SettingsSliderRow(
                Text("Open Dwell"),
                value: config.dwell,
                range: SideDeckConfig.dwellRange,
                step: 0.02,
                valueText: String(format: "%.2f s", config.dwell),
                set: { value in
                    config.dwell = value
                    config.write()
                }
            )
            .disabled(!config.edgeActivation)
            SettingsDivider()
            SettingsToggleRow(Text("Weather Handle"), isOn: binding(\.mergedWeatherHandle))
                .disabled(!config.edgeActivation)
            SettingsDivider()
            SettingsToggleRow(Text("Edge Controls"), isOn: binding(\.edgeControls))
                .disabled(config.stylePreset == .classic)
            SettingsDivider()
            SettingsPickerRow(Text("Default Page"), selection: Binding(
                get: { config.defaultTab },
                set: { config.defaultTab = $0; config.write() }
            )) {
                ForEach(SideDeckTab.allCases, id: \.self) { tab in
                    Text(verbatim: tab.title).tag(tab)
                }
            }
            SettingsDivider()
            SettingsPickerRow(Text("Vertical Dock Collision"), selection: Binding(
                get: { config.verticalDockCollision },
                set: { config.verticalDockCollision = $0; config.write() }
            )) {
                Text("Open Inward").tag(SideDeckConfig.VerticalDockCollision.inward)
                Text("Opposite Edge").tag(SideDeckConfig.VerticalDockCollision.oppositeEdge)
                Text("Centered").tag(SideDeckConfig.VerticalDockCollision.centered)
            }
            SettingsDivider()
            SettingsPickerRow(Text("Display"), selection: Binding(
                get: { config.pinnedDisplayUUID ?? "" },
                set: { config.pinnedDisplayUUID = $0.isEmpty ? nil : $0; config.write() }
            )) {
                Text("Auto (Follow Focus)").tag("")
                ForEach(Array(NSScreen.screens.enumerated()), id: \.offset) { idx, screen in
                    if let uuid = DisplayIdentity.uuidString(for: screen) {
                        Text(verbatim: screen.localizedName.isEmpty ? "Display \(idx + 1)" : screen.localizedName)
                            .tag(uuid)
                    }
                }
            }
        }
        .onChange(of: sizePreset) { config.sizePreset = sizePreset }
    }

    private func binding(_ key: WritableKeyPath<SideDeckConfig, Bool>) -> Binding<Bool> {
        Binding(get: { config[keyPath: key] },
                set: {
                    config[keyPath: key] = $0
                    config.write()
                })
    }

    /// Picking an edge moves the Edge Bar to the other one: each surface owns one edge, never both.
    private func move(to side: SideDeckConfig.Side) {
        config.side = side
        config.write()
        store.setEdgePrimarySide(side == .left ? .right : .left)
    }

    private func swapSides() {
        SideDeckSettings.swapSides(store: store)
        config = SideDeckConfig.stored()
    }
}

extension SideDeckConfig.SizePreset {
    var title: Text {
        switch self {
        case .compact: return Text("Compact")
        case .standard: return Text("Standard")
        case .expanded: return Text("Expanded")
        case .fullScreen: return Text("Full Screen")
        }
    }
}

enum SideDeckSettings {
    /// The one shared swap: both panes call this, so the two surfaces always exchange edges together.
    @MainActor
    static func swapSides(store: AppSettingsStore) {
        var config = SideDeckConfig.migrating()
        let swapped = SideDeckEdgeSwap.exchange(.init(deck: config.side, edgeBar: store.edgePrimarySide))
        config.side = swapped.deck
        config.write()
        store.setEdgePrimarySide(swapped.edgeBar)
    }
}
