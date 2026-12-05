#!/usr/bin/env bash
# Tests that every path an action.yml reaches through $GITHUB_ACTION_PATH or
# ${{ github.action_path }} exists in the action's directory, and that each
# script it runs is executable, since no other test runs action.yml.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
failures=0

# reachable <path>: succeeds if a script exists and is executable, or if any
# other path exists.
reachable() {
  case $1 in
    *.sh) [ -x "$1" ] ;;
    *) [ -e "$1" ] ;;
  esac
}

for action in $(git ls-files '*/action.yml'); do
  dir=$(dirname "$action")
  # shellcheck disable=SC2016 # The pattern matches the literal variable names.
  paths=$(grep -oE '(\$GITHUB_ACTION_PATH|\$\{\{ *github\.action_path *\}\})/[A-Za-z0-9._/-]+' "$action" |
    sed -E 's|^[^/]*/||' | sort -u)
  for path in $paths; do
    if reachable "$dir/$path"; then
      echo "ok   $dir: $path"
    else
      echo "FAIL $dir: $path missing"
      failures=$((failures + 1))
    fi
  done
done

exit $((failures > 0))
