# Notch at Rest & Notification Toasts — Dual-Wing Overhaul Plan (`NR-0` → `NR-5`)

Status: **NR-1–NR-5 complete and landed on `main`**. NR-5 receipts are recorded below and in
`Docs/Plans/NotchPresetEvidence/live/NR-5/observations.md`; the NR-0 read-only investigation follows as historical context.
On the final consolidated `main` (2026-12-28): full suite 4,800 tests executed, 2 skipped, 0 failures; all static gates pass.
Frozen files left untouched: `WindowLiftAvoidanceController.swift`, `AppTracker.swift`, `DragController.swift`,
`AccessibilitySource.swift`, `FullscreenIntentMonitor.swift`.

---

## 1. Findings — how the resting notch is drawn today

There is not one resting-notch presenter. Five surfaces draw a closed notch, chosen per skin/display in
`NotchIslandView.notchContent` (`App/Scenes/NotchIslandView.swift:211-250`):

| Presenter | Route / skin | Closed-state body |
| --- | --- | --- |
| `legacyNotchBody` → `closedContent` | boring / classic / workspace / lintel / spacious | `App/Scenes/NotchIslandView.swift:365-409` |
| `closedContent` → `activityContent` / `inlineHUDContent` / `clipboardToastContent` | same | `NotchIslandView.swift:411-505` |
| `NotchDockChips` (rest content) | same, `activity.kind == .clock` | `App/Scenes/Notch/NotchDockChips.swift:4-92` |
| `FunNotchClosedView` | `.funNotch` shell | `App/Scenes/Notch/FunNotch/FunNotchEarStrip.swift:37-275` |
| `LiquidNotchShellView` | `.liquid` skin | `App/Scenes/Notch/Island/IslandPresets.swift:1333-1675` |
| `IslandSurfaceView` + `IslandLiveBridge` | `.dynamicIsland` / adaptive dashboard engine | `App/Scenes/Notch/Island/IslandSurfaceView.swift:24-250`, `App/Composition/IslandLiveBridge.swift` |
| `NotchWideBarView` | external display wide bar / `isWide` | `App/Scenes/Notch/NotchWideBarView.swift:5-57` |

Closed capsule width is decided in `NotchPanelController.syncModelSizes()` (`App/Entry/NotchPanelController.swift:723-762`):
the legacy capsule is `metrics.closedSize.width + 2 × NotchGeometry.sneakSide` (64 pt per side,
`NotchGeometry.swift:88-132`); FunNotch uses `funNotchClosedSize` (cutout + 2 × 96 pt,
`NotchGeometry.swift:53-61`); the wide bar is as wide as the open panel.

### 1.1 Takeover bugs (one service claims both wings)

1. **Meeting (Zoom/Meet/Teams) takes over the whole closed capsule.**
   `NotchIslandView.closedContent` (`NotchIslandView.swift:371-384`) returns early on
   `feed.detectedMeetingPlatform != nil` with an `HStack` that spans both wings (`platform.icon + name` left,
   `waveform` right). Rest anchors (storage/battery), music, AI and everything else disappear for the whole call.
2. **Any non-clock live activity replaces the rest content entirely.**
   `NotchIslandView.swift:387-406` → `activityContent` (`:507-546`) draws artwork/secondary glyph on the left and a
   value/`NotchLiveBattery` on the right. There is no per-wing split; the winning `LiveActivity`
   (`LiveActivityPolicy.resolve`, `Core/Support/LiveActivityPolicy.swift`) owns the full width. Secondary activity
   (`feed.secondaryActivity`) is only a second small glyph folded into the left slot.
3. **Transient HUDs / clipboard / hardware HUDs take over both wings.**
   `closedContent` checks `model.activeHUDItem` first (`NotchIslandView.swift:366-368`); `inlineHUDContent`
   (`:411-468`) draws glyph+title left and meter+percentage right with fixed frames, hiding all rest anchors.
   Clipboard toast content (`:470-505`) does the same with a `Paste Plain` button on the right.
