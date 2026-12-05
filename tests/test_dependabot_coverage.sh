#!/usr/bin/env bash
# Tests that the github-actions entry in .github/dependabot.yml lists every
# directory that holds an action.yml, so the pins inside each action are
# updated, and that the uv entry points at the Python project.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
failures=0

directories=$(awk '
  /package-ecosystem:/ { in_entry = ($0 ~ /package-ecosystem: github-actions$/) }
  in_entry && /^[[:space:]]*directories:/ { print }
' .github/dependabot.yml)

for want in / $(git ls-files '*/action.yml' | xargs -n 1 dirname | sed 's|^|/|'); do
  if [[ "$directories" == *"\"$want\""* ]]; then
    echo "ok   covers $want"
  else
    echo "FAIL github-actions directories lack $want"
    failures=$((failures + 1))
  fi
done

# The uv entry has to point at the Python project, or its lock is never
# updated.
uv_directory=$(awk '
  /package-ecosystem:/ { in_entry = ($0 ~ /package-ecosystem: uv$/) }
  in_entry && /^[[:space:]]*directory:/ { print $2 }
' .github/dependabot.yml)
missing=
for file in pyproject.toml uv.lock .python-version; do
  if [ ! -f ".$uv_directory/$file" ]; then
    echo "FAIL uv directory $uv_directory lacks $file"
    missing=1
  fi
done
if [ -n "$missing" ]; then
  failures=$((failures + 1))
else
  echo "ok   uv directory $uv_directory holds the Python project"
fi

exit $((failures > 0))
