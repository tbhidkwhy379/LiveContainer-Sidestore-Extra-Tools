# Unified Sideload Host — LiveContainer + SideStore + Extra Tools

One unsigned `.ipa` that combines the official recombined **LiveContainer +
SideStore** build with **Extra Tools**, a module of this repository.

- **Host app:** LiveContainer (the single outer `.app`).
- **Bundle ID:** `com.kdt.livecontainer` (the standard LiveContainer bundle ID,
  so it installs over an existing LiveContainer and keeps Shortcuts working).
- **Built-in SideStore:** built from the pinned `LiveContainerSupport` source
  during the run and embedded as `SideStoreApp.framework`, the same way the
  official LiveContainer + SideStore build does it.
- **Extra Tools:** the built-in **Function Menu** tab inside the same host app.
  There is **no** second `.ipa`.
- **One setup:** one pairing file, one container, one WireGuard profile
  (`Configs/Loopback.conf`) for SideStore and Extra Tools.
- **CI:** GitHub Actions builds `UnifiedSideloadHost.ipa` on pushes to `main`,
  pull requests and manual runs, and publishes a GitHub Release on every `v*`
  tag.

The output is always `UnifiedSideloadHost.ipa`.

---

## Extra Tools — Function Menu

Header: **Function Menu**. Four functions, nothing else.

| Function | What it does |
|---|---|
| **Side by Side** | Sets up someone else's iPhone from yours. Sign with **your saved Apple ID** (default) or their temporary Apple ID, pair their phone by PIN, then sign and install an `.ipa` on theirs with the pairing file, SideStore certificate and anisette server handed over. The peer pairing and chosen `.ipa` are saved for later refreshes. |
| **Pairing** | One persistent pairing file for the host, SideStore and all Extra Tools actions. Creates one for this iPhone (iOS 27), or imports, validates, copies, shares and keeps one. Only the explicit **Reset / Unpair** button with confirmation removes it. |
| **Entitlements** | Lists the apps installed directly on this iPhone, **including LiveContainer itself (`com.kdt.livecontainer`)**, and turns on **Increased Memory Limit** for their App IDs. Supports App Groups with the team ID (`group.<bundleID>.<teamID>`), Inter-App Audio and the other free-account keys; paid-only keys are clearly marked and stripped on free Apple IDs. Saves `.entitlements` files, syncs SideStore custom entitlement files, and applies supported App ID capabilities. Apps running inside LiveContainer are not listed. |
| **Location** | Map, pin, coordinates, presets and GPX export. **Apply** and **Clear** simulate the position through developer services. Checks whether the personalized DDI is already mounted before remounting, reports the real device error code, and offers Clear / Re-download DDI cache recovery. |

Settings (gear): the tunnel choice, anisette server, `Loopback.conf` export,
pairing location, repository link and licences.

### Apple Account and privacy

- Signing runs on the iPhone. The password is used for Apple's sign-in (SRP) and
  is never saved anywhere.
