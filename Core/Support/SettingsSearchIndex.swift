import Foundation

/// Ranked fuzzy, synonym, and row-content search index for Settings sidebar and Launcher Settings results.
enum SettingsSearchIndex {
    private static let synonyms: [String: [String]] = [
        "autohide": ["hide dock", "dock position", "edge auto hide", "reveal delay"],
        "auto-hide": ["hide dock", "dock position", "reveal delay"],
        "tile": ["tiling", "snap", "gaps", "bsp", "monocle"],
        "snap": ["tiling", "zones", "shortcuts", "aero"],
        "aero": ["tiling", "snap", "window management"],
        "raycast": ["command bar"],
        "alfred": ["command bar"],
        "spotlight": ["command bar"],
        "palette": ["command bar"],
        "taskbar": ["dock layout"],
        "launchpad": ["launcher"],
        "start menu": ["launcher"],
        "alt tab": ["window switcher"],
        "cmd tab": ["window switcher"],
        "alttab": ["window switcher"],
        "cmdtab": ["window switcher"],
        "switcher": ["window switcher"],
        "swicher": ["window switcher"],
        "notsh": ["notch live island"],
        "locksreen": ["lock screen widgets"],
        "lockscreen": ["lock screen widgets"],
        "tilling": ["snap layouts tiling"],
        "monitor": ["displays spaces"],
        "peek": ["show window previews on hover"],
        "caffeine": ["keep awake"],
        "dynamic island": ["notch live island"],
        "bartender": ["menu bar", "status items", "creative hub"],
        "menubar": ["menu bar", "status trio", "drives"],
        "tray": ["shelf", "file tray", "menu bar"],
        "notchy": ["notch", "live island", "dynamic island"],
        "island": ["notch", "live island", "dock island"],
        "dynamic": ["notch", "wallpaper", "resizing"],
        "background": ["wallpaper", "appearance", "theme", "backdrop"],
        "glass": ["appearance", "theme", "vibrancy", "translucency", "liquid glass"],
        "spaces": ["displays spaces", "mission control overlay"],
        "expose": ["mission control", "experimental", "overview"],
        "beta": ["experimental", "private api", "mission control", "lock screen", "album art"],
        "wings": ["widget wings", "dock layout"],
        "wingz": ["widget wings", "dock layout"],
        "translucent": ["frosted glass"],
        "crystal clear": ["clear glass"],
        "obsidian dark": ["obsidian"],
        "control centre": ["control center"],
        "hotkey": ["keyboard shortcuts", "keybind", "recorder"],
        "keybind": ["keyboard shortcuts", "shortcuts", "finder keys"],
        "rename": ["finder keys", "f2", "cut", "paste"],
        "download": ["downloads", "torrent", "aria2", "hydra"],
        "dict": ["dictionary", "translate", "tools"],
        "easydict": ["dictionary", "tools", "side deck"],
        "cleardisk": ["drives", "storage", "menu bar", "side deck"],
        "colors": ["colour", "theme", "tint", "appearance"],
        "colorspace": ["theme", "tint", "appearance"]
    ]

