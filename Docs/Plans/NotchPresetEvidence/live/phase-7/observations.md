# Phase 7.3 player variants — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0, signing identity matched the
Accessibility grant). Spacious preset, expanded panel 820×292 at x=445, y=0, reached with the
registered `DOCK_NOTCH_STAY_OPEN` pin plus `katikati://run/notchTools` and four
`notchPagePrevious` calls through `open -a`. Nothing was clicked or typed.

A real track was playing during the captures: a browser player reporting
"The Ones Where Monica and Chandler Are Just Friends | Friends", 17:55 long. The cover, title,
artist, progress and transport in the frames are that live state, not a fixture.

| Frame | Variant (stored `com.katikati.player.variant`) | What changed on screen |
| --- | --- | --- |
| `player-standard.png` | unset (Standard) | Shipped card: rounded-square cover. |
| `player-vinyl.png` | `vinyl` | The same cover drawn as a record: circular, with groove rings and the centre hole, rotating only while the track plays. |
| `player-cover-shelf.png` | `coverShelf` | The real cover now sits behind the whole card, blurred and dimmed, and bleeds past the card edge; text and transport stay legible. |

In all three, the compact artist line carries the live remaining time (`Friends · 16:48` /
`16:34`), which is the stat the home overview can show. The variant was switched by writing the
preference and relaunching, not through the new menu.

## Not observed

- The **Player Style menu** and the non-compact stats line (remaining · source · upcoming count) live
  in the full music page, which is reached by pressing the card's expand button. This pass does not
  synthesize input, so the menu was not opened; its options and checkmarks are covered by
  `PlayerPresentationTests` only.
- The **Upcoming** list is drawn from `MusicQueueFetcher`, which reads Music's current playlist or
  Spotify's queue. The track in these captures belongs to a browser player, so the fetcher correctly
  returned nothing and no upcoming entries exist in the frames.
- No cover-art-less track was captured, so the vinyl fallback to `TurntableView` was not seen live.
