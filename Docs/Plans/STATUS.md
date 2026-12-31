# KatiKati repository status and device handoff

Updated 2026-12-31. This is the current status index for `main` and the active plans in `Docs/Plans/`. The one-page plan index is [PLANS.md](../../PLANS.md). The user manual is [Docs/MANUAL.md](../MANUAL.md).

## Plan consolidation and manual pass · 2026-12-31

- **Phase A audit (plan check against code):**
  - `STATUS_TRIO_PORT_PLAN.md`: `ST-1`–`ST-6` are in the code (`StatusTrioView` has Wi-Fi link details, energy impact, listening mode, DDC and natural direction). Manual hardware acceptance items remain open and are listed in [PLANS.md](../../PLANS.md) §1.
  - `MODULAR_NOTCH_PRESETS_PLAN.md`: 15 open checkboxes, all future or hardware acceptance items (geometry, providers, Wijeti widgets, library, editor, live events, accessibility matrix, motion measurements, release note). No software-actionable item was closed in this pass.
  - `CONSOLIDATION_WISHLIST_PLAN.md`: the per-app idle model and timer (`T1.6`) were already in `Core/Support/QuitOnLastWindow.swift`, but the Settings table had no way to set a per-app delay. The gap was closed in this pass (see the slice below). `T1.7`, `T1.8`, `T2.1`–`T2.6` and all Tier 3–4 slices are unstarted owner-gated features; they stay in the backlog.
  - `SETTINGS_REDESIGN_PLAN.md`: this file is not in `Docs/Plans/` and is not tracked in git (`Docs/*.md` is ignored); a local working note sits at `Docs/SETTINGS_REDESIGN_PLAN.md`. Its software phases are in the code (`SettingsShell`, `SettingsStage`, `SettingsDraft`, `SettingsLayoutClass`, `TimeOfDayPalette`, sidebar search, resizable window) and 41 Settings pages open in `live_check_settings_tabs.py`.
- **Code slice landed:** `T1.6` per-app idle delay. New pure `IdleAppAutoQuitPolicy.perAppTimeoutMinuteOptions` and `rulesBySettingTimeout(_:for:in:)`; `QuitOnLastWindowService.idleTimeout(for:)` and `setIdleTimeout(_:for:)`; `Idle After` submenu (Default, 5m, 15m, 30m, 60m) in the `QuitAppRulesTable` clock menu; `testPerAppTimeoutRoundTripAndStandaloneDefault`. Focused `QuitOnLastWindowPolicyTests`: 6 tests, 0 failures. `check_localization.py`, `check_debug_switches.py` and `check_idle_wakeups.py`: exit 0. No localization catalog change was needed (all strings used exist). `Resources/SettingsSearchContent.json` was regenerated (the `Idle App Rule`/`Remove` captions moved to the `Default` row); `generate_settings_search.py --check` exit 0. `Scripts/build_and_run.sh --resign` then `--check-signing` exit 0 (the focused test build is unsigned, so the app was re-signed after it). The full `--test` suite was not run again for this slice.
- **Phase B:** root [PLANS.md](../../PLANS.md) created with shipped tracks, the open backlog, and the archive index. Plan files stay in place.
- **Phase C:** [Docs/MANUAL.md](../MANUAL.md) created; 7 screenshots in `Docs/assets/manual/` (`01`–`07`). The request text ended at item 06, so `07-settings-window.png` is an extra. Screenshots `04`–`07` come from the debug build (version 0.18.0 (54)); `01`–`03` and `06` come from the earlier signed build of the same day.
- **Not changed:** the five behavior-frozen files have 0 diff. The `check_mig5_bridge.py` sync gate is still red from the parallel Wijeti session (see the triage section below).

## Consolidation pass · 2026-12-29

