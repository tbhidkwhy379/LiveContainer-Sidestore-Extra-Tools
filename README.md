# Unified Sideload Host — LiveContainer + SideStore + Extra Tools

One unsigned `.ipa` that combines the official recombined **LiveContainer +
SideStore** build with **Extra Tools**, a module of this repository.

- **Host app:** LiveContainer (the single outer `.app`).
- **Built-in SideStore:** `LiveContainerSupport` branch, embedded exactly as
  upstream does.
- **Extra Tools:** the built-in **Function Menu** tab inside the same host app.
  There is **no** second `.ipa`.
- **One setup:** one pairing file, one container, one WireGuard profile
  (`Configs/Loopback.conf`) for SideStore and Extra Tools.
- **CI:** GitHub Actions builds `UnifiedSideloadHost.ipa` on every push and
  publishes a GitHub Release on every `v*` tag.

The output is always `UnifiedSideloadHost.ipa`.

---

## Extra Tools — Function Menu

Header: **Function Menu**. Four functions, nothing else.

| Function | What it does |
|---|---|
| **Side by Side** | Finds another iPhone nearby over local Wi-Fi or peer-to-peer Wi-Fi, shows its connection state, checks the pairing file and the EMProxy tunnel, takes an `.ipa` from the document picker and sends it to that device with a live byte and percent progress bar. |
| **Pairing** | Generates a fresh pairing record on the device itself over the loopback tunnel, writes `PairingFile_Lockdown.plist` into SideStore's Documents folder, keeps a copy in `Documents/ExtraTools/Pairing`, and asks SideStore to reload. Also imports, validates, shares and removes a file, and shows **Paired / Ready for SideStore** with **Use in SideStore** / **Re-pair**. |
| **Entitlements** | Toggles the extra capabilities a sideloaded app can ask for — **Increased Memory Limit**, extended virtual addressing, **Game Center**, HealthKit, HomeKit, multipath networking, Wi-Fi info and debugging — then exports a real `.entitlements` property list. An imported profile or plist fills the toggles and lists unknown keys. |
| **Location** | Interactive **MapKit** map. Drag anywhere to move the pin, or tap/long-press to jump. The pin stays in step with the latitude and longitude fields. Sends and clears a simulated position through the loopback helper, keeps presets and validation, shares GPX, and has **Reset to Real Location**. |

Settings (gear): keychain mode for Apple Account storage, `Loopback.conf`
export, pairing location, version and license.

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

---

## How the Extra Tools workflows behave

**Side by Side.** Both devices publish and browse the Bonjour service
`_sideloadhost._tcp`. The sending side shows the found devices, connects to one,
checks that a pairing file exists, lets the user pick an `.ipa`, and uploads it to
the receiver at `http://<device>.local:<port>/install` as an
`application/octet-stream` body. `NSLocalNetworkUsageDescription` and
`NSBonjourServices` are added to the app's `Info.plist` during the build.

**Pairing.** The service opens a TCP connection to `127.0.0.1:62078`, sends one
lockdownd `Pair` property list with a stable `HostID` and `SystemBUID`, reads one
reply, checks the record, and installs it into SideStore's Documents folder. The
request has a 20-second one-shot timeout. There is no polling and no retry loop.

**Entitlements.** The toggles map to real entitlement keys. The export is a
standard XML `.entitlements` file. Extra Tools writes the file; it does not sign
apps. A sideloaded app keeps its old rights until it is signed again with the
file.

**Location.** The map, the pin, the text fields, the presets, the validation and
the GPX export all work offline. **Apply simulated location** posts
`{"latitude":…,"longitude":…,"clear":false}` to `http://<helper>/location`, and
**Reset to Real Location** posts `{"clear":true}`. The default helper address is
`127.0.0.1:51820` and the field is editable.

---

## Credits

All original work on the host and the store belongs to these projects. This
repository packages them and adds Extra Tools.

| Project | Repository | What is used | License |
|---|---|---|---|
| **LiveContainer** | https://github.com/LiveContainer/LiveContainer · [releases](https://github.com/LiveContainer/LiveContainer/releases) · [docs](https://livecontainer.github.io/docs/installation/lc_sidestore) | Base host app and the official `LiveContainer + SideStore` target | **AGPL-3.0** |
| **SideStore** (`LiveContainerSupport`) | https://github.com/LiveContainer/SideStore | Built-in SideStore as `SideStoreApp.framework` | **AGPL-3.0** |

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
  SideStore.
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
7. **Pair once.** Extra Tools › Pairing, then *Generate pairing on this device*
   or import a file, and tap *Use in SideStore*. SideStore and Extra Tools now
   use the same file.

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
  integrate-extratools.rb            target wiring + host patches + resources
  build-ipa.sh                       archive unsigned, package Payload/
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

CI (`.github/workflows/build-release.yml`, `macos-latest`):

- Runs on every push, pull request, or manual start.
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
- **Side by Side needs a receiver.** Discovery, connection, pairing check,
  `.ipa` picker and the upload with progress are implemented. The nearby iPhone
  must run a receiver that accepts `POST /install` and signs the app; this
  repository does not ship that receiver.
- **Self-pairing needs the loopback muxer.** The generator sends a lockdownd
  `Pair` request to `127.0.0.1:62078`. If the tunnel does not expose that port,
  the page says so and the user can still import a file. The
  `PairingFile_RemoteRP.plist` record needs the RemotePairing service, which
  this build does not link.
- **Location apply needs the loopback helper.** The map, pin, fields, presets,
  validation, GPX export and save all work offline. Applying or clearing needs a
  helper that answers `POST /location` on the tunnel; without it the page
  reports the failure and nothing changes on the device.
- **Entitlements are written, not applied.** A new `.entitlements` file only
  takes effect when the app is signed again.
- **SideStore reload** uses a Darwin notification named
  `com.SideStore.PairingFileChanged`. If SideStore does not listen to it in your
  build, quit and reopen the host, and SideStore reads the new file at next use.
- **Live Activity extension** from LiveContainer is unchanged and not part of
  this work.
