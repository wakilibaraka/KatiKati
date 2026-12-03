# Phase 9.1 day progress — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0, signing identity matched the
Accessibility grant). The FunNotch skin is the stored preset, so the frame is the surface the owner
actually runs.

**Procedure (no synthetic input).** `DOCK_NOTCH_STAY_OPEN=1` pinned the panel, the app was relaunched,
`katikati://run/notchTools` opened it, and `katikati://run/notchPagePrevious` was sent step by step,
capturing each step until the home page appeared (the fourth step, as before). Window id from the
layer-27 list, `screencapture -x -o -l <id>`.

**Observed** in `day-progress-funnotch.png` (03:58 local): the calendar card on the home page now ends
with a `Day` row — a blue 12 %-filled bar and `12%` at its trailing edge, above the card's bottom.
12 % of a 24-hour day is 02:52–03:00, matching the clock at capture time, so the bar is reading the real
day interval rather than a fixed value. The compact music card above it still shows the live track and
the real remaining time.

**Also wired, not in this frame:** the Spacious/native calendar panel (`NotchCalendarPanel`) draws the
same row with a `left` label and remaining `h:mm` when the selected date is today. That panel is not the
running preset, so it was not captured.

**Not captured:** the row's minute refresh (the capture is a single moment), Reduce Motion (no animation
is used), and VoiceOver reading the row's accessibility value (`Day`, `12%`) — the modifier is present
but was not exercised.
