# CLAUDE.md

## Purpose

Builds one unsigned iOS `.ipa` (`UnifiedSideloadHost.ipa`): upstream LiveContainer
with SideStore embedded, plus **Extra Tools**, this repo's own SwiftUI tab.
Upstream code is fetched at pinned commits at build time and never committed.
AGPL-3.0. Bundle ID `com.kdt.livecontainer.extra`.

## Structure

```
Configs/            pins.env (upstream SHAs), Host.xcconfig, Loopback.conf, SideStore.conf
Sources/ExtraTools/ the only original app code
  FunctionMenu/     tab root and the four-tool enum
  Design/           shared cards, buttons, colours
  SideBySide/       Bonjour discovery, port scan, .ipa upload, tunnel probe
  Pairing/          pairing file parser, store, view
  Entitlements/     capability catalog, profile import, per-app export
  Location/         map, presets, GPX (no real location spoofing)
  Settings/         VPN mode, WireGuard export, settings sheet
  Security/         keychain wrapper
Sources/*/Upstream/ fetched, gitignored. Never hand-edit
scripts/            build pipeline
.github/workflows/  build-release.yml, update-sidestore.yml
Licenses/           upstream licences and the modification list
```

## Scripts

| Script | Does |
|---|---|
| `fetch-sources.sh` | Shallow-fetches both upstreams and submodules at the pins |
| `build-ipa.sh` | Entry point: runs the two below plus the integrator, archives, checks, zips |
| `build-sidestore.sh` | Builds SideStore unsigned to `build/SideStore.ipa` |
| `embed-sidestore.sh` | Converts it to `SideStoreApp.framework`, adds the widget and plist keys |
| `integrate-extratools.rb` | Patches upstream, adds Swift files and configs to the Xcode project |

## Build and verify

Needs macOS, Xcode 15+, Ruby.

```sh
bash scripts/fetch-sources.sh
bash scripts/build-ipa.sh
```

There are no unit tests. The real check is the "Build unsigned .ipa" CI job;
open a pull request to run it. UI and network behaviour need a physical iPhone.

Checks that work without macOS (after `fetch-sources.sh`):

```sh
for f in scripts/*.sh; do bash -n "$f"; done
# Exercises every patch on the real upstream. Needs the xcodeproj gem.
# Run it in a throwaway copy of the repo: it modifies Upstream/.
cp Configs/*.conf Sources/LiveContainer/Upstream/Resources/
ruby scripts/integrate-extratools.rb
```

## Conventions

- Extra Tools uses Apple frameworks only. No third-party dependencies.
- New `.swift` files under `Sources/ExtraTools/` are picked up automatically.
- They compile into the `LiveContainerSwiftUI` framework target, so they can use
  upstream types such as `LCPath`, and type names must not collide with upstream.
- UI uses `ExtraToolsCard`, `ExtraToolsPrimaryButton`, `ExtraToolsTheme`.
- Do not fake success. A feature that cannot work says what it needs.
- Shell scripts use `set -euo pipefail` and report failures as `::error` annotations.

## Constraints and gotchas

- **Patch markers:** in `integrate-extratools.rb`, the "already applied" marker
  must not appear in the unpatched text, or the patch is silently skipped. The
  script now aborts on this.
- **No app group fallback:** overriding `+[LCSharedUtils appGroupPath]` alone
  breaks shared apps, because `LCBootstrap.m` queries `NSFileManager` directly.
- **Tunnel probe:** EMProxy listens on UDP `127.0.0.1:51820`. Test the tunnel
  with TCP to `10.7.0.1:62078`, never TCP to 51820.
- **Pairing formats:** RemoteRP has `private_key`, `public_key`, `identifier`.
  Lockdown has certificates and root keys.
- **Deployment target 17.4** is repeated in `pins.env`, `Host.xcconfig` and
  `integrate-extratools.rb`. Change all three.
- The CI marker string `Sideload to a nearby device` must stay in Extra Tools,
  or change the check in `build-release.yml` too.
- CI pins `macos-15-intel` because arm64 runners queued too long.
- After changing a pin, delete `Sources/*/Upstream/`: local patches block checkout.

## Pairing flows

- **iOS 27+:** on-device self-pairing is offered (Generate pairing file on-device). It needs a private pairing entitlement and the iOS 27 Remote Pairing host APIs, so unsigned builds use a stub (`OnDevicePairingStub`).
- **iOS 17.4–26.x:** only importing a pairing file works (RemoteRP with `private_key`/`public_key`/`identifier`, or lockdown). Import stays available on iOS 27+ as a fallback.
- **Receiverless Side by Side:** the target iPhone needs no receiver app. With its IP known, probe port 62078 (fast timeout) then run a lockdown Pair with a Trust prompt (Trust card shows only once lockdownd answers), using a fresh HostID (UUID) per run. Without an IP on iOS 27+, the target pairs from its own Settings via Remote Pairing (`pairPeer`), remembering `pairedAddress` in memory for retries. Records are written into the target app's container via `house_arrest_vend_container` without sending this phone's Apple ID certificate. Private pairing APIs are isolated behind `ReceiverlessPairingEngine`; unsigned builds use `ReceiverlessPairingStub`.

## Known open issues

- Bonjour peers are addressed as `<service name>.local`, which is not always the
  device's hostname. Manual IP is the reliable path.
- This repo has no receiver for `POST /install`.
- Leaving Side by Side (tab switch or "Open Pairing") cancels a transfer.
- The pinned SideStore does not observe the pairing notification, and picks a
  pairing file only if its own preferred or active protocol is set.
- `update-sidestore.yml` records `SIDESTORE_STABLE_TAG`, but the build uses
  `SIDESTORE_SHA` from the LiveContainer fork.
- `SecureAccountStore.save`/`load` have no callers: nothing stores credentials yet.
