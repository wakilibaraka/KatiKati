# NP livecheck observations

Date: 2026-12-21. Built app: `build/DerivedData/Build/Products/Debug/KatiKati.app` (debug, local identity).
Display: built-in Retina 1710×1112 pt (notch row at y=0). Liquid preset checked live via
`com.katikati.liveIsland.notchSkin = liquid`.

## Expanded Liquid pages

- `home.png`: Home Music card with 88 pt artwork, title, chapter/time, 10 s skip controls and calendar card.
  All controls fit; no purple rim tint.
- `smart-home.png`, `shelf.png`, `tools.png`, `keep-awake.png`: clean cards and full labels. Tools cards have
  equal height and the System title is complete.
- `peripherals.png`: after widening the hero card to 196 pt, `MacBook Air Speakers` is complete and both cards
  have equal height.
- `ai.png`: after setting the provider menu to `.controlSize(.small)`, the `All` picker matches the compact
  segmented bar height; empty state is centered.

Home, Smart Home, Shelf, Tools and Keep Awake were captured before the final rest and tail follow-ups. AI,
Peripherals, Music and rest were checked again on the final build.

## Resting wings, rim and collapse

- `rest.png`: default anchors now appear because `LiquidNotchShellView` retains `NotchRestFeed` while resting.
  The final wing fix removes inner horizontal padding, adds a small text scale floor, and uses 64 pt ears matched
  in the hover geometry. Storage reads `24G`, battery reads `42%` (charging); both are complete with no ellipsis
  or clipping. The rim is the neutral dark hairline with no purple glow.
- `close-transition.png`: pointer moved away with stay-open unset. The expanded 600×232 window collapsed to the
  352×54 rest window; the capture shows the expanded page, then the rest pill without a central black tail. The
  collapse fix snaps the card fields to zero so the shrinking card no longer leaves a tongue under the capsule.

## Not checked

- Camera Mirror page, detail modals, Settings and skin switching.
- External display behavior.
- Active media/call/AI/Smart Home/download resting wings on the final build (previous NR-5 livecheck found music
  resting wing falls back to the note glyph when the title does not fit; fit ladder was not changed here).
- Wing click/hover actions.

Temporary livecheck defaults (`com.katikati.liveIsland.notchSkin`, `DOCK_NOTCH_STAY_OPEN` in app defaults and
launchctl) were removed before the focused test. Uncommitted working-tree changes keep the pre-existing WIP.