4. **FunNotch smart-home pill is an overlay, not a wing slot.**
   `FunNotchClosedView.body` (`FunNotchEarStrip.swift:83-105`) lays `SmartHomeStatusPill` on top of the full strip
   (`frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)`). It ignores the ear plan
   (`FunNotchEarPlanner.plan`, `Core/Support/FunNotch/FunNotchEarWidgets.swift:84-113`) and the camera keep-out, so it
   overlaps whatever the trailing ear plan drew.
5. **FunNotch track peek replaces the whole strip.**
   `FunNotchEarStrip.swift:79-82, 217-230`: when `peekTitle != nil`, the `strip` (both ears) is swapped for the
   music-title sneak peek for 2.4 s. Both wings are lost on every track change.
6. **Liquid shell is strictly single-activity.**
   `LiquidNotchShellView.mode` (`IslandPresets.swift:1362-1370`) is a priority chain:
   `expanded > hud > peek > duo > compact > idle`. HUD, music (`compactEarsAndPeek`, `:1560-1610`), agents
   (`agentEarsRow`, `:1538-1558`), and activity (`activityEarsRow`, `:1522-1536`) each draw across
   `targetState.mainHalfWidth * 2` — both ears. `duo` only exists for agent+music and adds a floating detached ball.
   There are no default storage/battery anchors at rest.
7. **Island engine (Dynamic Island / adaptive dashboard) is a priority queue, not wings.**
   `IslandLiveBridge` registers activities with numeric priority (`syncMediaAndProductivity`, `syncDownloads`,
   `syncAgent`, `syncCamera`, `syncBattery`, `App/Composition/IslandLiveBridge.swift:412-680`). `store.start`
   selects a primary and optional secondary; `IslandSurfaceView.compactContentLayer` / `splitAttachedLayer` /
   `splitDetachedLayer` (`IslandSurfaceView.swift:150-200`) render the selected activity’s
   `compactLeading/compactTrailing` (or a detached bubble), which is the activity’s own layout, not a wing budget.
   `IslandPresets.call` and `IslandPresets.aiAgent` (`IslandPresets.swift:242-312, 504-558`) both request wide
   leading/trailing slots; an AI agent turn can therefore occupy the entire closed pill (no battery/storage wing).
8. **Battery is treated as an activity, not an anchor.**
   `IslandLiveBridge.syncBattery` (`:644-670`) only registers a battery activity on plug-in/charging and ends it after
   3.3 s. At rest the Island engine has no battery or storage anchor unless the wide-bar fallback happens to show
   `NotchWideBarView`.

### 1.2 Clipping bugs (fixed sizes, fixed line counts, unconstrained panels)

1. **Owner screenshot (attached).** The resting capsule shows a battery glyph on the left and `62%` at the right
   edge with a cut-off glyph after it. Root cause pattern: the closed content is laid out with fixed wing widths
   (`NotchGeometry.sneakSide - 14`, `sneakSide - 8`, `sneakSide - 6`) and a `Spacer(minLength: closedSize.width - 8)`
   inside an `HStack` padded `.horizontal, 14` (`NotchIslandView.swift:419-466, 507-546`). `NotchDockChips`
   (`NotchDockChips.swift:16-48`) uses fixed `sneakSide - 14` frames with `.lineLimit(1).minimumScaleFactor(0.7)`,
   and `NotchBatteryChip` adds `.fixedSize()` on the percentage (`NotchDockChips.swift:121-127`). When the text plus
   glyph is wider than the slot, content overflows the clip shape and is cut mid-glyph at the capsule edge.
2. **`inlineHUDContent`** fixes the left block to `sneakSide - 14` (hardware notch) and the right block to
   `sneakSide - 6` (`NotchIslandView.swift:425-463`); with `showHUDPercentage` on and a wide locale string, the
   right block overflows.
3. **`clipboardToastContent`** fixes left to `sneakSide - 10` and the `Paste Plain` button to `sneakSide - 8`
   (`:484-502`); the button label is a localized string with no line limit or scale factor.
4. **`NotchWideBarView`** fixes `frame(width: width, height: height)` with `lineLimit(1)` everywhere and no
   `minimumScaleFactor` (`NotchWideBarView.swift:14-52`); long now-playing titles and the battery chip clip at the
   bar edge.
