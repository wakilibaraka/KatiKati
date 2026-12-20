#!/usr/bin/env bash
# Build, sign, notarize, and package KatiKati for public distribution.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/KatiKati.xcodeproj"
SCHEME="KatiKati"
ENTITLEMENTS="$ROOT/Resources/KatiKati.entitlements"
LICENSE_FILE="$ROOT/LICENSE"
NOTICE_FILE="$ROOT/NOTICE"

APP_NAME="KatiKati"
VOL_NAME="KatiKati"

DD="$ROOT/build/ReleaseDD"
DIST="$ROOT/dist"
PRODUCTS="$DD/Build/Products/Release"
BUILD_LOG="${TMPDIR:-/tmp}/katikati-package-build.log"
TEST_LOG="${TMPDIR:-/tmp}/katikati-package-tests.log"

DEVELOPER_ID_APPLICATION="${DEVELOPER_ID_APPLICATION:-}"
NOTARY_KEYCHAIN_PROFILE="${NOTARY_KEYCHAIN_PROFILE:-katikati-notary}"

TEMP_ROOT=""
DMG_ATTACHED_DEV=""

cleanup() {
  if [[ -n "$DMG_ATTACHED_DEV" ]]; then
    hdiutil detach "$DMG_ATTACHED_DEV" -quiet 2>/dev/null || hdiutil detach "$DMG_ATTACHED_DEV" -force -quiet 2>/dev/null || true
    DMG_ATTACHED_DEV=""
  fi
  if [[ -n "$TEMP_ROOT" && -d "$TEMP_ROOT" ]]; then
    rm -rf "$TEMP_ROOT"
  fi
}
trap cleanup EXIT

