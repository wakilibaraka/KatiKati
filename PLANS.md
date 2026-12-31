# KatiKati plans

This is the single index of shipped work and open work for `main`. Updated 2026-12-31.

- Section 1 lists shipped and verified tracks.
- Section 2 lists only the work that is still open.
- Section 3 indexes the plan documents in `Docs/Plans/` and the root.

Detailed status and gate results are in [Docs/Plans/STATUS.md](Docs/Plans/STATUS.md). The user manual is [Docs/MANUAL.md](Docs/MANUAL.md).

## 1. Shipped and verified tracks

| Track | What shipped | Evidence |
| --- | --- | --- |
| Notch Rest & FunNotch (`NR-1`–`NR-5`, `NP-P1`–`NP-P4`) | Notch-at-rest arbitrator, dual-wing UI, claim adapters and skins, unified toasts, FunNotch preset and ear widgets | [NOTCH_REST_OVERHAUL_PLAN.md](Docs/Plans/NOTCH_REST_OVERHAUL_PLAN.md), [FUNNOTCH_PRESET_PLAN.md](Docs/Plans/FUNNOTCH_PRESET_PLAN.md), `live_check_funnotch.py` PASS |
| Liquid Notch (`LN`) | Liquid notch renderer and presets, ported into the notch preset registry | [LIQUID_NOTCH_PORT_PLAN.md](Docs/Plans/LIQUID_NOTCH_PORT_PLAN.md) |
| Modular Notch presets | 8 layout presets, shared snapshot and actions, lyric modes | [MODULAR_NOTCH_PRESETS_PLAN.md](Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md) |
| Translation (`TR-1`–`TR-4`) | Translate the UI, selection translate, floating Translation panel, screenshot OCR translate, 12 locales | [TRANSLATIONS.md](Docs/TRANSLATIONS.md), `TranslationToolView`, `TranslatePanelController` |
| Modular UI and Dock (`MOD-1`–`MOD-5`) | Dock slots, drawer, shelf, widgets, dock layout modes, motion styles | [MODULAR_UI_OVERHAUL_PLAN.md](Docs/Plans/MODULAR_UI_OVERHAUL_PLAN.md), `live_check_dock_layout.py` PASS |
| Status Trio Port (`ST-1`–`ST-6`) | Status rings in the menu bar, Status panel (battery, Wi-Fi, VPN, Bluetooth, volume, audio), 28 presets, 20-instance cap, bundled LICENSE/NOTICE | [STATUS_TRIO_PORT_PLAN.md](Docs/Plans/STATUS_TRIO_PORT_PLAN.md), `live_check_smart_home.py` |
| Multi-Stream Audio (`AUD-1`–`AUD-3`) | Audio session registry, source pill, secondary strip with mute and volume, 12-locale strings | `Core/Support/NowPlayingProgress.swift` (`AudioMixerPresentation`), `NotchMusicPanel`, `AudioMixerPresentationTests` |
| SideDeck | Dashboard, Windows, Notifications, Downloads, Dictionary, Translation, Storage, Weather, Quick Access pages; Compact/Standard/Expanded/Full Screen | [SIDEDECK_REPLATFORM_PLAN.md](Docs/Plans/SIDEDECK_REPLATFORM_PLAN.md), `live_check_side_deck.py` PASS |
| Window management and tiling | 9 tiling presets, Loop-parity window management port (Phases 1–4), 10-card layouts picker, ribbon parking | [HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md](Docs/Plans/HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md), `live_check_tiling_presets.py` PASS |
| Settings redesign | New Settings shell (sidebar, search, live stage, resizable window, autosaved frame), 41 pages, `SettingsLayoutClass`, `TimeOfDayPalette`, `SettingsDraft` | Local note `Docs/SETTINGS_REDESIGN_PLAN.md`, [SETTINGS.md](Docs/SETTINGS.md), `SettingsLayoutClassTests`, `TimeOfDayPaletteTests`, `live_check_settings_tabs.py` PASS |
| Thaw / Wijeti / Icon Studio | Native Thaw item engine, Wijeti canvas migration (MIG-5 bridge checks), Icon Studio live icons | [THAW_NATIVE_PLAN.md](Docs/Plans/THAW_NATIVE_PLAN.md), [WIJETI_CANVAS_MIGRATION_PLAN.md](Docs/Plans/WIJETI_CANVAS_MIGRATION_PLAN.md), [ICON_STUDIO_LIVE_ICONS_PLAN.md](Docs/Plans/ICON_STUDIO_LIVE_ICONS_PLAN.md) |
| Per-app idle rules (part of `T1.6`) | Per-app idle action rules and now per-app idle delay picker (`Idle After`: Default, 5m, 15m, 30m, 60m) in the Quit on Close & Idle Apps table; pure model `IdleAppAutoQuitPolicy.rulesBySettingTimeout` | [CONSOLIDATION_WISHLIST_PLAN.md](Docs/Plans/CONSOLIDATION_WISHLIST_PLAN.md), `QuitOnLastWindowPolicyTests` |
| Launcher and keyboard | Left-Command double-tap Launcher, Command Bar, per-app quit rules | `live_check_launcher.py` PASS |