5. **FunNotch closed view** fixes the body to `min(maxClosedHeight, metrics.closedSize.height)` with `.horizontal 10`
   padding and no horizontal clipping (`FunNotchEarStrip.swift:107-109`); the trailing overlay pill has no width
   budget.
6. **Liquid shell** rows use `.frame(width: earWidth)` with a single trailing `Text(...).lineLimit(1)`
   (`IslandPresets.swift:1522-1558`) and no scale factor; the Metal silhouette is sized from a hard-coded
   `earExtent: 58` (`:1377-1385`), so a longer value is clipped by the silhouette, not by text truncation.
7. **Island presets** use fixed compact measures (`IslandContentMeasure(leading:trailing:...)`, e.g. timer trailing 46,
   download trailing 38, call leading 42, battery leading/trailing 64, AI agent trailing 48) and
   `.lineLimit(1)` on compact text (`IslandPresets.swift:466-478, 528-535, 580-596`). The shell lays out to those
   measures, so longer localized values clip.
8. **Toast panels use unconstrained `fittingSize`.**
   - `LiveEventToastPresenter.show` (`App/Composition/LiveEventCenter.swift:158-196`) sizes the panel from
     `NSHostingView(rootView: LiveEventToastView(...)).fittingSize`. `LiveEventToastView` (`:205-234`) has
     `.lineLimit(1)` on headline and detail, so long German/Russian strings either truncate to a single line or make
     the capsule wider than the screen. No max width, no wrap, no height measurement.
   - `ShortcutToastPresenter` (`App/Entry/ShortcutToastPresenter.swift:31-77`) same pattern; `ToastView` has no line
     limit and `fittingSize` lets a long message become one very wide line with no screen clamp.
   - `NotchEventPillView`, `NotchTrackPillView`, `NotchBatteryPillView` (`App/Scenes/Notch/NotchTrackPill.swift:61-204`)
     are separate panels sized by `host.fittingSize` and placed at `anchor.minY - size.height - 4`. `NotchEventPillView`
     uses `.lineLimit(1)` for headline and detail and has a fixed `Capsule()` background, so a wrapped or long detail
     clips. Track pill uses a fixed `TrackPillTextMetrics.columnWidth` (`NotchTrackPillContent.swift:39-43`).
   - `USBEjectPill` (`App/Scenes/USBEjectPill.swift`) sizes a borderless panel from `fittingSize` too.
   - All these toast panels are independent of the resting capsule (a fixed 4 pt below the panel frame) and do not
     share the resting notch's tokens or corner radius.

### 1.3 Storage and battery read paths (for the new default anchors)

- **Battery (already zero-polling, event-driven).** `SystemStatusService` (`Platform/SystemStatus/SystemStatusService.swift:1-110`)
  is lazy and ref-counted (`acquire`/`release`), registers `IOPSNotificationCreateRunLoopSource` and reads
  `IOPSCopyPowerSourcesInfo` only on power-source change. `NotchWideBarView`, `NotchDockChips`, and
  `NotchLiveBattery` already hold it through a `@StateObject` + `acquire()/release()`. `IslandLiveBridge` also holds a
  `SystemStatusService`.
- **Storage (currently NOT zero-polling at rest).** `NotchDockChips` reads `DockTelemetryFeed.shared`
  (`App/Composition/DockTelemetryFeed.swift`), which retains `SystemMonitorController.shared` (CPU/memory/network/disk
  sampling timer). Holding it for a resting disk-space anchor would start a sampler. Free space is
  `volumeAvailableCapacityForImportantUsage` (matching Finder) in `SystemMonitorSampler.disk()`
  (`Platform/SystemMonitor/SystemMonitorSampler.swift:35-36`), and `DriverInventory` / `StoragePageModel` already
  model that figure. The new left anchor must read free space on demand (one `URL.resourceValues` stat on appear and
  on `NSWorkspace.didMount/didUnmount`), not through `DockTelemetryFeed`.