- For your own account, only the developer session token is stored encrypted at
  rest in the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`, never iCloud
  synchronised). Extra Tools restores it at launch, so you do not sign in again
  for every refresh, install or entitlement change. The Account card and Settings
  have **Sign Out / Forget Account** and **Switch Account**. Forget Account also
  deletes the signing key and anisette state.
- For Side by Side with their account, the temporary session stays in memory and
  is deleted when you tap **Done**. With **Use my saved Apple ID** on (default),
  their app is signed with your saved Keychain token instead.
- A signing key and anisette state are stored in the app's private folder. The
  anisette server (default `ani.iloader.app`, changeable) receives device
  identifiers, never the Apple ID or password.

### Bundled WireGuard profile

`Loopback.conf` and `SideStore.conf` are inside the `.app`. One tap in Extra
Tools › Settings opens the share sheet with `Loopback.conf` for the WireGuard
app.

### App group

The host app, the LiveWidget extension and the built-in SideStore all use one
App Group: `group.com.SideStore.SideStore`. It is the same value in the host
and widget entitlements, in `Info.plist` `ALTAppGroups` and in the SideStore
hook.

The runtime lookup reads `ALTAppGroups`, the embedded provisioning profile and
the process entitlements first. It also tries the team-suffixed form, because
some signers add a team ID. CI reads the packaged entitlements with `codesign`
and fails if the host and widget values differ or are missing.

If a signer grants no App Group, SideStore logs a warning and uses a private
folder in the host sandbox (`Library/Application Support/SideStore`). It still
opens its database and does not stop at the App Group alert.

### Loopback tunnel choice

Extra Tools › Settings, and the Pairing screen, offer two tunnels:

1. **WireGuard** — the default. Keeps the bundled `Loopback.conf` and
   `SideStore.conf`, with one-tap **Export Loopback.conf to WireGuard**.
2. **LocalDevVPN (already installed)** — switches the instructions and the
   tunnel check to the LocalDevVPN app you installed. LocalDevVPN code is not
   embedded in this `.ipa`.

The choice is saved, and Settings and Pairing show matching steps.
**Check tunnel** opens a TCP connection through the tunnel to lockdownd at
`10.7.0.1:62078`, so the same check works for both.

---

## How the Extra Tools workflows behave

The networked parts live in `bridge/`, a small Rust library on
[`idevice`](https://github.com/jkcoxson/idevice) and
[`isideload`](https://github.com/nab138/isideload). The app loads it from
`Frameworks/ExtraToolsBridge.dylib`.

**Side by Side.** Both iPhones on one Wi-Fi.

1. Keep **Use my saved Apple ID** on to sign with your saved Keychain account, or
   turn it off so they type their own Apple ID on your phone.
2. Tap *Start pairing*. On their phone (iOS 27, Developer Mode on) they pick
   "Extra Tools (Side by Side)" under Privacy & Security › Developer Mode and
   type the PIN. For iOS 17.4–26, import a remote pairing file made on a computer
   and enter their IP address. The pairing and chosen `.ipa` are saved in
   Application Support for later refreshes.
3. Download the latest release or pick an `.ipa`.
4. Install. It is signed and installed on their phone. Free-account limits are
   reported in the result instead of failing the signature.
5. Turn on **Refresh this app when I refresh mine (same Wi-Fi)**. After the
   first install, **Refresh my apps + Side by Side app** starts SideStore's own
   refresh on this iPhone, finds the saved paired peer on the LAN, and refreshes
   their installed app too. If the other phone is not reachable, you get a clear
   notice and your own refresh is not blocked.

**Location and the app list** reach this iPhone through the loopback tunnel at
`10.7.0.1`, so they need the tunnel on and the saved remote pairing file.

**Pairing persists.** The pairing file is kept in SideStore's Documents and in
Extra Tools' protected mirror. Refreshing, launching or closing Extra Tools never
removes or replaces it. SideStore's stale `isPairingReset` flag is ignored when a
saved file exists. Only **Reset / Unpair** with confirmation removes the files.

**Increased Memory Limit** is a capability on the App ID. After turning it on,
refresh the app in SideStore so it is signed with the new profile. Free Apple IDs
support App Groups, Inter-App Audio, get-task-allow, Increased Memory Limit,
Increased Debugging Memory Limit and Extended Virtual Addressing. Game Center,
HealthKit, HomeKit, Multipath Networking and Wi-Fi Info need a paid team and are
disabled/stripped with a clear message on free accounts.

**Location DDI recovery.** Before mounting, Extra Tools checks for an already
mounted personalized DDI and queries Developer Mode. A mount rejection shows the
underlying device error code plus reminders to keep the iPhone unlocked and check
Developer Mode. **Clear / Re-download DDI cache** replaces a corrupted or
mismatched cached developer disk image.

---

## Credits

All original work on the host and the store belongs to these projects. This
repository packages them and adds Extra Tools.

| Project | Repository | What is used | License |
|---|---|---|---|
| **LiveContainer** | https://github.com/LiveContainer/LiveContainer · [releases](https://github.com/LiveContainer/LiveContainer/releases) · [docs](https://livecontainer.github.io/docs/installation/lc_sidestore) | Base host app and the official `LiveContainer + SideStore` target | **AGPL-3.0** |
| **SideStore** (`LiveContainerSupport`) | https://github.com/LiveContainer/SideStore | SideStore built from the pinned source and embedded as `SideStoreApp.framework` | **AGPL-3.0** |

Thank you to the LiveContainer and SideStore maintainers and contributors.

### License files

| File | Contents |
|---|---|
| `LICENSE` | Full GNU AGPL-3.0 text for this project |
| `Licenses/LiveContainer-LICENSE` | Original LiveContainer `LICENSE` |
| `Licenses/SideStore-LICENSE` | Original LiveContainer/SideStore `LICENSE` |
| `Licenses/THIRD_PARTY_NOTICES.md` | Attribution and modification list |

This project, including Extra Tools, is AGPL-3.0. The bridge links `idevice` and
`isideload` (MIT) and their dependencies; see `bridge/Cargo.lock`. No code from
SideInstaller or siboot is included.

---

## Security and keychain warning

> **Important, from LiveContainer's own README:**
>
> Every app you install inside LiveContainer runs inside LiveContainer's host
> process. Guest apps share keychain access groups with the host environment:
> this build, its built-in SideStore and Extra Tools have **full access to your
> data, including keychain items and login credentials**. Only run apps and
> accounts you trust.
>
> This is **not** an official LiveContainer or SideStore release, and upstream
> does not support it. Build it yourself if you can.

---

## What is inside the `.ipa`

- `Payload/LiveContainer.app` — the LiveContainer host.
- `Payload/LiveContainer.app/Frameworks/SideStoreApp.framework` — built-in
  SideStore, from the pinned source.
- `Payload/LiveContainer.app/PlugIns/LiveWidgetExtension.appex` — the store's
  widget, renamed for the host.
- Extra Tools compiled into the host target and shown as one tab.
- `Payload/LiveContainer.app/Frameworks/ExtraToolsBridge.dylib`.
- `Payload/LiveContainer.app/Loopback.conf` and `SideStore.conf`.

**Not included:** any alternative tunnel or sideload helper, `siboot`,
`a-Shell mini`, `LocalDevVPN`, an `Install` tab, a `My apps` tab, or an
unofficial-site warning.

---

## Setup: WireGuard and `Loopback.conf`

1. **Install the `.ipa`.** Use [Impactor](https://github.com/khcrysalis/Impactor)
   or [iloader](https://github.com/nab138/iloader). On iOS, trust the developer in
   Settings › General › VPN & Device Management.
2. **Install WireGuard** from the App Store. Do not sideload it.
3. **Export the profile.** Extra Tools › Settings › *Export Loopback.conf to
   WireGuard*.
4. **Turn on the tunnel server.** In the built-in SideStore, open Settings and
   turn on **EMProxy (WireGuard) Server**. Turn the WireGuard tunnel on.
5. **Finish SideStore.** Sign in, open My apps, tap Refresh All.
6. **Import the certificate into LiveContainer.** Settings › JIT-Less Mode
   Diagnose › Instant fix: import it from the built-in SideStore, an external
   SideStore, or `.p12` + `.mobileprovision` files.
7. **Get the pairing file.** SideStore makes it while it finishes its own setup.
   Then open Extra Tools › Pairing and tap *Refresh*; or import a file you keep
   elsewhere. Tap *Use in SideStore* if the file needs to be copied back.

---

## Repository layout

```
LICENSE                              Full GNU AGPL-3.0
Licenses/
  LiveContainer-LICENSE              upstream license, unchanged
  SideStore-LICENSE                  upstream license, unchanged
  THIRD_PARTY_NOTICES.md             attribution + modification list
