# Unified Sideload Host — LiveContainer + SideStore + Extra Tools

One unsigned `.ipa` that combines the official recombined **LiveContainer +
SideStore** build with **Extra Tools**, a module of this repository.

- **Host app:** LiveContainer (the single outer `.app`).
- **Bundle ID:** `com.kdt.livecontainer` (the standard LiveContainer bundle ID,
  so existing installs and Shortcuts keep working).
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
| **Side by Side** | Finds another iPhone on the same Wi-Fi with Bonjour, or connects to the IP address from Settings › Wi-Fi, finds an open transfer port (with a manual port override), shows LAN reachability, checks the pairing file and the loopback tunnel, explains how to move a pairing file to the other phone, takes an `.ipa` and sends it with live progress. |
| **Pairing** | One pairing file for the host and SideStore. Reads the file the built-in SideStore made, imports one you already have, validates it, keeps a copy in `Documents/ExtraTools/Pairing`, writes it into SideStore's Documents folder, shares or removes it, and asks SideStore to reload. Shows **Paired / Ready for SideStore** with **Use in SideStore**. Extra Tools does not create pairing records itself. |
| **Entitlements** | Lists the sideloaded apps in this host with bundle ID, version and container, lets you tick the apps, toggles real capabilities (**Increased Memory Limit**, extended virtual addressing, **Game Center**, HealthKit, HomeKit, multipath networking, Wi-Fi info, debugging), marks each key as free-Apple-ID or paid-team, and saves one `.entitlements` file per selected app. An imported profile fills the toggles and lists unknown keys. |
| **Location** | Interactive **MapKit** map. Drag anywhere to move the pin, or tap to jump. The pin stays in step with the latitude and longitude fields. Presets, validation, save, copy coordinates and a real GPX export. **Apply** and **Clear** fail honestly: a real change needs `com.apple.dt.simulatelocation` over paired developer services (`idevicesimulate`, or a linked `idevice`/RemoteXPC bridge), and this build ships no such bridge. |

Settings (gear): the **Loopback VPN selector** (WireGuard with the bundled
`Loopback.conf`, or your installed LocalDevVPN app), keychain mode for Apple
Account storage, `Loopback.conf` export, pairing location, **About Me** with the
repository link, AGPL-3.0 and `/Licenses/`, version and license.

### Sign-in storage

Apple Account material goes to the **iOS Keychain** only.

1. First try: iCloud Keychain, `kSecAttrSynchronizable: true`,
   `kSecAttrAccessibleAfterFirstUnlock`.
2. If that fails with `errSecMissingEntitlement` (a free sideloaded account often
   loses the iCloud Keychain entitlement), the store falls back to the local
   encrypted keychain (`kSecAttrSynchronizable: false`) and Settings shows a note
   that says so.

Nothing is written to a file or to `UserDefaults`, except non-secret values
(simulated location, pairing host identifiers).

### Bundled WireGuard profile

`Loopback.conf` and `SideStore.conf` are inside the `.app`. One tap in Extra
Tools › Settings opens the share sheet with `Loopback.conf` for the WireGuard
app.

### App groups (no manual setup)

`ALTAppGroups` is set to the neutral default `group.com.unifiedsideload.host`. Signers
that auto-register groups (SideStore, AltStore) create it with zero user steps.
When no group is available, the build patches keep the host and guest apps from
crashing. There is no substitute shared folder: LiveContainer then keeps its
apps in its own Documents folder.

### Loopback tunnel choice

Extra Tools › Settings, and the Pairing screen, offer two tunnels:

1. **WireGuard** — the default. Keeps the bundled `Loopback.conf` and
   `SideStore.conf`, with one-tap **Export Loopback.conf to WireGuard**.
2. **LocalDevVPN (already installed)** — switches the instructions and the
   tunnel check to the LocalDevVPN app you installed. LocalDevVPN code is not
   embedded in this `.ipa`.

The choice is saved, and Side by Side and Pairing show matching steps.
**Check tunnel** opens a TCP connection through the tunnel to lockdownd at
`10.7.0.1:62078`, so the same check works for both.

---

## How the Extra Tools workflows behave

**Side by Side.** Both devices publish and browse the Bonjour service
`_sideloadhost._tcp`. The sending side shows the found devices, connects to one,
checks that a pairing file exists, lets the user pick an `.ipa`, and uploads it to
the receiver at `http://<device>.local:<port>/install` as an
`application/octet-stream` body. `NSLocalNetworkUsageDescription` and
`NSBonjourServices` are added to the app's `Info.plist` during the build.

