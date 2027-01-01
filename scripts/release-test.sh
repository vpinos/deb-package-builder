#!/usr/bin/env bash
# Usage: release-test.sh test-<id>-<build>     (needs GH_TOKEN)
# Puts dist/test/ (from build-test.sh) into a pre-release of this repo.
set -euo pipefail
tag="${1:?usage: release-test.sh <tag>}"
notes="$(jq -r '"Test build for VPinOS, not a stable package.\n\n\(.description)\n\n- \(.package) \(.version)\n- From \(.source)\n- Offered until \(.expires)"' dist/test/test.json)"
gh release create "$tag" -R "$GITHUB_REPOSITORY" --draft --prerelease --target "$GITHUB_SHA" \
  --title "Test: $(jq -r .name dist/test/test.json) ($tag)" --notes "$notes" dist/test/*
gh release edit "$tag" -R "$GITHUB_REPOSITORY" --draft=false --prerelease