    /// Actual control row labels and in-card terms indexed per Settings tab so typing a row label jumps straight there.
    static let rowContentByTab: [SettingsTab: [String]] = [
        .general: ["Startup", "Launch at login", "Launch hidden at login", "Hide Dock icon", "App language", "Automatic Updates", "Appearance", "Window Glow", "Open Setup Guide", "About"],
        .permissions: ["Accessibility", "Screen Recording", "Input Monitoring"],
        .backupSync: ["Backup & Sync", "WebDAV", "Wijeti"],
        .menuBar: ["Menu bar icon", "Status Trio Ring", "Left-Click Creative Hub", "Right-Click Menu"],
        .statusAudioDrives: ["Drives", "CPU", "Memory", "GPU", "Network", "Battery", "Audio"],
        .appearance: ["Theme", "Vibrancy", "Contrast", "Translucency", "Follow Dock Theme"] + DockThemeStyle.presets.map(\.menuTitle),
        .wallpaper: ["Dynamic Wallpaper", "Time of Day", "Weather Sky", "Dock Accent"],
        .dockItems: ["Dock Position", "Hide Dock", "Animation Delay", "Animation Speed", "Profiles", "Dock Layout", "Detached Capsule", "Background & Activity Icon", "Mid-Dock Utilities", "Utility Popups", "Widget Wings", "Left Wing", "Right Wing", "Wing Spacing"],
        .appIcons: ["Running Apps Style", "Icon Spacing", "Section Spacing", "Dynamic Anti-Overflow Resizing", "Enable App Groups", "Auto-Group Installed Apps", "Keep in Dock", "Hover Animation"],
        .iconStudio: ["Custom & Live Icons"],
        .shelf: ["Shake to Shelf", "Notch File Tray", "Shelf Storage", "Expire Unpinned", "Space Pinning"],
        .barWidgets: ["Weather", "Now Playing", "Clock", "Calendar", "System", "Devices", "Drives", "Context Presets", "Right FAB Style"],
        .desktop: ["Desktop Boxes", "Folder Boxes", "To-Do", "Notes", "Glance", "Identify Displays"],
        .weather: ["Temperature Unit", "Wind Speed", "Weather Style", "Samsung", "Orion", "Not Boring", "Heat Warning", "Snow Warning"],
        .music: ["Desktop Music Widget", "Show on Desktop", "Theme", "Scrubber", "Card Layout", "Synced Lyrics", "Discord Rich Presence"],
        .notch: ["Live Island", "Notch Skin", "Notch Helpers", "Peripherals HUD", "Hardware Takeover"] + LiveIslandSkin.allCases.map(\.title),
        .notifications: ["Battery Alerts", "Charging", "Bluetooth Peripherals", "Banner Placement"],
        .sideDeck: ["Edge Activation", "Weather Handle Pill", "Deck Width", "Swap Left / Right Sides", "Open Side Deck at Screen Edge"],
        .edgeBars: ["Edge Bars", "Preset", "Sydedock", "ExtraDock", "Keep Edge Bars Open", "Collapse to Single Button"],
        .tiling: ["Snap windows by dragging to an edge", "Shake to Snap", "Preview", "Edge Margin", "Picker Placement", "Grid Size", "Outer Gap", "Inner Gap", "Edit Snap Shortcuts", "Enable Auto-Tiling", "Layout", "Main Window Size", "App Rules", "Re-tile Moved Windows"] + TilingLayoutPreset.allCases.map(\.describedName),
        .maximize: ["Maximize windows", "Reserve space for Stage Manager", "Keep full screen in these apps"],
        .windowManagement: ["Switcher Style", "Option-Tab Window Switcher", "Use ⌘Tab for the Window Switcher", "Icon Size", "Spacing", "Opacity", "Animation Speed", "Keep switcher open when hotkeys are released", "Window Inspector", "Pinned Apps", "Filtering", "Ordering"],
        .dockWindows: ["Show window previews on hover", "Open Delay", "Size", "Shape", "Tint", "Show quick actions", "Minimize quick action", "Maximize quick action", "Desktop Window Box", "Keep the window box on the desktop", "Open Side Deck at Screen Edge"],
        .displaysSpaces: ["Manage Displays Separately", "Apply Power-User Dual-Display Preset", "Limit Windows per Space", "Overflow", "Workspace Names", "Enable Workspaces", "Workspace Rules", "Workspace HUD", "Border Around Focused Window", "Restore Window Layout After Sleep", "Space Switching"],
        .launcher: ["Global Search", "File Indexing", "Hidden Apps", "Result Limit"],
        .commandBar: ["Command Bar", "Script Commands", "Hints"],
        .controlCenter: ["Control Center", "Tiles", "Placement", "Quick Toggles"] + ControlCenterGlassStyle.allCases.map(\.title),
        .shortcuts: ["Keyboard Shortcuts", "Capture Area", "Capture Window", "Window Inspector", "Side Deck"],
        .keyboard: ["Hyper Key", "Caps Lock", "Finder Keys", "Cut & Paste", "F2 Rename", "Paste Image", "Pause Keyboard", "Cleaning Mode"],
        .keyVisualizer: ["Key Visualizer", "Show Mouse Clicks", "Linger", "Filter", "Position"],
        .mouse: ["Reverse mouse scroll direction", "Open Mouse Settings"],
        .mouseGestures: ["Trackpad Gestures", "Three-Finger Swipe", "Pinch", "Live Visualizer"],
        .radialDial: ["Radial Dial", "Pie Menu", "Slices", "Dial Theme"],
        .quitApps: ["Focus Follows the Mouse", "Hold ⌘Q to Quit", "SlowQuit Options", "Trigger Mode", "Hold duration", "Show Confirmation Overlay", "Quit on Last Window Close", "Idle Apps"],
        .aiTracking: ["Claude Code", "Codex", "Token Budget", "Approval Hook", "Telemetry"],
        .downloads: ["Download Manager", "Torrents", "aria2", "Bandwidth Limit", "Quiet Hours"],
        .clipboard: ["Clipboard History", "Pin Items", "Plain Text Paste", "Ignore Apps", "Retention"],
        .tools: ["Calculator", "Date Calculator", "Teleprompter", "Snippets", "Cheat Sheet"],
        .experimental: ["Show overlays in Mission Control", "Space Names", "Window Borders", "Tint Wash", "Hover Actions", "Reset Experimental Defaults"],
        .lockScreenWidgets: ["Lock Screen Card", "Lock Screen Clock", "Lock Screen Calendar", "Calendar Privacy", "Lock Screen Glance Bar", "Full-Screen Blurred Artwork", "Lock Screen Layout", "Show the volume slider"],
        .liveMusicWallpaper: ["Album Art Wallpaper", "Classic Static Backdrop", "Animated Album Art"],
        .labs: ["Dock Window Layering", "SkyLight Compositor Fast Path", "AppleScript Window Resize Fallback", "Apple Silicon Thermal Sensors (IOHID)", "Reset Experimental Defaults", "Move Notification Banners", "Banners"],
        .advanced: ["Reset All Settings", "Diagnostic Info", "Show System Helpers", "Hold Control to Show Memory"]
    ]

