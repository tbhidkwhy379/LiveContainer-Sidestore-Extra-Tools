#!/usr/bin/env bash
# Build the single unsigned .ipa:
#   1. copy the bundled configs into the LiveContainer resources
#   2. add Extra Tools to the LiveContainer target and tab bar
#   3. archive the host unsigned and package Payload/ into UnifiedSideloadHost.ipa
set -euo pipefail

# Any unhandled failure becomes a run annotation with its line number.
trap 'echo "::error title=build-ipa::command failed at line $LINENO (exit $?)"' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"

LC="$ROOT/Sources/LiveContainer/Upstream"
BUILD="$ROOT/build"
ARCHIVE="$BUILD/Host.xcarchive"
APP_NAME="LiveContainer"
IPA="$ROOT/UnifiedSideloadHost.ipa"

# Turn each line on stdin into a run annotation. "%" and CR must be escaped.
annotate() {
  local title="$1" line
  while IFS= read -r line; do
    line="${line//%/%25}"
    line="${line//$'\r'/%0D}"
    echo "::error title=$title::$line"
  done
}

# zip updates an existing archive in place, so remove the old .ipa first or a
# local rebuild keeps files that are no longer in Payload/.
rm -rf "$BUILD" "$IPA"
mkdir -p "$BUILD" "$LC/Resources"

echo "==> [1/6] Bundle Loopback.conf and SideStore.conf"
cp "$ROOT/Configs/Loopback.conf" "$LC/Resources/Loopback.conf"
cp "$ROOT/Configs/SideStore.conf" "$LC/Resources/SideStore.conf"

# The integration patches both upstream trees, so it runs before either build.
echo "==> [2/6] Add Extra Tools to the host target and patch SideStore"
gem install xcodeproj --no-document

# Keep the output of the project edit. On failure, the last lines go into the
# run annotations: the job log itself needs a GitHub sign-in to read.
INTEGRATE_LOG="$BUILD/integrate.log"
# Run the pipeline in an `if`: the ERR trap runs a command of its own, and that
# would overwrite PIPESTATUS before we read the real exit status.
if ruby "$ROOT/scripts/integrate-extratools.rb" 2>&1 | tee "$INTEGRATE_LOG"; then
  echo "    project edit ok"
else
  INTEGRATE_STATUS=$?
  echo "error: the project edit failed with exit code $INTEGRATE_STATUS" >&2
  tail -n 8 "$INTEGRATE_LOG" | annotate integrate-extratools
  exit "$INTEGRATE_STATUS"
fi

# SideStore is built from the pinned source before the slow host archive, so a
# source error stops the run early.
echo "==> [3/6] Build the built-in SideStore"
bash "$ROOT/scripts/build-sidestore.sh"

echo "==> [4/6] Archive unsigned"
LOG="$BUILD/xcodebuild.log"
if xcodebuild archive \
  -project "$LC/LiveContainer.xcodeproj" \
  -scheme "$APP_NAME" \
  -xcconfig "$ROOT/Configs/Host.xcconfig" \
  -sdk iphoneos \
  -arch arm64 \
  -configuration Release \
  -archivePath "$ARCHIVE" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  DEVELOPMENT_TEAM=AAAAAAAAAA \
  IPHONEOS_DEPLOYMENT_TARGET="$HOST_DEPLOYMENT_TARGET" \
  2>&1 | tee "$LOG"; then
  echo "    archive ok"
else
  STATUS=$?
  echo "error: xcodebuild archive failed with exit code $STATUS" >&2
  # Put the first real compiler errors in the run annotations, so the log is
  # readable without a GitHub sign-in.
  grep -m 10 -E "error:|The following build commands failed" "$LOG" \
    | annotate xcodebuild || true
  exit "$STATUS"
fi

APP="$ARCHIVE/Products/Applications/$APP_NAME.app"
test -d "$APP" || { echo "error: $APP not in the archive" >&2; exit 1; }

echo "==> [5/6] Embed the built-in SideStore"
bash "$ROOT/scripts/embed-sidestore.sh"

echo "==> [6/6] Check the embedded frameworks and the bundle id"
# The app group and the shared code live in these frameworks. A missing one
# makes the host crash at launch, so stop before packaging.
for fw in LiveContainerShared LiveContainerSwiftUI; do
  if [ ! -f "$APP/Frameworks/$fw.framework/$fw" ]; then
    echo "::error title=package::$fw.framework is not embedded in the host"
    exit 1
  fi
done
if [ ! -f "$APP/Frameworks/SideStoreSupport.framework/SideStoreSupport" ]; then
  echo "::error title=package::SideStoreSupport.framework is not embedded in the host"
  exit 1
fi
if [ ! -f "$APP/Frameworks/SideStoreApp.framework/SideStore" ]; then
  echo "::error title=package::the built-in SideStore is not embedded in the host"
  exit 1
fi
test -f "$APP/Frameworks/SideStoreApp.framework/LCAppInfo.plist" \
  || { echo "::error title=package::SideStoreApp LCAppInfo.plist is missing"; exit 1; }

# All upstream extensions must stay in the host. If one is missing, the
# Shortcut action or share flow breaks at runtime.
PLUGINS="$APP/PlugIns"
for appex in LiveProcess.appex LaunchAppExtension.appex ShareExtension.appex LiveWidgetExtension.appex; do
  if [ ! -d "$PLUGINS/$appex" ]; then
    echo "::error title=package::$appex is missing from PlugIns/"
    ls "$PLUGINS" 2>/dev/null || true
    exit 1
  fi