- **Defaults today.** `NotchRestContent` (`Core/Support/NotchBehavior.swift:209-255`) defaults to `.battery`
  (battery icon left, battery percent right) — i.e. battery on both wings, no storage. `NotchRestContent.resolved`
  maps legacy `"dockChips"` to `.storage`. There is no left/right wing model and no coexistence rule.

---

## 2. Target architecture — Dual-Wing Arbitration

```text
resting capsule = [ Left Wing | camera cut-out (or gap) | Right Wing ]
```

- Every activity (call/Zoom, AI, music, smart home, downloads, timer) may claim **at most one wing**.
- Default anchors: **Storage (left)** + **Battery (right)**.
- Wing priority order (highest first): `call` > `ai` > `music` > `downloads` > `timer` > `smartHome` > default anchor.
- Two concurrent activities fill left and right. A third activity collapses into a compact `+N` badge on the
  lower-priority wing (hover/click opens the notch dashboard page for it), or is dropped if the wing has no width.
- Each wing has a width budget derived from `NotchMetrics.cameraKeepoutBox` (notched display) or the left/right half
  of the capsule (notchless display), minus padding. Content that does not fit the budget is simplified by a pure
  fitting function (icon-only → icon+short value → drop) before any SwiftUI layout runs, so clipping is impossible.
- Width budget accounts for the external-display wide bar and `NotchDesign.attached/autoHide/hudOnly`.

### 2.1 Wing routing and hover (owner decision)

- **Click (instant deep-link):** clicking a wing opens that wing's destination immediately. The camera cutout /
  center opens Home. Destinations live on `NotchRestSlot.target` (pure Core, NR-1):
  - `storage` → Side Deck `storage` (Storage left the notch page roster in an earlier phase; `SideDeckTab.storage`
    is the only Storage surface).
  - `battery` → Notch page `peripherals` (Peripherals & battery hub; closest page to Battery/Stats).
  - `music` → `audioDeck`, `call` → `teleprompter` (the existing "Video Calls" context-profile page),
    `ai` → `aiTracker`, `smartHome` → `smartHome`, `downloads` → Side Deck `downloads`, `timer` → `studioHub`.
  - center → `home`.
- **Hover (two modes, user choice, no new global event monitors):**
  - **Option A — open Home on hover:** any hover on the resting notch opens Home; only a click deep-links.
  - **Option B — dwell to wing (default):** hover on a wing waits a 300 ms dwell and shows a subtle wing
    highlight while waiting. Moving to the center or another zone cancels the dwell and opens Home. Hover on the
    center opens Home at once.
- The dwell state machine is pure Core (`NotchWingHoverResolver`, NR-1) and unit-tested. NR-2 feeds it from the
  existing tracking-area / hover-poll path (`NotchTrackingContainer` + `evaluateHover`), so zero new global monitors.

### 2.2 Storage refresh triggers (no polling)

`volumeAvailableCapacityForImportantUsage` is a single filesystem stat. It is read on appear and refreshed on:
app launch, system wake (`NSWorkspace.didWakeNotification`), mount/unmount
(`NSWorkspace.didMount/didUnmountNotification`), Notch open and close, and after KatiKati downloads finish or a
Storage scan finishes. No timer and no `DockTelemetryFeed` / `SystemMonitorController` retain.

### 2.3 Visual language (shared by resting notch and toasts)

- Liquid-glass dark plate, continuous corner radius, hairline rim, adaptive contrast (existing
  `ResolvedNotchSurface` / `NotchDesignSpec` tokens).
- Tabular numerals (`monospacedDigit()`) on every value.
- Spring transitions, reduced to opacity/crossfade under Reduce Motion.
- Toasts: detached capsule anchored directly under the resting capsule, same radius/plate/border, measured
  multi-line layout (`fixedSize(horizontal: false, vertical: true)`, width clamped to
  `screen.visibleFrame.width - 2 × margin`, max 2–3 lines, tail truncation after the line limit, never mid-glyph),
  hover to pause auto-dismiss, click-to-dismiss / open.

---

## 3. Slices

