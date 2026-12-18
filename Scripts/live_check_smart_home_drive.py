#!/usr/bin/env python3
"""Drive the smart home surfaces the read-only pass could not reach.

The read-only check only sees what is already on screen, so a switch that is off and a home that
is collapsed read as "not shown" — untested, not passed. This drives them for real: it switches the
closed-notch pill on and finds an accessory to turn on (the pill only draws when the home is doing
something), opens the deck on the Home page with the demo home, expands the notch onto its Smart Home
page, and selects a non-default Island Placement for this display. Everything it switches on is put back
afterwards, so an owner's settings survive the check.
"""
from __future__ import annotations

import argparse
import pathlib
import subprocess
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import live_check_side_deck as deck  # noqa: E402

DOMAIN = deck.DOMAIN
PILL = 'com.katikati.smartHome.closedPill'
DESIGNS = 'com.katikati.notch.displayDesigns'
SKINS = 'com.katikati.notch.displaySkins'
DEFAULT_TAB = deck.DECK_PREF + 'defaultTab'
EDGE = deck.DECK_PREF + 'edgeActivation'


def run(*cmd: str, timeout: float = 30) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def designs() -> dict[str, str]:
    out = run('defaults', 'read', DOMAIN, DESIGNS)
    if out.returncode != 0:
        return {}
    text = out.stdout.strip()
    pairs = {}
    for line in text.replace('{', '').replace('}', '').split(';'):
        if '=' in line:
            key, value = (part.strip().strip('"') for part in line.split('=', 1))
            pairs[key] = value
    return pairs


def write_designs(stored: dict[str, str]) -> None:
    if not stored:
        run('defaults', 'delete', DOMAIN, DESIGNS)
        return
    body = '{ ' + '; '.join(f'"{key}" = "{value}"' for key, value in stored.items()) + '; }'
    run('defaults', 'write', DOMAIN, DESIGNS, body)


def skins() -> dict[str, str]:
    out = run('defaults', 'read', DOMAIN, SKINS)
    if out.returncode != 0:
        return {}
    pairs = {}
    for line in out.stdout.replace('{', '').replace('}', '').split(';'):
        if '=' in line:
            key, value = (part.strip().strip('"') for part in line.split('=', 1))
            pairs[key] = value
    return pairs


def write_skins(stored: dict[str, str]) -> None:
    if not stored:
        run('defaults', 'delete', DOMAIN, SKINS)
        return
    body = '{ ' + '; '.join(f'"{key}" = "{value}"' for key, value in stored.items()) + '; }'
    run('defaults', 'write', DOMAIN, SKINS, body)


