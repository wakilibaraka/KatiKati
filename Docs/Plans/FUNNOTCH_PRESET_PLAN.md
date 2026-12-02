# FunNotch Preset Plan (`FN-1` → `FN-6`)

> **Status:** `FN-1` audit complete; `FN-2` → `FN-5` implemented as an opt-in
> `.funNotch` preset. Verification results are recorded in §7.
> **Reference repo:** [`JoshuaT1105/FunNotch`](https://github.com/JoshuaT1105/FunNotch)
> (`main` @ `54f47b3`) — **GPL-3.0**, compatible with KatiKati's GPL-3.0-or-later.
> **Target:** KatiKati (`KatiKati.xcodeproj`, Swift 6, macOS).

---

## 1. Audit — what FunNotch actually is

76 Swift files in `Sources/` (8 App · 10 Core · 28 Managers · 8 Settings · 22 Views).
No `.xcodeproj`, no `Package.swift`: it builds with `build.sh` + `swiftc`, so a
port is file-by-file with no project-file merge on the donor side.

| Area | FunNotch source | Verdict |
| --- | --- | --- |
| Composed grid | `Core/HomeLayout.swift` (252 lines) | **Ported** as `FunNotchGrid` |
| Context screens | `Core/TileConditionEvaluator.swift` | **Ported** as `FunNotchContextResolver` |
| Ear widgets | `Views/NotchWidgets.swift` | **Ported** as `FunNotchEarWidget` (13) |
| Pixel weather | `Views/PixelWeatherView.swift` (1 151 lines) | **Ported as view only** |
| Focus + timer | `Managers/FocusManager.swift`, `Managers/TimerManager.swift` | **Ported (unprivileged path)** |
| Shelf auto-catch | `Managers/ScreenshotWatcher.swift` | **Ported, opt-in, single directory** |
| Downloads watcher | `Managers/DownloadWatcher.swift` | **Not ported** — `DownloadManager` owns it |
| Notes | `Managers/NotesManager.swift` | **Not ported** — `NotesStore`/`NotesController` own it |
| Settings surface | `Settings.swift` 35 KB, `SettingsPages` 50.5 KB, `HomeLayoutEditor` 29.4 KB | **Not ported** — replaced by KatiKati settings rows |
| Harness | `SelfTest.swift` 66.5 KB, `PreviewRenderer` 31.4 KB | **Pattern only** |
| Games | Breakout ×3, Dino ×2, `GameView`, `GameSound` — 7 files, ~223 KB | **Omitted entirely** |

### The grid

Two rows. Each tile declares a span; a row divides its width between its tiles
in proportion to those spans, so "resize" is a wider span rather than a dragged
pixel edge. 19 tile kinds, a per-kind minimum span, and duplicates only for
"Open app". The whole layout is one preference string.

### The contexts

`meetingSoon` → `focusActive` → `mediaPlaying` → `charging`. A case the user has
not customised is skipped rather than showing an empty notch. "Before a meeting"
means a calendar item with a real meeting link starting within 10 minutes and not
ended more than an hour ago.

### The Focus blocker — no root, no extension

This was the open question in the brief, and the answer is in the file header:
editing `/etc/hosts` needs root and a network content filter needs a signed
system extension, so FunNotch does neither. It hides blocked apps through
`NSWorkspace` and asks a running browser for its tabs over **AppleScript**,
sending a matching tab to a locally generated `blocked.html`. The only cost is
the per-browser Automation permission.

KatiKati ports that mechanism behind an **off-by-default** switch
(`FunNotchFocusBlocker.sitesEnabledKey`). Nothing raises an Automation prompt
unless the user turns site blocking on, and the enforcement timer only runs while
a focus session is active.

### The games

Seven files, ~223 KB, referenced from one `NotchTab.game` case. Because KatiKati
owns the tab model (`NotchPage`) and has no game page, not porting the files
leaves nothing unreferenced — the decision in §3 is to **omit them entirely**
rather than hide them behind a toggle.

---

## 2. KatiKati seams

| Seam | File | Change |
| --- | --- | --- |
| Preset enum | `Core/Support/NotchLayoutSpec.swift` | `.funNotch` case, `usesFunNotchShell` |
| Geometry | `Core/Support/NotchGeometry.swift` | `openSize` / `previewSize` / `stageSize` cases |
| Dispatch | `App/Scenes/NotchIslandView.swift` | `usesFunNotchShell` branch before `.liquid` |
| Settings preview | `App/Scenes/NotchPreview.swift`, `SettingsStage.swift` | silhouette + plates |
| Settings card | `App/Scenes/LiveIslandSettingsBlock.swift` | thumbnail + `FunNotchSettingsRows` |
| Tests | `Tests/Unit/IslandEngineTests.swift` | `allCases` now includes `.funNotch` |

`IslandSurfaceDriver`, `IslandChoreography` and `LiquidNotchShellView` are
untouched: FunNotch draws its own shell, so the island's motion engine never sees
it.

---

## 3. Decisions

1. **Game page omitted.** No code, no tab, no strings, no timer.
2. **Opt-in preset**, never the default: the four existing skins stay byte-identical.
3. **Focus blocker is the unprivileged path**, off by default.
4. **One new observer only** — the screenshot catcher. It is opt-in, watches the
   Desktop directory, starts with the notch open and stops on collapse.
5. **Wattage uses the existing reader** — `PowerFacts.watts` and
   `DockTelemetryFeed.state.batteryWatts` already exist.

---

## 4. Slices delivered

| Slice | Files |
| --- | --- |
| **FN-2** Core model | `Core/Support/FunNotch/FunNotchGridLayout.swift`, `FunNotchEarWidgets.swift`, `FunNotchDial.swift`, `FunNotchFocus.swift` |
| **FN-3** Shell, ears, weather, peek | `FunNotchShellView`, `FunNotchEarStrip`, `FunNotchPixelWeather`, `FunNotchTheme` |
| **FN-4** Dial, focus, screenshot catch | `FunNotchDialView`, `FunNotchTimerStore`, `FunNotchFocusBlocker`, `FunNotchScreenshotCatcher` |
| **FN-5** KatiKati tiles in FunNotch style | `FunNotchTiles` (music, calendar, agents, mirror, peripherals, shelf, clipboard, system, battery, disk, event, weather, timer, quick actions) |
| **FN-6** Strings, attribution, harness | `Resources/Localizable.xcstrings`, `NOTICE`, `Scripts/live_check_funnotch.py` |

### Tiles bound to existing services

`NotchMusicPanel` · `NotchCalendarPanel` · `NotchAIPageView` · `NotchMirrorPageView`
· `NotchPeripheralsPageView` · `DroppyFileTrayView` · `ClipboardMonitor` ·
`DockTelemetryFeed` (`cpuUsage`, `memoryFraction`, `diskUsedFraction`,
`batteryFraction`, `batteryWatts`) · `ProductivityServices.calendar.upcoming` ·
`ProductivityServices.focus.model` · `WeatherService.currentState`.

Kinds with no KatiKati service (`.notes`, `.wifi`, `.openApp`) draw a neutral
tile that names the missing service instead of inventing a value.

---

## 5. Guardrails

- Zero edits to the five behaviour-frozen files.
- Closed notch capped at **60 pt** by `FunNotchEarPolicy.maxClosedHeight`, asserted
  in `FunNotchEarWidgetTests`.
- No timer runs while the notch is closed: the dial redraws from `TimelineView`,
  the pixel scene is a still frame unless expanded and Reduce Motion is off, and
  the screenshot watcher is stopped on collapse.
- Every ported file carries the FunNotch copyright header and a `NOTICE` entry.

---

## 6. Verification

```sh
Scripts/build_and_run.sh --test -only-testing:KatiKatiTests/FunNotchGridLayoutTests
Scripts/build_and_run.sh --test -only-testing:KatiKatiTests/FunNotchEarWidgetTests
Scripts/build_and_run.sh --test -only-testing:KatiKatiTests/FunNotchFocusTests
```

Gate status for the full set (`--test`, `--check-signing`, `check_localization`,
`check_debug_switches`, `check_input_hygiene`, `check_availability_warnings`,
`live_check_input_hygiene`) is recorded below.

---

## 7. Results

`FN-2` → `FN-5` build clean (`xcodebuild … build` → `** BUILD SUCCEEDED **`).

```
FunNotchGridLayoutTests    10 tests, 0 failures
FunNotchEarWidgetTests     10 tests, 0 failures
FunNotchFocusTests         10 tests, 0 failures
```

Gates: `check_input_hygiene` ✓ · `check_debug_switches` ✓ ·
`check_availability_warnings` ✓ · `check_localization` clean for every FunNotch
key (25 keys × 12 locales added) · `live_check_funnotch` ✓ (13 widgets,
60 pt ceiling, no duplicate daemons, no game port).

### Live render pass (2026-12-02)

`DOCK_FUNNOTCH_SNAPSHOT=<dir>` (`FunNotchSnapshotProbe`) draws the preset's real views
off screen — closed ears, the open shell in all five contexts, compact/full/stopwatch
dial, all six pixel-weather scenes and a cell per tile kind — and writes `report.txt`.
What the first pass caught and what changed:

- **The plate was 22 pt narrower than the content.** `NotchContinuousMaskShape`'s
  flaring ears inset the shape body by `topFlaring`, and the padding was applied to the
  shape as well, so the header, the context chip and both tile rows sat on transparent
  corner and clipped their first glyphs. The shape now fills the panel and only the
  content is inset (`topFlaring + 6`).
- **Full pages were embedded as tiles** (`NotchMusicPanel`, `NotchCalendarPanel`,
  `NotchMirrorPageView`, `NotchAIPageView`, `NotchPeripheralsPageView`), whose ideal
  height is 2–3× a row; they painted over the second row. Replaced with compact tiles:
  artwork + title + progress + one transport button, a scrubber with full transport, the
  next calendar event, and "Open ›" cards for the three page-backed kinds.
- **The closed strip was blank.** The hardware notch leaves 12.5 pt per ear, which fits
  no widget. The closed capsule for this preset is now `cutout + 2 × 96 pt`
  (`NotchGeometry.funNotchClosedSize`), and the strip reads `model.closedSize`.
- **Pixel weather was invisible at rest.** Every cloud started off-screen (`drift`
  offset) and the tints were near-black; the painter now centres a stacked cloud, fills
  the ground band and draws rain streaks, snow and fog legibly at `time == 0`.
- Smaller: the System tile showed its trailing CPU figure beside a memory percentage;
  it is now CPU (big) + `MEM %`; the compact dial is centred in its tile.

### Live run (2026-12-02, on this Mac)

The preset was selected (`com.katikati.app` → `com.katikati.liveIsland.notchSkin = funNotch`)
and the debug build was launched for real. On screen:

- **Closed:** a 352 pt black capsule wearing clock, date, battery and disk in the ears.
- **Open:** the two-row grid with the header, the context chip and six tiles, nothing clipped.
- **Context switch, live:** with media playing and a `mediaPlaying` layout stored, the notch
  switched by itself to `Now Playing 8 / Calendar 3 / Media Scrubber 3 / Battery 2` with the
  `▶ Media playing` chip; turning context switching off brought back the standard grid.
- **Two defects only visible live, both fixed:** the notch size preset scales the panel
  (`Compact` = 0.85 → 544 × 178), which left ~46 pt a row and clipped both rows —
  `funNotchOpenSize` is now 660 × 236 and the controller floors the height for this preset;
  and the panel could not be captured open without a pointer, so `DOCK_NOTCH_STAY_OPEN=1`
  (trace switch) pins it.

How it was driven without synthetic input: `Scripts/katikati run notch-tools` over the app's own
control socket, `screencapture -R` for the frames. Not exercised: the meeting/charging/focus
contexts against real triggers (their state machines are unit-tested and rendered offscreen),
and dragging the dial (no pointer synthesis).

### Notes

- The project file pre-dated this work with `FunNotch*.swift` references whose
  object IDs collided with `FullscreenIntentDecision.swift` /
  `FullscreenIntentMonitor.swift`. The collision made Xcode drop one object per
  pair and lose those types from the app target, so the FunNotch entries were
  renumbered to unique IDs and the four Core files added to the test target.
- FunNotch's own drag editor is not ported: tiles resize from their context menu
  (`Wider` / `Narrower` / `Remove`), which drives the same `FunNotchGrid` solver.
- `.notes`, `.wifi` and `.openApp` tiles draw a neutral tile naming the missing
  service rather than a stand-in value.
