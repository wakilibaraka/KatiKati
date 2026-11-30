import SwiftUI

/// The Settings window's layout: sidebar on the left, the selected page scrolling on the right.
/// Nothing here is a fixed size; the window is freely resizable and `SettingsLayoutClass` decides
/// what the current size can show (Docs/SETTINGS_REDESIGN_PLAN.md §1).
struct SettingsShell: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject var coordinator: SettingsCoordinator
    @ObservedObject var tabState: SettingsTabState
    let onShowWelcomeGuide: () -> Void

    @State private var focusSearch = 0
    @StateObject private var draft = SettingsDraft()
    @State private var confirmRevert = false
    @State private var rowTitles: [String] = []
    @State private var pulseRow: String?
    @State private var unavailableRow: String?
    @State private var notchPreviewDisplayID: CGDirectDisplayID?
    @State private var wingDisplayUUID: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("com.katikati.settings.sidebarCompact") private var forcedCompact = false
    @AppStorage("com.katikati.settings.stage") private var stageRaw = SettingsStagePreference.top.rawValue
    @AppStorage("com.katikati.settings.stageFraction") private var stageFraction = Double(SettingsStageSize.defaultFraction)
    @AppStorage(ControlCenterSurfaceMode.storageKey) private var controlCenterSurface = ControlCenterSurfaceMode.default.rawValue

    private var stagePreference: SettingsStagePreference { SettingsStagePreference(rawValue: stageRaw) ?? .top }

    var body: some View {
        GeometryReader { proxy in
            let layout = SettingsLayoutClass.resolve(
                windowWidth: proxy.size.width,
                windowHeight: proxy.size.height,
                sidebarForcedIcons: forcedCompact,
                stagePreference: tabState.selected.showsStage ? stagePreference : .off
            )
            HStack(spacing: 0) {
                SettingsSidebar(
                    tabState: tabState,
                    isCompact: layout.sidebar == .icons,
                    forcedCompact: $forcedCompact,
                    focusSearch: focusSearch
                )
                Divider()
                let pageWidth = proxy.size.width - (layout.sidebar == .icons
                    ? SettingsMetrics.sidebarCollapsedWidth : SettingsMetrics.sidebarWidth)
                content(layout: layout, pageWidth: pageWidth, size: CGSize(width: pageWidth, height: proxy.size.height))
            }
        }
        .background(keyboardShortcuts)
        .environment(\.settingsWingDisplay, $wingDisplayUUID)
        .alert(Text("Revert all changes?"), isPresented: $confirmRevert) {
            Button("Revert and Restart", role: .destructive) { draft.revertAndRelaunch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Settings changed since you opened this window go back to their earlier values. KatiKati restarts to apply them.")
        }
    }

    /// ⌘F focuses search and ⌘1…⌘8 jump to the sidebar groups.
    private var keyboardShortcuts: some View {
        ZStack {
            Button { forcedCompact = false; focusSearch += 1 } label: { EmptyView() }.keyboardShortcut("f", modifiers: .command)
            ForEach(Array(SettingsGroup.allCases.compactMap { $0.tabs.first }.enumerated()), id: \.offset) { index, tab in
                Button { tabState.selected = tab } label: { EmptyView() }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    @ViewBuilder
    private func content(layout: SettingsLayoutClass, pageWidth: CGFloat, size: CGSize) -> some View {
        let page = ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                    Color.clear.frame(height: 0).id("settings-page-start")
                    SettingsPageColumn(
                        store: store,
                        coordinator: coordinator,
                        tabState: tabState,
                        notchPreviewDisplayID: $notchPreviewDisplayID,
                        onShowWelcomeGuide: onShowWelcomeGuide
                    )
                }
                .padding(.top, 8)
            }
            .environment(\.settingsPulseRow, pulseRow)
            .onPreferenceChange(SettingsRowTitlesKey.self) { rowTitles = $0 }
            .environment(\.settingsFindQuery, tabState.findQuery)
            .onChange(of: tabState.selected) { _, _ in
                unavailableRow = nil
                pulseRow = nil
                reader.scrollTo("settings-page-start", anchor: .top)
            }
            .onChange(of: tabState.subsections[tabState.selected]) { _, _ in
                unavailableRow = nil
                pulseRow = nil
                reader.scrollTo("settings-page-start", anchor: .top)
            }
            .task(id: tabState.findQuery) {
                await jumpToFoundRow(reader, query: tabState.findQuery)
            }
        }
        VStack(spacing: 10) {
            header
            if let unavailableRow {
                HStack {
                    Text("The matching control is currently unavailable.")
                    Text(unavailableRow).fontWeight(.semibold)
                    Spacer(minLength: 0)
                    Button { self.unavailableRow = nil } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Dismiss"))
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, SettingsMetrics.paneMargin)
            }
            stageLayout(layout: layout, page: page, pageWidth: pageWidth,
                        size: CGSize(width: size.width, height: max(0, size.height - 62)))
        }
        .background(SettingsTimeGlow())
    }

    @ViewBuilder
    private func stageLayout<P: View>(layout: SettingsLayoutClass, page: P, pageWidth: CGFloat, size: CGSize) -> some View {
        switch layout.stage {
        case .top:
            let length = SettingsStageSize.length(fraction: stageFraction, available: size.height)
            VStack(spacing: 0) {
                SettingsStage(store: store, expandsNotch: tabState.selected == .notch, tab: tabState.selected, notchPreviewDisplayID: notchPreviewDisplayID) {
                    selectPreviewControl($0)
                }.frame(height: length)
                SettingsStageHandle(axis: .horizontal, fraction: $stageFraction, available: size.height, length: length)
                page.environment(\.settingsLiveWindowWidth, pageWidth).environment(\.settingsStageVisible, true)
            }
        case .side:
            let stageWidth = SettingsStageSize.length(fraction: stageFraction, available: size.width)
            HStack(spacing: 0) {
                page.environment(\.settingsLiveWindowWidth, pageWidth - stageWidth).environment(\.settingsStageVisible, true)
                SettingsStageHandle(axis: .vertical, fraction: $stageFraction, available: size.width, length: stageWidth)
                SettingsStage(store: store, expandsNotch: tabState.selected == .notch, tab: tabState.selected, notchPreviewDisplayID: notchPreviewDisplayID) {
                    selectPreviewControl($0)
                }.frame(width: stageWidth)
            }
        case .hidden:
            page.environment(\.settingsLiveWindowWidth, pageWidth)
        }
    }

    private func selectPreviewControl(_ label: String) {
        if let result = SettingsSearchIndex.results(for: label, in: [tabState.selected]).first(where: { $0.row != nil }),
           let section = result.section {
            tabState.subsections[result.tab] = section
        }
        tabState.findQuery = label
    }

    private func jumpToFoundRow(_ reader: ScrollViewProxy, query: String) async {
        guard !query.isEmpty else { return }
        try? await Task.sleep(for: .milliseconds(220))
        guard !Task.isCancelled else { return }
        let title = rowTitles.first {
            $0.caseInsensitiveCompare(query) == .orderedSame
                || Bundle.main.localizedString(forKey: $0, value: $0, table: nil).caseInsensitiveCompare(query) == .orderedSame
        } ?? rowTitles.first { $0.localizedCaseInsensitiveContains(query) }
        unavailableRow = title == nil ? Bundle.main.localizedString(forKey: query, value: query, table: nil) : nil
        let prerequisite = SettingsSearchIndex.prerequisite(for: query, on: tabState.selected)
        guard let target = title ?? rowTitles.first(where: { $0 == prerequisite }) else {
            tabState.findQuery = ""
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.4)) { reader.scrollTo(target, anchor: .center) }
        pulseRow = target
        tabState.findQuery = ""
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if pulseRow == target { pulseRow = nil } }
    }

    private var header: some View {
        let tab = tabState.selected
        return HStack(spacing: 12) {
            Image(systemName: tab.symbolName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tab.hueColor.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title)
                    .font(.system(size: 24, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                // Resolved in `SettingsTab.subtitle`; drawn verbatim, never re-localized.
                if !tab.subtitle.isEmpty {
                    Text(tab.subtitle).font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if !draft.changedKeys.isEmpty {
                Button("Revert Changes") { confirmRevert = true }
                    .help(Text("Undo every change made since Settings opened"))
            }
            if [.launcher, .commandBar, .sideDeck].contains(tab)
                || (tab == .controlCenter && !ControlCenterHosting.resolve(ControlCenterSurfaceMode.parse(controlCenterSurface)).standaloneShowsBackgroundActivity) {
                Button("Open") { AppDelegate.shared?.openSettingsPreview(tab) }
                    .help(tab.title)
            }
            if tab.showsStage { stagePicker }
        }
        .padding(.horizontal, SettingsMetrics.paneMargin)
        .padding(.top, 14)
    }

    private var stagePicker: some View {
        Picker(selection: $stageRaw) {
            Image(systemName: "rectangle.topthird.inset.filled").tag(SettingsStagePreference.top.rawValue)
                .accessibilityLabel(Text("Preview on top"))
            Image(systemName: "rectangle.rightthird.inset.filled").tag(SettingsStagePreference.side.rawValue)
                .accessibilityLabel(Text("Preview on the side"))
            Image(systemName: "eye.slash").tag(SettingsStagePreference.off.rawValue)
                .accessibilityLabel(Text("Hide preview"))
        } label: {
            Text("Preview position")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 120)
        .help(Text("Preview position"))
    }
}

struct SettingsSubsections<Section: RawRepresentable & Hashable, Content: View>: View where Section.RawValue == String {
    @ObservedObject var tabState: SettingsTabState
    let sections: [Section]
    let title: (Section) -> Text
    @ViewBuilder let content: (Section) -> Content

    var body: some View {
        let tab = tabState.selected
        if let first = sections.first {
            let selection = Binding<Section>(
                get: { sections.first { $0.rawValue == tabState.subsections[tab] } ?? first },
                set: { tabState.subsections[tab] = $0.rawValue }
            )
            VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
                ViewThatFits(in: .horizontal) {
                    picker(selection).pickerStyle(.segmented)
                    picker(selection).pickerStyle(.menu)
                }
                content(selection.wrappedValue)
            }
        }
    }

    private func picker(_ selection: Binding<Section>) -> some View {
        Picker(selection: selection) {
            ForEach(sections, id: \.self) { title($0).tag($0) }
        } label: {
            Text("Sections")
        }
        .labelsHidden()
    }
}

/// What changed in UserDefaults since Settings opened, and a way back. The store has no reload path
/// (85 published properties set up in `init`), so Revert restores the keys and relaunches.
/// shortcut: Data blobs and `com.katikati.settings.` layout keys are skipped, so history stores and
/// window layout survive; per-section Revert needs a key-to-section map, add it when asked for.
@MainActor
final class SettingsDraft: ObservableObject {
    @Published private(set) var changedKeys: [String] = []
    private let baseline: [String: Any]
    private var observer: NSObjectProtocol?
    private var refreshWork: DispatchWorkItem?

    init(defaults: UserDefaults = .standard) {
        baseline = Self.settingsValues(defaults)
        observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh(defaults) }
        }
    }

    deinit {
        refreshWork?.cancel()
        observer.map(NotificationCenter.default.removeObserver)
    }

    private func scheduleRefresh(_ defaults: UserDefaults) {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.refreshWork = nil
            self?.refresh(defaults)
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private static func settingsValues(_ defaults: UserDefaults) -> [String: Any] {
        guard let id = Bundle.main.bundleIdentifier, let domain = defaults.persistentDomain(forName: id) else { return [:] }
        return domain.filter { !($0.value is Data) && !$0.key.hasPrefix("com.katikati.settings.") }
    }

    private func refresh(_ defaults: UserDefaults) {
        let now = Self.settingsValues(defaults)
        let keys = Set(baseline.keys).union(now.keys).filter { key in
            switch (baseline[key] as? NSObject, now[key] as? NSObject) {
            case let (a?, b?): return !a.isEqual(b)
            case (nil, nil): return false
            default: return true
            }
        }.sorted()
        if keys != changedKeys { changedKeys = keys }
    }

    /// Writes the baseline back for every changed key, then relaunches so the store reads it fresh.
    func revertAndRelaunch(defaults: UserDefaults = .standard) {
        for key in changedKeys {
            if let old = baseline[key] { defaults.set(old, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
        defaults.synchronize()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 0.5; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? process.run()
        NSApp.terminate(nil)
    }
}
