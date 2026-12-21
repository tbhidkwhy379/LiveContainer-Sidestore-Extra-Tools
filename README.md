# Unified Sideload Host — LiveContainer + SideStore + SideInstaller

One unsigned `.ipa` that combines the **official recombined LiveContainer + SideStore**
build with a stripped-down **SideInstaller** module (`Tools` + `About` only).

- **Host app:** LiveContainer (kept as the single outer `.app`).
- **Built-in SideStore:** `LiveContainerSupport` branch, embedded exactly as upstream does.
- **SideInstaller:** added into the same host shell. The `Install` tab, the
  `My apps` tab and the "not installed from the official site" warning are removed.
- **One setup:** one pairing file, one container, one WireGuard profile
  (`Configs/Loopback.conf`) for both modules.
- **CI:** GitHub Actions builds an unsigned `.ipa` on every push and publishes a
  GitHub Release on every `v*` tag.

This project **builds on top of** the existing recombined LiveContainer + SideStore
setup. It does not recombine SideStore and LiveContainer from scratch, and it does
not replace them.

---

## Credits

All the hard work and all the original code belong to these projects and their
maintainers and contributors. This repository only packages them together.

| Project | Repository | What we use | License |
|---|---|---|---|
| **LiveContainer** | https://github.com/LiveContainer/LiveContainer · [releases](https://github.com/LiveContainer/LiveContainer/releases) · [docs](https://livecontainer.github.io/docs/installation/lc_sidestore) | Base host app and the official `LiveContainer + SideStore` target | **AGPL-3.0** |
| **SideStore** (`LiveContainerSupport` branch) | https://github.com/LiveContainer/SideStore | Built-in SideStore embedded as `SideStoreApp.framework` | **AGPL-3.0** |
| **SideInstaller** | https://github.com/FrizzleM/SideInstaller | `Tools` and `About` modules, pairing/JIT/certificate plumbing | **SideInstaller License** (source-available, non-commercial) |

Thank you to the LiveContainer maintainers and contributors, the SideStore
maintainers and contributors, and to **FrizzleM**, developer of SideInstaller.

### License files

| File | Contents |
|---|---|
| `LICENSE` | Full GNU AGPL-3.0 text for this project |
| `Licenses/LiveContainer-LICENSE` | Original LiveContainer `LICENSE` |
| `Licenses/SideStore-LICENSE` | Original LiveContainer/SideStore `LICENSE` |
| `Licenses/SideInstaller-LICENSE` | Original `FrizzleM/SideInstaller` `LICENSE.md` |
| `Licenses/THIRD_PARTY_NOTICES.md` | Attribution, modification list, obligations |

> **Read this before you publish a binary.** SideInstaller is not AGPL. Its
> license forbids commercial use and forbids redistributing SideInstaller
> binaries on public channels without written permission. This project's own
> code is AGPL-3.0 and cannot relicense SideInstaller. See
> `Licenses/THIRD_PARTY_NOTICES.md`.

---

## Security and keychain warning

> **Important, from LiveContainer's own README:**
>
> Every app you install inside LiveContainer runs inside LiveContainer's host
> process. Guest apps share keychain access groups with the host environment:
> this build, its built-in SideStore, and the SideInstaller module have **full
> access to your data, including keychain items and login credentials**. Only
> run apps and accounts you trust.
>
> LiveContainer also warns about third-party closed-source builds. This repo is
> open source so you can read every change, but it is **not** an official
> LiveContainer or SideStore release, and upstream does not support it. Build it
> yourself if you can.

`Sources/SideInstaller/strip.sh` removes SideInstaller's "downloaded from
sideinstaller.net?" check. That check existed to protect the Apple ID typed into
SideInstaller. Here, the Apple ID is typed into SideStore's built-in sign-in and
into LiveContainer, so keep that in mind.

---

## What is inside the `.ipa`

- `Payload/LiveContainer.app` — the LiveContainer host.
- `Payload/LiveContainer.app/Frameworks/SideStoreApp.framework` — built-in SideStore.
- SideInstaller `Tools` and `About` compiled into the host target, plus
  `SideInstallerFFI.xcframework` from the Rust core.
- `Payload/LiveContainer.app/Loopback.conf` and `SideStore.conf`.

SideInstaller's tabs after the strip:

