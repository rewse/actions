#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/outlook-to-icloud-calendar: the hooks that
# lint.yml runs. The Swift tests need macOS, so they run only in CI.
set -euo pipefail

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
