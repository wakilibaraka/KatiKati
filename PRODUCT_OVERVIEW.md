# KatiKati product overview

Reviewed 16 December 2026 on `main` at `d2a66e5f`, including local edits. This is a source review. Features in this checkout may differ from the [downloadable beta](README.md#install).

KatiKati is a modular workspace for macOS 15 and later. Its starting point is a card for every open window. The Dock and notch handle quick actions, while SideDeck gives the same tasks more room. For example, click the Dock weather widget to open SideDeck’s forecast, or use the dashboard weather card to reach the same page.

## Where to start

| Goal | Surface | What you can do |
| --- | --- | --- |
| Find a particular document | Taskbar, Dock and SideDeck | Switch between windows of one app, inspect thumbnails, focus, snap or close a window. Mission Control enhancements remain experimental. |
| Stay in a presentation | Notch or floating Live Island | Read a script near the camera, check the calendar or skip through a track. Missing artwork gets a stable fallback. |
| Review activity | SideDeck | Browse notifications by app, check transfers, request a storage scan or inspect hourly and seven-day forecasts. |
| Keep controls within reach | Edge Bar and menu bar | Use the edge opposite SideDeck for shortcuts. Use the menu bar for metrics, audio and quick settings. Native item hiding works independently of Thaw. |
| Control a room | Smart Home | Select a floor, adjust lamps and climate devices, run scenes and schedule changes. The energy view estimates consumption in kWh from device state. |
| Reduce repetitive actions | Workspace utilities | Use clipboard history, snippets, keyboard shortcuts, scrolling preferences and per-app quit rules. |

## What the source confirms

### Layout and input

- The [preset registry](Core/Support/NotchPresetRegistry.swift) defines eight layouts. [App settings](App/Composition/AppSettingsStore.swift) fall back to **Liquid**. Choose **Spacious** for the dashboard layout.
- [SideDeck geometry](Core/Support/SideDeckConfig.swift) starts Compact at 360 pt and Standard at 400 pt by default. Expanded budgets 900 pt for content plus the labelled rail, padding and optional identity strip. Available display space limits the result. Full Screen uses the safe width minus edge gaps.
- A visible bottom Dock gets 14 pt of clearance plus magnification space. An auto-hidden Dock keeps a 6 pt reveal lane. A vertical Dock can shift the panel inward, across the screen or to the centre. [Display tracking](App/Composition/WindowDrawerController.swift) supports focus following and display pinning.
- [Input checks](Scripts/check_input_hygiene.py) guard against unsafe event handling. Test pointer, keyboard and trackpad behaviour separately on a Mac, especially when Accessibility is denied.

### Connected services

The [provider factory](Core/Support/SmartHome/Providers/SmartHomeProviderFactory.swift) registers a simulator, Home Assistant, Philips Hue, Homebridge and Smart Life/Tuya. Real connections require configuration. [Google Home](App/Scenes/SmartHome/SideDeckSmartHomeView.swift) runs in a web view. Signing in there does not add a device provider to the floor plan.

[Audio arbitration](Core/Support/NowPlayingProgress.swift) and [stream discovery](App/Composition/LiveActivityFeed.swift) already exist. Manual Mix is the default. Auto-pause depends on the ability to control the displaced player. The [notch music panel](App/Scenes/Notch/NotchMusicPanel.swift) starts discovery while visible. A complete multi-source interface still needs verification.

### Ownership and performance

KatiKati retains Finder-backed folder boxes, Dock widgets, SideDeck, Edge Bar and notch cards. Wijeti owns wallpaper rendering, lock-screen visuals and desktop feature widgets. KatiKati has already removed retired renderers and added MIG-5 checks. The [migration plan](Docs/Plans/WIJETI_CANVAS_MIGRATION_PLAN.md) records the original design. Its opening MIG-0 status predates those changes.

The [local bridge](App/Composition/WijetiBridgeService.swift) exchanges display geometry, weather preferences and other state through separate JSON snapshots. Its heartbeat runs periodically. The [Smart Home store](Core/Support/SmartHome/SmartHomeStore.swift) also refreshes configured devices while in use. **0.0% idle CPU is a design target.** Measure CPU and wakeups with the panels hidden, visible and connected to Wijeti before publishing a performance claim.

## What to focus on next

Priorities reflect the number of users affected and the cost of a failure. Start with a reproducible release baseline.

| Rank | Work | Evidence needed to close it |
| --- | --- | --- |
| 1 | Verify the complete build and test suite | Run the [README checks](README.md#developers) on one revision. Save the full XCTest result and skipped tests. Check signing before desktop automation. Reopen the reported four-file test gap only if discovery shows missing cases. |
| 2 | Test window placement, input and Wijeti together | On two displays, switch focus, unplug and reconnect a pinned display, move and auto-hide the Dock, enter full screen and lock/unlock. Confirm no blocked clicks, overlapping panels or stale clearance. Repeat with Wijeti closed. Record idle CPU and wakeups. |
| 3 | Finish one media workflow end to end | Play two sources, select one from the notch, change its mix in SideDeck and stop it. Verify volume restoration, seek and lyric timing. Check script position after resizing the teleprompter and handing off to Studio. File only reproducible gaps against the [notch plan](Docs/Plans/MODULAR_NOTCH_PRESETS_PLAN.md). |
| 4 | Validate Smart Home before adding another provider | Test a real bridge disconnect and recovery, a scheduled scene and a level change. Check that the energy estimate survives restart. Then choose between a HomeKit helper and Matter based on required devices and installation effort. |
| 5 | Prepare public beta documentation | Review translations in context, capture current screenshots and reconcile the signed package, version, supported architectures and install instructions with the release asset. |

For the paired check in priority 2, launch both current apps with two displays attached and run the [bridge harness](Scripts/check_mig5_bridge.py) from the repository root. This short sample checks bridge health and resource use. It cannot establish long-term battery impact.

```bash
python3 Scripts/check_mig5_bridge.py --duration 20 --require-displays 2
```

## Verification snapshot

The localization checker found **3,057 keys across 12 locales**. The debug checker counted **106 switches**. Both passed, as did input hygiene and settings search freshness. Catalog coverage does not establish translation quality.

The 341 Swift files under [Tests/Unit](Tests/Unit) contain **4,700 test cases**. The initial count of 4,701 included the XCTest observer callback `testBundleDidFinish`. All 341 filenames appear in the [Xcode project](KatiKati.xcodeproj/project.pbxproj) test Sources phase. A diagnostic run of the existing bundle accounted for all 4,700 cases across multiple processes. A clean build and full passing run are still required.
