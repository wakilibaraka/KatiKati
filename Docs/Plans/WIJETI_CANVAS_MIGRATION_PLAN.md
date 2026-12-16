# Wijeti & KatiKati Canvas Ownership Migration Plan (`MIG-0` → `MIG-5`)

> **Status:** `MIG-0` Read-Only Inventory Complete — Ready for Owner Review  
> **KatiKati Branch:** `main` (single-branch workflow, folded from `codex/modular-notch` @ `db6751c4`)  
> **Wijeti Branch:** `feat/canvas-ownership` (branched from `main`)  
> **Strategy:** Port-First, Delete-Second (`MIG-1` → `MIG-2` → `MIG-3` → `MIG-4` → `MIG-5`)

---

## 1. Locked Architectural Decisions

1. **Desktop Tab Boundary (Hybrid):**
   - **Keep in KatiKati:** Finder-backed **Desktop Folder Boxes** (`DesktopFolderBoxView`, `DesktopBoxStore`, `DesktopFileOperations`, `DesktopAutoOrganize*`, `DesktopSearch*`, Quick Reveal shortcuts, `DesktopDisplaysSettingsCard`, `DesktopPerformanceSettingsCard`, and `DesktopWidgetPanelController`/`DesktopWidgetChromeView` trimmed to folder + search boxes). Rename `SettingsTab.desktop` from `"Desktop & Wallpaper"` to **"Desktop Boxes"**.
   - **Remove from KatiKati (owned by Wijeti):** All 13 non-folder `DesktopWidgetKind` feature widgets (`todo`, `quickCapture`, `glance`, `weather`, `music`, `wordOfTheDay`, `yearProgress`, `keepAwake`, `habitStreak`, `storageGlance`, `pinnedNote`, `quickPasteClipboard`, `clock`), `MusicDesktopWidgetController` (`poster`/`stage`/`card`/`strip` desktop music overlays), and **Panorama** (`DesktopPanoramaEngine` + panorama appearance/settings keys).
   - **Keep in KatiKati (not Desktop canvas):** Dock II wing widgets (`DockWidgetPresetType` / `DockWingHostView`), SideDeck panels, EdgeBar panels, and Notch inline cards (including Notch inline Wijeti widgets via `NotchWidgetPages`). Note: `DockWingHostView.swift` calls `DesktopStorageGlanceBoxView.bytes(...)` and `.freeBytes`—extract those helpers before deleting `DesktopGlanceBoxView.swift`.
2. **Live Music Wallpaper & Companion Services:**
   - Move Album-Art / Live Music Wallpaper (`MusicWallpaperController`, `MusicWallpaperRenderer`, `MusicWallpaperOverlay`, `SettingsTab.liveMusicWallpaper`) to Wijeti and remove `.liveMusicWallpaper` from KatiKati's Settings sidebar.
   - **Decouple and keep in KatiKati:** `DiscordPresence` (`Core/Support/NowPlayingService.swift`) and `MusicMenuBarLyricsBridge` (currently defined at line 2013 of `App/Composition/WallpaperEngine.swift` and booted inside `WallpaperEngine.configure()`). Extract `MusicMenuBarLyricsBridge` and boot both from Music / Menu Bar lifecycle independent of `WallpaperEngine`.
3. **Full Wallpaper Parity in Wijeti (`MIG-2`):**
   - Port `WallpaperMood` presets (`auto`, `rainyEvening`, `goldenEvening`, `snowyDay`, `stormNight`, `clearNight`), procedural painted Nature/Terrain scenes (`WallpaperTerrain` / `WallpaperScene` + `TerrainMimicCatalog` + `TerrainWallpaperRenderer` + `WallpaperOverlay` Small Animation), bundled `Wallpapers/Aesthetic/` pack (if missing from `/Users/baraka/Wijeti/wallpapers/packs`), and Album-Art desktop wallpaper (classic + animated modes).
4. **Permanent Hard Ownership Split (`MIG-3` → `MIG-4`):**
   - **`MIG-3` (Runtime Disable + Immediate Sidebar Removal Soak):** Disable KatiKati's Wallpaper, Live Music Wallpaper, Lock Screen, Desktop Feature Widget, `MusicDesktopWidgetController`, and Panorama runtime controllers; immediately remove `.wallpaper`, `.lockScreenWidgets`, and `.liveMusicWallpaper` from KatiKati's Settings sidebar; rename `.desktop` to `"Desktop Boxes"`; move `DockAccent` (`accentCard`) to `.appearance` and Dock/Notch music style controls to `.music`; replace `WijetiHandoffSettingsBlock` (currently in `.backupSync`) with a slim **"Wijeti Companion"** status + `wijeti://` deep-link card in `.advanced`. Verify `0.0%` idle CPU and clean daily-driving before `MIG-4`.
   - **`MIG-4` (Hard Deletion & Cleanup):** Delete retired Swift files, clean `KatiKati.xcodeproj/project.pbxproj` in an isolated hand-edited slice (`STANDING_RULES.md` §1.7a), remove `SurfaceDelegation` reclaim toggles from KatiKati and `KatiKatiTakeover` contestation prompt from Wijeti, prune dead `DebugSwitch`es, regenerate `SettingsSearchContent.json`, and remove orphaned keys across all 12 locales in `Resources/Localizable.xcstrings`.
