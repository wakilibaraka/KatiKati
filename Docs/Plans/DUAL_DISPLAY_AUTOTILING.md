# Dual-Display Auto-Tiling Plan — `AT-1` baseline → `AT-9`

> **Status:** baseline captured 2026-11-27 on `main` (`b34679a3`). Tiling and workspaces were **off**
> for the capture, so window frames below are the last session's leftovers, not a live layout.
> Read-only capture: `build/live-check/topology.swift` (untracked harness). No Swift file, no
> `project.pbxproj` and none of the five behaviour-frozen files were touched.

## 1. Live baseline

### 1.1 Displays

| | Built-in Retina | LG HDR 4K |
|---|---|---|
| UUID | `37D8832A-2D66-02CA-B9F7-8F30A301B230` | `6A565C28-B527-4316-9C88-E604AB4BAF23` |
| Role | builtin, main | external |
| `frame` (Cocoa) | `0,0 1710×1112` | `−164,1112 1920×1080` |
| `visibleFrame` | `0,0 1710×1074` | identical to `frame` (no Dock, no menu bar) |
| Scale | 2.0 | 2.0 |
| Notch | `safeAreaInsets.top = 37.5` | `0` |
| Menu bar | 38 pt | 0 pt |

The LG sits **above** the built-in and overhangs it by 164 pt left / 46 pt right. Its work area is
the full screen: any per-display outer gap has to come from the profile, never from `visibleFrame`.

**UUID churn is real:** `Docs/Plans/MULTIDISPLAY_OPTIMIZATION_PLAN.md` recorded the same LG as
`402CE39A-032C-4ABE-A1DE-98681D3D3786`. Profiles therefore resolve **UUID → display name → role**,
and the role default is the final fallback.

### 1.2 Spaces

`com.apple.dock mru-spaces = 0` — Space order is stable, so `(display, space index)` is a usable
key for naming and cap badges. KatiKati's own workspaces remember `active = 10` for the LG.

### 1.3 Windows at capture (tiling off)

| Display | Windows |
|---|---|
| LG | TextEdit `940×978` at `x −152`, `940×978` at `x 804`, `580×360` at `1176,−1000`; Safari `940×978`; YouTube Music `940×978` |
| Built-in | 18 app windows, none tiled |

The three TextEdit frames are the previous session's two-half layout plus the parked third window
(`580×360` at the right edge). Nothing in the engine caps that to the display.

## 2. Gaps this plan closes

1. **No per-display geometry.** `TilingGaps` and `mainRatio` are one global pair; the LG and the
   notched built-in need different gaps and ratios.
2. **No explicit window cap.** `TilingOverflow` evicts only when a tile would be smaller than
   `360×240`; it cannot express "at most four windows per Space".
3. **No overflow choice.** An over-cap window has one behaviour today (stay floating where it was).
4. **No display targeting in workspace rules.** `=display:` exists only in `TilingPolicy`.
5. **No app categories.** Six media apps have to be listed by bundle id, and there is no
   "watching app" rule at all.
6. **No media notch rule.** A notchless display keeps the wide bar while a video is fullscreen.
7. **No workspace names.** The HUD, bar and control socket only know `1…10`.
8. **No retile on native Space change.** Switching the macOS Space does not re-run the pass.
9. **snApp is fixed.** Five unlabelled 92×62 cards, always anchored to the pointer, no density or
   size choice.

## 3. Decisions

- Placement/routing runs on **KatiKati Workspaces**; native Spaces only supply names and badges.
  No `SLSMoveWindowsToManagedSpace` (dead under SIP on macOS 15–27).
- Over-cap default is **Float Centered**; "throw to the other display" is per-display opt-in and
  "next workspace" reuses the existing route/park machinery.
- Multi-display management is its **own toggle**, default off. Enabling it with no saved profiles
  seeds: external **Main+Stack 58/42, gaps 8/10, cap 4**; built-in **Main+Stack 55/45, gaps 6/8,
  cap 2**. No new solver preset — the bundle is profile + existing preset.
- snApp gains placement (pointer / centre / below notch / below menu bar / full-screen), density
  (compact / regular / large), named size cards (Full, Centre, Comfortable, Focus, top/bottom
  halves) and visible labels.