done
echo "==> PlugIns present: $(ls "$PLUGINS")"

# On-device signing relies on these two identifiers. Warn, so a change upstream
# is visible in the run before someone's install fails.
plist_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Info.plist"; }
SIDESTORE_ID="$(plist_id "$APP/Frameworks/SideStoreApp.framework")"
[ "$SIDESTORE_ID" = com.SideStore.SideStore ] \
  || echo "::warning title=signing::SideStoreApp bundle id is $SIDESTORE_ID; Side by Side will not give it a certificate"
HOST_ID="$(plist_id "$APP")"
for appex in "$PLUGINS"/*.appex; do
  case "$(plist_id "$appex")" in
    "$HOST_ID".*) ;;
    *) echo "::warning title=signing::$(basename "$appex") is not under $HOST_ID; on-device signing will reject it" ;;
  esac
done

PLIST="$APP/Info.plist"
test -f "$PLIST" || { echo "error: $PLIST not found" >&2; exit 1; }
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$PLIST")"
case "$BUNDLE_ID" in
  com.kdt.livecontainer*)
    echo "    bundle id: $BUNDLE_ID"
    ;;
  *)
    echo "::error title=package::host bundle id is $BUNDLE_ID, expected com.kdt.livecontainer*"
    exit 1
    ;;
esac

echo "    Add local network keys to the app"
LAN_NOTE="Pairs with a nearby iPhone to install apps on it, and reaches this iPhone through the loopback tunnel."
/usr/libexec/PlistBuddy -c "Add :NSLocalNetworkUsageDescription string $LAN_NOTE" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :NSLocalNetworkUsageDescription $LAN_NOTE" "$PLIST"
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices array" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :NSBonjourServices:0 string _remotepairing-pairable-host._tcp" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :NSBonjourServices:0 _remotepairing-pairable-host._tcp" "$PLIST"

# The signing tool puts the app group entitlement on the app. An unsigned
# build has no entitlement at all, so also name the group in Info.plist, as
# upstream's own CI does. Without a granted group SideStore cannot open its
# database.
/usr/libexec/PlistBuddy -c "Add :ALTAppGroups array" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :ALTAppGroups:0 string group.com.SideStore.SideStore" "$PLIST" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Set :ALTAppGroups:0 group.com.SideStore.SideStore" "$PLIST"

echo "    app group: ALTAppGroups names group.com.SideStore.SideStore"

# Extra Tools keeps the app alive in the background with location updates while
# pairing, refreshing and simulating a location. Make sure the background mode
# and the location permission strings name Extra Tools.
LOCATION_NOTE="Extra Tools uses location updates to keep the app alive in the background during pairing, refreshes and simulated location sessions."
for key in NSLocationWhenInUseUsageDescription NSLocationAlwaysAndWhenInUseUsageDescription NSLocationUsageDescription; do
  /usr/libexec/PlistBuddy -c "Add :$key string $LOCATION_NOTE" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set :$key $LOCATION_NOTE" "$PLIST"
done
if ! /usr/libexec/PlistBuddy -c "Print :UIBackgroundModes" "$PLIST" 2>/dev/null | grep -q "location"; then
  /usr/libexec/PlistBuddy -c "Add :UIBackgroundModes array" "$PLIST" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :UIBackgroundModes:0 string location" "$PLIST" 2>/dev/null || true
fi
echo "    background mode: location, with location permission strings"

echo "    Build the Extra Tools bridge (Rust)"
bash "$ROOT/scripts/build-bridge.sh" "$APP"

echo "    Sign the host ad hoc with its resolved App Group entitlement"
HOST_ENTITLEMENTS="$BUILD/Host.adhoc.entitlements"
sed -e 's|\$(DEVELOPMENT_TEAM)|AAAAA11111|g' \
  -e 's|\$(AppIdentifierPrefix)|AAAAA11111.|g' \
  -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$BUNDLE_ID|g" \
  -e 's|\$(APP_GROUP_SIDESTORE)|group.com.SideStore.SideStore|g' \
  -e 's|\$(APP_GROUP_ALTSTORE)|group.com.rileytestut.AltStore|g' \
  "$LC/entitlements.xml" > "$HOST_ENTITLEMENTS"
plutil -lint "$HOST_ENTITLEMENTS" >/dev/null

# Sign nested code first, then the host. Keep the existing widget signature:
# embed-sidestore.sh signed it with the matching App Group entitlement.
for item in \
  "$APP"/Frameworks/*.dylib \
  "$APP"/Frameworks/*.framework \
  "$APP"/PlugIns/*.appex
do
  [ -e "$item" ] || continue
  case "$item" in
    */LiveWidgetExtension.appex) continue ;;
  esac
  codesign --force --sign - "$item" >/dev/null
done
codesign --force --sign - --entitlements "$HOST_ENTITLEMENTS" "$APP"

rm -rf "$BUILD/Payload"
mkdir -p "$BUILD/Payload"
cp -R "$APP" "$BUILD/Payload/$APP_NAME.app"
( cd "$BUILD" && zip -qry "$IPA" Payload )
echo "==> Wrote $IPA"
unzip -l "$IPA" | tail -5
