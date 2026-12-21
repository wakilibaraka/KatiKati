#!/usr/bin/env python3
"""Drive the Side Deck's resting handle and rail, and assert what the deck actually draws.

Why this exists: `live_check_settings_tabs.py` only asks whether a window appeared, so the Side Deck's
rail, its page dock and its panes could regress into an empty glass panel and every earlier check would
still pass. This drives the real input path instead — a HID pointer move onto the 4 x 44 pt resting
handle (the window's tracking area opens the deck after its dwell), then HID clicks on the rail buttons
and the identity strip's Settings gear — and reads the accessibility tree of the open deck to assert the
labels and pane text it renders.

    python3 Scripts/live_check_side_deck.py --app /tmp/katikati-dd-sidedeck/Build/Products/Debug/KatiKati.app \
        --shots build/live-check/side-deck-shots

The deck's edge activation and identity strip are opt-in preferences, both off by default. This script
saves them, turns them on for the run, and restores the saved values afterwards (pass --keep-prefs to
leave them on). It refuses to run while KatiKati is open, because the app terminates other instances at
launch and the measure would then be of the wrong process.

What it checks:
  1. the resting handle window exists at the left edge before anything is hovered;
  2. hovering it opens the deck panel at the configured width with full-height geometry;
  3. the open deck exposes all eighteen rail buttons, the five page-dock tabs and the Pin toggle;
  4. clicking the Storage rail button swaps the pane to Storage content;
  5. clicking the Downloads rail button swaps it to the downloads pane;
  6. clicking the identity strip's gear opens Settings;
  7. Escape on the open deck dismisses it and removes it from the accessibility tree.
  8. the rail's foot chevron collapses the reopened deck the same way.
  9. four-preset cycling, Compact page switching, keyboard selection, page actions and Dock Weather;
 10. a German Dark appearance run with the Dock on the left and clearance during resize.

Exit code: 0 every step passed; 1 a step failed; 2 a setup problem (app running, no .app, no AX trust).

A manual live-check aid, not a CI step.
"""
from __future__ import annotations

import argparse
import base64
import datetime
import json
import pathlib
import plistlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / 'build/live-check'
DOMAIN = 'com.katikati.app'
PREFS = ('com.katikati.sidedeck.prefs.v1.edgeActivation',
         'com.katikati.sidedeck.prefs.v1.identityStrip')
DECK_PREF = 'com.katikati.sidedeck.prefs.v1.'
PLACEMENT = 'com.katikati.layout.placement.v1'
APPEARANCE = 'com.katikati.appearance'
RESOLVER_ENABLED = 'com.katikati.mediaResolver.enabled'
OVERRIDES = {DECK_PREF + 'sizePreset': 'standard', DECK_PREF + 'width': 400,
             DECK_PREF + 'side': 'left', DECK_PREF + 'verticalDockCollision': 'inward',
             DECK_PREF + 'defaultTab': 'dashboard', PLACEMENT: b'{"global":"bottom","perDisplay":{}}',
             DECK_PREF + 'pinnedDisplayUUID': None, APPEARANCE: 'light', RESOLVER_ENABLED: False}

RAIL_LABELS = ['Search', 'Windows', 'Apps', 'Smart Home', 'AI Mission Control', 'Notifications', 'Downloads',
               'Dictionary', 'Translation', 'Dashboard', 'Storage', 'Weather', 'Quick Access', 'Layouts', 'Emoji',
               'Clipboard', 'Clothesline', 'Scratchpad']
