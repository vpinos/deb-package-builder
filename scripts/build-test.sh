#!/usr/bin/env bash
# Turns ordinary .debs into a TEST BUILD for VPinOS's Testing > Test Builds
# menu. Works for any package: the .debs can come from anywhere, as long as
# they're the same package and version, one per architecture (or one "all").
#
#   TEST_ID=bgfx-keep-alive TEST_NAME="BGFX keep-alive" \
#   TEST_DESCRIPTION="What to try." SOURCE_URL=https://github.com/... \
#     scripts/build-test.sh <folder with the .debs>
#
# Env: TEST_ID           lowercase letters, digits, dashes (max 40)
#      TEST_NAME         the menu's name for it
#      TEST_DESCRIPTION  what it changes and what to try (one line)
#      SOURCE_URL        the link testers see
#      TEST_BUILD        1, 2, ...: raise it for a rebuild of the same test
#      TEST_DAYS         days until the menu stops offering it (default 30)
#      OUTDIR            default: dist/test
#
# The contents stay as they are; only the version changes, to
# <version>~dev.<id>.<build>. deb-repo's normal publish refuses ~dev
# versions, so a test can't reach everyone by mistake. Writes the .debs,
# .sha256 files and test.json, which deb-repo's "Publish test build" reads.
set -euo pipefail

debs_dir="${1:?usage: build-test.sh <folder with the .debs>}"
: "${TEST_ID:?}" "${TEST_NAME:?}" "${TEST_DESCRIPTION:?}" "${SOURCE_URL:?}"
build="${TEST_BUILD:-1}"
days="${TEST_DAYS:-30}"
outdir="${OUTDIR:-$PWD/dist/test}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

fail() { echo "$*" >&2; exit 1; }
[[ "$TEST_ID" =~ ^[a-z0-9][a-z0-9-]{0,39}$ ]] || fail "TEST_ID: lowercase letters, digits and dashes only, at most 40."
[[ "$build" =~ ^[1-9][0-9]*$ ]] || fail "TEST_BUILD must be a number from 1."
[[ "$days" =~ ^[1-9][0-9]{0,2}$ ]] || fail "TEST_DAYS must be a number of days, 1-999."
for text in "$TEST_NAME" "$TEST_DESCRIPTION" "$SOURCE_URL"; do
  [[ ! "$text" =~ [[:cntrl:]] ]] || fail "TEST_NAME, TEST_DESCRIPTION and SOURCE_URL must be one line each."
done
command -v fakeroot >/dev/null || fail "fakeroot is required."

shopt -s nullglob
debs=("$debs_dir"/*.deb)
(( ${#debs[@]} )) || fail "No .deb files in $debs_dir."
package="$(dpkg-deb -f "${debs[0]}" Package)"
original="$(dpkg-deb -f "${debs[0]}" Version)"
version="$original~dev.${TEST_ID//-/.}.$build"

rm -rf "$outdir"
mkdir -p "$outdir"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
json="$(jq -n --arg id "$TEST_ID" --arg name "$TEST_NAME" --arg description "$TEST_DESCRIPTION" \
  --arg package "$package" --arg version "$version" --arg source "$SOURCE_URL" \
  --arg expires "$(date -u -d "+$days days" +%F)" \
  '{id:$id, name:$name, description:$description, package:$package, version:$version,
    source:$source, expires:$expires, debs:{}}')"
for deb in "${debs[@]}"; do
  [[ "$(dpkg-deb -f "$deb" Package) $(dpkg-deb -f "$deb" Version)" == "$package $original" ]] \
    || fail "$(basename "$deb") isn't $package $original like the others."
  arch="$(dpkg-deb -f "$deb" Architecture)"
  # No epoch and no tilde in the name: GitHub renames an asset with them.
  name="$(tr '~' '-' <<<"${package}_${version#*:}_$arch.deb")"
  [[ ! -e "$outdir/$name" ]] || fail "Two .debs for $arch."
  # fakeroot keeps the files' owners and modes through the repack.
  fakeroot sh -ec 'dpkg-deb -R "$1" "$2"; sed -i "s/^Version:.*/Version: $3/" "$2/DEBIAN/control"; dpkg-deb -b "$2" "$4"' \
    sh "$deb" "$work/$arch" "$version" "$outdir/$name"
  rm -rf "${work:?}/$arch"
  json="$(jq --arg arch "$arch" --arg file "$name" --arg sha256 "$(sha256sum "$outdir/$name" | cut -d' ' -f1)" \
    '.debs[$arch] = {file:$file, sha256:$sha256}' <<<"$json")"
done
"$here/finish-debs.sh" "$outdir" "$version"
printf '%s\n' "$json" | tee "$outdir/test.json"
