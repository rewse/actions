#!/usr/bin/env bash
# Runs the pytest suite for the Python modules in dependabot-review/agent/.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
exec uv run --frozen --project dependabot-review/agent pytest -q tests/python