Every slice stays ≤ 300 diff lines, leaves the 5 frozen files untouched, keeps 0 % idle CPU at rest, and adds
localized strings to all 12 locales in `Resources/Localizable.xcstrings`.

### NR-1 — Pure Core wing arbitrator (`Core/Support/NotchRestArbitrator.swift` + `Tests/Unit/NotchRestArbitratorTests.swift`)

- Models: `NotchWing { left, right }`; `NotchRestZone { left, right, center }`;
  `NotchRestSlot { storage, battery, music, call, ai, smartHome, downloads, timer }` with
  `target: NotchRestDestination` (`notchPage` / `sideDeck`) and `targetPage`; `NotchWingClaim`;
  `NotchWingPresentation` (`full` / `compact` / `glyph`); `NotchWingGeometry`; `NotchWingPreferences`.
- Pure API: `resolve(claims:geometry:preferences:) -> NotchRestPlan` with:
  - hard 1-wing-per-activity cap (a slot can never appear on both wings);
  - deterministic priority and tie-breaking (newest claim wins);
  - width-budget fitting per wing. **Notched geometry:** total = cut-out + 2 ear widths, budget per wing =
    `(total − cut-out)/2 − padding`. **Notchless geometry:** total = floating capsule width, no cut-out, wings
    sit side by side and share the width. No fixed `sneakSide` assumption.
  - fit ladder per wing: full icon+text → compact icon+short text → glyph → default anchor fallback;
  - defaults Storage (left) + Battery (right); configurable swap via `NotchWingPreferences`;
  - overflow: third activity → `+N` badge on the right wing (reserved width), else dropped.
  - `plan.destination(for:)` maps a zone/wing to its destination; center → `home`.
- Pure `NotchWingHoverResolver`: click zone and Option A / Option B (300 ms dwell, highlight wing, cancel on
  move) state machine.
- New file entries in `project.pbxproj` (app + test targets), dual-compiled like `LiveSurfaceRouting.swift`.
- Tests: 1-wing cap, priority, coexisting call+ai, music+battery default, overflow `+N`, swapped defaults,
  empty claims → anchors, hover/click routing, notched and notchless width budgets, degenerate geometry.
- No UI change in this slice.

### NR-2 — Ground-up resting capsule UI (default Storage + Battery wings) and wing routing

- New shared `RestingWingView` / `RestingCapsuleContent` used by `NotchIslandView.closedContent` when no HUD is
  active: left wing storage (free-space pill, amber/red tint under threshold), right wing battery
  (`NotchBatteryChip`, event-driven via `SystemStatusService`).
- Storage reader: one `volumeAvailableCapacityForImportantUsage` stat, refreshed on appear, app launch, system
  wake, mount/unmount, Notch open/close, and after KatiKati downloads or Storage scans finish. No timer and no
  `DockTelemetryFeed` / `SystemMonitorController` retain.
- Click on a wing or the center routes to `plan.destination(for:)`. Hover uses `NotchWingHoverResolver` fed by the
  existing tracking-area/hover path: wing highlight during the 300 ms dwell, cancel on move, no new global monitors.
- Balanced padding around the camera keep-out, tabular numerals, spring transitions, Reduce Motion, no
  `TimelineView(.animation)` loop at rest.
- Legacy `NotchRestContent` remains readable for migration; default resolves to the new dual anchor plan.
- Acceptance: notched and notchless layouts, click deep-links, Option A/B hover, wide bar unchanged in this slice.

### NR-3a — Wing claim adapters + standard/Liquid/Island skins

- Feed each presenter into `NotchRestArbitrator` instead of direct takeover:
  - `NotchIslandView.closedContent` meeting branch, `activityContent`;
  - `LiquidNotchShellView.mode` chain (music / agents / activity rows become wing claims);
  - `IslandLiveBridge` activity priorities mapped to wing claims.
  - Zoom/Call → `call` claim (one wing); AI → `ai` claim (other wing); no path lets either claim both.
- Click/hover on a wing routes through `plan.destination(for:)`; activity wing opens its page.
- Clipboard and Volume/Brightness hardware HUDs leave the resting notch in this slice (they render in the
  below-notch toast from NR-4), so `inlineHUDContent`'s clip/HUD branches are removed from the resting wings.
