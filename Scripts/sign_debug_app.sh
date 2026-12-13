#!/bin/bash
# Signs a built Debug copy with the local code-signing identity so macOS keeps the
# Accessibility grant across rebuilds.
#
# An ad-hoc signature ("-") is a hash of the binary: every rebuild changes it, and macOS reads
# the new build as a different app, so the Accessibility permission is dropped each time. The
# local identity gives the app a stable designated requirement instead.
#
# Usage: Scripts/sign_debug_app.sh [path/to/KatiKati.app]
set -euo pipefail

IDENTITY="${KATIKATI_SIGN_IDENTITY:-KatiKati Local Code Signing}"
APP="${1:-$(cd "$(dirname "$0")/.." && pwd)/build/DerivedData/Build/Products/Debug/KatiKati.app}"

if [ ! -d "$APP" ]; then
  echo "No app at $APP" >&2
  exit 1
fi

if security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\""; then
  echo "Signing with \"$IDENTITY\""
  codesign --force --deep --sign "$IDENTITY" "$APP"
else
  echo "Identity \"$IDENTITY\" is not in the keychain." >&2
  echo "Create it in Keychain Access (Certificate Assistant > Create a Certificate, type Code Signing)," >&2
  echo "or set KATIKATI_SIGN_IDENTITY to another identity." >&2
  echo "Falling back to an ad-hoc signature: Accessibility will be dropped on the next rebuild." >&2
  codesign --force --deep --sign - "$APP"
fi

codesign --verify --strict "$APP"
echo "Designated requirement:"
codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p'