generate_dmg_background() {
  local out_png="$1"
  mkdir -p "$(dirname "$out_png")"
  python3 - "$out_png" <<'PY'
import struct, sys, zlib

w, h = 660, 400
out_path = sys.argv[1]

def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

rows = bytearray()
for y in range(h):
    rows.append(0)  # filter type None
    ty = y / float(h - 1)
    for x in range(w):
        tx = x / float(w - 1)
        # Soft dark slate vertical gradient with twin icon halo highlights.
        base_r = 22.0 + (1.0 - ty) * 10.0 + tx * 4.0
        base_g = 25.0 + (1.0 - ty) * 11.0 + tx * 6.0
        base_b = 34.0 + (1.0 - ty) * 16.0 + tx * 10.0
        d1 = ((x - 175) ** 2 + (y - 195) ** 2) ** 0.5
        d2 = ((x - 485) ** 2 + (y - 195) ** 2) ** 0.5
        glow = max(0.0, 1.0 - d1 / 120.0) * 16.0 + max(0.0, 1.0 - d2 / 120.0) * 14.0
        # Subtle chevron arrow in center (x=312..348, y around 195).
        ax, ay = x - 330, abs(y - 195)
        is_arrow = (-12 <= ax <= 12) and (abs(ax + ay - 8) <= 2.2) and ay <= 14
        r = min(255, int(base_r + glow + (80 if is_arrow else 0)))
        g = min(255, int(base_g + glow * 1.15 + (95 if is_arrow else 0)))
        b = min(255, int(base_b + glow * 1.45 + (120 if is_arrow else 0)))
        rows.extend((r, g, b))

ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
idat = zlib.compress(bytes(rows), level=6)
with open(out_path, "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n")
    f.write(chunk(b"IHDR", ihdr))
    f.write(chunk(b"IDAT", idat))
    f.write(chunk(b"IEND", b""))
PY
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

require_command() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

# strip_release_binary / verify_release_binary, shared with install_local_release.sh.
source "$ROOT/Scripts/lib/release_binary.sh"

build_setting() {
  local key="$1"
  awk -F ' = ' -v key="$key" '
    {
      name = $1
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", name)
      if (name == key) {
        print $2
        exit
      }
    }
  ' <<<"$BUILD_SETTINGS"
}

require_resolved_value() {
  local label="$1"
  local value="$2"
  if [[ -z "$value" || "$value" == *'$('* || "$value" == *'<'* || "$value" == *'>'* ]]; then
    die "$label is empty or unresolved: ${value:-<empty>}"
  fi
}

# The secure timestamp comes from Apple's timestamp server, which intermittently answers
# "The timestamp service is not available." from this network. Only that answer is
# retried; any other codesign failure stops the run as before.
codesign_with_timestamp() {
  local output attempt
  for attempt in 1 2 3; do
    if output="$(codesign "$@" 2>&1)"; then
      [[ -z "$output" ]] || printf '%s\n' "$output"
      return 0
    fi
    printf '%s\n' "$output" >&2
    [[ "$output" == *"The timestamp service is not available."* ]] || die "codesign failed: ${*: -1}"
    [[ "$attempt" -lt 3 ]] || die "timestamp service unavailable after 3 attempts: ${*: -1}"
    echo "    timestamp service unavailable (attempt $attempt); retrying"
    sleep 5
  done
}

notarize_and_require_acceptance() {
  local artifact="$1"
  local receipt="$2"
  local label="$3"
  local submission="${receipt%.json}-submit.json"
  local id status

  echo "==> Notarizing $label"
  # Submit and wait are two steps on purpose. With a single `submit --wait` the
  # submission id only exists inside the JSON that has not been written yet, so
  # a run that looks hung cannot be inspected without `notarytool history`.
  # A team's first-ever submission really can take ~45 minutes (measured
  # 2026-08-19); later ones land in about a minute.
  # The upload to Apple's S3 bucket aborts intermittently from this network
  # (`abortedUpload ... deadlineExceeded`, with or without the local proxy), so
  # only the upload is retried. A verdict other than Accepted is never retried.
  local attempt
  for attempt in 1 2 3; do
    if xcrun notarytool submit "$artifact" \
      --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
      --output-format json >"$submission"; then
      break
    fi
    [[ ! -s "$submission" ]] || cat "$submission" >&2
    [[ "$attempt" -lt 3 ]] || die "$label notarization request failed after 3 upload attempts"
    echo "    upload attempt $attempt failed; retrying"
  done

  id="$(plutil -extract id raw -o - "$submission" 2>/dev/null || true)"
  if [[ -z "$id" ]]; then
    cat "$submission" >&2
    die "$label notarization returned no submission id"
  fi
  echo "    submission id: $id"
  echo "    waiting for Apple; from another shell you can follow it with:"
  echo "      xcrun notarytool wait $id --keychain-profile $NOTARY_KEYCHAIN_PROFILE"

  if ! xcrun notarytool wait "$id" \
    --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" \
    --output-format json >"$receipt"; then
    [[ ! -s "$receipt" ]] || cat "$receipt" >&2
    die "$label notarization wait failed (submission $id)"
  fi

  status="$(plutil -extract status raw -o - "$receipt" 2>/dev/null || true)"
  if [[ "$status" != "Accepted" ]]; then
    cat "$receipt" >&2
    # Apple's reason for a rejection lives only in the log, not in the receipt.
    xcrun notarytool log "$id" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" >&2 2>&1 || true
    die "$label notarization status was ${status:-unknown}, expected Accepted (submission $id)"
  fi
}

verify_developer_id_signature() {
  local artifact="$1"
  local label="$2"
  local require_runtime="$3"
  local details requirement team_id flags authority timestamp

  details="$(codesign -dvvv "$artifact" 2>&1)"
  team_id="$(sed -n 's/^TeamIdentifier=//p' <<<"$details")"
  flags="$(sed -n 's/^CodeDirectory .* flags=\([^ ]*\).*/\1/p' <<<"$details")"
  authority="$(sed -n 's/^Authority=//p' <<<"$details" | head -n 1)"
  timestamp="$(sed -n 's/^Timestamp=//p' <<<"$details")"
  [[ "$authority" == "$DEVELOPER_ID_APPLICATION" ]] || die "$label authority is '$authority', expected '$DEVELOPER_ID_APPLICATION'"
  [[ "$team_id" == "$EXPECTED_TEAM_ID" ]] || die "$label TeamIdentifier is '${team_id:-not set}', expected '$EXPECTED_TEAM_ID'"
  [[ -n "$timestamp" ]] || die "$label is missing a secure timestamp"
  if [[ "$require_runtime" == "yes" && "$flags" != *runtime* ]]; then
    die "$label is missing the hardened runtime flag"
  fi

  requirement="$(codesign -d -r- "$artifact" 2>&1)"
  grep -Fq 'designated =>' <<<"$requirement" || die "$label has no designated requirement"
  if grep -Eiq 'cdhash' <<<"$requirement"; then
    die "$label designated requirement is CDHash-bound"
  fi

  printf '    %s: TeamIdentifier=%s, flags=%s, secure timestamp present\n' "$label" "$team_id" "$flags"
}

# Read the Sparkle keys back OUT of the signed app, the same way the entitlements check
# does. A missing feed URL or public key does not fail the build, it ships an app that
# silently never updates - and every user who installs it is stuck until they notice.
verify_sparkle_configuration() {
  local app="$1"
  local plist="$app/Contents/Info.plist"
  local feed key

  feed="$(/usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$plist" 2>/dev/null || true)"
  key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist" 2>/dev/null || true)"
  [[ "$feed" == https://* ]] || die "signed app has no https SUFeedURL (got: ${feed:-<missing>})"
  [[ -n "$key" ]] || die "signed app has no SUPublicEDKey"

  # The updater must be signed by us too, or Sparkle refuses to launch it.
  local updater="$app/Contents/Frameworks/Sparkle.framework/Versions/B/Updater.app"
  [[ -d "$updater" ]] || die "signed app is missing Sparkle's Updater.app"
  verify_developer_id_signature "$updater" "Sparkle Updater.app" yes

  printf '    Sparkle: feed=%s, public key present\n' "$feed"
}

verify_app() {
  local app="$1"
  local bundle_version bundle_build archs
  local signed_entitlements="$TEMP_ROOT/signed-entitlements.plist"

  codesign --verify --deep --strict --verbose=2 "$app"
  verify_developer_id_signature "$app" "signed app" yes

  if ! codesign -d --entitlements - --xml "$app" >"$signed_entitlements" 2>/dev/null; then
    die "could not read entitlements from signed app"
  fi
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.automation.apple-events' "$signed_entitlements" 2>/dev/null || true)" != "true" ]]; then
    die "signed app is missing the Apple Events automation entitlement"
  fi

  bundle_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" 2>/dev/null || true)"
  bundle_build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$app/Contents/Info.plist" 2>/dev/null || true)"
  [[ "$bundle_version" == "$VERSION" ]] || die "app version is $bundle_version, expected $VERSION"
  [[ "$bundle_build" == "$BUILD_NUMBER" ]] || die "app build is $bundle_build, expected $BUILD_NUMBER"

  archs="$(lipo -archs "$app/Contents/MacOS/$EXECUTABLE_NAME")"
  [[ " $archs " == *' arm64 '* ]] || die "app executable is missing arm64"
  [[ " $archs " == *' x86_64 '* ]] || die "app executable is missing x86_64"
  verify_release_binary "$app/Contents/MacOS/$EXECUTABLE_NAME" \
    || die "app executable carries coverage instrumentation or a symbol table"
  cmp -s "$LICENSE_FILE" "$app/Contents/Resources/LICENSE" || die "app bundle is missing the exact GPL license text"

  cmp -s "$NOTICE_FILE" "$app/Contents/Resources/NOTICE" || die "app bundle is missing the exact third-party notices"

  printf '    signed app: archs=%s, GPL license and notices present\n' "$archs"
}

verify_app_gatekeeper() {
  local app="$1"
  xcrun stapler validate -v "$app"
  spctl --assess --type execute --verbose=4 "$app"
}

verify_zip() {
  local zip="$1"
  local extracted="$TEMP_ROOT/zip-verification"

  rm -rf "$extracted"
  mkdir -p "$extracted"
  ditto -x -k "$zip" "$extracted"
  [[ -d "$extracted/$APP_NAME.app" ]] || die "final ZIP does not contain $APP_NAME.app"
  verify_app "$extracted/$APP_NAME.app"
  verify_app_gatekeeper "$extracted/$APP_NAME.app"
}

verify_dmg() {
  local dmg="$1"
  codesign --verify --strict --verbose=2 "$dmg"
  verify_developer_id_signature "$dmg" "signed DMG" no
  xcrun stapler validate -v "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
}

# Credential checks intentionally happen before clean/build or replacing dist/.
for command_name in awk cmp codesign ditto grep hdiutil lipo nm plutil security sed shasum size spctl xcodebuild xcrun; do
  require_command "$command_name"
done
[[ -f "$PROJECT/project.pbxproj" ]] || die "Xcode project not found: $PROJECT"
[[ -f "$ENTITLEMENTS" ]] || die "entitlements file not found: $ENTITLEMENTS"
[[ -f "$LICENSE_FILE" ]] || die "GPL license file not found: $LICENSE_FILE"
[[ -f "$NOTICE_FILE" ]] || die "third-party notices not found: $NOTICE_FILE"
plutil -lint "$ENTITLEMENTS" >/dev/null || die "invalid entitlements plist: $ENTITLEMENTS"
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.automation.apple-events' "$ENTITLEMENTS" 2>/dev/null || true)" != "true" ]]; then
  die "entitlements must enable com.apple.security.automation.apple-events"
fi

[[ "$DEVELOPER_ID_APPLICATION" == 'Developer ID Application: '* ]] || die "DEVELOPER_ID_APPLICATION must name a Developer ID Application certificate"
EXPECTED_TEAM_ID="${DEVELOPER_ID_APPLICATION##*(}"
EXPECTED_TEAM_ID="${EXPECTED_TEAM_ID%)}"
[[ "$EXPECTED_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || die "could not parse a 10-character Team ID from DEVELOPER_ID_APPLICATION"
IDENTITIES="$(security find-identity -v -p codesigning 2>&1)"
grep -Fq "\"$DEVELOPER_ID_APPLICATION\"" <<<"$IDENTITIES" || die "Developer ID Application identity is not installed or not valid: $DEVELOPER_ID_APPLICATION"

[[ -n "$NOTARY_KEYCHAIN_PROFILE" ]] || die "NOTARY_KEYCHAIN_PROFILE is required"
if ! NOTARY_PREFLIGHT="$(xcrun notarytool history --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --output-format json 2>&1)"; then
  die "notarytool profile '$NOTARY_KEYCHAIN_PROFILE' is missing, invalid, or unavailable"
fi
unset NOTARY_PREFLIGHT

# -derivedDataPath must match the build below. Without it xcodebuild resolves the
# Swift package dependencies into the *default* DerivedData, which has nothing to do
# with this build: on a cold default location that means cloning Sparkle from GitHub
# while holding the SwiftPM cache lock, and the preflight hangs for minutes and then
# dies with "could not resolve Release build settings" (2026-08-25, v0.9.7).
BUILD_SETTINGS="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$DD" -showBuildSettings 2>/dev/null)" \
  || die "could not resolve Release build settings"
VERSION="$(build_setting MARKETING_VERSION)"
BUILD_NUMBER="$(build_setting CURRENT_PROJECT_VERSION)"
FULL_PRODUCT_NAME="$(build_setting FULL_PRODUCT_NAME)"
EXECUTABLE_NAME="$(build_setting EXECUTABLE_NAME)"
require_resolved_value MARKETING_VERSION "$VERSION"
require_resolved_value CURRENT_PROJECT_VERSION "$BUILD_NUMBER"
require_resolved_value FULL_PRODUCT_NAME "$FULL_PRODUCT_NAME"
require_resolved_value EXECUTABLE_NAME "$EXECUTABLE_NAME"
echo "==> Release $VERSION ($BUILD_NUMBER)"
echo "==> Signing identity: $DEVELOPER_ID_APPLICATION"
echo "==> Notary profile: $NOTARY_KEYCHAIN_PROFILE"

# Release gates (2026-09-05). Both run before anything is built or replaced, and neither
# has a skip switch on purpose: a missing zh-Hans key is invisible at compile time and
# already cost a version number (v0.9.8), and nothing else ever ran the unit tests
# before a tag. Same -derivedDataPath as the Release build so SwiftPM resolves once.
echo "==> Gate: localization catalog"
require_command python3
python3 "$ROOT/Scripts/check_localization.py" || die "localization check failed - fix the catalog before packaging"
echo "==> Gate: debug-switch registry"
python3 "$ROOT/Scripts/check_debug_switches.py" || die "debug-switch registry check failed - register every DOCK_* switch in Core/Support/DebugSwitch.swift"

echo "==> Gate: unit tests (log: $TEST_LOG)"
if ! xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
  -derivedDataPath "$DD" -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO >"$TEST_LOG" 2>&1; then
  grep -E 'error: -\[|Executed [0-9]+ tests' "$TEST_LOG" | tail -n 20 >&2 || true
  die "unit tests failed - see $TEST_LOG"
fi
grep -E 'Executed [0-9]+ tests, with 0 failures' "$TEST_LOG" | tail -n 1
python3 "$ROOT/Scripts/check_availability_warnings.py" "$TEST_LOG" \
  || die "build log has cross-version conformance warnings - they crash at launch on the minimum supported macOS"

TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/katikati-release.XXXXXX")"
STAGE="$TEMP_ROOT/stage"
DMG_STAGE="$TEMP_ROOT/dmg-stage"
NEW_DIST="$TEMP_ROOT/dist"
mkdir -p "$STAGE" "$DMG_STAGE" "$NEW_DIST"

echo "==> Building unsigned universal Release (x86_64 + arm64)"
# CLANG_COVERAGE_MAPPING=NO: the scheme's test action otherwise instruments this build
# too (see Scripts/lib/release_binary.sh). The unit-test gate above keeps coverage.
if ! xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -derivedDataPath "$DD" \
  ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO \
  CLANG_COVERAGE_MAPPING=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" DEVELOPMENT_TEAM="" \
  clean build >"$BUILD_LOG" 2>&1; then
  die "Release build failed; see $BUILD_LOG"
fi

# The authoritative pass: this is the only clean build in the run, so every file is
# recompiled and every conformance-availability warning is printed. A warning here means
# the app segfaults at launch on the deployment target - it shipped that way in 0.11.0-0.11.2.
python3 "$ROOT/Scripts/check_availability_warnings.py" "$BUILD_LOG" \
  || die "Release build log has cross-version conformance warnings - fix them before packaging"

BUILT_APP="$PRODUCTS/$FULL_PRODUCT_NAME"
[[ -d "$BUILT_APP" ]] || die "built app not found: $BUILT_APP"
APP="$STAGE/$APP_NAME.app"
ditto "$BUILT_APP" "$APP"

# Strip the staged copy only; the DerivedData original and its dSYM stay untouched.
echo "==> Stripping the main executable"
strip_release_binary "$APP/Contents/MacOS/$EXECUTABLE_NAME" || die "could not strip the main executable"
verify_release_binary "$APP/Contents/MacOS/$EXECUTABLE_NAME" \
  || die "main executable carries coverage instrumentation or a symbol table"

# Sparkle ships nested code inside its framework. A single codesign of the outer app
# does NOT reach it, and notarization rejects unsigned nested Mach-O outright, so the
# framework has to be signed from the inside out before the app itself.
SPARKLE_FRAMEWORK="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPARKLE_FRAMEWORK" ]]; then
  # The two XPC services only exist for sandboxed hosts (SUEnableDownloaderService /
  # SUEnableInstallerLauncherService). This app is not sandboxed, so they are dead weight
  # and two more things to sign and notarize. Removing them must happen BEFORE the
  # framework is signed, or the seal no longer matches its own contents.
  rm -rf "$SPARKLE_FRAMEWORK/Versions/B/XPCServices"

  echo "==> Signing Sparkle's nested code (inside out)"
  # Order matters: every nested bundle first, the framework last. Do not use --deep;
  # it is deprecated and applies the wrong entitlements to nested code.
  for nested in \
    "$SPARKLE_FRAMEWORK/Versions/B/Updater.app" \
    "$SPARKLE_FRAMEWORK/Versions/B/Autoupdate"; do
    [[ -e "$nested" ]] || die "Sparkle is missing expected nested code: $nested"
    codesign_with_timestamp --force \
      --sign "$DEVELOPER_ID_APPLICATION" \
      --options runtime \
      --timestamp \
      "$nested"
  done
  codesign_with_timestamp --force \
    --sign "$DEVELOPER_ID_APPLICATION" \
    --options runtime \
    --timestamp \
    "$SPARKLE_FRAMEWORK"
else
  die "Sparkle.framework is not embedded in the built app"
fi

echo "==> Signing app with hardened runtime and secure timestamp"
codesign_with_timestamp --force \
  --sign "$DEVELOPER_ID_APPLICATION" \
  --options runtime \
  --timestamp \
  --entitlements "$ENTITLEMENTS" \
  "$APP"
verify_app "$APP"
verify_sparkle_configuration "$APP"

NOTARY_ZIP="$TEMP_ROOT/KatiKati-$VERSION-notarization.zip"
ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"
notarize_and_require_acceptance "$NOTARY_ZIP" "$TEMP_ROOT/app-notary.json" "app archive"

echo "==> Stapling and assessing app"
xcrun stapler staple -v "$APP"
verify_app "$APP"
verify_app_gatekeeper "$APP"

echo "==> Creating final Homebrew ZIP"
ZIP="$NEW_DIST/KatiKati-$VERSION.zip"
(cd "$STAGE" && ditto -c -k --keepParent "$APP_NAME.app" "$ZIP")
verify_zip "$ZIP"

echo "==> Creating and signing DMG"
ditto "$APP" "$DMG_STAGE/$APP_NAME.app"
cp "$LICENSE_FILE" "$DMG_STAGE/LICENSE"
ln -s /Applications "$DMG_STAGE/Applications"
cmp -s "$LICENSE_FILE" "$DMG_STAGE/LICENSE" || die "DMG stage is missing the exact GPL license text"
DMG="$NEW_DIST/KatiKati-$VERSION.dmg"
RW_DMG="$TEMP_ROOT/$APP_NAME-$VERSION-rw.dmg"

if generate_dmg_background "$DMG_STAGE/.background/background.png" && [[ "${KATIKATI_PLAIN_DMG:-0}" != "1" ]]; then
  hdiutil create -volname "$VOL_NAME" -srcfolder "$DMG_STAGE" -ov -format UDRW -fs HFS+ "$RW_DMG" >/dev/null
  ATTACH_OUT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG")"
  DMG_ATTACHED_DEV="$(awk '/^\/dev\// { print $1; exit }' <<<"$ATTACH_OUT")"
  MOUNT_POINT="$(sed -n 's/.*\(\/Volumes\/.*\)$/\1/p' <<<"$ATTACH_OUT" | head -n 1)"
  if [[ -n "$MOUNT_POINT" ]] && command -v osascript >/dev/null 2>&1; then
    VOL_BASENAME="$(basename "$MOUNT_POINT")"
    osascript >/dev/null 2>&1 <<OSA || echo "    warning: skipped Finder DMG layout (headless/unavailable)"
tell application "Finder"
  tell disk "$VOL_BASENAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {180, 140, 840, 540}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    try
      set background picture of viewOptions to file ".background:background.png"
    end try
    set position of item "$APP_NAME.app" of container window to {175, 195}
    set position of item "Applications" of container window to {485, 195}
    set position of item "LICENSE" of container window to {330, 330}
    close
    open
    update without registering applications
    delay 1
  end tell
end tell
OSA
  fi
  sync
  if [[ -n "$DMG_ATTACHED_DEV" ]]; then
    hdiutil detach "$DMG_ATTACHED_DEV" -quiet || hdiutil detach "$DMG_ATTACHED_DEV" -force -quiet
    DMG_ATTACHED_DEV=""
  fi
  # ULMO (LZMA) opens on macOS 10.15+; the deployment target is 12. The ZIP stays as is.
  hdiutil convert "$RW_DMG" -format ULMO -ov -o "$DMG" >/dev/null
else
  # Fallback / KATIKATI_PLAIN_DMG=1: ULMO directly from DMG_STAGE.
  hdiutil create -volname "$VOL_NAME" -srcfolder "$DMG_STAGE" -ov -format ULMO "$DMG" >/dev/null
fi
codesign_with_timestamp --force --sign "$DEVELOPER_ID_APPLICATION" --timestamp "$DMG"
codesign --verify --strict --verbose=2 "$DMG"

notarize_and_require_acceptance "$DMG" "$TEMP_ROOT/dmg-notary.json" "DMG"

echo "==> Stapling and assessing DMG"
xcrun stapler staple -v "$DMG"
verify_dmg "$DMG"

echo "==> Checksums"
(cd "$NEW_DIST" && shasum -a 256 ./*.dmg ./*.zip)

# The appcast entry needs an EdDSA signature over the exact zip we just produced.
# The private key lives only in the login keychain of whoever runs this script; if it is
# gone, every already-installed copy loses auto-update permanently (a new key means a new
# SUPublicEDKey, which only reaches users through a manual reinstall). See Docs/29.
echo "==> Sparkle update signature (paste into appcast.xml)"
SIGN_UPDATE="$(find "$DD/SourcePackages/artifacts" -name sign_update -type f 2>/dev/null | head -n 1)"
[[ -x "$SIGN_UPDATE" ]] || die "sign_update not found under $DD/SourcePackages/artifacts (was the Sparkle package resolved?)"
"$SIGN_UPDATE" "$ZIP" || die "sign_update failed - is the Sparkle EdDSA private key in this keychain?"

# Replace published artifacts only after every verification has passed.
rm -rf "$DIST"
mv "$NEW_DIST" "$DIST"

# Archive the dSYM next to the appcast staging zips. A user crash report can only be read
# with the dSYM whose UUID matches the shipped binary, and build/ReleaseDD is wiped by the
# next clean build - after that the report is just hex addresses. See Docs/29.
DSYM="$PRODUCTS/$FULL_PRODUCT_NAME.dSYM"
[[ -d "$DSYM" ]] || die "dSYM not found at $DSYM - crash reports from this build could never be symbolicated"
DSYM_UUIDS="$(dwarfdump --uuid "$DSYM" | awk '{print $2}' | sort)"
APP_UUIDS="$(dwarfdump --uuid "$APP/Contents/MacOS/$EXECUTABLE_NAME" | awk '{print $2}' | sort)"
[[ "$DSYM_UUIDS" == "$APP_UUIDS" ]] || die "dSYM UUIDs do not match the signed app - the archive would be useless"
DSYM_ARCHIVE_DIR="${KATIKATI_DSYM_DIR:-$HOME/katikati-appcast/dsym}"
mkdir -p "$DSYM_ARCHIVE_DIR"
DSYM_ZIP="$DSYM_ARCHIVE_DIR/KatiKati-$VERSION.app.dSYM.zip"
ditto -c -k --sequesterRsrc --keepParent "$DSYM" "$DSYM_ZIP"
echo "==> dSYM archived: $DSYM_ZIP"

echo "==> Done. Artifacts in: $DIST"
ls -la "$DIST"
