# Third-Party Notices

This project, **Unified Sideload Host**, is a packaging effort. It builds on top
of the official **LiveContainer + SideStore** build and adds an original
**Extra Tools** module to the same host app. Everything this project ships is
licensed AGPL-3.0.

It does not reimplement LiveContainer or SideStore. All original work on those
projects belongs to their maintainers and contributors.

The bridge links the `idevice` and `isideload` libraries (see the last section).
Extra Tools also adapts small, original Swift/Rust implementations of behaviors
from the MIT-licensed BariStore engine found in `tools.zip` (see section 4).
Nothing is copied from the non-commercial SideInstaller-derived files in that
archive; only its MIT-licensed files were used as a reference. The archive was
deleted before commit.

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
- `SideStoreSupport/SideStore.swift`: one exported `extra_tools_refresh_all_apps`
  helper (`@_cdecl`) that starts SideStore's own `RefreshAllAppsIntent` flow for
  Extra Tools' Same-Wi-Fi Side by Side refresh.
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
- `SideStore/Core/Pairing/PairingFileManager.swift`: a saved pairing file is
  always found and used even if the stale `isPairingReset` flag is true. Only
  the explicit Reset / Unpair UI removes files and sets that flag.
- `SideStore/Core/Operations/PipelineOperations/FetchProvisioningProfilesOperation.swift`:
  do not append the team ID twice when a custom App Group ID is already
  `group.<bundleID>.<teamID>` (Extra Tools writes that form for free Apple IDs).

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
  folder inside the host, with a protected persistent copy in
  `Documents/ExtraTools/Pairing`. Self-pairing writes directly into that mirror.
  Refreshing or closing Extra Tools never removes or overwrites it; only the
  confirmed **Reset / Unpair** action deletes the files.
- For the owner's account (`mine`), only the developer session token and team
  metadata are written to the iOS Keychain (`AfterFirstUnlockThisDeviceOnly`,
  never iCloud-synced). The raw password is never stored. The token is restored
  at launch; Sign Out / Forget Account removes it. The Side by Side account
  (`theirs`) stays in memory only.
- Entitlements include LiveContainer itself (`com.kdt.livecontainer`). Every
  entitlement can be selected on any Apple ID; Extra Tools attempts all selected
  keys (including Game Center, HealthKit, HomeKit, Multipath and Wi-Fi Info) and
  reports only what Apple rejects. App Groups use `group.<bundleID>.<teamID>`.
  SideStore custom entitlement files are written into the matching SideStore
  `Apps/<resignedBundleID>/Entitlements/` folder when present.
- Side by Side saves the peer pairing, chosen `.ipa`, installed bundle ID and
  Same-Wi-Fi refresh preference in `Application Support/ExtraTools/SideBySide`.
  It stays for later refreshes; Reset / Unpair removes the saved pairing.
- Location downloads Apple's personalized DDI into the app cache, validates it,
  checks for an already-mounted image before mounting, and repairs a corrupt
  cache on the next Apply. Location updates every 7 seconds keep the app alive
  in the background with `UIBackgroundModes: location`.
- `Loopback.conf` is bundled in the app and exported to WireGuard through the
  share sheet.

---

## 4. BariStore engine (MIT, from `tools.zip`)

- **Source:** `tools.zip` → `siboot_tools/` (uploaded for analysis; archive removed
  from the branch before commit)
- **License:** MIT, Copyright (c) 2026 BariStore contributors
- **License file:** `Licenses/BariStore-MIT.txt`

Only the MIT-licensed BariStore files were used as a reference. No file from the
non-commercial SideInstaller-derived set was copied verbatim; the behaviors below
are implemented in this repository's own Swift/Rust code:

- **`auth/`** — anisette v3 server order (macOS-library servers first), skipping
  Android ADI servers (`-80046`), normalizing the old `<macOS;` client info that
  Apple answers with HTTP 503, rejecting stale `<macOS;`/Android client info,
  rotating client-info claims and servers on `-29004`/`-45061`/`-2`, saving the
  working route, and the manual **Reset Anisette State** action in Extra Tools
  and in SideStore's Settings → Advanced → Anisette Servers screen.
- **`signing/` & `refresh/`** — reusing the existing App ID and certificate and
  downloading/installing a fresh provisioning profile through `misagent`
  (`refresh_profile` bridge operation) without re-signing the IPA.
- **`pairing/` & `device/`** — pairing-file paths and formats for SideStore,
  LiveContainer, StikDebug (including sideloaded StikDebug), AltStore, Feather,
  Ksign, StosDebug, StikTest, Protokolle, Antrag, SparseBox, StikStore, ByeTunes,
  Reynard, Auto Capture, PanicAnalyzer, Madeira and ARMSX3, including splitting a
  saved file into SideStore's legacy `ALTPairingFile.mobiledevicepairing`,
  `PairingFile_RemoteRP.plist` and `PairingFile_Lockdown.plist` records, setting
  `activePairingProtocol`, and the **Apps** card's **Write** / **Write to all** /
  **Scan again** flow in the Pairing tab.

---

## 5. Not included on purpose

- **Alternative sideload or tunnel helper apps** — no app code or binaries.
- **`siboot` / SideInstaller code** — excluded. Non-commercial SideInstaller-
  derived files in `tools.zip` were not copied; only MIT BariStore behaviors were
  adapted as listed in section 4.
- **`a-Shell mini`** — excluded.
- **`LocalDevVPN`** — not embedded. A free sideloaded Apple Account loses the
  Network Extension entitlement. The app uses **WireGuard** (App Store) with
  `Configs/Loopback.conf` instead.
- **No unofficial-site check** — there is no banner, alert or source check that
  asks where the app came from.

---

## 6. Runtime dependencies pulled by the upstream projects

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
