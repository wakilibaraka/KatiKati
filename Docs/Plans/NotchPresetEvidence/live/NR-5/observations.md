# NR-5 livecheck observations

Date: 2026-12-20. Built app: `build/DerivedData/Build/Products/Debug/KatiKati.app` (debug, signed with local identity).
Displays: built-in Retina 1710×1112 pt (notch row at y=0); external LG HDR 4K 2304×1296 pt above it (CG y=-1296).

## Resting wings (`01`–`05`)

Captured on the built-in display with a temporary home (`CFFIXED_USER_HOME=/tmp/nr5home`) so the real Codex
session did not produce an AI claim. Chrome media was paused for the captures. Zoom was a temporary fake
bundle (`/tmp/NR5Zoom.app`, bundle id `us.zoom.xos`). AI was a temporary Claude JSONL session file. Music was
a real `~/Music` track (`Kirk Franklin - Love Theory (cover) [Q8BOSBu1eLI]`) played in Music.app.

- `01-default-storage-battery.png`: left Storage `53.24 GB`, right Battery `24%`. Zero clipping.
- `02-zoom-battery.png`: left Zoom video icon + `Zoom`, right Battery `17%` (red). Zero clipping.
- `03-ai-battery.png`: left sparkle + `Claude`, right Battery `17%`. Zero clipping.
- `04-zoom-ai.png`: left Zoom, right sparkle + `Claude`. Zero clipping.
- `05-music-battery.png`: left music-note glyph only (the track title did not fit), right Battery `12%`.
  Zero clipping.

## Settings and FunNotch skin switch

The Settings window opened on the external LG display (`DOCK_OPEN_SETTINGS=notch`). AX press on the `FunNotch`
skin button selected FunNotch live without a restart. The notch window changed from Full Notch `340×38` at
`(685,0)` to FunNotch `352×46` at `(679,0)`. The app stayed alive through the skin change.

## Below-notch toasts

The app's live-event sink routed clipboard and event toasts to the external LG display. Shortcut confirmations
used the screen under the pointer, so `11` was captured on the built-in display.

- `07-toast-clipboard-external.png`: clipboard toast window `(640,-1262,420,49)` below the external notch strip.
  Shows `Copied · 25 ch`, detail `NR-5 clipboard toast test`, and the `Paste Plain` button. The resting wings
  stayed intact behind/above the toast.
- `08-toast-long-german-external.png`: 160-character German preview. Title 1 line, detail 2 lines (3 total),
  tail ellipsis at the 3-line cap; the 420 pt plate expanded to fit. No clipped glyphs.
- `09-toast-long-russian-external.png`: 160-character Russian preview. Title 1 line, detail 2 lines (3 total),
  tail ellipsis at the 3-line cap; plate expanded. No clipped glyphs.
- `10-toast-hover-pause-external.png`: pointer moved into the toast (`onHover` fired). The toast window
  `(663,-1262,374,49)` was still present after 4.2 s, longer than the 3.0 s lifetime. A synthetic click on the
  toast center removed the window within 0.6 s (click-dismiss verified).
- `11-toast-shortcut-builtin.png`: `Smart Home: All Off` confirmation on the built-in display at
  `(757,42,196,38)`, directly below the 38 pt notch row (4 pt gap). Resting wings remained visible.

## Not verified / limitations

- **FunNotch Smart Home closed-pill live toggle**: not verified. `katikati://run/smart-home-scene-cozy` was sent
  and the closed-pill default was toggled on and off externally, but no Smart Home pill appeared in the FunNotch
  ear strip in either state. No active Smart Home claim was observed, so the visual toggle result is unknown.
- **`Open Details` action button**: not triggered. Only the clipboard `Paste Plain` button was observed.
- **`Paste Plain` button click**: not clicked. The center-click dismiss was verified; the action itself was not.
- **Built-in vs external**: `07`–`10` were captured on the external LG display, not built-in, because live-event
  toasts were routed there in this two-display setup. `11` was captured on built-in.
- Temporary prefs and files were restored after the check: global skin `boring`, display override removed,
  clipboard toast keys removed, closed-pill key removed, `/tmp/nr5home` and `/tmp/NR5Zoom.app` removed, Music
  paused, Chrome media resumed, KatiKati relaunched from `/Applications/KatiKati.app`.
