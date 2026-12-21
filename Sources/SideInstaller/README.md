# SideInstaller module (stripped)

Source of truth for the SideInstaller part of the host. It is **not** a fork of
SideInstaller: the upstream tree is fetched at the pin in `Configs/pins.env` and
converted by `strip.sh`.

## What `strip.sh` does

| Change | File |
|---|---|
| Tabs reduce to `Tools` and `About`; the Settings gear on `Tools` stays | `ios-app/RootView.swift` |
| Default tab becomes `Tools` | `ios-app/RootView.swift` |
| Install tab deleted | `ios-app/ContentView.swift` (deleted) |
| My apps tab deleted | `ios-app/MyAppsView.swift` (deleted) |
| "Not installed from the official site" warning deleted | `ios-app/AccountViews.swift`, `ios-app/WelcomeView.swift` |
| First-run setup goes terms → Apple ID | `ios-app/WelcomeView.swift` |
| WireGuard export row added to Settings › Tunnel | `ios-app/SettingsView.swift` |
| Shared pairing file, container and `Loopback.conf` helpers | `Overlay/SIDLoopbackExport.swift` |

`Sideloaded apps` (`AppsView.swift`) is kept: it is one of the eight tool tiles,
not the `My apps` tab.

The script is exact-match and fails on any drift. Every removal is verified at
the end: if a stripped file still references a removed view, the script exits
non-zero.

Run it locally against a checkout:

```sh
bash Sources/SideInstaller/strip.sh Sources/SideInstaller/Upstream
```

## License

SideInstaller is **not** AGPL. Its license is source-available and
non-commercial, and it forbids redistributing official SideInstaller binaries.
Read `Licenses/SideInstaller-LICENSE` and
`Licenses/THIRD_PARTY_NOTICES.md` before you publish a build that contains it.
