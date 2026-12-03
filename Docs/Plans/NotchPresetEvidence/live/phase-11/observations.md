# Phase 11 live observations — 2026-12-02

Signed Debug build (`Scripts/build_and_run.sh --verify`, exit 0, signing identity matched the
Accessibility grant). macOS 27.2.1, built-in 1710×1112 pt plus the LG 2560×1440 pt at 2×. The stored
notch window at capture time was the Spacious preset: 820×292 pt at x=445, y=0, layer 27. No pointer
synthetic input was used; pages were reached with `katikati://run/notchTools` / `notchPageNext` /
`notchPagePrevious` through `open -a`, and the expanded panel was pinned with
`launchctl setenv DOCK_NOTCH_STAY_OPEN 1` before launch (unset afterwards).

## Storage (11.1–11.2)

| Capture | What it shows |
| --- | --- |
| `storage-capacity.png` | Startup volume "Macintosh HD", 89 %, orange proportional bar, `Used 217.93 GB` / `Available 27.17 GB`, "Mounted Volumes — No Other Volumes", and the scan card with **Scan**, **Review in Side Deck**, Largest Files / Developer empty states. |
| `storage-mounted-volume.png` | The same page after `hdiutil attach` of a 60 MB read-only fixture image: "Mounted Volumes 1" with `Phase11 Test`, its small bar and `62 MB` available, without leaving the page. `hdiutil detach` returned the card to "No Other Volumes" (`storage-scan-complete.png` frame was taken after the detach). |
| `storage-scan-complete.png` | After one explicit scan: **Scan Complete**, `mapping.txt 57.5 MB` and `KatiKati-0.18.0-beta.2.dmg 51.2 MB` under Largest Files, `.gradle 3.69 GB` and `Caches 3.65 GB` under Developer, plus the `Allow Full Disk Access` route because this build has no FDA. |

### Scan started only on the explicit action

`log show --predicate 'subsystem == "com.katikati.app" AND category == "storage"' --last 20m` over the
whole session returned exactly:

```
2026-12-03 01:09:01.081 Df KatiKati[33966:27b366] [com.katikati.app:storage] storage.scan.started
2026-12-03 01:09:15.151 Df KatiKati[33966:27b366] [com.katikati.app:storage] storage.scan.finished
```

The Storage page had been shown four times earlier in that window (01:04–01:06) with no log lines.
The single pair above belongs to a launch that set the capture lever `DOCK_STORAGE_SCAN=1`, which
calls the page's own Scan action one second after it appears; nothing else ever starts a scan.

### Not verified live

- **Cancel → restart** and **notch + Side Deck scanning at once**: both need a pointer press or the
  Side Deck window opened by hand; no synthetic input was used. `StorageScanRunGateTests` and
  `StorageScanService`'s owner/token checks cover the rules (refused second run, owner-only cancel,
  stale callbacks dropped, partial list kept).
- **Compact width** (the `ViewThatFits` fallback): the connected display ran the 820×292 Spacious
  preset; reaching a 480 pt Classic window requires changing the stored preset, which this pass did
  not do. The fallback triggers below 528 pt of content width by construction (220 pt volumes column
  + 8 pt gap + 300 pt scan minimum).
- **LG display**: its notch window stays collapsed unless the pointer is on that display; the LG
  window list showed `820×30` at y=-1440 with no pointer there.
- **Legacy `order|hidden` / pin 0/1 values**: covered by `NotchLayoutTests`/`NotchGestureTests`
  migration cases rather than by writing the owner's preferences.

## Downloads & Torrents (11.3)

| Capture | What it shows |
| --- | --- |
| `downloads-empty.png` | The page with the local queue empty: Downloads/Torrents segmented views, `0 Active`, the paste field with its clipboard button, the disabled **Download** button and "No Active Transfers". |

### Not verified live

- **Add / pause / resume / retry / reveal with a local HTTP fixture and a legal torrent fixture**: every
  step needs typed or clicked input into the page, which this pass does not synthesize. The same
  behaviour is covered by `DownloadManagerTests` (including the new same-row `retry(id:)` case with
  `FakeTorrentEngine`) and by `DownloadsPageModelTests` for the per-source capability matrix,
  indeterminate progress and the active summary.
- **Torrents view contents, the resolver hand-off, and the "aria2 isn't installed" inline message**:
  the engine is installed on this Mac and the tab needs a press to switch.
- **Compact width** as above.

## Compact and transfer follow-up — 2026-12-03

The signed Classic notch on the built-in display settled at 480 × 190 pt. In the previous compact layout, Scan and Review were below the fold. The revised layout keeps the scan action, status and Review above the scrolling capacity and volume cards. The downloads page fit its tabs and link entry at the same width.

![Compact storage controls during the scan](compact-storage-controls.png)

![Compact Downloads page showing an empty queue](compact-downloads.png)

The signed app ran with launch-only fixture settings and the registered Storage scan lever. Opening Storage, advancing to Downloads and returning to Storage logged `started → cancelled → started` in the same process. This demonstrates cancellation and restart on page transitions. The owner-only and stale-callback cases also passed the scan-run tests.

The installed aria2 handled a generated private, trackerless torrent through the shared queue in a temporary directory. The test rejected malformed metainfo, retried on the same row with the corrected fixture, restored the paused transfer after engine restart, exercised Resume and removed the fixture row. The focused run executed 49 tests, with 2 public-network tests skipped and 0 failures. The loopback HTTP transfer test passed in the same run.

Still open for signed interactive acceptance are the file picker, manual Pause/Resume/Retry/Reveal presses, the missing-engine presentation and a compact expanded LG capture. The LG was connected and its resting Classic frame measured 480 × 30 pt. The native GUI tool exposed the Dock only, so no notch buttons were driven through it. The fixture launch was stopped and the normal build relaunched.
