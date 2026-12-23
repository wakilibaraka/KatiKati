import SwiftUI

// Phase 6 Layout tab. Every geometry the user sees here comes from `IslandLayoutSolver`
// through `LayoutThumbnailModel`; every control writes an existing `AppSettingsStore`
// setter whose `@Published` value the panel coordinator already relayouts on, so changes
// apply without a relaunch.

/// One mode drawn from the solver: a muted screen with the islands sitting on its bottom edge.

/// Bottom-edge presets for the segmented control. `custom` = any slider value that is
/// neither preset; picking it keeps the current value (or nudges off a preset).
enum BottomEdgeChoice: Hashable {
    case floating, hugging, custom

    init(gap: CGFloat) {
        switch gap {
        case PanelLayoutMetrics.floatingBottomGap: self = .floating
        case PanelLayoutMetrics.huggingBottomGap: self = .hugging
        default: self = .custom
        }
    }
}

struct SettingsLayoutPane: View {
    @ObservedObject var store: AppSettingsStore
    @ObservedObject var keyGuard = KeyGuardService.shared
    @ObservedObject var notifMove = NotificationMoveService.shared
    @ObservedObject var notifMirror = NotificationMirrorService.shared
    @State var newPresetName = ""
    /// Slice G: the widget catalog's search query. Empty shows the reorderable module list as before.
    @State var widgetQuery = ""
    /// Fine-tune starts collapsed: styles + Size/Spacing cover the common choices (Phase 11f).
    @State var showsFineTune = false
    /// The Shortcuts page's find field (Phase 12 A4). Localized titles only, so it matches what
    /// the reader sees in every language.
    @State var shortcutFilter = ""
    /// The two long runs on the Shortcuts page start collapsed: the 26 assignments are 1066 pt
    /// against the page's 986 pt (measured live 2026-10-15), so the page only fits the window with
    /// them closed. `expandedWhileFiltering` opens them for a find query, so search still reaches
    /// every row — nothing is dropped, it is one click (or one keystroke) away.
    @AppStorage(ShortcutHold.defaultsKey) var holdSeconds = 0.5
    @State var showsFeatureShortcuts = false
    @State var showsSnapHotkeys = false
    @State var showsTilingShortcuts = false

    /// SCU-3: the bindings list's band chips and preset menu.
    @State var shortcutCategoryFilter: ShortcutCategory?
    @State var showsOnlyConflicts = false
    /// The Edge Bars page's Custom item list (one row per item). Collapsed by default — see its card.
    @State var showsEdgeItems = false
    /// Control Center edge; the panel reads it at each open (Phase 16n). The literal duplicates
    /// `ControlCenterPanelController.sideKey` — that file is app-target-only, and this pane also
    /// compiles into the test target.
    @AppStorage("com.katikati.controlcenter.side") var controlCenterSideRaw = EdgeSide.right.rawValue
    /// The same stored pair the panel reads, so the Widgets editor follows panel edits and presets.
    @AppStorage(ControlCenterPreset.storageKey) var controlCenterPresetRaw = ControlCenterPreset.default.rawValue
    @AppStorage(ControlCenterLayoutCodec.storageKey) var controlCenterLayoutRaw = ""
    @AppStorage("com.katikati.dial.enabled") var dialEnabled: Bool = true
    @AppStorage("com.katikati.dial.theme") var dialThemeRaw: String = RadialDialTheme.lilacGlass.rawValue
    @AppStorage("com.katikati.dial.mouseTrigger") var dialMouseTriggerRaw: String = RadialMouseTrigger.off.rawValue
    @AppStorage("com.katikati.dial.triggerMode") var dialTriggerModeRaw: String = RadialTriggerMode.tapToggle.rawValue
    @AppStorage(RadialDialConfigStore.trackpadTriggerKey) var dialTrackpadTriggerRaw: String = RadialTrackpadEdgeTrigger.off.rawValue
    @State var dialNodes: [RadialSliceNode] = RadialDialConfigStore.loadNodes()
    @State var dialEditPath: [String] = []
    /// Phase 32b: the dock widgets' motion language (Dock Items tab since 2026-10-20).
    @AppStorage(WidgetMotionPreset.storageKey) var dockMotion: WidgetMotionPreset = .default
    @AppStorage("com.katikati.widgets.fabStyle") var fabStyleRaw: String = "gauge"
    /// Slice B: how many Dock pins the last Import added, and the injected importer itself (nil = hidden row).
    @State var importedDockPinCount = 0
    /// Slice DA-2: the three dock feedback styles, stored under keys the chips already read.
    @AppStorage(DockHoverAnimationStyle.defaultsKey) var hoverAnimationRaw = DockHoverAnimationStyle.none.rawValue
    @AppStorage(DockPressAnimationStyle.defaultsKey) var pressAnimationRaw = DockPressAnimationStyle.tactileSquish.rawValue
    @AppStorage(DockRunningIndicatorStyle.defaultsKey) var runningIndicatorRaw = DockRunningIndicatorStyle.macDot.rawValue
    @Environment(\.importDockPins) var importDockPins
    @Environment(\.dockProfileActions) var dockProfileActions
    @Environment(\.settingsStageVisible) var stageVisible
    @Environment(\.settingsFindQuery) var settingsFindQuery