- No new timers, no global mouse monitors. The snapshot stream and
  `NSWorkspace.activeSpaceDidChangeNotification` are the only triggers.

## 4. Slices

| Slice | Deliverable | Files | Status |
|---|---|---|---|
| AT-1 | this baseline + probe | `build/live-check/topology.swift`, this doc | done (2026-11-27) |
| AT-2 | `DisplayTilingProfile`, role resolution, store, per-display gaps/ratio | `Core/Support/TilingPolicy.swift`, `App/Composition/TilingEngine.swift` | done; gap/main-ratio edits from the Tiling page made profile-aware 2026-12-18 (§12) |
| AT-3 | `SpaceWindowCap` + overflow policies + centered spill frame | `Core/Support/TilingLayout.swift`, `Core/Support/TilingGaps.swift`, engine | done |
| AT-4 | app categories, `=display:` and `=hideIsland` rules, island media policy | `Core/Support/WorkspaceRules.swift`, `Core/Support/NotchBehavior.swift`, engine, `App/Entry/NotchPanelController.swift` | done (rule wiring + policy completed 2026-11-28, §7) |
| AT-5 | workspace names, cap badge, HUD + control `status` + Mission Control pill | `Core/Support/Workspaces.swift`, `WorkspaceHUD*`, `WorkspaceControlServer`, `PanelCoordinator+Spaces` | done |
| AT-6 | Settings: separate multi-display card, per-display rows, preset button, names table | `App/Scenes/SettingsTilingPane.swift`, `Resources/Localizable.xcstrings` | done |
| AT-7 | snApp core: placement, density, size cards, expanded catalog | `Core/Support/WindowSnap.swift` | done |
| AT-8 | snApp UI: labelled adaptive grid, placement math, settings rows | `App/Entry/SnapPickerController.swift`, `App/Scenes/BehaviourSettingsBlock.swift` | done |
| AT-9 | live tuning on the LG + full gates | — | done 2026-11-27 (§6), cold-launch gap fixed 2026-11-28 (`2775cd6d`), launch reshuffle fixed 2026-11-29 (§8) |
| F-1 | follow-up pass: profile cleanup, reset/copy controls, snApp grid, app zone memory, `diagnose` | `TilingPolicy.swift`, `TilingEngine.swift`, `SettingsTilingPane.swift`, `WindowSnap.swift`, `SnapPickerController.swift`, `WorkspaceControlServer.swift` | done 2026-12-19 (§13) |

## 5. Verification contract

- Unit tests run synchronously with `Scripts/build_and_run.sh --test -only-testing:KatiKatiTests/…`.
- Live checks use `--resign` and the control socket; no display-mode or arrangement changes.
- Gates: `check_input_hygiene.py`, `live_check_input_hygiene.py`, `check_localization.py`,
  `check_debug_switches.py`, `check_availability_warnings.py <build log>`, then `graphify update .`.

## 6. AT-9 live check (2026-11-27, LG + built-in)

Seeded the power-user profile with `build/live-check/apply-dual-display.sh`, then `--resign`.
No display mode or arrangement was changed.

- Control `status` on the built-in: `workspace=1 windows=0 cap=2 profile=on`; on the LG:
  `workspace=10 cap=4 profile=on` — the profile resolves for both displays and survives the LG's
  UUID churn through the role fallback.
- Five windows on the LG produced **four tiled + one centred**: main 1097×982, three stack panes
  795 wide, spilled window 1382×822 centred (`WindowFit.centered`). Gaps 8/10 confirm the LG
  profile rather than the global defaults.
- A three-window run resolved to main 1097×982 plus two 795×487 stack panes, i.e. the same 58/42
  bundle at a smaller count.
- Observation: after a cold launch the existing window set did not retile until the next window
  event reached the snapshot stream. The layout was correct once that event arrived; this is the
  one behaviour not explained by the profile layer.
- Not exercised live: snApp's placement/ghost UI and the media-island rule (pure tests only);
  `live_check_input_hygiene.py` could not run because PyObjC Quartz is not installed here.
