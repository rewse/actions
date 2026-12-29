#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/gnucash-import-agent: the checks in AGENTS.md.
set -euo pipefail

# npm in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files

# Each skill keeps its tests in .agents/skills/<name>/tests; a checkout from
# before that layout has them in tests/.
if [ -d tests ]; then
  python3 -m unittest discover -s tests
else
  for tests in .agents/skills/*/tests; do
    python3 -m unittest discover -s "$tests"
  done
fi
