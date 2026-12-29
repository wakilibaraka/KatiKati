#!/usr/bin/env python3
"""Check native hidden menu bar items on a running build (TH-6, no Thaw app).

    python3 Scripts/live_check_native_hidden.py --app /path/to/KatiKati.app

Steps:
  1. Launch the build on Settings › Menu Bar & Thaw (debug launch switch, this process only).
  2. Pick the first third-party status item on the bar.
  3. Press its row in the **Hidden items** card: the item must move off the bar.
  4. Press **Reveal hidden items**: the item must come back to the bar, on the menu bar row it
     left and at its saved position (macOS may re-slot it a little when the bar reflows).
  5. Press the item row again to put the saved choice back, then stop the app.

It writes the app's saved choice for the picked item during the run and puts it back at the end.
No preference is written by the script itself. Exit 0 every step passed, 1 a step failed, 2 a setup
problem (no app, another KatiKati running, no Accessibility for the terminal, no third-party item).
"""
from __future__ import annotations

import argparse
import pathlib
import sys

from live_check_support import compile_swift, run, wait_until

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / 'build/live-check'
CARD = 'Reveal hidden items'
REVEAL = 'Reveal hidden items'

HELPER_SWIFT = r'''
import AppKit
import ApplicationServices

func value(_ element: AXUIElement, _ key: String) -> AnyObject? {
    var out: AnyObject?
    return AXUIElementCopyAttributeValue(element, key as CFString, &out) == .success ? out : nil
}
func text(_ element: AXUIElement, _ key: String) -> String { (value(element, key) as? String) ?? "" }
func children(_ element: AXUIElement) -> [AXUIElement] {
    (value(element, kAXChildrenAttribute) as? [AXUIElement]) ?? []
}
func walk(_ element: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Void) {
    guard depth <= 30 else { return }
    visit(element, depth)
    for child in children(element) { walk(child, depth + 1, visit) }
}
func report(_ element: AXUIElement, _ depth: Int) {
    let pad = String(repeating: "  ", count: depth)
    var body = text(element, kAXRoleAttribute)
    for (label, key) in [("title", kAXTitleAttribute), ("desc", kAXDescriptionAttribute),
                         ("id", kAXIdentifierAttribute)] {
        let found = text(element, key)
        if !found.isEmpty { body += " \(label)=\(found)" }
    }
    print(pad + body)
}
func ownWindows(_ pid: pid_t, _ visit: (AXUIElement) -> Void) {
    let root = AXUIElementCreateApplication(pid)
    for window in children(root) where text(window, kAXRoleAttribute) == kAXWindowRole { visit(window) }
}
func itemPosition(_ element: AXUIElement) -> CGPoint? {
    guard let raw = value(element, kAXPositionAttribute) else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(raw as! AXValue, .cgPoint, &p) ? p : nil
}
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : ""
switch mode {
case "trust":
    print(AXIsProcessTrusted() ? "true" : "false")
case "tree":
    guard args.count > 2, let pid = Int32(args[2]) else { print("no-pid"); exit(1) }
    ownWindows(pid) { window in walk(window, 0) { element, depth in report(element, depth) } }
case "press":
    guard args.count > 3, let pid = Int32(args[3]) else { print("no-pid"); exit(1) }
    let wanted = args[2]
    var pressed = false
    ownWindows(pid) { window in
        guard !pressed else { return }
        walk(window, 0) { element, _ in
            guard !pressed else { return }
            let role = text(element, kAXRoleAttribute)
            guard role == kAXButtonRole || role == kAXCheckBoxRole || role == kAXMenuButtonRole else { return }
            guard text(element, kAXTitleAttribute) == wanted || text(element, kAXDescriptionAttribute) == wanted else { return }
            pressed = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
    }
    print(pressed ? "pressed" : "not-found")
case "items":
    for app in NSWorkspace.shared.runningApplications {
        guard let bundle = app.bundleIdentifier, !bundle.hasPrefix("com.apple."),
              bundle != "com.katikati.app" else { continue }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.4)
        guard let bar = value(root, "AXExtrasMenuBar") else { continue }
        let appName = app.localizedName ?? bundle
        for child in children(bar as! AXUIElement) {
            // No x > 0 filter: a hidden item sits off the bar at the engine's off-screen x
            // (left of the leftmost display), and that negative reading is the hide's evidence.
            guard let p = itemPosition(child) else { continue }
            let title = text(child, kAXTitleAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
            let desc = text(child, kAXDescriptionAttribute).trimmingCharacters(in: .whitespacesAndNewlines)
            let label = [title, desc, appName].first { !$0.isEmpty } ?? appName
            print("\(bundle)|\(label)|\(Int(p.x))|\(Int(p.y))")
        }
    }
case "pos":
    guard args.count > 3, let pid = Int32(args[2]) else { print("no-pid"); exit(1) }
    let wanted = args[3]
    var found = ""
    let app = NSRunningApplication(processIdentifier: pid)
    let root = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(root, 0.4)
    if let bar = value(root, "AXExtrasMenuBar") {
        for child in children(bar as! AXUIElement) {
            if let p = itemPosition(child) { found += "\(Int(p.x)),\(Int(p.y)) " }
        }
    }
    _ = app
    _ = wanted
    print(found.trimmingCharacters(in: .whitespaces))
default:
    print("usage: helper trust|tree|press LABEL PID|items")
    exit(2)
}
'''


