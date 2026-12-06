#!/usr/bin/env bash
# Packages a Visual Pinball (VPX) plugin's GitHub release as
# <PLUGIN_PKG>_<tag>-<rev>_<arch>.deb. One script for every plugin; each
# plugin's workflow job sets the PLUGIN_* variables below (packages.env has
# the tag and revision).
#
# A plugin release has one zip per platform holding the plugin folder,
# <ID>/ with plugin.cfg and the library at the top (the layout VPX loads
# from its plugins/ folder), and optionally a top-level scripts/ folder of
# table scripts. The package installs them unchanged as
#   /usr/lib/vpinos/vpx-plugins/<ID>/plugin/    the <ID>/ folder
#   /usr/lib/vpinos/vpx-plugins/<ID>/scripts/   scripts/, if the zip has one
# VPX doesn't load them from there: vpinos-core's vpinos-vpx-plugins copies
# them into the user's VPX folder (~/.local/share/VPinballX/<x.y>/plugins/
# and scripts/). Installed on demand from the VPinOS menu (Setup > VPX Addon
# Plugins), never in the ISO. Design: notes/vpx-plugins.md in the VPinOS
# workspace notes.
#
# Required:
#   PLUGIN_PKG      package name, vpx-plugin-<id lowercase>   (vpx-plugin-qr)
#   PLUGIN_ID       VPX plugin id = folder name in the zip   (QR)
#   PLUGIN_REPO     upstream GitHub repo                     (superhac/vpx-qr-plugin)
#   PLUGIN_ASSET    asset name; {version} = tag without "v", {arch} = x64|aarch64
#                                                            (qr-{version}-linux-{arch}.zip)
#   PLUGIN_SUMMARY  one-line package description
# Optional:
#   PLUGIN_VERSION  release tag, or "latest" (default). CI passes the tag
#                   scripts/plan.sh resolved, so plan and build always agree.
#   PACKAGE_REVISION, DEB_ARCH, WORKDIR, OUTDIR, GITHUB_TOKEN
#
# Fails if plugin.cfg's id isn't PLUGIN_ID, if its version isn't the tag,
# or if the library plugin.cfg names for this architecture is missing or
# built for another CPU.
set -euo pipefail

: "${PLUGIN_PKG:?PLUGIN_PKG is required}"
: "${PLUGIN_ID:?PLUGIN_ID is required}"
: "${PLUGIN_REPO:?PLUGIN_REPO is required}"
: "${PLUGIN_ASSET:?PLUGIN_ASSET is required}"
: "${PLUGIN_SUMMARY:?PLUGIN_SUMMARY is required}"
version="${PLUGIN_VERSION:-latest}"
revision="${PACKAGE_REVISION:-1}"
workdir="${WORKDIR:-$PWD/.build/$PLUGIN_PKG}"
outdir="${OUTDIR:-$PWD/dist}"
arch="${DEB_ARCH:-$(dpkg --print-architecture)}"
case "$arch" in
  amd64) upstream_arch="x64";     cfg_arch="linux.x64";     want_machine="X86-64" ;;
  arm64) upstream_arch="aarch64"; cfg_arch="linux.aarch64"; want_machine="AArch64" ;;
  *) echo "No VPX plugin build for architecture $arch." >&2; exit 1 ;;
esac

for tool in curl jq unzip readelf; do
  command -v "$tool" >/dev/null || { echo "$tool is required." >&2; exit 1; }
done

rm -rf "$workdir"
mkdir -p "$workdir" "$outdir"

api_base="https://api.github.com/repos/$PLUGIN_REPO"
curl_args=(-fsSL)
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi

release_json="$workdir/release.json"
if [[ "$version" == "latest" ]]; then
  curl "${curl_args[@]}" "$api_base/releases/latest" > "$release_json"
  version="$(jq -r '.tag_name' "$release_json")"
else
  curl "${curl_args[@]}" "$api_base/releases/tags/$version" > "$release_json"
fi

asset_name="${PLUGIN_ASSET//\{version\}/${version#v}}"
asset_name="${asset_name//\{arch\}/$upstream_arch}"
zip_url="$(jq -r --arg name "$asset_name" '.assets[] | select(.name == $name) | .browser_download_url' "$release_json")"
if [[ -z "$zip_url" ]]; then
  echo "Release $version of $PLUGIN_REPO has no asset $asset_name." >&2
  exit 1
fi

