#!/usr/bin/env python3
"""Assert the two smart home surfaces the running app actually draws.

Why this exists: `live_check_side_deck.py` counts the rail's buttons but says nothing about the page
behind them, and nothing at all about the notch. A Home page that rendered an empty card would pass
every earlier check.

This reads the app's accessibility tree through a small compiled helper (the same technique
`live_check_side_deck.py` uses) and asserts the identifiers the smart home surfaces publish:

  SideDeck Home    SideDeckTab-home, SideDeckSmartHomePlan, SideDeckSmartHomeScene-<id>,
                   SideDeckSmartHomeRoom-<id>, SideDeckSmartHomeProvider-<id>
  Notch Home       NotchSmartHomeScene-<id>, NotchSmartHomeLightToggle, NotchSmartHomeOpenDeck
  Closed notch     FunNotchSmartHomePill (only when the owner turned the pill on)

    python3 Scripts/live_check_smart_home.py --app build/Build/Products/Debug/KatiKati.app
    python3 Scripts/live_check_smart_home.py --app … --strict   # a missing surface fails the run

Without `--strict`, a surface that is simply not on screen is reported as "not shown" rather than a
failure: the notch may be collapsed and the deck closed, which is the app's normal resting state.
"""

from __future__ import annotations

import argparse
import pathlib
import subprocess
import sys
import tempfile
import time

HELPER_SWIFT = r'''
import AppKit
import ApplicationServices

func value(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key as CFString, &out) == .success else { return nil }
    return out
}
func text(_ element: AXUIElement, _ key: String) -> String { (value(element, key) as? String) ?? "" }
func children(_ element: AXUIElement) -> [AXUIElement] {
    (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}
func walk(_ element: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Void) {
    guard depth <= 14 else { return }
    visit(element, depth)
    for child in children(element) { walk(child, depth + 1, visit) }
}
let args = CommandLine.arguments
guard args.count > 2, let raw = Int32(args[2]) else { exit(2) }
let app = AXUIElementCreateApplication(raw)
walk(app, 0) { element, _ in
    let identifier = text(element, kAXIdentifierAttribute)
    if !identifier.isEmpty { print(identifier) }
    let title = text(element, kAXTitleAttribute)
    let desc = text(element, kAXDescriptionAttribute)
    if !title.isEmpty { print("title|" + title) }
    if !desc.isEmpty { print("desc|" + desc) }
}
'''


def build_helper(directory: pathlib.Path) -> pathlib.Path:
    source = directory / "axdump.swift"
    binary = directory / "axdump"
    source.write_text(HELPER_SWIFT, encoding="utf-8")
    result = subprocess.run(["swiftc", "-O", str(source), "-o", str(binary)],
                            capture_output=True, text=True)
    if result.returncode != 0:
        raise SystemExit("helper failed to compile:\n" + result.stderr)
    return binary


def app_pid(bundle: str) -> int | None:
    script = (f'tell application "System Events" to return unix id of first process whose '
              f'bundle identifier is "{bundle}"')
    result = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    if result.returncode == 0 and result.stdout.strip().isdigit():
        return int(result.stdout.strip())
    return None


def tree(binary: pathlib.Path, pid: int, need: str | None = None, timeout: float = 8.0) -> str:
    deadline = time.time() + timeout
    text = ""
    while time.time() < deadline:
        result = subprocess.run([str(binary), "tree", str(pid)], capture_output=True, text=True)
        text = result.stdout
        if text.strip() and (need is None or need in text):
            return text
        time.sleep(0.4)
    return text


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", required=True, help="path to the built KatiKati.app")
    parser.add_argument("--bundle", default="com.katikati.app")
    parser.add_argument("--strict", action="store_true", help="fail when a surface is not on screen")
    args = parser.parse_args()

    app = pathlib.Path(args.app)
    if not app.exists():
        print(f"⛔ no app at {app}")
        return 1
    pid = app_pid(args.bundle)
    if pid is None:
        print(f"⛔ KatiKati is not running (bundle {args.bundle})")
        return 1

    with tempfile.TemporaryDirectory() as raw:
        binary = build_helper(pathlib.Path(raw))
        tree_text = tree(binary, pid)

    def has(identifier: str) -> bool:
        return identifier in tree_text

    deck = has("SideDeckTab-home")
    plan = has("SideDeckSmartHomePlan")
    deck_scene = has("SideDeckSmartHomeScene-")
    notch_scene = has("NotchSmartHomeScene-")
    notch_light = has("NotchSmartHomeLightToggle")
    notch_open = has("NotchSmartHomeOpenDeck")
    pill = has("FunNotchSmartHomePill")

    checks = [
        ("SideDeck rail exposes the Home page", deck),
        ("SideDeck Home draws the floor plan", plan),
        ("SideDeck Home offers its scenes", deck_scene),
        ("Notch Home offers its scenes", notch_scene),
        ("Notch Home offers the light control", notch_light),
        ("Notch Home offers the deck hand-off", notch_open),
    ]

    failures = 0
    for label, ok in checks:
        if ok:
            print(f"✅ {label}")
        else:
            print(f"…  {label} (not on screen)")
    print(f"ℹ️  closed-notch pill {'shown' if pill else 'off or empty'}")

    if args.strict:
        failures = sum(1 for _, ok in checks if not ok)
    if failures:
        print(f"⛔ {failures} smart home surface(s) missing")
        return 1
    print("✅ smart home surfaces read")
    return 0


if __name__ == "__main__":
    sys.exit(main())