- Follow-up live pass (same day, `5c086dfc`): all five snApp placements, the hover ghost and digits
  1–8 were driven through a new control-socket `snap` command, and the island gate was fixed —
  QuickTime fullscreen on the LG hid the built-in's island (alpha 0 → 1 on exit), while fullscreen on
  the built-in kept it. `live_check_input_hygiene.py` is still blocked (no PyObjC Quartz).

## 7. AT-4 completion (2026-11-28) — the `@media=hideIsland` rule was inert

AT-4 declared two halves and only the profile half was wired. `WorkspaceRules.hidesIsland(bundleID:title:)`
parsed `@media=hideIsland` and was unit-tested, but nothing in the app read it; `NotchPanelController`
re-implemented the decision inline and `IslandMediaVisibility` (the policy the slice names in
`NotchBehavior.swift`) was dead code.

What changed:

- `IslandMediaVisibility.Display` (notch, profile opt-in, rule opt-in, fullscreen coverage) plus
  `hidesIsland(over:)`. The hardware notch outranks both switches, and coverage is per display, so a
  video fullscreen on the notched built-in says nothing about the notchless 4K beside it.
- `NotchPanelController.mediaWantsIslandHidden()` now builds one `Display` per screen from the
  profile and the frontmost app's rule (title-aware) and asks the policy. The rule works with the
  multi-display profiles switched off; only the profile half needs that switch.
- Tests: `WorkspaceRulesTests` gained the rule-without-profile, notch-outranks-rule, per-display
  coverage and legacy-equivalence cases (28 → 32 tests in the suite).

Live result (built-in only, `@media=hideIsland` written into the rules, QuickTime Player frontmost
and presenting fullscreen at `0,38 1710×1074`): the island stayed at **alpha 1.0** — correct, because
the hardware notch outranks the rule. The notchless hide path could not be exercised: no external
display is connected on this machine, so `@media=hideIsland` driving a hide is covered by unit tests
only.

## 8. Fixed: windows reshuffled ~25 s after launch (2026-11-29)

Measured 2026-11-28: launch `23:53:44` → `layout-restore: restoring 4 window(s)` at `23:54:08.74`
(**+24.7 s**). `WindowLayoutRestoreController.scheduleRestore()` is the only automatic caller, and every
triggering notification restarted its 1 s hot-plug debounce + 3 s settle — so macOS's stream of
launch-time `didChangeScreenParametersNotification`s kept pushing the restore ~25 s out, and the
remembered frames then landed on top of the tiling layout.

Fix — arm once per launch, keyed on the display set:

- `LayoutRestoreTrigger` (pure, `Core/Support/WindowLayoutMemory.swift`): the launch signature is each
  screen's UUID plus its device frame, order-independent. It deliberately excludes `visibleFrame`, so
  moving or resizing the Dock is not a display change, and it uses `NSScreen` rather than the taskbar's
  attribution table, which can briefly list an extra display while the session settles. A screen-parameter
  notification restores only when the current signature differs from launch's **and** from the last one
  acted on; a set that returns to the launch signature (a phantom display) restores nothing.
- `WindowLayoutRestoreController` records the signature in `start()` and routes the screen-parameters
  observer through `screenParametersChanged()`; the wake notifications still restore, unchanged. No new
  timers, no new monitors.

Verification (single built-in display, tiling on, 15 layer-0 windows):

- Cold launch `01:55:01` (pid 9429): two `screen-params: display set changed=false` (`01:55:05`,
  `01:55:08`), **zero** `restoring` lines, and the frames sampled at `t+10` (`01:55:11`) and `t+70`
  (`01:56:11`) are identical — `ChatGPT 0,110 1710×954`, `Google Chrome 64,46 898×1010`,
  `Finder 288,130 1191×841`, `Dictionary 968,46 734×1010`, `Messages 288,130 1191×841`.
- Cold launch `01:56:18` (pid 9920): two `changed=false` (`01:56:22`, `01:56:26`), zero restores, and the
  `t+10` / `t+70` samples are again identical (15 windows each).
- A restore-eligible event still restores: with a remembered layout in place, `pmset displaysleepnow` and a
  wake produced `layout-restore: restoring 12 window(s)` at `01:58:35` — the wake path is untouched by the
  gate.
