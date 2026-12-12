# Settings taxonomy

Settings keeps a two-level sidebar. Longer pages use sections inside the detail pane. Stored preferences and preset identifiers are independent of their display names.

| Group | Pages and sections |
| --- | --- |
| System | General & Language (Startup, App Language and Appearance, About), Permissions, Shortcuts & Input (Keyboard Shortcuts, Keyboard, Key Visualizer, Mouse), Backup & Sync, Notifications, Advanced & Diagnostics (AI Tracking and existing advanced controls) |
| Dock | Dock Layout (Position, Layout, Widget Wings, Profiles), Apps, Folders & Groups, Appearance & Themes, Icon Studio, Dock Widgets (including Weather and Music), Shelf |
| Menu Bar | Menu Bar & Thaw, Status, Audio & Drives |
| Notch | Notch & Live Island, Smart Home |
| Sidebar | SideDeck, Edge Bar. The placement controls determine which side each occupies. |
| Quick Access | Control Center, Command Bar, Launcher, Radial Dial, Clipboard, Downloads, Tools |
| Windows & Workspaces | Snap Layouts & Tiling, Maximize & Green Button, Window Switcher, Dock Windows & Hover Previews, Displays & Spaces, Focus & Quit Behavior, Desktop & Wallpaper |
| Experimental | Mission Control Overlay, Trackpad Gestures, Lock Screen Widgets, Live Music Wallpaper, Private-API & Beta Labs |

## Placement and ownership

- Startup, language, appearance mode and setup stay in General & Language. Permissions and backup keep their own cards and service methods. Move diagnostic actions to Advanced & Diagnostics and keep notifications directly accessible.
- Dock Layout owns placement, layout geometry, attached items, profiles and wing placement. Dock Widgets owns widget appearance and content. Apps, Folders & Groups owns icon layout, grouping and feedback. Icon Studio opens the existing editor.
- Widget Wings use `com.katikati.dockII.wings.v1`. A new profile has both slots Off and a 4 pt gap. Small is one icon wide. Explicit assignments, size choices, display overrides and saved gaps survive upgrades.
- Windows & Workspaces keeps snap and auto-tiling setup, green-button behavior and exceptions, switching, hover behavior, display profiles, workspace names and focus/quit controls in one place each. The Mission Control-specific Space naming controls stay with the overlay. Workspace names used by tiling belong to Displays & Spaces.
- Experimental owns settings whose feature is itself fragile, including the Mission Control overlay, lock-screen overlays, album-art wallpaper, private gesture input, sensor access, Dock layering overrides and notification banner relocation. Mainstream features stay with their primary surface. Shared platform fallbacks belong to their existing services. Reset uses the individual owners' defaults and setters.
- Keep the existing data contract in the declaring models, including registration and migration defaults in `AppSettingsStore`, `@AppStorage` defaults in each setting block, and per-feature defaults in Core. Move each existing control and its binding together. The UI and search descriptors use the same localized labels.

## Search and routes

The bundled [Settings search inventory](../Resources/SettingsSearchContent.json) lists label keys, detail sections and help text extracted from the owning SwiftUI functions. Rebuild it with `python3 Scripts/generate_settings_search.py` after changing those labels or moving controls. The Core index adds terms and dynamic presets from their models.

| Destination | Additional search terms |
| --- | --- |
| Dock Layout | taskbar, bar, panel, strip, shelf, wingz |
| Menu Bar & Thaw | top bar, tray, system tray, status bar, thaw, notch clearance |
| Control Center | quick settings, action center, toggles, control centre |
| Command Bar | Spotlight, command palette, Raycast, Alfred |
| Launcher | Launchpad, start menu, app drawer |
| Snap Layouts & Tiling | snap, shake, Aero Shake, Rectangle, Magnet, AeroSpace, split |
| Window Switcher | Alt-Tab, Cmd-Tab, task switcher, app switcher |
| Dock Windows & Hover Previews | peek, thumbnails, dock preview |
| SideDeck | left sidebar, drawer, dock drawer |
| Displays & Spaces | monitor, screen, workspace |
| Experimental | labs, beta, unstable, private API, SkyLight |

Existing raw values are compatibility identifiers. Keep `widgets` → Dock Layout, `drawer` → Launcher, `drawerShelf` → Shelf, `info` → General & Language, `quit` → Focus & Quit Behavior, and `missionControl` / `mission-control` → Mission Control Overlay. Resolve a saved `windowManagement` to its corresponding page using the old selected section where possible. Use Window Switcher as the default.

## Theme names

Keep established names such as Titanium Frost, Aurora Glow, Deep Ocean, Forest Moss, Ember Sunset and Rose Quartz. Dock materials include System Glass, Frosted Glass, Clear Glass and Obsidian. Control Center uses Clear Finish, Frosted Finish and Tinted Finish. Notch skins use Full Notch, Compact Notch, Liquid Notch and Dynamic Island. Prior labels can still find their presets, and stored enum values remain valid.

Design references checked 2026-11-30. [Apple sidebar guidance](https://developer.apple.com/design/human-interface-guidelines/sidebars) · [Microsoft Snap terminology](https://support.microsoft.com/en-us/windows/experience/snap-your-windows)