Configs/
  Loopback.conf                      WireGuard profile bundled in the app
  SideStore.conf                     upstream SideStore profile
  pins.env                           pinned upstream commits
  Host.xcconfig                      host build settings
Sources/
  LiveContainer/                     base host (fetched at pin, not committed)
  SideStore/                         LiveContainerSupport pin (not committed)
  ExtraTools/                        the module, original code
bridge/                              Rust signing and device bridge
scripts/
  fetch-sources.sh                   pinned clone + submodules
  build-sidestore.sh                 build the pinned SideStore unsigned
  build-bridge.sh                    build bridge/ into the app
  embed-sidestore.sh                 SideStore as SideStoreApp.framework + widget
  integrate-extratools.rb            target wiring + host patches + resources
  build-ipa.sh                       archive unsigned, embed, package Payload/
.github/workflows/build-release.yml  CI build + release
```

---

## Build

Local (needs macOS, Xcode 15+, `ruby` with the `xcodeproj` gem, Rust 1.89+ with
`rustup target add aarch64-apple-ios`):

```sh
bash scripts/fetch-sources.sh
bash scripts/build-ipa.sh
# -> UnifiedSideloadHost.ipa
```

CI (`.github/workflows/build-release.yml`, `macos-15-intel`):

- Runs on pushes to `main`, `v*` tags, pull requests, or a manual start.
- Fetches the pinned sources, wires Extra Tools into the host target, archives
  unsigned (`CODE_SIGNING_ALLOWED=NO`), zips `Payload/` into
  `UnifiedSideloadHost.ipa`.
- Uploads the `.ipa` as an artifact on every run.
- On a `v*` tag, publishes a GitHub Release. It uses the repository secret
  `github_token` (`${{ secrets.github_token }}`).

Rules kept in the workflow: `timeout-minutes: 60` for the build, no `sleep` loops, no retry
loops, fail fast.

---

## Dependency conflicts and how they are handled

| Conflict | Detail | Handling |
|---|---|---|
| **Two `@main`** | Extra Tools is a module, not an app. | It has no `@main`; the host owns the entry point. |
| **Deployment target** | LiveContainer and SideStore support iOS 14+; Extra Tools uses `NavigationStack`, `MapReader` and value-based `NavigationLink`. | Host target becomes **17.4** in `Host.xcconfig` and the integration script. |
| **Tab enum** | `LCTabIdentifier` is a fixed enum in the host. | One exact-match patch adds `case extraTools`; the build fails if the enum text changes. |
| **Tab bar** | The tab bar is defined in `LCTabView.swift`. | One exact-match patch adds the Extra Tools tab in front of Settings. |
| **Two targets** | `LCTabView.swift` and `Shared.swift` compile in the `LiveContainerSwiftUI` framework target, not in the `LiveContainer` app target. | The Extra Tools sources join that framework target, so the tab bar can see them. `Loopback.conf` and `SideStore.conf` stay on the app target. |
| **xcodeproj schema** | Xcodeproj 1.28.1 rejects a `PBXHeadersBuildPhase` in a newer file system synchronized group exception set, and LiveContainer's project has one. | `scripts/integrate-extratools.rb` accepts any `PBXBuildPhase` for that attribute before it opens the project. |
| **Synchronized Resources folder** | Upstream `Resources/` is a file system synchronized group, so a new reference cannot go inside it. | The two `.conf` files get their own group with explicit resource entries. |
| **Pairing paths** | SideStore keeps `PairingFile_RemoteRP.plist` and `PairingFile_Lockdown.plist` in its own container. | Extra Tools resolves `<LC home>/Documents/SideStore[/Documents]` and writes there; it never invents a path. |
| **Keychain** | A free sideloaded account can lose the iCloud Keychain entitlement. | Synchronizable item first, local keychain fallback, status shown in Settings. |
| **Simulator slice** | Upstream builds are arm64-only. | `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64`. |
| **`LocalDevVPN` vs EMProxy** | Old docs say `LocalDevVPN`; current SideStore uses EMProxy. | `Configs/Loopback.conf` points at EMProxy on `127.0.0.1:51820`. |
| **Nightly download** | The rolling `nightly` release no longer ships a combined IPA. | The pipeline builds the host from source at a pinned commit. |

---

## Known limits (read before you trust a feature)

- **Device flows are not yet verified on hardware:** pairing, signing, install,
  app listing, Same-Wi-Fi refresh and location. They are built on `idevice` and
  `isideload`; the SideStore refresh helper uses SideStore's own App Intent flow.
- **Pairing by PIN needs iOS 27** on the phone being paired. Earlier versions need
  a remote pairing file from a computer.
- **Self-pairing** has about half a minute in the background to finish. The
  generated file is persistent and is only removed by Reset / Unpair.
- **Side by Side Same-Wi-Fi refresh** needs both phones on the same Wi-Fi, the
  other iPhone unlocked, its VPN off, the saved IPA/pairing intact, and an active
  Apple ID session. The other phone is targeted at its saved pairing address.
- **Saved Apple account** restores from the Keychain token. If Apple expires or
  refuses the token, Extra Tools clears it and asks you to sign in again.
- **Simulated location** lasts only while Extra Tools stays open.
- **Free accounts** are limited by Apple: a few apps and App IDs per week, and
  seven-day signatures.
- **Without an App Group**, SideStore cannot open its database.
- **Live Activity extension** from LiveContainer is unchanged.