- Tests: `WindowLayoutMemoryTests` 13 (5 new — repeated launch churn schedules nothing, one change
  schedules exactly once, returning to the launch set is not a restore, distinct changes each schedule,
  signature order/size/UUID), written first and failing with `cannot find 'LayoutRestoreTrigger' in scope`.

## 9. What remains

- The notchless island hide path of AT-4 is unit-tested only (no external display connected).
- The LG-only parts of AT-9 (external profile geometry, five-window cap spill) were verified on
  2026-11-27 and cannot be re-run on the current single-display setup.
- The slice table is complete: AT-1 … AT-9 are done, and the launch reshuffle in §8 is fixed.

Two-display live checklist (run it when the LG is connected again; no display-mode change needed):

1. `Scripts/katikati diagnose` — one line per display: role, preset, profile on/off, gaps, ratio,
   cap, overflow, tiled and spilled counts.
2. AT-4 notchless hide: add `@media=hideIsland` to the workspace rules, play a fullscreen video on
   the LG, check the island hides, exit full screen, check it returns.
3. AT-9 geometry and spill: turn on Manage Displays Separately (or Apply Power-User Dual-Display
   Preset), tile 1–4 windows on the LG, then 5 windows; the fifth must sit centred, four stay tiled.
4. `python3 Scripts/live_check_input_hygiene.py` — needs PyObjC Quartz (`python3 -m pip install
   --user pyobjc-framework-Quartz`, installed 2026-12-19).

## 10. Green button maximizes in the current Space (2026-11-29)

Settings → Green Button → "Maximize in Current Space" existed, but it relied on the fullscreen-intent
tap's *cached* button frame, which lags the window under the pointer; the click then fell through to
native full screen and a new Space. The new `GreenButtonZoomTap` (`Platform/Windows/WindowSnapService.swift`)
runs its own `.headInsertEventTap` on a dedicated thread: each click is hit-tested with
`AXUIElementCopyElementAtPosition`, a click on `AXFullScreenButton` is swallowed, and the window is
filled to the screen's work area (menu bar to Dock) through `WindowSnapService.place`; a second click
restores, Option-click stays native full screen. `GreenButtonZoom` holds the pure decisions (subrole,
Option modifier, frame-match fill test, memory-first toggle, fallback 65 % centred frame);
`GreenButtonZoomTests` covers them. The toggle is memory-first (`GreenButtonZoom.action` and
`toggle`): a remembered frame leads and the window restores to it. Geometry decides only when no
frame is remembered. The fill test is a frame match (`GreenButtonZoom.isFilled`): each edge of the
window frame must be within `filledTolerance = 8` pt of the work area edge. It is not a coverage
percentage. A window that covers 96 % of the work area (Terminal at 56,46 1654×1009 against the
0,38 1710×1026 area) is not filled.

## 11. Green button maximizer, default ON (2026-11-30, MX-1–MX-4)

§10 described an implementation that only *sometimes* worked: it accepted a click only inside the
fullscreen-intent tap's **cached** `AXFullScreenButton` frame, and `GreenButtonZoom.matchesCachedButton`
dropped every snapshot older than 1.5 s, so resting the pointer on the button (or moving/resizing the
window) sent the click to native full screen. It also swallowed the press whenever the frame had gone
stale, looked only for `AXFullScreenButton`, kept no exclusion list, no native fallback, no Stage
Manager reserve and no status readout — and, with the feature on, it force-started
`FullscreenIntentMonitor` purely to feed that cache, which put a second `.defaultTap` on the main run
loop.

The new implementation follows Vorssaint's `WindowMaximizer` without porting its main-run-loop tap or
its 60 Hz animation timers:

