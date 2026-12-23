# CLAUDE.md

## Purpose

Builds one unsigned iOS `.ipa` (`UnifiedSideloadHost.ipa`): upstream LiveContainer
with SideStore embedded, plus **Extra Tools**, this repo's own SwiftUI tab.
Upstream code is fetched at pinned commits at build time and never committed.
AGPL-3.0. Bundle ID `com.kdt.livecontainer`.

## Structure

```
Configs/            pins.env (upstream SHAs), Host.xcconfig, WireGuard profiles
Sources/ExtraTools/ original SwiftUI code
  Bridge/           dylib loader, Apple sign-in, prompts, PIN pairing
  SideBySide/       set up another iPhone; loopback tunnel probe
  Pairing/          parser, store, view
  Entitlements/     installed apps + memory limit, profile export
  Location/         map, GPX, simulated location
  FunctionMenu/, Design/, Settings/
Sources/*/Upstream/ fetched, gitignored. Never hand-edit
bridge/             Rust cdylib on idevice + isideload (lib.rs, account.rs, device.rs)
scripts/            build pipeline
.github/workflows/  build-release.yml
Licenses/           upstream licences and the modification list
```

## Scripts

| Script | Does |
|---|---|
| `fetch-sources.sh` | Shallow-fetches both upstreams at the pins |
| `build-ipa.sh` | Entry point: runs integration first (it patches both upstreams), then builds SideStore, archives, checks, zips |
| `build-sidestore.sh` | Builds SideStore unsigned |
| `embed-sidestore.sh` | Converts it to `SideStoreApp.framework` |
| `integrate-extratools.rb` | Patches upstream, adds Swift files to the Xcode project |
| `build-bridge.sh` | Builds `bridge/` for iOS into `Frameworks/` |

## Build and verify

Needs macOS, Xcode 15+, Ruby, Rust 1.89+ (`rustup target add aarch64-apple-ios`).

```sh
bash scripts/fetch-sources.sh
bash scripts/build-ipa.sh
```

No unit tests. Open a pull request to run the CI build. Device behaviour needs
two physical iPhones.

Checks that work on Linux:

```sh
for f in scripts/*.sh; do bash -n "$f"; done
cargo build --locked --manifest-path bridge/Cargo.toml   # host type-check
# Patch check, in a throwaway copy after fetch-sources.sh (needs xcodeproj gem):
cp Configs/*.conf Sources/LiveContainer/Upstream/Resources/
ruby scripts/integrate-extratools.rb
```

## Bridge interface

`et_call(request_json, callback, context)` returns `{"ok", "result" | "error"}`;
free it with `et_free`. Operations: `signin`, `signout`, `pair_host`, `install`,
`apps`, `enable_memory`, `location_set`, `location_clear`. The callback receives
events (`progress`, `2fa`, `certificates`, `advertise`, `pin`) and returns a
`strdup`'d answer. Add an operation in `dispatch` in `lib.rs`.

## Conventions

- New `.swift` files under `Sources/ExtraTools/` are picked up automatically.
- They compile into the `LiveContainerSwiftUI` target; avoid type names that
  collide with upstream.
- Long-running state lives in shared model objects, so tab switches don't cancel it.
- Do not fake success. Say what a feature needs.
- Never save or log an Apple ID password. Never revoke a certificate without asking.
- SideInstaller (no binary distribution, non-commercial) and siboot (no licence)
  are design references only. Do not copy their code.
- Shell scripts use `set -euo pipefail` and report failures as `::error` annotations.

## Constraints and gotchas

- **Patch markers** must not appear in the unpatched text; the script aborts.
- **One App Group value:** `group.com.SideStore.SideStore`. The host and
  widget entitlements, `Info.plist` `ALTAppGroups` and the SideStore hook must
  match. The lookup reads `ALTAppGroups`, the provisioning profile and the
  process entitlements first, then team-suffixed forms.
- **SideStore gets no app group file hook** (`if(!isSideStore)` in upstream).
  If `containerURL` returns nil, `FileManager+SharedDirectories.swift` falls
  back to `Library/Application Support/SideStore` in the host sandbox with a
  warning. The `lc_save:` guard still makes saves a logged no-op until a store
  loads.
- **No app group fallback** in `+[LCSharedUtils appGroupPath]`: `LCBootstrap.m`
  queries `NSFileManager` directly.
- **Packaged entitlements:** `scripts/build-ipa.sh` signs the host ad hoc with
  the resolved `entitlements.xml`, so CI can read host and widget App Groups
  with `codesign -d --entitlements :-`.
- **TLS:** the bridge installs rustls's `ring` provider before any HTTP client,
  or sign-in panics. Keep `ring` in both `idevice` and `isideload`.
- **Tunnel:** reach this iPhone at `10.7.0.1` (lockdownd 62078, RemotePairing
  49152). EMProxy's 51820 is UDP.
- **Pairing handoff:** write `ALTPairingFile.mobiledevicepairing` to SideStore's
  Documents; SideStore migrates it and selects the protocol.
- **Deployment target 17.4** is repeated in `pins.env`, `Host.xcconfig` and
  `integrate-extratools.rb`.
- The CI marker string `Sideload to a nearby device` must stay in Extra Tools.
- CI pins the runner in `build-release.yml`; needs Rust and the iOS target.
- After changing a pin, delete `Sources/*/Upstream/`.

## Needs verification on devices

Swift compile and iOS linking are checked only by CI. Pairing, tunnel, signing,
install, container writes, disk image mount and location have not run on hardware.
