#!/usr/bin/env bash
# Fetch the three upstream projects at the pinned commits into Sources/.
# Fail fast on any error. No retries and no sleep loops.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"

fetch() {
  local name="$1" repo="$2" ref="$3" sha="$4" dest="$5"
  echo "==> $name"
  if [ -d "$dest/.git" ]; then
    git -C "$dest" fetch --depth 1 origin "$sha"
    git -C "$dest" checkout --detach "$sha"
  else
    rm -rf "$dest"
    mkdir -p "$(dirname "$dest")"
    git init -q "$dest"
    git -C "$dest" remote add origin "$repo"
    git -C "$dest" fetch --depth 1 origin "$sha"
    git -C "$dest" checkout --detach "$sha"
  fi
  local head
  head="$(git -C "$dest" rev-parse HEAD)"
  if [ "$head" != "$sha" ]; then
    echo "error: $name checkout is $head, expected $sha" >&2
    exit 1
  fi
  echo "    $name at $head"
}

fetch LiveContainer "$LIVECONTAINER_REPO" "$LIVECONTAINER_REF" "$LIVECONTAINER_SHA" \
  "$ROOT/Sources/LiveContainer/Upstream"
fetch SideStore "$SIDESTORE_REPO" "$SIDESTORE_REF" "$SIDESTORE_SHA" \
  "$ROOT/Sources/SideStore/Upstream"
fetch SideInstaller "$SIDEINSTALLER_REPO" "$SIDEINSTALLER_REF" "$SIDEINSTALLER_SHA" \
  "$ROOT/Sources/SideInstaller/Upstream"

echo "==> Submodules"
# LiveContainer: fishhook + litehook. SideStore: minimuxer + SideSign.
git -C "$ROOT/Sources/LiveContainer/Upstream" submodule update --init --recursive --depth 1
git -C "$ROOT/Sources/SideStore/Upstream" submodule update --init --recursive --depth 1

echo "==> Done"
