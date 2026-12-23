# Third-Party Notices

This project, **Unified Sideload Host**, is a packaging effort. It builds on top
of the official **LiveContainer + SideStore** build and adds an original
**Extra Tools** module to the same host app. Everything this project ships is
licensed AGPL-3.0.

It does not reimplement LiveContainer or SideStore. All original work on those
projects belongs to their maintainers and contributors.

The only code from other sideloading projects is the `idevice` and `isideload`
libraries, linked through `bridge/` (see the last section). Nothing is copied from
SideInstaller or siboot.

---

## 1. LiveContainer

- **Repository:** https://github.com/LiveContainer/LiveContainer
- **Releases:** https://github.com/LiveContainer/LiveContainer/releases
- **Docs:** https://livecontainer.github.io/docs/installation/lc_sidestore
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **License file:** `Licenses/LiveContainer-LICENSE`
- **Vendored path:** `Sources/LiveContainer/Upstream/` (fetched at the pin in
  `Configs/pins.env`, not committed)

**What it provides:** the outer host `.app`, the guest-app launcher, the
`SideStoreSupport` glue that embeds SideStore, and the packaging used for the
official `LiveContainer+SideStore` build.

**Modifications in this project** (all in `scripts/integrate-extratools.rb`):

- `LiveContainerSwiftUI/Utilities/Shared.swift`: one enum case,
  `LCTabIdentifier.extraTools`.
- `LiveContainerSwiftUI/Views/LCTabView.swift`: one tab entry that shows
  `ExtraToolsRootView`.
- `LiveContainer/LCSharedUtils.m`: the app group lookup works without a team
  identifier. It reads `ALTAppGroups`, the embedded provisioning profile and
  the process entitlements, tries team-suffixed forms, and checks the expected
  names last. `entitlements.xml`, the extension entitlements and the widget
  entitlement use the single App Group `group.com.SideStore.SideStore`.
- `LiveContainer/Tweaks/NSFileManager+GuestHooks.m`: two guards against a nil
  app group path or `LC_HOME_PATH`.
- `SideStoreSupport/SideStoreHooks.m`: a save on a context with no persistent
  store is a logged no-op instead of an exception, a "Return to LiveContainer"
  button is added to every SideStore tab, and an anisette server handed over by
  Side by Side is applied.
- `LiveContainerSwiftUI/Views/Settings/LCJITLessDiagnoseView.swift` and
  `LCSettingsView.swift`: the JIT-less instant-fix section is shown. Its source
  is in `Sources/ExtraTools/JITLess/`.
- `Configs/Loopback.conf` and `Configs/SideStore.conf` are added to `Resources/`.

The source patches are exact-match edits against the pinned commit. If the
upstream text differs, the build stops before it can produce a broken app.

---

## 2. SideStore (`LiveContainerSupport` branch)

- **Repository:** https://github.com/LiveContainer/SideStore
- **Branch:** `LiveContainerSupport`
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **License file:** `Licenses/SideStore-LICENSE`
- **Vendored path:** `Sources/SideStore/Upstream/` (fetched at the pin, not
  committed)

**What it provides:** the built-in SideStore embedded as
`Frameworks/SideStoreApp.framework`, certificate import, app refresh, and the
`EMProxy` server used through WireGuard.

**Modifications** (all in `scripts/integrate-extratools.rb`):

- `AltStore/Core/Model/DatabaseManager/PersistentContainer.swift`: after a
  retry loads the store, the view context is attached to the coordinator again.
- `AltStore/LaunchViewController.swift`: a manual Retry resets the retry count
  and reloads the database.
- `Shared/Extensions/FileManager+SharedDirectories.swift`: when no App Group
  container is available, log a warning and use a private
  `Application Support/SideStore` folder in the host sandbox.

Extra Tools reads and writes the pairing files in SideStore's own container so
both modules share one file.

---

## 3. Extra Tools (this project)

- **Path:** `Sources/ExtraTools/`
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0), see `LICENSE`
- **Copyright:** (C) 2026 the Unified Sideload Host contributors

**What it provides:** one tab in the host app with four functions — Side by Side,
Pairing, Entitlements and Location — plus a settings page. All SwiftUI views,
styling, nearby-device code, pairing handling, entitlements handling and
keychain code in that folder were written for this repository.

**Design notes:**

- The pairing file that Extra Tools installs is written to SideStore's Documents
  folder inside the host, with a copy in `Documents/ExtraTools/Pairing`.
- Apple Account material is written to the iOS Keychain only. iCloud Keychain
  (`kSecAttrSynchronizable: true`) is tried first; on `errSecMissingEntitlement`
  the store falls back to the local keychain and reports the change in Settings.
- `Loopback.conf` is bundled in the app and exported to WireGuard through the
  share sheet.

---

## 4. Not included on purpose

- **Alternative sideload or tunnel helper apps** — no app code or binaries.
- **`siboot`** — excluded.
- **`a-Shell mini`** — excluded.
- **`LocalDevVPN`** — not embedded. A free sideloaded Apple Account loses the
  Network Extension entitlement. The app uses **WireGuard** (App Store) with
  `Configs/Loopback.conf` instead.
- **No unofficial-site check** — there is no banner, alert or source check that
  asks where the app came from.

---

## 5. Runtime dependencies pulled by the upstream projects

These are downloaded by the upstream build systems and are not modified here.

| Dependency | Used by | License |
|---|---|---|
| `minimuxer` (SideStore/minimuxer) | SideStore | AGPL-3.0 |
| `SideSign` (SideStore/SideSign) | SideStore | AGPL-3.0 |
| `EMProxy` / `em_proxy` | SideStore | see upstream |
| `Roxas` (rileytestut/Roxas) | SideStore | AGPL-3.0 |
| `litehook`, `fishhook` | LiveContainer | see upstream |

Extra Tools adds `idevice` and `isideload` through `bridge/` (below). The rest is
Apple frameworks. The developer disk image used for location is downloaded on the
device from `doronz88/DeveloperDiskImage` and is not shipped.

## Extra Tools bridge (`bridge/`, shipped as `ExtraToolsBridge.dylib`)

| Crate | Source | License |
|---|---|---|
| `idevice`, `jktcp` | https://github.com/jkcoxson/idevice | MIT |
| `isideload` | https://github.com/nab138/isideload | MIT |
| `apple-codesign-quick` | dependency of `isideload` | LGPL-2.1-or-later |

All other crates are under permissive licences. Exact versions are in
`bridge/Cargo.lock`; their sources are published on crates.io.