- **Code baseline:** `main` at `95f382e8` (pushed to `origin/main`); the documentation consolidation commit follows this file. `origin/wakilibaraka-menubar-livecheck` is an ancestor of `main` and kept; one worktree in `/Users/baraka/Desktop/KatiKati`; no stashes; no local feature branches. The five behavior-frozen files have 0 diff against `978c2574`.
- **Slices landed:**
  - `704450ce` — **`DownloadManagerTests` serial flake fixed.** Root cause: several tests constructed services against the user's real `~/Downloads` folder and shared defaults domains, so a browser partial file there could inject a row into `items` (breaking `.first` assertions and pausing the wrong row), and a stale aria2 poll could flip a paused row back to active. Every test now gets an isolated temp Downloads directory and defaults suite, and `DownloadManagerService.apply` keeps a locally paused row's state. Focused run: 27 tests, 2 skipped, 0 failures; 3 consecutive isolated runs green; also a new `testStalePollDoesNotUnpauseAPausedTorrent`.
  - `5234bdb4` — **AUD-3 pure model.** `AudioMixerPresentation` in `Core/Support/NowPlayingProgress.swift` derives the source pill (primary source name, stream count) and capped secondary rows (mute, volume, pin, solo, overflow) from `AudioSessionRegistry`; 6 `AudioMixerPresentationTests`.
  - `c2344fb3` — **AUD-3 UI wiring.** `NotchMusicPanel` draws the source pill (cycles primary) and the secondary strip (pin/mute/volume) from the existing `AudioSessionsCoordinator` registry; `AudioSessionsCoordinator.pin(_:)` added. No timers; discovery still only runs while the card is visible.
  - `95f382e8` — **AUD-3 12-locale strings.** `Switch Audio Source` and `Audio Sources` in `Resources/Localizable.xcstrings` (3131 keys × 12 locales).
- **ST-6 final checks:** `testNormalizeKeepsPrimaryAndCapsKnownInstancesAtTwenty` and `testTwentyInstancesShareOneServiceLifetime` pass in the full suite; the 28-preset catalog test passes. `LICENSE` (35,149 B) and `NOTICE` (23,956 B) match the root files byte-for-byte inside `build/DerivedData/Build/Products/Debug/KatiKati.app/Contents/Resources/`; `Scripts/package_release.sh` checks both with `cmp`. `NOTICE` §13 records the Apache-2.0 Status Trio attribution.
- **Plan reconciliation:** in [MODULAR_NOTCH_PRESETS_PLAN.md](MODULAR_NOTCH_PRESETS_PLAN.md), 2 of 17 open checkboxes were verified landed (`1.3` shared snapshot/actions, `7.2` lyric modes) and marked done; the other 15 remain open future or hardware items. In [CONSOLIDATION_WISHLIST_PLAN.md](CONSOLIDATION_WISHLIST_PLAN.md), `T1.3`/`T1.4` were verified in `KeyGuardService`/`KeyGuard.swift` and marked done; remaining Tier 1–2 and all Tier 3–4 slices are owner-gated. `LIQUID_NOTCH_PORT_PLAN.md` privacy/non-affiliation item is covered by `NOTICE` §§LRCLIB/ESPN. `STATUS_TRIO_PORT_PLAN.md` and `HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md` updated; `LANES.md` and `CHANGELOG.md` updated.

### Automated gates (all on `95f382e8`, exit 0)

| Gate | Result |
| --- | --- |
| `python3 Scripts/generate_settings_search.py --check` | exit 0 |
| `python3 Scripts/check_localization.py` | exit 0 — 3131 referenced keys, catalog 3131 × 12 locales |
| `python3 Scripts/check_debug_switches.py` | exit 0 — 106 switches |
| `python3 Scripts/check_input_hygiene.py` | exit 0 — all rules passed |
| `python3 Scripts/check_idle_wakeups.py` | exit 0 — 37 notch files |
| `Scripts/build_and_run.sh --check-signing` | exit 0 — "KatiKati Local Code Signing", running instance is this bundle |
| `swift Scripts/check_local_app_bundles.swift --dry-run` | exit 0 with the dev duplicate closed (the script has no executable bit, so it is run with `swift`; it reported one duplicate in `build/` it would move to Trash) |
| `Scripts/build_and_run.sh --test` | exit 0 — **4,850 tests executed, 2 skipped, 0 failures** (log `/tmp/katikati-test.log`) |
| `DownloadManagerTests` isolated ×3 | exit 0 each — 27 tests, 2 skipped, 0 failures |
| `python3 Scripts/check_availability_warnings.py /tmp/katikati-test.log` | exit 0 — no availability warnings |
| Built `.app` `LICENSE` / `NOTICE` | byte-identical to root files |
| `graphify update .` | local ignored `graphify-out/graph.json` (40,239 nodes) refreshed; not committed |

