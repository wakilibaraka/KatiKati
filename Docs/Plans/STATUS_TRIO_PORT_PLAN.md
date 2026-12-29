# Status Trio Port Plan (ST-0 audit → ST-1…ST-6)

Status: **ST-0 through ST-6 implementation is in place. The 2026-12-29 signed livecheck at `f9e0d4042e3c6128f13dfefead2151a2a798970d` verified the Status Trio ring menu bar icon (`Battery 100%` in accessibility, charging bolt and indicator dots), the Dock Wi-Fi chip, the Control Center/Quick Settings panel opened from that chip, live network-rate updates (`8.8 MB/s / 63 KB/s` → `27 KB/s / 21 KB/s`), and idle CPU at 1.58% average over 10 × 1 s samples after 15 s with audio paused and panels closed. The stored instance list contains one ring instance (`primary`, preset `kk.ring.katiTrio`); no text instance was configured. Deep Wi-Fi/Bluetooth/Battery/Audio popovers, scroll-to-adjust volume, Shelf/Drawer drag-and-drop, Settings slot reorder, left-⌘ double-tap versus fast ⌘C/⌘V, and Quick Settings↔Settings sync were not completed and remain unverified; see the user checklist in [STATUS.md](STATUS.md#manual-livecheck-checklist-user-run-signed-build). The tap-latency flag is resolved as a `CGGetEventTapList` probe artifact, not a KatiKati regression: Apple resets min/max to avg on every call, native probes showed the same inflation on system and utility taps, and the corrected live probe passed 5 consecutive runs (exit 0) with 1 active `.defaultTap`. `DownloadManagerTests` serial flake is fixed in `704450ce` (tests isolated from the real `~/Downloads` folder and shared defaults; a stale poll can no longer un-pause a row): 27 tests, 2 skipped, 0 failures on 3 isolated runs and in the full 4,850-test suite. The ST-6 final checks pass on `95f382e8`: `testNormalizeKeepsPrimaryAndCapsKnownInstancesAtTwenty` and `testTwentyInstancesShareOneServiceLifetime` pass, the 28-preset catalog test passes, and `LICENSE`/`NOTICE` are identical to the root files inside the built `.app` Resources bundle and checked by `Scripts/package_release.sh`. Graphify runs against the local ignored `graphify-out/graph.json` (40,216 nodes).**

Baseline: `origin/main` = `f9e0d4042e3c6128f13dfefead2151a2a798970d`; root `main` synced on 2026-12-29. The probe correction and docs follow-up are committed on `main`.

Source studied: <https://github.com/lingyired/status-trio> (Apache-2.0, Copyright 2026 lingyired). KatiKati stays GPL-3.0; only logic and visual design are re-expressed in KatiKati's own types. Upstream assets, icons, screenshots, sound files, JSON preset files, and localisation strings are not copied.

---

## 1. Audit summary

KatiKati already has a solid event-driven status base, so the port should extend existing seams instead of importing Status Trio's architecture.

Already present:

- `Core/Support/MenuBarStatModel.swift`: `MenuBarIconMode` (`statusTrio`, `classic`, `date`), `StatusTrioStrokeWeight` (Light/Regular/Bold = 1.15/1.55/2.0 pt), primary metric and left/right/bottom indicator metrics, semantic alerts, compact readout, Bluetooth-in-ring flag, render key buckets.
- `App/Composition/MenuBarSystemItem.swift`: `StatusTrioIconRenderer` (24 pt, 260° arc, center readout, three indicator dots, charging bolt, update dot, template/semantic ink, 12-entry cache), `MenuBarStatusCoordinator`, and separate multi-metric `MenuBarSystemItem` items. Event-driven; no idle timer.
- `App/Scenes/SettingsWindowView.swift` (`MenuBarHubSettingsBlock`): Status Trio / Classic / Date style, text stroke picker, center/left/right/bottom metric pickers, semantic alerts, compact readout, Bluetooth audio in ring.
- `App/Scenes/WiFiVolumeFABView.swift`: Dock Wi-Fi/volume item with a ring, 12 volume dots, scroll-wheel volume, glass tile/capsule mode. No user-facing appearance customisation yet.
- `App/Scenes/Edge/StatusTrioView.swift`: minimal Wi-Fi/Battery/Volume `StatusPopupView`; `BluetoothFlyoutView` lists devices with battery breakdown, refresh, and pin. No link details, device connect/disconnect, AirPods L/R/Case row, or listening-mode capsules.
- `Platform/SystemMonitor/SystemMonitorSampler.swift` / `SystemMonitorController.swift`: CPU, memory, disk capacity/rates, network rates, GPU % via `IOAccelerator`, battery via IOPS; event signals plus short on-demand bursts. No CPU/GPU temperature or fan RPM reader.
- `Platform/SystemStatus/SystemStatusService.swift`: IOPS battery, CoreWLAN Wi-Fi, NWPathMonitor, CoreAudio volume, reference-counted consumers, no polling. SSID is shown only if macOS already provides it; no Location, passwords, or keychain access.
- `Platform/SystemStatus/AudioOutputSwitcher.swift`: output/input device listing and default switching, volume read/write, and a nil-safe AirPods listening-mode helper using existing private selectors. No DDC or scroll-setting handling in that file.
- `Core/Support/PowerFacts.swift` / `Platform/SystemStatus/SystemHealthReaders.swift`: time remaining, watts, thermal state, Low Power Mode; not full adapter voltage/current/cycle count/power flow.
- `App/Scenes/DockWidgets/DockII/DockControlCenterWidgetView.swift`: Dock II Wi-Fi/Bluetooth/volume widget using the same status service.
- `App/Entry/StatusMenuController.swift`: primary status item left-click toggles the existing Hub/surface; right-click opens the existing context menu. This behaviour must stay intact.
- Settings IA: Menu Bar tab sections `.icon`, `.hub`, `.menu`; Status & Audio & Drives tab; Dock Items tab; appearance/theme tab. No hardware-monitoring category, no status-module ordering setting, and no “Meet your icon” guide.
- `NOTICE` already names Status Trio as behaviour studied/re-derived; licensing text still needs the Apache-2.0 adaptation wording and bundle notice described in §3.
- Existing relevant tests: `Tests/Unit/MenuBarStatModelTests.swift`, `MenuBarSystemTitleTests.swift`, `SystemMonitorMathTests.swift`.

### Gap matrix

| Upstream area | KatiKati now | Gap / port action | Slice |
|---|---|---|---|
| Split-arc hardware cards (CPU/GPU/RAM/SSD, top %, centre metric/temp, bottom label, glass rounded-square tile) | No ring cards; only text/system metric rows | New reusable split-arc card model/view; four-card strip in the Status Panel/Hub; shared snapshot; glass material; semantic colours; graceful `--` when a sensor is unavailable | ST-3 |
| Combined 3-region Menu Bar/Dock icon | One battery-centred ring with readout and three dots; Wi-Fi/BT glyph and volume footer are not drawn as the upstream three-region scene; fixed 24 pt | Upgrade `StatusTrioIconRenderer` to a shared 3-region scene: top battery/charging/LPM; middle Wi-Fi / BT audio / input source / % / watts; bottom volume dots or arc with blue BT-playback state. Add 16–36 pt size, stroke cards, ring shape, colour and Dock chip styles | ST-2 |
| Multi-instance Menu Bar (up to 20 text + ring from one snapshot) | One primary status item plus separate multi-metric items; no instance catalog/cap | `MenuBarInstance` store (max 20), text + ring renderers, shared snapshot controller, one polling/observer owner, migration of all existing menu-bar status items into one unified instance set and one shared snapshot | ST-6 |
| Deep Wi-Fi panel (link details, nearby networks, switch via System Settings) | Power/SSID/RSSI summary only | On-open CoreWLAN link details and nearby list; never read passwords/keychain; selecting another network opens the Wi-Fi pane in System Settings | ST-4 |
| Deep Bluetooth panel (paired connect/disconnect, AirPods L/R/Case, listening modes) | Device list, battery breakdown, refresh, pin; no connect/disconnect or mode capsules | Public IOBluetooth connect/disconnect, `system_profiler` paired data, component battery layout, fail-closed listening-mode capsules, permission states | ST-4 |
| Battery Details + power flow + energy impact | Battery %, watts, time, thermal state, LPM | Adapter details, measured power-flow diagram, panel-open-only energy ranking opt-in; no private PowerUI and no privileged helper | ST-5 |
| Audio I/O + scroll-to-adjust + DDC | Output/input listing and switching; volume; DDC exists elsewhere in the app | Sectioned Audio panel, wheel routing with natural-direction preference, DDC display-volume row, no idle timers | ST-4 |
| Settings, section ordering, “Meet your icon” guide | Basic ring controls; no presets gallery, instance manager or guide | Add requested Icon Size/Ring Stroke Width cards, shape/colour/Dock-background controls, status-module ordering, presets gallery, icon guide | ST-2, ST-6 |
| Presets (upstream 9 text + 4 ring) | No preset catalog | Re-derived reference presets plus original KatiKati presets (§5) | ST-1, ST-6 |
| Wi-Fi Dock item customisation | Hard-coded ring + 12 dots; no settings | Apply shared style model to `WiFiVolumeFABView`/Dock II item: tile shape, ring metric, glyph, dots, dark/light/clear/follow chip, stroke, scroll behaviour, live preview | ST-2 |
| “Live status icon as Dock app icon” | KatiKati Dock app icon is app identity; the Wi-Fi Dock item is the visible status chip | **Not ported as an app-icon replacement.** Customise the existing Dock Wi-Fi item and Dock chip instead, avoiding brand/app-icon conflict | ST-2 |

---

## 2. User-requested settings (exact deltas)

Under **Menu Bar → Menu Bar Icon** (extends `MenuBarHubSettingsBlock`):

1. **Icon Size** card, matching the supplied screenshot: title “Icon Size”, caption “Menu bar icon: 16–36 pt. The Dock icon keeps its fixed size.”, slider 16–36 pt, value label (`24 pt` default, clamped and persisted). The Dock chip remains fixed-size.
2. **Status Icon → Ring Stroke Width** card: three visual radio cards Light / Regular / Bold with live mini ring previews (80 + charging bolt preview), selected blue outline, accessible labels and keyboard focus. Caption matches the screenshot: “Adjust the line thickness of the status ring in the menu bar and Dock icons.”
3. Ring shape (Circle / Rounded Square / Square), status-colour mode and palette, compact readout, and existing center/indicator picks. Keep existing keys and migrate left/right/bottom indicators into the footer dots so no saved setting is reset.
4. **Dock chip appearance**: background Dark / Light / Clear / Follow, stroke weight, and live Dock-chip preview. Default Follow preserves current appearance.

Under **Dock → Dock Items → Wi-Fi & Volume item**:

- Live preview; tile shape (circle / rounded square).
- Ring source (Wi-Fi signal quality or volume), stroke weight, show/hide volume dots, centre glyph (auto / Wi-Fi / Bluetooth / volume).
- Chip background Dark / Light / Clear / Follow; semantic colours on/off.
- Scroll adjustment: enable, step size, natural-direction toggle; scroll only over the item, never over a scroll view.
- Click opens the Status Panel/Wi-Fi details; right-click keeps existing behaviour.

Under **Status & Audio & Drives / Status Trio** (new grouped cards, upstream-inspired ordering):

- Status panel module order, default: **Wi-Fi → Bluetooth → Battery → Audio → Hardware → Network**. Reorderable and persisted.
- Wi-Fi, Bluetooth, Battery, Audio, Brightness, General options mapped to their existing KatiKati tabs; no copied upstream navigation.
- “Meet your icon” at the end of the Menu Bar page; presets gallery before it.

All new strings are added to `Resources/Localizable.xcstrings` for the 12 gate locales: en, zh-Hans, zh-Hant, ja, ko, de, fr, es, es-419, pt-BR, pt-PT, it. `Scripts/check_localization.py` must pass.

---

## 3. Licensing, guardrails and deferred items

### Apache-2.0 attribution

- Update `NOTICE` Status Trio section to state: “Portions adapted from Status Trio (<https://github.com/lingyired/status-trio>), Copyright 2026 lingyired, licensed under the Apache License 2.0.”
- Add a bundled third-party notice resource containing the Apache-2.0 attribution and a link to the upstream license; keep KatiKati's `LICENSE` (GPL-3.0) unchanged.
- Every new or substantially adapted Swift file keeps its KatiKati header and adds:
  `// Adapted from Status Trio (Apache-2.0), Copyright 2026 lingyired. See NOTICE.`
- Update `Scripts/package_release.sh` and app resources so the bundled `NOTICE`/third-party notice is verified in the app bundle. Do not copy upstream artwork, screenshots, app icons, `VolumeFeedback.wav`, preset JSON verbatim, or `.strings`/`.xcstrings` content.
- Add an About/Licenses row pointing to the notice, not a copied upstream legal page.

### Hard engineering guardrails

- Each **code commit** must be ≤ 300 diff lines (`git diff --numstat`, additions + deletions). A slice may use several commits; if a commit would exceed 300, split it before committing.
- Commit `Resources/Localizable.xcstrings` in its **own** commit, never mixed with Swift.
- Commit `graphify-out/` in its **own** commit after running `graphify update .` following code changes.
- No idle polling, repeating timers, background loops, or always-on observers. All reads are event-driven or scoped to a visible panel with finite refresh/burst lifetimes. A shared snapshot is acquired only while at least one consumer exists and released when the last consumer leaves.
- Do **not** modify these five frozen files: `WindowLiftAvoidanceController.swift`, `AppTracker.swift`, `DragController.swift`, `AccessibilitySource.swift`, `FullscreenIntentMonitor.swift`.
- Preserve primary status-item left-click (Hub/surface toggle) and right-click context-menu behaviour. Additional instances route through the same Hub/status-panel callbacks; they do not create a second panel implementation.
- No Wi-Fi passwords or keychain reads, no Location requests, no new entitlement, no root, no privileged helper, no private framework linking for the default path.

### Deferred / opt-in (do not ship by default)

- **PowerUI Charge to Full Now** (private PowerUI, macOS 26.4+ Apple Silicon): deferred; no call or link. Battery details show the limit state read-only and link to System Settings.
- **Privileged Low Power Mode helper** (root LaunchDaemon / SMAppService): deferred; show LPM state and link to System Settings.
- **Apple mobile device battery helper** (trusted iPhone/iPad/Watch discovery): deferred; classic Bluetooth/audio devices only.
- **Upstream telemetry/analytics**: not ported.
- **Background energy-impact monitoring** (upstream 5–60 s background interval): not ported because it would violate the zero-idle-polling rule. Energy impact is opt-in, default off, samples only while the Battery panel is visible, stops when it closes, and is clearly labelled.
- **IOReport GPU energy attribution**: flagged as undocumented; use CPU energy from `proc_pid_rusage` and existing `IOAccelerator` GPU-time data where available, graceful fallback to CPU activity %, no private framework/entitlement dependency.
- **SMC temperature/fan readings**: capability-probed read-only only; no writes/helper. Cards work without them (`--`/existing metrics). If the read-only probe is not acceptable, keep the fallback permanently.
- **Dock app-icon replacement**: not ported; the Dock Wi-Fi chip/FAB is customised instead.

---

## 4. Architecture decisions

1. **Shared snapshot, not duplicated services.** Add `StatusTrioSnapshot` (value type: `SystemStatus`, system monitor sample, power facts, audio output/input, BT audio playing, LPM, optional temperature/fan) and `StatusTrioSnapshotStore`. It owns/reuses the existing `SystemStatusService` and `SystemMonitorController`, ref-counted by consumers. All menu-bar instances, Dock chips, popovers and hardware cards read one snapshot; adding instances or cards adds zero observers/timers.
2. **One scene model, two renderers.** `StatusTrioIconScene` describes regions (primary ring, top marker, centre content, footer content, style, colours, background). `StatusTrioIconRenderer` draws it for menu-bar 16–36 pt images and fixed-size Dock chips. Template/monochrome path stays template; semantic colour is a separate overlay and never turns into a non-template image on unfocused displays. Cache key includes size/style/regions. Classic and Date modes remain untouched.
3. **Views remain thin.** Pure models/geometry live in `Core/Support`; Services/readers in `Platform/SystemStatus` and `Platform/SystemMonitor`; SwiftUI/AppKit in `App/Scenes`, `App/Composition`, and `App/Entry`. No live-window/window-manipulation scope.
4. **Panel work is scoped and finite.** Wi-Fi scan, Bluetooth refresh, battery power-flow refresh, energy sampling and temperature reads run only while the relevant panel is open, use a single cancellable task/claim, and are cancelled on close. No repeating background tasks.
5. **Settings IA is additive.** Extend the existing Menu Bar, Status & Audio & Drives and Dock Items pages; do not reorganise unrelated tabs. Update `Core/Support/SettingsSearchIndex.swift` for every new control.
6. **Data honesty.** Missing telemetry shows “Not available”/`--`, never a fabricated zero or a guessed branch. Wi-Fi switching hands off to System Settings; battery limit/LPM actions hand off to System Settings.

---

## 5. Built-in and creative presets

Reference set re-derived from upstream's documented 9 text + 4 ring presets (no upstream JSON copied):

- **Text reference (9):** network throughput (two-line ↑/↓), CPU usage + temperature, GPU usage + temperature, RAM, SSD/disk, power/systemPower, fan RPM, CPU usage, GPU usage.
- **Ring reference (4):** CPU ring (rounded square, top CPU %, bottom temp, centre frequency/CPU), battery power ring (top battery, centre watts, footer battery temp), fan/temperature ring (square, centre fan glyph), AirPods/input-source ring (top AirPods battery, centre input source, bottom volume arc).

Original KatiKati presets (new, using only fields in the shared snapshot; all are editable in the gallery):

| KatiKati preset | Kind | Top / line 1 | Centre / line 2 | Footer / accent |
|---|---|---|---|---|
| Kati Trio | Ring | Battery % (+ bolt/LPM) | Wi-Fi / active BT audio glyph | Volume arc; blue for BT playback |
| Charge Current | Ring | Battery % | Watts (fallback %) | Charging/LPM dot |
| Compute Pulse | Ring | CPU % | “CPU” glyph | Memory-pressure dots |
| Signal Scout | Ring | Wi-Fi signal % | Wi-Fi glyph | Throughput dots |
| Studio Monitor | Ring | Input volume % | Mic/input glyph | Output volume arc (blue for BT) |
| Disk Keeper | Ring | SSD used % | Drive glyph | Free-space dots |
| Thermal Duo | Ring | CPU % | Temperature (fallback `--`) | GPU load dots |
| Flowline | Text | ↑ upload rate | ↓ download rate | Semantic rate tint |
| Thermal Lens | Text | CPU % | Thermal state | — |
| Memory Ledger | Text | RAM % | Memory pressure state | Used GB |
| Charge Curve | Text | Battery % | Watts + time remaining | Charging state |
| Studio Line | Text | Active output device | Volume % | BT playback marker |
| Signal Card | Text | SSID or “Wi-Fi” | RSSI dBm / band | Signal bars |
| Disk Ledger | Text | SSD % | Free GB | — |
| Kati Mix | Text (2-line) | CPU % | RAM % | — |

Total: 13 reference-derived lessons + 15 original KatiKati presets = 28 entries. Presets store IDs, region metrics, glyphs and styles only; no assets. The gallery supports “Add to Menu Bar” within the 20-instance cap and previews with the current snapshot.

---

## 6. Atomic slices

Each numbered slice is made of small commits, each capped at 300 diff lines. New-file registration in `project.pbxproj` is included in the matching code commit and counted in its budget. A separate localization commit and separate `graphify-out/` commit follow every slice that changes UI strings or Swift.

### ST-1 — Licence foundation, shared models and snapshot

Commits:

1. **ST-1a — attribution and packaging (docs/resource only):** update `NOTICE`, add third-party notice resource, update `Scripts/package_release.sh` and app resource registration if needed. No behaviour change.
2. **ST-1b — style models:** `StatusTrioAppearance` (size clamp 16–36, default 24; shape; stroke; symbol scale; colour mode; Dock chip background), `DockWiFiItemPrefs` (ring source, glyph, tile shape, dots, background, stroke, scroll step/natural direction), persistence and clamp/round-trip tests. Extend `MenuBarStatModel.swift` only additively; keep existing keys readable.
3. **ST-1c — scene model:** pure `StatusTrioIconScene` value types and region geometry (top/middle/footer, arc trim, hit/centre metrics, 3-region enum). No rendering yet.
4. **ST-1d — shared snapshot:** `StatusTrioSnapshot` + `StatusTrioSnapshotStore` with ref-counted existing-service ownership, single publish path, snapshot merge rules, and tests proving N consumers still mean one acquisition and no timer/task.
5. **ST-1e — preset model pack:** `StatusTrioPreset` schema + the 9 text / 4 ring reference-derived presets; validation tests (unique IDs, valid metric/metric enums, template tokens resolve, unknown IDs drop safely).

Acceptance: builds; pure tests pass; no SwiftUI/visual change; no `.xcstrings`/`graphify-out` mixed into code commits.

### ST-2 — Three-region icon refinement and requested settings

Commits:

1. **ST-2a — renderer scene:** refactor `StatusTrioIconRenderer` to draw `StatusTrioIconScene`: top battery/charging/LPM marker, middle Wi-Fi/BT-audio/input-source/metric/watts glyph or text, bottom volume dots or arc (blue BT playback only in colour mode), scalable 16–36 pt, stroke widths 1.15/1.55/2.0, ring shapes, dark/light/clear/follow chip backgrounds. Keep template image, update dot, classic/date paths and cache (key includes scene/style/size). Add header attribution if adapted. Add geometry/rendering tests (arc bounds, 3 regions, dark/light/chip output, mono vs colour, cache key changes).
2. **ST-2b — menu-bar wiring:** `MenuBarStatusCoordinator` / `MenuBarSystemItem` use the new scene and appearance prefs, pass size from settings, keep one event-driven status service, preserve left-click Hub and right-click menu. Tests for size changes, legacy left/right/bottom indicator migration, no extra service acquisition.
3. **ST-2c — requested settings cards:** in `MenuBarHubSettingsBlock`: “Icon Size” slider 16–36 with Dock-fixed note; “Ring Stroke Width” live visual Light/Regular/Bold cards; ring shape, semantic colour/palette, Dock chip background, live preview. Accessibility labels, persistence, search index entries. No new timers.
4. **ST-2d — Dock Wi-Fi item customisation:** apply `DockWiFiItemPrefs` + shared scene to `WiFiVolumeFABView` (and shared Dock style use in `DockControlCenterWidgetView` if it renders the same chip); fixed Dock size, configurable ring source/glyph/dots/chip/stroke; scroll step/natural direction routing stays limited to the item. Add Dock Items settings card with live preview. Tests for clamp/persistence, ring mapping (Wi-Fi signal vs volume), scroll routing over/not-over scroll views.
5. **ST-2e — localisation commit** for all ST-2 keys across 12 locales; run `Scripts/check_localization.py`.
6. **ST-2f — `graphify-out/` commit** after `graphify update .`.

Commit budget estimate: 2a ~280, 2b ~220, 2c ~260, 2d ~280, 2e/2f separate. Split further if any diff exceeds 300.

Acceptance: settings match supplied Option 1/2 cards; menu-bar icon shows all three regions at sizes 16–36; Dock Wi-Fi item is customisable; primary click behaviour unchanged; 0 new idle timers.

### ST-3 — Split-arc hardware ring cards

Commits:

1. **ST-3a — model/geometry:** `HardwareRingCardModel` and arc geometry for CPU/GPU/RAM/SSD: top percentage, centre metric/temp (optional), bottom label; clamp/format helpers; tests for card states, split-arc trim, missing values.
2. **ST-3b — glass card view:** `HardwareRingCardView` with split-arc gauge, rounded-square glass material, subtle border, semantic fill, accessible combined label; a four-card strip (`CPU`, `GPU`, `RAM`, `SSD`) integrated into the Status Panel overview (reusable in Hub). Uses snapshot only; no sampling of its own. Tests for layout/model mapping.
3. **ST-3c — optional read-only telemetry:** capability-probed `HardwareSensorReader` for CPU/GPU temperature and fan RPM where macOS exposes read-only data, merged into the shared snapshot; no SMC writes, no root/helper; nil on failure. Fallbacks: RAM shows pressure/正常-style state and used GB; SSD shows used % + capacity; CPU/GPU omit temp or show `--`. Tests for missing/failing readers and no new service when readers are absent.
4. **ST-3d — localisation commit** for card labels/states in 12 locales.
5. **ST-3e — `graphify-out/` commit**.

Acceptance: four cards render in the panel with the screenshot's split-arc/glass language; data comes from the shared snapshot; temperature/fan degrade cleanly; no polling while the panel is closed.

### ST-4 — Deep Wi-Fi, Bluetooth, and Audio panels

Commits (each panel separately; split UI and reader if needed to stay ≤300):

1. **ST-4a — Wi-Fi details:** `WiFiLinkDetails` model + on-open CoreWLAN reader (RSSI/noise/SNR/channel/band/PHY/security/transmit rate, current network); nearby network list only while panel is open; click non-current network opens System Settings; no passwords/keychain/Location. Panel UI inside `StatusTrioView`; permission/redaction states. Tests for parsing/redaction, no password fields, on-close cancellation.
2. **ST-4b — Bluetooth device actions:** `BluetoothDeviceController` over `system_profiler` paired data + public IOBluetooth `openConnection`/`closeConnection`; connected-first grouping; explicit authorization states (no prompt on open; user action only; open Bluetooth privacy pane); connect/disconnect controls with in-flight state and read-back. No idle polling; cancel on close. Tests for grouping, permission states, in-flight guard.
3. **ST-4c — AirPods battery and listening modes:** L/R/Case component battery row (text/glyph layout), charging marks where reported, listening-mode capsules using the existing nil-safe selectors in `AudioOutputSwitcher`; fail closed when unsupported/ambiguous, read-back confirmation and bounded retry only while visible. Tests for component layout, mode fail-closed/rollback.
4. **ST-4d — Audio I/O panel:** sectioned Output/Input device lists with default switching, volume/mute, input selection, scroll-to-adjust preference and natural direction routed only over panel background/volume area; DDC volume row for supported external displays via existing DDC service. No idle work. Tests for scroll routing and preference defaults.
5. **ST-4e — localisation commit** (12 locales); **ST-4f — `graphify-out/` commit**.

Acceptance: each panel opens from the Status Panel/Dock click path without changing primary status-item click semantics; Wi-Fi never asks for a password; Bluetooth never prompts until user action; audio wheel does not steal scrolling from lists; closing panels cancels all work.

### ST-5 — Battery details, power flow and energy impact

Commits:

1. **ST-5a — Battery Details model/UI:** extend battery facts with adapter wattage, voltage, current, cycle count, health/condition, charge-limit state, LPM, time remaining from IOPS/IORegistry public data; missing fields show “Not available”. Battery panel section with read-only limit state and System Settings link. No PowerUI, no helper. Tests for formatting/fallback.
2. **ST-5b — power flow:** measured input/battery/system flow model (using reported telemetry; arithmetic only where inputs exist; no fabricated 0 W), static SwiftUI path diagram, optional branches hidden when unsupported; finite 2-second refresh only while the Battery panel is visible, cancelled on close. Tests for power-flow math, stale/missing sample rejection, zero-thickness handling.
3. **ST-5c — energy impact (opt-in, panel-only):** default-off setting; while Battery Details is open, sample CPU energy from `proc_pid_rusage` (and GPU time attribution only where existing non-private `IOAccelerator` data supports it), maintain a 60 s rolling window using monotonic intervals, show top 5 with expand; fallback to CPU activity %; no background interval, no `powermetrics`, no root. Tests for window weighting, PID reuse/baseline reset, fallback labels.
4. **ST-5d — localisation commit** (12 locales); **ST-5e — `graphify-out/` commit**.

Acceptance: details render with honest unavailable states; no private/privileged symbols or helpers; everything stops when the panel closes; setting defaults off.

### ST-6 — Multi-instance menu bar, presets gallery, ordering, and guide

Commits:

1. **ST-6a — instance store:** `MenuBarInstance` (id, kind text/ring, preset ID, optional token template, enabled, order, click target) + store capped at 20; add/remove/reorder/persistence/validation tests; migration of all existing menu-bar status items, including the existing multi-metric items, into one unified instance set under the same 20-item cap and one shared snapshot. No separate legacy menu-bar status item path remains after migration.
2. **ST-6b — instance renderer/coordinator:** status-item factory using shared `StatusTrioSnapshotStore`; text renderer (single-line, optional two-line) and ring renderer share cache/appearance; one status service/monitor acquisition regardless of instance count; right-click context menu and left-click Hub/status-panel routing; test that 20 instances still yield one acquisition and zero timers.
3. **ST-6c — original preset pack:** add the 7 ring + 8 text KatiKati presets from §5 as data + validation tests; no assets.
4. **ST-6d — settings manager and gallery:** Instances list (add/edit/remove/reorder, 20 cap, disabled state, live preview, “Add to Menu Bar” from presets), presets gallery grouped Reference/Original, upstream-inspired previews rendered from current snapshot. Split UI commits if >300.
5. **ST-6e — status-panel ordering and “Meet your icon”:** persisted module order (Wi-Fi → Bluetooth → Battery → Audio → Hardware → Network default), section ordering in the Status Trio settings pages, `SettingsSearchIndex` updates, and a new original “Meet your icon” guide (three-region legend, live preview, steps, Dock chip note, accessibility note). No copied illustrations. Split if >300.
6. **ST-6f — localisation commit** (12 locales); **ST-6g — `graphify-out/` commit**.

Acceptance: max 20 instances enforced; all instances update from one shared snapshot with no extra polling; gallery has 28 presets; primary click behaviour preserved; guide reachable from Menu Bar settings.

---

## 7. Verification gates

For every slice:

- Build the app and test targets with the repository's existing commands.
- Run focused unit tests for the slice plus existing affected tests: `MenuBarStatModelTests`, `MenuBarSystemTitleTests`, `SystemMonitorMathTests` (and new tests listed above).
- Check each commit: `git diff --numstat` sum ≤ 300 for code commits; `Resources/Localizable.xcstrings` and `graphify-out/` isolated in their own commits.
- Verify `git diff` for the five frozen files is empty.
- Search/check for new `Timer`, `Task.sleep` loops, background pollers, `NSTimer`, or repeating observers; only visible-panel finite tasks allowed.
- Run `Scripts/check_localization.py` after each localization commit and confirm all 12 gate locales are updated.
- Run `graphify update .` after code changes and commit `graphify-out/` separately.
- Confirm no private/privileged features (PowerUI, helper, root, keychain/Location, Wi-Fi passwords) are enabled by default.

Final ST-6 verification: full existing unit suite (note any skips), localization check, packaging check for `NOTICE`/third-party notice in the built app bundle, 20-instance/shared-snapshot test, and manual visual check of the four hardware cards, menu-bar/dock chip, settings cards, deep panels, and guide.

## 8. Open decisions for approval

1. **Approach:** accept these six slices and commit budgets as the implementation sequence.
2. **Temperature/fan:** OK to ship CPU/GPU temperature and fan RPM as optional read-only, capability-probed fields with `--` fallback (recommended), or keep them permanently deferred?
3. **Energy impact:** OK with CPU-energy-first, panel-open-only, default-off implementation without IOReport GPU attribution (recommended), or should energy impact be deferred entirely?
4. **Dock scope:** confirm the “Dock icon” requirement means customising KatiKati's existing Dock Wi-Fi chip/FAB (`WiFiVolumeFABView` / Dock II item), not replacing KatiKati's Dock application icon (recommended).

No code work begins until this plan is approved.