curl "${curl_args[@]}" -o "$workdir/$asset_name" "$zip_url"
unpacked="$workdir/unpacked"
mkdir "$unpacked"
unzip -q "$workdir/$asset_name" -d "$unpacked"

# The zip must hold the plugin folder and, at most, a scripts/ folder.
src="$unpacked/$PLUGIN_ID"
cfg="$src/plugin.cfg"
if [[ ! -f "$cfg" ]]; then
  echo "$asset_name has no $PLUGIN_ID/plugin.cfg." >&2
  exit 1
fi
extra="$(find "$unpacked" -mindepth 1 -maxdepth 1 ! -name "$PLUGIN_ID" ! -name scripts)"
if [[ -n "$extra" ]]; then
  echo "$asset_name has files outside $PLUGIN_ID/ and scripts/:" >&2
  echo "$extra" >&2
  exit 1
fi

# plugin.cfg value: cfg_get <section> <key> (TOML-style key = "value")
cfg_get() {
  awk -v sec="$1" -v key="$2" '
    function trim(s) { gsub(/^[ \t]+|[ \t\r]+$/, "", s); return s }
    /^[ \t]*\[/ { cur = trim($0); gsub(/^\[|\]$/, "", cur); next }
    cur == sec {
      i = index($0, "=")
      if (i && trim(substr($0, 1, i - 1)) == key) {
        v = trim(substr($0, i + 1)); gsub(/^"|"$/, "", v); print v; exit
      }
    }' "$cfg"
}

cfg_id="$(cfg_get configuration id)"
if [[ "$cfg_id" != "$PLUGIN_ID" ]]; then
  echo "$PLUGIN_ID/plugin.cfg has id \"$cfg_id\", expected \"$PLUGIN_ID\"." >&2
  exit 1
fi
cfg_version="$(cfg_get configuration version)"
if [[ "$cfg_version" != "${version#v}" ]]; then
  echo "$PLUGIN_ID/plugin.cfg has version \"$cfg_version\", but the release tag is $version." >&2
  exit 1
fi
library="$(cfg_get libraries "$cfg_arch")"
if [[ -z "$library" || ! -f "$src/$library" ]]; then
  echo "$PLUGIN_ID/plugin.cfg names no $cfg_arch library, or ${library:-it} isn't in $asset_name." >&2
  exit 1
fi
machine="$(LC_ALL=C readelf -h "$src/$library" | awk -F: '/Machine:/{gsub(/^ +/,"",$2); print $2}')"
if [[ "$machine" != *"$want_machine"* ]]; then
  echo "$library in $asset_name is a $machine binary, expected $want_machine." >&2
  exit 1
fi

upstream_version="${version#v}"
upstream_version="$(printf '%s' "$upstream_version" | tr '_' '.' | sed -E 's/[^A-Za-z0-9.+:~]/./g')"
package_version="${upstream_version}-${revision}"

pkgroot="$workdir/pkgroot"
dest="$pkgroot/usr/lib/vpinos/vpx-plugins/$PLUGIN_ID"
rm -rf "$pkgroot"
install -d "$pkgroot/DEBIAN" "$dest"
cp -R "$src" "$dest/plugin"
if [[ -d "$unpacked/scripts" ]]; then
  cp -R "$unpacked/scripts" "$dest/scripts"
fi
chmod -R u=rwX,go=rX "$dest"

installed_size="$(du -sk "$pkgroot" | awk '{print $1}')"
cat > "$pkgroot/DEBIAN/control" <<CONTROL
Package: ${PLUGIN_PKG}
Version: ${package_version}
Architecture: ${arch}
Maintainer: Superhac <superhac007@gmail.com>
Installed-Size: ${installed_size}
Depends: vpinball
Section: games
Priority: optional
Enhances: vpinball
Homepage: https://github.com/${PLUGIN_REPO}
Description: ${PLUGIN_SUMMARY}
 The ${PLUGIN_ID} plugin for Visual Pinball X, from the upstream release,
 unchanged, in /usr/lib/vpinos/vpx-plugins/${PLUGIN_ID}. VPinOS copies it
 into the user's VPX plugins folder and enables it in VPinballX.ini when
 it is installed from the VPinOS menu (Setup > VPX Addon Plugins).
CONTROL

deb_path="$outdir/${PLUGIN_PKG}_${package_version}_${arch}.deb"
dpkg-deb --build --root-owner-group "$pkgroot" "$deb_path"
echo "$deb_path"
