#!/usr/bin/env bash
# Put the built SideStore app inside the LiveContainer host, exactly as the
# official LiveContainer + SideStore build does:
#
#   SideStore.app -> Frameworks/SideStoreApp.framework (main binary as dylib)
#   AltWidgetExtension.appex -> PlugIns/LiveWidgetExtension.appex
#   host Info.plist gets the SideStore URL schemes, app group and intents
#
# Inputs: build/SideStore.ipa (scripts/build-sidestore.sh) and the unsigned
# host archive (scripts/build-ipa.sh).
set -euo pipefail

trap 'echo "::error title=embed-sidestore::command failed at line $LINENO (exit $?)"' ERR

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# DYLIBIFY_REF comes from the pins. build-ipa.sh does not export it to us.
# shellcheck source=../Configs/pins.env
. "$ROOT/Configs/pins.env"
BUILD="$ROOT/build"
LC="$ROOT/Sources/LiveContainer/Upstream"
APP="$BUILD/Host.xcarchive/Products/Applications/LiveContainer.app"
FW="$APP/Frameworks/SideStoreApp.framework"
SS_IPA="$BUILD/SideStore.ipa"
PLIST="$APP/Info.plist"
EXPANDED="$BUILD/ss-payload"

test -f "$SS_IPA" || { echo "::error title=embed-sidestore::$SS_IPA is missing"; exit 1; }
test -d "$APP" || { echo "::error title=embed-sidestore::$APP is missing"; exit 1; }
test -f "$PLIST" || { echo "::error title=embed-sidestore::$PLIST is missing"; exit 1; }

echo "==> Unpack the built SideStore"
rm -rf "$EXPANDED"
mkdir -p "$EXPANDED"
unzip -q "$SS_IPA" -d "$EXPANDED"
SSAPP="$EXPANDED/Payload/SideStore.app"
test -d "$SSAPP" || { echo "::error title=embed-sidestore::Payload/SideStore.app is not in the sideStore .ipa"; exit 1; }

rm -rf "$FW"
mkdir -p "$APP/Frameworks"
mv "$SSAPP" "$FW"

# The host loads the store from its own process, so the store's main binary
# must be a dylib. dylibify is the tool LiveContainer uses for this.
echo "==> Convert the SideStore binary to a dylib"
DYLIBIFY_SRC="$BUILD/dylibify-src"
rm -rf "$DYLIBIFY_SRC"
mkdir -p "$DYLIBIFY_SRC"
curl -fsSL -o "$BUILD/dylibify.tar.gz" \
  "https://codeload.github.com/LiveContainer/dylibify/tar.gz/refs/tags/$DYLIBIFY_REF"
tar -xzf "$BUILD/dylibify.tar.gz" -C "$DYLIBIFY_SRC" --strip-components=1
# The release binary is arm64 only; compile it on the runner so it matches
# the host architecture (Intel on macos-15-intel).
clang "$DYLIBIFY_SRC/main.m" -framework Foundation -fobjc-arc \
  -o "$BUILD/dylibify"

test -f "$FW/SideStore" || { echo "::error title=embed-sidestore::SideStore binary is missing in the framework"; exit 1; }
"$BUILD/dylibify" "$FW/SideStore" "$FW/SideStore.dylib"
rm -f "$FW/SideStore"
mv "$FW/SideStore.dylib" "$FW/SideStore"
# An ad-hoc signature lets dyld load the store from the host process. No
# certificate and no team are used, so the installer still signs the app.
codesign --force --sign - "$FW/SideStore"

# The host reads this file to know how to start the embedded store.
cp "$LC/.github/sidelc/LCAppInfo.plist" "$FW/LCAppInfo.plist"

