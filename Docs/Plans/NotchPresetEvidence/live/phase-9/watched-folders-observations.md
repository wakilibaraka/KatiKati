# Phase 9.2 watched folders — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0; the signing identity still matched
the Accessibility grant), FunNotch skin (the stored preset).

**Procedure.** A real empty folder `/tmp/kk-watch-folder` was created and written into the app's own
persisted format: a JSON-encoded `[ShelfWatchFolder]` array (`id`, `path`, `addedAt` in seconds since
2001) under `com.katikati.shelf.watchFolders` via `defaults write … -data`. `DOCK_NOTCH_STAY_OPEN=1` was
set before launch, the app relaunched, the panel opened with `katikati://run/notchTools`, then
`katikati://run/notchPagePrevious` three times to reach the shelf page. Files were then created in the
folder with the shell — no pointer, keyboard or drag input was synthesized. Screenshot via the layer-27
window id.

**One real failure found and fixed.** The first seed used an id containing non-hex characters
(`…B0L9`); `UUID` decoding rejected the whole array, so the service armed zero folders and nothing was
adopted. Reseeding with a valid UUID made adoption work immediately. Related to that, the service's
start call was originally inside `startNormalLaunch`'s `if !location.isTransient` block, which a
DerivedData (transient) launch skips; it now runs before that block, so watched folders work in a
development launch too. Both were found by this live pass, not by the unit tests.

**Observed** in `watched-folders.png`: two files created only in the watched folder appear on the shelf
without any drop — `Images 1` with `watched-shot.heic` and `Documents 1` with `scan-note.txt`, count
chip `2`, in adoption order (newest first) with the normal pills and actions. The preference dump after
the run (`shelfItemsV2`) listed both `/tmp/kk-watch-folder/...` paths, so the adoption went through the
shelf's real `stash` path, storage mode and ordering included. The first capture, with only
`scan-note.txt` present, showed the single-kind fallback row, which is the shipped 9.2 behaviour.

**Not observed:** the settings card's `Add Folder…` panel and Remove button (that needs a click), the
six-folder cap live (covered by `ShelfWatchFoldersTests`), and watching a TCC-protected folder such as
`~/Downloads` (no permission prompt was triggered, since the temp folder needs none).

**Restored afterwards:** `com.katikati.shelf.watchFolders` and `shelfItemsV2` deleted (both were absent
before the run; `com.katikati.shelf.introSeen` was already set and was left alone), the temp folder
removed and `DOCK_NOTCH_STAY_OPEN` unset.