**Pairing.** Extra Tools works on the file, not on the device. It reads
`PairingFile_RemoteRP.plist` and `PairingFile_Lockdown.plist` from SideStore's
Documents folder, checks the key set before it copies anything, writes the file
back, and posts the `com.SideStore.PairingFileChanged` Darwin notification (the
pinned SideStore does not observe it yet). It opens no network connection and
sends no pairing request.

**Entitlements.** The toggles map to real entitlement keys. The export is a
standard XML `.entitlements` file. Extra Tools writes the file; it does not sign
apps. A sideloaded app keeps its old rights until it is signed again with the
file.

**Location.** The map, the pin, the text fields, the presets, the validation, the
saved point, the copied coordinates and the GPX export all work offline. The page
opens no network connection. It states what a real apply needs, and does not
pretend to send a position.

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

Everything shipped here, including Extra Tools, is AGPL-3.0. No code or assets
from other sideload helper projects are included.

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
6. **Import the certificate into LiveContainer.** Settings › Import Certificate
   from SideStore.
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
scripts/
  fetch-sources.sh                   pinned clone + submodules
  build-sidestore.sh                 build the pinned SideStore unsigned
  embed-sidestore.sh                 SideStore as SideStoreApp.framework + widget
  integrate-extratools.rb            target wiring + host patches + resources
  build-ipa.sh                       archive unsigned, embed, package Payload/
.github/workflows/build-release.yml  CI build + release
```

---

## Build

Local (needs macOS, Xcode 15+, `ruby` with the `xcodeproj` gem):

```sh
bash scripts/fetch-sources.sh
bash scripts/build-ipa.sh
# -> UnifiedSideloadHost.ipa
```

CI (`.github/workflows/build-release.yml`, `macos-15-intel`):

- Runs on pushes to `main`, `v*` tags, pull requests, or a manual start. The build job pins the
  Intel macOS image, because the arm64 hosted runners queue for a long time
  and the job is cancelled when no arm64 runner is free.
- Fetches the pinned sources, wires Extra Tools into the host target, archives
  unsigned (`CODE_SIGNING_ALLOWED=NO`), zips `Payload/` into
  `UnifiedSideloadHost.ipa`.
- Uploads the `.ipa` as an artifact on every run.
- On a `v*` tag, publishes a GitHub Release. It uses the repository secret
  `github_token` (`${{ secrets.github_token }}`).

Rules kept in the workflow: `timeout-minutes: 45`, no `sleep` loops, no retry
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

- **Not compiled on this machine.** There is no macOS or Xcode here. The first
  real check is the GitHub Actions run.
- **Side by Side needs a receiver.** Bonjour discovery, manual IP, port search
  (8987–8991, or a port you type), pairing check, `.ipa` picker and the upload
  with progress are implemented. The other iPhone must run a receiver that
  accepts `POST /install` and signs the app; this repository does not ship that
  receiver.
- **Pairing records come from SideStore or from a file.** The built-in SideStore
  runs the device pairing during its own setup and writes
  `PairingFile_RemoteRP.plist` / `PairingFile_Lockdown.plist` in its Documents
  folder. Extra Tools reads that file, or one you import. It does not link a
  pairing or tunnel library, so it cannot create a record itself.
- **Location apply needs a helper.** The map, pin, fields, presets, validation,
  GPX export, save and copy all work offline. Apply and Clear show the real need
  instead of sending a request: `com.apple.dt.simulatelocation` over paired
  developer services, for example `idevicesimulate` from libimobiledevice on a
  paired computer, or a linked `idevice`/RemoteXPC bridge. The LocalDevVPN
  tunnel carries SideStore traffic only; it does not provide that service.
- **Entitlements are written, not applied.** Extra Tools saves one
  `.entitlements` file per selected app under
  `Documents/ExtraTools/Entitlements/<bundle-id>.entitlements`. The file only
  takes effect when the app is signed again with a profile that allows the key.
- **SideStore reload:** Extra Tools posts `com.SideStore.PairingFileChanged`,
  but the pinned SideStore source has no observer for it. Quit and reopen the
  host so SideStore reads the new file.
- **Live Activity extension** from LiveContainer is unchanged and not part of
  this work.
