#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/clean_stale_install.sh"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
incoming="$temp/Incoming.app"
destination="$temp/Installed.app"
previous="$temp/Previous"
mkdir -p "$destination" "$incoming/Contents/MacOS"
printf 'original\n' > "$destination/marker"

if replace_verified_katikati "$incoming" "$destination" "$previous" 2>/dev/null; then
  echo "Accepted an unsigned stage" >&2
  exit 1
fi
[[ -f "$destination/marker" && ! -e "$previous" ]]

cp /bin/echo "$incoming/Contents/MacOS/TestApp"
cat > "$incoming/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.katikati.rollback-test</string>
<key>CFBundleExecutable</key><string>TestApp</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
/usr/bin/codesign --force --sign - "$incoming"

mv() {
  if [[ "$1" == "$incoming" && "$2" == "$destination" ]]; then return 1; fi
  command mv "$@"
}
if replace_verified_katikati "$incoming" "$destination" "$previous"; then
  echo "The injected replacement error was ignored" >&2
  exit 1
fi
[[ -f "$destination/marker" && ! -e "$previous" ]]
unset -f mv

replace_verified_katikati "$incoming" "$destination" "$previous"
[[ -f "$previous/marker" && -f "$destination/Contents/MacOS/TestApp" ]]
echo "Installer verification, failed replacement rollback, and backup retention passed."
