#!/usr/bin/env bash
# Runs the pytest suite for the Python modules in dependabot-review/.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
exec uv run --frozen --project dependabot-review pytest -q tests/python