PAGE_TAB_LABELS = ['Windows', 'Notifications', 'Downloads', 'Storage', 'Weather']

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
func frame(_ element: AXUIElement) -> CGRect? {
    guard let rawPoint = value(element, kAXPositionAttribute),
          let rawSize = value(element, kAXSizeAttribute),
          CFGetTypeID(rawPoint) == AXValueGetTypeID(),
          CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    AXValueGetValue(unsafeBitCast(rawPoint, to: AXValue.self), .cgPoint, &point)
    AXValueGetValue(unsafeBitCast(rawSize, to: AXValue.self), .cgSize, &size)
    return CGRect(origin: point, size: size)
}
func walk(_ element: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Void) {
    guard depth <= 13 else { return }
    visit(element, depth)
    for child in children(element) { walk(child, depth + 1, visit) }
}
func appPID() -> pid_t? {
    if CommandLine.arguments.count > 2, let raw = Int32(CommandLine.arguments[2]) { return raw }
    return NSWorkspace.shared.runningApplications.first { $0.localizedName == "KatiKati" }?.processIdentifier
}
func report(_ element: AXUIElement, _ depth: Int) {
    let pad = String(repeating: "  ", count: depth)
    var body = "\(text(element, kAXRoleAttribute))"
    let desc = text(element, kAXDescriptionAttribute)
    if !desc.isEmpty { body += " desc=\(desc)" }
    let title = text(element, kAXTitleAttribute)
    if !title.isEmpty { body += " title=\(title)" }
    let identifier = text(element, kAXIdentifierAttribute)
    if !identifier.isEmpty { body += " id=\(identifier)" }
    if let raw = value(element, kAXValueAttribute) {
        let asText = "\(raw)"
        if !asText.isEmpty { body += " value=\(asText.prefix(80))" }
    }
    print(pad + body)
}
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : ""
switch mode {
case "trust":
    print(AXIsProcessTrusted() ? "true" : "false")
case "preferences":
    let domain = UserDefaults.standard.persistentDomain(forName: args[2]) ?? [:]
    let keys = Set(args.dropFirst(3))
    let saved = domain.filter { keys.contains($0.key) }
    let data = try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0)
    print(data.base64EncodedString())
case "windows", "decks":
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    let only = args.count > 2 ? Int32(args[2]) : nil
    for window in list {
        guard (window[kCGWindowOwnerName as String] as? String) == "KatiKati",
              only == nil || (window[kCGWindowOwnerPID as String] as? Int32) == only,
              let layer = window[kCGWindowLayer as String] as? Int,
              mode != "decks" || layer == Int(CGWindowLevelForKey(.popUpMenuWindow)),
              let bounds = window[kCGWindowBounds as String] as? [String: Any],
              let x = bounds["X"] as? Double, let y = bounds["Y"] as? Double,
              let w = bounds["Width"] as? Double, let h = bounds["Height"] as? Double else { continue }
        print("\(layer)|\(Int(x))|\(Int(y))|\(Int(w))|\(Int(h))")
    }
case "handle":
    // The handle sits on the left visible edge, vertically centred (SideDeckHandleWindow.show).
    let screen = NSScreen.main!
    let visible = screen.visibleFrame
    let x = visible.minX + 7
    let y = screen.frame.height - visible.midY
    print("\(Int(x)) \(Int(y))")
case "move":
    let point = CGPoint(x: Double(args[2]) ?? 0, y: Double(args[3]) ?? 0)
    CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
            mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
case "click":
    let point = CGPoint(x: Double(args[2]) ?? 0, y: Double(args[3]) ?? 0)
    let source = CGEventSource(stateID: .hidSystemState)
    CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(120_000)
    CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(70_000)
    CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
case "focus":
    guard let pid = appPID() else { exit(1) }
    NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateAllWindows])
case "keypid":
    // Delivered to the app's own event queue: Escape must not depend on which app is frontmost.
    let code = CGKeyCode(UInt16(args[2]) ?? 53)
    guard args.count > 3, let pid = Int32(args[3]) else { exit(1) }
    let source = CGEventSource(stateID: .hidSystemState)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.postToPid(pid)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.postToPid(pid)
case "glide":
    // A jump can be coalesced into one move and lose the enter a tracking area needs; glide the
    // pointer the way a hand would, in small steps, so mouseEntered is generated on the way in.
    guard args.count > 3, let tx = Double(args[2]), let ty = Double(args[3]) else { exit(1) }
    let startNS = NSEvent.mouseLocation
    let screenHeight = NSScreen.screens.first?.frame.height ?? 1080
    let start = CGPoint(x: startNS.x, y: screenHeight - startNS.y)  // CGEvent uses a top-left origin
    let source = CGEventSource(stateID: .hidSystemState)
    let steps = 24
    for i in 1...steps {
        let f = Double(i) / Double(steps)
        let p = CGPoint(x: start.x + (tx - start.x) * f, y: start.y + (ty - start.y) * f)
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(15_000)
    }
case "pressid":
    // AXPress on the element whose identifier, title or description matches (popups, menu items).
    guard args.count > 3, let pid = Int32(args[3]) else { print("no-pid"); exit(1) }
    let root = AXUIElementCreateApplication(pid)
    let wanted = args[2]
    var done = false
    walk(root, 0) { element, _ in
        guard !done else { return }
        let identifier = text(element, kAXIdentifierAttribute)
        let title = text(element, kAXTitleAttribute)
        let label = text(element, kAXDescriptionAttribute)
        guard identifier == wanted || title == wanted || label == wanted else { return }
        done = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }
    print(done ? "pressed" : "not-found")
