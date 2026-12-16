#!/usr/bin/env python3
"""The parts every `Scripts/live_check_*.py` needs, in one place.

These checks drive a real app on a real desktop, so they all repeat the same few steps: run a
command, poll until a screen state appears, and compile a small Swift helper. Two lessons are baked
in here instead of being rediscovered per script:

- A helper that is rebuilt only when its source text changed. `swiftc` takes seconds, and a check
  that rebuilds on every run is a check people stop running.
- Polling with a deadline, and one last read at the deadline. A fixed `sleep` is either too short
  (a flaky check) or wasted time on every run.

LaunchServices is not here: the app-registration rules live with the one check that installs a
stand-in bundle (`live_check_native_hidden.py`), because they are about that check's app, not about scripts.
"""
from __future__ import annotations

import pathlib
import subprocess
import time


def run(*cmd: str, timeout: float = 60) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def wait_until(predicate, timeout: float) -> bool:
    """Poll until the predicate holds; check once more at the deadline."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        if predicate():
            return True
        time.sleep(0.4)
    return predicate()


def compile_swift(source_text: str, source: pathlib.Path, binary: pathlib.Path) -> pathlib.Path:
    """Build `source_text` into `binary`, reusing the binary while the text and the file agree."""
    source.parent.mkdir(parents=True, exist_ok=True)
    if (binary.exists() and source.exists() and source.read_text() == source_text
            and binary.stat().st_mtime >= source.stat().st_mtime):
        return binary
    source.write_text(source_text)
    built = run('xcrun', 'swiftc', '-O', str(source), '-o', str(binary), timeout=180)
    if built.returncode != 0:
        raise RuntimeError(f'swiftc failed:\n{built.stderr}')
    return binary
