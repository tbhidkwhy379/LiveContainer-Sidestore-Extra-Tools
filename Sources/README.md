# Sources

The three upstream projects are fetched at the commits pinned in
`Configs/pins.env` by `scripts/fetch-sources.sh`. They land in `Upstream/`
subfolders and are **not** committed here: this repo keeps the pins, the
patches, and the host-side glue, so the upstream licenses and copyrights stay
with their own repositories.

```
Sources/LiveContainer/Upstream   LiveContainer/LiveContainer (base host app)
Sources/SideStore/Upstream       LiveContainer/SideStore, LiveContainerSupport branch
Sources/SideInstaller/Upstream   FrizzleM/SideInstaller (stripped at build time)
```

Nothing in `Upstream/` is edited by hand. Everything this project changes is in
`Sources/SideInstaller/strip.sh`, `Sources/SideInstaller/Overlay/`, and
`scripts/integrate-sideinstaller.rb`.