case "scroll":
    // Real wheel events at a point, so a page scrolls the way a hand would scroll it.
    guard args.count > 4, let x = Double(args[2]), let y = Double(args[3]),
          let amount = Int32(args[4]) else { exit(1) }
    let point = CGPoint(x: x, y: y)
    CGEvent(mouseEventSource: CGEventSource(stateID: .hidSystemState), mouseType: .mouseMoved,
            mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(80_000)
    for _ in 0..<6 {
        let event = CGEvent(scrollWheelEvent2Source: CGEventSource(stateID: .hidSystemState),
                            units: .pixel, wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0)
        event?.location = point
        event?.post(tap: .cghidEventTap)
        usleep(60_000)
    }
    print("scrolled")
case "press":
    // Activate the app, wait until it owns the keyboard, then press the key through the HID tap —
    // one process, no window for another app to take focus back between the two steps.
    guard args.count > 3, let pid = Int32(args[3]) else { exit(1) }
    let code = CGKeyCode(UInt16(args[2]) ?? 53)
    NSRunningApplication(processIdentifier: pid)?
        .activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
    var owned = false
    for _ in 0..<150 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { owned = true; break }
        usleep(20_000)
    }
    let source = CGEventSource(stateID: .hidSystemState)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
    usleep(40_000)
    CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
    print(owned ? "front" : "not-front")
case "find":
    guard args.count > 3, let pid = Int32(args[3]) else { print("no-pid"); exit(1) }
    let root = AXUIElementCreateApplication(pid)
    let wanted = args[2]
    walk(root, 0) { element, _ in
        let role = text(element, kAXRoleAttribute)
        let label = text(element, kAXDescriptionAttribute)
        let title = text(element, kAXTitleAttribute)
        let identifier = text(element, kAXIdentifierAttribute)
        let button = role == kAXButtonRole || role == kAXCheckBoxRole || role == kAXMenuButtonRole || role == kAXRadioButtonRole
        guard identifier == wanted || (button && (label == wanted || title == wanted)) else { return }
        guard let box = frame(element) else { return }
        print("\(Int(box.midX)) \(Int(box.midY))")
    }
case "tree":
    guard let pid = appPID() else { print("no-app"); exit(1) }
    let root = AXUIElementCreateApplication(pid)
    for window in children(root) where text(window, kAXRoleAttribute) == kAXWindowRole {
        print("WINDOW \(text(window, kAXSubroleAttribute))")
        walk(window, 0) { element, depth in report(element, depth) }
    }
