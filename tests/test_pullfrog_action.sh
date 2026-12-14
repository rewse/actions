#!/usr/bin/env bash
# Tests that pullfrog/action.yml stays a composite action that pins
# pullfrog/pullfrog/pinned by full SHA on the one line the auto-tag gate reads,
# and that it forwards the prompt.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
file=pullfrog/action.yml
failures=0

# check <description> <extended regex> <min> <max> fails unless the number of
# lines of the file that match the regex is between <min> and <max>.
check() {
  local got
  got=$(grep -cE -- "$2" "$file" 2>/dev/null)
  got=${got:-0}
  if [ "$got" -ge "$3" ] && [ "$got" -le "$4" ]; then
    echo "ok   $1"
  else
    echo "FAIL $1"
    failures=$((failures + 1))
  fi
}

# The auto-tag gate reads the pin with this regex, so exactly one line has to
# match it.
check pins_pinned_by_sha \
  '^      uses: pullfrog/pullfrog/pinned@([0-9a-f]{40})  # v([0-9]+\.[0-9]+\.[0-9]+)$' 1 1
check uses_composite '^ *using: composite$' 1 99
check forwards_prompt '^ *prompt: \$\{\{ inputs\.prompt \}\}$' 1 99

exit $((failures > 0))
