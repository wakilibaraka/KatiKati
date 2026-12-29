# Hybrid Remediation and Wishlist Plan

**Purpose:** A code-verified implementation plan that joins the product wishlist with the repository quality audit. Existing shipped work stays the foundation; verified data-loss, execution, and reliability defects take precedence over additional surface area.

**Status:** Active; Phases 0–4 remediation and consolidated wishlist slices (Slices A–H: `bdc67c76`–`14509653`) are landed and tested on `main`, and documentation/README reconciliation is current. The follow-up remediation and Google platform discovery are recorded below. Signed-build README screenshots and device validation remain open. Repository consolidation status and the current backlog are recorded in [STATUS.md](STATUS.md). Preserve dated release notes and historical plan snapshots; update only current status claims when source code proves them stale.

## Operating rules

- Confirm each claim in source and trace callers before changing behavior. A status in an old plan, report, or screenshot is evidence to check, not current truth.
- Fix the shared decision/service once, cover the dangerous edge with a focused regression test, then update this checklist in the same slice.
- Keep destructive actions review-first and recoverable; retain existing files if a replacement fails.
- For interface work, build on the existing AppKit/SwiftUI panel and settings patterns. Keep accessibility and localization in scope.
- A slice is complete when its code, callers, project registration, tests, and factual documentation agree.

## Priority order

| Phase | Focus | Exit condition |
|---|---|---|
| 0 | Evidence reconciliation | Verified current-state matrix and false claims corrected |
| 1 | P0 data safety and execution boundaries | Dangerous inputs fail closed; downloaded/restored data is preserved; tests cover seams |
| 2 | P1 runtime and interaction reliability | Socket, clipboard, Finder, shortcut, and monitor paths behave on failure and privacy boundaries |
| 3 | Shipped-feature completion and polish | Existing exposed controls work, accessibility/localization match behavior, README describes shipped product |
| 4 | New wishlist features | Only genuinely unbuilt features are scoped and delivered on existing foundations |
| 5 | Cleanup and release readiness | Dead code/duplicate work is proven before removal; release docs and project gates align |

## Phase 0 — Evidence reconciliation

- [x] Re-check the hydration claim: `HydrationController.startTimer()` previously stopped any running timer before restarting; updated to `guard timer == nil else { return }` with regression coverage in `Tests/Unit/SydedockControllersTests.swift`.
- [x] Correct the green-button claim: Option-click is passed through to native macOS Zoom. The stale Settings description needs correction, not a new interception behavior.
- [x] Keep encrypted notes' same-Mac WebDAV limitation as intentional: the encryption key is local and is not uploaded.
- [x] Trace backup scheduling: the concrete concern is restored scheduled evolutions/tool paths running scripts or commands later; there is no automatic `statusScript` probe on Hub open.
- [x] Audit and finish the SnApp/window inspector/display-mode (`SN-1`–`SN-6`) work on `main`: fixed multi-zone picker, AX/CPU inspection math, display revert safety, Xbox/MenuBar Hub submenus, Counter VoiceOver labels, and `NowPlayingServiceTests` target registration.
- [x] Reconcile stale wishlist/gap, Icon Studio, Music/Wallpaper, and Side Deck plan status against current source; retain their detailed historical content and leave dated release notes intact.

## Phase 1 — P0 data safety and execution boundaries

### Uninstaller candidate safety

- [x] Reject empty, malformed, system/self, slash-containing, and traversal-like app identities before standard candidate construction.
- [x] Constrain returned standard candidates to the user's `Library` subtree.
- [x] Add a regression test for empty and traversal identities.
- [x] Verify the Trash boundary. The Hub reviews the bundle and its data together and executes their plans separately. Data candidates are checked again before Trash, including symlinked Library roots and parent directories.

### Download completion and resume

