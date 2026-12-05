#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/actions: the checks in AGENTS.md.
set -euo pipefail

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
for t in tests/test_*.sh; do "$t"; done
