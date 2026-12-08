#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DESTINATION="${1:-device}"
CONFIGURATION="${2:-Release}"
cd "$ROOT"

if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
  (while sleep 45; do
    printf '[poki-poc-ci] build still active at %s UTC\n' "$(date -u +%H:%M:%S)"
  done) &
  HEARTBEAT_PID=$!
  trap 'kill "$HEARTBEAT_PID" 2>/dev/null || true' EXIT
fi

case "$DESTINATION" in
  device)
    XCODE_DESTINATION="generic/platform=iOS"
    PRODUCT_DIR="Release-iphoneos"
    ;;
  simulator)
    XCODE_DESTINATION="generic/platform=iOS Simulator"
    PRODUCT_DIR="Debug-iphonesimulator"
    CONFIGURATION="Debug"
    ;;
  *)
    echo "Usage: $0 device|simulator [Release|Debug]" >&2
    exit 2
    ;;
esac

echo "Preparing the pinned offline Pyodide runtime…"
scripts/prepare-runtime.sh
command -v xcodegen >/dev/null || { echo "Install XcodeGen first: brew install xcodegen" >&2; exit 1; }
echo "Generating the isolated PokiPythonPOC Xcode project…"
xcodegen generate --spec project.yml

DERIVED="$ROOT/build/DerivedData-${DESTINATION}"
echo "Building ${DESTINATION} target with Xcode; streaming build output for CI progress…"
xcodebuild build \
  -project "$ROOT/PokiPythonPOC.xcodeproj" \
  -scheme PokiPythonPOC \
  -configuration "$CONFIGURATION" \
  -destination "$XCODE_DESTINATION" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY='' \
  | tee "$ROOT/build/xcodebuild-${DESTINATION}.log"

APP="$DERIVED/Build/Products/$PRODUCT_DIR/PokiPythonPOC.app"
test -d "$APP" || { echo "Expected app bundle missing: $APP" >&2; exit 1; }

if [ "$DESTINATION" = device ]; then
  OUT="$ROOT/out"
  STAGE="$ROOT/build/package-stage"
  rm -rf "$STAGE"
  mkdir -p "$STAGE/Payload" "$OUT"
  ditto "$APP" "$STAGE/Payload/PokiPythonPOC.app"
  ditto -c -k --keepParent --norsrc "$STAGE/Payload" "$OUT/PokiPythonPOC-unsigned.ipa"
  shasum -a 256 "$OUT/PokiPythonPOC-unsigned.ipa" > "$OUT/SHA256SUMS"
  unzip -t "$OUT/PokiPythonPOC-unsigned.ipa" >/dev/null
  if unzip -l "$OUT/PokiPythonPOC-unsigned.ipa" | grep -qE '(_CodeSignature/|embedded.mobileprovision)'; then
    echo "Expected a standard unsigned IPA without code signature or provisioning profile" >&2
    exit 1
  fi
  echo "Unsigned iPhone IPA: $OUT/PokiPythonPOC-unsigned.ipa"
  cat "$OUT/SHA256SUMS"
else
  echo "Simulator app: $APP"
fi
