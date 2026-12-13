#!/usr/bin/env python3
"""Check the Thaw hand-off on a running build, with a stand-in Thaw app.

The one-off pass that proved this in December 2026 used a hand-built stub and hand-run AX
commands. This file makes that pass repeatable:

  1. With no Thaw, the page offers **Install Thaw**.
  2. Register a stand-in bundle that answers to `com.stonerl.Thaw` but does not claim `thaw://`.
     While the page stays open, the card must redraw to **Toggle hidden items**.
  3. Press it: the row must show the refused-action note, no macOS URL alert may appear, and the
     stand-in must receive nothing.
  4. Unregister the stand-in: the card must redraw to **Install Thaw**, still without reopening
     Settings.
  5. Register a stand-in that also claims `thaw://`, press **Toggle hidden items**, and require the
     stand-in to log exactly `thaw://toggle-hidden`.
  6. Unregister it again and require the install card to come back.

    python3 Scripts/live_check_thaw.py --app /path/to/KatiKati.app [--shots DIR]
    python3 Scripts/live_check_thaw.py --app /path/to/KatiKati.app --real
    python3 Scripts/live_check_thaw.py --bar-items   # probe only, no app needed

`--real` skips the stand-in: it presses the row against the official Thaw and compares the menu bar
before, after and after a second press. It needs Thaw installed, and it assumes the items start
hidden. `--hide-real-thaw` lets the stand-in flow run on a machine that has Thaw: quit Thaw, and the
check unregisters the real bundle for the run and registers it again afterwards.

What it touches, and what it gives back
───────────────────────────────────────
- The stand-in is built in its own folder under `~/Library/Caches/KatiKatiThawCheck`, signed ad-hoc,
  registered with LaunchServices only for the run, and deleted afterwards. It cannot live in a temp
  folder: LaunchServices marks apps under /tmp `in-temp-dir` and `launch-disabled`, and then
  `NSWorkspace` never resolves the bundle id. Cleanup unregisters only the paths this run registered
  and kills only stand-in processes started from this run's folder.
- It refuses to run when a real Thaw is installed or another app answers `thaw://`, because a second
  bundle with the same identifier would fight over that scheme. The baseline handler is checked
  again at the end, so a failed restore is named instead of passing quietly.
- No preference is written. The Settings page opens through the `DOCK_OPEN_SETTINGS=menuBar` debug
  launch switch, which lasts only for the launched process; quitting the process restores the
  previous state. For the same reason the check stops only the process running this exact bundle.

Exit code: 0 every step passed; 1 a step failed; 2 a setup problem (app running, no .app, no AX
trust, real Thaw present, or a foreign `thaw://` handler).

A manual live-check aid, not a CI step: it needs a logged-in desktop, Accessibility trust for the
terminal, and an idle KatiKati.
"""
from __future__ import annotations

import argparse
import os
import pathlib
import plistlib
import shutil
import sys
import tempfile
import time

from live_check_support import compile_swift, run, wait_until

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / 'build/live-check'
LSREGISTER = ('/System/Library/Frameworks/CoreServices.framework/Frameworks/'
              'LaunchServices.framework/Support/lsregister')
BUNDLE_ID = 'com.stonerl.Thaw'
SCHEME = 'thaw'
REFUSED = 'Thaw did not answer. Open Thaw once, then try again.'
INSTALL = 'Install Thaw'
TOGGLE = 'Toggle hidden items'
DELIVERED = 'url thaw://toggle-hidden'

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
    if let raw = value(element, kAXValueAttribute) {
        let asText = "\(raw)"
        if !asText.isEmpty { body += " value=\(asText.prefix(120))" }
    }
    print(pad + body)
}
func appPID() -> pid_t? {
    if CommandLine.arguments.count > 2, let raw = Int32(CommandLine.arguments[2]) { return raw }
    return NSWorkspace.shared.runningApplications.first { $0.localizedName == "KatiKati" }?.processIdentifier
}
func ownWindows(_ pid: pid_t, _ visit: (AXUIElement) -> Void) {
    let root = AXUIElementCreateApplication(pid)
    for window in children(root) where text(window, kAXRoleAttribute) == kAXWindowRole { visit(window) }
}
let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : ""
switch mode {
case "trust":
    print(AXIsProcessTrusted() ? "true" : "false")
case "tree":
    guard let pid = appPID() else { print("no-app"); exit(1) }
    ownWindows(pid) { window in
        print("WINDOW \(text(window, kAXSubroleAttribute))")
        walk(window, 0) { element, depth in report(element, depth) }
    }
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
            let names = [text(element, kAXTitleAttribute), text(element, kAXDescriptionAttribute)]
            guard names.contains(wanted) else { return }
            pressed = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        }
    }
    print(pressed ? "pressed" : "not-found")