- **Tools:** Side by Side, Pairing, JIT, Certificates, Entitlements, Location
  spoofing, Sideloaded apps, Sources, plus the Settings gear.
- **About:** credits, version, links.

Removed: `Install` tab, `My apps` tab, the unofficial-site warning and its
first-run page.

**Not included, on purpose:** `StikDebug`, `StikJIT`, `siboot`, `a-Shell mini`,
and `LocalDevVPN`. A free sideloaded Apple Account loses the Network Extension
entitlement, so a tunnel cannot live inside the app. The app uses **WireGuard**
from the App Store.

---

## Setup guide: WireGuard + `Loopback.conf`

### 1. Install the `.ipa`

Use [Impactor](https://github.com/khcrysalis/Impactor) or
[iloader](https://github.com/nab138/iloader) and sign in with your Apple ID.
Pick `UnifiedSideloadHost.ipa` and install. On iOS, trust the developer in
Settings › General › VPN & Device Management.

### 2. Install WireGuard

Get **WireGuard** from the App Store. Keep it on the device; do not sideload it.

### 3. Export `Loopback.conf`

In the host, open **Tools › Settings › Tunnel** and tap
**Export Loopback.conf to WireGuard**. Share the file to the WireGuard app and
accept the tunnel.

You can also sideload `Configs/Loopback.conf` yourself. The profile points to
SideStore's EMProxy server at `127.0.0.1:51820`.

### 4. Turn on SideStore's tunnel server

Open the built-in SideStore, go to its **Settings**, and turn on
**EMProxy (WireGuard) Server**. Turn the WireGuard tunnel on.

### 5. Finish SideStore

Sign in to SideStore, open its **My apps**, and tap **Refresh All**. Then quit
SideStore and reopen the host.

### 6. Import the certificate into LiveContainer

In LiveContainer, open **Settings › Import Certificate from SideStore** and
confirm. The button changes to **Remove Certificate** when it works. Use
**JIT-Less Mode Diagnose** to check.

Pairing file, container and tunnel are shared. Inside the host, the SideInstaller
module reads the pairing file and certificate that the built-in SideStore keeps,
and `SIDSharedConfig` reports the same file on Tools › Settings › Tunnel. Set the
pairing file up once, in SideStore. Open **Tools** to use Pairing, JIT,
Certificates, Entitlements, Location spoofing, Sideloaded apps or Sources
without setting any of them up again.

> The official LiveContainer+SideStore docs still mention `LocalDevVPN`. That is
> out of date. SideStore now ships **EMProxy** and uses WireGuard.

---

## Repository layout

```
LICENSE                                  Full GNU AGPL-3.0
Licenses/
  LiveContainer-LICENSE                  upstream license, unchanged
  SideStore-LICENSE                      upstream license, unchanged
  SideInstaller-LICENSE                  upstream license, unchanged
  THIRD_PARTY_NOTICES.md                 attribution + modifications + obligations
Configs/
  Loopback.conf                          WireGuard profile bundled in the app
  SideStore.conf                         upstream SideStore profile
  pins.env                               pinned upstream commits
  Host.xcconfig, SideInstaller.xcconfig  host build settings
Sources/
  LiveContainer/                         base host (fetched at pin)
  SideStore/                             LiveContainerSupport branch (fetched at pin)
  SideInstaller/
    strip.sh                             deterministic strip to Tools + About
    Overlay/SIDLoopbackExport.swift      shared config + WireGuard export row
scripts/
  fetch-sources.sh                       pinned clone + submodules
  integrate-sideinstaller.rb             adds the stripped module to the host target
  build-ipa.sh                           Rust core, strip, archive, package
.github/workflows/build-release.yml      CI build + release
```

Upstream trees are fetched at build time into `Sources/*/Upstream/` and are
git-ignored. Only pins, patches and glue live in this repo.

---

## Build

Local (needs macOS, Xcode 15+, `rustup`):

```sh
bash scripts/fetch-sources.sh
bash scripts/build-ipa.sh
# -> UnifiedSideloadHost.ipa
```

CI (`.github/workflows/build-release.yml`, `macos-latest`):

- Runs on every push, pull request, or manual start.
- Installs Xcode 15+, `rustup` and `aarch64-apple-ios`.
- Fetches pinned sources, builds the Rust core, strips SideInstaller, archives
  the host unsigned (`CODE_SIGNING_ALLOWED=NO`), zips `Payload/` into
  `UnifiedSideloadHost.ipa`.
- Uploads the `.ipa` as an artifact every run.
- On a `v*` tag, publishes a GitHub Release with the `.ipa`. It uses the
  repository secret `github_token` (`${{ secrets.github_token }}`).

Rules kept in the workflow: job `timeout-minutes: 45`, no `sleep` loops, no
retry loops, fail fast.

---

## Dependency conflicts and how this repo handles them

Found while reading LiveContainer, SideStore `LiveContainerSupport`, and
SideInstaller. Every one is handled in the scripts.

| Conflict | Detail | Handling |
|---|---|---|
| **Deployment target** | SideInstaller needs **iOS 17.4**; SideStore and LiveContainer support iOS 14+. | Host target is set to **17.4** in `Host.xcconfig` and the integration script. |
| **`idevice` versions** | SideInstaller pins `jkcoxson/idevice` `7bd551c` plus its own `idevice-ffi` at the same rev; SideStore uses `minimuxer` (Swift) and `em_proxy` XCFramework, **not** Rust `idevice`. | The pinned `idevice` stays as upstream. Cargo unifies `idevice` and `idevice-ffi` to one instance, so one set of symbols. Never add a second `idevice` static library to the host. |
| **Duplicate symbols** | `SideInstallerFFI.xcframework` exports `#[no_mangle]` idevice symbols. If SideStore or LiveContainer later links its own `idevice`, the link fails. | Only `SideInstallerFFI.xcframework` is linked, once, by `integrate-sideinstaller.rb`. |
| **`minimuxer`** | Present only in SideStore. SideInstaller does not link it. | Nothing to deduplicate. Both modules read the same pairing file, not the same library. |
| **`Roxas`** | Present only in SideStore. | No conflict. |
| **Two `@main`** | SideInstaller ships `SideInstallerApp.swift` and its own `Info.plist` + XcodeGen project. The host already has `@main`. | `integrate-sideinstaller.rb` excludes `SideInstallerApp.swift`; the host owns the app entry. SideInstaller's `project.yml` is ignored. |
| **C++ runtime** | `idevice` → `aws-lc` needs `-lc++`. | `OTHER_LDFLAGS` gets `-lc++`. |
| **Simulator slice** | `aws-lc` / `idevice` are arm64-only. | `EXCLUDED_ARCHS[sdk=iphonesimulator*] = x86_64`. |
| **Swift mode** | SideStore and SideInstaller both target Swift 5 mode with iOS 17 TabView `.tabItem`. | `SWIFT_VERSION = 5.0`, `SWIFT_STRICT_CONCURRENCY = minimal`. |
| **Bundle ids / keychain** | Host `com.kdt.livecontainer`; SideStore `com.SideStore.SideStore`, app group `group.com.SideStore.SideStore`; SideInstaller keychain services `com.frizzle.*`. SideInstaller's `LiveContainerCertificate` looks up the built-in SideStore under `com.kdt.livecontainer`. | All three ids stay as they are. Do not rename the host bundle id. |
| **App extensions** | SideInstaller embeds a Live Activity extension. LiveContainer does not support app extensions inside the host. | The stripped module keeps the Swift code compiling, but the extension is **not** embedded. Note as a known gap. |
| **Nightly download** | LiveContainer's rolling `nightly` release no longer ships `LiveContainer+SideStore.ipa` (it 404s; only the plain IPA is there). | The pipeline builds the host **from source** at a pinned commit instead of downloading an IPA. |
| **`LocalDevVPN` vs `em_proxy`** | Upstream docs say `LocalDevVPN`; the current SideStore uses EMProxy + WireGuard. | `Configs/Loopback.conf` targets EMProxy at `127.0.0.1:51820`; docs and UI say EMProxy + WireGuard. |

---

## Known gaps

- The SideInstaller Live Activity extension is not embedded (see the table above).
- SideInstaller's install engine (`Engine.swift`, `DownloadsManager.swift`,
  `SideStoreDownloader.swift`, `IPACustomization.swift`) still compiles because
  sign-in and Side-by-Side share it, but the Install UI that drove it is gone.
  Pruning that code is a separate step.
- The host wiring is verified by CI on macOS. It cannot be compiled on Linux.