# The store's widget becomes the host's widget extension.
WIDGET_SRC="$FW/PlugIns/AltWidgetExtension.appex"
if [ -d "$WIDGET_SRC" ]; then
  echo "==> Embed the SideStore widget as LiveWidgetExtension"
  WIDGET="$APP/PlugIns/LiveWidgetExtension.appex"
  rm -rf "$WIDGET"
  mkdir -p "$APP/PlugIns"
  mv "$WIDGET_SRC" "$WIDGET"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.kdt.livecontainer.LiveWidget" "$WIDGET/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable LiveWidgetExtension" "$WIDGET/Info.plist"
  if [ -f "$WIDGET/AltWidgetExtension" ]; then
    mv "$WIDGET/AltWidgetExtension" "$WIDGET/LiveWidgetExtension"
  fi
  # The widget must carry the same App Group as the host ALTAppGroups value.
  WIDGET_ENTITLEMENTS="$LC/.github/sidelc/LiveWidgetExtension_adhoc.xml"
  if ! grep -q '<string>group.com.SideStore.SideStore</string>' "$WIDGET_ENTITLEMENTS"; then
    echo "::error title=embed-sidestore::$WIDGET_ENTITLEMENTS does not grant group.com.SideStore.SideStore"
    exit 1
  fi
  codesign --force --sign - \
    --entitlements "$WIDGET_ENTITLEMENTS" \
    "$WIDGET"
fi

# Intent definitions and metadata travel with the store.
for item in Intents.intentdefinition ViewApp.intentdefinition Metadata.appintents; do
  if [ -e "$FW/$item" ]; then
    rm -rf "$APP/$item"
    cp -R "$FW/$item" "$APP/$item"
  fi
done

if [ -f "$APP/Metadata.appintents/extract.actionsdata" ]; then
  sed -i '' \
    -e 's/9SideStore20RefreshAllAppsIntentV/16SideStoreSupport20RefreshAllAppsIntentV/g' \
    -e 's/9SideStore26RefreshAllAppsWidgetIntentV/16SideStoreSupport26RefreshAllAppsWidgetIntentV/g' \
    "$APP/Metadata.appintents/extract.actionsdata"
fi

echo "==> Add the SideStore keys to the host Info.plist"
plist_add_string() {
  local key="$1" value="$2"
  /usr/libexec/PlistBuddy -c "Add $key string $value" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Set $key $value" "$PLIST"
}

# URL types: index 0 belongs to LiveContainer itself.
for index in 1 2; do
  if ! /usr/libexec/PlistBuddy -c "Print :CFBundleURLTypes:$index" "$PLIST" >/dev/null 2>&1; then
    /usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:$index dict" "$PLIST"
  fi
done
plist_add_string :CFBundleURLTypes:1:CFBundleURLName com.kdt.livecontainer.sidestoreurlscheme
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:1:CFBundleURLSchemes array" "$PLIST" 2>/dev/null || true
plist_add_string :CFBundleURLTypes:1:CFBundleURLSchemes:0 sidestore
plist_add_string :CFBundleURLTypes:2:CFBundleURLName com.kdt.livecontainer.sidestorebackupurlscheme
/usr/libexec/PlistBuddy -c "Add :CFBundleURLTypes:2:CFBundleURLSchemes array" "$PLIST" 2>/dev/null || true
plist_add_string :CFBundleURLTypes:2:CFBundleURLSchemes:0 sidestore-com.kdt.livecontainer

/usr/libexec/PlistBuddy -c "Add :INIntentsSupported array" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :NSUserActivityTypes array" "$PLIST" 2>/dev/null || true
plist_add_string :INIntentsSupported:0 RefreshAllIntent
plist_add_string :INIntentsSupported:1 ViewAppIntent
plist_add_string :NSUserActivityTypes:0 RefreshAllIntent
plist_add_string :NSUserActivityTypes:1 ViewAppIntent

# The host's Settings bundle opens the store, when upstream ships one.
SETTINGS="$APP/Settings.bundle/Root.plist"
if [ -f "$SETTINGS" ]; then
  /usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Type string PSToggleSwitchSpecifier" "$SETTINGS" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Title string Open SideStore" "$SETTINGS" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:Key string LCOpenSideStore" "$SETTINGS" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c "Add :PreferenceSpecifiers:3:DefaultValue bool false" "$SETTINGS" 2>/dev/null || true
fi

# Checks: a missing piece here would crash the host at launch, so stop now.
STOREBUNDLE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$FW/Info.plist")"
if [ "$STOREBUNDLE" != "com.SideStore.SideStore" ]; then
  echo "::error title=embed-sidestore::SideStore bundle id is $STOREBUNDLE, expected com.SideStore.SideStore"
  exit 1
fi
test -f "$FW/LCAppInfo.plist" || { echo "::error title=embed-sidestore::LCAppInfo.plist is missing"; exit 1; }

echo "==> Embedded SideStore: $STOREBUNDLE"
du -sh "$FW"
