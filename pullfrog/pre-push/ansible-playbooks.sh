#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/ansible-playbooks: the checks in AGENTS.md.
set -euo pipefail

# npm in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
# This test runs xcrun, which exists only on macOS. With no lockfile, uv picks
# the newest pytest and ansible-core, so hold them to the same cooldown.
UV_EXCLUDE_NEWER='4 days' uv run --with pytest --with ansible-core pytest tests \
  --deselect tests/test_restic_templates.py::ResticDarwinTemplateTest::test_download_helper_uses_official_ubiquitous_item_api
