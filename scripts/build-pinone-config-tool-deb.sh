#!/usr/bin/env bash
# Packages a philipellisis/PinOne release's Linux AppImage as
# pinone-config-tool_<tag>-<rev>_amd64.deb. (Up to 2.2.2 the tool came
# from philipellisis/arduino-virtual-pinball-board; 3.x is released here.)
#
# The PinOne Config Tool configures and flashes PinOne cabinet boards:
# the Arduino PinOne/PinOneX with its bundled avrdude, the ESP32 boards
# with its bundled esptool. It's an Electron app that upstream only ships
# for Linux as an AppImage (x86_64), so the AppImage is installed
# unchanged, as /opt/pinone-config-tool/pinone-config-tool.AppImage,
# and /usr/bin/pinone-config-tool runs it. Taking a new upstream release is
# then just a rebuild: nothing inside the AppImage is unpacked or patched.
#
# Its runtime is the older type-2 one, which dlopen()s libfuse.so.2, so the
# package depends on libfuse2t64 (pulled in only when someone installs this
# tool). libfuse2 mounts through `fusermount`, which fuse3 provides as a
# symlink to its setuid fusermount3.
#
# --no-sandbox is required: Chromium's SUID sandbox helper (chrome-sandbox)
# would have to be setuid root, and nothing inside a user's FUSE mount can
# be. Upstream's own .desktop file passes it too.
#
# The AppImage is checked without running it: its squashfs (read at the
# offset where the ELF runtime ends) must hold an x86-64 pinone-config-tool
# executable. The 256x256 icon is taken from it. Upstream publishes no
# checksum sidecar.
#
# PINONE_CONFIG_TOOL_VERSION is a release tag, or "latest". CI passes the
# tag that scripts/plan.sh resolved, so plan and build always agree.
set -euo pipefail

repo="${PINONE_CONFIG_TOOL_REPO:-philipellisis/PinOne}"
version="${PINONE_CONFIG_TOOL_VERSION:-latest}"
revision="${PACKAGE_REVISION:-1}"
workdir="${WORKDIR:-$PWD/.build/pinone-config-tool}"
outdir="${OUTDIR:-$PWD/dist}"
arch="${DEB_ARCH:-$(dpkg --print-architecture)}"

# Upstream only publishes an x86_64 AppImage.
case "$arch" in
  amd64) ;;
  *) echo "pinone-config-tool is only published for amd64, not $arch." >&2; exit 1 ;;
esac

for tool in curl jq dpkg-deb readelf unsquashfs file; do
  command -v "$tool" >/dev/null || { echo "$tool is required." >&2; exit 1; }
done

rm -rf "$workdir"
mkdir -p "$workdir" "$outdir"

api_base="https://api.github.com/repos/$repo"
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

# The release also carries the Windows .exe and the macOS .dmgs; only the
# one .AppImage is wanted (pinone-config-tool.AppImage; 2.2.2 and older
# named it pinone-config-tool-<version>.AppImage).
asset_name="$(jq -r \
  '[.assets[] | select(.name | test("^pinone-config-tool.*\\.AppImage$"))][0].name // empty' \
  "$release_json")"
if [[ -z "$asset_name" ]]; then
  echo "Release $version of $repo has no pinone-config-tool*.AppImage asset." >&2
  exit 1
fi
asset_url="$(jq -r --arg name "$asset_name" '.assets[] | select(.name == $name) | .browser_download_url' "$release_json")"

appimage="$workdir/$asset_name"
curl "${curl_args[@]}" -o "$appimage" "$asset_url"

# The AppImage runtime itself must be x86-64...
machine="$(LC_ALL=C readelf -h "$appimage" | awk -F: '/Machine:/{gsub(/^ +/,"",$2); print $2}')"
if [[ "$machine" != *"X86-64"* ]]; then
  echo "$asset_name is a $machine executable, expected X86-64." >&2
  exit 1
fi

# ...and so must the app inside it. The squashfs starts where the runtime's
# ELF image ends: after its section header table.
offset="$(LC_ALL=C readelf -h "$appimage" | awk -F: '
  /Start of section headers/ { s = $2 + 0 }
  /Size of section headers/  { z = $2 + 0 }
  /Number of section headers/ { n = $2 + 0 }
  END { print s + z * n }')"
extract="$workdir/extract"
unsquashfs -q -n -o "$offset" -d "$extract" "$appimage" \
  pinone-config-tool usr/share/icons/hicolor/256x256/apps/pinone-config-tool.png >/dev/null
