#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/cra-github-search-live-folder: the checks in
# AGENTS.md. The plugin has no npm dependencies, so nothing is installed.
set -euo pipefail

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
node --test
bash scripts/tests/test_release_scripts.sh
