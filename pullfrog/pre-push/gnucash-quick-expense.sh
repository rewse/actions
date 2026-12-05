#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/gnucash-quick-expense: the checks in
# AGENTS.md. The tests reach the PostgreSQL service in pullfrog.yml through
# GQE_TEST_DATABASE_URL.
set -euo pipefail

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
uv sync --extra test
uv run --extra test pytest
