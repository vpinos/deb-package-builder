#!/usr/bin/env bash
# Usage: scripts/check-upstream.sh
#
# Read-only: tells you which upstream projects have a newer release than the
# tag pinned in packages.env. Compares against each upstream's "Latest"
# release (GitHub's flag, which skips pre-releases and drafts); a newer
# pre-release is shown as a note, never as an update.
#
# A package pinned to "latest" (vpxtool, pinscape-cross, pinscape-kl25z-config, ledwiz-tester, the test tables, the VPX plugins,
# pinone-config-tool) has nothing pinned to compare, so it
# is compared with the version in the VPinOS apt repo instead: "update" then
# means a run of Build Debian packages would build it.
#
# pup-layer-editor's upstream has no releases: it's pinned to a commit
# (PUP_LAYER_EDITOR_COMMIT, with VPinOS's own version in _TAG) and compared
# with upstream's newest commit that changed pup_layer_editor.py.
#
# To take an update: change <PKG>_TAG in packages.env, reset <PKG>_REVISION
# to 1 (if it has one), push. Needs gh. Exits 0 always; nothing is changed.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../packages.env
. "${PACKAGES_ENV:-$root/packages.env}"

command -v gh >/dev/null || { echo "gh is required." >&2; exit 1; }

# package  upstream repo (same defaults as the build scripts)
packages=(
  "vpinball   ${VPINBALL_REPO:-superhac/vpinball}"
  "vpinfe     ${VPINFE_REPO:-vpinfe/vpinfe}"
  "vpxconfig  ${VPXCONFIG_REPO:-vpinos/vpxconfig}"
  "wivrn      ${WIVRN_REPO:-superhac/WiVRn}"
  "xrizer     ${XRIZER_REPO:-Supreeeme/xrizer}"
  "vpx-editor ${VPX_EDITOR_REPO:-jsm174/vpx-editor}"
  "vpxtool    ${VPXTOOL_REPO:-francisdb/vpxtool}"
  "pinscape-cross ${PINSCAPE_CROSS_REPO:-superhac/pinscape-cross}"
  "pinscape-kl25z-config ${PINSCAPE_KL25Z_CONFIG_REPO:-francisdb/pinscape-kl25z-config}"
  "ledwiz-tester ${LEDWIZ_TESTER_REPO:-francisdb/ledwiz-tester}"
  "vpx-ssf-test-table ${VPX_SSF_TEST_TABLE_REPO:-superhac/vpx-ssf-test-table}"
  "vpx-dof-test-table ${VPX_DOF_TEST_TABLE_REPO:-superhac/vpx-dof-test-table}"
  "vpx-plugin-qr ${VPX_PLUGIN_QR_REPO:-superhac/vpx-qr-plugin}"
  "vpx-plugin-vpmu ${VPX_PLUGIN_VPMU_REPO:-VPMUnleashed/vpmu}"
  "vpx-plugin-gmc ${VPX_PLUGIN_GMC_REPO:-vpinball/vpx-gmc-plugin}"
  "vpx-plugin-jsmedia ${VPX_PLUGIN_JSMEDIA_REPO:-vpinball/vpx-jsmedia-plugin}"
  "vpx-plugin-kiki ${VPX_PLUGIN_KIKI_REPO:-Kiki-pinball/kiki}"
  "pup-layer-editor ${PUP_LAYER_EDITOR_REPO:-dvdfloow/vpinOS-pup-layer-editor}"
  "pinone-config-tool ${PINONE_CONFIG_TOOL_REPO:-philipellisis/PinOne}"
)

packages_file=""
# (a ~alpha version, from an -alpha tag, maps back to the tag's -alpha)
published_tag() { # <pkg> -> "v<upstream version>" from the apt repo (amd64, or all)
  if [[ -z "$packages_file" ]]; then
    packages_file="$(mktemp)"
    trap 'rm -f "$packages_file"' EXIT
    gh release download apt -R vpinos/deb-repo -p Packages -O "$packages_file" --clobber
  fi
  awk -v p="$1" 'BEGIN{RS="";FS="\n"}
    { n="";v="";a=""
      for(i=1;i<=NF;i++){ if($i~/^Package: /)n=substr($i,10); if($i~/^Version: /)v=substr($i,10); if($i~/^Architecture: /)a=substr($i,15) }
      if(n==p && (a=="amd64" || a=="all")) print v }' "$packages_file" \
    | sort -V | tail -n1 | sed -E 's/^[0-9]+://; s/-[^-]+$//; s/~([A-Za-z])/-\1/; s/^/v/'
}

printf '%-19s %-26s %-26s %s\n' PACKAGE PINNED UPSTREAM STATUS
updates=0
for line in "${packages[@]}"; do
  read -r pkg repo <<<"$line"
  key="${pkg//-/_}"
  tagvar="${key^^}_TAG"
  pinned="${!tagvar}"

  if [[ "$pkg" == pup-layer-editor ]]; then
    newest="$(gh api "repos/$repo/commits?path=pup_layer_editor.py&per_page=1" -q '.[0].sha' 2>/dev/null || true)"
    if [[ -z "$newest" ]]; then
      status="ERROR: no commit for pup_layer_editor.py in $repo"
    elif [[ "$newest" == "$PUP_LAYER_EDITOR_COMMIT" ]]; then
      status="up to date"
    else
      status="UPDATE: set PUP_LAYER_EDITOR_COMMIT=$newest and raise PUP_LAYER_EDITOR_TAG"
      updates=$((updates + 1))
    fi
    printf '%-19s %-26s %-26s %s\n' "$pkg" "$pinned @${PUP_LAYER_EDITOR_COMMIT:0:7}" "commit ${newest:0:7}" "$status"
    continue
  fi

  latest="$(gh release view -R "$repo" --json tagName -q .tagName 2>/dev/null || true)"
  if [[ -z "$latest" ]]; then
    printf '%-19s %-26s %-26s %s\n' "$pkg" "$pinned" "?" "ERROR: no latest release in $repo"
    continue
  fi

  shown="$pinned"
  if [[ "$pinned" == "latest" ]]; then
    pinned="$(published_tag "$pkg")"
    shown="latest (apt: ${pinned:-none})"
    [[ "$pinned" == "v" ]] && pinned=""
  fi

  if [[ "$pinned" == "$latest" ]]; then
    status="up to date"
  elif [[ -z "$pinned" ]]; then
    status="UPDATE (not published yet)"; updates=$((updates + 1))
  elif [[ "$(printf '%s\n%s\n' "$pinned" "$latest" | sort -V | tail -n1)" == "$latest" ]]; then
    status="UPDATE"; updates=$((updates + 1))
  else
    status="pinned is newer than upstream's latest"
  fi

  # Newest pre-release, if it's newer than the latest release.
  pre="$(gh release list -R "$repo" -L 20 --json tagName,isPrerelease \
           -q '[.[] | select(.isPrerelease)][0].tagName // empty' 2>/dev/null || true)"
  if [[ -n "$pre" && "$(printf '%s\n%s\n' "$latest" "$pre" | sort -V | tail -n1)" == "$pre" ]]; then
    status="$status (pre-release $pre available)"
  fi

  printf '%-19s %-26s %-26s %s\n' "$pkg" "$shown" "$latest" "$status"
done

echo
if (( updates )); then
  echo "$updates update(s). Pin the new tag in packages.env (revision back to 1) and push;"
  echo "for vpxtool, pinscape-cross, pinscape-kl25z-config, ledwiz-tester, the test tables, the VPX plugins and pinone-config-tool just run Build Debian packages."
else
  echo "Everything is on upstream's latest release."
fi
