#!/bin/bash
# Builds the public release zips into build/release/:
#   Tokenisle-<version>-macOS.zip   the versioned file
#   Tokenisle-macOS.zip             the same bytes under a stable name, so
#                                   https://github.com/Nervousxixi/Tokenisle/releases/latest/download/Tokenisle-macOS.zip
#                                   (the website's Download button) always points at the newest release
#   SHA256SUMS.txt                  checksums of both
# Upload BOTH zips to every release.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_VERSION="$(grep -m1 -v '^[[:space:]]*$' VERSION | tr -d '[:space:]')"
bash scripts/build_app.sh

OUT="$ROOT_DIR/build/release"
mkdir -p "$OUT"
VERSIONED="$OUT/Tokenisle-$APP_VERSION-macOS.zip"
STABLE="$OUT/Tokenisle-macOS.zip"
rm -f "$VERSIONED" "$STABLE"
ditto -c -k --keepParent "$ROOT_DIR/build/Tokenisle.app" "$VERSIONED"
cp "$VERSIONED" "$STABLE"
(cd "$OUT" && shasum -a 256 "Tokenisle-$APP_VERSION-macOS.zip" "Tokenisle-macOS.zip" > SHA256SUMS.txt)
echo "Release files in $OUT:"
ls -l "$OUT"
