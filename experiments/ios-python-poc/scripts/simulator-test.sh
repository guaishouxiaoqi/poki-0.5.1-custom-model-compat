#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build.sh" simulator
APP="$ROOT/build/DerivedData-simulator/Build/Products/Debug-iphonesimulator/PokiPythonPOC.app"
BUNDLE="nz.zheha.poki.pythonpoc"
mkdir -p "$ROOT/build"

UDID="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
all_devices=json.load(sys.stdin)["devices"]
phones=[d for group in all_devices.values() for d in group if d["name"].startswith("iPhone") and d["isAvailable"]]
if not phones:
    raise SystemExit("No available iPhone simulator")
pro=[d for d in phones if "Pro" in d["name"] and "Max" not in d["name"]]
print((pro or phones)[0]["udid"])
')"
STATE="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["state"] for group in json.load(sys.stdin)["devices"].values() for d in group if d["udid"]==sys.argv[1]))' "$UDID")"
if [ "$STATE" != "Booted" ]; then xcrun simctl boot "$UDID"; fi
xcrun simctl bootstatus "$UDID" -b
xcrun simctl uninstall "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$UDID" "$APP"
DATA="$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)"
rm -f "$DATA/Documents/pyodide-poc-receipt.json"
xcrun simctl launch "$UDID" "$BUNDLE" -pokiPyodideCI

RECEIPT="$DATA/Documents/pyodide-poc-receipt.json"
for attempt in $(seq 1 180); do
  [ -s "$RECEIPT" ] && break
  if (( attempt % 15 == 0 )); then echo "Waiting for Pyodide CI receipt (${attempt} seconds)…"; fi
  sleep 1
done
if [ ! -s "$RECEIPT" ]; then
  xcrun simctl spawn "$UDID" log show --last 10m --style compact --predicate 'process == "PokiPythonPOC"' > "$ROOT/build/simulator-system.log" 2>/dev/null || true
  echo "POC did not write a simulator receipt; see build/simulator-system.log" >&2
  tail -n 100 "$ROOT/build/simulator-system.log" 2>/dev/null || true
  exit 1
fi
cp "$RECEIPT" "$ROOT/build/simulator-receipt.json"
cat "$ROOT/build/simulator-receipt.json"
python3 - "$ROOT/build/simulator-receipt.json" <<'PY'
import json, pathlib, sys
receipt=json.loads(pathlib.Path(sys.argv[1]).read_text())
assert receipt.get("ok") is True, receipt
assert receipt.get("platform") == "ios", receipt
assert receipt.get("runtime", "").startswith("3.13."), receipt
assert receipt.get("hostRoundTrip") is True, receipt
assert receipt.get("hostChecks") == {
    "echo": True,
    "get_info": True,
    "log": True,
    "screen_capture": True,
    "screen_ocr_no_frame": True,
    "vision_ocr_structure": True,
    "vision_ocr_fixture": True,
    "vision_ocr_position": True,
    "vision_ocr_structured_fixture": True,
}, receipt
assert "Host echo: POKI_ECHO_OK" in receipt.get("output", ""), receipt
assert "Screen capture unavailable: No user-authorized screen frame is available." in receipt.get("output", ""), receipt
assert "Screen OCR unavailable: No user-authorized screen frame is available." in receipt.get("output", ""), receipt
assert "Vision OCR in-memory fixture structured fields valid: True" in receipt.get("output", ""), receipt
assert "Vision OCR in-memory fixture recognized expected phrase: True" in receipt.get("output", ""), receipt
assert "Vision OCR in-memory fixture position matches known top-left placement: True" in receipt.get("output", ""), receipt
print("PASS: Pyodide checks passed; unauthorized frames are rejected, and local Vision returned structured OCR rows with the expected top-left position for the ephemeral in-memory fixture")
PY
