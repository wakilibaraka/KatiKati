# Decision: depend on Thaw, do not embed its item engine

> **Superseded 2026-12-16 (TH-6).** The owner asked for hiding without the Thaw app. The macOS 27
> probe showed Accessibility can still move status items, so KatiKati now hides and reveals them
> itself. See `Docs/Plans/THAW_NATIVE_PLAN.md`. This record stays for the reasons behind the first
> choice.

TH-3c decision record. Written 2026-12-10 on `codex/modular-notch`, after TH-2, TH-3a, TH-3b and TH-4
landed. The hybrid plan (§4, TH-3c) defers the menu-bar item engine and asks for "its own decision doc
first"; this is that doc.

## Decision

KatiKati does **not** move or hide another app's menu bar items. It keeps Thaw as an external app and
talks to it through the seven read-only `thaw://` actions in `Platform/Thaw/ThawBridge.swift`. TH-3c
stays unscheduled.

## Why

| Reason | Detail |
| --- | --- |
| Scope | Moving items is not a feature of Thaw, it is Thaw: AX enumeration and moving, the macOS 27 protected layout file, two XPC helpers (`MenuBarItemService`, `MenuBarCaptureService`), the capture leak workaround, appearance overlay, item persistence and identity, rehide and Zen controllers. |
| Platform risk | On macOS 26 and earlier each status item is its own window; on macOS 27 the bar is one window whose order lives in a file the user must pick. The engine changes shape per OS release. |
| Project rules | The engine wants an IOHID event tap and per-app AX answer budgets. This project bans resident global mouse monitors (`check_input_hygiene.py`) and requires 0.0 % idle CPU. |
| Honesty | A half-ported engine hides some items and loses others, and the failure is silent. A bridge that fails closed is checkable. |
| Licence | Not a blocker (both GPL-3.0) but a cost: every ported file keeps Thaw's header plus a modification line, and `NOTICE` grows. Porting for a duplicated feature is work without a user. |

## What KatiKati owns instead

- **The notch no-go zone** (TH-2). Thaw ejects overflow to a bar below the menu bar; it does not
  reserve the cutout for the system's own strip. `Core/Support/NotchExclusionGeometry.swift` answers
  where an item may sit, and `MenuBarMetricGate` keeps KatiKati's own metric items out of the zone.
- **One Settings page** (TH-4) that states the install state, links to Thaw's own editors, and shows
  the lane widths of the current display.

## Revisit if one of these happens

1. Thaw is archived or stops shipping (`com.stonerl.Thaw` no longer resolves for a release cycle).
2. Apple publishes a supported menu bar layout API, so ordering items stops being private ground.
3. A user-visible feature needs an item moved and Thaw has no URL action for it, and the same request
   arrives more than once.
4. KatiKati needs the item list itself (names, sections) for something other than moving items.

Any of these starts a new plan with its own audit; it does not reopen this one.

## What is deliberately missing, and why that is safe

`thaw://set`, `toggle` and `get` are absent from `ThawAction` on purpose. They need Thaw's own
allow-list and a sender-signature check that KatiKati cannot satisfy, so the omission is the
fail-closed rule (`Tests/Unit/ThawBridgeTests.swift` asserts it). `perform` returns `false` when Thaw
is missing, and the Settings page shows the install row in that case instead of a dead button.