    private static let rowsBySection: [SettingsTab: [String: [String]]] = [
        .dockItems: [
            "layout": ["Layout Mode", "Bar Height", "Spacing", "Fine-tune", "Section Gap", "Side Margin", "Centered Width", "Distance From Edge"],
            "items": ["Dock Layout", "Detached Capsule", "Background & Activity Icon", "Mid-Dock Utilities", "Utility Popups", "Keep windows above the taskbar", "Import from Dock"]
                + DockSlotItem.allCases.map { $0.title },
            "wings": ["Widget Wings", "Left Wing", "Right Wing", "Wing Spacing", "Pins, Friends & Integrations"],
            "profiles": ["Profiles", "Dock Profiles", "New Profile"]
        ],
        .general: ["language": ["App language", "Appearance", "Window Glow"]],
        .appIcons: [
            "groups": ["App Groups", "Enable App Groups", "Sync with Launcher Folders", "Auto-Group Installed Apps", "New group name"],
            "feedback": ["Icon Set", "Hover Animation", "Click Effect", "Running Indicator", "Show app name on hover", "App Context Menu"]
        ],
        .controlCenter: ["widgets": ["Widgets", "Quick Settings", "Quick Toggles"]],
        .launcher: [
            "layout": ["Grid, Sections & Footer", "Theme", "Tint", "Search Field Position", "Pinned Row", "Scroll Direction"],
            "search": ["Search & Curation", "Hidden Apps", "Reset App Order", "Global Search", "File Indexing", "Result Limit"]
        ],
        .menuBar: [
            "hub": ["Left-Click Creative Hub", "Slot 1", "Slot 2", "Slot 3", "Slot 4", "Agents", "Audio Mixer", "Uninstaller"],
            "menu": ["Right-Click Menu"]
        ],
        .wallpaper: ["accent": ["Dock Accent"], "music": ["Album Art Wallpaper & Lock Screen"]],
        .notifications: ["history": ["Notification History", "Retention", "Clear History", "System Notifications",
                                      "History Capacity", "Quiet Mode", "Redact Sensitive Apps", "Extra Redacted Bundles", "Inbox Actions"]],
        .desktop: [
            "widgets": ["Desktop Widgets", "New Widget Default", "Capsule Mode"],
            "layout": ["Desktop Layout", "Desktop Appearance & Panorama", "Snap Gap", "Default Box Material", "Panorama Background"],
            "displays": ["Identify Displays"],
            "search": ["Desktop Search"],
            "performance": ["Performance"]
        ],
        .experimental: ["names": ["Space Names"], "framing": ["Window Borders"], "colors": ["Tint Wash"], "actions": ["Hover Actions"]],
        .tiling: [
            "tiling": ["Enable Auto-Tiling", "Layout", "Main Window Size", "App Rules", "Re-tile Moved Windows"]
                + TilingLayoutPreset.allCases.map(\.describedName)
        ],
        .dockWindows: ["desktop": ["Desktop Window Box", "Keep the window box on the desktop", "Open Side Deck at Screen Edge"]],
        .windowManagement: [
            "hotkeys": ["Option-Tab Window Switcher", "Use ⌘Tab for the Window Switcher", "Window Inspector", "Pinned Apps"],
            "filtering": ["Filtering"],
            "ordering": ["Ordering"]
        ]
    ]

