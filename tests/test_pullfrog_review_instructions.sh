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

# check_absent <description> <fixed string> fails if a line of the file holds
# the string.
check_absent() {
  if grep -qF -- "$2" "$file"; then
    echo "FAIL $1"
    failures=$((failures + 1))
  else
    echo "ok   $1"
  fi
}

check "keeps the general rule for doubt" "- When unsure, do not approve."
check "holds a linter or scanner that becomes less strict" "becomes less strict"
check "holds a Pullfrog update that loosens approval" "Do not approve an update of \`pullfrog/pullfrog\` that loosens when Pullfrog approves or merges"
check "keeps direct workflow pins of Pullfrog for a human" "Never approve an update of a \`pullfrog/pullfrog\` pin in a workflow"
check "checks the age of a nested Pullfrog release" "Check the age of that nested Pullfrog release"
check "trusts a Pullfrog pin judged in rewse/actions" "was judged in \`rewse/actions\`"
check "exempts own rewse actions from the age rule" "Do not count the age against an update of an action under \`rewse/\`"
check "treats a capped compare file list as incomplete" "300 files"
check "checks the old path of a renamed file" "previous_filename"
check_absent "no longer refuses every Pullfrog update" "Never approve an update of \`pullfrog/pullfrog\`"

exit $((failures > 0))
