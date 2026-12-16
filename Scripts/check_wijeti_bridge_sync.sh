#!/usr/bin/env bash
# Fails when KatiKati's vendored bridge contract drifts from Wijeti's canonical copy.
# Canonical:      <Wijeti>/Sources/WijetiCore/WijetiBridge.swift
# Vendored copy:  KatiKati/Vendor/WijetiBridge/WijetiBridge.swift
# WIJETI_REPO may point at the Wijeti checkout when it is not a sibling of this repo.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ -z "${WIJETI_REPO:-}" ]; then
    if [ -d "$HOME/Wijeti/Sources" ]; then WIJETI_REPO="$HOME/Wijeti"; else WIJETI_REPO="$ROOT/../Wijeti"; fi
fi
CANONICAL="$WIJETI_REPO/Sources/WijetiCore/WijetiBridge.swift"
VENDORED="$ROOT/Vendor/WijetiBridge/WijetiBridge.swift"

if [ ! -f "$CANONICAL" ]; then
    echo "check_wijeti_bridge_sync: canonical copy not found at $CANONICAL (set WIJETI_REPO)" >&2
    exit 1
fi
if [ ! -f "$VENDORED" ]; then
    echo "check_wijeti_bridge_sync: vendored copy not found at $VENDORED" >&2
    exit 1
fi

if cmp -s "$CANONICAL" "$VENDORED"; then
    echo "check_wijeti_bridge_sync: OK ($(shasum -a 256 "$VENDORED" | awk '{print $1}'))"
    exit 0
fi

echo "check_wijeti_bridge_sync: drift detected — copy canonical file verbatim:" >&2
echo "  cp \"$CANONICAL\" \"$VENDORED\"" >&2
diff -u "$CANONICAL" "$VENDORED" >&2 || true
exit 1
