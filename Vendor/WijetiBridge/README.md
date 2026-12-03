# KatiKati × Wijeti bridge (contract v1)

Phase 0 of the hand-off. Nothing in this phase changes KatiKati's runtime behaviour: this file
adds models, a codec and a router, and registers no debug switch yet.

## The split

Both apps are ad-hoc signed and unsandboxed, so there is no App Group container, no shared
`UserDefaults` suite and no stable identity for an XPC service. The bridge is two files in a
neutral folder, **one writer each**:

```
~/Library/Application Support/KatiKatiWijetiBridge/
  katikati-state.json   written ONLY by KatiKati, read by Wijeti
  wijeti-state.json     written ONLY by Wijeti, read by KatiKati
```

Two files, not one, because an atomic rename does not prevent a lost update: if KatiKati rewrote
`weather` while Wijeti rewrote `accentHexes` in the same file, one of the two would be silently
dropped. A reader tolerates the other file being absent or stale and never treats it as
authoritative.

Change signals are `DistributedNotificationCenter` names `com.katikati.bridge.changed` and
`com.wijeti.bridge.changed`. Actions travel over the `wijeti://` URL scheme
(`library?category=`, `add-widget?id=`, `wallpaper?path=`) and Wijeti's existing AppleScript
dictionary.

## Rules the models enforce

- **Liveness is never a stored flag.** `BridgePeer` keeps a pid, a bundle id and a timestamp;
  `BridgePeer.status(of:expectedBundleID:isAlive:)` asks the caller whether that pid still belongs
  to that bundle. A `kill -9` therefore reads `.stopped` immediately, and a pid recycled by another
  process is refused because the bundle id no longer matches. The host supplies the real probe:
  `NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == expected`. Keeping the probe
  injected is why this file stays Foundation-only.
- **Wallpaper hand-off is two-phase.** `idle → releasing → released(originalURLsByDisplayUUID) →
  ownedByWijeti`, plus `reclaiming` for the way back. KatiKati captures the user's wallpapers per
  display, restores them, publishes those exact URLs, and only then notifies. Wijeti adopts the
  URLs and must never capture the desktop itself — capturing during a restore would persist a
  KatiKati-painted frame as the user's original wallpaper.
- **One `sharedData` block, redacted once.** Weather, now playing and calendar events live in a
  single ambient block, not one per consumer. The writer stores it already redacted for
  `lockScreen.detail == .busyOnly`: event titles become "Busy" and media titles/artists/albums are
  dropped, while weather and times survive. Redaction happens before the file lands, so a lock
  surface cannot read a name the user asked to hide.
- **An owner always exists.** `BridgeArbitration.owner(of:katiKati:wijeti:wijetiRunning:)` gives
  Wijeti a surface only when KatiKati delegated it, Wijeti claimed it and Wijeti is running. A quit
  or crashed Wijeti falls back to KatiKati, so no surface is ever ownerless. `(delegated: false,
  claimed: true)` is `.conflict` while Wijeti is running (a bug signal where the shell keeps
  painting so the desktop is never blank), and falls back to `.katiKati` once Wijeti stops.
- **Unknown fields survive.** `BridgeFile.write` merges the encoded model over the raw JSON already
  on disk, so a newer peer's keys are not dropped by an older reader.

## Surface ownership

| Surface | Wijeti | KatiKati |
| --- | --- | --- |
| Wallpaper | paints, captures/restores originals, publishes `accentHexes` | restores on delegation, reads accents (falls back to sampling the desktop image) |
| Desktop widgets | both runtimes: Übersicht JSX and ported native SwiftUI boxes | suspends coordinator and panels, keeps saved data for rollback |
| Lock screen | `screenSaverWindow` overlay, cards, console guard | stops its music and calendar cards |
| Display & appearance | themes, material/glass tokens, gamma, appearance presets | DDC/CI brightness and volume, Night Shift, True Tone, dock/notch layout, tiling |

**DDC/CI is KatiKati-only.** Two processes writing I2C commands to one monitor drop packets and
flicker the panel. Wijeti never touches DDC.

## Canonical source

`Vendor/WijetiBridge/WijetiBridge.swift` is a verbatim copy of Wijeti's
`Sources/WijetiCore/WijetiBridge.swift`. Wijeti's copy is canonical; compare them with
`shasum -a 256` before every change. It is one file on purpose: `project.pbxproj` entries are
hand-appended and a multi-file vendor package would blow the diff budget.

## Deferred to Phase 2

`DOCK_SURFACES_DELEGATED` is deliberately **not** registered here. `Scripts/check_debug_switches.py`
rule 3 fails any registered switch that no `DebugSwitch.<case>` reference reads, so the switch ships
in Phase 2 together with the lazily initialised store that reads it.
