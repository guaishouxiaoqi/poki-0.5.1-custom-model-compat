#!/bin/sh
set -eu

# Python-Apple-support 3.13-b18 (CPython 3.13.18), verified upstream release asset.
VERSION=3.13-b18
ARCHIVE_NAME=Python-3.13-iOS-support.b18.tar.gz
URL="https://github.com/beeware/Python-Apple-support/releases/download/${VERSION}/${ARCHIVE_NAME}"
SHA256=d06acf2a9c7964a8689566353a0e707402eff822037de5e29ba0e16040f7047d
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
DEST="$ROOT/build/python-probe-support"
ARCHIVE="$DEST/$ARCHIVE_NAME"

mkdir -p "$DEST"
if [ ! -d "$DEST/Python.xcframework" ]; then
  curl --fail --location --silent --show-error "$URL" --output "$ARCHIVE"
  printf '%s  %s\n' "$SHA256" "$ARCHIVE" | shasum -a 256 --check --status || {
    echo "Python-Apple-support archive checksum mismatch" >&2
    rm -f "$ARCHIVE"
    exit 1
  }
  tar -xzf "$ARCHIVE" -C "$DEST"
  test -f "$DEST/Python.xcframework/Info.plist"
  rm -f "$ARCHIVE"
fi
printf 'Prepared Python-Apple-support %s at %s\n' "$VERSION" "$DEST/Python.xcframework"