### Acceptance items that remain open

These tracks are shipped in code. Manual acceptance still needs a person:

- **`TR-4`:** screenshot OCR translate live flow has no acceptance receipt.
- **`AUD-3`:** play two audio sources and check the pill and secondary strip.
- **Status Trio:** deep Wi-Fi / Bluetooth / Battery / Audio popovers, text + ring menu-bar instances, scroll-to-adjust volume, four hardware ring cards.
- **`MOD-1`–`MOD-5`:** shelf/drawer drag-and-drop, Settings Dock slot reorder, fast `⌘C`/`⌘V` against left-Command double-tap, Quick Settings ↔ Settings toggle sync.

## 2. Open backlog

| Item | State | Type |
| --- | --- | --- |
| Wishlist Tier 1–2 slices in [CONSOLIDATION_WISHLIST_PLAN.md](Docs/Plans/CONSOLIDATION_WISHLIST_PLAN.md): `T1.7` fast OCR + capture shortcuts, `T1.8` screen test and clean mode, `T2.1` snap cycling, `T2.2` dock hover media controls and folder preview, `T2.3` right-click uninstall service, `T2.4` focus app blocker, `T2.5` menu bar path browser, `T2.6` Mission Control triggers | Unstarted. Owner-gated. | Feature |
| Wishlist Tier 3–4 slices (`T3.1`–`T3.5`, `T4.1`, `T4.2`) | Unstarted. Need new input taps or CoreAudio process taps. Owner-gated. | Feature |
| [MODULAR_NOTCH_PRESETS_PLAN.md](Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md): 15 open checkboxes | Future/hardware items: hardware geometry, providers, Wijeti widgets, preset library and editor, live events, accessibility matrix, motion and idle measurements, release note | Feature / hardware |
| `SH-6` Smart Home offline notification | On hold for owner scope choice; baseline edge detector, preference and tests exist; UI not shipped | Owner-gated |
| Notarization | Needs Apple Developer ID and credentials | Owner |
| Real Sparkle EdDSA public key | Needs owner key generation | Owner |
| Release build matrix | Needs release runs on the macOS 15 floor and macOS 26 | Owner / hardware |
| README screenshots refresh | Old screenshots from the earlier build | Documentation |
| `graphify-out/` | Stays local and gitignored. Decide separately whether to track a large graph again | Decision |
| `check_mig5_bridge.py` sync gate | FAIL: the canonical `~/Wijeti/Sources/WijetiCore/WijetiBridge.swift` (2026-12-23) is newer than the vendored copy (2026-12-16). That work is from a parallel session. All other checks PASS with `--skip-sync` | External dependency |

Hardware-blocked and owner-deferred items are listed here on purpose. They are not marked done.

## 3. Archive index

Plan documents stay in place. No file was moved in this pass.

### Active or shipped plans in `Docs/Plans/`

| Document | Role |
| --- | --- |
| [STATUS.md](Docs/Plans/STATUS.md) | Current status, gates, livecheck results, handoff |
| [CONSOLIDATION_WISHLIST_PLAN.md](Docs/Plans/CONSOLIDATION_WISHLIST_PLAN.md) | Wishlist Tiers 1–4; open items listed in section 2 |
| [MODULAR_NOTCH_PRESETS_PLAN.md](Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md) | Notch presets; shipped, 15 acceptance items open |
| [STATUS_TRIO_PORT_PLAN.md](Docs/Plans/STATUS_TRIO_PORT_PLAN.md) | Status Trio port; shipped, manual acceptance open |
| [HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md](Docs/Plans/HYBRID_REMEDIATION_AND_WISHLIST_PLAN.md) | Window management port and remediation |
| [WIJETI_CANVAS_MIGRATION_PLAN.md](Docs/Plans/WIJETI_CANVAS_MIGRATION_PLAN.md) | Wijeti canvas split and MIG-5 bridge |
| [THAW_NATIVE_PLAN.md](Docs/Plans/THAW_NATIVE_PLAN.md) | Native Thaw menu bar item engine |
| [CONSOLIDATION_WISHLIST_PLAN.md](Docs/Plans/CONSOLIDATION_WISHLIST_PLAN.md) | see above |
| `Docs/SETTINGS_REDESIGN_PLAN.md` | Settings redesign. This is a local working note (ignored by git, not in `Docs/Plans/`); its software phases are shipped in the code |

