# Phase 3 live display check · 2026-12-02

Signed KatiKati Debug build. Temporary launch arguments selected each preset, used a floating pill on external displays, and kept the dashboard open for capture. The app returned to its normal launch settings afterward. These are idle Home captures from the app. No sample data was loaded.

| Preset | Built-in Retina, collapsed → expanded | LG HDR 4K, collapsed → expanded |
| --- | --- | --- |
| Workspace | 342 × 38 → 720 × 254 pt · top 0 pt | 185 × 30 → 720 × 254 pt · top 38 pt from display edge |
| Spacious | 340 × 38 → 820 × 292 pt · top 0 pt | 185 × 30 → 820 × 292 pt · top 38 pt from display edge |
| Lintel | 340 × 38 → 536 × 198 pt · top 0 pt | 185 × 30 → 536 × 198 pt · top 38 pt from display edge |

The built-in display was 1710 × 1112 pt with a 37.5 pt camera safe area. The LG was 2560 × 1440 pt at 2× with zero camera safe area. Each preset kept the same CGWindow ID and top coordinate across expansion on both displays. The LG offset reflects the app's menu-bar clearance plus the 8 pt gap. The screenshots are cropped to the window. Top offsets come from the window measurements.

The first live pass exposed missing Spacious telemetry and Lintel's narrow timer hiding the standard controls. The follow-up retained the existing telemetry feed only while the widget is mounted, displayed unavailable samples as a dash, and widened Lintel's timer slot. The repeat captures show actual battery, CPU and memory readings in Spacious and the Start and Reset controls in Lintel. One early Spacious capture clipped the right and bottom edges even though the window frame had reached its target. The repeat settled correctly. Keep transition timing and reversal open.

## Workspace

![Workspace on the LG](workspace-lg.png)
![Workspace at the built-in camera cutout](workspace-built-in.png)

## Spacious

![Spacious on the LG](spacious-lg.png)
![Spacious at the built-in camera cutout](spacious-built-in.png)

## Lintel

![Lintel on the LG](lintel-lg.png)
![Lintel at the built-in camera cutout](lintel-built-in.png)

The playback, drag-to-shelf, physical hot-plug, menu-bar autohide, placement comparison, Dock menu action, rapid reversal, and accessibility acceptance checks remain open. Geometry fixtures cover rotated and offset screens, the 8 pt gap, the reserved bottom work area, and the Auto-Hide and HUD Only visibility rules.