### Livecheck (signed build via `Scripts/build_and_run.sh run`, pid 8557)

- **Runtime input hygiene:** `python3 Scripts/live_check_input_hygiene.py` — **3 consecutive runs exit 0**, 1 active `.defaultTap` (green-button tap). Latency fields are diagnostic only.
- **Idle CPU:** 10 × 1 s `top -l 2 -s 1` samples after 15 s settle: `2.5, 7.7, 2.1, 2.3, 2.7, 2.2, 1.9, 2.6, 2.6, 4.4` → **3.1 % average**. The desktop was busy with other apps during the sample (earlier pass on the same machine measured 1.58 %).
- **Automated live-check scripts:**
  - `live_check_settings_tabs.py` — **PASS** (exit 0, all 41 Settings pages opened a 1080×700 window).
  - `live_check_side_deck.py` — **PASS** (exit 0, handle, rail, presets, page actions, Dock Weather, keyboard and vertical clearance; Storage Scan fires once on click).
  - `live_check_funnotch.py` — **PASS** (exit 0, 13 ear widgets, 60 pt ceiling, no duplicate daemons, 12 locales).
  - `live_check_smart_home.py` — **exit 0 (non-strict)**; SideDeck Home shows Google Home controls; the notch pages menu was reported missing ("not on screen").
  - `live_check_dock_layout.py` — **PASS** (exit 0, clean desktop, 2026-12-29 triage): every mode `pads 6/6`, window matches the published strip (`windows`/`centered` plate 1424, content 1412; `split3`/`split5` 1017, content 1005; `split4` 833, content 821; see the triage section below for the fix).
  - `live_check_launcher.py` — **PASS** (exit 0): double tap of left Command (the launcher's default trigger) opened the Launcher in the AX tree (`AXTextField:Launcher`, `AXButton:Search`); Escape posted to the app dismissed it.
  - `live_check_tiling_presets.py` — **PASS** (exit 0): all 9 presets moved all 4 staged windows; `ribbon` shows 2 columns on screen (8 and 863) and parks 2 off-viewport columns at 1709 with the designed 1 pt peek (`StripParking.peek`, RT-2), 0 overlaps between on-screen columns.
  - `live_check_native_hidden.py` — **PASS** (exit 0, two displays online): Leaf (1705, -1293 on the LG menu bar) moved to (-2302, -1293) (leftmost display minX - 2000), then Reveal returned it to (1705, -1293); store left empty.
  - `live_check_chip.py --chip pop` — **PASS** (exit 0): first click at (1092, 1087) opened the Drawer popup panel (`KatiKati L3 842,933,498,168`); the 20 pt hover tooltip and Window Server windows no longer count as a fired chip.
  - `Scripts/check_mig5_bridge.py --duration 12 --require-displays 2` — **sync gate FAIL, rest PASS with `--skip-sync`** (two displays online: Built-in Retina 1710×1112 and LG HDR 4K 2304×1296 at -302,1112): bridge copies drifted — canonical `~/Wijeti/Sources/WijetiCore/WijetiBridge.swift` (2026-12-23) has newer URL actions (`refresh`, `reload`, `lockAll`, `interactive`, `layout`) than `Vendor/WijetiBridge/WijetiBridge.swift` (2026-12-16); that Wijeti work is from a parallel session, so the vendored copy was not re-synced here. With `--skip-sync`: PASS for both peer pids, safeAreas and dockBands cover both display UUIDs (`37D8832A…` built-in, `402CE39A…` LG), 2 clearance bands, heartbeats advanced, idle soak CPU avg 1.77 % KatiKati / 1.36 % Wijeti.
- **Not verified live (manual acceptance still open):**
  - Status Trio deep Wi-Fi / Bluetooth / Battery / Audio popovers, text + ring menu-bar instances, scroll-to-adjust volume, and the four hardware ring cards.
  - MOD-1–MOD-5: Shelf/Drawer drag-and-drop, Settings → Dock slot reorder, fast ⌘C/⌘V vs. left-⌘ double-tap, Quick Settings ↔ Settings toggle sync (left-⌘ double-tap opening the Launcher is now covered by `live_check_launcher.py`).
  - `TR-4` Screenshot OCR Translate end-to-end live flow.
  - `AUD-3` live source pill + secondary strip with two or more audio sources (model and UI are built and unit-tested; only one source was not enough to exercise it in this pass).
  - README screenshot refresh (desktop session was not clean: other apps occupy most of the display).
- **Idle/build environment note:** `build_and_run.sh --test` re-signs and relaunches the Debug app after every run; `check_local_app_bundles.swift` therefore only exits 0 while that duplicate is quit.

## Clean-desktop livecheck triage · 2026-12-29

Quiet desktop (Finder + Freebuff visible; Antigravity, nuru, Pearcleaner, Google Chrome, github hidden), two displays online (Built-in Retina 1710×1112; LG HDR 4K 2304×1296 at -302,1112). The five behavior-frozen files still have 0 diff against `978c2574`.

- **Commits on `main` (each ≤ 300 diff lines, one concern):**
  - `74f9e5db` — **dock dead-plate padding (real bug).** The bar strip padded its trailing end with an extra `barTrailingClearance` (10 pt, scaled ≈ 7 pt at the 46 pt bar) for the Control Centre capsule, which now stands outside the plate; live measurement was 7 pt leading / 14 pt trailing in every bottom-bar mode. Removed the extra trailing padding and the same clearance from `modularIslandWidth`; plates now measure 6/6 pt in all five modes. `StripPlacementTests` updated.
  - `2287e0e4` — **first click on a dock chip (real bug found by the chip re-run).** After a fresh launch the first click on any chip (pop, trash, shelf) only made the dock panel key and did nothing; the second opened the popup. `DockFocusablePanel.sendEvent` makes the panel key on a left mouse-down when it is not key and passes the same click on. Popup now opens on the first click.
  - `2667cb95` — **strip frame dump + dock/chip harness.** `DockStripView` re-dumps the chip frames when the strip root rect changes and writes atomically; `live_check_dock_layout.py` waits for unchanged on-screen frames matching a window and for the old instance to exit between modes; `live_check_chip.py` waits for settled frames and counts only KatiKati panels ≥ 60 pt tall (or KatiKati in front) as fired.
  - `6a6a1386` — **launcher harness.** Uses the real default trigger (double tap of left Command, `flagsChanged` keyCode 55) and posts Escape to the KatiKati process instead of the frontmost app.
  - `1eeab7c0` — **native hidden harness.** Reads off-bar items at negative x (the hide target is -2302 on two displays, previously filtered out) and accepts a reveal back on the same menu bar row within 120 pt, printing the macOS re-slot delta.
  - `b8e81df6` — **tiling harness.** Waits for a steady layout (1.5 s unchanged after a 5 s warm-up); treats a ≤ 4 pt edge sliver as a ribbon-parked column (x=1709 is the designed 1 pt peek of `StripParking.parked`, not an off-screen bug) and ignores overlaps with parked columns.
- **Not a bug:** `ribbon` at x=1709 is `StripParking.peek` (1 pt sliver at the 1710 pt screen's right edge); the 9-preset run is green with 2 ribbon columns visible and 2 parked.
- **Dual-display bridge:** see the `check_mig5_bridge.py` bullet under Automated live-check scripts (dockBands and safeAreas now cover both displays; the sync gate is red because the Wijeti canonical bridge file changed in a parallel session).

### Clean-desktop triage gates (final commits above, exit 0)

| Gate | Result |
| --- | --- |
| `git diff --check` | exit 0 |
| `python3 Scripts/generate_settings_search.py --check` | exit 0 |
| `python3 Scripts/check_localization.py` | exit 0 — 3131 referenced keys, catalog 3131 × 12 locales |
| `python3 Scripts/check_debug_switches.py` | exit 0 — 106 switches |
| `python3 Scripts/check_input_hygiene.py` | exit 0 — all rules passed |
| `python3 Scripts/check_idle_wakeups.py` | exit 0 — 37 notch files |
| `python3 -W error::SyntaxWarning -m py_compile Scripts/live_check_*.py` | exit 0 |
| `Scripts/build_and_run.sh --check-signing` | exit 0 — "KatiKati Local Code Signing", running instance is this bundle |
| `Scripts/build_and_run.sh --test` | exit 0 — **4,850 tests executed, 2 skipped, 0 failures** (log `/tmp/katikati-test.log`); re-signed and relaunched |
| `python3 Scripts/check_availability_warnings.py /tmp/katikati-test.log` | exit 0 — no availability warnings |
| `Scripts/live_check_*.py` (5 scripts above) | all exit 0 on the re-signed build |
| `graphify update .` | local ignored `graphify-out/` refreshed; not committed |

## Completed tracks

| Track | Status and evidence |
| --- | --- |
| `NR-1`–`NR-5` | Complete. Notch-at-rest arbitrator, dual-wing UI, claim adapters/skins, unified toasts, settings/locales and livecheck receipts in [NOTCH_REST_OVERHAUL_PLAN.md](NOTCH_REST_OVERHAUL_PLAN.md) and `NotchPresetEvidence/live/NR-5/observations.md`. |
| `NP-P1`–`NP-P4` | Complete. NP-P1 `e01c8456`, NP-P2 `5431fec9`, NP-P3 `e31a4d02`, NP-P4 polish/livecheck `3248e66f`…`b4a285e0`, evidence `84dfb8c6`. Not re-observed in that pass: Camera Mirror/detail modals/Settings/skin switching, external display, active media/call/AI/Smart Home/download resting wings, wing click/hover actions. |
| `TR-1`–`TR-3` | Complete. `fee11e8a`, `e7d60f44`, `69e50871`, `ffc123d7`, `a5760ac4`, `95d8c274` in 12 locales. |
| `TR-4` | Code landed (`140839e0`, `5c897d49`, `dd2f03ba`, merged `0bd36aeb`). No live hardware acceptance receipt. |
| `MOD-1`–`MOD-5` | Complete. See [MODULAR_UI_OVERHAUL_PLAN.md](MODULAR_UI_OVERHAUL_PLAN.md). |
| `AUD-1`–`AUD-3` | `AUD-1`/`AUD-2` (`a83b6282`, `c6dc22c7`) and `AUD-3` (`5234bdb4`, `c2344fb3`, `95f382e8`) complete in code and tests; AUD-3 live check with two audio sources remains open. |
| Loop parity window-management port (Phases 1–4) | Complete and verified on `main`; Loop attribution retained in every adapted file, `NOTICE` and `CHANGELOG.md`. |
| `ST-1`–`ST-6` | Implementation in place; ST-6 final checks pass (20-instance tests, 28 presets, `LICENSE`/`NOTICE` bundled). Manual visual checks remain open. |

## Remaining future backlog

- **`TR-4` (acceptance only):** no known code gap; manual on-device acceptance remains if wanted.
- **`AUD-3` (live acceptance only):** play two audio sources, open the notch music card and check the pill + secondary strip.
- **`SH-6`:** on hold pending owner scope choice; baseline `SmartHomeConnectionWatch` edge detector, preference and tests exist; offline-notification UI not shipped.
- **Wishlist:** `CONSOLIDATION_WISHLIST_PLAN.md` remaining Tier 1–2 items and all Tier 3–4 items are unstarted and owner-gated. `MODULAR_NOTCH_PRESETS_PLAN.md` has 15 open future/hardware acceptance items.
- **Owner/release:** notarization, real Sparkle public key, release build matrix, README screenshots refresh, and the `PRODUCTION_READINESS_2026-11-11.md` release checklist.
- **`graphify-out/`:** stays gitignored/local; the local graph is a full 40,239-node rebuild. Decide separately whether to track a large graph again.

## Updated documentation in this pass

- [STATUS.md](STATUS.md) (this file)
- [STATUS_TRIO_PORT_PLAN.md](STATUS_TRIO_PORT_PLAN.md)
- [MODULAR_NOTCH_PRESETS_PLAN.md](MODULAR_NOTCH_PRESETS_PLAN.md)
- [CONSOLIDATION_WISHLIST_PLAN.md](CONSOLIDATION_WISHLIST_PLAN.md)
- [HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md](HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md)
- [LIQUID_NOTCH_PORT_PLAN.md](LIQUID_NOTCH_PORT_PLAN.md)
- [HYBRID_PLAN.md](../../HYBRID_PLAN.md)
- [LANES.md](../../LANES.md)
- [CHANGELOG.md](../../CHANGELOG.md)
