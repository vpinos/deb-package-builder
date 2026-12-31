#!/bin/sh
# The VPMU app (vpx-plugin-vpmu package, VPinOS menu: Tools > VPMU App).
#
# Update VPinOS keeps VPMU up to date. The app's own updater must not: it
# would put another version over the plugin copy VPinOS manages, and a second
# app in the user's home. VPMU_MANAGED asks the app to leave that out, for
# the releases that know it. For the others, the folder the updater downloads
# to (<temp>/VPMU-update) is read-only, for this program only, so Download
# and install stops with an error before it changes anything. Everything
# else works, downloading a game's engine included.
app=/usr/lib/vpinos/vpx-plugins/VPMU/app/vpmu
updates="${TMPDIR:-/tmp}/VPMU-update"
export VPMU_MANAGED=VPinOS
mkdir -p "$updates" || exit 1
exec bwrap --dev-bind / / --ro-bind "$updates" "$updates" -- "$app" "$@"
