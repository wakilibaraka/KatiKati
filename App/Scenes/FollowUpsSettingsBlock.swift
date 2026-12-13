import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The eight follow-up surfaces that need a real screen. They live together on Settings › Labs so each
/// control reads and writes the same core rule the tests cover, without adding a second source of truth.
struct FollowUpsSettingsBlock: View {
    @ObservedObject var tabState: SettingsTabState
    @ObservedObject private var calendar = ProductivityServices.shared.calendar
    @ObservedObject private var shelf = AppDelegate.shared?.shelfStore ?? FollowUpsFallbackShelf.shared

    @State private var paletteQuery = ""
    @State private var tapeEnabled = UserDefaults.standard.object(forKey: Self.tapeKey) as? Bool ?? true
    @State private var baseline: PresetSnapshot?
    @State private var differences: [PresetDifference] = []
    @State private var beforePreset = NotchPresetID.full
    @State private var afterPreset = NotchPresetID.liquid
    @State private var collection = ShelfSmartCollection.all
    @State private var captureText = ""
    @State private var inbox = FollowUpsPersistence.loadInbox()
    @AppStorage("com.katikati.followups.energy") private var energyRaw = EnergyMode.balanced.rawValue
    @State private var manifests = FollowUpsPersistence.loadPlugins()
    @State private var pluginError: String?

    private static let tapeKey = "com.katikati.shelf.tapeScrolling"
    private static let baselineKey = "com.katikati.followups.presetBaseline"

    private var paletteEntries: [PaletteEntry] {
        let settings = SettingsTab.allCases.map {
            PaletteEntry(id: "setting.\($0.rawValue)", title: $0.title, subtitle: String(localized: "Settings"),
                         kind: .setting, route: $0.rawValue)
        }
        let pages = NotchPage.allCases.map {
            PaletteEntry(id: "page.\($0.rawValue)", title: $0.title, subtitle: String(localized: "Notch"),
                         kind: .page, route: String($0.rawValue))
        }
        let items = shelf.items.prefix(50).map {
            PaletteEntry(id: "shelf.\($0.path)", title: ($0.path as NSString).lastPathComponent,
                         subtitle: String(localized: "Shelf"), kind: .shelf, route: $0.path)
        }
        return settings + pages + items
    }

    private var paletteResults: [PaletteEntry] {
        Array(UnifiedPalette.search(paletteEntries, query: paletteQuery).prefix(8))
    }

    private var meetingSlots: [MeetingSlot] {
        calendar.events.map {
            MeetingSlot(id: $0.id, title: $0.title, start: $0.start, end: $0.end, isAllDay: $0.isAllDay)
        }
    }

