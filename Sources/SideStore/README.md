# SideStore (`LiveContainerSupport` branch)

Fetched at the pin in `Configs/pins.env` by `scripts/fetch-sources.sh` into
`Upstream/`, together with its submodules (`minimuxer`, `SideSign`). This is the
unmodified upstream tree (https://github.com/LiveContainer/SideStore,
AGPL-3.0).

It is embedded as `Frameworks/SideStoreApp.framework` exactly as the official
LiveContainer + SideStore build does. No upstream source is changed here.

Inside the host, the SideInstaller module reads the pairing file and the
certificate that this SideStore keeps. `SIDSharedConfig`
(`Sources/SideInstaller/Overlay/SIDLoopbackExport.swift`) finds that same
pairing file and reports it, so the user sets it up once.