default:
    print("usage: helper windows|handle|move X Y|glide X Y|click X Y|focus PID|keypid CODE PID|press CODE PID|find LABEL PID|tree PID|trust")
    exit(2)
}
'''


def run(*cmd: str, timeout: float = 30) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def helper() -> pathlib.Path:
    binary = WORK / 'deckprobe'
    source = WORK / 'deckprobe.swift'
    WORK.mkdir(parents=True, exist_ok=True)
    # Rebuild when the embedded source changes, not only when it is newer: this file is the source.
    if (binary.exists() and source.exists() and source.read_text() == HELPER_SWIFT
            and binary.stat().st_mtime >= source.stat().st_mtime):
        return binary
    source.write_text(HELPER_SWIFT)
    built = run('xcrun', 'swiftc', '-O', str(source), '-o', str(binary), timeout=180)
    if built.returncode != 0:
        raise RuntimeError(f'swiftc failed:\n{built.stderr}')
    return binary


def pref(name: str) -> str | None:
    out = run('defaults', 'read', DOMAIN, name)
    return out.stdout.strip() if out.returncode == 0 else None


def set_pref(name: str, value: bool) -> None:
    run('defaults', 'write', DOMAIN, name, '-bool', 'true' if value else 'false')


def write_pref(name: str, value) -> None:
    if value is None:
        run('defaults', 'delete', DOMAIN, name)
        return
    if isinstance(value, bool):
        set_pref(name, value)
        return
    kind, encoded = ('-data', value.hex()) if isinstance(value, bytes) else (
        ('-float', str(value)) if isinstance(value, (int, float)) else ('-string', value)
    )
    subprocess.run(['defaults', 'write', DOMAIN, name, kind, encoded], check=True, capture_output=True)


def launch(app: str, language: str = 'en') -> int | None:
    run('open', '-n', '--env', 'DOCK_DEV_SKIP_PERMISSIONS=1', app,
        '--args', '-AppleLanguages', f'({language})')
    return wait_pid(app)


def stop(app: str) -> None:
    for pid in our_pids(app):
        run('kill', '-TERM', str(pid))
    for _ in range(12):
        if not our_pids(app):
            return
        time.sleep(0.4)


def our_pids(app: str) -> list[int]:
    """Every process running this exact bundle — never another KatiKati on the machine."""
    exe = str(pathlib.Path(app).resolve() / 'Contents/MacOS/KatiKati')
    out = run('pgrep', '-f', exe)
    return [int(n) for n in out.stdout.split()] if out.returncode == 0 else []


def app_pid(app: str) -> int | None:
    """The newest process running this exact bundle: a TERM'd instance lingers briefly while exiting."""
    pids = our_pids(app)
    return max(pids) if pids else None


def wait_pid(app: str, timeout: float = 20.0) -> int | None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        pid = app_pid(app)
        if pid:
            return pid
        time.sleep(0.4)
    return None


def windows(binary: pathlib.Path, pid: int | None = None, decks_only=False) -> list[tuple[int, int, int, int, int]]:
    rows = []
    cmd = [str(binary), 'decks' if decks_only else 'windows'] + ([str(pid)] if pid else [])
    for line in run(*cmd).stdout.splitlines():
        parts = [int(n) for n in line.split('|')]
        if len(parts) == 5:
            rows.append(tuple(parts))
    return rows


def deck_window(binary: pathlib.Path, pid: int | None = None):
    """The deck's menu-level panel, including narrow displays and the Full Screen preset."""
    for layer, x, y, w, h in windows(binary, pid, decks_only=True):
        if w >= 300 and h >= 300:
            return layer, x, y, w, h
    return None


def handle_window(binary: pathlib.Path, pid: int):
    return next((row for row in windows(binary, pid) if row[3:] == (14, 54)), None)


def ax_tree(binary: pathlib.Path, pid: int, need: str | None = None, timeout: float = 8.0) -> str:
    """Read the app's accessibility tree, waiting for it to be populated.

    A freshly launched accessory app answers AX before SwiftUI has published the panel's children, and
    the previous instance is still exiting for a moment after `open -n`, so an immediate read can be
    empty. Poll until *need* (or any content) is there.
    """
    deadline = time.time() + timeout
    tree = ''
    while time.time() < deadline:
        tree = run(str(binary), 'tree', str(pid)).stdout
        if tree.strip() and (need is None or need in tree):
            return tree
        time.sleep(0.4)
    return tree


def find_points(binary: pathlib.Path, pid: int, label: str) -> list[tuple[int, int]]:
    lines = run(str(binary), 'find', label, str(pid)).stdout.splitlines()
    points = []
    for line in lines:
        parts = line.split()
        if len(parts) == 2:
            points.append((int(parts[0]), int(parts[1])))
    return points


def find_point(binary: pathlib.Path, pid: int, label: str) -> tuple[int, int] | None:
    # Rail buttons are the leftmost column; the page dock repeats several of the same titles.
    return min(find_points(binary, pid, label), default=None)


def click(binary: pathlib.Path, pid: int, label: str) -> bool:
    if (point := find_point(binary, pid, label)) is None:
        return False
    run(str(binary), 'click', *map(str, point))
    time.sleep(0.35)
    return True


def cycle_presets(binary, pid, shot, check) -> None:
    widths = []
    for preset in ('Standard', 'Expanded', 'Full Screen', 'Compact', 'Standard'):
        tree = ax_tree(binary, pid, f'value={preset}', timeout=2)
        frame = deck_window(binary, pid)
        correct = frame and any('id=SideDeckSizePreset' in row and f'value={preset}' in row
                                for row in tree.splitlines())
        check(f'preset {preset}', correct, f'frame {frame}')
        widths.append(frame[3] if frame else 0)
        shot(f'preset-{preset.lower().replace(" ", "-")}')
        if preset == 'Compact':
            opened = click(binary, pid, 'Downloads') and 'TORRENT HUB' in ax_tree(binary, pid, 'TORRENT HUB')
            check('Compact page switching', opened and widths[-1] == 360, 'Downloads mounted at 360 pt')
            shot('compact-downloads')
        if len(widths) < 5 and not click(binary, pid, 'SideDeckSizePreset'):
            check('preset cycle button', False, 'header control not found')
            return
    check('preset width order', widths[3] == 360 < widths[0] < widths[1] < widths[2] and widths[0] == widths[4],
          f'widths {widths}')


def storage_action(binary, pid, label, shot, check) -> None:
    started = datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S')
    if click(binary, pid, label):
        time.sleep(1)
        scan = find_point(binary, pid, 'SideDeckScanStorage')
        idle = storage_log(pid, started)
        check('idle Storage', bool(scan) and idle is not None and 'storage.scan.started' not in idle,
              'Scan button present and no scan-start event before interaction')
        shot('dark-storage-idle')
        if scan:
            click(binary, pid, 'SideDeckScanStorage')
            time.sleep(1)
            active = storage_log(pid, started)
            check('Storage Scan action', active is not None and active.count('storage.scan.started') == 1,
                  'one scan-start event after clicking Scan')
        shot('storage-scan')
    else:
        check('Storage Scan action', False, 'Storage rail button not found')


def pane_actions(binary, pid, shot, check) -> None:
    opened = click(binary, pid, 'Notifications') and click(binary, pid, 'SideDeckUnreadFilter')
    tree = ax_tree(binary, pid, 'id=SideDeckUnreadSelected', timeout=2) if opened else ''
    check('Notifications filter action', 'id=SideDeckUnreadSelected' in tree, 'Unread filter selected')
    shot('notifications-unread')

    enabled = click(binary, pid, 'Downloads') and click(binary, pid, 'SideDeckURLResolver')
    controls = ax_tree(binary, pid, 'Resolve', timeout=3) if enabled else ''
    check('Downloads action', enabled and any('AXButton' in row and ('title=Resolve' in row or 'desc=Resolve' in row)
                  for row in controls.splitlines()),
          'URL Resolver revealed its controls')
    shot('downloads-url-resolver')
    if enabled:
        click(binary, pid, 'SideDeckURLResolver')

    opened = click(binary, pid, 'Windows')
    if opened:
        run(str(binary), 'press', '125', str(pid))
    selected = opened and 'id=SideDeckSelectedWindow' in ax_tree(binary, pid, 'id=SideDeckSelectedWindow', timeout=3)
    check('keyboard navigation', selected, 'Down Arrow selects a Windows card')
    shot('windows-keyboard')
    focused = selected and click(binary, pid, 'SideDeckFocusWindow')
    if focused:
        time.sleep(0.7)
    check('Windows Focus action', focused and deck_window(binary, pid) is None,
          'clicked Focus and the deck dismissed')


def storage_log(pid, started) -> str | None:
    result = run('/usr/bin/log', 'show', '--process', str(pid), '--start', started,
                 '--style', 'compact', '--predicate', 'category == "storage"')
    return result.stdout if result.returncode == 0 else None


def check_vertical_dark(binary, app, shot, check) -> None:
    stop(app)
    write_pref(PLACEMENT, b'{"global":"left","perDisplay":{}}')
    write_pref(DECK_PREF + 'sizePreset', 'compact')
    write_pref(APPEARANCE, 'dark')
    pid = launch(app, 'de')
    if pid is None:
        check('vertical launch', False, 'app did not start')
        return
    ax_tree(binary, pid, 'id=DockWeatherSideDeck')
    weather = False
    for _ in range(3):
        if click(binary, pid, 'DockWeatherSideDeck'):
            weather = 'id=SideDeckWeatherPage' in ax_tree(binary, pid, 'id=SideDeckWeatherPage', timeout=2)
        if weather:
            break
    check('vertical Dock Weather', weather, 'vertical Weather tile opens the Weather page')
    before = deck_window(binary, pid)
    if not before:
        if handle := handle_window(binary, pid):
            point = (str(handle[1] + 7), str(handle[2] + 27))
            before = reopen_deck(binary, point, app, pid)
    if not before:
        check('vertical resize', False, 'SideDeck did not open with the vertical Dock')
        return
    catalog = json.loads((ROOT / 'Resources/Localizable.xcstrings').read_text())['strings']
    labels = [catalog[label]['localizations']['de']['stringUnit']['value'] for label in PAGE_TAB_LABELS]
    tree = ax_tree(binary, pid)

    def localized_tab(label):
        left, top, width, height = before[1:]
        return any(left <= x < left + width and top + height - 56 <= y < top + height
                   for x, y in find_points(binary, pid, label))
    check('German Compact labels', before[3] == 360 and all(label in tree and localized_tab(label) for label in labels),
          'all five translated destinations are reachable in the Compact panel')
    shot('dark-de-compact')

    weather_tile = find_point(binary, pid, 'DockWeatherSideDeck')
    dock = None
    if weather_tile:
        x, y = weather_tile
        # Dock glass can live in a larger decorative window. Use the tightest
        # full rail containing the actual Weather control for its interactive bounds.
        dock = min((row for row in windows(binary, pid)
                    if row[4] > row[3] * 2 and row[3] >= 24
                    and row[1] <= x < row[1] + row[3] and row[2] <= y < row[2] + row[4]),
                   default=None, key=lambda row: row[3])
    clicked = click(binary, pid, 'SideDeckSizePreset')
    after = deck_window(binary, pid) if clicked else None
    check('vertical resize', bool(dock and after and before[3] == 360 and after[3] == 400
                                  and min(before[1], after[1]) >= dock[1] + dock[3] + 12),
          f'Dock frame {dock}, Compact {before}, Standard {after}')
    shot('dark-de-vertical-resized')
    # Scan may invoke the OS's first-access prompt for a personal folder. Leave system
    # permission decisions to the user and run this as the final interaction.
    storage_action(binary, pid, labels[3], shot, check)


def reopen_deck(binary: pathlib.Path, handle_point, app: str, pid: int) -> tuple | None:
    """Hover the resting handle until the deck is open, retrying the enter.

    The handle is an NSTrackingArea on a nonactivating window: it reports hover while its app is
    active, and the deck's key window only receives Escape while the app is active too. The check
    therefore activates the app it launched before each hover (it is driving that app anyway), moves
    well away, comes back, and polls — a real open is the only thing that returns a deck.
    """
    for _ in range(4):
        run('open', '-a', app)
        time.sleep(0.5)
        # The cursor is often resting on the handle when the deck closes, so a single jump back to it
        # is not an enter. Walk it away, then in via a point outside the hit target.
        run(str(binary), 'glide', '1200', '240')
        time.sleep(0.8)
        run(str(binary), 'glide', str(handle_point[0]), str(handle_point[1]))
        for _ in range(10):
            time.sleep(0.5)
            deck = deck_window(binary, pid)
            if deck:
                time.sleep(0.85)  # wait for SideDeckMorph spring (settleDelay 0.756s) before clicking clipped edges
                return deck
    return None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True, help='path to the built KatiKati.app')
    parser.add_argument('--shots', help='directory for screenshots of each step (created if needed)')
    parser.add_argument('--keep-prefs', action='store_true',
                        help='leave edge activation and the identity strip switched on afterwards')
    parser.add_argument('--pinned-display',
                        help='display UUID to pin the deck to, for a main display another app covers with an '
                             'always-on-top window; without it the deck targets the focused/cursor display')
    args = parser.parse_args()

    if not pathlib.Path(args.app).is_dir():
        print(f'❌ no app bundle at {args.app}')
        return 2
    # Our own earlier runs may still be shutting down; they would answer AX as empty and hide the
    # deck from the pid the check reads. Clear just this bundle's processes before launching.
    stop(args.app)
    if run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; the check needs this exact build')
        return 2

    binary = helper()
    if run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility, so the deck cannot be read')
        return 2
    shots = pathlib.Path(args.shots) if args.shots else None
    if shots is not None:
        shots.mkdir(parents=True, exist_ok=True)

    if args.pinned_display:
        OVERRIDES[DECK_PREF + 'pinnedDisplayUUID'] = args.pinned_display
    saved = {name: pref(name) for name in PREFS}
    exported = subprocess.check_output([str(binary), 'preferences', DOMAIN, *OVERRIDES], text=True)
    saved_settings = plistlib.loads(base64.b64decode(exported))
    failures: list[str] = []

    def shot(name: str) -> None:
        if shots is not None:
            path = shots / f'{name}.png'
            capture = run('screencapture', '-x', str(path))
            if capture.returncode != 0 or not path.is_file():
                fail('screenshot ' + name, capture.stderr.strip() or 'no screenshot file was produced')

    def fail(step: str, detail: str) -> None:
        failures.append(step)
        print(f'  ❌ {step}: {detail}')

    def check(step: str, passed, detail: str) -> None:
        if passed:
            print(f'  ✅ {step}: {detail}')
        else:
            fail(step, detail)

    try:
        for name in PREFS:
            set_pref(name, True)
        for name, value in OVERRIDES.items():
            write_pref(name, value)
        pid = launch(args.app)
        if pid is None:
            fail('launch', 'the build never appeared in the process table')
            return 1

        handle = None
        for _ in range(20):
            time.sleep(0.5)
            handle = handle_window(binary, pid)
            if handle:
                break
        if handle is None:
            fail('handle', 'no 14x54 KatiKati window on the screen edge within 10 s')
        else:
            print(f'  ✅ handle        {handle[3]}x{handle[4]} at {handle[1]},{handle[2]} (edge {handle[0]:+})')

        point = (str(handle[1] + 7), str(handle[2] + 27)) if handle else run(str(binary), 'handle').stdout.split()
        deck = reopen_deck(binary, point, args.app, pid)
        if deck is None:
            fail('open', f'no full-height deck window after hovering {point[0]},{point[1]}')
            shot('deck-missing')
        else:
            print(f'  ✅ open          {deck[3]}x{deck[4]} at {deck[1]},{deck[2]} (edge {deck[0]:+})')
            shot('deck-open')

            pid = app_pid(args.app) or pid
            cycle_presets(binary, pid, shot, check)
            tree = ax_tree(binary, pid, 'desc=Windows')
            missing = [label for label in RAIL_LABELS if f'desc={label}' not in tree]
            rail_ok = not missing
            print(f'  {"✅" if rail_ok else "❌"} rail          {len(RAIL_LABELS) - len(missing)}/{len(RAIL_LABELS)} buttons'
                  + (f' — missing {missing}' if missing else ''))
            if missing:
                failures.append('rail')
            dock_missing = []
            for label in PAGE_TAB_LABELS:
                # The dock is the only place these appear as buttons after the rail's own copies.
                if tree.count(f'desc={label}') < 2:
                    dock_missing.append(label)
            dock_ok = not dock_missing
            print(f'  {"✅" if dock_ok else "❌"} page dock     {len(PAGE_TAB_LABELS) - len(dock_missing)}/{len(PAGE_TAB_LABELS)} tabs'
                  + (f' — missing {dock_missing}' if dock_missing else ''))
            if dock_missing:
                failures.append('dock')
            for needed, label in (('desc=Pin Strip Open', 'pin toggle'), ('desc=Settings', 'Settings gear')):
                ok = needed in tree
                print(f'  {"✅" if ok else "❌"} {label:<14} accessibility label present')
                if not ok:
                    failures.append(label)

            for step, label, needles in (
                ('ai', 'AI Mission Control', ('Upcoming Resets', 'Local Activity', 'Add credit balance')),
                ('storage', 'Storage', ('Developer & Cache', 'Reclaimable', 'Used')),
                ('downloads', 'Downloads', ('URL RESOLVER', 'IN-FLIGHT TRANSFERS', 'TORRENT HUB')),
            ):
                pid = app_pid(args.app) or pid
                spot = None
                for _ in range(4):
                    spot = find_point(binary, pid, label)
                    if spot:
                        break
                    time.sleep(0.6)
                if spot is None:
                    fail(step, f'rail button {label!r} not found in the accessibility tree')
                    continue
                hits: list[str] = []
                for attempt in range(3):
                    run(str(binary), 'click', str(spot[0]), str(spot[1]))
                    # The pane swaps behind a 20 ms stagger; poll for its text instead of reading once.
                    pane = ax_tree(binary, pid, need=None, timeout=3.0)
                    hits = [needle for needle in needles if needle in pane]
                    if hits:
                        break
                    time.sleep(0.8)
                shot(f'rail-{step}')
                ok = len(hits) == len(needles) if step == "ai" else bool(hits)
                print(f'  {"✅" if ok else "❌"} {label:<14} click {spot[0]},{spot[1]} renders '
                      + (', '.join(repr(h) for h in hits) if hits else 'none of ' + ', '.join(needles)))
                if not ok:
                    failures.append(f'pane-{step}')

            pane_actions(binary, pid, shot, check)
            weather = click(binary, pid, 'DockWeatherSideDeck')
            weather_opened = weather and 'id=SideDeckWeatherPage' in ax_tree(binary, pid, 'id=SideDeckWeatherPage')
            check('Dock Weather opens SideDeck', weather_opened and deck_window(binary, pid) is not None,
                  'Dock Weather click mounted the Weather page')
            shot('light-dock-weather')
            if not deck_window(binary, pid):
                reopen_deck(binary, point, args.app, pid)

            # Escape, on the deck that is already open: its panel is key and the app owns the
            # keyboard, which is the state a person presses Escape in. It must dismiss through the
            # same close() the chevron uses and leave the accessibility tree.
            pid = app_pid(args.app) or pid
            dismissed = False
            for attempt in range(3):
                # Activation and the press happen in one helper process; the host app reclaims focus
                # between two separate steps and a key posted elsewhere is lost.
                run(str(binary), 'press', '53', str(pid))
                for _ in range(8):
                    time.sleep(0.4)
                    tree = run(str(binary), 'tree', str(pid)).stdout
                    if deck_window(binary, pid) is None and 'desc=Collapse' not in tree:
                        dismissed = True
                        break
                if dismissed:
                    break
            print(f'  {"✅" if dismissed else "❌"} escape        Escape (keyCode 53) '
                  + ('removed the deck from windows and AX tree' if dismissed
                     else 'left the deck in the window list or the accessibility tree'))
            if not dismissed:
                failures.append('escape')

            # Collapse: reopen, then click the rail's foot chevron where AX reports it. It must remove
            # the panel from both the window list and the accessibility tree — a panel that only moved
            # off-screen would still be in the tree.
            collapse_deck = reopen_deck(binary, point, args.app, pid)
            pid = app_pid(args.app) or pid
            chevron = find_point(binary, pid, 'Collapse') if collapse_deck else None
            if collapse_deck is None:
                fail('collapse', 'the deck did not reopen from its handle for the chevron check')
            elif chevron is None:
                fail('collapse', 'the rail has no Collapse chevron in the accessibility tree')
            else:
                run(str(binary), 'click', str(chevron[0]), str(chevron[1]))
                closed = False
                for _ in range(12):
                    time.sleep(0.4)
                    tree = run(str(binary), 'tree', str(pid)).stdout
                    if deck_window(binary, pid) is None and 'desc=Collapse' not in tree:
                        closed = True
                        break
                print(f'  {"✅" if closed else "❌"} collapse      chevron {chevron[0]},{chevron[1]} '
                      + ('removed the deck from windows and AX tree' if closed
                         else 'left the deck in the window list or the accessibility tree'))
                if not closed:
                    failures.append('collapse')

            # Re-open through the handle (leave first: the tracking area only fires on a new enter),
            # then the identity strip's gear must open Settings.
            reopened = reopen_deck(binary, point, args.app, pid)
            pid = app_pid(args.app) or pid
            gear = find_point(binary, pid, 'Settings') if reopened else None
            if gear is None:
                fail('settings', 'the deck did not reopen from its handle, or has no Settings gear')
            else:
                before = {row[0:2] for row in windows(binary, pid)}
                run(str(binary), 'click', str(gear[0]), str(gear[1]))
                settings = None
                for _ in range(16):
                    time.sleep(0.5)
                    for row in windows(binary, pid):
                        if row[3] >= 600 and row[4] >= 400 and (row[0], row[1]) not in before:
                            settings = row
                            break
                    if settings:
                        break
                if settings is None:
                    fail('settings', 'clicking the gear opened no window of at least 600x400')
                else:
                    time.sleep(0.6)
                    shot('settings-from-gear')
                    pane = ax_tree(binary, pid).lower()
                    ok = 'side deck' in pane
                    print(f'  {"✅" if ok else "❌"} Settings      {settings[3]}x{settings[4]} '
                          + ('— Side Deck pane is listed' if ok else '— no "Side Deck" row found'))
                    if not ok:
                        failures.append('settings-content')
        check_vertical_dark(binary, args.app, shot, check)
    finally:
        # Only the build this script started: another worktree's KatiKati must survive this run.
        stop(args.app)
        for name in OVERRIDES:
            write_pref(name, saved_settings.get(name))
        if not args.keep_prefs:
            for name, old in saved.items():
                if old is None:
                    run('defaults', 'delete', DOMAIN, name)
                else:
                    run('defaults', 'write', DOMAIN, name, '-bool', old)

    if failures:
        print('❌ failed: ' + ', '.join(failures))
        return 1
    print('✅ SideDeck handle, rail, presets, page actions, Dock Weather, keyboard, and vertical clearance passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