    private var tapeContext: ShelfTapeContext {
        ShelfTapeContext(hasFullScreenApp: false, isMissionControl: false,
                         isSpaceTransitioning: false,
                         reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private var shelfFiles: [(path: String, size: Int64)] {
        shelf.items.map { item in
            let size = (try? URL(fileURLWithPath: item.path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return (item.path, Int64(size))
        }
    }

    private var smartPaths: [String] {
        ShelfIntelligence.filter(collection, files: shelfFiles)
    }

    private var currentSnapshot: PresetSnapshot {
        let id = NotchPresetID(storedValue: UserDefaults.standard.string(forKey: "com.katikati.liveIsland.notchSkin") ?? "") ?? .liquid
        let descriptor = NotchPresetRegistry.descriptor(for: id)
        let visible = NotchPage.visible().map(\.title)
        return PresetSnapshot(
            preset: descriptor?.title ?? id.storedValue,
            expandedWidth: Double(descriptor?.openSize.width ?? 0),
            expandedHeight: Double(descriptor?.openSize.height ?? 0),
            collapsedWidth: Double(NotchGeometry.fallbackNotchWidth),
            collapsedHeight: Double(NotchGeometry.fallbackHeight),
            pages: visible,
            hudOnlyExternal: descriptor?.capabilities.supportsCompactExternal ?? false
        )
    }

    private var comparison: [PresetDifference] { differences }

    var body: some View {
        SettingsCard(Text("Unified Palette")) {
            SettingsRow(Text("Search")) {
                TextField("Search", text: $paletteQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                    .accessibilityLabel(Text("Search"))
            }
            ForEach(paletteResults) { entry in
                SettingsDivider()
                Button {
                    if entry.kind == .setting, let tab = SettingsTab(rawValue: entry.route) {
                        tabState.selected = tab
                    } else if entry.kind == .page {
                        tabState.selected = .notch
                    }
                } label: {
                    HStack {
                        Text(verbatim: entry.title).lineLimit(1)
                        Spacer()
                        Text(verbatim: entry.subtitle).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: entry.title))
            }
            if paletteResults.isEmpty {
                SettingsRow(Text("No matches")) { EmptyView() }
            }
        }

        SettingsCard(Text("Meeting Inbox")) {
            if let next = MeetingTimeline.next(in: meetingSlots, now: Date()) {
                SettingsRow(Text(verbatim: next.slot.title)) {
                    Text(verbatim: MeetingTimeline.shortLabel(next) ?? "")
                        .foregroundStyle(.secondary)
                }
            } else {
                SettingsRow(Text("No upcoming meetings")) { EmptyView() }
            }
            ForEach(MeetingTimeline.inbox(meetingSlots, now: Date())) { slot in
                SettingsDivider()
                SettingsRow(Text(verbatim: slot.title)) {
                    Text(verbatim: slot.start.formatted(date: .omitted, time: .shortened))
                        .foregroundStyle(.secondary)
                }
            }
        }

        SettingsCard(Text("Tape-style Scrolling")) {
            SettingsToggleRow(Text("Enable Tape-style Scrolling"), isOn: Binding(
                get: { tapeEnabled },
                set: {
                    tapeEnabled = $0
                    UserDefaults.standard.set($0, forKey: Self.tapeKey)
                }
            ))
            SettingsDivider()
            SettingsRow(Text("Fullscreen")) {
                Text(tapeEnabled && ShelfTapePolicy.allowsScrolling(tapeContext)
                     ? String(localized: "Allowed")
                     : String(localized: "Blocked"))
                    .foregroundStyle(.secondary)
            }
        }

        SettingsCard(Text("Preset Comparison")) {
            SettingsPickerRow(Text("Before"), selection: Binding(
                get: { beforePreset },
                set: { beforePreset = $0 }
            )) {
                ForEach(NotchPresetRegistry.available) { descriptor in
                    Text(verbatim: descriptor.title ?? descriptor.id.storedValue).tag(descriptor.id)
                }
            }
            SettingsDivider()
            SettingsPickerRow(Text("After"), selection: Binding(
                get: { afterPreset },
                set: { afterPreset = $0 }
            )) {
                ForEach(NotchPresetRegistry.available) { descriptor in
                    Text(verbatim: descriptor.title ?? descriptor.id.storedValue).tag(descriptor.id)
                }
            }
            SettingsDivider()
            SettingsButtonRow(Text("Compare")) {
                let before = NotchPresetRegistry.descriptor(for: beforePreset)
                let after = NotchPresetRegistry.descriptor(for: afterPreset)
                let beforeSnapshot = PresetSnapshot(
                    preset: before?.title ?? beforePreset.storedValue,
                    expandedWidth: Double(before?.openSize.width ?? 0),
                    expandedHeight: Double(before?.openSize.height ?? 0),
                    collapsedWidth: Double(NotchGeometry.fallbackNotchWidth),
                    collapsedHeight: Double(NotchGeometry.fallbackHeight),
                    pages: NotchPage.visible().map(\.title),
                    hudOnlyExternal: before?.capabilities.supportsCompactExternal ?? false
                )
                let afterSnapshot = PresetSnapshot(
                    preset: after?.title ?? afterPreset.storedValue,
                    expandedWidth: Double(after?.openSize.width ?? 0),
                    expandedHeight: Double(after?.openSize.height ?? 0),
                    collapsedWidth: Double(NotchGeometry.fallbackNotchWidth),
                    collapsedHeight: Double(NotchGeometry.fallbackHeight),
                    pages: NotchPage.visible().map(\.title),
                    hudOnlyExternal: after?.capabilities.supportsCompactExternal ?? false
                )
                baseline = beforeSnapshot
                differences = PresetComparison.differences(before: beforeSnapshot, after: afterSnapshot)
                if let data = try? JSONEncoder().encode(beforeSnapshot) {
                    UserDefaults.standard.set(data, forKey: Self.baselineKey)
                }
            }
            if comparison.isEmpty {
                SettingsRow(Text("No differences")) { EmptyView() }
            } else {
                ForEach(comparison, id: \.field) { difference in
                    SettingsDivider()
                    SettingsRow(Text(verbatim: difference.field)) {
                        // A page list or a long value used to run past the row and clip. It wraps
                        // under the label now instead.
                        Text(verbatim: "\(difference.before) → \(difference.after)")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        SettingsCard(Text("Smart Collections")) {
            SettingsPickerRow(Text("Shelf"), selection: $collection) {
                Text("All").tag(ShelfSmartCollection.all)
                Text("Duplicates").tag(ShelfSmartCollection.duplicates)
                Text("Large Files").tag(ShelfSmartCollection.large)
                Text("Recent").tag(ShelfSmartCollection.recent)
            }
            SettingsDivider()
            SettingsRow(Text(verbatim: "\(smartPaths.count)")) {
                Text(verbatim: collection.rawValue).foregroundStyle(.secondary)
            }
            ForEach(smartPaths.prefix(4), id: \.self) { path in
                SettingsDivider()
                SettingsRow(Text(verbatim: (path as NSString).lastPathComponent)) { EmptyView() }
            }
        }

        SettingsCard(Text("Quick Capture Inbox")) {
            SettingsRow(Text("Quick Capture")) {
                HStack(spacing: 6) {
                    TextField("Quick Capture", text: $captureText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                        .accessibilityLabel(Text("Quick Capture"))
                    Button("Add") {
                        if inbox.addText(captureText) != nil {
                            captureText = ""
                            FollowUpsPersistence.saveInbox(inbox)
                        }
                    }
                    .buttonStyle(SettingsGelButtonStyle())
                    Button("Add Image") { addImage() }
                        .buttonStyle(SettingsGelButtonStyle())
                }
            }
            ForEach(inbox.items.prefix(4)) { item in
                SettingsDivider()
                SettingsRow(Text(verbatim: item.text.isEmpty ? (item.imagePath ?? "") : item.text)) {
                    Text(verbatim: item.kind.rawValue).foregroundStyle(.secondary)
                }
            }
        }

        SettingsCard(Text("Energy")) {
            SettingsPickerRow(Text("Energy"), selection: $energyRaw) {
                ForEach(EnergyMode.allCases, id: \.rawValue) { mode in
                    Text(verbatim: mode.rawValue.capitalized).tag(mode.rawValue)
                }
            }
            SettingsDivider()
            SettingsRow(Text("Polling")) {
                Text(verbatim: String(format: "%.0fs", energy.suggestedInterval))
                    .foregroundStyle(.secondary)
            }
        }

        SettingsCard(Text("Plugins")) {
            SettingsRow(Text("Import Plugin")) {
                Button("Import Plugin…") { importPlugin() }
                    .buttonStyle(SettingsGelButtonStyle())
            }
            ForEach(manifests, id: \.id) { manifest in
                SettingsDivider()
                SettingsRow(Text(verbatim: manifest.name)) {
                    Text(verbatim: manifest.pageTitle).foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text(verbatim: "\(manifest.name), \(manifest.pageTitle)"))
            }
            if manifests.isEmpty {
                SettingsDivider()
                SettingsRow(Text("No plugins")) { EmptyView() }
            }
            if let pluginError {
                SettingsDivider()
                SettingsRow(Text(verbatim: pluginError)) { EmptyView() }
            }
        }
        .onAppear {
            calendar.startEvents(requestAccess: false)
            if let data = UserDefaults.standard.data(forKey: Self.baselineKey),
               let saved = try? JSONDecoder().decode(PresetSnapshot.self, from: data) {
                baseline = saved
            }
        }
    }

    private var energy: EnergyMode {
        EnergyMode(rawValue: energyRaw) ?? .balanced
    }

    private func addImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if inbox.addImage(path: url.path) != nil {
            FollowUpsPersistence.saveInbox(inbox)
        }
    }

    private func importPlugin() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        let data = panel.urls.compactMap { try? Data(contentsOf: $0) }
        let accepted = NotchPluginManifest.accepted(from: data)
        pluginError = accepted.count == data.count ? nil : String(localized: "Some plugins were not valid.")
        manifests = accepted
        FollowUpsPersistence.savePlugins(accepted)
    }
}

private enum FollowUpsFallbackShelf {
    @MainActor static let shared = ShelfStore()
}

private enum FollowUpsPersistence {
    static let inboxKey = "com.katikati.followups.quickCapture"
    static let pluginKey = "com.katikati.followups.plugins"

    static func loadInbox() -> QuickCaptureInbox {
        guard let data = UserDefaults.standard.data(forKey: inboxKey),
              let value = try? JSONDecoder().decode(QuickCaptureInbox.self, from: data) else { return QuickCaptureInbox() }
        return value
    }

    static func saveInbox(_ inbox: QuickCaptureInbox) {
        guard let data = try? JSONEncoder().encode(inbox) else { return }
        UserDefaults.standard.set(data, forKey: inboxKey)
    }

    static func loadPlugins() -> [NotchPluginManifest] {
        guard let data = UserDefaults.standard.data(forKey: pluginKey),
              let value = try? JSONDecoder().decode([NotchPluginManifest].self, from: data) else { return [] }
        return value
    }

    static func savePlugins(_ plugins: [NotchPluginManifest]) {
        guard let data = try? JSONEncoder().encode(plugins) else { return }
        UserDefaults.standard.set(data, forKey: pluginKey)
    }
}

// MARK: - Surface cards

/// Shelf settings: the tape-style scrolling gate and its current fullscreen state.
struct TapeStyleSettingsCard: View {
    @AppStorage("com.katikati.shelf.tapeScrolling") private var enabled = true

    private var context: ShelfTapeContext {
        ShelfTapeContext(hasFullScreenApp: false, isMissionControl: false,
                         isSpaceTransitioning: false,
                         reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    var body: some View {
        SettingsCard(Text("Tape-style Scrolling")) {
            SettingsToggleRow(Text("Enable Tape-style Scrolling"), isOn: $enabled)
            SettingsDivider()
            SettingsRow(Text("Fullscreen")) {
                Text(enabled && ShelfTapePolicy.allowsScrolling(context)
                     ? String(localized: "Allowed")
                     : String(localized: "Blocked"))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Notch settings: compare two registered presets by name, size, pages and external HUD support.
struct PresetComparisonSettingsCard: View {
    @State private var beforePreset = NotchPresetID.full
    @State private var afterPreset = NotchPresetID.liquid
    @State private var differences: [PresetDifference] = []

    private func snapshot(_ id: NotchPresetID) -> PresetSnapshot {
        let descriptor = NotchPresetRegistry.descriptor(for: id)
        return PresetSnapshot(
            preset: descriptor?.title ?? id.storedValue,
            expandedWidth: Double(descriptor?.openSize.width ?? 0),
            expandedHeight: Double(descriptor?.openSize.height ?? 0),
            collapsedWidth: Double(NotchGeometry.fallbackNotchWidth),
            collapsedHeight: Double(NotchGeometry.fallbackHeight),
            pages: NotchPage.visible().map(\.title),
            hudOnlyExternal: descriptor?.capabilities.supportsCompactExternal ?? false
        )
    }

    var body: some View {
        SettingsCard(Text("Preset Comparison")) {
            SettingsPickerRow(Text("Before"), selection: $beforePreset) {
                ForEach(NotchPresetRegistry.available) { descriptor in
                    Text(verbatim: descriptor.title ?? descriptor.id.storedValue).tag(descriptor.id)
                }
            }
            SettingsDivider()
            SettingsPickerRow(Text("After"), selection: $afterPreset) {
                ForEach(NotchPresetRegistry.available) { descriptor in
                    Text(verbatim: descriptor.title ?? descriptor.id.storedValue).tag(descriptor.id)
                }
            }
            SettingsDivider()
            SettingsButtonRow(Text("Compare")) {
                differences = PresetComparison.differences(before: snapshot(beforePreset), after: snapshot(afterPreset))
            }
            if differences.isEmpty {
                SettingsRow(Text("No differences")) { EmptyView() }
            } else {
                ForEach(differences, id: \.field) { difference in
                    SettingsDivider()
                    SettingsRow(Text(verbatim: difference.field)) {
                        // A page list or a long value used to run past the row and clip. It wraps
                        // under the label now instead.
                        Text(verbatim: "\(difference.before) → \(difference.after)")
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// Desktop performance: the persisted energy mode and the polling interval it suggests.
struct EnergySettingsCard: View {
    @AppStorage("com.katikati.followups.energy") private var raw = EnergyMode.balanced.rawValue

    private var mode: EnergyMode { EnergyMode(rawValue: raw) ?? .balanced }

    var body: some View {
        SettingsCard(Text("Energy")) {
            SettingsPickerRow(Text("Energy"), selection: $raw) {
                ForEach(EnergyMode.allCases, id: \.rawValue) { mode in
                    Text(verbatim: mode.rawValue.capitalized).tag(mode.rawValue)
                }
            }
            SettingsDivider()
            SettingsRow(Text("Polling")) {
                Text(verbatim: String(format: "%.0fs", mode.suggestedInterval))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Labs: import and list the manifest-only plugin pages this build accepts.
struct PluginManifestSettingsCard: View {
    @State private var manifests = FollowUpsPersistence.loadPlugins()
    @State private var error: String?

    var body: some View {
        SettingsCard(Text("Plugins")) {
            SettingsRow(Text("Import Plugin")) {
                Button("Import Plugin…") { importPlugin() }
                    .buttonStyle(SettingsGelButtonStyle())
            }
            ForEach(manifests, id: \.id) { manifest in
                SettingsDivider()
                SettingsRow(Text(verbatim: manifest.name)) {
                    Text(verbatim: manifest.pageTitle).foregroundStyle(.secondary)
                }
                .accessibilityLabel(Text(verbatim: "\(manifest.name), \(manifest.pageTitle)"))
            }
            if manifests.isEmpty {
                SettingsDivider()
                SettingsRow(Text("No plugins")) { EmptyView() }
            }
            if let error {
                SettingsDivider()
                SettingsRow(Text(verbatim: error)) { EmptyView() }
            }
        }
    }

    private func importPlugin() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        let data = panel.urls.compactMap { try? Data(contentsOf: $0) }
        let accepted = NotchPluginManifest.accepted(from: data)
        error = accepted.count == data.count ? nil : String(localized: "Some plugins were not valid.")
        manifests = accepted
        FollowUpsPersistence.savePlugins(accepted)
    }
}