    static func matchingTabs(for rawQuery: String, in tabs: [SettingsTab] = SettingsTab.allCases) -> [SettingsTab] {
        let query = normalized(rawQuery)
        guard !query.isEmpty else { return tabs }
        let queryTokens = tokens(from: query)
        let expandedTerms = queryTokens.flatMap { token -> [String] in
            [token] + (synonyms[token] ?? [])
        }

        let scored: [(tab: SettingsTab, score: Int, index: Int)] = tabs.enumerated().compactMap { index, tab in
            let s = score(tab: tab, query: query, tokens: queryTokens, expandedTerms: expandedTerms)
            guard s > 0 else { return nil }
            return (tab, s, index)
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.index < rhs.index
            }
            .map(\.tab)
    }

    /// Best search term to scroll/highlight inside `tab` once opened from the sidebar.
    static func resolvedRowQuery(for tab: SettingsTab, userQuery rawQuery: String) -> String {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "" }
        let rows = rowContentByTab[tab] ?? []
        if rows.contains(where: { $0.localizedCaseInsensitiveContains(query) }) {
            return query
        }
        let qNorm = normalized(query)
        let qTokens = tokens(from: qNorm)
        let expanded = qTokens + qTokens.flatMap { synonyms[$0] ?? [] }
        for term in expanded {
            if let bestRow = rows.first(where: { normalized($0).contains(term) }) {
                return bestRow
            }
        }
        return query
    }

    private static func score(tab: SettingsTab, query: String, tokens queryTokens: [String], expandedTerms: [String]) -> Int {
        let titleNorm = normalized(tab.title)
        let titleTokens = tokens(from: titleNorm)
        let subtitleNorm = normalized(tab.subtitle)
        let termsNorm = normalized(tab.searchTerms)
        let rows = (rowContentByTab[tab] ?? []).map(normalized)
        let rowTokens = rows.flatMap { tokens(from: $0) }
        let combined = ([titleNorm, subtitleNorm, termsNorm] + rows).joined(separator: " ")
        let haystackTokens = tokens(from: combined)

        var best = 0
        if titleNorm == query {
            best = max(best, 1000)
        } else if titleNorm.hasPrefix(query) {
            best = max(best, 850)
        } else if titleNorm.contains(query) {
            best = max(best, 720)
        }

        if rows.contains(where: { $0.contains(query) }) {
            best = max(best, 640)
        }
        if termsNorm.contains(query) || subtitleNorm.contains(query) {
            best = max(best, 560)
        }

        // All query tokens must be satisfied via direct substring, synonym expansion, fuzzy edit distance <= 1, or subsequence.
        if !queryTokens.isEmpty {
            var tokenScore = 0
            var allMatched = true
            for qTok in queryTokens {
                let candidates = [qTok] + (synonyms[qTok] ?? [])
                var localBest = 0
                for cand in candidates {
                    let candWeight = cand == qTok ? 1.0 : 0.85
                    if titleNorm.contains(cand) {
                        localBest = max(localBest, Int(520 * candWeight))
                    } else if cand.count >= 4, titleTokens.contains(where: { editDistanceAtMostOne($0, cand) }) {
                        localBest = max(localBest, Int(460 * candWeight))
                    } else if rows.contains(where: { $0.contains(cand) }) {
                        localBest = max(localBest, Int(380 * candWeight))
                    } else if cand.count >= 4, rowTokens.contains(where: { editDistanceAtMostOne($0, cand) }) {
                        localBest = max(localBest, Int(300 * candWeight))
                    } else if combined.contains(cand) {
                        localBest = max(localBest, Int(280 * candWeight))
                    } else if cand.count >= 4, haystackTokens.contains(where: { editDistanceAtMostOne($0, cand) }) {
                        localBest = max(localBest, Int(220 * candWeight))
                    }
                }
                if localBest == 0 {
                    allMatched = false
                    break
                }
                tokenScore += localBest
            }
            if allMatched {
                best = max(best, tokenScore)
            }
        }

        if best == 0 && query.count >= 4 {
            if isOrderedSubsequence(query, in: titleNorm) || rows.contains(where: { isOrderedSubsequence(query, in: $0) }) {
                best = 120
            }
        }
        return best
    }

    private static func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: "&", with: " ")
            .replacingOccurrences(of: "-", with: " ")
    }

    private static func tokens(from normalizedText: String) -> [String] {
        normalizedText
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    private static func isOrderedSubsequence(_ needle: String, in haystack: String) -> Bool {
        var needleIdx = needle.startIndex
        for ch in haystack {
            guard needleIdx < needle.endIndex else { return true }
            if ch == needle[needleIdx] {
                needleIdx = needle.index(after: needleIdx)
            }
        }
        return needleIdx == needle.endIndex
    }

    /// True if `a` and `b` differ by at most 1 insertion, deletion, substitution, or adjacent transposition.
    static func editDistanceAtMostOne(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let lhs = Array(a)
        let rhs = Array(b)
        if abs(lhs.count - rhs.count) > 1 { return false }

        if lhs.count == rhs.count {
            var diffs: [Int] = []
            for i in lhs.indices where lhs[i] != rhs[i] {
                diffs.append(i)
                if diffs.count > 2 { return false }
            }
            if diffs.count == 1 { return true }
            if diffs.count == 2 {
                let i = diffs[0], j = diffs[1]
                return j == i + 1 && lhs[i] == rhs[j] && lhs[j] == rhs[i]
            }
            return false
        }

        let shorter = lhs.count < rhs.count ? lhs : rhs
        let longer = lhs.count < rhs.count ? rhs : lhs
        var i = 0, j = 0, edits = 0
        while i < shorter.count && j < longer.count {
            if shorter[i] == longer[j] {
                i += 1
                j += 1
            } else {
                edits += 1
                if edits > 1 { return false }
                j += 1
            }
        }
        return true
    }
}
