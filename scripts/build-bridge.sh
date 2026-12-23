#!/usr/bin/env bash
#
# Builds bridge/ for iOS and puts ExtraToolsBridge.dylib into the given .app.
# The Swift side loads it with dlopen, so Xcode needs no linker changes.
#
# Usage: scripts/build-bridge.sh path/to/LiveContainer.app
# Needs: macOS, Xcode, Rust 1.89+ with the aarch64-apple-ios target.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"
APP="${1:?usage: build-bridge.sh path/to/App.app}"
TARGET=aarch64-apple-ios
LOG="$ROOT/build/bridge.log"
OUT="$APP/Frameworks/ExtraToolsBridge.dylib"

mkdir -p "$ROOT/build" "$APP/Frameworks"

# --locked: build exactly the reviewed Cargo.lock.
if ! IPHONEOS_DEPLOYMENT_TARGET="$HOST_DEPLOYMENT_TARGET" \
    cargo build --release --locked --target "$TARGET" \
    --manifest-path "$ROOT/bridge/Cargo.toml" >"$LOG" 2>&1; then
  grep -m 10 -E "^error" "$LOG" | while IFS= read -r line; do
    echo "::error title=bridge::${line//%/%25}"
  done || true
  tail -n 40 "$LOG"
  exit 1
fi

cp "$ROOT/bridge/target/$TARGET/release/libextratools_bridge.dylib" "$OUT"
install_name_tool -id @rpath/ExtraToolsBridge.dylib "$OUT"
codesign --force --sign - "$OUT"
echo "    wrote $OUT"
