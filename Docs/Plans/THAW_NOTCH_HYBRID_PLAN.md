# Thaw × KatiKati: hybrid menu bar + notch plan

TH-1 result. Read-only audit, written 2026-12-10 on `codex/modular-notch`. **No Swift changed in this
slice.** Reference clone: `/tmp/Thaw-ref` (`thaw-app/Thaw`, `--depth 1`, outside the repo, never
committed).

Scope: bring Thaw's menu bar customisations (`Visible` / `Hidden` / `Always Hidden`, groups, profiles,
reveal triggers, Zen mode, bar styling, `thaw://` actions) together with a **notch exclusion zone** so
status items never sit under the hardware cutout or under KatiKati's Live Island, behind one
`Menu Bar & Thaw` Settings page.

---

## 1. Thaw audit (`/tmp/Thaw-ref`)

### 1.1 License and attribution

| Fact | Value |
| --- | --- |
| License file | `LICENSE` = GNU GPL **version 3**, 29 June 2007 (not "or later") |
| Copyright lines in `LICENSE` | `Copyright (C) 2024 Jordan Baird (Ice)` and `Copyright (C) 2026 Toni Förster (Thaw)` |
| Upstream | maintained fork of `jordanbaird/Ice` (`docs/ARCHITECTURE.md` §1) |
| Per-file header | `Copyright (Thaw) © 2026 Toni Förster` / `Licensed under the GNU GPLv3` |
| Extra file | `LICENSE-EXCEPTION` — a GPLv3 §7 additional permission, but **only** "linking or combining it with **PlatformRuntimeKit**" |

Two consequences for us:

1. **Compatible.** KatiKati's `LICENSE` is GPLv3 and `NOTICE` says `GPL-3.0-or-later`, so combining
   GPL-3.0 Thaw code is allowed; KatiKati's own `LICENSE` already carries the whole-work obligation.
2. **The `LICENSE-EXCEPTION` does not transfer.** It grants nothing unless we link PlatformRuntimeKit,
   which KatiKati does not use. If any Thaw source is ported, the file keeps Thaw's header, gets a
   "modified for KatiKati, 2026-12-…" line (GPLv3 §5a), and `NOTICE` gets a Thaw entry with both
   copyright lines and the Ice-fork note.

### 1.2 Shape of the codebase

Swift / AppKit / SwiftUI. Deployment target macOS 26, macOS 27 supported (`Thaw 3`); `Thaw 2` covers
macOS 26 and 15; `Thaw 1` macOS 14.

- `Thaw/MenuBar/` — sections, capacity math, rehide, reveal attribution, application-menu cover,
  appearance: `MenuBarManager.swift`, `MenuBarSection.swift`, `MenuBarSectionLayout+Overflow.swift`,
  `MenuBarCapacitySnapshot.swift`, `RehideController.swift`, `AutomaticZenRequests.swift`,
  `ApplicationMenuHider.swift`, `NativeOverflowPresence.swift`, plus `Appearance/` and `Backends/`.
- `Thaw/Items/` — item model and lifecycle: `Model/MenuBarItem.swift`, `Manager/`, `Layout/`,
  `Capture/`, `Spacing/`, `Persistence/` (`PositionStoreHygiene.swift`, `MenuBarItemFailureLedger.swift`),
  `MenuBarItemGroupManager.swift` (groups).
- `Thaw/Panels/` — `ThawBar/` (the bar drawn below the menu bar), `Appearance/MenuBarOverlayPanel.swift`
  and `MenuBarOverlayShapePaths.swift` (tint, gradient, border, shadow, shape, notch inset),
  `LayoutBar/`.
- `Thaw/Settings/SettingsPanes/` — `Visibility/`, `Layout/`, `Profiles/`, `Displays/`, `Privacy/`,
  `Advanced/`, `Tools/`, with `Settings/Search/` for find.
- Two XPC helpers: `MenuBarItemService` (source PIDs; protocol `start` / `configureLogging` /
  `sourcePIDs`) and `MenuBarCaptureService` (offscreen SkyLight capture, `captureBatch` / `recycle`,
  recycled after a capture budget because `SLWindowListCreateImageFromArray` leaks a dictionary per
  call). `ThawCtl` is a CLI; `ThawTests` is Swift Testing; `Fuzzing/` covers the URI parser.
- SwiftPM packages under `packages/` (e.g. `ThawBar`), shared code in `Shared/`.

### 1.3 How item hiding actually works (the important part)

- Items are found and moved through **Accessibility** (`AXUIElement`), one app at a time, with a short
  answer budget per app (`docs/APP_DEVELOPERS.md`). Accessibility is mandatory; without it nothing hides.