    /// Width styles are fitted to: the screen the dock is on (main until it reports).
    var dockScreenWidth: CGFloat { NSScreen.main?.frame.width ?? LayoutThumbnailModel.referenceScreen.width }

    /// Phase 12e — one pane, several tabs: Appearance embeds the dock geometry, Widgets takes
    /// the widget list, presets and styles.
    /// One mode per Settings page: the input pages (keyboard shortcuts, keyboard, mouse, gestures,
    /// quit & close) share this pane, so a row is written once and the sidebar splits the audience.
    enum Mode {
        case radialDial, shortcuts, keyboard, visualizer, mouse, gestures, quitApps
        case widgets, barWidgets, edgeBars, geometry, chips, launcher, controlCenter, notifications
    }
    var mode: Mode = .shortcuts
    var dockSection: DockLayoutSection? = nil
    var detailSection: SettingsPageSection? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsMetrics.sectionSpacing) {
            if mode == .widgets {
                widgetSections
            } else if mode == .barWidgets {
                barWidgetSections
            } else if mode == .edgeBars {
                edgeBarSections
            } else if mode == .geometry {
                geometrySections
            } else if mode == .chips {
                chipSections
            } else if mode == .launcher {
                launcherSections
            } else if mode == .controlCenter {
                controlCenterSections
            } else if mode == .notifications {
                notificationSections
            } else if mode == .gestures {
                gestureSections
            } else if mode == .keyboard {
                keyboardSections
            } else if mode == .visualizer {
                visualizerSections
            } else if mode == .mouse {
                mouseSections
            } else if mode == .quitApps {
                quitSections
            } else if mode == .radialDial {
                radialDialSections
            } else {
                shortcutSections
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            let hidden = LauncherStore(url: LauncherStore.defaultURL).load().hidden
            launcherHiddenCount = hidden.count
            launcherHiddenIDs = Set(hidden)
        }
    }

    /// The fifteen snap zones in the four groups the page captions (Halves, Quarters, Thirds,
    /// Full). One list, so the page and its "is anything left after filtering" check cannot drift,
    /// and `Tests/Unit/ShortcutsTests.swift` pins that it is every snap zone exactly once.
    static let snapHotkeyGroups: [[ShortcutAction]] = [
        [.snapLeftHalf, .snapRightHalf, .snapTopHalf, .snapBottomHalf],
        [.snapTopLeft, .snapTopRight, .snapBottomLeft, .snapBottomRight],
        [.snapLeftThird, .snapCenterThird, .snapRightThird, .snapLeftTwoThirds, .snapRightTwoThirds],
        [.snapTopThird, .snapMiddleThird, .snapBottomThird, .snapTopTwoThirds, .snapBottomTwoThirds],
        [.snapCenter, .snapMaximize, .snapNextDisplay],
    ]

    /// Matching is on the localized name, so a search for what the reader sees works in all twelve
    /// languages. The rule itself is static and pinned by `Tests/Unit/ShortcutsTests.swift`.
    static func shortcutMatches(_ name: String, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        // `localizedStandardContains` is the comparison a search field wants: case- and
        // diacritic-insensitive, so typing "cafe" finds "Café".
        return name.localizedStandardContains(trimmed)
    }

    /// The action's name in one place, as a `String`: the row label, the VoiceOver label and the
    /// find field all need the same text, and a search field can only match a string
    /// (`String(localized:)` keeps the literal visible to `Scripts/check_localization.py`). Static,
    /// so `Tests/Unit/ShortcutsTests.swift` can pin that no two actions wear one name.
    static func shortcutActionName(_ action: ShortcutAction) -> String {
        switch action {
        case .launcher: return String(localized: "Launcher")
        case .pinboard: return String(localized: "Control Center")
        case .quickSettings: return String(localized: "Quick Settings")
        case .keepAwake: return String(localized: "Keep Awake")
        case .drawer: return String(localized: "Drawer")
        case .notchTools: return String(localized: "Notch Tools")
        case .weather: return String(localized: "Weather")
        case .clock: return String(localized: "Clock")
        case .commandBar: return String(localized: "Command Bar")
        case .translate: return String(localized: "Translate")
        // Phase 26a snap zones
        case .showCheatSheet: return String(localized: "Show Shortcuts Cheat Sheet")
        case .clipboardMenu: return String(localized: "Cursor Clipboard Menu")
        case .snapLeftHalf: return String(localized: "Snap Left Half")
        case .snapRightHalf: return String(localized: "Snap Right Half")
        case .snapTopHalf: return String(localized: "Snap Top Half")
        case .snapBottomHalf: return String(localized: "Snap Bottom Half")
        case .snapTopLeft: return String(localized: "Snap Top-Left")
        case .snapTopRight: return String(localized: "Snap Top-Right")
        case .snapBottomLeft: return String(localized: "Snap Bottom-Left")
        case .snapBottomRight: return String(localized: "Snap Bottom-Right")
        case .snapLeftThird: return String(localized: "Snap Left Third")
        case .snapCenterThird: return String(localized: "Snap Center Third")
        case .snapRightThird: return String(localized: "Snap Right Third")
        case .snapLeftTwoThirds: return String(localized: "Snap Left Two-Thirds")
        case .snapRightTwoThirds: return String(localized: "Snap Right Two-Thirds")
        case .snapTopThird: return String(localized: "Snap Top Third")
        case .snapMiddleThird: return String(localized: "Snap Middle Third")
        case .snapBottomThird: return String(localized: "Snap Bottom Third")
        case .snapTopTwoThirds: return String(localized: "Snap Top Two-Thirds")
        case .snapBottomTwoThirds: return String(localized: "Snap Bottom Two-Thirds")
        case .snapCenter: return String(localized: "Snap Center")
        case .snapMaximize: return String(localized: "Snap Maximize")
        case .snapNextDisplay: return String(localized: "Move to Next Display")
        // Loop parity incremental geometry and frame history.
        case .windowLarger: return String(localized: "Make Window Larger")
        case .windowSmaller: return String(localized: "Make Window Smaller")
        case .windowGrowTop: return String(localized: "Grow Window Up")
        case .windowGrowBottom: return String(localized: "Grow Window Down")
        case .windowGrowLeft: return String(localized: "Grow Window Left")
        case .windowGrowRight: return String(localized: "Grow Window Right")
        case .windowShrinkTop: return String(localized: "Shrink Window from Top")
        case .windowShrinkBottom: return String(localized: "Shrink Window from Bottom")
        case .windowShrinkLeft: return String(localized: "Shrink Window from Left")
        case .windowShrinkRight: return String(localized: "Shrink Window from Right")
        case .windowMoveUp: return String(localized: "Move Window Up")
        case .windowMoveDown: return String(localized: "Move Window Down")
        case .windowMoveLeft: return String(localized: "Move Window Left")
        case .windowMoveRight: return String(localized: "Move Window Right")
        case .snapUndo: return String(localized: "Undo Window Move")
        case .snapRestoreInitial: return String(localized: "Restore Initial Window Frame")
        case .windowStash: return String(localized: "Stash or Restore Window")
        case .windowInspector: return String(localized: "Window Inspector")
        case .cursorNextDisplay: return String(localized: "Jump to Next Display")
        // Phase 26b tiling actions
        case .toggleTiling: return String(localized: "Toggle Tiling")
        case .cycleTilingLayout: return String(localized: "Cycle Tiling Layout")
        case .tilingFocusNext: return String(localized: "Focus Next Tile")
        case .tilingFocusPrevious: return String(localized: "Focus Previous Tile")
        case .tilingSwapNext: return String(localized: "Swap with Next Tile")
        case .tilingSwapPrevious: return String(localized: "Swap with Previous Tile")
        case .tilingGrowMain: return String(localized: "Grow Main Tile")
        case .tilingShrinkMain: return String(localized: "Shrink Main Tile")
        case .tilingFlipMain: return String(localized: "Flip Main Tile Side")
        case .tilingFloatFocused: return String(localized: "Float Focused Window")
        case .tilingRetileAll: return String(localized: "Retile All Windows")
        // Workspaces (W-6). Digits and arrows read the same in every language, so these rows need
        // no new localization entries and the 15-locale gate stays green.
        case .workspace1: return "1"
        case .workspace2: return "2"
        case .workspace3: return "3"
        case .workspace4: return "4"
        case .workspace5: return "5"
        case .workspace6: return "6"
        case .workspace7: return "7"
        case .workspace8: return "8"
        case .workspace9: return "9"
        case .workspace10: return "10"
        case .workspaceMove1: return "⇧1"
        case .workspaceMove2: return "⇧2"
        case .workspaceMove3: return "⇧3"
        case .workspaceMove4: return "⇧4"
        case .workspaceMove5: return "⇧5"
        case .workspaceMove6: return "⇧6"
        case .workspaceMove7: return "⇧7"
        case .workspaceMove8: return "⇧8"
        case .workspaceMove9: return "⇧9"
        case .workspaceMove10: return "⇧10"
        case .workspaceNext: return "→"
        case .workspacePrevious: return "←"
        case .workspaceMoveNext: return "⇧→"
        case .workspaceMovePrevious: return "⇧←"
        // Ribbon (scrolling strip)
        case .stripFocusNext: return String(localized: "Focus Next Column")
        case .stripFocusPrevious: return String(localized: "Focus Previous Column")
        case .stripMoveNext: return String(localized: "Move Column Right")
        case .stripMovePrevious: return String(localized: "Move Column Left")
        case .stripCycleWidth: return String(localized: "Cycle Column Width")
        case .stripStackLeft: return String(localized: "Stack Into Left Column")
        case .stripToggleTabs: return String(localized: "Toggle Column Tabs")
        case .stripTabNext: return String(localized: "Next Tab")
        case .stripTabPrevious: return String(localized: "Previous Tab")
        case .ribbonChain: return String(localized: "Chain")
        case .ribbonHalves: return String(localized: "Halves")
        case .ribbonTwoPlusOne: return String(localized: "2 + 1")
        case .ribbonOnePlusTwo: return String(localized: "1 + 2")
        case .ribbonThirds: return String(localized: "Thirds")
        case .ribbonQuarters: return String(localized: "Quarters")
        case .ribbonFive: return String(localized: "Five")
        case .ribbonSix: return String(localized: "Six")
        case .radialDial: return String(localized: "Radial Dial")
        case .radialDialSnap: return String(localized: "Radial Dial: Snapping")
        case .radialDialTools: return String(localized: "Radial Dial: Tools")
        case .notchPageNext: return String(localized: "Next Notch Page")
        case .notchPagePrevious: return String(localized: "Previous Notch Page")
        case .captureArea: return String(localized: "Capture Area")
        case .captureWindow: return String(localized: "Capture Window")
        case .pasteImageToFinder: return String(localized: "Paste Image Into Finder")
        case .screenshotOCRTranslate: return String(localized: "Screenshot OCR Translate")
        case .spaceNext: return String(localized: "Next Space")
        case .spacePrevious: return String(localized: "Previous Space")
        case .windowSwitcher: return String(localized: "Window Switcher")
        case .peek: return String(localized: "Peek")
        case .windowDrawer: return String(localized: "Side Deck")
        case .openDictionary: return String(localized: "Open Dictionary")
        case .toggleTerminal: return String(localized: "Toggle Terminal")
        case .dictate: return String(localized: "Hold or Toggle Dictation")
        case .dockFocus: return String(localized: "Focus the Dock with the Keyboard")
        case .desktopQuickReveal: return String(localized: "Quick Reveal Desktop Boxes")
        case .desktopToggleHidden: return String(localized: "Hide or Show Desktop Boxes")
        case .smartHomeSceneCozy: return String(localized: "Smart Home: Cozy")
        case .smartHomeSceneMovie: return String(localized: "Smart Home: Movie")
        case .smartHomeSceneNight: return String(localized: "Smart Home: Night")
        case .smartHomeAllOff: return String(localized: "Smart Home: All Off")
        }
    }

    static func presetTitle(_ preset: EdgeBarPreset) -> Text {
        switch preset {
        case .off: return Text("Off")
        case .sydedock: return Text(verbatim: "Sydedock")
        case .extraDock: return Text(verbatim: "ExtraDock")
        case .notes: return Text("Notes")
        case .notesAndStatus: return Text("Notes & Status")
        case .status: return Text("Status")
        case .productivityAndRest: return Text("Productivity + Rest")
        case .custom: return Text("Custom")
        }
    }

    @State var launcherHiddenCount = 0
    @State var launcherPrefs = LauncherPrefs.load()
    @State var launcherHiddenIDs: Set<String> = []

    static func itemTitle(_ item: EdgeItem) -> Text {
        switch item {
        case .apps: return Text("Apps")
        case .focus: return Text("Focus & Timer")
        case .clock: return Text("Clock & Date")
        case .batteryWifi: return Text("Battery & Wi-Fi")
        case .habits: return Text("Habits & Streak")
        case .hydration: return Text("Hydration")
        case .food: return Text("Food & Fasting")
        case .notesPreview: return Text("Quick Notes")
        case .counter: return Text("Counter")
        case .stickyNote: return Text("Sticky Note")
        case .analogClock: return Text("Analog Clock")
        case .notes: return Text("Notes")
        case .newNote: return Text("New Note")
        case .settings: return Text("KatiKati Settings")
        case .status: return Text("Status")
        case .weather: return Text("Weather")
        case .nowPlaying: return Text("Now Playing")
        case .bluetooth: return Text("Bluetooth")
        case .systemMonitor: return Text("System")
        case .aiUsage: return Text("AI Usage")
        case .reminders: return Text("Reminders")
        case .alarms: return Text("Alarms")
        case .time: return Text("Time")
        case .tasks: return Text("Tasks")
        case .clipboard: return Text("Clipboard")
        case .capture: return Text("Capture")
        case .windows: return Text("Windows")
        case .screenshot: return Text("Copy Screenshot")
        case .screenTime: return Text("Screen Time")
        }
    }

    static func appName(forBundleID bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func runningAppChoices(excluding: Set<String>) -> [(bundleID: String, name: String)] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (bundleID: String, name: String)? in
                guard let bid = app.bundleIdentifier, !excluding.contains(bid) else { return nil }
                return (bid, app.localizedName ?? bid)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// A reorderable row's own height, and its pitch: one row of the page's grid — a 24 pt control
    /// (measured on all ten pages, `evidence/2026-10-15-close-out/*-rows.txt`) with the grid's padding
    /// each side and its 1 pt divider, 41 pt (`Docs/SETTINGS.md` rule 1). Derived from
    /// `SettingsMetrics`, not fixed, so the list stays on the page's rhythm (F1).
    /// 6 pt each side, not the grid's 8 (2026-10-18): the row's own control is 24 pt either way, and
    /// at 41 pt per row this list cost the page the 13 pt it was over by with the context presets on.
    static let widgetRowHeight: CGFloat = 24 + 2 * 6 + 1
    /// The plain `List`'s own leading indentation, which `.listRowInsets` does not reach.
    static let listRowChromeInset: CGFloat = 8

    static func widgetListHeight(count: Int) -> CGFloat {
        CGFloat(count) * widgetRowHeight
    }

    /// Slice DI-2: twelve modules at 37 pt is 444 pt — more than this page can spend beside the preset
    /// row and the accessory toggles. Past this the list scrolls in its own well instead of pushing
    /// "Show Shelf" / "Show Trash" / "Drawer" off the bottom of the page.
    static let widgetListMaxHeight: CGFloat = 340

}

