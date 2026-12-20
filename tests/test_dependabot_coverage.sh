#!/usr/bin/env bash
# Tests that the github-actions entry in .github/dependabot.yml lists every
# directory that holds an action.yml, so the pins inside each action are
# updated, that the uv entry points at the Python project, and that
# pullfrog/pullfrog has its own group, so a held Pullfrog update does not hold
# the other actions.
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

# The github-actions entry has to keep pullfrog/pullfrog in its own group,
# because Pullfrog's review holds that update whenever the release makes
# approval or merging less strict, and a shared group would hold the other
# actions with it. Dependabot names an action by its path, so the pinned path
# is pullfrog/pullfrog/pinned, and the pattern needs the trailing wildcard to
# match it.
groups=$(awk '
  /package-ecosystem:/ { in_entry = ($0 ~ /package-ecosystem: github-actions$/) }
  in_entry && /^[[:space:]]*[a-z-]+:/ { print }
' .github/dependabot.yml)
if grep -qE '^ *exclude-patterns: \["pullfrog/pullfrog\*"\]$' \
    < <(grep -A 2 '^ *github-actions:$' <<< "$groups"); then
  echo "ok   github-actions group excludes pullfrog/pullfrog*"
else
  echo "FAIL github-actions group does not exclude pullfrog/pullfrog*"
  failures=$((failures + 1))
fi
if grep -qE '^ *patterns: \["pullfrog/pullfrog\*"\]$' \
    < <(grep -A 1 '^ *pullfrog:$' <<< "$groups"); then
  echo "ok   pullfrog group holds pullfrog/pullfrog*"
else
  echo "FAIL no pullfrog group for pullfrog/pullfrog*"
  failures=$((failures + 1))
fi

exit $((failures > 0))