- **macOS 26 and earlier:** each status item has its own window, so Thaw moves windows.
- **macOS 27:** the menu bar is one window. Order lives in **one protected file** the user picks
  ("Menu Bar Layout Access", bookmark key `MenuBarLayoutTableBookmark`), with Full Disk Access only as a
  fallback. Thaw also has a **Native** hiding method (`MenuBarManager+NativeHiding.swift`) that edits
  Control Center's app allow-list, and it asks apps to relaunch to change
  `NSStatusItemSpacing` / `NSStatusItemSelectionPadding` (current-host defaults).
- Item identity = sender bundle ID + item name from `autosaveName` / accessibility title, identifier,
  description, value. Renaming items lose their section (hence the app-developer guide).
- Optional Screen Recording: live previews, wallpaper tint, capture of Hidden items
  (`MenuBarCaptureService`). Hiding and revealing work without it.

### 1.4 Notch handling today — the prior art for TH-2

Thaw already models the notch. This is the part worth copying, not the item-moving engine:

- `Thaw/Utilities/NSScreen+MenuBar.swift:85` `hasNotch` = `auxiliaryTopLeftArea != nil`;
  `:93` `frameOfNotch` = `CGRect(x: left.maxX, y: frame.maxY - safeAreaInsets.top,
  width: right.minX - left.maxX, height: safeAreaInsets.top)`.
- `Thaw/MenuBar/MenuBarCapacitySnapshot.swift:21` `static let notchGap: CGFloat = 24` — "the clearance
  macOS keeps on each horizontal side of a notch".
- Same file, `availableWidth(applicationMenus:)`: with a notch, the usable lane starts at
  `max(notchFrame.maxX + notchGap, menuBoundary)` and ends at `trailingBoundary` (Control Center's
  `minX`, else `displayBounds.maxX`); occupied intervals are merged and subtracted
  (`reservedWidth`). **Widths only — Y is deliberately ignored** because AppKit, AX and Core Graphics
  agree on global X.
- `applicationMenuWrapsPastNotch`: `applicationMenuFrame.maxX > notchFrame.maxX` — when the front
  app's menu titles run under the notch, the status lane collapses and evicted items keep stale AX
  frames.
- `MenuBarSection.presentationMode(...)`: `.inline` → `.inlineHidingApplicationMenus` → `.thawBar`,
  chosen by whether the items fit. `forcesThawBarForNotchOverflow(overflowEnabled:useThawBarOnOverflow:hasEjectedItems:)`
  in `MenuBarSectionLayout+Overflow.swift` pins the rule as a pure function.
- The **Thaw Bar** is drawn *below* the menu bar (`Panels/ThawBar/`), per display, gated by
  `useIceBarOnlyOnNotchedDisplay`.

So Thaw's answer to the notch is "eject overflow to a bar underneath". It does **not** reserve the
notch as a no-go zone for the system's own strip, which is exactly KatiKati's opening.

### 1.5 Other behaviour to mirror

- **Zen mode** — manual toggle, plus automatic `AutomaticZenRequests` with reasons `.screenSharing`
  (`PresentationMonitor`) and `.recording` (`RecordingWatchManager`); automatic engagement withdraws
  itself, manual engagement outlives both, and a manual toggle declines the asking sources until they
  clear. Pure struct, no timers of its own.
- **Rehide** — `RehideController` with strategies `smart` / `timed` / `focusedApp` and an interval.
- **Profiles** — one JSON file per profile plus `profiles.json` in
  `~/Library/Application Support/Thaw/Profiles/`, binds to a display, a Space, or a Focus; import/export;
  imported profiles start with their scripts off.
- **`thaw://`** — actions `toggle-hidden`, `toggle-always-hidden`, `search`, `toggle-thawbar`,
  `toggle-application-menus`, `open-settings`, `authorize`, plus `set` / `toggle` / `get` behind an
  opt-in Settings-URI switch, an app allow-list and a **sender signature check**, failing closed.
  `get` answers through a callback URL (full data) or a distributed notification (ack only).

### 1.6 What this means for KatiKati