- **Press-time hit test (MX-1/MX-2).** `GreenButtonHitTest` is pure: the pure `isGreenPress(location:buttonFrame:flags:)` (8 pt tolerance, no age, modifier clicks rejected) and the traffic-light band (`GreenButtonHitTest.isInZoomArea`, dx 42…104, dy −6…46) gate the expensive AX work. `GreenButtonZoomTapThread` checks the on-screen window list for that band first, then `AXUIElementCopyElementAtPosition` → window → `AXZoomButton`, then `AXFullScreenButton`; the press is swallowed and the action runs on `mouseUp` inside tolerance.
- **Frames per `CGWindowID` (MX-2).** `GreenButtonZoomTap` remembers the original *and* the applied maximized frame, re-reads the window while the resize settles, and restores from the applied frame; if the app refuses the AX frame the app's own green button is pressed through `AXUIElementPerformAction(kAXPressAction)`. The toggle is memory-first: a remembered frame leads and geometry only decides when none is remembered. The fill test is a frame match with an 8 pt tolerance (`GreenButtonZoom.filledTolerance`), not a coverage percentage (§10).
- **One tap.** `TaskbarScreenOrchestrator.reconcileFullscreenIntentMonitor` no longer starts the monitor for maximize, and `setGreenButtonCaching(false)` keeps its cache path idle, so maximize owns exactly one `.defaultTap` on its own thread; `GreenButtonZoomTap.cache(_:)` survives only as a no-op for the frozen monitor's call sites.
- **Modifiers, logging (MX-2 follow-up).** A press carrying ⌘⌃⇧ is handed to macOS untouched; ⌥ presses the window's own `AXFullScreenButton` on a background queue, so ⌥-click really enters native full screen (macOS by itself would only zoom) without the full-screen animation blocking the tap for a second. Every press logs `hit` → `act` → `settled` with both frames, and any callback that takes longer than 20 ms logs its own duration, which is the number to trust when `CGGetEventTapList` reports multi-second "latencies" inflated by sleep/wake event ages.
- **Exclusions and Stage Manager (MX-1/MX-3).** `GreenButtonExceptions` sanitizes and matches bundle IDs (`com.katikati.greenButton.keepFullscreenBundleIDs`), and `StageManagerReserve.adjustedFrame` ports the 75 pt fallback / 8 pt gap / 80 pt minimum-width inset math; `WindowSnapService.workArea` applies it whenever `com.katikati.greenButton.reserveStageManager` is on, reading `com.apple.WindowManager` and `com.apple.dock` behind a 0.25 s cache, so snaps and tiles clear the strip too.
- **Settings (MX-3).** Settings → Behaviour → **Green Button** is one **Maximize windows** switch (default ON, `.nativeFullscreen` is the off state), an **Override status** line (active / starting / Accessibility required / paused / off) fed by `GreenButtonZoomTap.isRunning`, the `Keep full screen in these apps` disclosure with a running-app picker plus `Browse…` (`NSOpenPanel`, `.application`), and `Reserve space for Stage Manager`.
- **Gates (MX-4).** `live_check_input_hygiene.py` LR2 counts the green tap while the flag is on instead of assuming one default tap, and reports tap latency (judged on the fastest callback, because a sleep/wake timestamp makes one event look like a multi-hour stall) so a main-run-loop regression shows up as milliseconds instead of a silent freeze. Every Accessibility call on the press path carries a 0.25 s messaging timeout, including the system-wide element's hit test, so an unresponsive app costs one short wait instead of the default multi-second one.

Verification: 179 focused unit tests green (`GreenButtonToggleTests`, `GreenButtonHitTestTests`,
`GreenButtonExceptionTests`, `StageManagerReserveTests`, `GreenButtonZoomTests`, `AppSettingsStoreTests`);
`check_localization.py`, `check_debug_switches.py`, `check_input_hygiene.py` and
`check_availability_warnings.py` pass. The live pass (real green-button clicks, menu-bar/Dock clearance,
an excluded app still entering native full screen, ⌥-click) still needs the owner's UI: PyObjC Quartz is
not installed here, so `live_check_input_hygiene.py` cannot probe this machine.

## 12. AT-2 completion (2026-12-18) — gap and main-ratio controls were inert with profiles on

AT-2 named `setGaps` as profile-aware, but only `adjustMainRatio` was wired. The Tiling page
(Window Management → Tiling) still had one Inner Gap, Outer Gap and Main Window Size control that
called `setGaps` / `setOptions`, writing the single global value. With multi-display management on,
every screen reads `profile.gaps` / `profile.mainRatio` instead, so moving those sliders changed
nothing on screen.

