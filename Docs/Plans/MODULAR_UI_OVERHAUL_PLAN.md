# MOD-0 · Modular Dock, Launcher & UI Overhaul

Audit baseline: `main` at `2cb963288210681f5f02f6a4b097ba951f3668db`. After fetching, `origin/main` matched and all local and fetched branch tips were already ancestors of `main`. No rebase was needed. This baseline includes the Translation dock widget, Screenshot OCR Translate handoff, and dock idle-wakeup fix. The attached sketch informed the layout. The written request supplies the utility list and the distinction between the strip and its Control Center entry point.

## Final status · 2026-12-29

### Signed livecheck · 2026-12-29 (`main` `f9e0d404`)

- Signed build: `Scripts/build_and_run.sh run` rebuilt and signed the app; `--check-signing` exits 0.
- Dock order: stored `com.katikati.dock.slotLayout.v1` matches the default preset Weather → Shelf → Apps → Drawer → Live Music → Screenshots, Clipboard, Dictionary, Translate, Terminal, Downloads, Trash (grouped utilities, Translate visible in the dock). Launcher, Background Apps, Clock Calendar and AI Tracking are hidden.
- Control Center: the Dock chip opened the panel on the primary display; the independent Quick Settings grid rendered 18 buttons including Dock Auto-hide, Dark Mode, Keep Awake, Hide Desktop, Hidden Files, Path Bar and Mute Mic; network rates updated live.
- Not completed live because the computer connection dropped during accessibility clicks: Shelf/Drawer drag-and-drop, Settings reorder, left-⌘ double-tap versus fast ⌘C/⌘V, and two-way sync between Settings and the `Dock · …` toggles. Manual follow-up remains.
- Idle CPU: 1.58% average over 10 × 1 s samples after 15 s with audio paused and panels closed.
- Runtime input hygiene: **resolved as a probe artifact, not a KatiKati regression.** The only active `.defaultTap` is the green-button tap for `leftMouseDown/leftMouseUp` on its dedicated thread, enabled, with a bounded AX timeout. `CGGetEventTapList` resets min/max to avg on every call (documented by Apple), and on macOS 27.3.1 native probes showed idle readings in seconds on KatiKati and on Vorssaint/BetterAndBetter taps alike. No Swift change was needed. The corrected live probe prints latency as diagnostics only and keeps the tap-count and window checks; 5 consecutive runs exited 0 with 1 active `.defaultTap`.
- **Verified on the signed build:** default Dock slot order, Translate in the Dock, the independent Quick Settings grid with 18 buttons, live network-rate updates, and 1.58% idle CPU average.
- **Unverified and handed to the user:** Shelf/Drawer drag-and-drop, Settings slot reorder, left-⌘ double-tap versus fast ⌘C/⌘V, and two-way Quick Settings↔Settings sync; the full six-step manual checklist is in [STATUS.md](STATUS.md#manual-livecheck-checklist-user-run-signed-build).

## Consolidated status · 2026-12-28

All five MOD tracks are complete on `main` (the original slice budgets and review boundary are preserved below as history).

- **MOD-1 · Ordered Dock slots / MOD-2 · Shelf and Drawer:** `8ad63a99`, `f9e84372`, `a5965ab7`, `588ef1b5`, `4c442dc6`, `51e0d237`, `aa4a7e73`, `9cbfbf7a`, `5edacb8f`, `96833b6c`, `422020a8`, `3d09286b`, `4256c025`, `02bd6ad0`, `094090c3`, `68adfdc7`, plus 12-locale strings `d2036a73` and review-boundary note `a2ff0e90`.
- **MOD-3 · Launcher modifier shortcuts:** `4463894d` (ordered tap/hold detection, qualified single tap, default left-Command double-tap), localization `7736f2b0`.
- **MOD-4 · Standalone AI Tracking:** `98be87dc` (demand-driven tracking, standalone AI chip, AI removed from the music capsule).
- **MOD-5 · Control Center and customization:** `d4280070`, `eb3d99a4`, `bbcf27af`, `98e56cf3`, localization `b5ec87a9`.
- **Final consolidated `main` verification:** full suite 4,800 tests executed, 2 skipped, 0 failures; settings-search, localization, debug-switch, input-hygiene, idle-wakeup, signing and availability-warnings gates exit 0. Zero changes to the five behavior-frozen files. Manual hardware/live checks (physical fast-input copy/paste under load, hot-plug and idle sampling) were not re-run in this consolidation. See [STATUS.md](STATUS.md) for the overall repository handoff status and remaining backlog.

MOD-1 and MOD-2 were approved on the feature branch with Drawer visible by default; the owner subsequently landed MOD-3 through MOD-5 on `main`. Each slice below was a separate buildable commit on `feat/modular-ui-overhaul`, with a ceiling of 300 total added plus deleted lines, including tests and translations. The budgets are estimates. MOD-0 changes only this plan. Keep these behavior-frozen files untouched throughout: `WindowLiftAvoidanceController.swift`, `AppTracker.swift`, `DragController.swift`, `AccessibilitySource.swift`, and `FullscreenIntentMonitor.swift`.

## MOD-1 · Ordered Dock slots

[BarSection](../../Core/Support/BarSection.swift) already defines the persistent `DockSlotItem`, `DockSlotEntry`, `DockSlotLayout` and repair logic. The missing piece is a render path that honors the stored order. Apps is inserted by affinity, Shelf and Background Apps map to no section, and several utilities collapse to the first `.utilities` section. Dictionary and Terminal currently use separate sections. As a result, a move in [Dock Widgets Settings](../../App/Scenes/SettingsLayoutPane+Widgets.swift) can persist without visibly moving the item across a section boundary.

[DockStripView](../../App/Scenes/DockStripView.swift) draws bottom and rail paths. [Projection](../../App/Scenes/DockStripView+Projection.swift) also filters duplicate Downloads and projects application groups, messaging, live windows and custom folders. [PanelCoordinator layout](../../App/Entry/PanelCoordinator+Layout.swift), [StripPlacement](../../Core/Support/StripPlacement.swift), and [layout pickers](../../App/Scenes/LayoutModePickers.swift) consume the section order or its geometry. [DockWidgetLogicTests](../../Tests/Unit/DockWidgetLogicTests.swift) covers widget visibility, presets and layout behavior. [StripPlacementTests](../../Tests/Unit/StripPlacementTests.swift) pins both rail coordinate transforms, compact tiles, scroll anchoring and trailing capsule clearance.

Extend the existing slot model with one structural Apps entry. Make it movable and required, with no visibility toggle. Keep stable IDs, hidden positions, the existing capsule contract and legacy widget/profile decoding. Produce one ordered render projection for both axes and the sizing preview. Keep `BarSection` for component identity and width defaults where it is still needed. Collapse consecutive utilities into one visual run when grouping is enabled. Keep the sequence intact across separate runs, count widths from the same runs, and assign each visible tile one action, one frame and one owner for app-icon dedupe. Preserve left/right rail behavior, split mode island shapes where the order permits, and preserve the order when Music moves away from Apps. Keep legacy non-slot widgets in their existing relative locations. Keep drag payloads and store ordering scoped to Apps and custom folders.

Fresh install and explicit preset reset use **Weather (optional) → Shelf → Apps → Drawer → Live Music Scroll → Screenshots, Clipboard, Dictionary, Translate, Terminal, Downloads, Trash**. Live Music Scroll uses the existing media browsing and transport surface. MOD-4 will separate its AI presentation. Dictionary and Terminal join the default utility run and stay independently movable and hideable. Keep Control Center in the detached capsule. Keep Launcher, Clock, Background Apps and legacy widgets available through their existing settings, with the extra strip entries outside the fresh preset and existing users' choices preserved. Keep optional Weather dismissible without leaving a gap. Existing saved layouts gain the Apps marker at their previous effective boundary. Apply the new full preset automatically only to fresh installs or an exact, provably untouched shipped preset, following the existing V2 migration precedent. Preserve custom order, visibility, profiles and capsule assignments. Stage the new preset after the Shelf and Drawer hosts are wired.

| Slice | Commit scope and focused check | Budget |
| --- | --- | ---: |
| 1A | Apps entry, validation and legacy/profile migration in `BarSection`, `AppSettingsStore`, and existing layout tests. Exercise one Apps entry, custom order, hidden flags and repeated repair. | 220 |
| 1B | Ordered strip projection and utility run identity. Prove nonadjacent runs stay distinct, groups toggle correctly and split modes preserve order. | 240 |
| 1C | Bottom renderer and utility dispatch. Reuse existing chips and callbacks, preserving app/folder drag ordering, Clipboard and Downloads dedupe. | 280 |
| 1D | Rail renderer and shared geometry for panel sizing and settings previews. Cover top pinning, narrow overflow, side switching and capsule clearance. | 280 |
| 1E | Dock Widgets editor wiring and keyboard reorder controls. Preserve required Apps and scoped utility moves. | 200 |
| 1F | After MOD-2, enable the fresh/reset preset and exact-match upgrade. Assert exact projected sequence and compare old custom fixtures. | 180 |

## MOD-2 · Shelf and Drawer

Shelf is appended to messaging in [Projection](../../App/Scenes/DockStripView+Projection.swift). It reports the `shelf` zone and owns its drop frame and tap route in [DockStripView](../../App/Scenes/DockStripView.swift) and [Actions](../../App/Scenes/DockStripView+Actions.swift). The current Drawer has two effective anchors: `.pop` at the head of the app-tail zone when the utilities section is absent, and the Drawer utility chip when the cluster hosts it. Its model affinity says leading, which disagrees with those host paths. Settings filters Drawer out of the reorder list. `DrawerStore`, the pop grid and the separate window drawer have distinct jobs. This change moves the Dock Drawer pop.

Resolve the swap against the requested preset: Shelf takes the Drawer position immediately before Apps, and Drawer takes Shelf's prior app-adjacent role on the other side of the Apps item, before Music when enabled. Drawer is visible by default. Existing customized layouts retain the visibility the user saved. Keep each slot movable in Settings. Host the existing chips from the projection and carry their frame IDs, popover anchor callbacks and store bindings with them. Retire fallback duplicates only after the new paths handle both drop types. Preserve Shelf stash, clear and undo, Drawer membership and drag conversion, and popup placement on both rails. Clear stale frames and dismiss or re-anchor solely on actual host change. Reuse the existing drag callbacks in views and controllers.

| Slice | Commit scope and focused check | Budget |
| --- | --- | ---: |
| 2A | Independent Shelf host plus frame and drop projection. Exercise enabled, hidden and capsule forms, and Finder drops. | 240 |
| 2B | Independent Drawer host, preserving pop-grid anchor, internal/external drops and app↔Drawer transitions. Remove duplicate Drawer ownership. | 270 |
| 2C | Enable Drawer in the reorder editor. Test swapped positions and customized/hide/show round-trips, including closed popup cleanup. | 150 |

## MOD-3 · Launcher modifier shortcuts

[AppDelegate](../../App/Entry/AppDelegate.swift) routes the Dock launcher, floating orb, pinch, status and shortcut actions to `LauncherPanelController`. The shortcut defaults to Option–Shift–Space. There is already an onboarding option for Command double-tap. Command–Space's command bar is a separate surface. Reuse [Shortcuts](../../Core/Support/Shortcuts.swift), [ShortcutService](../../App/Composition/ShortcutService.swift) and the existing shortcut preferences/recorder path. The current detector completes on release with a 0.30 s hold ceiling and 0.35 s double-tap window. The current monitor pair installs key/pointer cancellation after handling the first flags event, including an asynchronous global handoff. That leaves an ordering gap for rapid shortcuts.

Recommend left Command double-tap on fresh installs with existing bindings retained. Offer right Command as an equivalent choice. Interpret “single-tap + modifier” as one Command press–release with one explicit held qualifier (Option, Control or Shift). Keep an unqualified single Command out of the choices. Fire a single qualified tap when Command releases cleanly with the qualifier still held. Reject overlap with another configured tap/hold binding and retain the existing chord/off modes as permission-independent alternatives where applicable.

Decide from an ordered event stream. While tap/hold bindings are enabled and available, observe flags and key events together from the start, using an ordered local/global monitor route with proven delivery before release. If NSEvent cannot meet that contract under load, use a permission-gated listen-only keyboard tap on a dedicated run loop and pass only the resolved action to the main actor. Never consume events. Reject or cancel a candidate on any ordinary key down, including auto-repeat, and while a non-modifier key is already held. Track releases by physical key, reject mixed Command sides and extra modifiers, and reset on menu tracking, focus/session handoffs that compromise ordering, monitor disablement and configuration changes. Arm pointer cancellation only while a tap/hold is in flight. Handle denied/revoked permission by showing the gesture as unavailable and preserving the other Launcher entry points. Delay rollout until real copy/paste under load passes.

[Input hygiene](../../Scripts/check_input_hygiene.py) prohibits a default event tap on the main run loop, checks for resident heavy global mouse monitors outside its allowlist, and enforces a mouse-events contract on elevated overlays. Use the existing Launcher panel and leave the checker and allowlists as-is. Static checks do not prove event ordering. Use [ShortcutsTests](../../Tests/Unit/ShortcutsTests.swift) and [live input hygiene](../../Scripts/live_check_input_hygiene.py) with real foreground apps. Include Command–C/V once and in rapid succession, tap followed by Command–C/V, held C/V before Command, local/global focus transitions, both sides, modifier changes, repeats, timeout, menus, pointer drags, permission loss and toggling a visible Launcher. Verify copy/paste still reaches its target.

| Slice | Commit scope and focused check | Budget |
| --- | --- | ---: |
| 3A | Harden the existing pure detector and add ordered event sequence tests for chord rejection and modifier overlap. | 230 |
| 3B | Wire the passive keyboard lifecycle, menu handling, permission and transient pointer cancellation. Exercise rapid real shortcuts and disabled monitor teardown. | 280 |
| 3C | Add qualified single tap to encoding, conflict validation and settings/onboarding. Preserve old encodings and bindings, gate fresh default on the live acceptance check. Split UI and localization if needed. | 290 |

## MOD-4 · Standalone AI Tracking

The independent Dock slot already exists. `DockSlotItem.aiTracking` maps to the `AIDockChip` in [DictionaryTerminalDockWidgets](../../App/Scenes/DockWidgets/DictionaryTerminalDockWidgets.swift). `DockAITrackingDefault` already migrates opt-in visibility while preserving explicit choices. The embedded path is `LiveIslandDockCapsule` in [NowPlayingChip](../../App/Scenes/NowPlayingChip.swift). It observes usage, approvals and time travel, can replace the music face with the AI presentation, and starts monitoring on appearance while only releasing its media feed on disappearance.

[AgentUsageService](../../App/Composition/AgentUsageService.swift) scans and refreshes loadout during singleton initialization, has explicit file watchers and coalesced work, and uses a shared Boolean monitoring switch. [IslandLiveBridge](../../App/Composition/IslandLiveBridge.swift), Notch AI/rest surfaces, SideDeck AI, Dock II wings, badges, the menu-bar hub, hook installation and quit policy also reference the service. Audit those consumers as part of the change so removing the Dock subscription cannot stop another opted-in surface or leave an implicit startup scan. Keep explicit refresh/manual actions and existing approvals routing.

Use the existing standalone AI chip and popover, including a rail presentation, and keep it hidden by default. Remove all AI dependencies from the music face. Move initial scanning and watcher setup behind enabled consumer demand, reference-count across displays and enabled AI consumers, and stop watchers and cancel deferred work on final release. Fence in-flight delivery across disable/re-enable. Make snapshot-only observers passive and demand-gate active notch routes or hook watchers through their existing owner. The acceptance definition for **0.0% idle overhead when off** is zero AI tracker scans, watchers, scheduled wakes and AI view subscriptions attributable to the disabled Dock widget. Also verify zero tracker activity app-wide with every AI consumer off. Independently enabled AI features may still use the tracker.

| Slice | Commit scope and focused check | Budget |
| --- | --- | ---: |
| 4A | Demand-gate service work with existing owners, final-release cleanup and stale completion guard. Test multi-owner transitions and zero-demand startup. | 270 |
| 4B | Wire Notch/SideDeck and remaining active consumers to demand. Check closing one consumer leaves the other working and disabling all cancels work. | 270 |
| 4C | Make music independent, wire the standalone primary strip/rail chip to demand, and retain explicit AI opts. Check music with AI off and AI with music off. | 240 |

## MOD-5 · Control Center and customization

[ControlCenterLayout](../../Core/Support/ControlCenterLayout.swift) already defines preset/custom tile specifications, durable tile IDs, packing and reorder operations. [StatusTrioView](../../App/Scenes/Edge/StatusTrioView.swift) hosts `ControlCenterView`, with a responsive 4/5-column switch grid embedded in the Now Playing section. Individual toggle IDs exist in the model but the section renderer's toggle branch is empty. [Control Center Settings](../../App/Scenes/SettingsLayoutPane+ControlCenter.swift) already owns presets, style, home, widget visibility and Quick Settings inclusion. [EdgeFlyoutController](../../App/Entry/EdgeFlyoutController.swift), status item and menu-bar hub routes own hosting and dismissal, with the edge switching roles when Home is Menu Bar. Preserve the existing music/battery dedupe and menu bar/edge ownership.

Make the switch grid independently placeable in the existing tile spec and render toggle tiles using the same action/state as the existing grid. Migrate old custom layouts by inserting the grid next to its former Music section and retain their layout, visibility and chosen Home. Preserve responsive packing and scrolling on short displays. Put persistent reorder/inclusion controls in Control Center Settings → Widgets. Keep Dock Background Apps, Drawer and utility visibility authoritative in `AppSettingsStore.dockSlotLayout`. If exposing their Quick Settings controls, bind them to those same setters, with explicit Dock labels so hiding the Dock Background Apps tile does not silently change the edge panel's role. Keep Dock background appearance controls in Dock Layout and the Control Center finish in its existing appearance block. Existing profile and widget toggles must reflect a single stored choice.

| Slice | Commit scope and focused check | Budget |
| --- | --- | ---: |
| 5A | Independent Quick Settings grid in tile spec and custom-layout migration. Test decode, order, duplicate repair and packing. | 220 |
| 5B | Shared tile rendering/dispatch in both hosts. Check grid without Music, small-screen scroll, dedupe and switching Home. | 280 |
| 5C | Existing Settings editor and Dock visibility controls. Verify bidirectional state, keyboard reorder, VoiceOver labels and retained custom choices. | 270 |

## Commit gates and audit status

- Include all introduced strings, tooltips, accessibility names and permission feedback in all 12 UI locales: en, de, es, es-419, fr, it, ja, ko, pt-BR, pt-PT, zh-Hans, zh-Hant. Reuse existing catalog keys first. Add tightly scoped localization commits before UI exposure if catalog changes exceed a slice's budget. Run `Scripts/check_localization.py` and check new long labels in German and both Traditional/Simplified Chinese layouts.
- Keep zero idle polling. Preserve existing demand-driven media and weather behavior, measure no polling introduced by layout or customization, and check watcher/monitor counts when features turn off. Use `Scripts/check_idle_wakeups.py` plus a representative release-build idle sample with every AI consumer off, and again with only an independent AI surface on. Record scan, watcher and scheduled-work counts alongside CPU. Check opening panels and switching displays release demand correctly.
- Build the changed targets per implementation slice and run focused unit cases. Use physical-device checks for fast input, app copy/paste, Dock pointer/drag interactions, rails on multiple displays, and Control Center height/scrolling. Keep the protected files out of every diff. Check cumulative changes and each commit's line count before landing.
- MOD-0 ran the static input-hygiene checker successfully and inspected the 12 locale IDs. No build, unit tests, live input checks, UI validation or performance measurement were run for this documentation-only audit. The event-delivery guarantee and the idle budget remain implementation acceptance gates.
