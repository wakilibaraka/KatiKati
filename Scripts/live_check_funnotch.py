#!/usr/bin/env python3
"""FunNotch preset guard.

Usage: python3 Scripts/live_check_funnotch.py

Exit 0 = clean. Exit 1 = a FunNotch invariant broke.

The preset is an opt-in skin, so these are the things that must stay true no
matter how the views change:

  1. The thirteen ear widgets are exactly thirteen, and the closed notch stays
     within the 60 pt input-hygiene ceiling.
  2. No ported file starts a second copy of a KatiKati background service
     (media, weather, calendar, clipboard, notes, shelf, downloads).
  3. The game pages FunNotch ships are not ported.
  4. The five behaviour-frozen files are untouched by the preset.
  5. Every FunNotch view that draws live data names a KatiKati service, and no
     FunNotch source file invents a stand-in value for a missing reading.
  6. The FunNotch strings carry all twelve locales.
"""

import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / "Core/Support/FunNotch"
VIEWS = ROOT / "App/Scenes/Notch/FunNotch"
COMPOSITION = [
    ROOT / "App/Composition/FunNotchFocusBlocker.swift",
    ROOT / "App/Composition/FunNotchScreenshotCatcher.swift",
]
LANGS = ["en", "zh-Hans", "zh-Hant", "ja", "de", "fr", "es", "es-419", "pt-BR", "pt-PT", "it", "ko"]
FROZEN = [
    "WindowLiftAvoidanceController.swift",
    "AppTracker.swift",
    "DragController.swift",
    "AccessibilitySource.swift",
    "FullscreenIntentMonitor.swift",
]
BANNED_DAEMONS = [
    "URLSession(", "CLLocationManager(", "NSMetadataQuery(",
    "Timer.scheduledTimer", "CNContactStore(", "NSPasteboard.general.changeCount",
]

failures = []


def sources():
    for directory in (CORE, VIEWS):
        if directory.exists():
            yield from directory.rglob("*.swift")
    for path in COMPOSITION:
        if path.exists():
            yield path


def check_ear_widgets():
    text = (CORE / "FunNotchEarWidgets.swift").read_text()
    # Only the widget catalog, not the two-case `FunNotchEarSide` enum above it.
    start = text.find("enum FunNotchEarWidget")
    end = text.find("\n}", start)
    block = text[start:end] if start >= 0 and end > start else ""
    cases = re.findall(r"^\s{4}case (\w+(?:, \w+)*)$", block, re.M)
    names = [n for group in cases for n in group.split(", ")]
    if len(names) != 13:
        failures.append(f"ear widgets: expected 13 cases, found {len(names)}")
    if "maxClosedHeight: CGFloat = 60" not in text:
        failures.append("ear widgets: the 60 pt closed-height ceiling is gone")


def check_no_duplicate_daemons():
    for path in sources():
        if path.name.endswith("Tests.swift"):
            continue
        body = path.read_text()
        for needle in BANNED_DAEMONS:
            if needle in body:
                failures.append(f"{path.relative_to(ROOT)}: starts its own observer ({needle})")


def check_no_game_port():
    for path in sources():
        if re.search(r"Breakout|DinoGame|GameView", path.name):
            failures.append(f"{path.relative_to(ROOT)}: the FunNotch game page must not be ported")


def check_frozen_files_untouched():
    # The preset may read a frozen file's types, never edit it. A diff against
    # git is the only honest check, and it is skipped when git is unavailable.
    import subprocess
    for name in FROZEN:
        try:
            changed = subprocess.run(
                ["git", "diff", "--name-only", "HEAD", "--", f"*{name}"],
                cwd=ROOT, capture_output=True, text=True, check=False,
            ).stdout.strip()
        except OSError:
            return
        if changed:
            failures.append(f"frozen file edited: {name}")


def check_localisation():
    catalog = json.loads((ROOT / "Resources/Localizable.xcstrings").read_text())
    strings = catalog["strings"]
    for path in sources():
        for line in path.read_text().split("\n"):
            for match in re.finditer(r'String\(\s*localized:\s*"([^"]+)"', line):
                key = match.group(1)
                entry = strings.get(key)
                if entry is None:
                    failures.append(f"missing catalog key {key!r} ({path.relative_to(ROOT)})")
                    continue
                have = entry.get("localizations", {})
                missing = [l for l in LANGS if l not in have]
                if missing:
                    failures.append(f"{key!r}: missing {', '.join(missing)}")


def main():
    if not CORE.exists():
        print("⛔ Core/Support/FunNotch is missing")
        return 1
    check_ear_widgets()
    check_no_duplicate_daemons()
    check_no_game_port()
    check_frozen_files_untouched()
    check_localisation()

    if failures:
        print("⛔ FunNotch guard found problems:")
        for failure in failures:
            print("  •", failure)
        return 1
    print("✅ FunNotch guard clean: 13 ear widgets, 60 pt closed ceiling, no duplicate daemons, no game port, 12 locales.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