def launch_settings(app: str, tab: str) -> int | None:
    run('open', '-n', '--env', f'DOCK_OPEN_SETTINGS={tab}', '--env', 'DOCK_DEV_SKIP_PERMISSIONS=1', app)
    return deck.wait_pid(app)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True, help='path to the built KatiKati.app')
    parser.add_argument('--shots', help='directory for a screenshot of each step')
    args = parser.parse_args()

    if not pathlib.Path(args.app).is_dir():
        print(f'⛔ no app bundle at {args.app}')
        return 2
    deck.stop(args.app)
    if run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; the check needs this exact build')
        return 2
    binary = deck.helper()
    if run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility, so nothing can be driven')
        return 2
    shots = pathlib.Path(args.shots) if args.shots else None
    if shots is not None:
        shots.mkdir(parents=True, exist_ok=True)

    failures: list[str] = []

    def shot(name: str) -> None:
        if shots is not None:
            run('screencapture', '-x', str(shots / f'{name}.png'))

    def fail(step: str, detail: str) -> None:
        failures.append(step)
        print(f'  ❌ {step}: {detail}')

    def check(step: str, passed, detail: str) -> None:
        if passed:
            print(f'  ✅ {step}: {detail}')
        else:
            fail(step, detail)

    def tree(pid: int, need: str | None = None, timeout: float = 8.0) -> str:
        return deck.ax_tree(binary, pid, need, timeout)

    saved_prefs = {name: deck.pref(name) for name in (PILL, DEFAULT_TAB, EDGE)}
    saved_designs = designs()
    saved_skins = skins()
    display = '402CE39A-032C-4ABE-A1DE-98681D3D3786'
    pid = None

    try:
        # ---- A. the closed-notch pill -------------------------------------------------------
        deck.write_pref(PILL, True)
        deck.write_pref(EDGE, True)
        deck.write_pref(DEFAULT_TAB, 'home')
        pid = deck.launch(args.app)
        if pid is None:
            fail('launch', 'the build never appeared in the process table')
            return 1
        handle = None
        for _ in range(20):
            time.sleep(0.5)
            handle = deck.handle_window(binary, pid)
            if handle:
                break
        if handle is None:
            fail('handle', 'no 14x54 KatiKati window on the screen edge within 10 s')
            return 1
        handle_point = (handle[1] + 14 // 2, handle[2] + 54 // 2)
        opened = deck.reopen_deck(binary, handle_point, args.app, pid)
        google_home = tree(pid, 'SideDeckGoogleHomeBrowser')
        check('deck opens on the Home page', opened and 'SideDeckGoogleHomeBrowser' in google_home,
              'deck frame and Google Home are on screen')
        run(str(binary), 'focus', str(pid))
        deck.click(binary, pid, 'Devices')
        home = tree(pid, 'SideDeckSmartHomePlan')
        lamp = 'Ceiling Light'
        check('configured home draws its accessories', lamp in home,
              'the demo home lists its accessories beside the floor plan')
        shot('smart-home-deck')
        # The lamp row's on/off button is the light bulb icon; the row's slider is brightness.
        points = deck.find_points(binary, pid, 'Light Bulb')
        check('accessory can be clicked', bool(points), f'{len(points)} point(s) for {lamp}')
        if points:
            # The deck panel is not key, so the first HID click only activates the app and the
            # button never fires. Activate first, as a person clicking the deck would.
            run(str(binary), 'focus', str(pid))
            time.sleep(0.4)
            run(str(binary), 'click', *map(str, points[0]))
            time.sleep(1.2)
            lit = tree(pid, 'SideDeckSmartHomePlan').splitlines()
            index = next((n for n, line in enumerate(lit) if line.strip().endswith('value=Living Room')), None)
            total = lit[index + 1] if index is not None and index + 1 < len(lit) else ''
            check('accessory responds', '/4' in total and not total.strip().endswith('value=0/4'),
                  total.strip() or 'the room total is unchanged')
        run(str(binary), 'glide', '600', '500')
        time.sleep(0.6)
        # The resting pill needs the FunNotch shell, so it is driven in section D; here the deck
        # only has to close before the notch is hovered.
        deck.click(binary, pid, 'Collapse')
        time.sleep(0.8)

        # ---- B. the notch's Smart Home page -------------------------------------------------
        # Hovering the top centre expands the notch; its pages are buttons in the header.
        run(str(binary), 'glide', '896', '6')
        time.sleep(1.2)
        notch = tree(pid, 'Notch Pages', timeout=6)
        check('hovering the top centre expands the notch', 'Notch Pages' in notch,
              'the notch header is on screen')
        # The notch pages are a menu in the header, so open it and pick the Smart Home page.
        run(str(binary), 'pressid', 'Notch Pages', str(pid))
        time.sleep(0.8)
        # The menu item's identifier is its icon; its title 'Smart Home' is shared with the deck's
        # Home tab, and pressid takes the first tree match — the deck's — so press the icon id.
        run(str(binary), 'pressid', 'lightbulb.fill', str(pid))
        time.sleep(1.0)
        notch = tree(pid, 'NotchSmartHome', timeout=6)
        if 'NotchSmartHome' not in notch:
            print('    notch page lines: ' + ' | '.join(
                line.strip() for line in notch.splitlines() if 'title=' in line or 'desc=' in line)[-800:])
        check('notch Home draws the configured home',
              'NotchSmartHomeScene-' in notch or 'NotchSmartHomeLightToggle' in notch,
              'scenes, light control or the deck hand-off on the notch page')
        shot('smart-home-notch')

        # ---- C. Island Placement -----------------------------------------------------------
        deck.stop(args.app)
        pid = launch_settings(args.app, 'notch')
        if pid is None:
            fail('settings launch', 'the build never appeared in the process table')
            return 1
        settings = tree(pid, 'Island Placement', timeout=10)
        if 'Island Placement' not in settings:
            # The placement picker sits below the fold of the Notch page; bring it into view.
            run(str(binary), 'scroll', '975', '640', '-260')
            time.sleep(0.8)
            settings = tree(pid, 'Island Placement', timeout=6)
        check('Notch page shows the Island Placement picker', 'Island Placement' in settings,
              'the menu picker is on the Notch page')
        if 'Island Placement' in settings:
            run(str(binary), 'pressid', 'Island Placement', str(pid))
            time.sleep(0.7)
            menu = tree(pid, 'Wide Bar', timeout=6)
            check('picker opens its placements', 'title=Wide Bar' in menu or 'Wide Bar' in menu,
                  'the placements are offered')
            shot('smart-home-placement-menu')
            before = deck.windows(binary, pid)
            before_frames = sorted(row[1:] for row in before)
            chosen = run(str(binary), 'pressid', 'Off', str(pid))
            time.sleep(1.4)
            stored = designs()
            check('a non-default placement is honoured', chosen.stdout.strip() == 'pressed'
                  and 'off' in stored.values(),
                  f'picker pressed and stored placements are {stored}')
            after = sorted(row[1:] for row in deck.windows(binary, pid))
            check('the island honours it on screen', after != before_frames,
                  f'{len(before_frames)} window(s) before, {len(after)} after')
            shot('smart-home-placement-off')
            write_designs(saved_designs)

        # ---- D. the closed-notch pill -------------------------------------------------------
        # The resting strip only exists on the FunNotch shell, and every display here carries a
        # "Spacious Notch" override, so the global FunNotch style was never used and the pill had no
        # host to draw in. Switch this display's Notch Style the way an owner does.
        deck.stop(args.app)
        pid = launch_settings(args.app, 'notch')
        if pid is None:
            fail('style launch', 'the build never appeared in the process table')
            return 1
        style = tree(pid, 'Notch Style', timeout=10)
        check('Notch page offers its styles', 'FunNotch' in style, 'the style row lists FunNotch')
        pressed = run(str(binary), 'pressid', 'FunNotch', str(pid))
        time.sleep(1.4)
        chosen = skins()
        check('the FunNotch style is stored for this display',
              pressed.stdout.strip() == 'pressed' and 'funNotch' in chosen.values(),
              f'styles are {chosen}')
        shot('smart-home-funnotch-style')
        deck.stop(args.app)
        # The FunNotch closed strip now draws; a lamp on makes its pill say something.
        pid = deck.launch(args.app)
        if pid is None:
            fail('pill launch', 'the build never appeared in the process table')
            return 1
        handle = None
        for _ in range(20):
            time.sleep(0.5)
            handle = deck.handle_window(binary, pid)
            if handle:
                break
        if handle:
            deck.reopen_deck(binary, (handle[1] + 7, handle[2] + 27), args.app, pid)
        lit = deck.find_points(binary, pid, 'Light Bulb')
        if lit:
            run(str(binary), 'click', *map(str, lit[0]))
            time.sleep(1.0)
        deck.click(binary, pid, 'Collapse')
        time.sleep(0.8)
        run(str(binary), 'glide', '600', '500')
        time.sleep(1.2)
        pill_tree = tree(pid, 'FunNotchSmartHomePill', timeout=10)
        check('closed-notch pill draws on the FunNotch strip',
              'FunNotchSmartHomePill' in pill_tree, 'the resting strip carries the pill')
        shot('smart-home-pill')
        pill_points = deck.find_points(binary, pid, 'FunNotchSmartHomePill')
        if pill_points:
            before_windows = deck.windows(binary, pid)
            run(str(binary), 'click', *map(str, pill_points[0]))
            time.sleep(1.2)
            after_windows = deck.windows(binary, pid)
            check('a click on the pill lands on the notch', after_windows != before_windows,
                  'the notch window answered the click')
            shot('smart-home-pill-click')
        write_designs(saved_designs)
    finally:
        deck.stop(args.app)
        for name, value in saved_prefs.items():
            deck.write_pref(name, True if value == '1' else False if value == '0' else value)
        write_designs(saved_designs)
        write_skins(saved_skins)

    if failures:
        print(f'⛔ {len(failures)} smart home surface(s) failed: {", ".join(failures)}')
        return 1
    print('✅ closed-notch pill, deck and notch Home, and Island Placement all driven')
    return 0


if __name__ == '__main__':
    sys.exit(main())