5. **Decoupled Data Feeds + Spatial/Theme Bridge (`MIG-1`):**
   - **Decouple live data feeds completely:** Each app fetches its own Weather, NowPlaying, and Calendar independently. Retire KatiKati's 20-second `startSharedDataFeed()` polling timer and `DockCalendarFeed.shared.retain()` in `WijetiBridgeService`. Ensure Wijeti fetches Weather, Calendar (EventKit), and NowPlaying natively even when KatiKati is closed.
   - **`katikati-state.json` publishes:** `peer` liveness, **layout clearance rects** per display UUID for Dock (`dockBands`), **SideDeck** (`WindowDrawerController`), **EdgeBar** (`EdgeBarPanelController`), and active **Desktop Folder Boxes** (`DesktopCanvasCoordinator`), plus **weather preferences sync** (selected city / coordinates / temperature & wind units) so both apps stay aligned without double-configuring.
   - **`wijeti-state.json` publishes:** `peer` liveness, `wallpaper` (`mode`, `accentHexes`, **new `luminance`**), **new `isScreenLocked`** flag (so KatiKati pauses Notch/SideDeck updates while locked), `safeAreas`, and `widgets` (preserved so KatiKati's Notch inline Wijeti widgets continue working).
   - **Wallpaper-Adaptive Dock Accent:** `PhaseSurfaceTint.swift` reads `WijetiBridgeService.shared.wallpaperAccentHexes` + `luminance` with graceful solar/native fallback when Wijeti is closed.
6. **Canonical `WijetiBridge.swift` Sync:**
   - `/Users/baraka/Wijeti/Sources/WijetiCore/WijetiBridge.swift` is canonical and copied verbatim to `/Users/baraka/Desktop/KatiKati/Vendor/WijetiBridge/WijetiBridge.swift`.
   - Reconcile existing drift (`WijetiAction.scene`, `.calm`, `.playback` already in Wijeti, missing in KatiKati) and add a lightweight CI/script diff check in `MIG-1`.
7. **One-Time `UserDefaults` Migration (`MIG-2`):**
   - Wijeti runs a one-time importer reading KatiKati's `com.katikati.*` wallpaper keys, `com.katikati.wallpaper.original.v1`, music-wallpaper keys, and Lock Screen keys. Do **not** migrate KatiKati desktop widget coordinates (users place desktop widgets fresh in Wijeti).

---

## 2. Invariant: 5 Behavior-Frozen KatiKati Files (Never Touch)

Verified 0 references to `WallpaperEngine`, `MusicWallpaperController`, `LockScreenMusicCardController`, `DesktopPanoramaEngine`, `SurfaceDelegation`, `WijetiBridgeService`, or `DesktopWidgetKind`:

- `App/Composition/WindowLiftAvoidanceController.swift`
- `Platform/AppTracking/AppTracker.swift`
- `App/Composition/DragController.swift`
- `Platform/Accessibility/AccessibilitySource.swift`
- `Platform/CoreGraphics/FullscreenIntentMonitor.swift`

---

## 3. File-by-File Ownership & Action Inventory

### 3.1 Wallpapers, Terrain/Mood Engine & Live Music Wallpaper (KatiKati → Wijeti)

| KatiKati Path | Lines / Role | Action (`MIG-3` → `MIG-4`) | Wijeti Target / Notes |
| --- | --- | --- | --- |
| `App/Composition/WallpaperEngine.swift` | 2,120 lines (`WallpaperEngine`, `MusicWallpaperController`, `MusicWallpaperRenderer`, `TerrainWallpaperRenderer`, `WallpaperOverlay`, `MusicArtworkPaletteCache`, `MusicMenuBarLyricsBridge`, `WallpaperClockFace`, `WallpaperLockClockView`) | `MIG-3`: Stop booting `WallpaperEngine` & `MusicWallpaperController`; extract `MusicMenuBarLyricsBridge` + `DiscordPresence` startup. `MIG-4`: **Delete** file (after extracting `MusicMenuBarLyricsBridge`). | Port `TerrainWallpaperRenderer`, `WallpaperOverlay`, `MusicWallpaperController`/`Renderer`, and palette luminance sampling into `Sources/WijetiMacOS/Wallpaper/`. |
| `Core/Support/WallpaperSelector.swift` | 985 lines (`WallpaperMode`, `WallpaperSky`, `WallpaperSelector`, `WallpaperMood`, `WallpaperTerrain`, `WallpaperScene`, `WallpaperEnvironment`, `TerrainMimicCatalog`, `WallpaperDebugOverride`, `WallpaperCache`, `WallpaperOriginalArchive`, `SkyAtmosphere`, `WallpaperWidgetConfig`, `WallpaperWidgetStore`, `SystemWallpaperCache`) | `MIG-4`: **Delete** (check if `WallpaperClockFormatter` or `WallpaperWidgetStore` is referenced by kept `SettingsAppearancePane` before deletion). | Port `WallpaperMood`, `WallpaperTerrain`/`Scene`/`TerrainMimicCatalog`, `SkyAtmosphere`, and pack aliases into `Sources/WijetiCore/Wallpaper/`. |
| `Wallpapers/Aesthetic/` | `README.md` + 6 JPGs (`dawn`, `day`, `default`, `dusk`, `golden`, `night`) | `MIG-2`: Copy pack into Wijeti (`wallpapers/packs/aesthetic/`). `MIG-4`: Remove from KatiKati bundle/repo if unused by Dock previews. | `Wijeti/wallpapers/packs/aesthetic/` |
| `App/Scenes/SettingsAppearancePane.swift` | Contains `SettingsWallpaperPane` (L191), `WallpaperStageView`, `LockScreenClockSettingsCard` (L943), `SettingsLockScreenMusicCard` (L975), and `SettingsMusicPane` (L1075, Desktop Music Widget + links to `.wallpaper`/`.lockScreenWidgets`/`.liveMusicWallpaper`) | `MIG-3`: Remove `SettingsWallpaperPane`, `LockScreenClockSettingsCard`, `SettingsLockScreenMusicCard`, and `SettingsMusicPane`'s Desktop Music Widget card & dead cross-links; **preserve** `SettingsAppearancePane` + relocate `accentCard` (`DockAccentStyle`) to `.appearance` and Dock/Notch music theme/scrubber/card-layout controls to `.music`. | Already in Wijeti (`DesktopPicturePane`, `DynamicStudioView`, `LockScreenStudioWindow`). |
| `App/Scenes/ExperimentalSettingsBlock.swift` | Hosts `.liveMusicWallpaper` card (`ExperimentalSettingsBlock`) and `ExperimentalResetCard` | `MIG-3`: Remove `.liveMusicWallpaper` card; update `ExperimentalResetCard` to stop calling `MusicWallpaperController.shared.stop()` / `LockScreenMusicCardController.shared.refresh()` / retired keys. `MIG-4`: Delete retired block if empty. | Owned by Wijeti Music Wallpaper settings. |
| `App/Scenes/PhaseSurfaceTint.swift` | 77 lines; `@ObservedObject private var wallpaper = WallpaperEngine.shared`, reads `com.katikati.wallpaper.terrain`/`mood` & `wallpaper.accentHexes` | `MIG-3`: Replace `@ObservedObject WallpaperEngine.shared` with `WijetiBridgeService.shared` (`wallpaperAccentHexes` + `wallpaperLuminance`), removing `wallpaper.terrain`/`mood` dependency in favor of live solar + bridge accent fallback. | Consumes `wijeti-state.json` `wallpaper.accentHexes` & `luminance`. |
| `Scripts/live_check_wallpapers.py` | Wallpaper live-check script | `MIG-4`: **Delete** or update to target Wijeti. | Move/port check to `Wijeti/Scripts/` if needed. |

### 3.2 Lock Screen & Screensaver (KatiKati → Wijeti)

| KatiKati Path | Role | Action (`MIG-3` → `MIG-4`) | Wijeti Target / Notes |
| --- | --- | --- | --- |
| `App/Scenes/LockScreenCalendarCard.swift` | SwiftUI lock-screen calendar/glance stack | `MIG-3`: Stop hosting; `MIG-4`: **Delete**. | Already implemented in `WijetiCore/LockScreen/` & `WijetiMacOS/LockScreen/`. |
| `Core/Support/LockScreenSurfacePolicy.swift` | Lock-screen row redaction, glance & stack height policy | `MIG-4`: **Delete**. | Already implemented in `WijetiCore/LockScreen/LockScreenPolicy.swift`. |
| `App/Entry/DesktopWidgetPanelController.swift` (L742–934: `LockScreenMusicCardController`) | Hosts lock-screen NSPanel stack | `MIG-3`: Stop starting/refreshing; `MIG-4`: **Delete** `LockScreenMusicCardController` class from this file (keep `DesktopWidgetPanelController` for Folder Boxes). | Already implemented in `WijetiMacOS/LockScreen/LockScreenController.swift`. |

### 3.3 Desktop Folder Boxes (Kept) vs Desktop Feature Widgets & Panorama (Removed)

| KatiKati Path | Role | Action (`MIG-3` → `MIG-4`) | Notes |
| --- | --- | --- | --- |
| `App/Entry/DesktopWidgetPanelController.swift` (L1–741, L935–1093) | `DesktopWidgetPanelController` (Folder + Search boxes) **AND** `MusicDesktopWidgetController` (L935+) + switches on 13 feature `DesktopWidgetKind`s (L131–180) | `MIG-3`: Stop `MusicDesktopWidgetController` and prevent spawning feature widget kinds. `MIG-4`: Remove `LockScreenMusicCardController`, `MusicDesktopWidgetController`, and the 13 non-folder/non-search `DesktopWidgetKind` switch arms. | **Trim, do NOT delete file.** |
| `App/Composition/DesktopCanvasCoordinator.swift` | Coordinates Folder Boxes + Search + feature boxes + `SurfaceDelegation.paintsDesktop()` guard | `MIG-3`: Remove `SurfaceDelegation` suppression (Folder Boxes always owned by KatiKati); stop seeding/spawning retired feature widget kinds; publish active Folder Box rects to `WijetiBridgeService`. `MIG-4`: Prune retired feature-widget seeding/helpers. | **Keep & trim.** |
| `App/Scenes/Desktop/DesktopTodoBoxView.swift`, `DesktopQuickCaptureBoxView.swift`, `DesktopGlanceBoxView.swift`, `DesktopWeatherBoxView.swift`, `DesktopVinylBoxView.swift` | Views for the 13 retired `DesktopWidgetKind` cases (note: `DesktopClockBoxView` is in `DesktopWeatherBoxView.swift`; Word/YearProgress/KeepAwake/HabitStreak/StorageGlance/PinnedNote are in `DesktopGlanceBoxView.swift`; `DesktopClipboardBoxView` check) | `MIG-4`: **Delete** these 5 files **after** extracting `DesktopStorageGlanceBoxView.bytes`/`freeBytes` into `DockWingHostView.swift` (or `Core/Support`) and verifying `DesktopClipboardBoxView` location. | Ensure Wijeti covers equivalents (`NativeWidgets.swift` + catalog). |
| `App/Scenes/Desktop/DesktopWidgetChromeView.swift`, `DesktopCapsuleView.swift`, `DesktopBoxAppearancePopover.swift`, `DesktopSearchPanelView.swift` | Shared box chrome, capsule, appearance popover, search panel | `MIG-4`: **Keep**, but strip `.panorama` background branch and switch arms for the 13 retired `DesktopWidgetKind` cases. | Keep `folder` & `search`. |
| `App/Scenes/Desktop/DesktopSettingsBlock.swift` | Desktop Settings page | `MIG-3`: Remove `.widgets` (`DesktopFeatureWidgetRows`) subsection & Panorama background controls; keep `.desktop` (Folder Boxes), `.layout`, `.displays`, `.search`, `.performance`. | Matches hybrid decision #1. |
| `Core/Support/Desktop/DesktopPanoramaEngine.swift`, `MusicDesktopWidgetPlacement.swift` | Panorama slice math & Music Desktop Widget placement | `MIG-4`: **Delete** both files. | Panorama & Desktop Music Widget retired from KatiKati. |
| `Core/Support/Desktop/DesktopBoxModel.swift` | `DesktopCanvasConfig`, `DesktopWidgetKind`, `MusicSurfaceConfig` | `MIG-4`: Remove panorama keys, `defaultSeedKinds`, retired `DesktopWidgetKind` cases (migrate any saved non-folder box items out gracefully on load), and `MusicSurfaceConfig` wallpaper/lockscreen/desktopWidget keys (keep Dock/Notch music card keys). | Avoid decoding crashes if old `boxes.json` contains retired kinds (`folder` fallback or filter on decode). |
| `App/Scenes/Desktop/DesktopFolderBoxView.swift`, `DesktopAutoOrganizeSheet.swift`, `DesktopDisplaysSettingsCard.swift`, `DesktopPerformanceSettingsCard.swift`, `DesktopSearchPillView.swift`, `DesktopStackPopoverView.swift` | Finder Folder Boxes, Auto-Organize, Search, Displays & Performance | **Keep untouched** (only prune `.panorama` or retired kind references if any). | Core kept KatiKati capability. |

### 3.4 `WijetiBridge`, Delegation, Notch Inline Widgets & Companion Card

| Path | Role | Action (`MIG-1`–`MIG-4`) |
| --- | --- | --- |
| `Wijeti/Sources/WijetiCore/WijetiBridge.swift` & `KatiKati/Vendor/WijetiBridge/WijetiBridge.swift` | Shared bridge DTOs, `BridgePaths`, `WijetiURLRouter` | `MIG-1`: Upgrade schema in Wijeti canonical copy first, then copy verbatim to KatiKati + add diff-check script. |
| `KatiKati/App/Composition/WijetiBridgeService.swift` | KatiKati bridge publisher/reader | `MIG-1`: Add SideDeck, EdgeBar, and Folder Box clearance rects + weather prefs (`city`, `lat`, `lon`, `temperatureUnit`, `windUnit`); remove 20s `startSharedDataFeed()` polling timer + `DockCalendarFeed` retain. `MIG-3`/`MIG-4`: Remove `releaseWallpaper`/`reclaimWallpaper` & `SurfaceDelegation` hooks; expose `wallpaperLuminance` & `isScreenLocked`. |
| `KatiKati/Core/Support/SurfaceDelegation.swift`, `WallpaperHandoffCoordinator.swift` | Reversible delegation & wallpaper handoff state machine | `MIG-3`: Bypass delegation toggles (always delegated for Wallpaper/LockScreen/FeatureWidgets). `MIG-4`: **Delete** both files once Wijeti permanently owns canvas. |
| `KatiKati/App/Scenes/WijetiHandoffSettingsBlock.swift` | 4-toggle delegation card in `.backupSync` | `MIG-3`: Replace with slim **"Wijeti Companion"** status + `wijeti://` deep-link card mounted under `SettingsTab.advanced`. |
| `KatiKati/App/Scenes/WijetiPresetSettingsBlock.swift`, `App/Composition/WijetiWidgetInstaller.swift`, `Core/Support/WijetiWidgetPresets.swift`, `Core/Support/WijetiWidgetCommand.swift`, `Core/Support/WijetiURLQueue.swift` | Deep-link widget installer & presets | **Keep** (verify URL routing aligns with canonical `WijetiURLRouter`). |
| `KatiKati/App/Scenes/Notch/NotchHomeView.swift`, `FunNotchShellView.swift`, `DockStripView.swift`, `LiveIslandSettingsBlock.swift` | Notch inline Wijeti widgets (`NotchWidgetPages` + `wijetiState.widgets`) | **Keep** — `wijeti-state.json` continues publishing `widgets` so Notch inline widgets work seamlessly. |
| `Wijeti/Sources/WijetiCore/KatiKatiTakeover.swift` & `TakeoverTests.swift` | Contestation takeover assessment & UI prompts | `MIG-4`: **Retire/simplify** takeover prompt (keep `BridgeClaimMerge` only if needed for non-contested status, or remove prompt UI once KatiKati never paints desktop/wallpaper/lock). |

### 3.5 Settings, Search Index, Debug Switches & Localization (KatiKati)

| KatiKati Path | Action (`MIG-3` → `MIG-4`) |
| --- | --- |
| `App/Scenes/SettingsTab.swift` | `MIG-3`: Remove `.wallpaper`, `.lockScreenWidgets`, `.liveMusicWallpaper` from `SettingsTab`, `SettingsGroup.windows`, `SettingsGroup.experimental`; rename `.desktop` title to `"Desktop Boxes"` & remove `SettingsPageSection.wallpaper` (and `.widgets` if unused outside Desktop). |
| `App/Scenes/SettingsWindowView.swift` | `MIG-3`: Remove `.wallpaper`, `.lockScreenWidgets`, `.liveMusicWallpaper` switch cases; move `WijetiCompanionCard` to `advancedPane` (remove from `.backupSync`); update `.desktop` subsections to `[.desktop, .layout, .displays, .search, .performance]`. |
| `App/Scenes/Settings/SettingsStage.swift` & `SettingsStagePanels.swift` | `MIG-3`: Remove `.lockScreenWidgets`, `.liveMusicWallpaper` stage cases & preview bindings. |
| `Core/Support/SettingsSearchIndex.swift` & `Resources/SettingsSearchContent.json` | `MIG-3`/`MIG-4`: Remove `.wallpaper`, `.lockScreenWidgets`, `.liveMusicWallpaper` entries, remove Panorama/retired-widget keywords from `.desktop`, update `.desktop` title to `"Desktop Boxes"`, regenerate via `python3 Scripts/generate_settings_search.py`. |
| `Core/Support/DebugSwitch.swift` | `MIG-4`: Prune `.wallpaperPhase`, `.wallpaperAnimate`, `.wallpaperOverlay`, `.surfacesDelegated`. **Keep** `.desktopCanvas` for Desktop Folder Boxes. |
| `Resources/Localizable.xcstrings` (12 locales) | `MIG-4`: Remove orphaned Wallpaper / Lock Screen / Live Music Wallpaper / Panorama / retired feature-widget keys by hand (single-anchor edits per `STANDING_RULES.md` §1.7a) and verify with `python3 Scripts/check_localization.py`. |

### 3.6 Unit Tests Inventory

- **KatiKati — Delete in `MIG-4`:**
  - `Tests/Unit/LockScreenSurfacePolicyTests.swift`
  - `Tests/Unit/DesktopPanoramaTests.swift`
  - `Tests/Unit/SurfaceDelegationTests.swift`
  - Wallpaper-selector/terrain portions of `Tests/Unit/SolarPhaseTests.swift` (`WallpaperSelectorTests`, `TerrainMimicCatalogTests`) — keep `SolarDaylightEvaluator` tests if used by `PhaseSurfaceTint` / Dock!
  - Feature-widget / music-wallpaper portions of `Tests/Unit/DesktopFeatureWidgetTests.swift` & `Tests/Unit/LiveSurfaceRoutingTests.swift` (keep Desktop Folder Box / Notch tests).
- **KatiKati — Keep & Update (`MIG-1`–`MIG-4`):**
  - `Tests/Unit/WijetiBridgeTests.swift` (update for clearance bands, weather prefs sync, luminance, `isScreenLocked`, removal of 20s `sharedData` polling)
  - `Tests/Unit/DesktopBoxCoreTests.swift`, `DesktopBoxStoreTests.swift`, `DesktopSearchTests.swift`, `DesktopAutoOrganizeTests.swift`, `DesktopRevealPolicyTests.swift`, `DesktopThemeTests.swift`, `DesktopTopologyTests.swift` (strip panorama/retired-kind assertions)
- **Wijeti — Update / Add (`MIG-1`–`MIG-2`):**
  - `Tests/WijetiCoreTests/WijetiBridgeTests.swift` (round-trip new clearance rects, weather prefs, `luminance`, `isScreenLocked`, unknown-key preservation)
  - `Tests/WijetiCoreTests/DesktopSafeAreaTests.swift` (SideDeck, EdgeBar, and Desktop Folder Box clearance)
  - New tests for `WallpaperMood`, `TerrainMimicCatalog`, `KatiKatiDefaultsImporter`, and decoupled Weather/Calendar/NowPlaying providers.
  - Retire/update `Tests/WijetiCoreTests/TakeoverTests.swift` in `MIG-4`.

---

## 4. `UserDefaults`, `DebugSwitch`, & `WijetiBridge` Contract Reference

### 4.1 KatiKati `UserDefaults` Keys to Migrate in `MIG-2` & Retire in `MIG-4`

- **Wallpaper & Engine:** `com.katikati.wallpaper.enabled`, `.mode`, `.folder`, `.terrain`, `.mood`, `.animate`, `.reapplyOnSpaceChange`, `.respectLowPower`, `.original.v1`
- **Live Music Wallpaper:** `com.katikati.music.wallpaperEnabled`, `.wallpaperDefaultMigrated`, `.wallpaperClassic`, `.wallpaperAnimated`
- **Lock Screen:** `com.katikati.liquid.lockScreenEnabled`, `LockScreenPrefs.calendarEnabledKey`, `.calendarDetailKey`, `.glanceEnabledKey`, `.fullArtBackdropKey`, `WallpaperWidgetStore.configKey` (clock toggle/style/24h/date/weather)
- **Retire without migration (Desktop Panorama & Feature Widgets):** `com.katikati.desktop.panoramaEnabled`, `.panoramaImagePath`, `.panoramaOpacity`, `.panoramaBlur`, `.panoramaScaleMode`, `.seededDefaults`, `com.katikati.music.desktopWidgetEnabled`, `.desktopPreset`, `.desktopFrames`
- **Keep in KatiKati (Sync Weather Prefs via Bridge):** `com.katikati.weather.cities`, `com.katikati.weather.selection`, `com.katikati.weather.temperatureUnit`, `com.katikati.weather.windUnit`, plus `com.katikati.desktop.enabled`, `.snapGap`, `.edgeMargin`, `.dockClearance`, `.widgetOverlap`, etc.

### 4.2 `WijetiBridge` Contract Upgrade (`MIG-1`)

- **`katikati-state.json` additions (additive, `Codable` defaults for backward safety):**
  - `clearanceBands: [ClearanceBand]` (or extending `dockBands` + typed `sideDeckBands`, `edgeBarBands`, `desktopBoxRects` per `displayUUID`)
  - `weatherPreferences: WeatherPreferenceSync?` (`cityName`, `latitude`, `longitude`, `temperatureUnit`, `windUnit`)
  - Deprecate/stop polling `sharedData` every 20s (keep empty/optional struct fields for graceful decoding)
- **`wijeti-state.json` additions:**
  - `wallpaper.luminance: Double?` (`0.0...1.0` so KatiKati glass/contrast & Dock Accent adapt cleanly)
  - `isScreenLocked: Bool` (default `false`; KatiKati pauses Notch/SideDeck live updates while `true`)
  - Preserve `widgets`, `safeAreas`, `peer`, `wallpaper.accentHexes` (for Notch inline Wijeti widgets & Dock Accent)

---

## 5. Exact Wijeti Parity Gap List (`MIG-2`)

### Already Shipped in Wijeti
- `WallpaperEngine` + `WallpaperPlan` (`off`/`time`/`weather`/`both` pack scheduler + `SolarClock` + `WallpaperCaptureStore`)
- `AerialCatalog`, `DynamicWallpaperController` (HEIC), `VideoWallpaperController`, `DepthWallpaperController`, `VinylTurntableController`, `OverlayController`
- `LockScreenController` + `LockScreenPolicy` + `LockScreenStudioWindow` (Calendar, Weather, Now Playing, Battery, Next Up, Glances, borderless/frosted/obsidian styles)
- Native widgets (`NativeWidgetKind` — 16 kinds including `weather`, `nowPlaying`, `digitalClock`, `calendar`, `battery`, `diskLoad`, `dayProgress`, `lyrics`, `crypto`, `quote`, `magic8Ball`, `flipClock`, `photo`, `systemTelemetry`, `gpu`, `networkSpeed`) + community catalog (`catalog/widgets.json`) + custom JSX/SwiftUI widgets

### Must Port / Build in `MIG-2`
1. **Independent Data Feeds (Decoupled from KatiKati `sharedData`):**
   - Native Weather fetcher in `WijetiCore`/`WijetiMacOS` (using synced `weatherPreferences` from `katikati-state.json` or `GeolocationBridge` / CoreLocation fallback) so Live Weather Wallpaper, Weather widget, and Lock Screen Weather work when KatiKati is closed.
   - Native EventKit Calendar reader in `WijetiMacOS` (reusing `PermissionProbe`'s `EKEventStore` pattern) for Lock Screen Calendar/Next Up and Calendar widgets when KatiKati is closed.
   - Ensure `NowPlayingProbe` / `NowPlayingEventStream` is the unconditional primary source for Lock Screen, Vinyl, and Music Wallpaper (removing `bridge.katiKatiState?.sharedData.nowPlaying` dependency).
2. **Wallpaper Feature Parity:**
   - Port `WallpaperMood` (`.auto`, `.rainyEvening`, `.goldenEvening`, `.snowyDay`, `.stormNight`, `.clearNight`).
   - Port procedural painted scenes (`WallpaperTerrain`/`WallpaperScene`, `TerrainMimicCatalog`, `TerrainWallpaperRenderer`, `WallpaperOverlay` Small Animation).
   - Port `Wallpapers/Aesthetic/` pack (`dawn`, `day`, `default`, `dusk`, `golden`, `night`) to `Wijeti/wallpapers/packs/aesthetic/`.
   - Port `MusicWallpaperController` (Album-Art desktop wallpaper: classic static & animated backdrop + luminance/accent extraction).
3. **Spatial Clearance & One-Time Importer:**
   - Extend `DesktopSafeArea` & `WidgetLayoutSolver` to avoid `SideDeck`, `EdgeBar`, and `Desktop Folder Box` clearance rects from `katikati-state.json`.
   - Implement `KatiKatiDefaultsImporter` (runs once, guarded by a Wijeti completion flag) reading `com.katikati` `UserDefaults` domain for wallpaper & lock-screen prefs + `original.v1` URLs.
4. **Desktop Feature Widget Gap Check (if any missing):**
   - Already covered by Wijeti presets: `weather` (`WeatherNow`), `music`/vinyl (`VinylTurntable` + `NowPlaying`), `clock` (`DigitalClock` / `FlipClock`), `storageGlance` (`DiskLoad` / `SystemTelemetry`), `glance` (`DayProgress` / `Calendar`).
   - Check/add lightweight native or preset coverage for: `todo`, `quickCapture`, `wordOfTheDay`, `yearProgress` (`dayProgress` covers day; add year/month progress or preset), `keepAwake`, `habitStreak`, `pinnedNote`, `quickPasteClipboard` (or map via community catalog / preset additions).

---

## 6. Phased Atomic Slice Plan (`MIG-1` → `MIG-5`)

All commits stay `<= 300` diff lines, keeping `project.pbxproj`, `Resources/Localizable.xcstrings`, `SettingsSearchContent.json`, and `graphify-out/` in dedicated slices.

| Phase | Slice(s) | Repo(s) | Verification Gate |
| --- | --- | --- | --- |
| **`MIG-1`** | **1A:** Upgrade canonical `WijetiBridge.swift` (`clearanceBands`, `weatherPreferences`, `wallpaper.luminance`, `isScreenLocked`) + unit tests.<br>**1B:** Verbatim sync to `KatiKati/Vendor/WijetiBridge/WijetiBridge.swift` + add `Scripts/check_wijeti_bridge_sync.sh`.<br>**1C:** Wire KatiKati `WijetiBridgeService` (Dock/SideDeck/EdgeBar/FolderBox rects + weather prefs sync; drop 20s `sharedData` timer) + `WijetiBridgeTests`. | Both | Wijeti: `swift build && swift test`<br>KatiKati: `Scripts/build_and_run.sh --test` (`WijetiBridgeTests`), bridge diff script green |
| **`MIG-2`** | **2A:** Independent Weather + EventKit Calendar + NowPlaying feeds in Wijeti.<br>**2B:** Port `WallpaperMood` + `TerrainMimicCatalog` + `TerrainWallpaperRenderer` + `WallpaperOverlay` + `Aesthetic` pack.<br>**2C:** Port `MusicWallpaperController` (Album-Art desktop wallpaper) + `wallpaper.luminance` + `isScreenLocked` publishing.<br>**2D:** Extend `DesktopSafeArea` for SideDeck/EdgeBar/FolderBox rects.<br>**2E:** `KatiKatiDefaultsImporter` (one-time `com.katikati` UserDefaults migration). | `Wijeti` | `swift build && swift test`<br>`python3 Scripts/check_localization.py`<br>`node Scripts/validate-catalog.mjs`<br>`bun Scripts/sync-community-widgets.mjs --check`<br>`ARCH=arm64 ./Scripts/build-app.sh` + live smoke test |
| **`MIG-3`** | **3A:** Extract `MusicMenuBarLyricsBridge` out of `WallpaperEngine.swift`; decouple `DiscordPresence` & `MusicMenuBarLyricsBridge` startup into Music/Menu Bar.<br>**3B:** Disable KatiKati `WallpaperEngine`, `MusicWallpaperController`, `LockScreenMusicCardController`, `MusicDesktopWidgetController`, Panorama, and non-folder `DesktopWidgetKind` spawning; rewire `PhaseSurfaceTint` to `WijetiBridgeService` (`accentHexes` + `luminance`).<br>**3C:** Remove `.wallpaper`, `.lockScreenWidgets`, `.liveMusicWallpaper` sidebar tabs; rename `.desktop` → `"Desktop Boxes"`; move `DockAccent` to `.appearance` and Dock/Notch music controls to `.music`; replace `WijetiHandoffSettingsBlock` with slim `WijetiCompanionCard` in `.advanced`; update `SettingsSearchIndex` + `SettingsSearchContent.json`. | `KatiKati` | `python3 Scripts/generate_settings_search.py --check`<br>`python3 Scripts/check_localization.py`<br>`Scripts/build_and_run.sh --test`<br>Live soak: `0.0%` idle CPU, zero duplicate desktop/lock windows |
| **`MIG-4`** | **4A:** Delete retired Swift files (after moving `DesktopStorageGlanceBoxView.bytes`/`freeBytes` to Dock II) + trim `DesktopWidgetPanelController.swift`, `DesktopWidgetChromeView.swift`, `DesktopBoxModel.swift`, `DesktopCanvasCoordinator.swift`.<br>**4B:** Hand-edit `KatiKati.xcodeproj/project.pbxproj` (isolated slice).<br>**4C:** Prune dead `DebugSwitch` cases + retired unit tests + retire `KatiKatiTakeover` prompt in Wijeti.<br>**4D:** Hand-prune orphaned keys in `KatiKati/Resources/Localizable.xcstrings` (12 locales) + run `graphify update .`. | Both (`KatiKati` primary) | KatiKati: `python3 Scripts/check_localization.py`, `python3 Scripts/check_debug_switches.py`, `python3 Scripts/check_input_hygiene.py`, `python3 Scripts/generate_settings_search.py --check`, `python3 Scripts/check_availability_warnings.py`, `Scripts/build_and_run.sh --test`, `--check-signing`, zero frozen files touched |
| **`MIG-5`** | Dual-app livecheck on MacBook + external display (Dock/SideDeck/EdgeBar/FolderBox clearance vs Wijeti widgets, wallpaper luminance/accent handoff, weather pref sync, lock/unlock pause, Notch inline Wijeti widgets) + merge branches. | Both | Both test suites green, signed builds verified, zero frozen files touched |
