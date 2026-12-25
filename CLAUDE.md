# CLAUDE.md

## Purpose

Builds one unsigned iOS `.ipa` (`UnifiedSideloadHost.ipa`): upstream LiveContainer
plus **Extra Tools**, this repo's own SwiftUI tab. SideStore is **not** embedded;
signing and refresh go through the Extra Tools bridge (`isideload`, with behaviour
adapted from the MIT BariStore/siboot engine).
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
  Signing/          Signing tab; SigningService (sign, refresh, export)
  JITLess/          certificate import for LiveContainer's JIT-less mode
  Shortcuts/        ExtraToolsIntentRunner, what the host's intents call
Sources/ExtraToolsHost/
                    App Intents and AppShortcutsProvider, app target only; must
                    not link LiveContainerSwiftUI (found by class name)
  Location/         map, GPX, simulated location
  FunctionMenu/, Design/, Settings/
Sources/*/Upstream/ fetched, gitignored. Never hand-edit
bridge/             Rust cdylib on idevice + isideload (lib.rs, account.rs,
                    custom.rs, device.rs)
scripts/            build pipeline
.github/workflows/  build-release.yml
Licenses/           upstream licences and the modification list
```

## Scripts

| Script | Does |
|---|---|
| `fetch-sources.sh` | Shallow-fetches LiveContainer at the pin |
| `build-ipa.sh` | Entry point: integrates, archives, builds the bridge, checks, zips |
| `build-sidestore.sh`, `embed-sidestore.sh` | Unused since SideStore was removed |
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
free it with `et_free`. Operations: `signin`, `restore_session`, `signout`,
`reset_anisette`, `pair_host`, `install`, `refresh_profile`, `apps`,
`pairing_apps`, `pairing_write`, `enable_memory`, `apply_entitlements`,
`location_set`, `location_clear`, `install_custom`, `check_certificate`,
`export_certificate`, `refresh_all`. The callback receives events (`progress`,
`2fa`, `certificates`, `advertise`, `pin`) and returns a `strdup`'d answer. Add
an operation in `dispatch` in `lib.rs`.

`signin` returns the token-only session fields (`adsid`, token, duration,
expiry) and team metadata (`team_id`, `team_name`, `is_free`). Swift stores
those in the Keychain for `mine` only and restores them with `restore_session`.
Passwords are never stored. `theirs` stays memory-only.

## Conventions

- New `.swift` files under `Sources/ExtraTools/` are picked up automatically.
- They compile into the `LiveContainerSwiftUI` target; avoid type names that
  collide with upstream.
- LiveContainer itself (`com.kdt.livecontainer`) is included in the entitlement
  app picker; its extensions (`com.kdt.livecontainer.*`) and guest apps inside
  LiveContainer are excluded.
- Entitlements are not locked or stripped by Extra Tools. Every selected key is
  attempted on any Apple ID like siboot; Apple's rejection is reported per key.
  After signing, a key counts as applied only if it is in the signed
  executable's entitlements. Personal VPN is enabled on the App ID before the
  profile is downloaded.
  App Groups are written as `group.<bundleID>.<teamID>`.
- Pairing files are persistent. Never delete or overwrite an existing saved
  pairing automatically; only the confirmed Reset / Unpair action removes files.
- DDI mount checks for an already-mounted personalized image and Developer Mode
  first, surfaces the device error code, and repairs a corrupt cache on Apply.
- Background keep-alive uses `BackgroundKeepAlive` (CLLocationManager every 7 s,
  `isIdleTimerDisabled`, background task renewal) during pairing, Side by Side
  install/refresh and simulated location sessions. `UIBackgroundModes` includes
  `location`.
- A custom certificate signs without an Apple ID. Its `.p12` and profile live in
  Application Support, the password in the Keychain. Refresh needs an Apple ID.
- Exported `.p12` files use 3DES with a SHA-1 MAC so `SecPKCS12Import` opens them.
- Long-running state lives in shared model objects, so tab switches don't cancel it.
- Do not fake success. Say what a feature needs.
- Never save or log an Apple ID password. Never revoke a certificate without asking.
- SideInstaller (non-commercial) files in `tools.zip` are not copied. Only the
  MIT-licensed BariStore engine behaviors are adapted as original code and
  attributed in `Licenses/THIRD_PARTY_NOTICES.md` (license in
  `Licenses/BariStore-MIT.txt`). The archive itself is removed before commit.
- Shell scripts use `set -euo pipefail` and report failures as `::error` annotations.

## Constraints and gotchas

- **Patch markers** must not appear in the unpatched text; the script aborts.
- **One App Group value:** `group.com.SideStore.SideStore` (the name stays for
  compatibility). The host entitlements and `Info.plist` `ALTAppGroups` must
  match. Shortcuts/Share extensions fall back to `UserDefaults.standard` when no
  App Group is usable.
- **No app group fallback** in `+[LCSharedUtils appGroupPath]`: `LCBootstrap.m`
  queries `NSFileManager` directly.
- **No SideStore leftovers in CI:** there is no `LiveWidgetExtension.appex` and
  no `sidestore-com.kdt.livecontainer` URL scheme; both came from embedding
  SideStore.
- **Packaged entitlements:** `scripts/build-ipa.sh` signs the host ad hoc with
  the resolved `entitlements.xml`, so CI can read the host App Group
  with `codesign -d --entitlements :-`.
- **TLS:** the bridge installs rustls's `ring` provider before any HTTP client,
  or sign-in panics. Keep `ring` in both `idevice` and `isideload`.
- **Tunnel:** reach this iPhone at `10.7.0.1` (lockdownd 62078, RemotePairing
  49152). EMProxy's 51820 is UDP.
- **Pairing identity:** each self-pairing uses a unique sending host, pairing
  identifier and UDID so it does not collide with siboot or older known hosts.
- **Anisette:** bridge rotates macOS-library anisette servers, skips Android ADI
  servers (`-80046`), drops `ani_state` when the server or client info changes,
  and rotates advertised/current-Mac client-info claims on the retryable
  `-29004`/`-45061`/`-2` errors. The current Mac identity is
  `<MacBookPro18,3> <Mac OS X;26.6;25F84> ...`; never send `<macOS;` (HTTP 503).
  Extra Tools Settings has a Reset Anisette State button for the bridge identity.
- **Pairing handoff:** when the signed app embeds SideStore (a user's own IPA),
  `install` writes `ALTPairingFile.mobiledevicepairing` to its Documents.
- **Refresh:** `refresh_all` installs a fresh profile for every installed app
  (and extension) with an App ID under the signed-in account. Side by Side does
  this for this iPhone, then re-signs and installs the saved IPA on the peer.
- **Shortcuts** run non-interactively: certificate questions are declined.
- **Keychain account:** service `com.kdt.livecontainer.extratools.apple-session`,
  account `mine`, `AfterFirstUnlockThisDeviceOnly`, token JSON only (never password).
- **DDI mount:** `ImageMounter.lookup_image("Personalized")` and `copy_devices` are
  checked before mounting; `query_developer_mode_status` runs first. Device errors
  are reported with their raw code and Developer Mode/lock hints. The Swift DDI
  cache validates files and can be cleared/re-downloaded.
- **Deployment target 17.4** is repeated in `pins.env`, `Host.xcconfig` and
  `integrate-extratools.rb`.
- The CI marker string `Sideload to a nearby device` must stay in Extra Tools.
- CI pins the runner in `build-release.yml`; needs Rust and the iOS target.
- After changing a pin, delete `Sources/*/Upstream/`.

## Needs verification on devices

Swift compile and iOS linking are checked only by CI. Pairing, tunnel, signing,
install, container writes, disk image mount and location have not run on hardware.