- [x] Harden `DownloadManagerService` and `DownloadEnginePolicy`: move URLSession's temporary download file into a durable staged file, clean `.pending` artifacts via `defer`, sanitize filenames, guard task context access, fix relative segment resume offsets, cancel per-download non-206 responses, handle `didCompleteWithError`, and keep existing destinations until replacement succeeds.
- [x] Replace integer-truncated segment speed division with floating-point elapsed-time math and add regression coverage for policy/math, staging/resume offsets, and error paths in `Tests/Unit/DownloadManagerTests.swift`.
- [x] Exercise real `URLSession` delegate callbacks over loopback HTTP for a successful replacement, an HTTP error, and a truncated body. Install completed files with a same-volume atomic rename.

### Agent approval and restored automation

- [x] Replace Bash prefix-based auto-approval with a command/subcommand allowlist and reject shell metacharacters, newlines, and ambiguous prefixes.
- [x] Add bypass regression cases.
- [x] Exclude executable Menu Bar evolutions/schedules and command/tool/script paths (`com.katikati.menuBarHub.evolutions.v1`, `com.katikati.menuBarHub.schedules.v1`, `com.katikati.mediaResolver.tool`, `com.katikati.torrent.enginePath`, `com.katikati.commandbar.custom`, `com.katikati.launcher.scripts.enabled`) from `SettingsBackup` capture/restore so a restored snapshot cannot auto-run scripts or arbitrary binaries; handle duplicate safety backup filenames safely with `(n)` suffixes in `SettingsBackupService`.
- [x] Audit WebDAV settings restoration and schedule/evolution execution. Restore excludes executable preferences in both merge and snapshot modes, including the live unversioned keys and legacy versioned keys. Creating or running an evolution remains an explicit local action.

### WebDAV merge and note-key preservation

- [x] Merge object-contained `items` and `entries` arrays by stable `id`, retaining local-only rows and merging remote-only rows.
- [x] Preserve local-only object fields while applying remote field updates.
- [x] Add a task-shaped nested merge regression test.
- [x] Cover capture-log merges (local rows win on duplicate IDs), invalid note destinations, and restore rollback through the WebDAV service. Restore prepares payloads before writing, rolls back completed file writes in reverse order on failure, and applies defaults after file writes.
- [x] Change file-key loading so read failures propagate; create with exclusive file creation and reread a concurrently-created key instead of overwriting it.

## Phase 2 — P1 runtime and interaction reliability

- [x] `control.sock`: bound client reads, handle short reads/writes and disconnects, move blocking `send()`/`close(client)` off `@MainActor`, set `SO_NOSIGPIPE` on the listening socket before `bind`/`listen` (closing clients if `setsockopt` fails), release lock files on startup failures, and serialize stop with queued accepts.
- [x] Add socket disconnect and split-write coverage (`testEarlyDisconnectDoesNotCrashAndSplitWriteSucceeds` in `Tests/Unit/WorkspaceControlServerTests.swift`).
- [x] Keep the two-second idle timeout on socket I/O. Target actions run after the read and before the timed send. Test that a stalled client closes without executing its partial command and the next client succeeds.
- [x] Clipboard: gate concealed/ignored types, `IsSecureEventInputEnabled()`, `skipNextCopy` before `ClipboardPasteboardProcessor`, and text patterns before callbacks or link rewriting; track `lastCopiedOriginBundleID` and `lastCopyWasBlocked`.
- [x] Add monitor-level clipboard privacy tests (`ClipboardMonitorPrivacyTests` in `Tests/Unit/ClipboardHistoryTests.swift`) and register `ClipboardMonitor.swift` in `KatiKatiTests`.
- [x] Finder cut/copy: exact Command chord; Command-C cancels pending cut; modified paste passes through. Add regression coverage.
- [x] Verify the existing Finder F2 mapping and Accessibility text-field focus guard. `FinderKeyMapTests` covers focused text input and modifier pass-through.
- [x] Fix Dock window AppleScript targeting to use the numeric process ID instead of interpolated localized app names.
- [x] Correct the Settings Option-click explanation to state native Zoom behavior, with all 12 catalog translations updated.
- [x] Trace Hub script execution. The Run button executes the saved run script and the scheduler dispatches locally configured targets. The Hub has no status-script execution caller. Both executable preference families are excluded at restore.

## Phase 3 — Complete and polish shipped features