if [[ ! -f "$extract/pinone-config-tool" ]]; then
  echo "$asset_name has no pinone-config-tool executable at the squashfs root." >&2
  exit 1
fi
if ! file -b "$extract/pinone-config-tool" | grep -q 'ELF 64-bit.*x86-64'; then
  echo "$asset_name's pinone-config-tool isn't an x86-64 executable." >&2
  exit 1
fi

upstream_version="${version#v}"
upstream_version="$(printf '%s' "$upstream_version" | tr '_' '.' | sed -E 's/[^A-Za-z0-9.+:~]/./g')"
package_version="${upstream_version}-${revision}"

pkgroot="$workdir/pkgroot"
rm -rf "$pkgroot"
install -d "$pkgroot/DEBIAN" "$pkgroot/opt/pinone-config-tool" "$pkgroot/usr/bin" \
  "$pkgroot/usr/share/applications" "$pkgroot/usr/share/doc/pinone-config-tool"
install -m 0755 "$appimage" "$pkgroot/opt/pinone-config-tool/pinone-config-tool.AppImage"

cat > "$pkgroot/usr/bin/pinone-config-tool" <<'WRAPPER'
#!/bin/sh
# PinOne Config Tool: runs upstream's AppImage unchanged (see
# /usr/share/doc/pinone-config-tool/README.Debian). --no-sandbox because
# Chromium's setuid sandbox helper can't be setuid inside a FUSE mount.
exec /opt/pinone-config-tool/pinone-config-tool.AppImage --no-sandbox "$@"
WRAPPER
chmod 0755 "$pkgroot/usr/bin/pinone-config-tool"

icon="$extract/usr/share/icons/hicolor/256x256/apps/pinone-config-tool.png"
if [[ -f "$icon" ]]; then
  install -D -m 0644 "$icon" "$pkgroot/usr/share/icons/hicolor/256x256/apps/pinone-config-tool.png"
fi

cat > "$pkgroot/usr/share/applications/pinone-config-tool.desktop" <<'DESKTOP'
[Desktop Entry]
Name=PinOne Config Tool
Comment=Configure and update PinOne cabinet controller boards
Exec=pinone-config-tool %U
Terminal=false
Type=Application
Icon=pinone-config-tool
StartupWMClass=pinone-config-tool
Categories=Utility;
DESKTOP

cat > "$pkgroot/usr/share/doc/pinone-config-tool/README.Debian" <<README
PinOne Config Tool for VPinOS
=============================

Upstream: https://github.com/${repo} (release ${version})

The package installs upstream's Linux AppImage unchanged, as
/opt/pinone-config-tool/pinone-config-tool.AppImage, and
/usr/bin/pinone-config-tool runs it with --no-sandbox. The AppImage runtime
needs libfuse.so.2 (libfuse2t64) and fusermount (fuse3).

Updates come from the VPinOS apt repository (Update VPinOS), not from the
tool itself: /opt is read-only for the user, so its own updater can't
replace the AppImage.

Flashing firmware uses the tools bundled in the AppImage: avrdude for the
PinOne/PinOneX (AVR) boards, esptool for the ESP32 boards.

USB access: VPinOS's 70-vpinos-usb-open.rules opens USB serial ports and
hidraw devices to the plugdev group.
README
chmod 0644 "$pkgroot/usr/share/applications/pinone-config-tool.desktop" \
  "$pkgroot/usr/share/doc/pinone-config-tool/README.Debian"

installed_size="$(du -sk "$pkgroot" | awk '{print $1}')"
cat > "$pkgroot/DEBIAN/control" <<CONTROL
Package: pinone-config-tool
Version: ${package_version}
Architecture: ${arch}
Maintainer: Superhac <superhac007@gmail.com>
Installed-Size: ${installed_size}
Depends: libfuse2t64 | libfuse2, fuse3 | fuse, libgtk-3-0t64 | libgtk-3-0, libnss3, libasound2t64 | libasound2, libgbm1, libxss1, libxtst6
Section: utils
Priority: optional
Homepage: https://github.com/${repo}
Description: Configuration tool for PinOne virtual pinball controller boards
 The PinOne Config Tool configures PinOne cabinet controller boards
 (the Arduino-based PinOne/PinOneX and the ESP32 boards: buttons,
 plunger, accelerometer, outputs) over USB, and updates their firmware.
 This package installs upstream's Linux AppImage unchanged and runs it
 through libfuse2.
CONTROL

deb_path="$outdir/pinone-config-tool_${package_version}_${arch}.deb"
dpkg-deb --build --root-owner-group "$pkgroot" "$deb_path"
echo "$deb_path"
