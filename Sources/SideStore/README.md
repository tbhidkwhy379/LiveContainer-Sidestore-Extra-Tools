# SideStore (`LiveContainerSupport` branch)

Fetched at the pin in `Configs/pins.env` by `scripts/fetch-sources.sh` into
`Upstream/`, together with its submodules (`minimuxer`, `SideSign`). This is the
unmodified upstream tree (https://github.com/LiveContainer/SideStore,
AGPL-3.0).

It is embedded as `Frameworks/SideStoreApp.framework` exactly as the official
LiveContainer + SideStore build does. No upstream source is changed here.

Inside the host, Extra Tools reads and writes the pairing file this SideStore
uses (`PairingFile_RemoteRP.plist`, `PairingFile_Lockdown.plist`) in
`<LC home>/Documents/SideStore/Documents`, so the user sets it up once and both
modules share it.
