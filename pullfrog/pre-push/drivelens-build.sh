#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/drivelens-build: the checks lint.yml and
# test.yml run.
set -euo pipefail

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
python3 -m unittest discover -s tests
