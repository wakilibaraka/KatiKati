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
- Triggers are events only: toggle press, app launch or quit, display change and wake. No timers,
  no polling, no global input monitor.
- Without Accessibility the engine fails closed: it moves nothing and the page shows the grant row.

## Limits

- Apple's own items and KatiKati's own status item cannot be hidden.
- An item whose app changes its own accessibility title between sessions can lose its place; the
  user selects it again.
- A hidden item is moved back when its app quits, so no item is ever left lost off the bar.
