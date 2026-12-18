#!/usr/bin/env python3
"""
Repeatable hardware & idle-regression check for KatiKati's modular notch.

Follows Scripts/check_mig5_bridge.py conventions:
  exit 0 = all checks passed
  exit 1 = threshold or posture assertion failed
  exit 2 = environment/setup problem (app not running, multiple instances)

Checks:
  1. Exactly one running KatiKati instance.
  2. Connected display inventory (built-in vs external count via system_profiler).
  3. 1 Hz idle soak measuring average %CPU and peak RSS (MB) against thresholds.
  4. Optional JSON report written to --json for release receipts.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time


def run(cmd: list[str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, text=True, capture_output=True, check=False)


def find_katikati_pids() -> list[int]:
    res = run(["pgrep", "-x", "KatiKati"])
    if res.returncode != 0:
        return []
    return [int(line) for line in res.stdout.splitlines() if line.strip().isdigit()]


def sample_process(pid: int) -> tuple[float, float] | None:
    res = run(["ps", "-p", str(pid), "-o", "%cpu=,rss="])
    if res.returncode != 0 or not res.stdout.strip():
        return None
    parts = res.stdout.strip().split()
    if len(parts) < 2:
        return None
    return float(parts[0]), float(parts[1]) / 1024.0


def display_inventory() -> list[dict[str, object]]:
    res = run(["system_profiler", "SPDisplaysDataType", "-json"])
    if res.returncode != 0:
        return []
    try:
        payload = json.loads(res.stdout)
    except Exception:
        return []
    displays: list[dict[str, object]] = []
    for gpu in payload.get("SPDisplaysDataType", []):
        for disp in gpu.get("spdisplays_ndrvs", []):
            displays.append({
                "name": disp.get("_name", "Unknown"),
                "resolution": disp.get("_spdisplays_resolution", ""),
                "builtin": disp.get("spdisplays_connection_type") == "spdisplays_internal",
                "main": disp.get("spdisplays_main") == "spdisplays_yes",
            })
    return displays


def main() -> int:
    parser = argparse.ArgumentParser(description="Modular notch hardware & idle soak check")
    parser.add_argument("--duration", type=int, default=15, help="Idle soak duration in seconds")
    parser.add_argument("--max-average-cpu", type=float, default=3.0, help="Maximum average %CPU threshold")
    parser.add_argument("--max-mem-mb", type=float, default=300.0, help="Maximum peak RSS in MB")
    parser.add_argument("--json", dest="json_path", default=None, help="Optional JSON output path")
    args = parser.parse_args()

    pids = find_katikati_pids()
    if len(pids) == 0:
        print("SETUP: KatiKati is not running (launch signed app via Scripts/build_and_run.sh run)", file=sys.stderr)
        return 2
    if len(pids) > 1:
        print(f"SETUP: multiple KatiKati instances running: {pids}", file=sys.stderr)
        return 2

    pid = pids[0]
    displays = display_inventory()
    cpus: list[float] = []
    mems: list[float] = []

    for _ in range(max(1, args.duration)):
        sample = sample_process(pid)
        if sample is None:
            print("FAIL: KatiKati exited during idle soak", file=sys.stderr)
            return 1
        cpus.append(sample[0])
        mems.append(sample[1])
        time.sleep(1.0)

    avg_cpu = round(sum(cpus) / len(cpus), 2)
    peak_mem = round(max(mems), 1)
    summary = {
        "pid": pid,
        "duration_s": len(cpus),
        "average_cpu_pct": avg_cpu,
        "peak_rss_mb": peak_mem,
        "displays": displays,
        "thresholds": {
            "max_average_cpu": args.max_average_cpu,
            "max_mem_mb": args.max_mem_mb,
        },
    }

    if args.json_path:
        with open(args.json_path, "w", encoding="utf-8") as f:
            json.dump(summary, f, indent=2)

    print(
        f"check_notch_hardware.py: pid={pid} displays={len(displays)} "
        f"avg_cpu={avg_cpu}% (limit {args.max_average_cpu}%) "
        f"peak_rss={peak_mem}MB (limit {args.max_mem_mb}MB)"
    )

    failures = []
    if avg_cpu > args.max_average_cpu:
        failures.append(f"average_cpu_pct={avg_cpu} > {args.max_average_cpu}")
    if peak_mem > args.max_mem_mb:
        failures.append(f"peak_rss_mb={peak_mem} > {args.max_mem_mb}")
    if failures:
        print("FAIL: " + "; ".join(failures), file=sys.stderr)
        return 1

    print("check_notch_hardware.py: PASS ✓")
    return 0


if __name__ == "__main__":
    sys.exit(main())
