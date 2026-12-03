# Phase 8.4 fixture matrix — live observation, 2026-12-03

Signed Debug build from `Scripts/build_and_run.sh --verify` (exit 0, signing identity matched the
Accessibility grant), relaunched as PID 80803. The fixture matrix itself is Core test logic: it adds no
new view, so there is no new frame to capture. What was tried and what was seen:

1. `printf 'Phase 8.4 matrix fixture — clipboard toast' | pbcopy` after turning the clipboard toast
   preference on (`com.katikati.clipboard.notchToast = YES`, deleted again afterwards), with the
   default `automatic` route so the notch is the event surface. Screenshots at +0.4 s and +1.6 s show
   the live app and menu bar but **no toast and no notch expansion**, so the event-surface frame was
   not obtained. The clipboard toasts are opt-in and this session's clipboard monitor did not surface
   the copy; the cause was not isolated further in this pass.
2. Full-screen captures of the running signed app are otherwise available but prove only that the
   build runs, not the matrix.

## What is verified instead

- `LiveEventMatrixTests`: all 8 fixture cases pass through the shipped `LiveEventDetector` →
  `LiveSurfaceRouting` → `LiveEventDispatcher` path, plus a self-check that a deliberately wrong
  expectation is reported as a failure (so a green run is meaningful) and that the named capability
  gaps stay named.
- The matrix covers: track change (detected once, repeat swallowed inside the cooldown, delivered
  after it), timer finishing ahead of a simultaneous focus phase change, independent focus
  phase/cycle events, countdown "today" fired once, clipboard on the explicit Both route, clipboard
  falling back to the opt-in OS banner when no surface is usable, events routed off without burning
  the cooldown, and a download landing on the dock when the notch is absent.

## Still gated, named in the matrix

Volume and brightness (HUD, not `LiveEvent`s), mirrored-notification reply capability (no adapter),
toast action lifetime (no acknowledge/expire API), and per-event accessibility announcement /
pointer pass-through (asserted once for the toast panel, not per kind).
