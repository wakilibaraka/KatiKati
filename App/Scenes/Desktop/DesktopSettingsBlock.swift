import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Desktop Folder Boxes configuration block mounted under Settings › Widgets.
struct DesktopSettingsBlock: View {
    @ObservedObject var store: AppSettingsStore
    var section: SettingsPageSection = .desktop
    @ObservedObject private var manager = DesktopCanvasManager.shared

    @AppStorage(DesktopCanvasConfig.enabledKey) private var enabled = true
    @AppStorage(DesktopCanvasConfig.snapGapKey) private var snapGap = DesktopCanvasConfig.defaultSnapGap
    @AppStorage(DesktopCanvasConfig.edgeMarginKey) private var edgeMargin = DesktopCanvasConfig.defaultEdgeMargin
    @AppStorage(DesktopCanvasConfig.doubleClickDesktopKey) private var doubleClickDesktop = false
    @AppStorage(DesktopCanvasConfig.showOnAllSpacesKey) private var showOnAllSpaces = true
    @AppStorage(DesktopCanvasConfig.materialStyleKey) private var materialStyleRaw = DesktopBoxMaterialStyle.inheritDock.rawValue
    @AppStorage(DesktopCanvasConfig.dockClearanceKey) private var dockClearanceRaw = DockClearance.keepClear.rawValue
    @AppStorage(DesktopCanvasConfig.overlapKey) private var overlapRaw = WidgetOverlap.spread.rawValue
    @AppStorage(DesktopCanvasConfig.defaultCapsuleModeKey) private var defaultCapsuleModeRaw = "expanded"

    var body: some View {
        switch section {
        case .desktop:
            boxesSettings
            if enabled { DesktopHowToCard() }
        case .search:
            if enabled { DesktopSearchSettingsCard() }
        case .performance:
            if enabled { DesktopPerformanceSettingsCard() }
        case .displays:
            if enabled, let coordinator = manager.activeCoordinator {
                DesktopDisplaysSettingsCard(boxStore: coordinator.store, coordinator: coordinator)
            }
        default:
            if enabled { layoutSettings }
        }
        if !enabled && section != .desktop {
            SettingsCard { SettingsNote(Text("Enable Desktop Boxes")) }
        }
    }

    private var boxesSettings: some View {
        SettingsCard(Text("Desktop Boxes")) {
            SettingsToggleRow(
                Text("Enable Desktop Boxes"),
                isOn: $enabled,
                info: String(localized: "Pin real Finder folders as floating glass boxes on your desktop.")
            )
            .onChange(of: enabled) { _, _ in
                AppDelegate.shared?.syncDesktopCanvasState()
            }

            if enabled, let coordinator = manager.activeCoordinator {
                SettingsDivider()
                DesktopBoxesManageRows(boxStore: coordinator.store, coordinator: coordinator)
            }
        }
    }

