# Third-Party Notices

This project, **Unified Sideload Host**, is a recombination and packaging effort.
It builds on top of the existing official **LiveContainer + SideStore** build
and adds a stripped-down SideInstaller module to the same host shell.

It does not reimplement LiveContainer or SideStore. All original work belongs to
the upstream projects and their contributors.

---

## 1. LiveContainer

- **Repository:** https://github.com/LiveContainer/LiveContainer
- **Releases:** https://github.com/LiveContainer/LiveContainer/releases
- **Docs:** https://livecontainer.github.io/docs/installation/lc_sidestore
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **License file:** `Licenses/LiveContainer-LICENSE`
- **Vendored path:** `Sources/LiveContainer/` (fetched at the pin in `Configs/pins.env`)

**What it provides:** the outer host `.app`, the guest-app launcher, the
`SideStoreSupport` glue that embeds SideStore, and the official
`LiveContainer+SideStore.ipa` packaging (`LiveContainer` scheme, `.github/build_github.sh`).

**Modifications in this project:**

- The `LiveContainer` Xcode target gains the stripped SideInstaller Swift
  sources and the `SideInstallerFFI.xcframework` (see
  `scripts/integrate-sideinstaller.rb`). Upstream Swift files are not edited
  except for the shared-config hook below.
- `Sources/LiveContainer/Overlay/SIDSharedConfig.swift` is added: one shared
  pairing-file path and one shared app-group container for the host, the
  built-in SideStore and the SideInstaller module.
- `Configs/Loopback.conf` is added to the host bundle so the user can share it
  with WireGuard in one tap.

---

## 2. SideStore (`LiveContainerSupport` branch)

- **Repository:** https://github.com/LiveContainer/SideStore
- **Branch:** `LiveContainerSupport`
- **License:** GNU Affero General Public License v3.0 (AGPL-3.0)
- **License file:** `Licenses/SideStore-LICENSE`
- **Vendored path:** `Sources/SideStore/` (fetched at the pin in `Configs/pins.env`)

**What it provides:** the built-in SideStore embedded in LiveContainer as
`Frameworks/SideStoreApp.framework`, the certificate import path, refresh
support, and `EMProxy` (`em_proxy` XCFramework) used through WireGuard.

**Modifications in this project:** none to upstream source. It is built with
its own `Makefile` / `AltStore.xcodeproj` and embedded exactly as upstream
does. This project only reads SideStore's pairing file and container path
through `SIDSharedConfig.swift` so SideInstaller does not ask for them again.

---

## 3. SideInstaller

- **Repository:** https://github.com/FrizzleM/SideInstaller
- **License:** SideInstaller License, a custom **source-available,
  non-commercial** license. It is **not** AGPL-3.0 and **not** an OSI
  license. See `Licenses/SideInstaller-LICENSE`.
- **Copyright:** (c) 2026 FrizzleM
- **Vendored path:** `Sources/SideInstaller/Upstream/` (fetched at the pin in
  `Configs/pins.env`), stripped into `Sources/SideInstaller/Stripped/`

**What it provides:** the `Tools` and `About` pages and the Swift/Rust device
plumbing behind them (pairing, JIT, certificates, entitlements, location
spoofing, sideloaded apps list, sources).

**Modifications in this project (all automated by `Sources/SideInstaller/strip.sh`):**

- The `Install` tab (`ContentView.swift`) and `My apps` tab (`MyAppsView.swift`)
  and their app-browser page (`AppsView.swift`) are deleted. Tabs reduce to
  `Tools` and `About`; the Settings gear on `Tools` is kept.
- The "not installed from the official site" check is removed:
  `OfficialSourceCheck` becomes a no-op, the `source` setup page is deleted
  from `WelcomeView.swift`, and `OfficialSourceQuestion`,
  `OfficialSourceAnswers`, `OfficialSourceWarning` and
  `OfficialSourceWarningActions` are deleted.
- The pairing file and container path come from the host's shared config
  (`SIDSharedConfig`) instead of a SideInstaller-only path.
- Rust dependencies (`idevice`, `idevice-ffi`, `isideload`,
  `apple-codesign-quick`) stay pinned exactly as upstream, so there is one
  `idevice` instance in the binary and no duplicate symbols.

### License obligation you must respect

SideInstaller's license allows copying, modifying and **source-form**
redistribution with attribution. It **prohibits**:

1. commercial use or monetisation, and
2. redistributing **Official Releases** (IPAs, re-signed or repackaged builds)
   on any site, app repository, altstore source or file host.

Consequence: the public binary this repo can produce
(`UnifiedSideloadHost.ipa`) embeds SideInstaller code. Before you publish that
IPA anywhere, get written permission from the SideInstaller copyright holder
(github.com/FrizzleM), or publish only source and let users build locally.
Publishing GitHub Actions artifacts inside your own repository is a private
build, but treating them as a public SideInstaller distribution is not covered
by the license. This project's own code is AGPL-3.0; it cannot relicense
SideInstaller.

Attribution shown in-app (`About` → credits) and in the `README.md`:
"SideInstaller by FrizzleM — https://github.com/FrizzleM/SideInstaller".

---

## 4. Not included on purpose

- **StikDebug / StikJIT** — excluded from the codebase and the pipeline.
- **siboot** — excluded.
- **a-Shell mini** — excluded.
- **LocalDevVPN** — not embedded. Free sideloaded Apple Accounts lose the
  Network Extension entitlement. The app uses **WireGuard** (App Store) and
  the `Configs/Loopback.conf` profile instead.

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
| `idevice` (jkcoxson) | SideInstaller | MIT / Apache-2.0 |
| `isideload` (nab138) | SideInstaller | see upstream |
| `apple-codesign-quick` (Dadoum) | SideInstaller | see upstream |
| `aws-lc-rs` | SideInstaller | ISC / Apache-2.0 |
