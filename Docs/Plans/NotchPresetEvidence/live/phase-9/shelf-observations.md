# Phase 9.2 shelf trays — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0, signing identity matched the
Accessibility grant), FunNotch skin (the stored preset).

**Procedure.** `DOCK_NOTCH_STAY_OPEN=1` was set before launch, the app relaunched, the panel opened with
`katikati://run/notchTools`, then `katikati://run/notchPagePrevious` three times to reach the shelf page.
No pointer or keyboard input was synthesized. Screenshot via the layer-27 window id.

**Fixture state.** The shelf was empty, so three real files were placed in `/tmp/kk-shelf` (a PNG copied
from the system desktop picture, a `.txt` and a `.zip`) and written through the shelf's own persisted
format (`shelfItemsV2`, `ShelfItem` JSON) so the view could be seen with items. The preference was
deleted afterwards to restore the empty shelf; the files were only read for their names and icons.

**Observed** in `shelf-trays.png`: the shelf page now shows tray headers with counts — `Images 1` with
`cover.png`, `Documents 1` with `notes.txt`, and the `Archives` tray starting below the fold (the tray
area scrolls). Items keep their existing pills, pins, remove buttons, selection and the Quick Look /
Share / AirDrop / Zip / Resize / Convert / PDF actions.

**Not observed:** a tray with a pinned item (no pins were seeded), the single-kind fallback (with one
kind only the original single row is drawn), and scrolling to the archives tray, which needs input this
session cannot synthesize.
