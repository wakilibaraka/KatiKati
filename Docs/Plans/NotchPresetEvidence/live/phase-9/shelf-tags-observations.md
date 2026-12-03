# Phase 9.2 shelf tags — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0; the signing identity still matched
the Accessibility grant), FunNotch skin (the stored preset).

**Procedure.** Two real files were written to `/tmp/kk-tags` and seeded through the app's own persisted
formats: two `ShelfItem` values under `shelfItemsV2`, and a `ShelfTagLibrary` under
`com.katikati.shelf.tags` with the tags `Work` (on both items) and `Later` (on `one.txt`). Both keys were
absent before the run. `DOCK_NOTCH_STAY_OPEN=1` was set before launch, the app relaunched, the panel
opened with `katikati://run/notchTools`, then `katikati://run/notchPagePrevious` three times to reach the
shelf page. No pointer or keyboard input was synthesized. Screenshot via the layer-27 window id.

**Observed** in `shelf-tags.png`: the tag names draw under each item's filename in the accent colour —
`Work` under `cover.heic`, `Work · Later` under `one.txt` — below the existing Images/Documents tray
headers, and the tray header now carries the tag filter control (a tag glyph with a menu chevron) next to
the clear and add buttons. Pins and every existing action are unchanged.

**Not observed:** creating a tag (`New Tag…`), toggling a tag from the item context menu, and filtering
the tray to one tag all need a click, so they were not exercised live; the storage, assignment, filter,
cap, pruning and persistence rules behind them are covered by `ShelfTagsTests`.

**Restored afterwards:** `com.katikati.shelf.tags` and `shelfItemsV2` deleted (both absent before), the
temp folder removed, and `DOCK_NOTCH_STAY_OPEN` unset.