### Historical or superseded plans

| Document | Note |
| --- | --- |
| [CODEBASE_GAP_AND_CAPABILITY_AUDIT.md](Docs/Plans/CODEBASE_GAP_AND_CAPABILITY_AUDIT.md) | Audit record |
| [CONTROL_CENTER_QUICK_SETTINGS_PLAN.md](Docs/Plans/CONTROL_CENTER_QUICK_SETTINGS_PLAN.md) | Superseded by the shipped Control Center |
| [DUAL_DISPLAY_AUTOTILING.md](Docs/Plans/DUAL_DISPLAY_AUTOTILING.md) | Historical design |
| [FUNNOTCH_PRESET_PLAN.md](Docs/Plans/FUNNOTCH_PRESET_PLAN.md) | Shipped |
| [ICON_STUDIO_LIVE_ICONS_PLAN.md](Docs/Plans/ICON_STUDIO_LIVE_ICONS_PLAN.md) | Shipped |
| [LIQUID_NOTCH_PORT_PLAN.md](Docs/Plans/LIQUID_NOTCH_PORT_PLAN.md) | Shipped |
| [MENUBAR_ONLYSWITCH_HUB_PLAN.md](Docs/Plans/MENUBAR_ONLYSWITCH_HUB_PLAN.md) | Shipped basis for the menu bar hub |
| [MODULAR_UI_OVERHAUL_PLAN.md](Docs/Plans/MODULAR_UI_OVERHAUL_PLAN.md) | Shipped |
| [MULTIDISPLAY_OPTIMIZATION_PLAN.md](Docs/Plans/MULTIDISPLAY_OPTIMIZATION_PLAN.md) | Multi-display rules; audio model lives here |
| [MUSIC_WALLPAPER_LOCKSCREEN_PLAN.md](Docs/Plans/MUSIC_WALLPAPER_LOCKSCREEN_PLAN.md) | Historical |
| [NOTCH_REST_OVERHAUL_PLAN.md](Docs/Plans/NOTCH_REST_OVERHAUL_PLAN.md) | Shipped |
| [SIDEDECK_REPLATFORM_PLAN.md](Docs/Plans/SIDEDECK_REPLATFORM_PLAN.md), [SIDEDECK_RUNTIME_EVIDENCE.md](Docs/Plans/SIDEDECK_RUNTIME_EVIDENCE.md), [SIDEDECK_VIVID_REDESIGN_PLAN.md](Docs/Plans/SIDEDECK_VIVID_REDESIGN_PLAN.md) | Shipped and evidence |
| [THAW_ITEM_ENGINE_DECISION.md](Docs/Plans/THAW_ITEM_ENGINE_DECISION.md), [THAW_NOTCH_HYBRID_PLAN.md](Docs/Plans/THAW_NOTCH_HYBRID_PLAN.md) | Decisions and superseded hybrid plan |
| [NotchPresetEvidence](Docs/Plans/NotchPresetEvidence) | Live evidence folder |

### Root documents

| Document | Role |
| --- | --- |
| [HYBRID_PLAN.md](HYBRID_PLAN.md) | Hybrid remediation background |
| [LANES.md](LANES.md) | Work lanes |
| [CHANGELOG.md](CHANGELOG.md) | Change log |
| [PRODUCT_OVERVIEW.md](PRODUCT_OVERVIEW.md) | Product overview and next priorities |
| [Docs/MANUAL.md](Docs/MANUAL.md) | User manual |
| `dock_polish_overflow_onboarding_plan.md`, `ribbon_scrolling_tiling_plan.md`, `window_management_revamp_plan.md` | Root-level working plans for shipped Dock, ribbon and window work |
