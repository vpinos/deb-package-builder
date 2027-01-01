# deb-package-builder

Builds the Debian packages for the upstream software VPinOS ships, and
attaches the `.deb` files to a GitHub release here. The packages reach VPinOS
installations once [`vpinos/deb-repo`](https://github.com/vpinos/deb-repo)
publishes that release into the signed VPinOS apt repository.

| Package | From |
|---|---|
| `vpinball` | [`superhac/vpinball`](https://github.com/superhac/vpinball) release assets, repackaged |
| `vpinfe` | [`vpinfe/vpinfe`](https://github.com/vpinfe/vpinfe) release assets (slim builds), repackaged |
| `vpxconfig` | [`vpinos/vpxconfig`](https://github.com/vpinos/vpxconfig) release assets, repackaged |
| `wivrn` | [`superhac/WiVRn`](https://github.com/superhac/WiVRn) release assets: upstream's own `.deb`s, republished as-is |
| `xrizer` | [`Supreeeme/xrizer`](https://github.com/Supreeeme/xrizer), built from the tagged source |
| `vpx-editor` | [`jsm174/vpx-editor`](https://github.com/jsm174/vpx-editor) release assets: upstream's own `.deb`, republished as-is |
| `vpxtool` | [`francisdb/vpxtool`](https://github.com/francisdb/vpxtool) release assets (static binaries), repackaged; follows upstream's **latest** release |
| `pinscape-cross` | [`superhac/pinscape-cross`](https://github.com/superhac/pinscape-cross) release assets: upstream's own `.deb`, republished as-is; follows upstream's **latest** release |
| `pinscape-kl25z-config` | [`francisdb/pinscape-kl25z-config`](https://github.com/francisdb/pinscape-kl25z-config) release assets: upstream's own `.deb`s, republished as-is; follows upstream's **latest** release |
| `ledwiz-tester` | [`francisdb/ledwiz-tester`](https://github.com/francisdb/ledwiz-tester) release assets: upstream's own `.deb`s, republished as-is; follows upstream's **latest** release |
| `vpx-ssf-test-table` | [`superhac/vpx-ssf-test-table`](https://github.com/superhac/vpx-ssf-test-table) release assets (a zipped table folder), repackaged; follows upstream's **latest** release |
| `vpx-dof-test-table` | [`superhac/vpx-dof-test-table`](https://github.com/superhac/vpx-dof-test-table) release assets (a zipped table folder), repackaged; follows upstream's **latest** release |
| `vpx-plugin-qr` | [`superhac/vpx-qr-plugin`](https://github.com/superhac/vpx-qr-plugin) release assets (a zipped VPX plugin folder), repackaged by the generic `scripts/build-vpx-plugin-deb.sh`; follows upstream's **latest** release |
| `vpx-plugin-vpmu` | [`VPMUnleashed/vpmu`](https://github.com/VPMUnleashed/vpmu) release assets (a tarball with the VPX plugin folder and its system scripts), repackaged by `scripts/build-vpx-plugin-deb.sh`; follows upstream's **latest** release; amd64 only |
| `vpx-plugin-kiki` | [`Kiki-pinball/kiki`](https://github.com/Kiki-pinball/kiki) release assets: only the `kiki/` folder of the Linux Gadget Lite kit, repackaged by `scripts/build-vpx-plugin-deb.sh`; follows upstream's **latest** release; amd64 only |
| `pinone-config-tool` | [`philipellisis/PinOne`](https://github.com/philipellisis/PinOne) release assets: upstream's Linux AppImage, installed unchanged; follows upstream's **latest** release; amd64 only |

All for amd64 and arm64, except `vpx-editor`, `pinscape-cross`, `vpx-plugin-vpmu`, `vpx-plugin-kiki` and `pinone-config-tool` (amd64 only)
and `vpx-ssf-test-table` and `vpx-dof-test-table` (one `Architecture: all` package each). GitHub rejects git files over 100 MB but allows much
larger release assets, so the `.deb`s live in releases, not in git.

## Checking for upstream updates

```bash
scripts/check-upstream.sh
```

Read-only. For each package it shows the pinned tag next to upstream's
latest release (pre-releases are only noted) and marks the ones that have a
newer release. For vpxtool, pinscape-cross, pinscape-kl25z-config, ledwiz-tester, the two test tables, the VPX plugins and pinone-config-tool, which are pinned to
`latest`, it compares with the version in the apt repo instead.

## What gets built: `packages.env`

Every package is pinned to an exact upstream release tag (except vpxtool,
pinscape-cross, pinscape-kl25z-config, ledwiz-tester, the two test tables, the VPX plugins and pinone-config-tool, see below) plus our own packaging revision, in [`packages.env`](packages.env), the only place these
are set:

```sh
VPINFE_TAG=v2.6.6
VPINFE_REVISION=4
```

The resulting package version is the tag without the leading `v`, a `-`, and
the revision (`2.6.6-4`). vpinball also gets an epoch (`1:10.8.1-…-4`), and
WiVRn's, vpx-editor's, pinscape-cross's, pinscape-kl25z-config's and ledwiz-tester's versions come from upstream's own
`.deb` (no revision).

**Only packages whose version isn't published yet are built.**
[`scripts/plan.sh`](scripts/plan.sh) compares each pinned version with the
VPinOS apt repo's index:

| Pinned version vs published | Result |
|---|---|
| Same | skipped |
| Not published, or higher | built |
| **Lower** | error: VPinOS installations only take a higher version |
| Published for one architecture only | error: fix by hand |

So a run only builds what actually changed, and an unchanged package is never
rebuilt or re-published.

## Making a change

| You want | Edit `packages.env` |
|---|---|
| A new upstream release of a package | Set `<PKG>_TAG` to the new tag, `<PKG>_REVISION=1` |
| A packaging fix (Depends, launcher, files), same upstream | Raise that package's `<PKG>_REVISION` by 1 |
| A packaging fix to a build script | Edit `scripts/build-<pkg>-deb.sh` **and** raise that package's revision |

Then commit and push to `master`:

```bash
git add packages.env scripts/
git commit -m "vpinfe 2.6.7"
git push origin master
```

The push runs **Build Debian packages**:

1. **plan:** decides what to build (the table appears in the run summary).
   Nothing to build means the run ends there.
2. **create-release:** a **draft** release `vpinos-debs-<run number>`
   listing exactly the packages and versions in it.
3. **One job per selected package**, amd64 + arm64: builds it, then
   [`scripts/finish-debs.sh`](scripts/finish-debs.sh) checks that the
   `.deb`'s version is exactly what the plan predicted, writes the
   `.sha256` sidecar, and uploads it.
4. **finalize:** makes the release public only if every build succeeded.
   If anything failed, it stays a draft and can't be published by accident:
   fix it, delete the draft, push again (or re-run).

Then publish the release to the apt repo (this step doesn't happen
automatically):

```bash
gh workflow run update-repo.yml -R vpinos/deb-repo \
  -f source_repo=vpinos/deb-package-builder -f source_release_tag=vpinos-debs-<N>
```

The finalize step prints that exact command in the run summary. In the UI:
`vpinos/deb-repo` → Actions → **Update apt repository** → source
`vpinos/deb-package-builder`, tag `vpinos-debs-<N>`. Packages not in that
release stay as they are in the apt repo.

Manual runs: **Actions → Build Debian packages → Run workflow**. Tick **dry
run** to see only the plan. Check a change before pushing:

```bash
scripts/plan.sh          # needs gh; prints the plan, exits non-zero on errors
```

For how this fits with the other VPinOS repos, see `notes/publishing.md` in
the VPinOS repo.

## vpinball

Downloads that architecture's Linux BGFX standalone player release asset of
`VPINBALL_TAG` and packages it into `/opt/vpinball` with a `vpinball`
launcher. `superhac/vpinball` doesn't publish a checksum sidecar, so the
download isn't verified against one (unlike vpinfe and vpxconfig).

## vpinfe

Downloads the slim Linux release zip for the architecture (`linux-x64-slim`,
`linux-arm64-slim`) of `VPINFE_TAG` and its `checksums.txt`, verifies the
SHA256, and packages it into `/opt/vpinfe` with a `vpinfe` launcher.

## vpxconfig

Downloads the `vpxconfig-linux-<arch>.tar.gz` asset of `VPXCONFIG_TAG` and
its `.sha256`, verifies it, and installs the executable to
`/usr/bin/vpxconfig`.

## wivrn

Downloads that architecture's `wivrn_*.deb` from `WIVRN_TAG`: already a
complete Debian package built by upstream, republished unchanged. Its version
(and revision) is upstream's. There's no checksum sidecar upstream either.
**WiVRn's `.deb`s are built for Debian trixie (13)** and depend on package
names from Debian's 64-bit time_t transition (`libqt6core6t64`, …).

## vpx-editor

Downloads the `vpx-editor-linux-x64-*.deb` asset of `VPX_EDITOR_TAG`: a
complete Debian package of the Electron app (`/usr/lib/vpx-editor`,
`/usr/bin/vpx-editor`), republished unchanged. **amd64 only:** upstream
doesn't publish an arm64 Linux build. Its version is upstream's (`0.9.2`,
the tag without the `v`; the build number and commit in the asset name
aren't part of it), so re-publishing a fixed build under the same tag needs
a new tag upstream. There's no checksum sidecar upstream either.

## vpxtool

`VPXTOOL_TAG=latest`: `scripts/plan.sh` resolves it to upstream's current
latest release and passes that tag to the build jobs, so **any run** of
Build Debian packages (a push, or Run workflow by hand) builds a new vpxtool
release if one exists. Nothing is built until something triggers a run.
Set an exact tag (`VPXTOOL_TAG=v0.40.0`) to pin it instead.

Downloads `vpxtool-linux-x86_64-<tag>.tar.gz` / `vpxtool-linux-aarch64-<tag>.tar.gz`
(a single statically linked executable, no library dependencies) and
installs it as `/usr/bin/vpxtool`. Version `<tag>-<revision>`. The revision
only has to go up for a packaging fix and can stay raised across new tags.
No checksum sidecar upstream; the script checks the ELF machine type.

## pinscape-cross

`PINSCAPE_CROSS_TAG=latest`, resolved by `scripts/plan.sh` the same way as
vpxtool's: **any run** of Build Debian packages builds a new Pinscape-Cross
release if one exists. Set an exact tag (`PINSCAPE_CROSS_TAG=v0.7.0`) to pin
it instead.

Downloads the `Pinscape-Cross_<version>_amd64.deb` asset: a complete Debian
package of the GUI (a Tauri app, `/usr/bin/pinscape-cross`, plus a udev rule
that gives non-root users access to the Pinscape Pico and the RP2040/RP2350
boot ROM for firmware updates), republished unchanged. It depends on
`libwebkit2gtk-4.1-0` and `libgtk-3-0`. The release's other assets (the
`.rpm`, the AppImage and the `pinscape-cli-*` tarballs) are never used.
**amd64 only:** upstream doesn't publish an arm64 `.deb`. Its version is
upstream's (`0.7.0`, the tag without the `v`), so re-publishing a fixed
build needs a new tag upstream. There's no checksum sidecar upstream either.

## pinscape-kl25z-config

`PINSCAPE_KL25Z_CONFIG_TAG=latest`, resolved by `scripts/plan.sh` the same way
as vpxtool's.

Downloads the `pinscape-kl25z-config_<version>_<arch>.deb` asset: a complete
Debian package of the config tool for a Pinscape Controller on a KL25Z
(`/usr/bin/pinscape-kl25z-config`, a menu entry and a udev rule), republished
unchanged. Its version is upstream's (`0.1.0-1`, the tag without the `v` and
always revision 1), so re-publishing a fixed build needs a new tag upstream.
There's no checksum sidecar upstream either.

## ledwiz-tester

`LEDWIZ_TESTER_TAG=latest`, resolved by `scripts/plan.sh` the same way as
vpxtool's.

Downloads the `ledwiz-tester_<version>_<arch>.deb` asset: a complete Debian
package of a program that tests the outputs of an LED-Wiz
(`/usr/bin/ledwiz-tester`, a menu entry and a udev rule), republished
unchanged. Its version is upstream's (`0.1.0-1`, the tag without the `v` and
always revision 1), so re-publishing a fixed build needs a new tag upstream.
There's no checksum sidecar upstream either.

## pinone-config-tool

`PINONE_CONFIG_TOOL_TAG=latest`, resolved by `scripts/plan.sh` the same way
as vpxtool's: **any run** of Build Debian packages builds a new release of
the PinOne Config Tool if one exists. Version `<tag>-<revision>` (`3.4.0-1`);
the revision only has to go up for a packaging fix and can stay raised
across new tags. Set an exact tag (`PINONE_CONFIG_TOOL_TAG=v3.4.0`) to pin it
instead. Releases come from [`philipellisis/PinOne`](https://github.com/philipellisis/PinOne)
(3.0.0 and later); up to 2.2.2 they came from
`philipellisis/arduino-virtual-pinball-board`.

The configuration and firmware tool for PinOne cabinet boards (the Arduino
PinOne/PinOneX, flashed with the bundled avrdude, and the ESP32 boards,
flashed with the bundled esptool), an Electron app. Upstream ships it for
Linux only as an AppImage (`pinone-config-tool.AppImage`, x86_64), so the package installs
that file **unchanged** as
`/opt/pinone-config-tool/pinone-config-tool.AppImage`, with:

- `/usr/bin/pinone-config-tool`, which runs it with `--no-sandbox`.
  Chromium's sandbox helper would have to be setuid root, and nothing inside
  a user's FUSE mount can be.
- the 256x256 icon taken from the AppImage, a `.desktop` file and a
  `README.Debian`.

The AppImage's runtime is the older type-2 one, which `dlopen()`s
`libfuse.so.2`. The package therefore depends on `libfuse2t64` (the image
doesn't carry it otherwise, so apt pulls it in only when someone installs
this tool) and on `fuse3` for `fusermount`, plus the Electron libraries
(GTK 3, NSS, ALSA, gbm, Xss, Xtst). The AppImage is never run at build
time: the script reads its squashfs at the offset where the ELF runtime ends
(`unsquashfs -o`) and checks that it holds an x86-64 `pinone-config-tool`.
The release's `.exe` and `.dmg` assets are never used. **amd64 only:**
upstream doesn't publish an arm64 AppImage. No checksum sidecar upstream.

## vpx-ssf-test-table

The SSF Speaker Test table, which VPinOS's menu offers under Testing.
`VPX_SSF_TEST_TABLE_TAG=latest`, resolved by `scripts/plan.sh` the same way
as vpxtool's: **any run** of Build Debian packages builds a new release of
the table if one exists. Set an exact tag (`VPX_SSF_TEST_TABLE_TAG=v1.0.0`)
to pin it instead.

Downloads the `SSF_Speaker_Test-<tag>.zip` asset, a single table folder
(`SSF_Speaker_Test/` with the `.vpx`, its `.directb2s` and `music/`), and
installs that folder unchanged as
`/usr/share/vpx-ssf-test-table/SSF_Speaker_Test/`. The script refuses a zip
without `SSF_Speaker_Test/SSF_Speaker_Test.vpx` or with anything outside
that folder. It's data only, so it's one `Architecture: all` package with no
dependencies, built in a single job. Version `<tag>-<revision>`. The revision
only has to go up for a packaging fix and can stay raised across new tags.
No checksum sidecar upstream.

## vpx-dof-test-table

The DOF Test table, which VPinOS's menu offers under Testing. Built exactly
like vpx-ssf-test-table (`VPX_DOF_TEST_TABLE_TAG=latest`, version
`<tag>-<revision>`, one `Architecture: all` package): it downloads
`DOF_test-<tag>.zip`, a single table folder (`DOF_test/` with the `.vpx` and
its `.directb2s`), and installs it unchanged as
`/usr/share/vpx-dof-test-table/DOF_test/`. The script refuses a zip without
`DOF_test/DOF_test.vpx` or with anything outside that folder.

## VPX plugins (`vpx-plugin-<id>`)

Optional Visual Pinball plugins, which VPinOS's menu offers under Setup/Configuration >
VPX > VPX Addon Plugins. One script builds them all,
`scripts/build-vpx-plugin-deb.sh`; each plugin's job in `build-debs.yml`
passes `PLUGIN_PKG`, `PLUGIN_ID`, `PLUGIN_REPO`, `PLUGIN_ASSET` (e.g.
`qr-{version}-linux-{arch}.zip`; `{version}` = tag without `v`, `{tag}` =
the tag as is, `{arch}` = `x64`/`aarch64`; `.zip`, `.tar.gz` or `.tgz`) and
`PLUGIN_SUMMARY`. Like vpxtool: `<PKG>_TAG=latest`, version
`<tag>-<revision>` (an `-alpha`/`-beta` tag becomes `~alpha`/`~beta`,
which sorts below the release), amd64 + arm64 (both repacked on the amd64 runner)
unless upstream has only one.

The archive's plugin folder goes unchanged to
`/usr/lib/vpinos/vpx-plugins/<ID>/plugin/`, and its scripts folder, if there
is one, to `.../<ID>/scripts/`. vpinos-core copies them into the user's VPX
folder; VPX doesn't load them from `/usr/lib`. By default the plugin folder
is `<ID>/` and the scripts folder `scripts/`, at the top of the archive, and
the script refuses anything else there. A release laid out differently sets
the optional variables (all in the script's header):

| Variable | Default | For |
|---|---|---|
| `PLUGIN_DIR` | `<ID>` | where the plugin folder is (`*` allowed, one match) |
| `PLUGIN_SCRIPTS` | `scripts` | where the scripts folder is (`*` allowed, may be missing) |
| `PLUGIN_STRICT` | `1` | `0`: leave the archive's other files out instead of failing |
| `PLUGIN_CFG_VERSION` | `exact` | `prefix`: `plugin.cfg` version `1.0` is fine for tag `v1.0.1`; `any`: not compared (the tag versions a bundle, not the plugin) |
| `PLUGIN_DEPENDS` | none | more `Depends` (libraries the plugin loads at run time) |
| `PLUGIN_DOCS` | none | archive files for `/usr/share/doc/<pkg>/` (license, README) |
| `PLUGIN_APP` | none | a program in the archive that belongs to the plugin (`*` allowed, one match), installed in `/usr/lib/vpinos/vpx-plugins/<ID>/app/` |
| `PLUGIN_APP_WRAPPER` | none | the script in this repo that starts it, installed as `/usr/bin/<program>`; needed with `PLUGIN_APP` |

Always: the download is checked against the release's `SHA256SUMS.txt` (or
`SHA256SUMS`) if it has one; the script refuses a `plugin.cfg` whose `id`
isn't `<ID>` or whose `version` doesn't match the tag, and a missing or
wrong-architecture library; and every package gets a
`/usr/share/doc/<pkg>/copyright` naming the exact upstream source tag.
Adding a plugin: `notes/vpx-plugins.md` in the VPinOS workspace notes,
"Adding a plugin".

| Package | ID | Upstream | Archs | Layout |
|---|---|---|---|---|
| `vpx-plugin-qr` | `QR` | `superhac/vpx-qr-plugin` | amd64, arm64 | default |
| `vpx-plugin-vpmu` | `VPMU` | `VPMUnleashed/vpmu` | amd64 | tarball: `*/plugins/vpmu`, `*/scripts`, docs, and the VPMU app `*/vpmu` as `/usr/bin/vpmu` (`scripts/vpmu-app-wrapper.sh`, which also keeps the app from updating VPMU itself) |
| `vpx-plugin-gmc` | `GMC` | `vpinball/vpx-gmc-plugin` | amd64, arm64 | tarball: `gmc`, a commit hash in the asset name |
| `vpx-plugin-jsmedia` | `JSMedia` | `vpinball/vpx-jsmedia-plugin` | amd64, arm64 | tarball: `jsmedia`, a commit hash in the asset name, no script |
| `vpx-plugin-kiki` | `Kiki` | `Kiki-pinball/kiki` | amd64 | tarball (`kiki-gadget-lite-linux-x64.tar.gz`): `*/kiki`, scripts from `*/kiki/assets`, nothing else; `any` version check |

## xrizer

Upstream only publishes an x86_64 build, so xrizer is built from the
`XRIZER_TAG` source for both architectures, natively on `ubuntu-24.04` and
`ubuntu-24.04-arm` (no cross-compiling):

- `cargo xbuild --release`, with the OpenXR loader statically linked like
  upstream's own builds (games run inside the Steam Linux Runtime container,
  which can't be relied on to have the host's loader);
- installs to `/opt/xrizer` (`bin/linux64/vrclient.so` /
  `bin/linuxarm64/vrclient.so`);
- the `libc6` minimum comes from the glibc symbol versions it uses.

`/opt/xrizer` is on WiVRn's default OpenVR compatibility search path, so no
per-user setup is needed: WiVRn finds it, writes
`~/.config/openvr/openvrpaths.vrpath`, and its suggested Steam launch command
sets `VR_OVERRIDE`.

## Releases

Each run that builds something creates a new release `vpinos-debs-<run
number>` containing only the packages built in that run, each with a
`.deb.sha256` sidecar:

```bash
sha256sum -c *.deb.sha256
```

## Test builds

Test versions for VPinOS's **Testing > Test Builds** menu, without touching
`packages.env`:

- **Build test from vpinball branch** (`build-vpinball-branch.yml`): merges a
  branch with superhac/vpinball's `master` inside the run, compiles it and
  packages it. It pushes nothing to any vpinball repo.
- **Build test from debs** (`build-test.yml`): any package, from links to its
  `.deb` files.

Both use `scripts/build-test.sh`, which changes the version to
`<version>~dev.<id>.<build>`, and make a pre-release `test-<id>-<build>`.
deb-repo's **Publish test build** then puts it in the menu.

## Local builds

The build scripts read the tag and revision from the environment (default:
`latest` and revision 1). To build exactly what `packages.env` pins:

```bash
. ./packages.env
sudo apt-get install curl dpkg-dev jq unzip
VPINBALL_VERSION=$VPINBALL_TAG PACKAGE_REVISION=$VPINBALL_REVISION OUTDIR=$PWD/dist scripts/build-vpinball-deb.sh
VPINFE_VERSION=$VPINFE_TAG PACKAGE_REVISION=$VPINFE_REVISION OUTDIR=$PWD/dist scripts/build-vpinfe-deb.sh
VPXCONFIG_VERSION=$VPXCONFIG_TAG PACKAGE_REVISION=$VPXCONFIG_REVISION OUTDIR=$PWD/dist scripts/build-vpxconfig-deb.sh
WIVRN_VERSION=$WIVRN_TAG OUTDIR=$PWD/dist scripts/build-wivrn-deb.sh
VPX_EDITOR_VERSION=$VPX_EDITOR_TAG OUTDIR=$PWD/dist scripts/build-vpx-editor-deb.sh   # amd64 only
VPXTOOL_VERSION=$VPXTOOL_TAG PACKAGE_REVISION=$VPXTOOL_REVISION OUTDIR=$PWD/dist scripts/build-vpxtool-deb.sh   # needs binutils
PINSCAPE_CROSS_VERSION=$PINSCAPE_CROSS_TAG OUTDIR=$PWD/dist scripts/build-pinscape-cross-deb.sh   # amd64 only
PINSCAPE_KL25Z_CONFIG_VERSION=$PINSCAPE_KL25Z_CONFIG_TAG OUTDIR=$PWD/dist scripts/build-pinscape-kl25z-config-deb.sh
LEDWIZ_TESTER_VERSION=$LEDWIZ_TESTER_TAG OUTDIR=$PWD/dist scripts/build-ledwiz-tester-deb.sh
PINONE_CONFIG_TOOL_VERSION=$PINONE_CONFIG_TOOL_TAG PACKAGE_REVISION=$PINONE_CONFIG_TOOL_REVISION OUTDIR=$PWD/dist scripts/build-pinone-config-tool-deb.sh   # amd64 only, needs binutils file squashfs-tools
```

xrizer builds for the host's architecture only and needs Rust 1.85 or newer
(e.g. from [rustup](https://rustup.rs)):

```bash
sudo apt-get install binutils build-essential cmake curl dpkg-dev glslc jq \
  libclang-dev libvulkan-dev libx11-xcb-dev pkg-config
XRIZER_VERSION=$XRIZER_TAG PACKAGE_REVISION=$XRIZER_REVISION OUTDIR=$PWD/dist scripts/build-xrizer-deb.sh
```

VPinFE (`VPINFE_TRIPLET=linux-arm64-slim`) and the others (`DEB_ARCH=arm64`)
can be built for arm64 on an amd64 host; xrizer can't.