- [x] Wire the Side Deck weather-handle preference into the rendered handle, or remove/migrate the preference if a weather-aware visual is no longer a product decision (`f86277b7`).
- [x] Wire live Dock density into widgets that currently use hardcoded heights; confirm `.active` Icon Studio trigger reaches Dock/Launcher render paths (`f86277b7`).
- [x] Make the README match current shipped Side Deck/EasyDict/Workspaces/Menu Bar surfaces and remove the retired Notch Downloads/Storage pages from its description.
- [ ] Refresh README screenshots from a current signed build in a clean desktop session. Running the same app bundle identifier takes over the current instance.
- [x] Consolidate experimental/private API settings and terminology after checking the current Settings IA; retain the native Option-click behavior above (`9c7949fc`).
- [x] Add the missing keyboard/accessibility states on shipped Side Deck pages; ensure labels describe the action (including “Open Side Deck”) (`558c352f`, `9c7949fc`).
- [x] Verify groups and profile controls in current UI before adding editors or onboarding defaults (`558c352f`).

## Phase 4 — Genuine wishlist gaps

Deliver independently, with existing APIs and narrow acceptance criteria:

1. **Window management:** compact snap-zone picker (`SnapPickerController`, 12 zones with distinct accessible buttons), left/right tiling priority, shake-to-open picker guarded against file-drag pasteboard changes (`WindowSnapService`), per-display mode revert confirmation (`.forSession` provisional apply -> Keep to `.permanently`), and Menu Bar Hub display/arrangement submenus (`SN-1`–`SN-6`) are shipped and tested on `main` (`SnapPickerModelTests`, `WindowSnapTests`, `DisplayModeCatalogTests`). The Loop-parity extension adds five vertical zones, 20-point resize/move steps, bounded per-window undo, optional screen-edge stash/reveal, and `katikati://`, control-socket, and CLI automation through the shared shortcut dispatcher; focused coverage lives in `WindowGeometryIncrementTests`, `WindowFrameHistoryTests`, `WindowStashPlanTests`, `WindowStashServiceTests`, and `AutomationCommandTests`.
2. **Side Deck:** inline full-height Command Bar & Launcher embedded cleanly inside `SideDeckQuickAccessView` using shared `CommandBarPanelController`/`LauncherPanelController` engines (`341cf7ef`).
3. **Window inspector (`winfo`):** shipped with off-main-thread AX + single `proc_pid_rusage` sampling (`WindowInspectorMath.cpuPercent` with `mach_timebase_info` + PID tracking), `NSScreen` Y-flip matching, cached screen metadata, Accessibility disclosure (`needsAccessibility`), and tests in `WindowInspectorMathTests`.
4. **Weather/date tools:** pure `DateCalculator` + `DateCalculatorView` wired into Calendar tiles/popovers (`DateCalculatorTests`) plus `.samsung`, `.orion`, and `.notBoring` weather skins in `WeatherChipPreset` / `WeatherChip` (`341cf7ef`).
5. **Terminal:** persistent drag-resize (`TerminalPanelSizeBounds`), Finder CWD sync, snippets menu, `TerminalThemePreset` palettes, and `TerminalBufferSearch` find bar shipped with `TerminalSupportTests` (`341cf7ef`).
6. **DMG installer artwork:** Finder-styled DMG layout with generated dark slate backdrop, CI/headless fallback (`KATIKATI_PLAIN_DMG=1`), and detach cleanup added to `Scripts/package_release.sh` (`14509653`).
7. **Google Home/Cast/Android:** platform discovery complete. Google documents a Cast Web Sender in supported macOS browsers over HTTPS. Native Sender SDKs target Android and iOS. Start device validation with a user-initiated Cast session in a supported browser, one Cast receiver, and media the receiver can reach. Google Home device control and Matter commissioning are separate mobile SDK work. Their discovery and authorization flow requires user-granted home/device access, and iOS commissioning requires the local network usage description. Receiver hardware, Android companion scope, and release integration remain open. [Cast platforms](https://developers.google.com/cast/docs/overview) [Web Sender setup](https://developers.google.com/cast/docs/web_sender) [Home access permissions](https://developers.home.google.com/apis/android/permissions) [iOS Matter commissioning](https://developers.home.google.com/apis/ios/commissioning)
8. **Menu Bar illustration work:** multi-layer SF-Symbol badge illustrations and per-slot accents added to `MenuBarCreativeHubView` 2×2 action tiles while keeping dynamic text contrast and localization intact (`14509653`).

### Loop-parity live evidence (2026-11-30)

Window Stash was exercised against two disposable TextEdit windows, not the user's documents. Both were stashed on the same left edge so their reveal strips overlapped: A sat at `-584,180,600,600` and B at `-504,180,520,600`; placing the pointer in the shared 16 pt strip revealed both at `0,180`, and moving it away restashed both to `-584` and `-504`. A separate right-edge pass showed B stashing `1180 → 1694`, revealing at `1190`, and restashing at `1694`. The documents were then closed without saving and the opt-in stash defaults were removed.

The 10-card snApp picker was captured in both placements. The follow-pointer plate is 454×286 pt with 4 + 4 + 2 cards; the full-screen plate centres the same natural-width grid as one group. Both show all ten labels without clipping:

The project declares 12 supported locales in `knownRegions`, `AppLanguageOption` and `Resources/InfoPlist.xcstrings`. The December follow-up removed incomplete Arabic, Russian and Dutch entries from `Resources/Localizable.xcstrings` after Foundation selected those fragmentary localizations in the installed bundle when they were preferred. The localization checker continues to enforce all 12 supported locales.

![Follow-pointer 10-card snApp picker](../screenshots/loop-parity/snap-picker-follow-pointer.png)

![Full-screen 10-card snApp picker grid](../screenshots/loop-parity/snap-picker-full-screen-cards.png)

![Full-screen snApp overlay](../screenshots/loop-parity/snap-picker-full-screen-overlay.png)

## Phase 5 — Cleanup and release readiness

- [x] Prove every claimed dead symbol has zero production and test references; move or remove code in small slices (`28f8cc35`).
- [x] Measure working-tree archive storage. `Docs/Archive` contains 384 tracked files totaling 485,362,135 bytes (463 MiB). Archive deletion and Git history cleanup require an explicit retention decision.
- [x] Deduplicate battery, clipboard, and process readers only after confirming ownership and poll lifetimes (`e79697f9`).
- [x] Audit main-thread DDC/HID/process calls with call-site/isolation evidence; move blocking work off the UI actor without changing hardware calibration (`e79697f9`).
- [x] Check translation key parity for any changed UI copy and register all added tests/sources in the manually maintained Xcode project.
- [x] Run focused regression suites for the completed slices and the repository's localization/debug-switch/input-hygiene gates.
- [x] Run `graphify update .` after source changes and reconcile generated graph status without discarding pre-existing worktree changes.

## Decisions and known limits

- Uninstaller continues to use Trash and a review sheet; it must not hard-delete.
- WebDAV-encrypted note payloads remain local-key encrypted and are not readable on another Mac unless the owner deliberately changes the key-sharing model.
- Menu Bar Hub evolutions/schedules (`com.katikati.menuBarHub.evolutions`, `com.katikati.menuBarHub.schedules`, and their versioned variants) and command/script/tool paths (`com.katikati.mediaResolver.tool`, `com.katikati.torrent.enginePath`, `com.katikati.commandbar.custom`, `com.katikati.launcher.scripts.enabled`) are intentionally omitted from `SettingsBackup` capture/restore until imported commands/scripts have a safe, explicit review and opt-in flow; those user settings currently require separate recreation after restore.
- Window-stash recovery records (`com.katikati.windowStash.entries`) are also excluded from backup/restore because their process/window IDs and frames are local runtime state; restoring them on another Mac could move unrelated windows.
- `HydrationController.startTimer()` now guards `timer == nil` instead of invalidating an active timer before restarting (covered by `SydedockControllersTests`).
- Option-click on the green button remains native macOS Zoom when KatiKati's maximize interception is enabled; Settings copy was updated instead of inventing a new gesture.
- The scheduler can dispatch local evolutions. Restore excludes the schedule records and the evolution definitions, and opening the Hub does not invoke `statusScript`.
- Preserve existing graph outputs and clean working-tree state (`default.profraw` / `replica/` / `screenshots/` remain untracked local artifacts).
- WebDAV file rollback covers errors reported during restore. An interrupted app process can leave a partially applied restore. The Settings backup stays available for file categories it includes.

## Progress log

- 2026-11-27 (prior commit baseline `6b53ac2a` / `86701679`): Added initial SnApp picker, window inspector, display modes/arrangements, `AppRemovalPlanner`, `AgentApproval`, `WebDAVSyncPlan`, `KeyGuard`, and initial test registration.
- 2026-11-27 (Slice 1, `b2d5ae29`): Landed P0/P1 reliability & security hardening across `DownloadManagerService`/`DownloadEnginePolicy` (temp staging, `.pending` `defer` cleanup, filename sanitization, relative resume offsets, non-206 cancellation, `didCompleteWithError`), `SettingsBackup`/`SettingsBackupService` (6 excluded keys + `(n)` backup suffixes), `HydrationController` timer guard, `WorkspaceControlServer` off-`@MainActor` writes and early `SO_NOSIGPIPE`, `ClipboardMonitor` secure-input/privacy gating, and `FileNoteKeyProvider` exclusive file creation via `Darwin.link`. Verified 124 executed / 2 skipped (pre-existing) / 0 failures across 12 suites + all localization/debug/hygiene gates.
- 2026-11-27 (Slice 2): Fixed `SN-1`–`SN-6` across `SnapPickerController` (12 zones, individual accessible buttons, vertical anchor fix), `WindowSnapService` (file-drag guard), `WindowInspectorController` / `WindowInspectorMath` (off-main-thread AX + single `proc_pid_rusage` CPU math, Cocoa Y-flip, cached screens, `needsAccessibility`), `DisplayModeService` (`.forSession` + Revert confirmation, `option.id` refresh check, `CGCancelDisplayConfiguration`), `StatusTrioView` (per-display submenus, disabled incomplete arrangements), `EdgeExtraCards`/`Localizable.xcstrings` (`Decrease`/`Increase` labels), and Xcode `PBXGroup` + `NowPlayingService` registration in `KatiKatiTests`.
- 2026-11-27 (Slice 3): Reconciled stale claims across `HYBRID_PLAN.md`, `Docs/Plans/*`, `LANES.md`, `CHANGELOG.md`, `README.md`, and `README.zh-CN.md`.
- 2026-11-27 (Slices A–C, `bdc67c76` / `e79697f9` / `28f8cc35`): Hardened torrent/media/WebDAV/Spotify/symlink execution boundaries, eliminated main-thread DDC/HID/process stalls and duplicate pollers/idle timers, extracted Hub & Tendedero views, and pruned verified dead Swift symbols and unused target links.
- 2026-11-27 (Slices D–F, `f86277b7` / `9c7949fc` / `558c352f`): Wired SideDeck Weather Handle, `.active` Icon Studio badges, live `WidgetDensityPolicy`, and Finder F2 text-field focus guard; reorganized Settings (Widget Wings moved to Dock Layout, Experimental tab, unified Side Deck naming, fuzzy `SettingsSearchIndex`); added universal `followDockTheme`, SideDeck/EdgeBar keyboard navigation, App Groups onboarding & Settings editor, `captureWindow` shortcut, RAM squircle ring, and removed Pick Color.
- 2026-11-27 (Slices G–H, `341cf7ef` / `14509653`): Embedded `CommandBarView` & `LauncherView` in `SideDeckQuickAccessView`, added `.samsung`/`.orion`/`.notBoring` weather skins, pure `DateCalculator` & Calendar `DateCalculatorView`, resizable/themed/searchable Terminal with snippets & Finder CWD sync, illustrated Menu Bar Hub action tiles, and Finder-styled DMG installer packaging.
- 2026-11-30: Added Loop-parity window management actions, reversible frame history, opt-in edge stashing with persisted recovery, and a shared URL/socket/CLI automation parser and dispatcher. The new window actions are also exposed as Command Bar macros. Stash recovery records are excluded from settings backup. Loop attribution is in every adapted file and the CHANGELOG. The full Xcode suite passed 4,366 tests with 2 pre-existing skips and 0 failures (exit 0); the localization gate passed 2,888 keys across 12 locales after adding the two interpolated Antigravity quota keys and removing 32 stale catalog entries. The 10-card picker and live stash captures are linked above, and the `git diff --check` whitespace gate passed. README screenshot refresh remains deferred because this bundle is already running in the desktop session; Google device validation still needs a Cast receiver/Home device.
- 2026-12-28 (Repository consolidation): Final consolidated `main` is green: 4,800 tests executed, 2 skipped, 0 failures; `generate_settings_search.py --check`, `check_localization.py`, `check_debug_switches.py`, `check_input_hygiene.py`, `check_idle_wakeups.py`, `build_and_run.sh --check-signing` and `check_availability_warnings.py /tmp/katikati-test.log` all exit 0. Completed tracks recorded in [STATUS.md](STATUS.md): NR-1–NR-5, NP-P1–NP-P4, TR-1–TR-3, MOD-1–MOD-5; TR-4 Screenshot OCR Translate landed on 2026-12-22 but has no live acceptance receipt. Remaining backlog: TR-4 acceptance if required, AUD-3, SH-6, and the `graphify-out/graph.json` size/tracking note. No changes to the five behavior-frozen files.
- 2026-12-28 (Loop-parity follow-ups): Package `LICENSE` and `NOTICE` in the app resources with Loop attribution and verify both in `Scripts/package_release.sh`; removed abandoned `ar`/`nl`/`ru` catalog blocks so the 12 supported locales stay complete; recover stashed windows into the current work area after display changes and test stash-store reload; cover picker-to-Command-Bar-to-automation undo in `WindowSnapTests`; label picker cards and shapes for VoiceOver with caption-fit checks; and embed the tracked 10-card picker captures in `README.md` and `README.zh-CN.md`. The broader signed-build README screenshot refresh stays open because the bundle is already running in the desktop session.
- 2026-12-28 (Loop-parity port verification): Checked all four phases against source and tests on consolidated `main`. Confirmed the five vertical `SnapPosition` zones and `SnapZonePlanner.verticalThirds`, the `verticalThirds`/`verticalTwoThirds` catalog cards, the 14 resize/move increments through `WindowGeometryIncrement` and `WindowSnapService.apply(_:)`, bounded `WindowFrameHistory` with undo/restore-initial and prune support, and `WindowStashPlan`/`WindowStashService`. Added focused tests for vertical zone geometry, both vertical catalog cards, and the new shortcut mappings/defaults. Final gate run: 4,803 tests executed, 2 skipped, 0 failures; all eight gates exit 0.
- 2026-12-29 (Consolidation pass, code `95f382e8`): Fixed the `DownloadManagerTests` serial flake (`704450ce`) by isolating every test from the user's real `~/Downloads` folder and shared defaults domains and by keeping a locally paused torrent paused when a stale poll lands; focused run 27 tests, 2 skipped, 0 failures, plus 3 consecutive isolated runs. Added AUD-3: pure `AudioMixerPresentation` model and 6 tests (`5234bdb4`), source pill and secondary audio strip wired into `NotchMusicPanel` with coordinator pin support (`c2344fb3`), and 12-locale strings (`95f382e8`). Reconciled the MODULAR_NOTCH_PRESETS 17 open checkboxes (1.3 and 7.2 verified landed; the rest stay open) and the CONSOLIDATION_WISHLIST T1.3/T1.4 items. Full gate run on `95f382e8`: 4,850 tests, 2 skipped, 0 failures; all static gates, signing, availability and store checks exit 0; `SH-6`, `TR-4` live acceptance and Tier 3–4 wishlist slices remain owner-gated. Livecheck receipts are in [STATUS.md](STATUS.md).
