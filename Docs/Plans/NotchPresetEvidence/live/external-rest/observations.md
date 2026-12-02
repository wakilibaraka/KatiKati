# LG attached-notch live check

A locally signed build used a process-local Attached override on the LG HDR 4K. The normal display preferences were preserved. Window Server reported the actual menu-bar window at y = −1440 pt, with a height of 30 pt.

| State | LG frame in screen coordinates |
| --- | --- |
| Resting | (885, −1440), 185 × 30 pt |
| Click expanded | (568, −1440), 820 × 292 pt |
| After pointer leave | (885, −1440), 185 × 30 pt |

The resting frame occupied the same vertical band as Window Server’s menu bar. Click expanded downward from the existing anchor, then pointer leave returned to the original frame. The runtime feed showed live activity during the check. The crop excludes the status text and shows the leading curve only.

![Leading edge of the attached LG notch](lg-attached-corner.png)

A zero-height menu strip was exercised by geometry tests. That case, the expanded transition frame-by-frame, and physical display reconnection still need live evidence.
