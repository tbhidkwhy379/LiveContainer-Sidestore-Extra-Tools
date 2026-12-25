# LiveContainer (base host)

Fetched at the pin in `Configs/pins.env` by `scripts/fetch-sources.sh` into
`Upstream/` from https://github.com/LiveContainer/LiveContainer (AGPL-3.0). The
build then patches it with `scripts/integrate-extratools.rb`.

The host `.app`, the guest-app launcher and the built-in SideStore embedding
come from the upstream `LiveContainer` scheme. This project does not replace
them. It adds:

- `Configs/Loopback.conf` and `Configs/SideStore.conf` to `Resources/`
- the Extra Tools sources to the `LiveContainerSwiftUI` target and one tab entry
  to `LCTabView.swift`
- crash guards for builds without an app group
