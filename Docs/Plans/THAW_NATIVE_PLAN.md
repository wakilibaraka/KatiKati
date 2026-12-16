# Native hidden menu bar items (TH-6)

Replaces the external Thaw dependency from TH-3b. Written 2026-12-16 on `codex/modular-notch`.
Supersedes the "keep Thaw external for actual hiding" part of `THAW_ITEM_ENGINE_DECISION.md`.

## Probe (this Mac, macOS 27.2.1)

Reference: `/tmp/Thaw-ref` (`thaw-app/Thaw`, `--depth 1`, outside the repo, never committed).
Thaw 3 targets macOS 27 and links `PlatformRuntimeKit`, several helper processes and XPC services.
Porting it whole is the same scope problem the earlier decision recorded. Thaw's macOS 27 code
still moves items through Accessibility, and its identity rule is bundle identifier plus item name
(`autosaveName` and the accessibility title, identifier, description, value).

A throwaway probe (`/tmp/kk-probe`, not committed) ran with Accessibility granted to the terminal:

- `AXExtrasMenuBar` on each non-Apple running app lists its status items with position and size
  (11 items found: Notion, Leaf, Mail notifier, ClipRelay, Vorssaint, Wijeti, Easydict, Status Trio,
  Glance, Minimo, KatiKati).
- `AXUIElementSetAttributeValue(kAXPositionAttribute)` returns `-25200` (`failure`) on macOS 27
  **and still moves the item**: the read-back position equals the target.
- Moving an item to `x - 3000` hides it from the bar; setting the saved origin back restores it.

## Chosen method

Native Accessibility moving, as the probe proved:

- `Core/Support/MenuBarHiddenPlan.swift` holds the pure model: identity, the stored hidden set,
  the hide/reveal plan, and the rule that `com.apple.*` items and KatiKati's own item are never
  hidden.
- `Platform/MenuBar/MenuBarItemEngine.swift` walks each third-party app's `AXExtrasMenuBar`, hides a
  chosen item by moving it 2000 pt left of the leftmost display, and reveals it by putting the saved
  origin back. Success is the read-back position, not the AX return code.
- The saved origin is written to the store before the item moves. A reveal or a KatiKati restart
  reads it back, so a hidden item is never left off the bar without a way home.
- Triggers are events only: toggle press, app launch or quit, display change and wake. No timers,
  no polling, no global input monitor.
- Without Accessibility the engine fails closed: the planner returns no hide and no reveal actions,
  the engine moves nothing, and the page shows the grant row.

## Limits

- Apple's own items and KatiKati's own status item cannot be hidden.
- An item whose app changes its own accessibility title between sessions can lose its place; the
  user selects it again.
- A hidden item is moved back when its app quits, so no item is ever left lost off the bar.

## Checks (2026-12-16)

- Probe on this Mac: Notion's status item moved from x=1755 to x=-1245 (off the bar) and back
to x=1755 when the saved origin was set again.
- `MenuBarHiddenPlanTests` (13 tests) covers hide, reveal, restore after a restart, saved-origin
  round trip, Apple and KatiKati items never hidden, and the no-Accessibility fail-closed plan.
  The related menu bar suites pass, and the full `Scripts/build_and_run.sh --test` and
  `--check-signing` are re-run on the final tip.
- App live check (`Scripts/live_check_native_hidden.py`): the dev build is not granted Accessibility
  on this machine (`AXIsProcessTrusted()` is NO inside the app, at `build/` and at `/Applications`),
  so the **Hidden items** card showed the **Open Accessibility Settings…** row and moved nothing.
  That is the fail-closed path, observed live. The hide and reveal steps of the script still need
  one run after Accessibility is granted to the app.
