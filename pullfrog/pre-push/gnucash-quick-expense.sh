#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/gnucash-quick-expense: the checks in
# AGENTS.md. The tests reach the PostgreSQL service in pullfrog.yml through
# GQE_TEST_DATABASE_URL.
set -euo pipefail

# npm in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

# basedpyright resolves imports from .venv, so sync it first as lint.yml does.
uv sync --extra test --safe-chain-skip-minimum-package-age
# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
uv run --extra test pytest
