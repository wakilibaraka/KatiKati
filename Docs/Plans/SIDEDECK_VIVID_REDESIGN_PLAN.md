# SideDeck Vivid — plan and record (`SV-1` → `SV-8`)

> The Side Deck gains a second appearance preset, **Vivid**, and Vivid ships as the **active default**.
> Classic — the deck exactly as it ships today — stays selectable from Settings › Side Deck. Alongside it the
> deck gains an **edge control column** (volume, mute, brightness, and the external display's own volume) and
> gets the **full weather style catalogue** back inside the Weather page and the Dashboard hero card.
>
> Status: implemented 2026-12-03 on `codex/modular-notch`. Verification and its limits are recorded in §5.
> **Superseded default (GR-1 / GR-2):** Graphite (`.graphite`) later replaced Vivid as the default `SideDeckStylePreset` in `Core/Support/SideDeckStyle.swift`, moving edge controls into the Dashboard grid.

---

## 1. Ground truth (read from the code, before any edit)

| Surface | Fact | Anchor |
| --- | --- | --- |
| Deck shell | rail + optional identity strip + one `content` switch + page dock; every surface goes through `SideDeckPanelSurface` / `SideDeckRailSurface` / `EdgeGlassSurface` | `App/Composition/WindowDrawerController.swift:620-905` |
| Page dispatch | one `switch controller.tab` | `WindowDrawerController.swift:1015-1046` |
| Appearance | `SideDeckConfig` had side, width, size preset, activation, identity strip, weather handle, default tab, dock collision, pinned display — **no appearance preset** | `Core/Support/SideDeckConfig.swift:8-120` |
| Cards | one `SideDeckCardSurface` modifier at 34 call sites, **no tint parameter** | `DeckViews.swift:1022-1037` |
| Weather page | hand-rolled: honoured only `heroStyle == .scene` for a background wash; no layout preset, no style controls, no scenery | `DeckViews.swift:1438-1560` |
| Weather catalogue that already existed | `WeatherHeroStyle` (scene/classic), `WeatherLayoutPreset` (glance/fullScreen/classic), `WeatherGlanceView`, `WeatherModernChip` + `HourLine`, `WeatherIPadChip`, saved cities in `WeatherService` | `Core/Support/SkyTint.swift:7-46`, `App/Scenes/Weather/WeatherModernChip.swift:309` |
| Volume / mute | `SystemStatusService.setVolume`, `toggleMute`, `currentVolumeLevel`, live audio-property listeners | `Platform/SystemStatus/SystemStatusService.swift:202-224` |
| Brightness / display volume | `DisplayBrightness.level` / `set`, DDC `0x10` brightness and `0x62` volume, coalesced at 50 ms | `Platform/Display/DisplayBrightness.swift:120-300` |
| Wheel route | `ControlCenterScroll.consume` + a local `NSView` scroll catcher | `Core/Support/ControlCenterLayout.swift:53`, `App/Scenes/Edge/StatusTrioView.swift:1255-1272` |
| Focus / DND | **no service, no key, no reader anywhere in `App/Core/Platform`** | grep for `DoNotDisturb` / `focusStatus` → only unrelated AX/timer hits |
| Dock clearance | `SideDeckConfig.panelFrame` — untouched by this work | `SideDeckConfig.swift:118-200` |
| Rail | proved at sixteen destinations; the live check counts them by name | `Tests/Unit/SideDeckConfigTests.swift:215`, `Scripts/live_check_side_deck.py:62-66` |
| Localization gate | every used key needs a value in 12 languages, and no unused catalogue entry | `Scripts/check_localization.py:20-21,158-201` |

### 1.1 What was already right, so was left alone

Geometry (`panelFrame`, the Dock obstacle solver, the morph silhouette), the glass ladder, the rail's scroll
arithmetic and the page-dock behaviour are untouched. Vivid can only change colour, and the edge strip is
only offered when the panel already has room for it — which is why the Dock-clearance tests still describe
the deck exactly as before.

---

## 2. Shape of the change

1. **`SideDeckStylePreset`** (`vivid`, `classic`) in Core, stored under
   `com.katikati.sidedeck.prefs.v1.stylePreset`. **Absence of the key means vivid**, with no migration stamp:
   nothing is being moved, so Classic is an opt-out rather than a rewrite.
2. **`SideDeckAccents`** — one accent per page (weather amber, windows cobalt, notifications coral, downloads
   emerald, storage indigo, dashboard violet, plus the tool pages), pure sRGB, lifted 16 % in dark mode.
   `SideDeckTheme` turns that into a card tint, a plate tint and a panel wash, and returns **zero for classic**.
3. **Colour reaches views through the environment** (`.sideDeckStyle`, `.sideDeckPageTint`), so all 34 card
   call sites pick up their page's wash without a single call-site change, and classic passes `nil` — the same
   `EdgeGlassSurface` it drew before.
4. **Edge controls live inside the deck window.** `SideDeckEdgeHUD` is a 44 pt column on the side away from
   the rail; it is only built when the panel has a two-column content width beside it, and only in vivid with
   the "Edge Controls" preference on. `SideDeckEdgeControlsRow` puts the same controls on the Dashboard so they
   exist at the deck's default 400 pt too. No new window, no event tap, no polling: `SystemStatusService` is
   acquired on appear and released on disappear, and brightness/DDC volume are read once per appearance.
5. **Weather styles are reused, not rebuilt**: the page honours `WeatherHeroStyle` (Scene / Classic) and
   `WeatherLayoutPreset` (Glance / Overview / Classic) with its own pickers, draws the flat-vector scenery only
   in Glance and only while the page is on screen, keeps the saved-cities menu, and the Dashboard hero card
   follows the same Scene/Classic wash and adds the 6-hour curve.

---

## 3. Slices as landed

| Slice | Deliverable | Files |
| --- | --- | --- |
| **SV-1** | This document: code-anchored baseline, decisions, verification record. | `Docs/Plans/SIDEDECK_VIVID_REDESIGN_PLAN.md` |
| **SV-2** | `SideDeckStylePreset`, `SideDeckRGB`, `SideDeckTheme`, `SideDeckAccents`, `SideDeckEdgeControls` (pure), `SideDeckConfig.stylePreset` + `.edgeControls`, five new tests. | `Core/Support/SideDeckStyle.swift` (new), `Core/Support/SideDeckConfig.swift`, `Tests/Unit/SideDeckConfigTests.swift` |
| **SV-3** | Settings › Side Deck gains **Style** (Vivid/Classic) and the **Edge Controls** toggle (disabled outside Vivid). One new label, `Edge Controls`, in all 12 catalogue languages. | `App/Scenes/SettingsSideDeckPane.swift`, `Resources/Localizable.xcstrings` |
| **SV-4** | Vivid chrome: page wash under the glass, header capsule, rail selection plates (each destination its own accent) and the page-dock pill. Classic keeps the ink plates. | `App/Composition/WindowDrawerController.swift`, `App/Scenes/Edge/EdgeStyleTokens.swift`, `App/Scenes/Edge/DeckViews.swift` |
| **SV-5** | Vivid content: `SideDeckCardSurface` reads the page accent, so Dashboard, Windows, Notifications, Downloads, Storage, Weather and every tool pane tint with their own colour. | `App/Scenes/Edge/DeckViews.swift` |
| **SV-6** | Weather styles inside the deck: Style/Layout pickers on the page, scenery in Glance while visible, 6-hour curve on the page and on the Dashboard hero, Scene/Classic wash shared by both. | `App/Scenes/Edge/DeckViews.swift`, `App/Scenes/Edge/SideDeckDashboardView.swift` |
| **SV-7** | Edge control column + Dashboard controls row, wired to `SystemStatusService`, `DisplayBrightness` and `ControlCenterScroll`. | `App/Scenes/Edge/SideDeckEdgeHUDView.swift` (new), `App/Composition/WindowDrawerController.swift`, `App/Scenes/Edge/SideDeckDashboardView.swift` |

`project.pbxproj` was hand-edited: four added lines for `SideDeckStyle.swift` (app + test targets) and two for
`SideDeckEdgeHUDView.swift`. Nothing was regenerated.

---

## 4. Decisions taken (and the one deferral)

1. **Vivid is the default with no migration stamp.** The key's absence *is* the default, so an existing deck
   comes up Vivid once and keeps whatever the owner picks afterwards.
2. **Classic is zero-tint, not "similar tint".** Every colour consumer treats a zero/`nil` tint as "draw what
   the deck drew before this slice", which is what keeps the old look intact rather than approximate.
3. **The edge controls are a column in the deck, not a floating edge strip.** A second always-present window
   would cost idle CPU and a hover/tracking surface for no gain the deck does not already offer.
4. **No Focus / Do-Not-Disturb claim.** There is no Focus source in this codebase, so the SILENT badge binds to
   the **real system mute** and the row shows the same state. A real Focus reading (public `INFocusStatusCenter`,
   with its authorization prompt verified against Apple's docs) is a separate slice; inventing a badge from a
   private container read was rejected.
5. **No inert mode pills.** The reference strip's WORK/SLEEP chips would have been decoration that changes
   nothing, so they were not shipped; the deck's quick modes stay the Quick Access page it already has.

---

## 5. Verification

| Check | Result |
| --- | --- |
| Compile (`xcodebuild build`, `CODE_SIGNING_ALLOWED=NO`, isolated derived data) | **BUILD SUCCEEDED** |
| Full `xcodebuild test -only-testing:KatiKatiTests` | **4,588 tests, 2 skipped, 0 failures — TEST SUCCEEDED** |
| `xcodebuild test -only-testing:KatiKatiTests/SideDeckConfigTests` | **40/40 passed**, 0 failures (32 existing + 8 new) |
| Persistence proof (`SV-8`) | `stylePreset` (vivid/classic) and `edgeControls` round-trip through a real defaults domain; a domain with only `side`/`width` reads `.vivid` + controls on. `SideDeckWeatherStyle` round-trips every hero/layout pair, falls back to `scene`/`fullScreen` for a missing or garbage value, and the deck's Weather page and Dashboard hero take their defaults from it. |
| `python3 Scripts/check_localization.py` | exit 0 — 3053 used keys = 3053 catalogue entries, 12 languages each |
| `python3 Scripts/check_debug_switches.py` | exit 0 — 107 switches registered |
| `python3 Scripts/check_input_hygiene.py` | exit 0 — all rules passed (the wheel catcher is a local `NSView`, not a monitor) |
| Dock clearance | unchanged code path; covered by the existing `SideDeckConfigTests` geometry cases, which still pass |

### 5.1 Not done in this pass

- **The live in-app check (`Scripts/live_check_side_deck.py`) was not run.** It drives the signed app with HID
  events and refuses to run while KatiKati is open, so it is the owner's call when to take the desktop over.
  Nothing here is claimed to look right on screen; the colour work is verified by compile, unit tests and the
  gates only.
- **Focus / DND** is deferred as described in §4.4.
- Classic/Vivid screenshot comparison is outstanding for the same reason.
