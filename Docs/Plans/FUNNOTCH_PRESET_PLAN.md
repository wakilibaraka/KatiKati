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

> **Update (2026-12-11):** `.notes`, `.wifi`, and `.openApp` were subsequently wired to `NotesController`, `SystemStatusService`, and app launching in `App/Scenes/Notch/FunNotch/FunNotchTiles.swift` (no placeholder tiles remain).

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

#### Every context, on demand

Two diagnostics make the situations reachable without waiting for a real meeting, charger or focus
session, and both unset themselves out of the way when their variable is absent:

- `DOCK_FUNNOTCH_CONTEXT=standard|meetingSoon|mediaPlaying|focusActive|charging` supplies the
  *facts* (`isPlaying`, `isCharging`, `isFocusActive`, a meeting in five minutes) to
  `FunNotchContextResolver` — the same resolver, priority order and stored layouts the live services
  feed. Nothing bypasses the rules; a case with no stored layout is still skipped.
- `DOCK_FUNNOTCH_DIAL_DEMO=drag|commit|stopwatch` drives `handleDragChanged`/`handleDragEnded` —
  the exact handlers `DragGesture` calls — plus the session's stopwatch and lap calls.

One launch per state, opened over the app's control socket, captured with
`screencapture -l <real notch window>` (a window capture, so a third-party floating window cannot
cover the panel). Each case showed two complete rows and its chip:

| Case | Chip | Layout on screen |
| --- | --- | --- |
| standard | — (by design) | Now Playing / Calendar / Camera Mirror · Quick Actions / System / Battery |
| meetingSoon | 📹 Before a meeting | Calendar / Camera Mirror · Next Event / Quick Actions |
| mediaPlaying | ▶ Media playing | Now Playing · Media Scrubber (one full-width row each) |
| focusActive | ☕ Focus session | Timer · Notes (one full-width row each) |
| charging | ⚡ Charging | Battery / Devices · Wi-Fi / Disk |

No tile kind appears on two of the non-standard screens: the meeting screen decides whether to join,
the media screen is the player, the focus screen is the dial and the day's note, and the charging
screen is the power drawer.

#### Header and tile wiring (2026-12-02, second pass)

- **Volume gone from the notch header.** The FunNotch shell has its own header (the shared one is
  untouched for the other skins): the volume slider is removed and the page roster is split evenly
  around the camera housing — four icons per ear with the teleprompter among them, gear at the far
  right — and the row now sits 2 pt under the screen edge instead of a row lower. The teleprompter
  is part of the preset's roster from code (`visible(teleprompter: true)` for this header only), so
  a fresh profile gets the same eight icons with the global teleprompter switch off; the stored page
  order and hidden pages still apply, and other skins keep their own roster.
- **The grid is the home surface, and pages still open.** Opening the notch always lands on the grid
  (the preset has no pinned page), while a page icon or a page tile shows the real page — the body
  comes from `NotchHomeView` with its own header suppressed, so the FunNotch header and its ears
  stay put. Verified live: AI, Peripherals, Camera Mirror, Keep Awake and Studio Hub all render
  under it, and the home icon returns to the grid.
- **Teleprompter is reachable while its global switch is off.** The paging path asked the global
  switch for `teleprompter:` even though this header offers the page, so `NotchPage.next/previous`
  skipped it. `NotchModel` now treats Teleprompter as available whenever the FunNotch shell is the
  skin (`pagingOffersTeleprompter`), which covers both the header icon (`goToPage`) and the
  page-step shortcut. Other skins still read their switch. Verified live: from Camera Mirror,
  page-previous lands on the Teleprompter body ("Add a script in the Teleprompter window") under
  the FunNotch header, and `DOCK_NOTCH_PAGE=4` — which calls the header's own `select` — reaches the
  same page from a cold launch.
- **No placeholder tiles.** `notes` reads today's note from the same `NotesController` the notes bar
  writes to, `wifi` draws SSID / signal / RSSI from `SystemStatusService` (CoreWLAN events, no
  Location prompt, so a withheld SSID shows `Connected` or `Off`), and `openApp` shows a real app
  icon that launches it — an empty slot asks for an app once and stores the path in the grid.
- **A wide, short slot gets the horizontal dial.** The full instrument needs ~150 pt of height, which
  two equal rows cannot give, so the focus screen puts the controls beside a 48 pt dial instead of
  clipping a 92 pt one.

#### Defects this pass found, all fixed

1. **Compact drag read the wrong hour.** `turn(for:in:)` was handed a hard-coded 92 pt size while
   the compact dial draws at 48 pt, so the centre was 22 pt off: a hand at nine o'clock resolved to
   ~25 minutes instead of 45. The gesture now measures against the diameter the view actually draws.
2. **Stopwatch label ran over the ring** in a 48 pt dial (`1:35.70` is two characters wider than
   `25:00`). The label is 10 pt and width-clamped inside the circle, and the compact tile now shows
   the lap badge (`L2`) so a lap is visible without the full dial's controls.
3. **Pixel weather was a dark strip.** With a header and a caption on their own lines a 75 pt tile
   left the scene ~30 pt tall. The scene is now the card, with top/bottom scrims and the caption on
   a capsule, so the art fills the tile and both the condition text and the temperature stay legible.
4. **"Safe Launch" blocked every relaunch.** Hard-killing the app leaves
   `com.katikati.input.launchInProgress` behind; the next launch then shows the safe-launch alert and
   never starts the control socket. Clearing both `com.katikati.input.*` markers before a scripted
   launch is the fix, and the final relaunch quits normally so the marker is removed properly.

Drag proof: hand at nine o'clock held at `25:00` with a three-quarter arc, released → `45:00`,
stopwatch running at `1:35.60` with `L2`. Zoom's own floating meeting widget (`ZoomHybridConf`,
a separate process) sits over the top centre of this display and hid the grid's top row in
screen-region shots — that is why the frames above capture the notch window itself.

### Notes

- The project file pre-dated this work with `FunNotch*.swift` references whose
  object IDs collided with `FullscreenIntentDecision.swift` /
  `FullscreenIntentMonitor.swift`. The collision made Xcode drop one object per
  pair and lose those types from the app target, so the FunNotch entries were
  renumbered to unique IDs and the four Core files added to the test target.
- FunNotch's own drag editor is not ported: tiles resize from their context menu
  (`Wider` / `Narrower` / `Remove`), which drives the same `FunNotchGrid` solver.
- ~~`.notes`, `.wifi` and `.openApp` tiles draw a neutral tile naming the missing
  service rather than a stand-in value.~~ *(Superseded: all three tiles are wired in `FunNotchTiles.swift`.)*
