#!/bin/bash
# CI only: build the isolated Python probe into the actual Poki external-connection app.
set -euo pipefail
cd "$(dirname "$0")/../../.."
DESTINATION="${PROBE_DESTINATION:?Expected simulator or device}"
case "$DESTINATION" in
  simulator) TARGET=aarch64-apple-ios-sim ;;
  device) TARGET=aarch64-apple-ios ;;
  *) echo "Invalid PROBE_DESTINATION" >&2; exit 2 ;;
esac
mkdir -p build out/python-probe
LOG="build/python-probe-$DESTINATION.log"

XCODE="$(ls -d /Applications/Xcode_*.app | grep -v -i beta | sort -V | tail -1)"
sudo xcode-select -s "$XCODE/Contents/Developer"
xcodebuild -version
xcrun --sdk iphoneos --show-sdk-version
xcrun --sdk iphonesimulator --show-sdk-version
METAL="$(xcrun metal --version 2>&1 || true)"
case "$METAL" in *"missing Metal Toolchain"*|*"unable to find utility"*) xcodebuild -downloadComponent MetalToolchain ;; esac
native/launcher/fetch-idevice.sh
rustup update stable --no-self-update && rustup default stable
rustup target add "$TARGET"
cargo build --release --locked --target "$TARGET" --manifest-path native/launcher/Cargo.toml
native/codex-voice/build.sh build "$TARGET"
native/ios-app/scripts/prepare-python-probe.sh
native/ios-app/scripts/make-assets.sh
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate --spec native/ios-app/project-python-probe.yml

if [ "$DESTINATION" = simulator ]; then
  xcodebuild build -project native/ios-app/PokiPythonProbe.xcodeproj -scheme Poki -configuration Debug \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build/app-python-probe \
    CODE_SIGNING_ALLOWED=NO ARCHS=arm64 > "$LOG" 2>&1 || { tail -n 150 "$LOG"; exit 1; }
  tail -n 20 "$LOG"
  APP=build/app-python-probe/Build/Products/Debug-iphonesimulator/Poki.app
  test -d "$APP"
  UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
devices=json.load(sys.stdin)["devices"]
sdk=tuple(int(v) for v in sys.argv[1].split("."))
def version(runtime):
    m=re.search(r"iOS-(\d+(?:-\d+)*)",runtime)
    return tuple(int(v) for v in m.group(1).split("-")) if m else ()
runtimes=sorted((r for r in devices if version(r) and version(r)<=sdk),key=version,reverse=True)
phones=[d for r in runtimes for d in devices[r] if d["name"].startswith("iPhone")]
pro=[d for d in phones if "Pro" in d["name"] and "Max" not in d["name"]]
if not phones: raise SystemExit("No compatible iPhone simulator")
print((pro or phones)[0]["udid"])' "$(xcrun --sdk iphonesimulator --show-sdk-version)")
  STATE=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["state"] for group in json.load(sys.stdin)["devices"].values() for d in group if d["udid"]==sys.argv[1]))' "$UDID")
  if [ "$STATE" != Booted ]; then xcrun simctl boot "$UDID"; fi
  xcrun simctl bootstatus "$UDID" -b
  BUNDLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist")
  xcrun simctl install "$UDID" "$APP"
  DATA=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)
  rm -f "$DATA/Documents/python-probe.json"
  xcrun simctl launch "$UDID" "$BUNDLE" -pokiPythonProbe
  for i in $(seq 1 120); do [ -s "$DATA/Documents/python-probe.json" ] && break; sleep 1; done
  test -s "$DATA/Documents/python-probe.json" || { echo 'Probe receipt not produced' >&2; exit 1; }
  cp "$DATA/Documents/python-probe.json" out/python-probe/simulator-receipt.json
  cat out/python-probe/simulator-receipt.json
  python3 -c 'import json; d=json.load(open("out/python-probe/simulator-receipt.json")); assert d.get("ok") is True, d; assert d.get("foreground") is True, d; assert d.get("platform")=="ios",d; assert d.get("runtime", "").startswith("3.13."),d; assert d.get("hostRoundTrip") is True,d; assert d.get("hostChecks")=={"look": True, "do": True},d; assert "Poki look/do host bridge" in d.get("result", ""),d; print("PASS: editable CPython probe exercised both host-tool wrappers in CI fixture mode")'
else
  VERSION="$(tr -d ' \n' < native/ios-app/VERSION)"
  BUILD="${PROBE_BUILD:-${GITHUB_RUN_NUMBER:?Missing build number}}"
  xcodebuild build -project native/ios-app/PokiPythonProbe.xcodeproj -scheme Poki -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/app-python-probe \
    CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY='' CODE_SIGNING_REQUIRED=NO ARCHS=arm64 \
    MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$BUILD" > "$LOG" 2>&1 || { tail -n 150 "$LOG"; exit 1; }
  tail -n 20 "$LOG"
  APP=build/app-python-probe/Build/Products/Release-iphoneos/Poki.app
  native/ios-app/scripts/package-app.sh "$APP" external out/python-probe/Poki-python-probe-unsigned.ipa "$VERSION" "$BUILD"
  (cd out/python-probe && shasum -a 256 Poki-python-probe-unsigned.ipa > SHA256SUMS)
  unzip -l out/python-probe/Poki-python-probe-unsigned.ipa | grep -E 'Payload/Poki.app/(Frameworks/Python.framework/Python|python/lib/python3.13/|probe_builtin.py)' > out/python-probe/bundled-python-files.txt
fi