case "menurect":
    // Main display only, top band, away from the app menus and the clock.
    guard let screen = NSScreen.main else { print("none"); exit(1) }
    let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
    let x = screen.frame.width * 0.30
    let w = screen.frame.width * 0.55
    print("\(Int(x.rounded())),0,\(Int(w.rounded())),\(Int(bar.rounded(.up)))")
case "diff":
    guard args.count > 3,
          let a = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: args[2]))) ?? Data()),
          let b = NSBitmapImageRep(data: (try? Data(contentsOf: URL(fileURLWithPath: args[3]))) ?? Data())
    else { print("nan"); exit(2) }
    if a.pixelsWide != b.pixelsWide || a.pixelsHigh != b.pixelsHigh { print("1.0"); exit(0) }
    var different = 0, total = 0
    for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: a.pixelsWide, by: 2) {
            total += 1
            guard let ca = a.colorAt(x: x, y: y), let cb = b.colorAt(x: x, y: y) else { continue }
            let delta = abs(ca.redComponent - cb.redComponent)
                + abs(ca.greenComponent - cb.greenComponent)
                + abs(ca.blueComponent - cb.blueComponent)
            if delta > 0.18 { different += 1 }
        }
    }
    print(Double(different) / Double(max(total, 1)))
case "owners":
    // On-screen window owners, so a system URL alert (CoreServicesUIAgent) cannot pass unseen.
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for window in list {
        if let owner = window[kCGWindowOwnerName as String] as? String { print(owner) }
    }
case "baritems":
    // Every on-screen window that touches the menu bar band, with its layer and bounds. A status item
    // drawn as its own window shows up here; one drawn inside a single system window cannot. This is
    // how a change detector would see the bar without Screen Recording, so it is a probe first.
    guard let screen = NSScreen.main else { print("none"); exit(1) }
    let bar = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for window in list {
        guard let owner = window[kCGWindowOwnerName as String] as? String,
              let layer = window[kCGWindowLayer as String] as? Int,
              let raw = window[kCGWindowBounds as String] as? [String: Any],
              let x = (raw["X"] as? NSNumber)?.doubleValue,
              let y = (raw["Y"] as? NSNumber)?.doubleValue,
              let w = (raw["Width"] as? NSNumber)?.doubleValue,
              let h = (raw["Height"] as? NSNumber)?.doubleValue,
              y < bar, h > 0 else { continue }
        print("\(owner)|layer=\(layer)|\(Int(x)),\(Int(y)),\(Int(w)),\(Int(h))")
    }
case "thaw":
    let bundle = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.stonerl.Thaw")
    print("bundled:" + (bundle?.path ?? "nil"))
    let handler = LSCopyDefaultHandlerForURLScheme("thaw" as CFString)?.takeRetainedValue() as String?
    print("handler:" + (handler ?? "nil"))
    if let handler, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: handler) {
        print("handlerpath:" + url.path)
    } else {
        print("handlerpath:nil")
    }
default:
    print("usage: helper trust|tree|press LABEL PID|owners|thaw")
    exit(2)
}
'''

STUB_SWIFT = r'''
import AppKit

final class Delegate: NSObject, NSApplicationDelegate {
    private let logPath = Bundle.main.object(forInfoDictionaryKey: "KatiKatiThawLogPath") as? String ?? ""

