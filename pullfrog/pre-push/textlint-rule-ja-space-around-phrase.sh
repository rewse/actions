#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/textlint-rule-ja-space-around-phrase: the
# checks in AGENTS.md.
set -euo pipefail

# npm in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

# The build and tests run the installed packages, so hold them to the 96-hour
# minimum package age that the test and release workflows enforce.
SAFE_CHAIN_MINIMUM_PACKAGE_AGE_HOURS=96 npm ci
# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
npm run build
npm test
