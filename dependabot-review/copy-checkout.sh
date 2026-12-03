#!/usr/bin/env bash
# Copies the checkout <src> into the empty directory <dest>, leaving out the
# top-level .git directory, and keeps symlinks as symlinks. The review runs in
# the copy so that its file tools, which read only the workspace and the
# review inputs, cannot read .git.
#
# Usage: copy-checkout.sh <src> <dest>
set -euo pipefail

if ! [ -d "$2" ] || [ -n "$(ls -A "$2")" ]; then
  echo "$2 is not an empty directory" >&2
  exit 1
fi
cp -RP "$1/." "$2/"
rm -rf "$2/.git"
