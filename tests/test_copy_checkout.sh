#!/usr/bin/env bash
# Tests dependabot-review/scripts/copy-checkout.sh.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
copy=$PWD/dependabot-review/scripts/copy-checkout.sh
fixtures=$(mktemp -d)
trap 'rm -rf "$fixtures"' EXIT
failures=0

check() {
  if "$@"; then
    echo "ok   $name"
  else
    echo "FAIL $name"
    failures=$((failures + 1))
  fi
}

# refuses <command>...: checks that the command fails and prints nothing on
# stdout.
refuses() {
  local out
  if out=$("$@" 2>/dev/null) || [ -n "$out" ]; then
    echo "FAIL $name"
    failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

src=$fixtures/checkout
dest=$fixtures/copy
mkdir -p "$src/sub" "$src/.github" "$src/.git" "$src/.kiro" "$dest"
echo a > "$src/a.txt"
echo b > "$src/sub/b.txt"
echo w > "$src/.github/w.yml"
echo c > "$src/.git/config"
echo k > "$src/.kiro/k.md"
ln -s a.txt "$src/link.txt"
"$copy" "$src" "$dest" 2>/dev/null
listing=$(cd "$dest" && find . | LC_ALL=C sort | tr '\n' ' ')

name=copies_the_checkout
check [ "$(cat "$dest/a.txt" "$dest/sub/b.txt" "$dest/.github/w.yml" 2>/dev/null)" = $'a\nb\nw' ]

name=leaves_out_git
check [ "$listing" = '. ./.github ./.github/w.yml ./.kiro ./.kiro/k.md ./a.txt ./link.txt ./sub ./sub/b.txt ' ]

name=keeps_kiro
check [ "$(cat "$dest/.kiro/k.md" 2>/dev/null)" = k ]

name=keeps_symlinks
check [ "$(readlink "$dest/link.txt")" = a.txt ]

name=copy_requires_an_empty_destination
refuses "$copy" "$src" "$dest"
refuses "$copy" "$src" "$fixtures/missing"

exit $((failures > 0))
