#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }

echo "== Xcode =="
xcodebuild -version

echo "== Generate standalone project =="
xcodegen generate --spec project.yml

DERIVED="$ROOT/build/DerivedData"
LOG="$ROOT/build/xcodebuild-device.log"
mkdir -p "$ROOT/build" "$ROOT/out"
echo "== Build unsigned device app =="
set -o pipefail
xcodebuild build \
  -project "$ROOT/ScreenCapturePOC.xcodeproj" \
  -scheme ScreenCapturePOC \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' \
  | tee "$LOG"

APP="$DERIVED/Build/Products/Release-iphoneos/ScreenCapturePOC.app"
test -d "$APP" || { echo "Expected app bundle missing: $APP" >&2; exit 1; }
test -x "$APP/ScreenCapturePOC" || { echo "App executable missing" >&2; exit 1; }

python3 - "$APP/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'rb') as f:
    info = plistlib.load(f)
if not info.get('NSScreenCaptureUsageDescription'):
    raise SystemExit('Missing screen-capture purpose string; built Info.plist keys: ' + ', '.join(sorted(info)))
assert 'screen-capture' in info.get('UIBackgroundModes', []), 'Missing screen-capture background mode'
assert info.get('MinimumOSVersion', '').startswith('27'), f"Unexpected minimum OS: {info.get('MinimumOSVersion')}"
print('PASS: screen-capture usage description, background mode, and iOS 27 minimum are present')
PY

if ! otool -L "$APP/ScreenCapturePOC" | grep -q 'ScreenCaptureKit.framework'; then
  echo "ScreenCaptureKit is not linked into the device app" >&2
  exit 1
fi
if [ -e "$APP/_CodeSignature" ] || [ -e "$APP/embedded.mobileprovision" ]; then
  echo "Expected an unsigned app without a provisioning profile" >&2
  exit 1
fi

STAGE="$ROOT/build/package-stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload"
ditto "$APP" "$STAGE/Payload/ScreenCapturePOC.app"
ditto -c -k --keepParent --norsrc "$STAGE/Payload" "$ROOT/out/ScreenCapturePOC-unsigned.ipa"
shasum -a 256 "$ROOT/out/ScreenCapturePOC-unsigned.ipa" > "$ROOT/out/SHA256SUMS"
unzip -tq "$ROOT/out/ScreenCapturePOC-unsigned.ipa"
if unzip -l "$ROOT/out/ScreenCapturePOC-unsigned.ipa" | grep -qE '(_CodeSignature/|embedded\.mobileprovision)'; then
  echo "Expected a standard unsigned IPA without a signature or provisioning profile" >&2
  exit 1
fi

echo "Unsigned iPhone/iPad IPA: $ROOT/out/ScreenCapturePOC-unsigned.ipa"
cat "$ROOT/out/SHA256SUMS"