KatiKati has **no** status-item engine today: nothing in the tree enumerates or moves another app's
menu bar item (`App/Composition/MenuBarSystemItem.swift` only owns KatiKati's own `NSStatusItem`).
Porting the engine means AX moving, the macOS 27 layout file, two XPC helpers and the capture leak
workaround. That is the whole of Thaw, and it is why **TH-3c stays unscheduled** below.

---

## 2. KatiKati seams

| Seam | Anchor | Role in this plan |
| --- | --- | --- |
| Notch geometry | `Core/Support/NotchGeometry.swift` (`NotchMetrics`, `panelFrame`, `stageSize`, `stageFrame`) | Input to the exclusion zone; already pure and unit-tested |
| Notch spec | `Core/Support/NotchDesignSpec.swift` `resolve(...)`: `closedWidth = screenWidth - l - r + 4`, `cameraKeepoutWidth 160 × 32` | The cutout numbers KatiKati already trusts |
| Island bounds | `NotchGeometry.openSize(for:)`, `stageSize(for:isExpanded:…)`, `Core/Support/Island/IslandDisplayTopology.swift` | The expanded overlay whose bounds form the no-go zone |
| Notch host | `App/Entry/NotchPanelController.swift` (1276 lines, one per display, `screensChanged()`) | Only place that knows the live panel frame; TH-2 exposes, does not move, items |
| Menu bar | `App/Composition/MenuBarSystemItem.swift` (`MenuBarStatusCoordinator:514`, `MenuBarHubPanelController:599`) | Owns KatiKati's own item; owner of the new exclusion/section wiring |
| Settings | `App/Scenes/SettingsTab.swift` (enum, `SettingsGroup`, `searchTerms`), `App/Scenes/SettingsWindowView.swift` (page switch), `Docs/SETTINGS.md` rules 1–5 | TH-4 page |
| Search index | `Scripts/generate_settings_search.py` (`ROUTES`), `Resources/SettingsSearchContent.json` | New block must register a route |
| Strings | `Resources/Localizable.xcstrings` (12 locales) | TH-5 |
| Gates | `Scripts/build_and_run.sh --test/--check-signing`, `check_localization.py`, `check_debug_switches.py`, `check_input_hygiene.py`, `check_availability_warnings.py`, `live_check_settings_tabs.py` | Every slice |
| Frozen (do not touch) | `WindowLiftAvoidanceController.swift`, `AppTracker.swift`, `DragController.swift`, `AccessibilitySource.swift`, `FullscreenIntentMonitor.swift` | All slices |

Rules that constrain the design:

- **Idle cost** — `0.0%` idle CPU. No polling: drive from `NSApplication.didChangeScreenParametersNotification`,
  `NSWorkspace.didActivateApplicationNotification`, Focus notifications, and KatiKati's existing
  `LiveActivityFeed` tick only while the island is open.
- **Input hygiene** — resident global mouse monitors are banned (see the comment in
  `NotchPanelController.swift`; `check_input_hygiene.py` enforces it). Thaw's `HIDEventManager` is a
  IOHID event tap — do not port it.
- **One grid / one container / one row type** — `Docs/SETTINGS.md` rules 1–3.

---

## 3. TH-2 — notch exclusion geometry

New pure Core file `Core/Support/NotchExclusionGeometry.swift`, dual-compiled (app + tests), no
AppKit. It answers one question: **where may a menu bar item sit on this display, right now?**

```swift
struct NotchExclusionInput {          // all global X, top band only
    var displayBounds: CGRect
    var safeAreaTop: CGFloat
    var auxiliaryLeftWidth: CGFloat?  // screen.auxiliaryTopLeftArea?.width
    var auxiliaryRightWidth: CGFloat?
    var menuBarHeight: CGFloat
    var applicationMenuMaxX: CGFloat? // front app's menu titles
    var statusClusterMinX: CGFloat?   // Control Center / own item
    var islandSize: CGSize            // closed or open from NotchGeometry
    var islandExpanded: Bool
    var clearance: CGFloat = 24       // Thaw's notchGap, so both agree
}

struct NotchExclusionZone {
    var cutout: CGRect?               // nil on a notch-less display
    var islandBounds: CGRect          // no-go silhouette
    var noGo: CGRect                  // union, clipped to the menu bar band
    var leftStrip: Range<CGFloat>?    // app menus → no-go - clearance
    var rightStrip: Range<CGFloat>?   // no-go + clearance → status cluster
    var applicationMenuWrapsPastNotch: Bool
    func fits(width: CGFloat, in strip: Strip) -> Bool
}
```

Rules, each a test:

1. **Notch-less display** — `cutout == nil`, one strip from `applicationMenuMaxX` to
   `statusClusterMinX`; no clearance applied (nothing to clear).
2. **Notched display** — `cutout` from the two auxiliary areas, matching Thaw's formula
   (`left.maxX`, `right.minX − left.maxX`, height `safeAreaTop`). Left strip = menus → `cutout.minX −
   clearance`; right strip = `cutout.maxX + clearance` → cluster.
3. **Island wider than the cutout** (KatiKati's `funNotchClosedSize`, `sneakSide`, every open preset) —
   `noGo` is the union, so a wider island eats the strips instead of letting items slide behind it.
4. **Expanded island** — `noGo.height` grows to `openSize.height`; the strips keep their X bounds but
   report `isInMenuBand == false` for anything below the bar, so TH-3 never treats a HUD as a lane.
5. **App menus wrap past the notch** — left strip is `nil`, and `applicationMenuWrapsPastNotch == true`
   (Thaw's collapse rule), so callers do not offer a lane that drags nothing.
6. **Hot-plug / clamshell** — the same display ID with new metrics returns a zone whose strips are
   clamped into `displayBounds` and whose `noGo` never exceeds the screen; no cached frame survives.

~~Wiring (still no item moving): `NotchPanelController` gains a read-only
`exclusionZone(for display:)` that feeds the live metrics it already computes in `screensChanged()`,~~ *(Superseded 2026-12-10 in §Honesty pass: `NotchPanelController.exclusionZone` was removed; `MenuBarLaneProbe` computes the zone on demand, and `MenuBarThawSettingsBlock` ships only Notch clearance + External apps / `thaw://` links, omitting the unconsumed reveal/Zen/appearance cards.)*
and `MenuBarStatusCoordinator` reads it to place KatiKati's own hub item inside the right strip. Tests:
`NotchExclusionGeometryTests` (pure, no window server), plus one assertion in `NotchGeometryTests`
that the zone's `cutout` agrees with `NotchDesignSpec.resolve` on a notched and a notch-less input.

Budget: ~1 Core file + 1 test file + ~30 lines in the host. ≤300 diff lines.

---

## 4. TH-3 — Thaw customisations, in three parts

### TH-3a — sections, groups, profiles, Zen (pure state, no engine)

- `Core/Support/MenuBarThawPlan.swift`: `MenuBarSectionPlan` with `Section { visible, hidden, alwaysHidden }`,
  `ItemGroup` (name, members, folder flag), `ProfileBinding { display, space, focus }`,
  `ZenState` (manual / automatic reason, mirroring `AutomaticZenRequests.set(_:reason:isZenModeActive:)`
  and `takeManualOwnership()`), `RehidePolicy { smart, timed(interval), focusedApp }`.
- Storage: `com.katikati.menubarThaw.*` keys in `UserDefaults`, decoded with a version field, unknown
  keys preserved (forward compatible), writes idempotent (setting the same value writes nothing).
- No timers, no notifications registered in this slice; pure inputs in, `Equatable` results out.
- Unit tests: section round-trip, group membership across sections, profile binding precedence
  (display beats Space beats default), Zen automatic-vs-manual withdrawal, rehide policy clamp.
- Attribution: ported structs carry Thaw's copyright header plus the modification line.

### TH-3b — `thaw://` bridge (external app, fail closed)

- `Platform/Thaw/ThawBridge.swift`: `ThawAvailability` via
  `NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.stonerl.Thaw")`; `perform(_ action:)`
  limited to a **read-only allow-list** — `toggle-hidden`, `toggle-always-hidden`, `search`,
  `toggle-thawbar`, `toggle-application-menus`, `open-settings`, `authorize`. No `set` / `toggle` /
  `get`: settings mutation needs Thaw's own allow-list and sender-signature check, which KatiKati
  cannot satisfy, so it fails closed by omission.
- Not-installed state: the Settings row shows "Thaw is not installed" and one button to
  `https://www.getthaw.app`. No repeated probes (one check at first use, then `NSWorkspace`
  launch notifications only).
- Tests: allow-list completeness, unknown action rejected, not-installed path returns `.notInstalled`
  without opening anything.

### TH-3c — embedded item engine (**not scheduled**)

AX item moving, the macOS 27 layout-access file, the two XPC helpers and the capture-leak workaround.
Thaw needed all of it; it is not a ≤300-line slice and it collides with the input-hygiene and idle-CPU
rules. It needs its own decision doc first. **Recommended order: ship TH-2 + TH-3a + TH-3b + TH-4, and
keep Thaw external for actual hiding.**

---

## 5. TH-4 — the `Menu Bar & Thaw` page

Decision: **no twin page.** Keep `SettingsTab.menuBar`, retitle it `Menu Bar & Thaw`, and fold the
existing Creative Hub block plus the new blocks into it. `SettingsGroup.menuBar.tabs` stays
`[.menuBar, .statusAudioDrives]`, so navigation, the stored tab key and the deep links do not move.

New file `App/Scenes/MenuBarThawSettingsBlock.swift`, cards in `Docs/SETTINGS.md` order:

1. **Notch clearance** — toggle "Keep items clear of the notch", clearance slider 8…48 (default 24),
   read-only readout of the current zone (left strip / right strip widths).
2. **Sections & reveal** — section pickers, reveal trigger (hover / click / hotkey / scroll), rehide
   policy. Disabled with a note when `ThawAvailability == .notInstalled`.
3. **Groups & profiles** — group list, profile binding (display / Space / Focus).
4. **Zen mode** — manual toggle, "engage while presenting", "engage while recording".
5. **Bar appearance** — tint, gradient, border, shadow, shape. Saved even when Thaw is external; only
   the preview is local.
6. **Thaw app** — install state, "Open Thaw Settings", link to `getthaw.app`, `thaw://` action buttons.

Registration work: `searchTerms` for the page, `Scripts/generate_settings_search.py` `ROUTES["menuBar"]`
gains `("MenuBarThawSettingsBlock.swift",)` and the regenerated
`Resources/SettingsSearchContent.json`, and `Scripts/live_check_settings_tabs.py` gets the page.

---

## 6. TH-5 — strings, attribution, gates

- `Resources/Localizable.xcstrings`: every new key in all 12 locales, including the renamed page title
  and `Menu Bar & Creative Hub`'s replacement.
- `NOTICE`: append Thaw — repository, `Copyright (C) 2024 Jordan Baird (Ice)`,
  `Copyright (C) 2026 Toni Förster (Thaw)`, `License: GNU GPLv3`, "maintained fork of Ice", and the
  note that `LICENSE-EXCEPTION` (PlatformRuntimeKit, GPLv3 §7) is **not** relied on here.
- Gates, in order: `Scripts/build_and_run.sh --test`, `--check-signing`, `check_localization.py`,
  `check_debug_switches.py`, `check_input_hygiene.py`, `check_availability_warnings.py`, then
  `graphify update .`.
- Livecheck on the MacBook: notch clearance readout on the built-in display, strips on the external
  display, no item under the cutout, island open/closed, hot-plug. Manual, recorded in this file.

---

## 7. Risks

| Risk | Effect | Mitigation |
| --- | --- | --- |
| GPL-3.0 (not "or later") upstream into a `GPL-3.0-or-later` project | Whole work stays GPLv3; fine, but per-file headers are mandatory | Keep Thaw's header + modification line on every ported file; `NOTICE` entry in TH-5 |
| `LICENSE-EXCEPTION` misread as covering KatiKati | False assurance | It names PlatformRuntimeKit only; we link none of it |
| Porting the item engine is really "port all of Thaw" | Schedule blowout, private APIs, helper processes | TH-3c unscheduled; TH-3b bridges externally |
| Notch math disagrees with Thaw's `notchGap` | Items nudged 1–2 pt into the cutout | Same 24 pt constant, cross-checked in `NotchGeometryTests` |
| macOS 27 layout access | Hiding changes shape per OS version | TH-3b reads nothing; TH-3c deferred |
| Input hygiene / idle CPU | Gate failures, battery drain | No HID taps, no polling; notification-driven only |
| Settings drift | Rule 1–3 violations, search index stale | `generate_settings_search.py` in TH-4, `live_check_settings_tabs.py`, `Docs/SETTINGS.md` |

---

## 8. Slice table

| Slice | Deliverable | Diff budget | Gates |
| --- | --- | --- | --- |
| TH-1 | this file, `/tmp/Thaw-ref` audit | 0 Swift | none (docs) |
| TH-2 | `NotchExclusionGeometry.swift` + tests + host read-out | ~300 | `--test`, `graphify update .` |
| TH-3a | `MenuBarThawPlan.swift` + storage + tests | ~300 | `--test` |
| TH-3b | `ThawBridge.swift` + allow-list tests | ~200 | `--test`, `check_input_hygiene.py` |
| TH-3c | item engine | unscheduled | own plan |
| TH-4 | page + search route + `live_check_settings_tabs.py` | ~300 | `--test`, `--check-signing`, `check_debug_switches.py` |
| TH-5 | 12-locale strings, `NOTICE`, all gates | ~300 | every gate above |

---

## 9. Delivery record (2026-12-10)

| Slice | State | Where |
| --- | --- | --- |
| TH-1 | done | this file, audit from `/tmp/Thaw-ref` at `main` |
| TH-2 | done | `Core/Support/NotchExclusionGeometry.swift`, `Tests/Unit/NotchExclusionGeometryTests.swift` (15 tests) |
| TH-2 wiring | done | `MenuBarLaneProbe` + `MenuBarSystemItem.apply()` gate (no metric item is created without a usable lane); `NotchPanelController.exclusionZone`; live readout on the page |
| TH-3a | done, then trimmed 2026-12-12 | `Core/Support/MenuBarThawPlan.swift`, `Tests/Unit/MenuBarThawPlanTests.swift` (5 tests). The section / group / profile / reveal / rehide / Zen model shipped with no reader and was deleted; only the notch clearance remains. |
| TH-3b | done | `Platform/Thaw/ThawBridge.swift`, `Tests/Unit/ThawBridgeTests.swift` (4 tests) |
| TH-3c | deferred by this plan | item-moving engine; no code written |
| TH-4 | done | `SettingsTab.menuBar` retitled "Menu Bar & Thaw" + search terms, `MenuBarThawSettingsBlock.swift`, `Scripts/generate_settings_search.py` route, regenerated `Resources/SettingsSearchContent.json`, `SettingsSearchIndex` terms |
| TH-5 | done | 18 new keys × 12 locales (3124 keys total), old title key removed, Thaw section appended to `NOTICE` |

Checks run: `xcodebuild test` for the four suites (37 tests, 0 failures), `check_localization.py`
(3124 keys × 12 languages, green), `check_debug_switches.py` (green), `check_input_hygiene.py`
(green), `check_availability_warnings.py` on the test log (green), `Scripts/build_and_run.sh --test`
(full suite) and `--check-signing`.

Deliberate limits, stated in the code:

- The primary status item (`StatusMenuController`) is **not** hidden when no lane fits. It is the
  only way into Settings besides a hotkey, and its square icon sits at the right edge, inside the
  right lane by construction. Only the optional metric items are gated, because hiding them costs a
  readout and hiding the primary item costs the app.
- The lane model describes the **resting** island. An open island covers the bar, so the bar's own
  layout is unchanged while it is open; the zone is recomputed on display change and on demand, not
  per frame, to keep idle cost at zero.
- `thaw://` writes are absent on purpose (see `ThawBridge.swift` and `NOTICE`).
- Livecheck on the MacBook (items never under the cutout, lanes on the external display, hot-plug)
  was **not** performed in this pass.

`Scripts/live_check_settings_tabs.py` reads its tab list from `SettingsTab.swift`, so the retitled
page is covered without editing the script; it was not run in this pass (it needs a free app
instance and Accessibility for the terminal).

### Live check (2026-12-10, follow-ups)

Run after the follow-up slices below. `Scripts/build_and_run.sh` exited 0 and the signing check read
`✅ "KatiKati Local Code Signing"`; the app was opened on the page with `DOCK_OPEN_SETTINGS=menuBar`.

Seen on screen (screenshot `/tmp/live_menu.jpg`, not committed):

- Page title **Menu Bar & Thaw**, with the `Notch clearance` card below the existing menu-bar icon
  cards: **Keep items clear of the notch** on, **Clearance** at **24 pt** (the slider's new floor),
  **Left lane 725 pt**, **Right lane 725 pt**.
- **Thaw app** card showed **Install Thaw** with its note, because Thaw is not installed on this
  machine — the fail-closed bridge state, drawn instead of two dead buttons.

Not verified in this pass, and why:

- The **no-room** note and the `Readings in Settings` row need a display whose lanes are narrower
  than 28 pt. This machine has one display, a 2560 × 1664 built-in panel, and its right lane is
  725 pt at every clearance the slider allows (24…48); no setting can produce that state here.
- **Hot-plug** and the display-change re-check need a second display; none was attached.
- The **Thaw-installed** card (Groups & Profiles + the hidden-items row, then labelled **Show hidden
  items**) needs Thaw, which is absent.

### Follow-up slices (2026-12-10, after the push)

| Item | State | Where |
| --- | --- | --- |
| Lane gate re-checked on a display change and island open | done | `Core/Support/MenuBarMetricGate.swift`, `MenuBarSystemItem.start()`, `Tests/Unit/MenuBarMetricGateTests.swift` (7 tests) |
| Clearance floor at Thaw's 24 pt gap | done | `NotchExclusionGeometry.minimumClearance`/`maximumClearance`, `MenuBarThawSettings.clearanceRange`/`setNotchClearance`, test in `MenuBarThawPlanTests` |
| Thaw capacity parity fixtures | done | `Tests/Unit/MenuBarCapacityParityTests.swift` (4 tests) |
| Dead allow-list claim removed | done | `ThawBridge.swift` |
| Page states: per-side lane labels, no-room note, readings link, install row | done | `MenuBarThawSettingsBlock.swift`, 6 new keys × 12 locales, regenerated search index |
| TH-3c decision record | done | `Docs/Plans/THAW_ITEM_ENGINE_DECISION.md` |

### Standalone Thaw and the companions (2026-12-10, second pass)

- **A refused action says so.** The bridge checks that macOS resolves the URL to Thaw before
  opening it. If macOS cannot route or open the URL, the row shows "Thaw did not answer. Open Thaw
  once, then try again."   A successful open means macOS accepted the hand-off, not that Thaw
  confirmed the action; the row then says so and points at Thaw's permissions. While the page is
  open, the app listens for Thaw's launch and quit notifications and for the app becoming active,
  so installing or removing the bundle updates the card without a timer.
- **The card is "External apps".** Thaw owns hidden menu bar items; Wijeti can own the desktop. When
  any KatiKati surface is delegated, the card states that the menu bar stays with KatiKati, and it
  refreshes on `.surfaceDelegationChanged` and `com.wijeti.bridge.changed`. The Thaw rows never write
  a Wijeti surface.
- **The lanes follow the island.** `NotchExclusionGeometry.islandSilhouette(hasHardwareNotch:
  closedSize:openSize:isExpanded:)` picks the resting capsule or the open panel, and
  `MenuBarLaneProbe.zone(on:clearance:islandExpanded:)` takes the live flag. An open panel now prints
  the narrower lanes the gate actually uses instead of the resting numbers.
- **The fresh-install default is pinned.** `MenuBarThawPlanTests` asserts the switch is on and the gap
  is Thaw's 24 pt, so a default flip is a red test rather than an item under the cutout.

Checks: `xcodebuild test` 4663 tests, 2 skipped, 0 failures; `Scripts/build_and_run.sh --test`;
`--check-signing`; `check_localization.py` (3134 keys × 12 locales); `check_debug_switches.py`;
`check_input_hygiene.py`; `check_availability_warnings.py`; `generate_settings_search.py --check`.
None of the five frozen files was touched.

### Repeatable Thaw hand-off check (2026-12-12)

`Scripts/live_check_thaw.py --app <KatiKati.app>` repeats the one-off stub pass:

- no Thaw → **Install Thaw**;
- a stand-in that answers to `com.stonerl.Thaw` but does not claim `thaw://` → the card redraws to
  **Toggle hidden items** with Settings left open, the press shows the refused note, no system URL
  alert appears and the stand-in receives nothing;
- remove the stand-in → **Install Thaw** returns, still without reopening Settings;
- a stand-in that also claims `thaw://` → the same press delivers exactly
  `thaw://toggle-hidden`, then removal brings the install card back.

It builds the stand-in in `~/Library/Caches/KatiKatiThawCheck/run-…` (LaunchServices marks apps in
`/tmp` `in-temp-dir` and `launch-disabled`, so a temp folder cannot be resolved by bundle id),
registers only that path, and in `finally` stops only processes from this bundle path, unregisters
and deletes only this run's stand-ins, and checks that no `thaw://` handler or `com.stonerl.Thaw`
bundle remains. It writes no preference: the page is opened with `DOCK_OPEN_SETTINGS=menuBar` for
the launched process only. It refuses to run when a real Thaw or another `thaw://` handler is
present, because a second bundle with the same identifier would fight over the scheme; quit Thaw
and pass `--hide-real-thaw` to set the real bundle aside for the run and register it again after.

`--real` runs the opposite way: it needs the installed Thaw, presses the row, and compares the menu
bar before, after and after a second press. It proves visible change, not just URL delivery.

### Live check with the official Thaw 3.0.0 (2026-12-12)

Tested the installed KatiKati 0.18.0 build against Thaw 3.0.0 from the official disk image
(`sha256 2fd03636658c1ff39a58ce05a88a43e52abdd79552067b31aadaf116f14dbcb6`, notarized,
`Developer ID Application: Toni Foerster (456BPWQ6U5)`). The build's source tree equals `main`
`a0936130` except for `graphify-out/graph.json`.

- Before the press, Thaw had its own hidden section: Leaf, ClipRelay, Vorssaint, Mia for Gmail and
  Easydict were hidden; ChatGPT was in Always Hidden.
- **Show hidden items** on KatiKati's External apps card revealed those items in the same menu bar
  row: the Translate, Leaf, ClipRelay and Mail (2139) items appeared beside the notch. A second press
  hid them again and the pre-test hidden state returned. No refused note appeared; the handler was
  `/Applications/Thaw.app`.
- Real Thaw needs first-run onboarding (Accessibility, and Menu Bar Layout Access on macOS 27). It
  also applied a default layout on first launch and hid items before KatiKati was involved. The
  stand-in needed none of this and changed nothing on screen; it only proved URL delivery.
- Thaw's action is a toggle with its own rehide. At the time the label said **Show hidden items**;
  it is now **Toggle hidden items**, with a note that names both outcomes. One press sent while the installer was replacing
  the app returned accepted but produced no visible change; after the install finished, every press
  toggled correctly.

### Follow-ups after the official Thaw test (2026-12-13)

- **Accepted is not changed.** A successful press now shows "Sent to Thaw. If the menu bar does not
  change, check Thaw's permissions." The row cannot see the bar itself: Thaw owns those items and
  Thaw's `get` needs its allow-list and signature. The permission note under **Open Thaw Settings**
  names Accessibility and Menu Bar Layout Access on macOS 27.
- **No polling.** Launch and quit notifications plus app activation replace the two-second check.
- **The stand-in check runs on a Thaw machine.** `--hide-real-thaw` unregisters the real bundle only
  while the check runs, then registers it again. It refuses if Thaw is still running.
- **The permissions note has a row.** **Grant Thaw permissions** sits above **Toggle hidden items**
  and sends `thaw://authorize`, so the sentence "check Thaw's permissions" is no longer advice
  without an action. Its help names the two permissions; both strings are in all 12 locales and the
  regenerated search index carries the label and the help.
- **Real-Thaw check.** `Scripts/live_check_thaw.py --real` presses the row against the installed app
  and compares menu bar pixels. It needs the items to start hidden; a rehide that fires before the
  capture will read as no change.
- **The row's help is searchable.** The help sentence moved out of the state-dependent note into a
  direct note, so the search index carries it.
- **Wrong-handler refusal is tested.** `ThawBridge.perform` takes its handler resolver as a parameter,
  and tests cover no handler, a foreign handler and a matching handler.
- The install-time permission limits of Thaw itself are unchanged: onboarding, layout access and
  rehide are still Thaw's settings, not KatiKati's.

### Follow-up batch (2026-12-12)

Eleven follow-ups from the review after the official Thaw test. What was done, and what the machine
could not do:

1. **`--real` and `--hide-real-thaw` were not run.** Both need a quiet desktop: `--real` stops the
   KatiKati instance it is given, and `--hide-real-thaw` needs Thaw quit. KatiKati and Thaw were both
   running, so neither check ran and neither app was stopped. Run them by hand:
   `python3 Scripts/live_check_thaw.py --app /Applications/KatiKati.app --real` with KatiKati quit,
   and the stand-in flow with `--hide-real-thaw` with Thaw quit.
2. **Grant Thaw permissions** row: done (see the entry above).
3. **The gate now agrees with the geometry in a test.** `MenuBarMetricGateTests` gained a case that
   builds a notched 1512 pt display whose right lane is 6 pt, asserts the lane does not fit a 28 pt
   item, and asserts the gate then removes the items and reports `isBlockedByLane`. The live no-room
   state still needs a narrow display; this machine's right lane is 725 pt at every clearance.
4. **A change detector without Screen Recording: not available.** `Scripts/live_check_thaw.py
   --bar-items` lists the on-screen windows that touch the menu bar band. On this macOS 27 machine
   the bar is **one** Window Server window (`layer=24`, 1710 × 38) plus Thaw's own overlay
   (`layer=24`, 1710 × 43); the individual status items are not windows. A revealed or hidden item
   therefore changes no window this API can see, so the "check Thaw's permissions" note stays. Since
   Recording would be the alternative, the hedge is the honest answer.
5. **The "Sent to Thaw" note expires.** It clears itself after 8 s, so a note about one press never
   reads as the current state.
6. **The card names Thaw's version.** `ThawBridge.version()` reads `CFBundleShortVersionString` from
   the installed bundle, and the card shows "Version 3.0.0" under the settings row. A test pins the
   read and the missing-version case.
7. **Toggle hidden items is in the menu bar icon's right-click menu** while Thaw is installed, so the
   toggle does not need the Settings window. The rows arrive through `MenuBarHubHooks` closures
   because `StatusMenuController` is also compiled into the test target, which has no `Platform/`.
8. **The unread model is gone.** Sections, groups, profiles, reveal triggers, rehide policy and Zen
   were deleted from `MenuBarThawSettings` and their types and tests with them: the page never drew
   them and no engine read them. A blob written by the old model still loads, and a test pins that.
9. **CHANGELOG entry** added under Unreleased.
10. **The action list was already pinned** by `ThawBridgeTests.testEveryDocumentedActionHasTheDocumentedURL`
    (set equality over all seven cases). Nothing new was needed.
11. **Shared helpers.** `Scripts/live_check_support.py` now holds `run`, `wait_until` and
    `compile_swift`; `live_check_thaw.py` uses them, so a helper rebuild only happens when its Swift
    text changes.

Checks in this batch: `xcodebuild test` for the three suites, `check_localization.py`,
`generate_settings_search.py --check`, `check_debug_switches.py`, `check_input_hygiene.py`.

### Honesty pass (2026-12-10, after review)

The page shipped with reveal, rehide and Zen controls that nothing read: `MenuBarThawPlan` stores
them, but no engine consumes them yet, so the switches changed nothing. They are gone from
`MenuBarThawSettingsBlock` and their 11 catalog keys were removed. `MenuBarThawPlan` keeps the model
and its tests for the slice that will read it; the page draws only the notch-clearance rows (which
drive `MenuBarLaneProbe` and the metric-item gate), the Thaw settings link and the `thaw://` actions.
`NotchPanelController.exclusionZone` is removed too: nothing consumed it, and the lane probe computes
the same zone on demand.
