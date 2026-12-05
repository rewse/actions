#!/usr/bin/env bash
# Pullfrog pre-push hook for rewse/dotfiles: the hooks that lint.yml runs. The
# unit tests render templates with chezmoi and run zsh, which the runner lacks,
# so they run only on the Macs.
set -euo pipefail

# npm in Pullfrog's shell resolves ahead of the Safe Chain shims that
# setup-safe-chain puts on PATH, so put the shims back in front.
test -d "$HOME/.safe-chain/shims"
export PATH="$HOME/.safe-chain/shims:$PATH"

# Safe Chain blocks releases younger than 96 hours, so uvx must not pick them.
UV_EXCLUDE_NEWER='4 days' uvx --with pre-commit-uv==4.3.0 pre-commit@4.6.2 run --all-files
