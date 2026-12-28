# KatiKati repository status and device handoff

Updated 2026-12-28. This is the current status index for `main` and the active plans in `Docs/Plans/`.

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
- `Scripts/build_and_run.sh --check-signing`
- `Scripts/build_and_run.sh --test` (full XCTest suite: **4,803 tests executed, 2 skipped, 0 failures**)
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
