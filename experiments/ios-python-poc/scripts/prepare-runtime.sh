#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="0.29.3"
ARCHIVE="pyodide-core-${VERSION}.tar.bz2"
URL="https://github.com/pyodide/pyodide/releases/download/${VERSION}/${ARCHIVE}"
SHA256="83b764fe1a0ab6a2d76dba035fbef7284e06dac945a958be2d6447eced592f5a"
WORK="$ROOT/build/pyodide-core-${VERSION}"
RUNTIME="$ROOT/Web/runtime"
CACHE="$ROOT/build/downloads"

mkdir -p "$CACHE" "$ROOT/build"
if [ ! -f "$CACHE/$ARCHIVE" ]; then
  echo "Downloading Pyodide ${VERSION} core archive…"
  curl --fail --location --show-error --progress-bar --connect-timeout 30 --max-time 600 \
    "$URL" --output "$CACHE/$ARCHIVE"
fi
printf '%s  %s\n' "$SHA256" "$CACHE/$ARCHIVE" | shasum -a 256 --check --status || {
  echo "Pyodide ${VERSION} archive checksum mismatch" >&2
  rm -f "$CACHE/$ARCHIVE"
  exit 1
}

rm -rf "$WORK" "$RUNTIME"
mkdir -p "$WORK" "$RUNTIME"
tar -xjf "$CACHE/$ARCHIVE" -C "$WORK"
SOURCE="$WORK/pyodide"
for file in pyodide.js pyodide.asm.js pyodide.asm.wasm python_stdlib.zip pyodide-lock.json; do
  test -s "$SOURCE/$file"
  cp "$SOURCE/$file" "$RUNTIME/$file"
done
curl --fail --location --silent --show-error \
  "https://raw.githubusercontent.com/pyodide/pyodide/${VERSION}/LICENSE" \
  --output "$RUNTIME/LICENSE-PYODIDE.txt"
cat > "$RUNTIME/BUILD-INFO.txt" <<EOF
Pyodide version: ${VERSION}
Release asset: ${ARCHIVE}
SHA-256: ${SHA256}
License: Mozilla Public License 2.0 (see LICENSE-PYODIDE.txt)
EOF
printf 'Prepared offline Pyodide %s in %s\n' "$VERSION" "$RUNTIME"
du -sh "$RUNTIME"