    private func log(_ line: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = stamp + " " + line + "\n"
        guard let data = text.data(using: .utf8) else { return }
        let manager = FileManager.default
        if manager.fileExists(atPath: logPath), let handle = FileHandle(forWritingAtPath: logPath) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: URL(fileURLWithPath: logPath))
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("launched")
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { log("url " + url.absoluteString) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }
}

let delegate = Delegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.setActivationPolicy(.accessory)
NSApplication.shared.run()
'''


def helper() -> pathlib.Path:
    """The AX and screen reader used by every step, built from `HELPER_SWIFT` when it changed."""
    return compile_swift(HELPER_SWIFT, WORK / 'thawprobe.swift', WORK / 'thawprobe')


def our_pids(app: str) -> list[int]:
    """Every process running this exact bundle — never another KatiKati on the machine."""
    exe = str(pathlib.Path(app).resolve() / 'Contents/MacOS/KatiKati')
    out = run('pgrep', '-f', exe)
    return [int(n) for n in out.stdout.split()] if out.returncode == 0 else []


def app_pid(app: str) -> int | None:
    pids = our_pids(app)
    return max(pids) if pids else None


def stop(app: str) -> None:
    for pid in our_pids(app):
        run('kill', '-TERM', str(pid))
    wait_until(lambda: not our_pids(app), 4.5)


def launch(app: str) -> int | None:
    run('open', '-n', '--env', 'DOCK_OPEN_SETTINGS=menuBar',
        '--env', 'DOCK_DEV_SKIP_PERMISSIONS=1', app)
    wait_until(lambda: app_pid(app) is not None, 25)
    return app_pid(app)


def wait_text(binary: pathlib.Path, pid: int, text: str, timeout: float = 12.0,
              present: bool = True) -> bool:
    """Wait for `text` to appear in (or leave) the app's AX tree."""
    return wait_until(
        lambda: (text in run(str(binary), 'tree', str(pid)).stdout) == present, timeout)


def press(binary: pathlib.Path, pid: int, label: str) -> bool:
    return run(str(binary), 'press', label, str(pid)).stdout.strip() == 'pressed'


def thaw_state(binary: pathlib.Path) -> dict[str, str]:
    out = run(str(binary), 'thaw').stdout
    state = {}
    for line in out.splitlines():
        if ':' in line:
            key, value = line.split(':', 1)
            state[key] = value
    return state


def build_stub(folder: pathlib.Path, log_path: pathlib.Path, handler: bool) -> pathlib.Path:
    app = folder / ('ThawHandler.app' if handler else 'ThawNoHandler.app')
    macos = app / 'Contents/MacOS'
    macos.mkdir(parents=True, exist_ok=True)
    source = folder / ('stub-handler.swift' if handler else 'stub-nohandler.swift')
    source.write_text(STUB_SWIFT)
    exe = macos / 'Thaw'
    built = run('xcrun', 'swiftc', '-O', str(source), '-o', str(exe), timeout=180)
    if built.returncode != 0:
        raise RuntimeError(f'stub swiftc failed:\n{built.stderr}')
    plist = {
        'CFBundleName': 'Thaw',
        'CFBundleDisplayName': 'Thaw',
        'CFBundleIdentifier': BUNDLE_ID,
        'CFBundleExecutable': 'Thaw',
        'CFBundlePackageType': 'APPL',
        'CFBundleShortVersionString': '3.0.0-katikati-check',
        'CFBundleVersion': '1',
        'LSMinimumSystemVersion': '12.0',
        'NSPrincipalClass': 'NSApplication',
        'LSUIElement': True,
        'KatiKatiThawLogPath': str(log_path),
    }
    if handler:
        plist['CFBundleURLTypes'] = [{
            'CFBundleURLName': 'com.stonerl.Thaw.uri',
            'CFBundleURLSchemes': [SCHEME],
        }]
    (app / 'Contents/Info.plist').write_bytes(plistlib.dumps(plist))
    signed = run('codesign', '--force', '--deep', '--sign', '-', str(app))
    if signed.returncode != 0:
        raise RuntimeError(f'codesign failed:\n{signed.stderr}')
    return app


def register(path: pathlib.Path) -> None:
    run(LSREGISTER, '-f', str(path))


def remove_stub(path: pathlib.Path) -> None:
    """Unregister and delete this run's stand-in; with only `-u` the bundle id can stay resolvable."""
    run(LSREGISTER, '-u', str(path))
    shutil.rmtree(path, ignore_errors=True)


def stub_pids(path: pathlib.Path) -> list[int]:
    exe = str((path / 'Contents/MacOS/Thaw').resolve())
    out = run('pgrep', '-f', exe)
    return [int(n) for n in out.stdout.split()] if out.returncode == 0 else []


def stop_stubs(paths: list[pathlib.Path]) -> None:
    for path in paths:
        for pid in stub_pids(path):
            run('kill', '-TERM', str(pid))


def owners(binary: pathlib.Path) -> set[str]:
    return set(run(str(binary), 'owners').stdout.splitlines())


def real_check(app: pathlib.Path, binary: pathlib.Path, shots: pathlib.Path | None) -> int:
    """Press the row against the installed Thaw and compare the menu bar pixels."""
    pid = 0
    failures: list[str] = []
    folder = pathlib.Path(tempfile.mkdtemp(prefix='kk-thaw-real-'))

    def check(step: str, ok, detail: str) -> None:
        print(f'  {"✅" if ok else "❌"} {step}: {detail}')
        if not ok:
            failures.append(step)

    def grab(name: str) -> pathlib.Path:
        rect = run(str(binary), 'menurect').stdout.strip()
        path = folder / f'{name}.png'
        run('screencapture', '-x', f'-R{rect}', str(path))
        if shots is not None:
            run('cp', str(path), str(shots / f'{name}.png'))
        return path

    def diff(before: pathlib.Path, after: pathlib.Path) -> float:
        try:
            return float(run(str(binary), 'diff', str(before), str(after)).stdout.strip())
        except ValueError:
            return 1.0

    try:
        pid = launch(str(app)) or 0
        if not pid:
            check('launch', False, 'the build never appeared in the process table')
            return 1
        check('launch', True, f'pid {pid}, Settings page Menu Bar & Thaw')
        if not wait_text(binary, pid, TOGGLE, 25):
            check('installed state', False, f'the page did not show {TOGGLE!r} in 25 s')
            return 1

        before = grab('bar-before')
        pressed = press(binary, pid, TOGGLE)
        time.sleep(1.2)
        reveal = diff(before, grab('bar-after-first'))
        press(binary, pid, TOGGLE)
        time.sleep(1.2)
        restore = diff(before, grab('bar-after-second'))

        check('real press', pressed, 'the row was pressed against the installed Thaw'
              if pressed else 'the row was not found or the press failed')
        check('menu bar changed', reveal >= 0.001,
              f'{reveal:.2%} of menu bar pixels changed' if reveal >= 0.001 else
              f'no visible change ({reveal:.2%}); check Thaw permissions and its rehide setting')
        check('menu bar restored', restore < 0.001,
              f'{restore:.2%} of menu bar pixels differ from before' if restore < 0.001 else
              f'{restore:.2%} still differs after the second press')
        if reveal >= 0.001 and restore >= 0.001:
            press(binary, pid, TOGGLE)  # best effort: leave the bar as it was found
    finally:
        stop(str(app))
        shutil.rmtree(folder, ignore_errors=True)

    if failures:
        print('❌ failed: ' + ', '.join(failures))
        return 1
    print('✅ real Thaw changed the menu bar on one press and restored it on the next')
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', help='path to the built KatiKati.app (required except for --bar-items)')
    parser.add_argument('--shots', help='directory for screenshots of each step (created if needed)')
    parser.add_argument('--real', action='store_true',
                        help='press against the installed Thaw and compare the menu bar')
    parser.add_argument('--hide-real-thaw', action='store_true',
                        help='quit Thaw, unregister it for the run, register it again afterwards')
    parser.add_argument('--bar-items', action='store_true',
                        help='print the windows that touch the menu bar, then exit (no app needed)')
    args = parser.parse_args()

    binary = helper()
    if args.bar_items:
        # A probe, not a check: it launches nothing and writes nothing. It answers one question —
        # can a change in the menu bar be seen without Screen Recording — for the machine it runs on.
        print(run(str(binary), 'baritems').stdout, end='')
        return 0

    if not args.app:
        print('❌ --app is required unless --bar-items is given')
        return 2
    app = pathlib.Path(args.app)
    if not app.is_dir():
        print(f'❌ no app bundle at {app}')
        return 2
    stop(args.app)
    if run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; quit it first (the app replaces other instances)')
        return 2

    if run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility, so the card cannot be read')
        return 2

    shots = pathlib.Path(args.shots) if args.shots else None
    if shots is not None:
        shots.mkdir(parents=True, exist_ok=True)

    baseline = thaw_state(binary)
    if args.real:
        if baseline.get('bundled') == 'nil' or baseline.get('handler') != BUNDLE_ID:
            print('❌ --real needs the official Thaw installed and owning thaw://')
            return 2
        return real_check(app, binary, shots)

    restore_real: str | None = None
    if baseline.get('bundled') != 'nil':
        if not args.hide_real_thaw:
            print(f'❌ real Thaw is registered at {baseline.get("bundled")}. This check installs a '
                  'stand-in with the same bundle id. Quit Thaw and rerun with --hide-real-thaw to '
                  'set the real bundle aside for the run, or run on a machine without Thaw.')
            return 2
        if run('pgrep', '-x', 'Thaw').returncode == 0:
            print('❌ quit Thaw before --hide-real-thaw; the check will not stop your app')
            return 2
        restore_real = baseline['bundled']
        run(LSREGISTER, '-u', restore_real)
        if not wait_until(lambda: thaw_state(binary).get('bundled') == 'nil', 8):
            run(LSREGISTER, '-f', restore_real)
            print(f'❌ could not set the real Thaw at {restore_real} aside for the run')
            return 2

    current = thaw_state(binary)
    if current.get('handler') != 'nil':
        if restore_real is not None:
            run(LSREGISTER, '-f', restore_real)
        path = current.get('handlerpath', '?')
        print(f'❌ {current.get("handler")} already answers thaw:// ({path}). Remove that handler first; '
              'this check must start with no app for the scheme so the refused case is real.')
        return 2
    # LaunchServices refuses apps in a temp folder (in-temp-dir → launch-disabled), so the stand-in
    # gets a per-run folder under Caches instead. The run id keeps two checks from sharing a bundle.
    caches = pathlib.Path.home() / 'Library/Caches/KatiKatiThawCheck'
    caches.mkdir(parents=True, exist_ok=True)
    folder = caches / f'run-{os.getpid()}-{int(time.time())}'
    folder.mkdir()
    log_path = folder / 'received.log'
    stubs: list[pathlib.Path] = []
    failures: list[str] = []

    def shot(name: str) -> None:
        if shots is not None:
            run('screencapture', '-x', str(shots / f'{name}.png'))

    def check(step: str, ok, detail: str) -> None:
        print(f'  {"✅" if ok else "❌"} {step}: {detail}')
        if not ok:
            failures.append(step)

    def stub_log() -> str:
        return log_path.read_text() if log_path.exists() else ''

    def add_stub(handler: bool) -> pathlib.Path:
        path = build_stub(folder, log_path, handler)
        stubs.append(path)
        register(path)
        return path

    def check_card(step: str, kind: str) -> bool:
        ok = wait_text(binary, pid, TOGGLE, 15)
        check(step, ok, f'the card redraws to {TOGGLE} while the page stays open'
              if ok else f'the card did not redraw after the {kind} bundle appeared')
        return ok

    def verify_removal(stub: pathlib.Path, step: str, shot_name: str) -> None:
        remove_stub(stub)
        ok = wait_text(binary, pid, INSTALL, 15)
        check(step, ok, f'card returned to {INSTALL} without reopening Settings'
              if ok else f'the card did not return to {INSTALL} after the bundle left')
        check('refused note cleared', wait_text(binary, pid, REFUSED, 5, present=False),
              'no refused note on the install card')
        shot(shot_name)

    pid = 0
    try:
        pid = launch(args.app) or 0
        if not pid:
            check('launch', False, 'the build never appeared in the process table')
            return 1
        check('launch', True, f'pid {pid}, Settings page Menu Bar & Thaw')

        if not wait_text(binary, pid, INSTALL, 25):
            check('install state', False, f'the page showed neither {INSTALL!r} nor a mounted card in 25 s')
            shot('no-card')
            return 1
        check('install state', True, f'no Thaw → {INSTALL!r} is offered')
        shot('install')

        # 1. Install without a URL claim: availability changes, the handler does not.
        no_handler = add_stub(handler=False)
        installed = check_card('install redraw', 'installed')
        shot('installed-no-handler')
        if installed:
            alert_before = owners(binary)
            pressed = press(binary, pid, TOGGLE)
            refused = wait_text(binary, pid, REFUSED, 10)
            time.sleep(0.8)
            # A modal "no application knows how to open" alert is drawn by CoreServicesUIAgent; a new
            # window from it means the guard let a system alert through.
            new_agent = 'CoreServicesUIAgent' in (owners(binary) - alert_before)
            check('missing-handler feedback', pressed and refused and not new_agent,
                  'pressed the row and the refused note appeared with no system URL alert'
                  if pressed and refused and not new_agent else
                  f'pressed={pressed} note={refused} system-alert={new_agent}')
            received = stub_log()
            check('missing-handler receives nothing', 'url ' not in received,
                  'the stand-in logged no URL' if 'url ' not in received else received.strip())
            shot('refused')

        # 2. Removal: the install card returns with the page still open.
        verify_removal(no_handler, 'removal redraw', 'removed')

        # 3. Install with the URL claim: the exact action is delivered.
        log_path.unlink(missing_ok=True)
        handler_stub = add_stub(handler=True)
        if check_card('handler install redraw', 'handler'):
            pressed = press(binary, pid, TOGGLE)
            delivered = wait_until(lambda: DELIVERED in stub_log(), 10)
            note = REFUSED in run(str(binary), 'tree', str(pid)).stdout
            check('URL delivery', pressed and delivered,
                  'the stand-in received thaw://toggle-hidden'
                  if pressed and delivered else
                  f'pressed={pressed} received={stub_log().strip() or "nothing"}')
            check('delivery shows no refusal', not note,
                  'no refused note after the hand-off' if not note else 'the page still shows the refused note')
            shot('delivered')

        # 4. Removal again, with the handler in place.
        verify_removal(handler_stub, 'handler removal redraw', 'removed-again')
    finally:
        # Only this run's processes and registrations, then the temp folder.
        stop(args.app)
        stop_stubs(stubs)
        for stub in stubs:
            remove_stub(stub)
        shutil.rmtree(folder, ignore_errors=True)
        if caches.is_dir() and not any(caches.iterdir()):
            caches.rmdir()
        if restore_real is not None:
            run(LSREGISTER, '-f', restore_real)
            back = wait_until(lambda: thaw_state(binary).get('bundled') == restore_real, 8)
            if back:
                print(f'  ✅ cleanup: real Thaw registered again at {restore_real}')
            else:
                print(f'❌ cleanup could not register real Thaw again at {restore_real}')
                failures.append('cleanup')
        else:
            # LaunchServices can take a moment to drop an unregistered app; do not call it a leak early.
            clean = lambda: all(thaw_state(binary).get(k) == 'nil' for k in ('handler', 'bundled'))
            if wait_until(clean, 8):
                print('  ✅ cleanup: no Thaw bundle or thaw:// handler remains')
            else:
                print(f'❌ cleanup left a Thaw registration behind: {thaw_state(binary)}')
                failures.append('cleanup')

    if failures:
        print('❌ failed: ' + ', '.join(failures))
        return 1
    print('✅ Thaw install/removal redraw, refused feedback and URL delivery passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
