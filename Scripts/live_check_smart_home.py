#!/usr/bin/env python3
"""Read the smart home surfaces the running app draws.

The earlier version grepped for `SideDeckSmartHomeLightToggle`, an identifier nothing exposes:
the device rows are `SideDeckSmartHomeToggle-<id>` / `SideDeckSmartHomeRoom-<room>`, so every
assertion read "not on screen" on a page that was fully drawn. This opens the deck the way a hand
does (hovering the resting handle) and asserts the identifiers the accessibility tree really
carries, so a green line is a surface that was actually seen.
"""
import argparse
import pathlib
import sys
import time

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import live_check_side_deck as deck  # noqa: E402


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--app', required=True, help='path to the built KatiKati.app')
    parser.add_argument('--strict', action='store_true', help='fail when a surface is not on screen')
    args = parser.parse_args()

    app = pathlib.Path(args.app)
    if not app.is_dir():
        print(f'⛔ no app at {app}')
        return 1
    deck.stop(args.app)
    if deck.run('pgrep', '-x', 'KatiKati').returncode == 0:
        print('❌ another KatiKati instance is running; the read needs this exact build')
        return 1

    binary = deck.helper()
    if deck.run(str(binary), 'trust').stdout.strip() != 'true':
        print('❌ the terminal is not trusted for Accessibility, so nothing can be read')
        return 1

    saved_edge = deck.pref(deck.DECK_PREF + 'edgeActivation')
    saved_tab = deck.pref(deck.DECK_PREF + 'defaultTab')
    try:
        # The Home page is only drawn when the deck opens on it and the resting handle reacts.
        deck.write_pref(deck.DECK_PREF + 'edgeActivation', True)
        deck.write_pref(deck.DECK_PREF + 'defaultTab', 'home')
        pid = deck.launch(args.app)
        if pid is None:
            print('❌ the build never appeared in the process table')
            return 1
        handle = None
        for _ in range(20):
            handle = deck.handle_window(binary, pid)
            if handle:
                break
            time.sleep(0.5)
        opened = False
        if handle:
            point = (handle[1] + 7, handle[2] + 27)
            opened = deck.reopen_deck(binary, point, str(app), pid) is not None
        text = deck.ax_tree(binary, pid, 'SideDeckSmartHomePlan' if opened else None, timeout=6)
        deck.run(str(binary), 'glide', '896', '6')
        time.sleep(1.0)
        text += deck.ax_tree(binary, pid, 'Notch Pages', timeout=4)

        def has(identifier: str) -> bool:
            return identifier in text

        checks = [
            ('SideDeck Home draws the floor plan', has('SideDeckSmartHomePlan')),
            ('SideDeck Home offers its scenes', has('SideDeckSmartHomeScene-')),
            ('SideDeck Home draws its device rows', has('SideDeckSmartHomeToggle-')
             or has('SideDeckSmartHomeRoom-')),
            ('The notch answers its pages menu', has('Notch Pages')),
        ]
        failures = 0
        for label, ok in checks:
            if ok:
                print(f'✅ {label}')
            else:
                print(f'…  {label} (not on screen)')
                failures += 1
        if failures:
            print(f'⛔ {failures} smart home surface(s) missing')
            return 1 if args.strict else 0
        print('✅ smart home surfaces read')
        return 0
    finally:
        deck.stop(str(app))
        restored_edge = True if saved_edge == '1' else False if saved_edge == '0' else saved_edge
        deck.write_pref(deck.DECK_PREF + 'edgeActivation', restored_edge)
        deck.write_pref(deck.DECK_PREF + 'defaultTab', saved_tab)


if __name__ == '__main__':
    sys.exit(main())
