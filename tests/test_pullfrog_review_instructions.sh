#!/usr/bin/env bash
# Tests that pullfrog/review-instructions.md keeps the rules that stop
# Pullfrog from auto-merging a Dependabot update it is not sure about, or one
# that makes a check less strict.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
file=pullfrog/review-instructions.md
failures=0

# check <description> <fixed string> fails unless a line of the file holds the
# string.
check() {
  if grep -qF -- "$2" "$file"; then
    echo "ok   $1"
  else
    echo "FAIL $1"
    failures=$((failures + 1))
  fi
}

check "keeps the general rule for doubt" "- When unsure, do not approve."
check "holds a linter or scanner that becomes less strict" "becomes less strict"
check "never approves Pullfrog's own updates" "Never approve an update of \`pullfrog/pullfrog\`"

exit $((failures > 0))
