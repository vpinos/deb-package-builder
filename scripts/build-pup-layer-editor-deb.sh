#!/usr/bin/env bash
# Packages the PuP Layer Editor (dvdfloow/vpinOS-pup-layer-editor) as
# pup-layer-editor_<version>-<rev>_all.deb.
#
# Upstream is one Tkinter program, pup_layer_editor.py, with no releases and
# no tags. So VPinOS versions it here: packages.env pins the upstream commit
# (PUP_LAYER_EDITOR_COMMIT) and gives it a version of our own
# (PUP_LAYER_EDITOR_TAG, v1.0.0 -> 1.0.0-<rev>). To take a newer upstream
# commit, set the new commit AND raise the version (scripts/check-upstream.sh
# shows when the file changed upstream).
#
# Only pup_layer_editor.py is packaged (not the German copy, not
# install.sh), unchanged, as
#   /usr/lib/pup-layer-editor/pup_layer_editor.py
#   /usr/bin/pup-layer-editor     a wrapper that runs it with python3
# Tk has no Wayland backend, so VPinOS's menu (Tools > VPX > PuP Layer
# Editor) starts it with `vpinos-launch x11`. Installed on demand from the
# menu, never in the ISO.
#
# Env: PUP_LAYER_EDITOR_COMMIT (required), PUP_LAYER_EDITOR_VERSION (the
# version tag, default $PUP_LAYER_EDITOR_TAG), PUP_LAYER_EDITOR_REPO,
# PACKAGE_REVISION, WORKDIR, OUTDIR, GITHUB_TOKEN.
set -euo pipefail

repo="${PUP_LAYER_EDITOR_REPO:-dvdfloow/vpinOS-pup-layer-editor}"
commit="${PUP_LAYER_EDITOR_COMMIT:?PUP_LAYER_EDITOR_COMMIT is required}"
version="${PUP_LAYER_EDITOR_VERSION:-${PUP_LAYER_EDITOR_TAG:?PUP_LAYER_EDITOR_TAG or PUP_LAYER_EDITOR_VERSION is required}}"
revision="${PACKAGE_REVISION:-1}"
workdir="${WORKDIR:-$PWD/.build/pup-layer-editor}"
outdir="${OUTDIR:-$PWD/dist}"
file="pup_layer_editor.py"

for tool in curl python3 dpkg-deb; do
  command -v "$tool" >/dev/null || { echo "$tool is required." >&2; exit 1; }
done
if [[ ! "$commit" =~ ^[0-9a-f]{40}$ ]]; then
  echo "PUP_LAYER_EDITOR_COMMIT must be a full 40-character commit hash, not $commit." >&2
  exit 1
fi

rm -rf "$workdir"
mkdir -p "$workdir" "$outdir"

curl_args=(-fsSL -H "Accept: application/vnd.github.raw")
if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  curl_args+=(-H "Authorization: Bearer $GITHUB_TOKEN")
fi
curl "${curl_args[@]}" -o "$workdir/$file" \
  "https://api.github.com/repos/$repo/contents/$file?ref=$commit"

# It has to be the Tk program and has to compile. Compiled in a copy, so no
# __pycache__ ends up in the package.
if ! head -n1 "$workdir/$file" | grep -q '^#!.*python3'; then
  echo "$file at $commit doesn't start with a python3 #! line." >&2
  exit 1
fi
grep -q '^import tkinter' "$workdir/$file" || { echo "$file at $commit doesn't import tkinter." >&2; exit 1; }
mkdir "$workdir/compile"
cp "$workdir/$file" "$workdir/compile/"
python3 -B -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$workdir/compile/$file"

upstream_version="$(printf '%s' "${version#v}" | tr '_' '.' | sed -E 's/[^A-Za-z0-9.+:~]/./g')"
package_version="${upstream_version}-${revision}"

pkgroot="$workdir/pkgroot"
docdir="$pkgroot/usr/share/doc/pup-layer-editor"
install -d "$pkgroot/DEBIAN" "$pkgroot/usr/lib/pup-layer-editor" "$pkgroot/usr/bin" "$docdir"
install -m 0644 "$workdir/$file" "$pkgroot/usr/lib/pup-layer-editor/$file"
cat > "$pkgroot/usr/bin/pup-layer-editor" <<'WRAPPER'
#!/bin/sh
# PuP Layer Editor (pup-layer-editor package). A Tk program: it needs an X
# display (on VPinOS, Xwayland: Tools > VPX > PuP Layer Editor).
exec /usr/bin/python3 /usr/lib/pup-layer-editor/pup_layer_editor.py "$@"
WRAPPER
chmod 0755 "$pkgroot/usr/bin/pup-layer-editor"

cat > "$docdir/copyright" <<COPYRIGHT
pup-layer-editor is the PuP Pack Layer Editor, pup_layer_editor.py from

  https://github.com/${repo}
  commit ${commit}
  https://github.com/${repo}/blob/${commit}/${file}

packaged unchanged by VPinOS (https://github.com/vpinos/deb-package-builder).
Upstream has no releases; ${package_version} is VPinOS's version for that
commit.

Copyright: the upstream author's. The upstream repository has no license
file at this commit.
COPYRIGHT
chmod 0644 "$docdir/copyright"

installed_size="$(du -sk "$pkgroot" | awk '{print $1}')"
cat > "$pkgroot/DEBIAN/control" <<CONTROL
Package: pup-layer-editor
Version: ${package_version}
Architecture: all
Maintainer: Superhac <superhac007@gmail.com>
Installed-Size: ${installed_size}
Depends: python3, python3-tk, ffmpeg
Recommends: python3-pil
Section: games
Priority: optional
Homepage: https://github.com/${repo}
Description: graphical editor for PinUP Player (PuP) pack layers
 Opens a PuP pack's screens.pup and shows its layers per screen, over the
 screen's own image or video. Layers can be dragged and resized with the
 mouse, set by percentage, or nudged with the arrow keys, and their Active
 mode changed. Saving keeps a timestamped backup of the original file.
 FFmpeg draws the previews. Upstream's pup_layer_editor.py at commit
 ${commit:0:7}, unchanged.
CONTROL

deb_path="$outdir/pup-layer-editor_${package_version}_all.deb"
dpkg-deb --build --root-owner-group "$pkgroot" "$deb_path"
echo "$deb_path"