- `DisplayProfiles.applying(gaps:mainRatio:to:key:name:role:multiDisplayEnabled:)` (pure,
  `Core/Support/TilingPolicy.swift`) resolves the active display the same way rendering does
  (UUID → name → role default), applies the edit, clamps it and saves it under the UUID key
  (a name-keyed legacy profile migrates). Returns nil while management is off so the caller keeps
  the single global value.
- `TilingEngine.setGaps` and `TilingEngine.setOptions` route a ratio edit through it; mirroring
  stays one global switch, and `setOptions` still persists it when it changes with the ratio.
- Tests first (`TilingLayoutTests`, 43 → 49): gap edit lands on the active profile only, stays
  global when management is off, migrates a name-keyed profile and clamps, materialises the role
  default when nothing is stored, main-ratio edit lands and clamps, ratio edit stays global when off.
  The six tests failed first with `type 'DisplayProfiles' has no member 'applying'`.

## 13. Follow-up pass (2026-12-19)

- **Cold-launch retile (item 1).** Already fixed in `2775cd6d`: `TilingEngine.start` takes
  `initialSnapshot` from `runtime.snapshot`, and `AppDelegate` passes it, so existing windows are
  tiled at launch without waiting for the next window event. Not re-tested live in this pass.
- **Two-display live checks (item 2).** Still blocked: no external display is connected. §9 now holds
  the exact two-display checklist to run when the LG reconnects.
- **Live hygiene gate (item 3).** `pyobjc-framework-Quartz` 11.1 is now installed for the system
  Python 3.9, so `Scripts/live_check_input_hygiene.py` can run on this machine.
- **Visible, editable profiles (item 4).** The Tiling page shows which display its gap and
  main-window-size sliders edit when multi-display management is on. Each display row under
  Displays has **Reset to Default** and **Copy to All Displays**. `copyProfile(from:)` keeps each
  target's role and name; the solver stays per display in the existing preset picker.
- **UUID-churn cleanup (item 5).** `DisplayTilingProfile` records the `displayName` it was saved
  for. `DisplayProfiles.reconciled(displays:profiles:)` runs when management is turned on: it moves
  a churned panel's tuned values onto the current key, removes the stale old-UUID and name keys, and
  keeps profiles whose display is not connected (a display that is just unplugged).
- **snApp drag preview (item 6).** Already present: `SnapDragMonitor` (setting **Snap windows by
  dragging to an edge**) shows the target zone while a window drags, and the picker opened by a
  shake shows its hover ghost. No new monitor was added.
- **Remember the last zone per app (item 7).** `SnapZoneMemory` stores the picked zone under
  `com.katikati.snapPicker.lastZone.<bundleID>`. On open the picker preselects the frontmost app's
  last zone, so Return repeats it; an unknown app or a zone no card offers opens with nothing picked.
- **3×3 grid card (item 8).** Nine new `SnapPosition` cases (the three-thirds grid) and an eleventh
  snApp card, **Grid**. The corner cells are ⅓ of the screen. Titles reuse existing catalog strings;
  no new localization keys were added.
- **`diagnose` control command (item 9).** `Scripts/katikati diagnose` prints one line per display:
  UUID, role, name, preset, profile on/off, gaps, ratio, cap, overflow, tiled and spilled counts.
- **Doc drift (item 10).** §10 was updated to the frame-match fill test and memory-first toggle; §11
  now records the same and the slice table has the F-1 row.
- **Side items (item 11).** `Docs/HANDOVER.md` records SideDeck RS-1 … RS-6 as complete and says
  RS-7 … RS-9 are not defined. No work is pending there; no worktree exists for it on this machine.

Verification of this pass: `check_localization.py`, `check_debug_switches.py`, `check_input_hygiene.py`,
`generate_settings_search.py --check` and `git diff --check` pass; every changed Swift file parses.
A concurrent test run compiled the new code and ran `TilingLayoutTests` (52), `WindowSnapTests` (24)
and `WorkspaceControlServerTests` (13). It found two failures: the seeded name-key expectation and
a fixed zone count of 21. Both test expectations were corrected; a clean rerun of the four suites
(`SnapPickerModelTests` was not in that run) was blocked by another Xcode build holding the build
database.

Still unverified live: the LG-only checks in §9 (no external display) and the GUI clicks on the new
Displays buttons (not looked at on screen by this pass).
