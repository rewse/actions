#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/teslamate: the lint and spell checks that
# CI runs. pullfrog.yml sets up Nix and uv for them. The tests need the
# PostgreSQL and MQTT services of the devenv shell, so they run only in CI.
set -euo pipefail

# uvx in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

nix run .#lint -- --ci

# Each typos release changes its dictionary, so run the release that the
# spell_check job pins, read from its "crate-ci/typos@<sha> # vX.Y.Z" line.
typos_version=$(sed -nE 's|.*uses: crate-ci/typos@[0-9a-f]{40} # v([0-9.]+)$|\1|p' \
  .github/workflows/spell_check.yml)
if [ -z "$typos_version" ]; then
  echo "no crate-ci/typos version in .github/workflows/spell_check.yml" >&2
  exit 1
fi
# --isolated keeps typos from reading other configuration files, so it
# matches the spell_check job, which reads only .typos.toml.
# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx "typos@$typos_version" --isolated --config .typos.toml
