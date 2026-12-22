#!/usr/bin/env bash
# Build the pinned SideStore source into an unsigned .ipa, the way the SideStore
# project builds its own release: archive, fake-sign, package.
#
# This is real SideStore source, not a stub. scripts/embed-sidestore.sh then
# puts the built app inside the LiveContainer host as SideStoreApp.framework.
set -euo pipefail

# Any unhandled failure becomes a run annotation with its line number.
trap 'echo "::error title=build-sidestore::command failed at line $LINENO (exit $?)"' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"

SS="$ROOT/Sources/SideStore/Upstream"
BUILD="$ROOT/build"
IPA="$BUILD/SideStore.ipa"
LOG="$BUILD/sidestore-build.log"

test -f "$SS/AltStore.xcodeproj/project.pbxproj" \
  || { echo "::error title=build-sidestore::SideStore source is missing at $SS"; exit 1; }

for dep in minimuxer SideSign; do
  if [ -z "$(ls -A "$SS/Dependencies/$dep" 2>/dev/null)" ]; then
    echo "::error title=build-sidestore::submodule Dependencies/$dep is empty"
    exit 1
  fi
done

# ldid fake-signs the app and its widget, so their entitlements survive the
# copy into the host. Upstream's own build and LiveContainer's CI both use it.
command -v ldid >/dev/null \
  || { echo "::error title=build-sidestore::ldid is not installed"; exit 1; }

mkdir -p "$BUILD"

echo "==> Build SideStore from the pinned source (Release, unsigned)"
if make -C "$SS" build BUILD_CONFIG=Release >"$LOG" 2>&1; then
  echo "    SideStore archive ok"
else
  STATUS=$?
  echo "error: the SideStore archive failed with exit code $STATUS" >&2
  tail -n 40 "$LOG" >&2
  grep -m 10 -E "error:|The following build commands failed" "$LOG" \
    | while IFS= read -r line; do
        line="${line//\%/%25}"
        echo "::error title=sidestore::$line"
      done || true
  exit "$STATUS"
fi

echo "==> Fake-sign and package SideStore"
if make -C "$SS" fakesign ipa BUILD_CONFIG=Release >>"$LOG" 2>&1; then
  echo "    SideStore .ipa ok"
else
  STATUS=$?
  echo "error: packing SideStore failed with exit code $STATUS" >&2
  tail -n 40 "$LOG" >&2
  grep -m 10 -E "error:|No such file" "$LOG" \
    | while IFS= read -r line; do
        line="${line//\%/%25}"
        echo "::error title=sidestore::package::$line"
      done || true
  exit "$STATUS"
fi

test -f "$SS/SideStore.ipa" \
  || { echo "::error title=build-sidestore::SideStore.ipa was not written"; exit 1; }

rm -f "$IPA"
mv "$SS/SideStore.ipa" "$IPA"
echo "==> Wrote $IPA"
unzip -l "$IPA" | tail -3