    @ViewBuilder
    private var layoutSettings: some View {
            let duplicated = ShortcutConflicts.duplicated(store.shortcutBindings)
            SettingsCard(Text("Quick Reveal & Shortcuts")) {
                SettingsRow(Text(verbatim: SettingsLayoutPane.shortcutActionName(.desktopQuickReveal))) {
                    ShortcutActionControls(store: store, action: .desktopQuickReveal, duplicated: duplicated)
                }
                SettingsDivider()
                SettingsRow(Text(verbatim: SettingsLayoutPane.shortcutActionName(.desktopToggleHidden))) {
                    ShortcutActionControls(store: store, action: .desktopToggleHidden, duplicated: duplicated)
                }
                SettingsDivider()
                SettingsToggleRow(Text("Double-Click Blank Desktop to Hide Boxes"), isOn: $doubleClickDesktop)
            }

            SettingsCard(Text("Desktop Layout")) {
                SettingsSliderRow(
                    Text("Snap Gap"),
                    value: snapGap,
                    range: DesktopCanvasConfig.snapGapRange,
                    step: 2,
                    valueText: "\(Int(snapGap)) pt"
                ) { snapGap = $0 }
                SettingsDivider()
                SettingsSliderRow(
                    Text("Edge Margin"),
                    value: edgeMargin,
                    range: DesktopCanvasConfig.edgeMarginRange,
                    step: 2,
                    valueText: "\(Int(edgeMargin)) pt"
                ) { edgeMargin = $0 }
                SettingsDivider()
                SettingsToggleRow(Text("Show on All Spaces"), isOn: $showOnAllSpaces)
                SettingsDivider()
                // The default keeps boxes and Wijeti widgets out from behind Dock II. The forced
                // mode is all-or-nothing and says so, in the note and in a toast when it is picked.
                SettingsSegmentedRow(
                    Text("Dock Clearance"),
                    selection: $dockClearanceRaw,
                    note: dockClearanceRaw == DockClearance.allowUnderDock.rawValue
                        ? Text("Boxes may sit behind Dock II and be covered while it is visible.")
                        : nil
                ) {
                    Text("Keep Clear").tag(DockClearance.keepClear.rawValue)
                    Text("Under Dock").tag(DockClearance.allowUnderDock.rawValue)
                }
                .onChange(of: dockClearanceRaw) { _, raw in
                    AppDelegate.shared?.applyPlacementPolicy(
                        dockClearance: raw, overlap: overlapRaw, announce: true
                    )
                }
                SettingsDivider()
                SettingsSegmentedRow(
                    Text("Widget Overlap"),
                    selection: $overlapRaw,
                    note: overlapRaw == WidgetOverlap.stack.rawValue
                        ? Text("New boxes land on top of the existing ones instead of finding a free spot.")
                        : nil
                ) {
                    Text("Spread").tag(WidgetOverlap.spread.rawValue)
                    Text("Stack").tag(WidgetOverlap.stack.rawValue)
                }
                .onChange(of: overlapRaw) { _, raw in
                    AppDelegate.shared?.applyPlacementPolicy(
                        dockClearance: dockClearanceRaw, overlap: raw, announce: true
                    )
                }
            }

            SettingsCard(Text("Desktop Appearance")) {
                SettingsPickerRow(Text("Default Box Material"), selection: $materialStyleRaw) {
                    Text("Inherit Dock").tag(DesktopBoxMaterialStyle.inheritDock.rawValue)
                    Text("Frosted Glass").tag(DesktopBoxMaterialStyle.frostedGlass.rawValue)
                    Text("Tinted Glass").tag(DesktopBoxMaterialStyle.tintedGlass.rawValue)
                    Text("Solid Card").tag(DesktopBoxMaterialStyle.solidCard.rawValue)
                    Text("Clear").tag(DesktopBoxMaterialStyle.clearMinimal.rawValue)
                }
            }

    }

    private var capsuleSettings: some View {
            SettingsCard(Text("Capsule Mode")) {
                SettingsPickerRow(Text("New Widget Default"), selection: $defaultCapsuleModeRaw) {
                    Text("Full Window").tag("expanded")
                    Text("Floating Capsule").tag("capsule")
                }
                .help(String(localized: "Sets the initial display mode for newly added widgets."))
                if let coordinator = manager.activeCoordinator, !coordinator.store.items.isEmpty {
                    SettingsDivider()
                    SettingsButtonRow(Text("Collapse All to Capsule")) {
                        coordinator.collapseAllToCapsule()
                    }
                    SettingsDivider()
                    SettingsButtonRow(Text("Expand All to Window")) {
                        coordinator.expandAllFromCapsule()
                    }
                }
            }
    }

}

private struct DesktopBoxesManageRows: View {
    @ObservedObject var boxStore: DesktopBoxStore
    let coordinator: DesktopCanvasCoordinator

    @State private var hasOrganizeUndo = DesktopAutoOrganizeExecutor.loadLastUndoRecord() != nil
    @State private var migrationError: String?

    private var boxes: [DesktopWidgetItem] {
        boxStore.items.filter { $0.kind.isSupportedDesktopBox }
    }

