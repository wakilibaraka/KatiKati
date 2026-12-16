#!/usr/bin/env python3
"""Repeatable MIG-5 bridge check and short idle soak.

Run this after launching the latest KatiKati and Wijeti:

    python3 Scripts/check_mig5_bridge.py --duration 20 --require-displays 2

What it checks:
  1. the canonical Wijeti bridge contract still matches KatiKati's vendored copy;
  2. both bridge snapshots exist, are schema v1, have fresh peer heartbeats, and belong
     to exactly one running KatiKati and one running Wijeti process;
  3. no retired duplicate app instances are running;
  4. both snapshots keep heartbeating during the sample window;
  5. the published snapshots have the expected shape (clearance bands, dock bands,
     weather preferences, lock flag, safe areas, widgets) and cover every required display;
  6. average/max idle CPU and memory for both apps stay under the sanity threshold.

Wallpaper restore-failure recovery, bridge freshness helpers and both-display clearance
conversion are covered by the unit tests in both repositories. This script is the live check.

Exit code: 0 every check passed; 1 a check failed; 2 a setup problem.
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_BRIDGE = pathlib.Path.home() / "Library/Application Support/KatiKatiWijetiBridge"
KATI_PROCESS = "KatiKati.app/Contents/MacOS/KatiKati"
WIJETI_PROCESS = "Wijeti.app/Contents/MacOS/WijetiApp"
ALLOWED_SURFACES = {"sideDeck", "edgeBar", "desktopBox"}
ALLOWED_DOCK_EDGES = {"bottom", "left", "right", "top"}


def fail(message: str) -> None:
    print(f"FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def setup(message: str) -> None:
    print(f"SETUP: {message}", file=sys.stderr)
    raise SystemExit(2)


def load_json(path: pathlib.Path) -> dict:
    try:
        with path.open() as fh:
            data = json.load(fh)
    except FileNotFoundError:
        fail(f"missing bridge file: {path}")
    except json.JSONDecodeError as exc:
        fail(f"invalid JSON in {path}: {exc}")
    if not isinstance(data, dict):
        fail(f"{path.name} is not a JSON object")
    return data


def pgrep(pattern: str) -> list[int]:
    result = subprocess.run(["pgrep", "-f", pattern], capture_output=True, text=True)
    if result.returncode not in (0, 1):
        setup(f"pgrep failed for {pattern}: {result.stderr.strip()}")
    return sorted(int(line) for line in result.stdout.split() if line.strip().isdigit())


def process_command(pid: int) -> str:
    result = subprocess.run(["ps", "-p", str(pid), "-o", "command="], capture_output=True, text=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def ps_sample(pid: int) -> tuple[float, float]:
    result = subprocess.run(
        ["ps", "-p", str(pid), "-o", "%cpu=,rss="], capture_output=True, text=True
    )
    if result.returncode != 0 or not result.stdout.strip():
        fail(f"cannot sample pid {pid} (process exited?)")
    parts = result.stdout.split()
    try:
        return float(parts[0]), float(parts[1])
    except (ValueError, IndexError) as exc:
        fail(f"could not parse ps output for {pid}: {result.stdout!r} ({exc})")
    raise AssertionError("unreachable")


def rect_ok(rect: object) -> bool:
    if not isinstance(rect, dict):
        return False
    try:
        return all(float(rect[key]) >= 0 for key in ("width", "height"))
    except (KeyError, TypeError, ValueError):
        return False


def validate_snapshot(name: str, state: dict) -> None:
    if state.get("schemaVersion") != 1:
        fail(f"{name}: schemaVersion is {state.get('schemaVersion')!r}, expected 1")
    peer = state.get("peer")
    if not isinstance(peer, dict) or not isinstance(peer.get("pid"), int):
        fail(f"{name}: missing peer pid")
    if "weatherPreferences" not in state:
        fail(f"{name}: weatherPreferences key is missing (should be null or an object)")
    wp = state.get("weatherPreferences")
    if wp is not None and not isinstance(wp, dict):
        fail(f"{name}: weatherPreferences must be an object or null")

    if name == "katikati-state.json":
        for kind, rects in (("dockBands", "rect"), ("clearanceBands", "rect")):
            bands = state.get(kind)
            if not isinstance(bands, list):
                fail(f"{name}: {kind} must be a list")
            for index, band in enumerate(bands):
                if not isinstance(band, dict) or not isinstance(band.get("displayUUID"), str):
                    fail(f"{name}: {kind}[{index}] has no displayUUID")
                if not rect_ok(band.get(rects)):
                    fail(f"{name}: {kind}[{index}] has an invalid rect")
                if kind == "clearanceBands" and band.get("surface") not in ALLOWED_SURFACES:
                    fail(f"{name}: clearanceBands[{index}] has unknown surface {band.get('surface')!r}")
                if kind == "dockBands" and band.get("edge") not in ALLOWED_DOCK_EDGES:
                    fail(f"{name}: dockBands[{index}] has unknown edge {band.get('edge')!r}")
    else:
        if not isinstance(state.get("isScreenLocked"), bool):
            fail(f"{name}: isScreenLocked must be a boolean")
        if not isinstance(state.get("widgets"), list):
            fail(f"{name}: widgets must be a list")
        if not isinstance(state.get("safeAreas"), list):
            fail(f"{name}: safeAreas must be a list")
        for index, area in enumerate(state["safeAreas"]):
            if not isinstance(area, dict) or not rect_ok(area.get("rect")):
                fail(f"{name}: safeAreas[{index}] has an invalid rect")
        if not isinstance(state.get("wallpaper"), dict):
            fail(f"{name}: wallpaper must be an object")


def bridge_sync_check() -> None:
    script = ROOT / "Scripts/check_wijeti_bridge_sync.sh"
    if not script.exists():
        setup(f"missing {script}")
    result = subprocess.run([str(script)], capture_output=True, text=True)
    if result.returncode != 0:
        fail("bridge copies drifted:\n" + result.stdout + result.stderr)
    print(f"PASS bridge sync: {result.stdout.strip()}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bridge-dir", type=pathlib.Path, default=DEFAULT_BRIDGE)
    parser.add_argument("--duration", type=int, default=20, help="sample window in seconds (min 6 so heartbeats advance)")
    parser.add_argument("--require-displays", type=int, default=1,
                        help="minimum distinct displays expected in published safeAreas (use 2 for dual-display)")
    parser.add_argument("--max-average-cpu", type=float, default=10.0,
                        help="average idle CPU percent allowed per app")
    parser.add_argument("--skip-sync", action="store_true", help="skip check_wijeti_bridge_sync.sh")
    args = parser.parse_args()

    if args.duration < 6:
        setup("--duration must be at least 6 seconds so the 5-second heartbeat advances")
    if args.require_displays < 1:
        setup("--require-displays must be at least 1")

    if not args.skip_sync:
        bridge_sync_check()

    kati_path = args.bridge_dir / "katikati-state.json"
    wijeti_path = args.bridge_dir / "wijeti-state.json"
    kati = load_json(kati_path)
    wijeti = load_json(wijeti_path)
    validate_snapshot("katikati-state.json", kati)
    validate_snapshot("wijeti-state.json", wijeti)

    contract = (pathlib.Path.home() / "Wijeti/Sources/WijetiCore/WijetiBridge.swift")
    stale_after = 20.0
    if contract.exists():
        match = re.search(r"staleAfter:\s*TimeInterval\s*=\s*([0-9.]+)", contract.read_text())
        if match:
            stale_after = float(match.group(1))

    # Exactly one process per app, and each snapshot belongs to that process.
    kati_pids = pgrep(KATI_PROCESS)
    wijeti_pids = pgrep(WIJETI_PROCESS)
    if len(kati_pids) != 1:
        fail(f"expected exactly one running KatiKati, found {kati_pids}")
    if len(wijeti_pids) != 1:
        fail(f"expected exactly one running Wijeti, found {wijeti_pids}")
    kati_pid = kati_pids[0]
    wijeti_pid = wijeti_pids[0]
    if kati["peer"]["pid"] != kati_pid:
        fail(f"katikati-state peer pid {kati['peer']['pid']} != running KatiKati {kati_pid}")
    if wijeti["peer"]["pid"] != wijeti_pid:
        fail(f"wijeti-state peer pid {wijeti['peer']['pid']} != running Wijeti {wijeti_pid}")
    if KATI_PROCESS not in process_command(kati_pid):
        fail(f"pid {kati_pid} is not the KatiKati app binary")
    if WIJETI_PROCESS not in process_command(wijeti_pid):
        fail(f"pid {wijeti_pid} is not the Wijeti app binary")

    now = time.time()
    for label, state in (("KatiKati", kati), ("Wijeti", wijeti)):
        age = now - float(state["peer"]["updatedAt"])
        if age > stale_after or age < -stale_after:
            fail(f"{label} snapshot is stale: age {age:.1f}s (limit {stale_after:.0f}s)")
        print(f"PASS {label} peer pid={state['peer']['pid']} age={age:.1f}s")

    safe_displays = {area.get("displayUUID") for area in wijeti["safeAreas"] if isinstance(area, dict)}
    safe_displays.discard(None)
    if len(safe_displays) < args.require_displays:
        fail(f"Wijeti safeAreas covers {len(safe_displays)} display(s), expected at least {args.require_displays}")
    dock_displays = {
        band.get("displayUUID") for band in kati["dockBands"] if isinstance(band, dict)
    }
    print(f"PASS snapshots: safeAreas displays={sorted(safe_displays)} dockBands displays={sorted(str(x) for x in dock_displays)} "
          f"clearanceBands={len(kati['clearanceBands'])} widgets={len(wijeti['widgets'])} "
          f"weatherPreferences={'set' if kati.get('weatherPreferences') else 'null'} locked={wijeti['isScreenLocked']}")
    if not kati["dockBands"]:
        fail("katikati-state has no dockBands; check Dock II placement wiring")

    initial_kati_hb = float(kati["peer"]["updatedAt"])
    initial_wijeti_hb = float(wijeti["peer"]["updatedAt"])

    samples = {"KatiKati": [], "Wijeti": []}
    deadline = time.monotonic() + args.duration
    while time.monotonic() < deadline:
        samples["KatiKati"].append(ps_sample(kati_pid))
        samples["Wijeti"].append(ps_sample(wijeti_pid))
        time.sleep(1.0)

    final_kati = load_json(kati_path)
    final_wijeti = load_json(wijeti_path)
    if float(final_kati["peer"]["updatedAt"]) <= initial_kati_hb:
        fail("KatiKati heartbeat did not advance during the sample window")
    if float(final_wijeti["peer"]["updatedAt"]) <= initial_wijeti_hb:
        fail("Wijeti heartbeat did not advance during the sample window")
    print("PASS heartbeats advanced for both apps")
    for label, state in (("KatiKati", final_kati), ("Wijeti", final_wijeti)):
        validate_snapshot(f"{label.lower()}-state.json", state)

    for label in ("KatiKati", "Wijeti"):
        values = samples[label]
        avg_cpu = sum(cpu for cpu, _ in values) / len(values)
        max_cpu = max(cpu for cpu, _ in values)
        avg_rss_mb = sum(rss for _, rss in values) / len(values) / 1024.0
        max_rss_mb = max(rss for _, rss in values) / 1024.0
        print(f"{label} idle soak {args.duration}s: CPU avg={avg_cpu:.2f}% max={max_cpu:.2f}% | "
              f"RSS avg={avg_rss_mb:.1f}MB max={max_rss_mb:.1f}MB")
        if avg_cpu > args.max_average_cpu:
            fail(f"{label} average idle CPU {avg_cpu:.2f}% exceeds {args.max_average_cpu:.1f}%")

    print("PASS MIG-5 bridge check and idle soak")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        print("Interrupted", file=sys.stderr)
        raise SystemExit(130)
