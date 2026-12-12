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
check "exempts own rewse actions from the age rule" "Do not count the age against an update of an action under \`rewse/\`"
check "treats a capped compare file list as incomplete" "300 files"
check "checks the old path of a renamed file" "previous_filename"

exit $((failures > 0))