    var body: some View {
        SettingsRow(
            Text("Folder Boxes"),
            note: boxes.isEmpty
                ? Text("Desktop stays clean until you add a folder box.")
                : nil
        ) {
            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: SettingsMetrics.controlSpacing) {
                    Button("Add Folder Box…") { coordinator.presentAddFolderBoxPanel() }
                        .buttonStyle(SettingsGelButtonStyle())
                    Button("Create Starter Box") { coordinator.createStarterInboxBox() }
                        .buttonStyle(SettingsGelButtonStyle())
                        .help(Text(verbatim: "~/KatiKati/Inbox"))
                }
                HStack(spacing: SettingsMetrics.controlSpacing) {
                    Button("Create Managed Box") { coordinator.createManagedBox() }
                        .buttonStyle(SettingsGelButtonStyle())
                    Button("Auto-Organize Folder…") {
                        coordinator.presentAutoOrganizeSheet()
                    }
                    .buttonStyle(SettingsGelButtonStyle())
                    if hasOrganizeUndo {
                        Button("Undo Last Organize") {
                            _ = coordinator.undoLastAutoOrganize()
                            hasOrganizeUndo = DesktopAutoOrganizeExecutor.loadLastUndoRecord() != nil
                        }
                        .buttonStyle(SettingsGelButtonStyle())
                    }
                }
            }
        }
        .onAppear {
            hasOrganizeUndo = DesktopAutoOrganizeExecutor.loadLastUndoRecord() != nil
        }

        if let migrationError {
            SettingsDivider()
            Text(verbatim: migrationError)
                .font(.caption)
                .foregroundStyle(.red)
        }

        ForEach(boxes) { item in
            SettingsDivider()
            SettingsRow(
                Text(verbatim: item.title),
                note: item.backingPath.map { Text(verbatim: ($0 as NSString).abbreviatingWithTildeInPath) }
            ) {
                HStack(spacing: 6) {
                    if item.isManagedFolder {
                        Text("Managed")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(.quaternary))

                        Button {
                            migrationError = coordinator.exportManagedBox(id: item.id)
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderless)
                        .help(Text("Export to Folder…"))
                        .accessibilityLabel(Text("Export to Folder…"))
                    } else {
                        Button {
                            migrationError = coordinator.convertToManagedBox(id: item.id)
                        } label: {
                            Image(systemName: "internaldrive")
                        }
                        .buttonStyle(.borderless)
                        .help(Text("Convert to Managed Storage"))
                        .accessibilityLabel(Text("Convert to Managed Storage"))
                    }

                    Button {
                        coordinator.setCapsuleMode(
                            item.capsuleMode == .expanded ? .capsule : .expanded,
                            for: item.id
                        )
                    } label: {
                        Image(systemName: item.capsuleMode == .expanded ? "pip.enter" : "pip.exit")
                    }
                    .buttonStyle(.borderless)
                    .help(item.capsuleMode == .expanded ? Text("Collapse to Capsule") : Text("Expand to Window"))
                    .accessibilityLabel(item.capsuleMode == .expanded ? Text("Collapse to Capsule") : Text("Expand to Window"))

                    Button {
                        coordinator.toggleWidgetHidden(id: item.id)
                    } label: {
                        Image(systemName: item.isHidden ? "eye" : "eye.slash")
                    }
                    .buttonStyle(.borderless)
                    .help(item.isHidden ? Text("Show Box") : Text("Hide Box"))
                    .accessibilityLabel(item.isHidden ? Text("Show Box") : Text("Hide Box"))

                    Button {
                        coordinator.revealWidgetInFinder(id: item.id)
                    } label: {
                        Image(systemName: "folder")
                    }
                    .buttonStyle(.borderless)
                    .help(Text("Show in Finder"))
                    .accessibilityLabel(Text("Show in Finder"))

                    Button(role: .destructive) {
                        coordinator.removeWidget(id: item.id)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .help(Text("Remove Box"))
                    .accessibilityLabel(Text("Remove Box"))
                }
            }
        }
    }
}

/// Unified desktop search options (Phase 66A–B): result cap and Spotlight exclusion paths.
private struct DesktopSearchSettingsCard: View {
    @AppStorage(DesktopSearchConfig.resultLimitKey)
    private var resultLimit = DesktopSearchConfig.defaultResultLimit
    @AppStorage(DesktopSearchConfig.excludedPathsKey) private var excludedPaths = ""

    var body: some View {
        SettingsCard(Text("Desktop Search")) {
            SettingsStepperRow(
                Text("Result Limit"),
                value: Binding(
                    get: { Double(resultLimit) },
                    set: { resultLimit = DesktopSearchConfig.clampedResultLimit(Int($0)) }
                ),
                in: Double(DesktopSearchConfig.resultLimitRange.lowerBound)...Double(DesktopSearchConfig.resultLimitRange.upperBound),
                step: 10,
                readout: "\(resultLimit)"
            )
            SettingsDivider()
            SettingsEditorRow(
                Text("Excluded Paths"),
                text: $excludedPaths,
                placeholder: Text(verbatim: "~/Library/Caches\n~/Projects/archive"),
                height: 70
            )
            SettingsDivider()
            SettingsButtonRow(Text("Open Search")) {
                DesktopSearchPanelController.shared.present()
            }
        }
    }
}

/// Plain-language usage notes for everything on the Desktop page.
private struct DesktopHowToCard: View {
    var body: some View {
        SettingsCard(Text("How to Use")) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Folder boxes: drop files in, drag to reorder, double-click the title to rename, press Space for Quick Look.")
                Text("Capsule mode: collapse any box to a pill from its ellipsis menu; hover to peek, or dock it to a screen edge.")
                Text("Quick Reveal: press the shortcut below to bring every box to the front, Esc to dismiss.")
                Text("Drag a box by its title bar; hold Control to move them all, Option-drag one onto another to group them as tabs.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
