#!/usr/bin/env bash
# Packages a Visual Pinball (VPX) plugin's GitHub release as
# <PLUGIN_PKG>_<tag>-<rev>_<arch>.deb. One script for every plugin; each
# plugin's workflow job sets the PLUGIN_* variables below (packages.env has
# the tag and revision).
#
# A plugin release has one archive (.zip or .tar.gz) per platform holding the
# plugin folder (plugin.cfg and the library: the layout VPX loads from its
# plugins/ folder) and optionally a folder of table scripts. The package
# installs them unchanged as
#   /usr/lib/vpinos/vpx-plugins/<ID>/plugin/    the plugin folder
#   /usr/lib/vpinos/vpx-plugins/<ID>/scripts/   the scripts folder, if any
# VPX doesn't load them from there: vpinos-core's vpinos-vpx-plugins copies
# them into the user's VPX folder (~/.local/share/VPinballX/<x.y>/plugins/
# and scripts/). Installed on demand from the VPinOS menu (Setup/Configuration > VPX > VPX Addon
# Plugins), never in the ISO. Design: notes/vpx-plugins.md in the VPinOS
# workspace notes.
#
# Required:
#   PLUGIN_PKG      package name, vpx-plugin-<id lowercase>   (vpx-plugin-qr)
#   PLUGIN_ID       VPX plugin id, as plugin.cfg has it      (QR)
#   PLUGIN_REPO     upstream GitHub repo                     (superhac/vpx-qr-plugin)
#   PLUGIN_ASSET    asset name, .zip or .tar.gz/.tgz. Placeholders:
#                   {version} = tag without "v", {tag} = the tag as is,
#                   {arch} = x64 | aarch64               (qr-{version}-linux-{arch}.zip)
#                   May hold * for a part that changes per release, such as
#                   a commit hash; exactly one asset must match
#                   (vpx-gmc-plugin-{version}-*-linux-{arch}.tar.gz)
#   PLUGIN_SUMMARY  one-line package description
# Optional (the defaults are the simple layout: <ID>/ and scripts/ at the
# top of the archive, nothing else):
#   PLUGIN_VERSION     release tag, or "latest" (default). CI passes the tag
#                      scripts/plan.sh resolved, so plan and build always agree.
#   PLUGIN_DIR         the plugin folder in the archive, may hold * (one
#                      match)                         default <ID>     (*/plugins/vpmu)
#   PLUGIN_SCRIPTS     the scripts folder in the archive, may hold *; no
#                      match = no scripts              default scripts  (*/scripts)
#   PLUGIN_STRICT      1: refuse an archive with anything at the top but
#                      PLUGIN_DIR and PLUGIN_SCRIPTS. 0: leave everything
#                      else out of the package          default 1
#   PLUGIN_CFG_VERSION exact: plugin.cfg's version must be the tag's.
#                      prefix: the tag's version must be it or start with
#                      it + "." (plugin.cfg 1.0, tag v1.0.1). any: not
#                      compared, for a release whose tag versions a bundle
#                      rather than the plugin (Kiki: tag v1.0.0, plugin.cfg
#                      0.1.0)                           default exact
#   PLUGIN_DEPENDS     more Depends, after vpinball     (libegl1, libgles2)
#   PLUGIN_DOCS        files in the archive (may hold *) to install in
#                      /usr/share/doc/<PLUGIN_PKG>/      (*/LICENSE */README.md)
#   PLUGIN_APP         a program in the archive that belongs to the plugin,
#                      may hold * (one match), installed as
#                      /usr/lib/vpinos/vpx-plugins/<ID>/app/<name>. It isn't
#                      copied to the user's VPX folder   (*/vpmu)
#   PLUGIN_APP_WRAPPER the script in this repo installed as /usr/bin/<name>,
#                      which starts it; needed with PLUGIN_APP
#                                                       (scripts/vpmu-app-wrapper.sh)
#   PACKAGE_REVISION, DEB_ARCH, WORKDIR, OUTDIR, GITHUB_TOKEN
#
# If the release has a SHA256SUMS.txt (or SHA256SUMS) asset that lists the
# archive, the download is checked against it. Fails if plugin.cfg's id
# isn't PLUGIN_ID, if its version doesn't match the tag, or if the library
# plugin.cfg names for this architecture is missing or built for another
# CPU. A pre-release-style tag (v1.0.1-alpha1) becomes 1.0.1~alpha1, which
# sorts below 1.0.1 (scripts/plan.sh's norm_pre). Every package gets a /usr/share/doc/<PLUGIN_PKG>/copyright naming the
# exact upstream source it was made from.
set -euo pipefail