def helper() -> pathlib.Path:
    return compile_swift(HELPER_SWIFT, WORK / 'nativehidden.swift', WORK / 'nativehidden')


def our_pids(app: str) -> list[int]:
    exe = str(pathlib.Path(app).resolve() / 'Contents/MacOS/KatiKati')
    out = run('pgrep', '-f', exe)
    return [int(n) for n in out.stdout.split()] if out.returncode == 0 else []


def stop(app: str) -> None:
    for pid in our_pids(app):
        run('kill', '-TERM', str(pid))
    wait_until(lambda: not our_pids(app), 4.5)


def status_items(binary: pathlib.Path) -> list[tuple[str, str, int, int]]:
    items = []
    for line in run(str(binary), 'items').stdout.splitlines():
        parts = line.split('|')
        if len(parts) == 4 and parts[2].lstrip('-').isdigit():
            items.append((parts[0], parts[1], int(parts[2]), int(parts[3])))
    return items


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True, help='path to the built KatiKati.app')
    args = parser.parse_args()
    app = pathlib.Path(args.app)
    if not app.is_dir():
        print(f'❌ no app bundle at {app}')
        return 2
    binary = helper()
    if run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility')
        return 2
    stop(args.app)
    if run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; quit it first')
        return 2

    failures: list[str] = []

    def check(step: str, ok, detail: str) -> None:
        print(f'  {"✅" if ok else "❌"} {step}: {detail}')
        if not ok:
            failures.append(step)

    baseline = status_items(binary)
    candidates = [i for i in baseline if i[3] == 0 or True]
    labels = [i[1] for i in baseline]
    unique = [i for i in baseline if labels.count(i[1]) == 1]
    if not unique:
        print('❌ no third-party menu bar item with a unique label was found')
        return 2
    bundle, label, start_x, start_y = unique[0]
    print(f'  picked {bundle} "{label}" at x={start_x}, y={start_y}')

    pid = 0
    try:
        run('open', '-n', '--env', 'DOCK_OPEN_SETTINGS=menuBar',
            '--env', 'DOCK_DEV_SKIP_PERMISSIONS=1', str(app))
        wait_until(lambda: bool(our_pids(args.app)), 25)
        pids = our_pids(args.app)
        if not pids:
            check('launch', False, 'the build never appeared in the process table')
            return 1
        pid = max(pids)
        check('launch', True, f'pid {pid}')

        def has_card() -> bool:
            return CARD in run(str(binary), 'tree', str(pid)).stdout

        if not wait_until(has_card, 25):
            check('card', False, f'the page did not show {CARD!r} in 25 s')
            return 1
        check('card', True, f'the page shows {CARD!r}')

        def position() -> tuple[int, int] | None:
            for b, l, x, y in status_items(binary):
                if b == bundle and l == label:
                    return (x, y)
            return None

        pressed = run(str(binary), 'press', label, str(pid)).stdout.strip() == 'pressed'
        check('item row pressed', pressed, f'pressed the row for "{label}"' if pressed else f'row "{label}" not found')
        hidden = wait_until(lambda: (position() or (start_x, start_y))[0] <= start_x - 1500, 6) if pressed else False
        after = position()
        check('item hidden', hidden, f'item moved to {after}' if after else 'item disappeared from the AX list')

        pressed_reveal = run(str(binary), 'press', REVEAL, str(pid)).stdout.strip() == 'pressed'

        def revealed() -> bool:
            pos = position()
            if pos is None or pos == (start_x, start_y):
                return pos == (start_x, start_y)
            # Back on the same menu bar row, within a few item widths of the saved spot: the
            # window server lays status items out itself and can re-slot a returned item by a
            # chip width or so (seen live: 1745 -> 1705 on the second display's bar).
            return pos[1] == start_y and abs(pos[0] - start_x) <= 120

        restored = wait_until(revealed, 6) if pressed_reveal else False
        back = position()
        if restored and back == (start_x, start_y):
            detail = f'item back at ({start_x}, {start_y})'
        elif restored:
            detail = f'item back at {back} on row y={start_y}; macOS re-slotted it {back[0] - start_x:+d} pt from ({start_x}, {start_y})'
        else:
            detail = f'position is {back}'
        check('reveal', pressed_reveal and restored, detail)

        # Leave the bar and the saved choice as they were found.
        if pressed:
            run(str(binary), 'press', label, str(pid))
            wait_until(lambda: position() == (start_x, start_y), 5)
    finally:
        stop(args.app)

    if failures:
        print('❌ failed: ' + ', '.join(failures))
        return 1
    print('✅ native hidden items hide and reveal a real menu bar item')
    return 0


if __name__ == '__main__':
    sys.exit(main())