- Acceptance: Zoom+Battery, AI+Battery, Zoom+AI, Music+Battery, Zoom+AI+Music (`+1` badge) render without overlap
  or clipping in the standard, Liquid and Island skins.

### NR-3b — FunNotch ear strip, Smart Home pill, track peek

- `FunNotchClosedView`: the ear plan becomes the wing content; `SmartHomeStatusPill` becomes the `smartHome` claim
  in a wing (never an overlay), and the track peek becomes a wing-local animation or a toast (never a full-strip
  swap).
- Acceptance: FunNotch renders Zoom+Battery, AI+Battery, Zoom+AI, music+smart home without overlap or clipping.

### NR-4 — Unified notification toast redesign (zero clipping)

- One shared `RestingToastView` + `RestingToastPresenter` using a measured layout helper (pure width/height fit
  function in Core, unit-tested with long German/Russian strings) and `fixedSize(horizontal: false, vertical: true)`.
- Width clamped to the screen safe area; measured height; max 2–3 lines with tail ellipsis; no fixed-height capsule.
- Shared visual tokens with the resting capsule; anchored `below resting capsule frame + 4 pt`, centered on the
  capsule; hover pauses dismissal; click dismisses/opens.
- **Clipboard toasts and transient Volume/Brightness HUDs** route to this below-notch toast surface too. They never
  overwrite the resting wings and never squeeze a slider into a narrow wing.
- Migrate: `LiveEventToastPresenter`/`LiveEventToastView`, `ShortcutToastPresenter`/`ToastView`, `NotchTrackPillView`,
  `NotchEventPillView`, `NotchBatteryPillView`, `USBEjectPill` (only where interactive panels are needed keep their
  own click handling; visual tokens and measured sizing are shared).
- Acceptance: long localized headline/detail shows wrapped, no clipped glyph or badge, in all 12 locales.

### NR-5 — Settings, 12 locales, gates, livecheck

- Settings controls: default left/right anchor pickers, swap left/right, coexistence on/off, wing hover behavior
  (Open Home on hover / Dwell 300 ms to wing), toast style/duration;
  wired into `Resources/SettingsSearchContent.json` via `generate_settings_search.py`.
- Update all 12 locales in `Resources/Localizable.xcstrings`.
- Run: `Scripts/build_and_run.sh --test`, `--check-signing`, `check_localization.py`, `check_debug_switches.py`,
  `check_input_hygiene.py`, `generate_settings_search.py --check`, `check_availability_warnings.py`.
- Add a livecheck script that captures every resting state: default Storage+Battery, Zoom+Battery, AI+Battery,
  Zoom+AI, Music+Battery, long-text notification toast (de/en/ru).
- Final message must report which live states were actually observed and which were not.

#### NR-5 receipts (2026-12-20)

- Commits: `a17f3280` (Settings/search), `7e0875b6` (12-locale catalog), `332b46ca` (graph rebuild).
- Gates: `generate_settings_search.py --check` 0; `check_localization.py` 0; `check_debug_switches.py` 0;
  `check_input_hygiene.py` 0; `Scripts/build_and_run.sh --test` 0 (4753 tests, 2 skipped, 0 failures);
  `check_availability_warnings.py` 0; `Scripts/build_and_run.sh --check-signing` 0.
- Evidence: `Docs/Plans/NotchPresetEvidence/live/NR-5/` with `observations.md` for environment, captures and
  limitations.
- Observed: resting wings `01`–`05`; live Settings switch to FunNotch; clipboard toast with `Paste Plain`
  button; long German/Russian wrapping at the 3-line cap; hover pause past 3 s; center-click dismiss;
  built-in shortcut confirmation below the notch.
- Not observed: active FunNotch Smart Home pill on/off toggle (scene trigger showed no active claim);
  `Open Details` toast; click on the `Paste Plain` action button. Clipboard/event toasts rendered on the
  external LG display; only the shortcut confirmation was captured on built-in.
