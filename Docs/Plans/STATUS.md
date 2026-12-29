# KatiKati repository status and device handoff

Updated 2026-12-29. This is the current status index for `main` and the active plans in `Docs/Plans/`.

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
  - `live_check_dock_layout.py` — **FAIL** (exit 1): `windows`, `split3`, `split4`, `split5`, `centered` report `trailing/leading dead plate 6/14 pt` (plate 6 pt pad, content 14 pt pad). Dock layout files were not touched by this pass.
  - `live_check_launcher.py` — **FAIL** (exit 1): synthetic Option+Shift+Space did not surface the Launcher in the AX tree.
  - `live_check_tiling_presets.py` — **FAIL** (exit 1): the `ribbon` preset put one window off screen at x=1709; the other measured presets were on screen with no overlaps.
  - `live_check_native_hidden.py` — **FAIL** (exit 1): pressing the "Status Trio" row did not remove it from the AX list; reveal returned it to (1558, 4).
  - `live_check_chip.py --chip pop` — **FAIL** (exit 1): the click at (398,1087) did not change windows (front=TextEdit before and after).
  - `Scripts/check_mig5_bridge.py` — **NOT RUN (hardware-blocked)**: only the built-in display is online (single 1710×1112 logical display), no external display connected.
- **Not verified live (manual acceptance still open):**
  - Status Trio deep Wi-Fi / Bluetooth / Battery / Audio popovers, text + ring menu-bar instances, scroll-to-adjust volume, and the four hardware ring cards.
  - MOD-1–MOD-5: Shelf/Drawer drag-and-drop, Settings → Dock slot reorder, left-⌘ double-tap vs. fast ⌘C/⌘V, Quick Settings ↔ Settings toggle sync.
  - `TR-4` Screenshot OCR Translate end-to-end live flow.
  - `AUD-3` live source pill + secondary strip with two or more audio sources (model and UI are built and unit-tested; only one source was not enough to exercise it in this pass).
  - README screenshot refresh (desktop session was not clean: other apps occupy most of the display).
- **Idle/build environment note:** `build_and_run.sh --test` re-signs and relaunches the Debug app after every run; `check_local_app_bundles.swift` therefore only exits 0 while that duplicate is quit.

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
