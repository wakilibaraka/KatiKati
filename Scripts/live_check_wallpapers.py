#!/usr/bin/env python3
"""DW-11 — live check of the dynamic wallpaper, the Small Animation overlay and the preservation rules.

Every case quits KatiKati, launches the built app with DOCK_WALLPAPER_PHASE=<phase>:<sky> (plus the pinned
environment written into `com.katikati.wallpaper.terrain`), waits for the desktop picture to point at a freshly
generated frame in `…/DynamicWallpapers/Generated`, and records a screenshot and the path it found.

    ./Scripts/live_check_wallpapers.py                # one environment × 5 phases × 6 skies
    ./Scripts/live_check_wallpapers.py --full         # all configured environments (11)
    ./Scripts/live_check_wallpapers.py --limit 3      # a quick spot check
    ./Scripts/live_check_wallpapers.py --skip-animation
    ./Scripts/live_check_wallpapers.py --skip-cases      # preservation + animation only

Exit codes: 0 every case matched and every preservation check held · 1 a mismatch/regression · 2 a setup problem
(signing gate, missing bundle, app still running) · 3 the signing gate refused because the bundle no longer matches
the Accessibility grant.

The plan's DW-11 lists six phases including `morning`/`noon`, but `DOCK_WALLPAPER_PHASE` parses `SolarPhase`
(night/dawn/day/golden/dusk) — `morning` and `noon` are `DaylightPhase` steps inside `day`. This script therefore
drives the five phases the renderer's override understands; `day` covers morning and noon.
"""
import argparse
import hashlib
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "build/DerivedData/Build/Products/Debug/KatiKati.app"
BIN = APP / "Contents/MacOS/KatiKati"
SUPPORT = pathlib.Path.home() / "Library/Application Support/KatiKati"
GENERATED = SUPPORT / "DynamicWallpapers/Generated"
SKY_PACK = SUPPORT / "Wallpapers/sky"
OUT = ROOT / "build/live-check/wallpapers"
WINDOW_PROBE = ROOT / "build/live-check/desktop_window.swift"
DOMAIN = "com.katikati.app"

PHASES = ["dawn", "day", "golden", "dusk", "night"]
SKIES = ["clear", "cloudy", "rain", "snow", "storm", "fog"]
ENVIRONMENTS = ["auto", "city", "countryside", "terrain",
                "forest", "river", "mountain", "hill", "plain", "grass", "flower"]
SCENES = {"city": "city", "countryside": "countryside",
          "forest": "forest", "river": "river", "mountain": "mountain", "hill": "hill",
          "plain": "plain", "grass": "grass", "flower": "flower"}
# Every scene the renderer can name. Auto rotates the nature list per display, so its first screen can be any of them.
ALL_SCENES = "city|countryside|alpine|coast|forest|river|mountain|hill|plain|grass|flower"


def run(cmd, **kwargs):
    return subprocess.run(cmd, capture_output=True, text=True, **kwargs)


def signed() -> int:
    result = run([str(ROOT / "Scripts/build_and_run.sh"), "--check-signing"])
    if result.returncode == 3:
        print("signing gate refused: the bundle no longer matches the Accessibility grant "
              "(run Scripts/build_and_run.sh --check-signing)", file=sys.stderr)
        return 3
    if result.returncode != 0:
        print((result.stdout + result.stderr).strip(), file=sys.stderr)
        return 2
    return 0


def pids() -> list:
    out = run(["pgrep", "-x", "KatiKati"]).stdout.split()
    return [int(p) for p in out if p.isdigit()]


def quit_app(timeout=12.0) -> bool:
    run(["osascript", "-e", 'tell application "KatiKati" to quit'])
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if not pids():
            return True
        time.sleep(0.25)
    for pid in pids():
        run(["kill", str(pid)])
    return not pids()


