# Sources

Two upstream projects are fetched at the commits pinned in `Configs/pins.env` by
`scripts/fetch-sources.sh`. They land in `Upstream/` subfolders and are **not**
committed here: this repo keeps the pins, the patches and the host-side glue, so
the upstream licenses and copyrights stay with their own repositories.

```
Sources/LiveContainer/Upstream   LiveContainer/LiveContainer (base host app)
Sources/SideStore/Upstream       LiveContainer/SideStore, LiveContainerSupport branch
Sources/ExtraTools/              Extra Tools module, original code (AGPL-3.0)
```

Nothing in `Upstream/` is edited by hand. The only upstream source edits are the
exact-match patches in `scripts/integrate-extratools.rb`: one tab identifier,
one tab view entry, three crash guards for builds without an app group, and two
SideStore hooks (database save guard, anisette handoff). Each fails the build if
the pinned text changes.

`ExtraTools/` is not fetched and is not copied from another project. It is the
original module of this repository.
