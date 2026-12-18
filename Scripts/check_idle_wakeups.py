#!/usr/bin/env python3
"""
Static idle-wakeup budget gate for modular notch views and host controller.

Guards the idle-CPU wins from the notch quietening work so new pages, cards,
or HUDs cannot silently reintroduce standing periodic timers, unpaused
TimelineViews, un-invalidated CADisplayLinks, or unpaired global monitors.

Escape hatch: add a file-level comment `// IDLE-WAKEUP: ALLOW_<RULE>` with a
short rationale when an audited exception is intentional.
"""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
TARGETS = [
    ROOT / "App" / "Scenes" / "Notch",
    ROOT / "App" / "Entry" / "NotchPanelController.swift",
]

# Audited, explicitly lifecycle-gated sites with documented teardown.
ALLOW_REPEATING_TIMER = {
    # Opt-in sports feed timer, invalidated when disabled.
    "App/Scenes/Notch/Island/IslandPresets.swift",
    # Multi-display followActiveDisplay pointer screen tracker, invalidated on disable/single-display.
    "App/Entry/NotchPanelController.swift",
}
ALLOW_UNCONDITIONAL_FAST_TIMELINE = {
    # Mounted only for active elapsed/remaining badges (not .fixed).
    "App/Scenes/Notch/Island/IslandPrimitives.swift",
}
ALLOW_ANIMATION_PAUSED_FALSE = {
    # Gated by `if animates` (isAnimating && !reduceMotion) on the surrounding branch.
    "App/Scenes/Notch/FunNotch/FunNotchPixelWeather.swift",
}

RE_TIMER_PUBLISH = re.compile(r"\bTimer\.publish\s*\(")
RE_REPEATING_TIMER = re.compile(
    r"\bTimer(?:\.scheduledTimer)?\s*\([^)]*\brepeats\s*:\s*true"
)
RE_FAST_PERIODIC_TIMELINE = re.compile(
    r"TimelineView\s*\(\s*\.periodic\s*\([^)]*\bby\s*:\s*(0?\.\d+|1(?:\.0+)?)\s*\)"
)
RE_ANIMATION_PAUSED_FALSE = re.compile(
    r"TimelineView\s*\(\s*\.animation\s*\([^)]*\bpaused\s*:\s*false\b"
)
RE_CVDISPLAYLINK = re.compile(r"\bCVDisplayLink\b")
RE_CADISPLAYLINK = re.compile(r"\bCADisplayLink\b")
RE_GLOBAL_MONITOR = re.compile(r"\bNSEvent\.addGlobalMonitorForEvents\b")
RE_REMOVE_MONITOR = re.compile(r"\bNSEvent\.removeMonitor\b")
RE_REPEAT_FOREVER = re.compile(r"\.repeatForever\s*\(")
RE_ALLOW_TAG = re.compile(r"//\s*IDLE-WAKEUP:\s*ALLOW_([A-Z0-9_]+)")

CLOSED_NOTCH_FILES = {
    "App/Scenes/Notch/NotchDockChips.swift",
    "App/Scenes/Notch/NotchWideBarView.swift",
    "App/Scenes/Notch/FunNotch/FunNotchEarStrip.swift",
}


def iter_swift_files():
    for target in TARGETS:
        if target.is_file():
            yield target
        elif target.is_dir():
            for path in sorted(target.rglob("*.swift")):
                yield path


def strip_comments(line: str) -> str:
    idx = line.find("//")
    return line[:idx] if idx != -1 else line


def main() -> int:
    violations: list[str] = []
    files_checked = 0

    for path in iter_swift_files():
        files_checked += 1
        rel = path.relative_to(ROOT).as_posix()
        text = path.read_text(encoding="utf-8")
        tags = set(RE_ALLOW_TAG.findall(text))
        code_lines = [strip_comments(l) for l in text.splitlines()]
        code = "\n".join(code_lines)

        if "TIMER_PUBLISH" not in tags and RE_TIMER_PUBLISH.search(code):
            violations.append(
                f"[Rule 1] {rel}: Timer.publish is forbidden in notch code — use demand-gated TimelineView or event-driven updates"
            )

        if (
            "REPEATING_TIMER" not in tags
            and rel not in ALLOW_REPEATING_TIMER
            and RE_REPEATING_TIMER.search(code)
        ):
            violations.append(
                f"[Rule 2] {rel}: repeating Timer found without allowlist or // IDLE-WAKEUP: ALLOW_REPEATING_TIMER"
            )

        if (
            "FAST_TIMELINE" not in tags
            and rel not in ALLOW_UNCONDITIONAL_FAST_TIMELINE
            and RE_FAST_PERIODIC_TIMELINE.search(code)
        ):
            violations.append(
                f"[Rule 3] {rel}: unconditional <=1s TimelineView(.periodic) found — back off when paused/idle (e.g. isPlaying ? 1 : 3600)"
            )

        if (
            "ANIMATION_PAUSED_FALSE" not in tags
            and rel not in ALLOW_ANIMATION_PAUSED_FALSE
            and RE_ANIMATION_PAUSED_FALSE.search(code)
        ):
            violations.append(
                f"[Rule 4] {rel}: TimelineView(.animation(..., paused: false)) must bind `paused:` to live activity state"
            )

        if "CVDISPLAYLINK" not in tags and RE_CVDISPLAYLINK.search(code):
            violations.append(
                f"[Rule 5] {rel}: legacy CVDisplayLink is forbidden — use paused/invalidated CADisplayLink"
            )

        if "CADISPLAYLINK" not in tags and RE_CADISPLAYLINK.search(code):
            if "invalidate()" not in code and "isPaused = true" not in code:
                violations.append(
                    f"[Rule 6] {rel}: CADisplayLink must pause (`isPaused = true`) or `invalidate()` when settled"
                )

        if "GLOBAL_MONITOR" not in tags and RE_GLOBAL_MONITOR.search(code):
            if not RE_REMOVE_MONITOR.search(code):
                violations.append(
                    f"[Rule 7] {rel}: NSEvent.addGlobalMonitorForEvents must pair with NSEvent.removeMonitor"
                )

        if (
            rel in CLOSED_NOTCH_FILES
            and "REPEAT_FOREVER" not in tags
            and RE_REPEAT_FOREVER.search(code)
        ):
            violations.append(
                f"[Rule 8] {rel}: .repeatForever animation forbidden in always-mounted closed-notch view"
            )

    if violations:
        for v in violations:
            print(v)
        print(f"check_idle_wakeups.py: {len(violations)} violation(s) across {files_checked} file(s)")
        return 1

    print(f"check_idle_wakeups.py: all rules passed ✓ ({files_checked} notch files checked)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
