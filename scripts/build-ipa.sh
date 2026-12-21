#!/usr/bin/env bash
# Build the unified unsigned .ipa:
#   1. Rust core for the SideInstaller module
#   2. strip SideInstaller to Tools + About
#   3. add the stripped module to the LiveContainer host target
#   4. archive the host unsigned and package Payload/ into UnifiedSideloadHost.ipa
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"

SI="$ROOT/Sources/SideInstaller/Upstream"
LC="$ROOT/Sources/LiveContainer/Upstream"
BUILD="$ROOT/build"
ARCHIVE="$BUILD/Host.xcarchive"
APP_NAME="LiveContainer"
IPA="$ROOT/UnifiedSideloadHost.ipa"

rm -rf "$BUILD"
mkdir -p "$BUILD"

echo "==> [1/4] Rust core (aarch64-apple-ios)"
rustup target list --installed | grep -qx 'aarch64-apple-ios' || rustup target add aarch64-apple-ios
( cd "$SI" && bash build-rust.sh )
test -d "$SI/SideInstallerFFI.xcframework" \
  || { echo "error: build-rust.sh made no SideInstallerFFI.xcframework" >&2; exit 1; }

echo "==> [2/4] Strip SideInstaller to Tools + About"
bash "$ROOT/Sources/SideInstaller/strip.sh" "$SI"

echo "==> [3/4] Add the stripped module to the host target"
gem install xcodeproj --no-document
ruby "$ROOT/scripts/integrate-sideinstaller.rb"

echo "==> [4/4] Archive unsigned"
cp "$ROOT/Configs/Loopback.conf" "$LC/LiveContainer/Resources/Loopback.conf"
cp "$ROOT/Configs/SideStore.conf" "$LC/LiveContainer/Resources/SideStore.conf"
xcodebuild archive \
  -project "$LC/LiveContainer.xcodeproj" \
  -scheme "$APP_NAME" \
  -sdk iphoneos \
  -arch arm64 \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  DEVELOPMENT_TEAM=AAAAAAAAAA \
  MARKETING_VERSION="$HOST_DEPLOYMENT_TARGET-1.0.0" \
  IPHONEOS_DEPLOYMENT_TARGET="$HOST_DEPLOYMENT_TARGET"

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
test -d "$APP" || { echo "error: $APP not in the archive" >&2; exit 1; }

mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/$APP_NAME.app"
rm -rf "$BUILD/Payload/$APP_NAME.app/_CodeSignature"
( cd "$BUILD" && zip -qry "$IPA" Payload )
echo "==> Wrote $IPA"
unzip -l "$IPA" | tail -5