def launch(extra_env=None):
    # Launch through LaunchServices (`open --env`), not by exec'ing the binary: the app's single-instance
    # and permission-recovery guards treat a direct exec as "another copy" and terminate before the
    # wallpaper engine starts. `open --env` keeps both the environment override and the normal launch path.
    env = dict(os.environ)
    env.pop("DOCK_WALLPAPER_PHASE", None)
    env.pop("DOCK_WALLPAPER_ANIMATE", None)
    command = ["/usr/bin/open", "-n", str(APP)]
    for key, value in (extra_env or {}).items():
        command += ["--env", f"{key}={value}"]
    subprocess.Popen(command, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline and not pids():
        time.sleep(0.2)
    time.sleep(3.0)


def desktop_picture(index: int = 1) -> str:
    result = run(["osascript", "-e", f'tell application "System Events" to get picture of desktop {index}'])
    return result.stdout.strip() if result.returncode == 0 else ""


def wait_for_picture(pattern, timeout=25.0) -> str:
    deadline = time.monotonic() + timeout
    found = ""
    while time.monotonic() < deadline:
        found = desktop_picture()
        if re.search(pattern, found):
            return found
        time.sleep(0.5)
    return found


def read_setting(key):
    result = run(["defaults", "read", DOMAIN, key])
    return result.stdout.strip() if result.returncode == 0 else None


def write_setting(key, value, bool_value: bool = False):
    if value is None:
        run(["defaults", "delete", DOMAIN, key])
        return
    if bool_value:
        normalized = "TRUE" if str(value).lower() in ("1", "true", "yes") else "FALSE"
        run(["defaults", "write", DOMAIN, key, "-bool", normalized])
    else:
        run(["defaults", "write", DOMAIN, key, str(value)])


def digest_tree(folder: pathlib.Path) -> dict:
    result = {}
    if not folder.exists():
        return result
    for path in sorted(folder.rglob("*")):
        if path.is_file():
            result[str(path.relative_to(folder))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return result


# The animation overlay starts after the wallpaper engine's first paint, so allow a slower cold launch.
def wait_for_overlay(present: bool, timeout=30.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        count = desktop_windows()
        if (count > 0) == present:
            return True
        time.sleep(0.75)
    return False


def desktop_windows() -> int:
    """How many KatiKati windows sit at desktopWindow + 1 (the Small Animation overlay)."""
    WINDOW_PROBE.parent.mkdir(parents=True, exist_ok=True)
    if not WINDOW_PROBE.exists() or WINDOW_PROBE.read_text() != SWIFT_PROBE:
        WINDOW_PROBE.write_text(SWIFT_PROBE)
    binary = WINDOW_PROBE.with_suffix("")
    if not binary.exists() or binary.stat().st_mtime < WINDOW_PROBE.stat().st_mtime:
        compiled = run(["swiftc", "-O", str(WINDOW_PROBE), "-o", str(binary)])
        if compiled.returncode != 0:
            return -1
    result = run([str(binary)])
    match = re.search(r"at desktop\+1 .*: (\d+)", result.stdout)
    return int(match.group(1)) if match else -1


SWIFT_PROBE = """import CoreGraphics
import Foundation
let level = Int(CGWindowLevelForKey(.desktopWindow)) + 1
let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
let ours = list.filter { ($0[kCGWindowOwnerName as String] as? String) == "KatiKati" }
let above = Int(CGWindowLevelForKey(.desktopWindow)) + 2
let clocks = ours.filter { (($0[kCGWindowName as String] as? String) ?? "").contains("Clock") }
print("KatiKati windows: \\(ours.count), at desktop+1 (\\(level)): \\(ours.filter { ($0[kCGWindowLayer as String] as? Int) == level }.count), at desktop+2: \\(ours.filter { ($0[kCGWindowLayer as String] as? Int) == above }.count), clock windows: \\(clocks.count)")
// DW-10 hides the animation overlay while another app covers the desktop; report that so the animation
// assertions are skipped instead of reported as a failure on a busy desk.
let screen = CGDisplayBounds(CGMainDisplayID())
let normal = list.filter { ($0[kCGWindowLayer as String] as? Int) == 0
    && ($0[kCGWindowOwnerName as String] as? String) != "KatiKati" }
var rects: [CGRect] = []
for info in normal {
    guard let bounds = info[kCGWindowBounds as String] as? [String: Any],
          let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
    if rect.intersects(screen) { rects.append(rect) }
}
var hits = 0
for column in 0..<20 {
    for row in 0..<20 {
        let point = CGPoint(x: screen.minX + screen.width * (CGFloat(column) + 0.5) / 20,
                            y: screen.minY + screen.height * (CGFloat(row) + 0.5) / 20)
        if rects.contains(where: { $0.contains(point) }) { hits += 1 }
    }
}
print("desktop covered: \\(Double(hits) / 400 >= 0.98 ? 1 : 0)")
"""


def baked_clock_layers() -> bool:
    """True when anything clock-like is drawn as its own layer over the wallpaper (it must not be)."""
    WINDOW_PROBE.parent.mkdir(parents=True, exist_ok=True)
    if not WINDOW_PROBE.exists() or WINDOW_PROBE.read_text() != SWIFT_PROBE:
        WINDOW_PROBE.write_text(SWIFT_PROBE)
    binary = WINDOW_PROBE.with_suffix("")
    if not binary.exists() or binary.stat().st_mtime < WINDOW_PROBE.stat().st_mtime:
        if run(["swiftc", "-O", str(WINDOW_PROBE), "-o", str(binary)]).returncode != 0:
            return True
    result = run([str(binary)])
    match = re.search(r"at desktop\+2: (\d+), clock windows: (\d+)", result.stdout)
    return match is None or int(match.group(1)) != 0 or int(match.group(2)) != 0


def desktop_is_covered() -> bool:
    """True when a normal app window covers the desktop, which legitimately pauses the animation overlay."""
    binary = WINDOW_PROBE.with_suffix("")
    if not binary.exists():
        return False
    result = run([str(binary)])
    match = re.search(r"desktop covered: (\d)", result.stdout)
    return bool(match and match.group(1) == "1")


def case_list(full: bool) -> list:
    environments = ENVIRONMENTS if full else ["auto"]
    return [(environment, phase, sky) for environment in environments for phase in PHASES for sky in SKIES]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--full", action="store_true", help="all configured environments instead of auto only")
    parser.add_argument("--limit", type=int, default=0, help="stop after N cases")
    parser.add_argument("--skip-animation", action="store_true")
    parser.add_argument("--skip-preservation", action="store_true")
    parser.add_argument("--skip-cases", action="store_true", help="only the preservation and animation checks")
    args = parser.parse_args()

    if not BIN.exists():
        print(f"no app bundle at {APP} — build it first", file=sys.stderr)
        return 2
    if desktop_windows() < 0:
        print("could not enumerate windows (swiftc failed)", file=sys.stderr)
        return 2
    if pids() and not quit_app():
        print("KatiKati is running and did not quit", file=sys.stderr)
        return 2
    status = signed()
    if status:
        return status

    OUT.mkdir(parents=True, exist_ok=True)
    sky_before = digest_tree(SKY_PACK)
    generated_before = set(GENERATED.glob("*")) if GENERATED.exists() else set()
    saved_terrain = read_setting("com.katikati.wallpaper.terrain")
    saved_animate = read_setting("com.katikati.wallpaper.animate")
    planted = GENERATED / "default.heic"
    if GENERATED.exists():
        planted.write_bytes(b"user file that pruning must not touch")

    rows, failures = [], []
    preservation, animation = {}, {}
    try:
        cases = [] if args.skip_cases else case_list(args.full)
        if args.limit:
            cases = cases[:args.limit]
        for environment, phase, sky in cases:
            write_setting("com.katikati.wallpaper.terrain", environment)
            quit_app()
            launch({"DOCK_WALLPAPER_PHASE": f"{phase}:{sky}", "DOCK_WALLPAPER_ANIMATE": "pause"})
            expected_scene = SCENES.get(environment)
            pattern = (f"terrain-{expected_scene if expected_scene else f'(?:{ALL_SCENES})'}"
                       f"-{phase}-{sky}-")
            found = wait_for_picture(pattern, timeout=25)
            shot = OUT / f"{environment}-{phase}-{sky}.png"
            run(["screencapture", "-x", str(shot)])
            ok = bool(re.search(pattern, found)) and str(GENERATED) in found
            second = desktop_picture(2)
            distinct = not second or second != found
            if environment == "auto" and second:
                ok = ok and distinct and str(GENERATED) in second
            no_baked_clock = not baked_clock_layers()
            ok = ok and no_baked_clock
            rows.append({"environment": environment, "phase": phase, "sky": sky, "picture": found,
                         "wallpaper_only": no_baked_clock,
                         "second_display": second, "distinct_displays": distinct,
                         "screenshot": str(shot.relative_to(ROOT)), "ok": ok})
            print(("ok   " if ok else "FAIL ") + f"{environment}/{phase}/{sky} -> {pathlib.Path(found).name}")
            if not ok:
                failures.append(f"{environment}/{phase}/{sky}: expected {pattern}… in {GENERATED}, got {found!r}")

        if not args.skip_preservation:
            quit_app()
            launch({"DOCK_WALLPAPER_PHASE": "night:clear"})
            time.sleep(2)
            sky_after = digest_tree(SKY_PACK)
            preservation["sky_pack_unchanged"] = sky_before == sky_after and bool(sky_before)
            preservation["planted_file_survives"] = planted.exists()
            preservation["generated_kept_its_frames"] = bool(generated_before & set(GENERATED.glob("*")))
            for key, value in preservation.items():
                print(("ok   " if value else "FAIL ") + key)
                if not value:
                    failures.append(key)

        if not args.skip_animation:
            write_setting("com.katikati.wallpaper.animate", True, bool_value=True)
            quit_app()
            launch({"DOCK_WALLPAPER_PHASE": "night:clear"})
            time.sleep(2)
            if desktop_is_covered():
                print("skip overlay_present_when_on (another app covers the desktop, which pauses the overlay)")
            else:
                animation["overlay_present_when_on"] = wait_for_overlay(present=True)
            quit_app()
            launch({"DOCK_WALLPAPER_PHASE": "night:clear", "DOCK_WALLPAPER_ANIMATE": "pause"})
            time.sleep(2)
            animation["overlay_absent_when_paused"] = wait_for_overlay(present=False)
            animation["desktop_picture_unchanged_by_animation"] = "Generated" in desktop_picture()
            for key, value in animation.items():
                print(("ok   " if value else "FAIL ") + key)
                if not value:
                    failures.append(key)
    finally:
        quit_app()
        planted.unlink(missing_ok=True)
        write_setting("com.katikati.wallpaper.terrain", saved_terrain)
        write_setting("com.katikati.wallpaper.animate", saved_animate, bool_value=True)

    index = {"generated_at": time.strftime("%Y-%m-%dT%H:%M:%S"), "cases": rows,
             "preservation": preservation, "animation": animation, "failures": failures}
    (OUT / "index.json").write_text(json.dumps(index, indent=2) + "\n")
    print(f"\n{len(rows)} cases, {len(failures)} failures · index: {OUT / 'index.json'}")
    if failures:
        for failure in failures:
            print("  ✗ " + failure)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
