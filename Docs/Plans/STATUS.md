# KatiKati repository status and device handoff

Updated 2026-12-29. This is the current status index for `main` and the active plans in `Docs/Plans/`.

## Local livecheck · 2026-12-29

- Livecheck baseline: `main` = `f9e0d4042e3c6128f13dfefead2151a2a798970d`; clean tree, no stashes, one worktree, no merged local feature branches. The probe correction and docs follow-up are committed on `main`.
- Signed build: `Scripts/build_and_run.sh run` succeeded; `--check-signing` exit 0 (adhoc signature restored by re-signing).
- **Status Trio (PR #20):** the primary ring menu bar icon (`Battery 100%` in accessibility, charging bolt, indicator dots) and the Dock Wi-Fi chip rendered. The Dock chip opened the Control Center/Quick Settings panel; network rates updated live (`8.8 MB/s / 63 KB/s` → `27 KB/s / 21 KB/s`). The stored instance list has one ring instance (`kk.ring.katiTrio`); no text instance was configured. Deep Wi-Fi/Bluetooth/Battery/Audio popovers and scroll-to-adjust volume were not completed because the computer connection dropped during accessibility clicks.
- **MOD-1–MOD-5:** stored Dock slot order matches the default preset Weather → Shelf → Apps → Drawer → Live Music → Screenshots, Clipboard, Dictionary, Translate, Terminal, Downloads, Trash; Translate was visible in the dock. The independent Quick Settings grid rendered 18 buttons (including Dock Auto-hide, Dark Mode, Keep Awake, Hide Desktop, Hidden Files, Path Bar, Mute Mic). Shelf/Drawer drag-and-drop, Settings reorder, left-⌘ double-tap versus fast ⌘C/⌘V, and Settings↔`Dock · …` sync were not completed live.
- **TR-1–TR-3:** complete on `main`; this pass observed the Translate Dock utility in the default Dock layout. The translation flow was not re-run.
- **Idle CPU:** 1.58% average over 10 × 1 s samples after a 15 s wait, audio paused and panels closed.
- **Runtime input hygiene:** **resolved as a probe artifact, not a KatiKati regression.** The only active `.defaultTap` is the green-button tap for `leftMouseDown/leftMouseUp` (ID `1548233367`, enabled) on its dedicated thread; static input hygiene passes and the press path has bounded AX timeouts. Native C and Python `CGGetEventTapList` probes on macOS 27.3.1 showed the identical reset pattern on KatiKati and on Vorssaint/BetterAndBetter taps: a fresh call reported e.g. min 149 µs, avg 5.22 s, max 21.68 s; the immediate next call reported min=avg=max 5.22 s. This matches Apple's documented side effect that each call resets min/max to avg, so idle/event-age values cannot prove a callback stall. The live probe now prints latency fields as diagnostics only and keeps the tap-count/window checks; **5 consecutive runs exited 0 with 1 active `.defaultTap`**. No Swift change was needed.
- **`DownloadManagerTests`:** isolated run on `main` had 26 tests, 2 skipped, 6 failures across 4 tests — the serial flake reproduces.
- **Backlog unchanged:** `TR-4` manual acceptance only; `AUD-3` not started; `SH-6` on hold; ST-1–ST-6 implementation in place with the user manual checklist below still open; no `graphify-out/` baseline so Graphify was not run.

## Manual livecheck checklist (user-run, signed build)

These six items were not completed live because accessibility-driven clicks disconnected the session. Do not treat them as verified.

1. **Deep status popovers:** click the Status Trio menu bar icon; click Wi-Fi, Bluetooth, Battery, and Audio in turn. Record whether each panel opens and shows live values. Optionally configure a text instance in Settings → Menu Bar and record whether it renders next to the ring instance (the stored prefs had one ring instance only).
2. **Scroll-to-adjust volume:** open the Audio popover or Control Center, scroll over the Volume row, and record whether the level changes.
3. **Shelf/Drawer drag-and-drop:** drag an item between Shelf, Drawer, and Dock slots; record whether it lands and stays where dropped.
4. **Settings slot reorder:** reorder a Dock slot in Settings → Dock; record whether the Dock order matches the new order.
5. **Left-⌘ double-tap vs fast copy/paste:** double-tap left ⌘ and record whether Launcher opens; then use fast ⌘C and ⌘V in a text field and record whether text copies/pastes without opening Launcher.
6. **Quick Settings ↔ Settings toggle sync:** toggle Dock Auto-hide (or another `Dock · …` control) in Quick Settings; check that the same switch in Settings shows the new value, then reverse it and check again.

## Final consolidated state

- Branch: `main`, with all local and fetched branch tips already ancestors of `main`. No merge conflicts occurred.
- Branches verified merged (removed during handoff): `feat/modular-ui-overhaul`, `feat/translation-ocr`, `feat/translation-widget-dock`, `origin/feat/modular-ui-overhaul`, `origin/feat/translation-widget-dock`, `origin/wakilibaraka-menubar-livecheck`.
- No stashes, no open GitHub PRs, and a single worktree in `/Users/baraka/Desktop/KatiKati`.
- The five behavior-frozen files have no changes in this consolidation: `WindowLiftAvoidanceController.swift`, `AppTracker.swift`, `DragController.swift`, `AccessibilitySource.swift`, `FullscreenIntentMonitor.swift`.
- Exact commit SHAs and the final gate table are in the repository handoff report and in the commit log for this update.

### Verification gates (exit 0)

- `python3 Scripts/generate_settings_search.py --check`
- `python3 Scripts/check_localization.py`
- `python3 Scripts/check_debug_switches.py`
- `python3 Scripts/check_input_hygiene.py`
- `python3 Scripts/check_idle_wakeups.py`
- `python3 Scripts/live_check_input_hygiene.py` (2026-12-29 signed build: 5 consecutive runs exit 0; latency fields are diagnostics only after the probe-artifact correction)
- `Scripts/build_and_run.sh --check-signing`
- `Scripts/build_and_run.sh --test` (handoff run: **4,803 tests executed, 2 skipped, 0 failures**; note: isolated `DownloadManagerTests` on 2026-12-29 reproduced 6 failures across 4 tests — serial flake)
- `python3 Scripts/check_availability_warnings.py /tmp/katikati-test.log`

## Completed tracks

| Track | Status and evidence |
| --- | --- |
| `NR-1`–`NR-5` | Complete. Notch-at-rest arbitrator, dual-wing UI, claim adapters/skins, unified toasts, settings/locales and livecheck receipts in [NOTCH_REST_OVERHAUL_PLAN.md](NOTCH_REST_OVERHAUL_PLAN.md) and `NotchPresetEvidence/live/NR-5/observations.md`. Key commits: `f67b9013`, `b763dcc6`, `25de4da8`, `116adf45`, `9a211235`, `d615eaaf`, `a7757d5a`, `a47c164e`, `69e00504`, `102efe7f`, `a17f3280`, `7e0875b6`, `52cf165d`. |
| `NP-P1`–`NP-P4` | Complete. NP-P1 `e01c8456`, NP-P2 `5431fec9`, NP-P3 `e31a4d02`; the NP-P4 polish/livecheck pass landed in `3248e66f`, `4d338ac7`, `0d9b70c7`, `a43fe22c`, `e97b062b`, `8496e044`, `2913f06d`, `b4a285e0`, with evidence `84dfb8c6` in `NotchPresetEvidence/live/NP/observations.md`. Not re-observed in that pass: Camera Mirror/detail modals/Settings/skin switching, external display, active media/call/AI/Smart Home/download resting wings on the final build, and wing click/hover actions. |
| `TR-1`–`TR-3` | Complete. `fee11e8a` (shared translation session/request lifecycle), `e7d60f44` + `69e50871` (SideDeck translation page and dashboard widget), `ffc123d7` + `a5760ac4` + `95d8c274` (Translate Dock utility, floating tool, macOS services menu), all in the 12 supported locales. |
| `TR-4` | Code landed on `main` on 2026-12-22: `140839e0` (on-demand screen OCR + text cleanup), `5c897d49` (Screenshot OCR Translate shortcut and Scan Screen handoff), `dd2f03ba` (12-locale strings), merged in `0bd36aeb`. No live hardware acceptance receipt is recorded; see backlog below. |
| `MOD-1`–`MOD-5` | Complete. See [MODULAR_UI_OVERHAUL_PLAN.md](MODULAR_UI_OVERHAUL_PLAN.md) for the per-track commit list: MOD-1/MOD-2 ordered Dock slots, Shelf/Drawer and preset, MOD-3 launcher modifier shortcuts (`4463894d`, `7736f2b0`), MOD-4 demand-driven standalone AI tracking (`98be87dc`), MOD-5 Control Center Quick Settings grid/editor (`d4280070`, `eb3d99a4`, `bbcf27af`, `98e56cf3`, `b5ec87a9`). |
| Loop parity window-management port (Phases 1–4) | Complete and verified on `main`. Vertical thirds and two-thirds `SnapPosition` zones, `SnapZonePlanner.verticalThirds`, the `verticalThirds` and `verticalTwoThirds` catalog cards, and five shortcut actions; 14 resize/move increment shortcuts and Command Bar rows through `WindowGeometryIncrement` and `WindowSnapService.apply(_:)`; bounded per-window `WindowFrameHistory` with Snap Undo, Restore Initial Window Frame and prune support; `WindowStashPlan` and `WindowStashService` with persisted recovery. All strings are in the 12 supported locales, and every adapted file carries Loop GPL-3.0 attribution; `CHANGELOG.md` credits Loop. Focused tests: `WindowSnapTests`, `ShortcutsTests`, `CommandBarTests`, `AutomationCommandTests`, `WindowGeometryIncrementTests`, `WindowFrameHistoryTests`, `WindowStashPlanTests`, `WindowStashServiceTests`. |

## Remaining future backlog

- **`TR-4` (acceptance only):** Screenshot OCR Translate is implemented and merged (`140839e0`, `5c897d49`, `dd2f03ba`, `0bd36aeb`). What remains is a manual/live acceptance pass on a signed build if the owner still wants one; no code gap is known.
- **`AUD-3`:** Not started. `NotchMusicPanel.swift` keeps AUD-2 discovery active while the music card is visible but draws nothing yet; AUD-3 is the source pill and secondary audio strip.
- **`SH-6`:** Intentionally on hold pending owner scope choice. The baseline `SmartHomeConnectionWatch` edge detector, opt-in preference and tests exist in `SmartHomeStore.swift` / `SmartHomeCoreTests.swift`; the offline-notification UI wiring is not shipped.
- **`graphify-out/graph.json` size note:** the tracked graph was **52,961,688 bytes (~50.5 MiB)** at `84392cb5` and is rewritten whole on every rebuild. Commit `7ee31840` removed the tracked `graphify-out/` tree because `graphify-out/` is gitignored and the worktree files were deleted; the current ignored worktree graph is a local incremental rebuild (72 nodes), not the full committed graph. Decide whether to restore a full tracked graph (large blob) or keep graph output local; meanwhile `graphify-out/` stays out of git and does not affect the clean tree.
- **Plan-level manual checks still open** (not blocking code/test gates): broader signed-build README screenshots, physical fast-input/copy-paste under load, display hot-plug and VoiceOver/long-translation passes listed in the individual plans.

## Updated documentation in this pass

- [MODULAR_UI_OVERHAUL_PLAN.md](MODULAR_UI_OVERHAUL_PLAN.md)
- [NOTCH_REST_OVERHAUL_PLAN.md](NOTCH_REST_OVERHAUL_PLAN.md)
- [MODULAR_NOTCH_PRESETS_PLAN.md](MODULAR_NOTCH_PRESETS_PLAN.md)
- [HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md](HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md) (progress log records the final Loop-parity verification)
- [HYBRID_PLAN.md](../../HYBRID_PLAN.md) append-only status log
- [LANES.md](../../LANES.md) worktree status line
- Probe correction: `Scripts/live_check_input_hygiene.py` (latency is diagnostic only; `CGGetEventTapList` resets min/max to avg)