: "${PLUGIN_PKG:?PLUGIN_PKG is required}"
: "${PLUGIN_ID:?PLUGIN_ID is required}"
: "${PLUGIN_REPO:?PLUGIN_REPO is required}"
: "${PLUGIN_ASSET:?PLUGIN_ASSET is required}"
: "${PLUGIN_SUMMARY:?PLUGIN_SUMMARY is required}"
version="${PLUGIN_VERSION:-latest}"
revision="${PACKAGE_REVISION:-1}"
plugin_dir="${PLUGIN_DIR:-$PLUGIN_ID}"
scripts_dir="${PLUGIN_SCRIPTS:-scripts}"
strict="${PLUGIN_STRICT:-1}"
cfg_version_mode="${PLUGIN_CFG_VERSION:-exact}"
workdir="${WORKDIR:-$PWD/.build/$PLUGIN_PKG}"
outdir="${OUTDIR:-$PWD/dist}"
arch="${DEB_ARCH:-$(dpkg --print-architecture)}"
case "$arch" in
  amd64) upstream_arch="x64";     cfg_arch="linux.x64";     want_machine="X86-64" ;;
  arm64) upstream_arch="aarch64"; cfg_arch="linux.aarch64"; want_machine="AArch64" ;;
  *) echo "No VPX plugin build for architecture $arch." >&2; exit 1 ;;
esac
case "$cfg_version_mode" in
  exact | prefix | any) ;;
  *) echo "PLUGIN_CFG_VERSION must be exact, prefix or any, not $cfg_version_mode." >&2; exit 1 ;;
esac

for tool in curl jq unzip tar readelf sha256sum; do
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

asset_url() { # <asset name> -> download URL, or empty
  jq -r --arg name "$1" '.assets[] | select(.name == $name) | .browser_download_url' "$release_json"
}

asset_name="${PLUGIN_ASSET//\{version\}/${version#v}}"
asset_name="${asset_name//\{tag\}/$version}"
asset_name="${asset_name//\{arch\}/$upstream_arch}"
if [[ "$asset_name" == *"*"* ]]; then
  # A * in PLUGIN_ASSET (a commit hash in the name): exactly one asset matches.
  pattern="$asset_name"
  mapfile -t found < <(jq -r '.assets[].name' "$release_json" | while IFS= read -r n; do
    # shellcheck disable=SC2053 # $pattern is a glob on purpose
    [[ "$n" == $pattern ]] && echo "$n"; done)
  if [[ ${#found[@]} -gt 1 ]]; then
    echo "Release $version of $PLUGIN_REPO has ${#found[@]} assets matching $pattern, expected 1:" >&2
    printf '  %s\n' "${found[@]}" >&2
    exit 1
  fi
  asset_name="${found[0]:-$pattern}"
fi
zip_url="$(asset_url "$asset_name")"
if [[ -z "$zip_url" ]]; then
  echo "Release $version of $PLUGIN_REPO has no asset $asset_name." >&2
  echo "(Upstream may still be attaching its downloads: rerun in a few minutes.)" >&2
  exit 1
fi
curl "${curl_args[@]}" -o "$workdir/$asset_name" "$zip_url"

# Upstream's checksums, when the release has them.
for sums in SHA256SUMS.txt SHA256SUMS; do
  sums_url="$(asset_url "$sums")"
  [[ -n "$sums_url" ]] || continue
  curl "${curl_args[@]}" -o "$workdir/$sums" "$sums_url"
  want_sum="$(awk -v f="$asset_name" '{n=$2; sub(/^\*/, "", n)} n == f {print $1; exit}' "$workdir/$sums")"
  if [[ -z "$want_sum" ]]; then
    echo "$sums in release $version doesn't list $asset_name." >&2
    exit 1
  fi
  got_sum="$(sha256sum "$workdir/$asset_name" | awk '{print $1}')"
  if [[ "$got_sum" != "$want_sum" ]]; then
    echo "$asset_name's SHA-256 is $got_sum, but $sums says $want_sum." >&2
    exit 1
  fi
  echo "$asset_name matches $sums."
  break
done

unpacked="$workdir/unpacked"
mkdir "$unpacked"
case "$asset_name" in
  *.zip) unzip -q "$workdir/$asset_name" -d "$unpacked" ;;
  *.tar.gz | *.tgz) tar -xzf "$workdir/$asset_name" -C "$unpacked" --no-same-owner ;;
  *) echo "Don't know how to unpack $asset_name (.zip, .tar.gz or .tgz)." >&2; exit 1 ;;
