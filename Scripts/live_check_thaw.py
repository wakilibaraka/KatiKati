#!/usr/bin/env python3
"""Check the Thaw hand-off on a running build, with a stand-in Thaw app.

The one-off pass that proved this in December 2026 used a hand-built stub and hand-run AX
commands. This file makes that pass repeatable:

  1. With no Thaw, the page offers **Install Thaw**.
  2. Register a stand-in bundle that answers to `com.stonerl.Thaw` but does not claim `thaw://`.
     While the page stays open, the card must redraw to **Show hidden items**.
  3. Press it: the row must show the refused-action note, no macOS URL alert may appear, and the
     stand-in must receive nothing.
  4. Unregister the stand-in: the card must redraw to **Install Thaw**, still without reopening
     Settings.
  5. Register a stand-in that also claims `thaw://`, press **Show hidden items**, and require the
     stand-in to log exactly `thaw://toggle-hidden`.
  6. Unregister it again and require the install card to come back.

    python3 Scripts/live_check_thaw.py --app /path/to/KatiKati.app [--shots DIR]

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
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / 'build/live-check'
LSREGISTER = ('/System/Library/Frameworks/CoreServices.framework/Frameworks/'
              'LaunchServices.framework/Support/lsregister')
BUNDLE_ID = 'com.stonerl.Thaw'
SCHEME = 'thaw'
REFUSED = 'Thaw did not answer. Open Thaw once, then try again.'
INSTALL = 'Install Thaw'
INSTALLED = 'Show hidden items'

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
case "owners":
    // On-screen window owners, so a system URL alert (CoreServicesUIAgent) cannot pass unseen.
    let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
    for window in list {
        if let owner = window[kCGWindowOwnerName as String] as? String { print(owner) }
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


def run(*cmd: str, timeout: float = 60) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def helper() -> pathlib.Path:
    binary = WORK / 'thawprobe'
    source = WORK / 'thawprobe.swift'
    WORK.mkdir(parents=True, exist_ok=True)
    if (binary.exists() and source.exists() and source.read_text() == HELPER_SWIFT
            and binary.stat().st_mtime >= source.stat().st_mtime):
        return binary
    source.write_text(HELPER_SWIFT)
    built = run('xcrun', 'swiftc', '-O', str(source), '-o', str(binary), timeout=180)
    if built.returncode != 0:
        raise RuntimeError(f'swiftc failed:\n{built.stderr}')
    return binary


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
    for _ in range(15):
        if not our_pids(app):
            return
        time.sleep(0.3)


def launch(app: str) -> int | None:
    run('open', '-n', '--env', 'DOCK_OPEN_SETTINGS=menuBar',
        '--env', 'DOCK_DEV_SKIP_PERMISSIONS=1', app)
    deadline = time.time() + 25
    while time.time() < deadline:
        pid = app_pid(app)
        if pid:
            return pid
        time.sleep(0.4)
    return None


def ax_tree(binary: pathlib.Path, pid: int, need: str | None = None, timeout: float = 20.0) -> str:
    deadline = time.time() + timeout
    tree = ''
    while time.time() < deadline:
        tree = run(str(binary), 'tree', str(pid)).stdout
        if tree.strip() and (need is None or need in tree):
            return tree
        time.sleep(0.4)
    return tree


def wait_for(binary: pathlib.Path, pid: int, text: str, timeout: float = 12.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        if text in run(str(binary), 'tree', str(pid)).stdout:
            return True
        time.sleep(0.4)
    return False


def wait_gone(binary: pathlib.Path, pid: int, text: str, timeout: float = 12.0) -> bool:
    deadline = time.time() + timeout
    while time.time() < deadline:
        if text not in run(str(binary), 'tree', str(pid)).stdout:
            return True
        time.sleep(0.4)
    return False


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


def unregister(path: pathlib.Path) -> None:
    run(LSREGISTER, '-u', str(path))


def remove_stub(path: pathlib.Path) -> None:
    """Unregister and delete this run's stand-in; with only `-u` the bundle id can stay resolvable."""
    unregister(path)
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


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True, help='path to the built KatiKati.app')
    parser.add_argument('--shots', help='directory for screenshots of each step (created if needed)')
    args = parser.parse_args()

    app = pathlib.Path(args.app)
    if not app.is_dir():
        print(f'❌ no app bundle at {app}')
        return 2
    stop(args.app)
    if run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; quit it first (the app replaces other instances)')
        return 2

    binary = helper()
    if run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility, so the card cannot be read')
        return 2

    baseline = thaw_state(binary)
    if baseline.get('bundled') != 'nil':
        print(f'❌ real Thaw is registered at {baseline.get("bundled")}. This check installs a stand-in '
              'with the same bundle id, so it needs Thaw absent. Quit and remove Thaw, or run this on a '
              'machine without it.')
        return 2
    if baseline.get('handler') != 'nil':
        path = baseline.get('handlerpath', '?')
        print(f'❌ {baseline.get("handler")} already answers thaw:// ({path}). Remove that handler first; '
              'this check must start with no app for the scheme so the refused case is real.')
        return 2

    shots = pathlib.Path(args.shots) if args.shots else None
    if shots is not None:
        shots.mkdir(parents=True, exist_ok=True)
    # LaunchServices refuses apps in a temp folder (in-temp-dir → launch-disabled), so the stand-in
    # gets a per-run folder under Caches instead. The run id keeps two checks from sharing a bundle.
    caches = pathlib.Path.home() / 'Library/Caches/KatiKatiThawCheck'
    caches.mkdir(parents=True, exist_ok=True)
    folder = caches / f'run-{os.getpid()}-{int(time.time())}'
    folder.mkdir()
    log_path = folder / 'received.log'
    registered: list[pathlib.Path] = []
    built: list[pathlib.Path] = []
    failures: list[str] = []
    baseline_scheme = baseline.get('handler', 'nil')

    def shot(name: str) -> None:
        if shots is not None:
            run('screencapture', '-x', str(shots / f'{name}.png'))

    def check(step: str, ok, detail: str) -> None:
        print(f'  {"✅" if ok else "❌"} {step}: {detail}')
        if not ok:
            failures.append(step)

    def stub_log() -> str:
        return log_path.read_text() if log_path.exists() else ''

    pid = 0
    try:
        pid = launch(args.app) or 0
        if not pid:
            check('launch', False, 'the build never appeared in the process table')
            return 1
        check('launch', True, f'pid {pid}, Settings page Menu Bar & Thaw')

        if not wait_for(binary, pid, INSTALL, 25):
            check('install state', False, f'the page showed neither {INSTALL!r} nor a mounted card in 25 s')
            shot('no-card')
            return 1
        check('install state', True, f'no Thaw → {INSTALL!r} is offered')
        shot('install')

        # 1. Install without a URL claim: availability changes, the handler does not.
        no_handler = build_stub(folder, log_path, handler=False)
        built.append(no_handler)
        register(no_handler)
        registered.append(no_handler)
        ok = wait_for(binary, pid, INSTALLED, 15)
        check('install redraw', ok, 'card changed to Show hidden items while the page stayed open'
              if ok else 'the card did not redraw after the bundle appeared')
        shot('installed-no-handler')

        if ok:
            alert_before = owners(binary)
            pressed = press(binary, pid, INSTALLED)
            refused = wait_for(binary, pid, REFUSED, 10)
            time.sleep(0.8)
            # A modal "no application knows how to open" alert is drawn by CoreServicesUIAgent; a new
            # window from it means the guard let a system alert through.
            new_agent = 'CoreServicesUIAgent' in (owners(binary) - alert_before)
            check('missing-handler feedback', pressed and refused and not new_agent,
                  ('pressed the row and the refused note appeared with no system URL alert'
                   if pressed and refused and not new_agent else
                   f'pressed={pressed} note={refused} system-alert={new_agent}'))
            received = stub_log()
            check('missing-handler receives nothing', 'url ' not in received,
                  'the stand-in logged no URL' if 'url ' not in received else received.strip())
            shot('refused')

        # 2. Removal: the install card returns with the page still open.
        remove_stub(no_handler)
        ok = wait_for(binary, pid, INSTALL, 15)
        check('removal redraw', ok, 'card returned to Install Thaw without reopening Settings'
              if ok else 'the card did not return to Install Thaw after the bundle left')
        gone = wait_gone(binary, pid, REFUSED, 5)
        check('refused note cleared', gone, 'the failure note left with the installed card')
        shot('removed')

        # 3. Install with the URL claim: the exact action is delivered.
        path = log_path
        if path.exists():
            path.unlink()
        handler_stub = build_stub(folder, log_path, handler=True)
        built.append(handler_stub)
        register(handler_stub)
        registered.append(handler_stub)
        ok = wait_for(binary, pid, INSTALLED, 15)
        check('handler install redraw', ok, 'card changed to Show hidden items while the page stayed open'
              if ok else 'the card did not redraw after the handler bundle appeared')

        delivered = False
        if ok:
            pressed = press(binary, pid, INSTALLED)
            deadline = time.time() + 10
            while time.time() < deadline:
                if 'url thaw://toggle-hidden' in stub_log():
                    delivered = True
                    break
                time.sleep(0.3)
            note = REFUSED in run(str(binary), 'tree', str(pid)).stdout
            check('URL delivery', pressed and delivered,
                  'the stand-in received thaw://toggle-hidden'
                  if pressed and delivered else
                  f'pressed={pressed} received={stub_log().strip() or "nothing"}')
            check('delivery shows no refusal', not note,
                  'no refused note after the hand-off' if not note else 'the page still shows the refused note')
            shot('delivered')

        # 4. Removal again, with the handler in place.
        remove_stub(handler_stub)
        ok = wait_for(binary, pid, INSTALL, 15)
        check('handler removal redraw', ok, 'card returned to Install Thaw without reopening Settings'
              if ok else 'the card did not return to Install Thaw after the handler bundle left')
        gone = wait_gone(binary, pid, REFUSED, 5)
        check('note cleared again', gone, 'no refused note on the install card')
        shot('removed-again')
    finally:
        # Only this run's processes and registrations, then the temp folder.
        stop(args.app)
        stop_stubs(built)
        for path in registered:
            remove_stub(path)
        shutil.rmtree(folder, ignore_errors=True)
        if caches.is_dir() and not any(caches.iterdir()):
            caches.rmdir()
        if baseline_scheme == 'nil':
            # LaunchServices can take a moment to drop an unregistered app; do not call it a leak early.
            deadline = time.time() + 8
            leftover = thaw_state(binary)
            while time.time() < deadline and (leftover.get('handler') != 'nil' or leftover.get('bundled') != 'nil'):
                time.sleep(0.5)
                leftover = thaw_state(binary)
            if leftover.get('handler') != 'nil' or leftover.get('bundled') != 'nil':
                print(f'❌ cleanup left a Thaw registration behind: {leftover}')
                if 'cleanup' not in failures:
                    failures.append('cleanup')
            else:
                print('  ✅ cleanup: no Thaw bundle or thaw:// handler remains')
        else:
            print(f'  ⚠  baseline had {baseline_scheme} for thaw://; restore it yourself if needed')

    if failures:
        print('❌ failed: ' + ', '.join(failures))
        return 1
    print('✅ Thaw install/removal redraw, refused feedback and URL delivery passed')
    return 0


if __name__ == '__main__':
    sys.exit(main())