esac

# find_in <pattern> <type d|f>: the paths in the archive matching <pattern>
# (relative to its top; * matches within one level), one per line.
find_in() {
  (cd "$unpacked" && for p in $1; do [[ -e "$p" ]] && echo "$p"; done) | while read -r p; do
    if [[ "$2" == d && -d "$unpacked/$p" ]] || [[ "$2" == f && -f "$unpacked/$p" ]]; then echo "$p"; fi
  done
}

mapfile -t found < <(find_in "$plugin_dir" d)
if [[ ${#found[@]} -ne 1 ]]; then
  echo "$asset_name has ${#found[@]} folders matching $plugin_dir, expected 1." >&2
  exit 1
fi
src="$unpacked/${found[0]}"
cfg="$src/plugin.cfg"
if [[ ! -f "$cfg" ]]; then
  echo "$asset_name has no ${found[0]}/plugin.cfg." >&2
  exit 1
fi

mapfile -t found < <(find_in "$scripts_dir" d)
if [[ ${#found[@]} -gt 1 ]]; then
  echo "$asset_name has ${#found[@]} folders matching $scripts_dir, expected 1 at most." >&2
  exit 1
fi
scripts_src=""
[[ ${#found[@]} -eq 1 ]] && scripts_src="$unpacked/${found[0]}"

if [[ "$strict" == 1 ]]; then
  # The archive must hold the plugin folder and, at most, a scripts folder.
  extra="$(find "$unpacked" -mindepth 1 -maxdepth 1 ! -path "$src" ! -path "${scripts_src:-/nonexistent}")"
  if [[ -n "$extra" ]]; then
    echo "$asset_name has files outside $plugin_dir/ and $scripts_dir/:" >&2
    echo "$extra" >&2
    exit 1
  fi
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
  echo "plugin.cfg has id \"$cfg_id\", expected \"$PLUGIN_ID\"." >&2
  exit 1
fi
cfg_version="$(cfg_get configuration version)"
tag_version="${version#v}"
if [[ "$cfg_version_mode" == any ]]; then
  echo "plugin.cfg version ${cfg_version:-(none)}, not compared with the tag $version (PLUGIN_CFG_VERSION=any)."
elif [[ -z "$cfg_version" ]] \
  || { [[ "$cfg_version_mode" == exact ]] && [[ "$cfg_version" != "$tag_version" ]]; } \
  || { [[ "$cfg_version_mode" == prefix ]] && [[ "$tag_version" != "$cfg_version" && "$tag_version" != "$cfg_version".* ]]; }; then
  echo "plugin.cfg has version \"$cfg_version\", which doesn't match the release tag $version ($cfg_version_mode)." >&2
  exit 1
fi
library="$(cfg_get libraries "$cfg_arch")"
if [[ -z "$library" || ! -f "$src/$library" ]]; then
  echo "plugin.cfg names no $cfg_arch library, or ${library:-it} isn't in $asset_name." >&2
  exit 1
fi
machine="$(LC_ALL=C readelf -h "$src/$library" | awk -F: '/Machine:/{gsub(/^ +/,"",$2); print $2}')"
if [[ "$machine" != *"$want_machine"* ]]; then
  echo "$library in $asset_name is a $machine binary, expected $want_machine." >&2
  exit 1
fi

upstream_version="$(printf '%s' "$tag_version" | sed -E 's/-([A-Za-z])/~\1/' | tr '_' '.' | sed -E 's/[^A-Za-z0-9.+:~]/./g')"
package_version="${upstream_version}-${revision}"

pkgroot="$workdir/pkgroot"
dest="$pkgroot/usr/lib/vpinos/vpx-plugins/$PLUGIN_ID"
docdir="$pkgroot/usr/share/doc/$PLUGIN_PKG"
rm -rf "$pkgroot"
install -d "$pkgroot/DEBIAN" "$dest" "$docdir"
cp -R "$src" "$dest/plugin"
if [[ -n "$scripts_src" ]]; then
  cp -R "$scripts_src" "$dest/scripts"
fi
chmod -R u=rwX,go=rX "$dest"

if [[ -n "${PLUGIN_APP:-}" ]]; then
  : "${PLUGIN_APP_WRAPPER:?PLUGIN_APP_WRAPPER is required with PLUGIN_APP}"
  mapfile -t found < <(find_in "$PLUGIN_APP" f)
  if [[ ${#found[@]} -ne 1 ]]; then
    echo "$asset_name has ${#found[@]} files matching $PLUGIN_APP (PLUGIN_APP), expected 1." >&2
    exit 1
  fi
  app="$unpacked/${found[0]}"
  machine="$(LC_ALL=C readelf -h "$app" | awk -F: '/Machine:/{gsub(/^ +/,"",$2); print $2}')"
  if [[ "$machine" != *"$want_machine"* ]]; then
    echo "${found[0]} in $asset_name is a $machine binary, expected $want_machine." >&2
    exit 1
  fi
  install -D -m 0755 "$app" "$dest/app/${app##*/}"
  install -D -m 0755 "$PLUGIN_APP_WRAPPER" "$pkgroot/usr/bin/${app##*/}"
fi

for pattern in ${PLUGIN_DOCS:-}; do
  mapfile -t found < <(find_in "$pattern" f)
  if [[ ${#found[@]} -eq 0 ]]; then
    echo "$asset_name has no $pattern (PLUGIN_DOCS)." >&2
    exit 1
  fi
  for f in "${found[@]}"; do
    install -m 0644 "$unpacked/$f" "$docdir/"
  done
done

cat > "$docdir/copyright" <<COPYRIGHT
${PLUGIN_PKG} is the ${PLUGIN_ID} plugin for Visual Pinball X, repacked
unchanged by VPinOS (https://github.com/vpinos/deb-package-builder) from

  ${PLUGIN_REPO} release ${version}, ${asset_name}
  https://github.com/${PLUGIN_REPO}/releases/tag/${version}

Its source code is at

  https://github.com/${PLUGIN_REPO}/tree/${version}

Copyright and license: the upstream project's. If its release includes a
license file, it is in this directory.
COPYRIGHT
chmod 0644 "$docdir/copyright"

depends="vpinball${PLUGIN_DEPENDS:+, $PLUGIN_DEPENDS}"
installed_size="$(du -sk "$pkgroot" | awk '{print $1}')"
cat > "$pkgroot/DEBIAN/control" <<CONTROL
Package: ${PLUGIN_PKG}
Version: ${package_version}
Architecture: ${arch}
Maintainer: Superhac <superhac007@gmail.com>
Installed-Size: ${installed_size}
Depends: ${depends}
Section: games
Priority: optional
Enhances: vpinball
Homepage: https://github.com/${PLUGIN_REPO}
Description: ${PLUGIN_SUMMARY}
 The ${PLUGIN_ID} plugin for Visual Pinball X, from the upstream release,
 unchanged, in /usr/lib/vpinos/vpx-plugins/${PLUGIN_ID}. VPinOS copies it
 into the user's VPX plugins folder and enables it in VPinballX.ini when
 it is installed from the VPinOS menu (Setup/Configuration > VPX > VPX Addon Plugins).
CONTROL

deb_path="$outdir/${PLUGIN_PKG}_${package_version}_${arch}.deb"
dpkg-deb --build --root-owner-group "$pkgroot" "$deb_path"
echo "$deb_path"
